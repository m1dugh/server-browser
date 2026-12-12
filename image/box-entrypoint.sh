#!/bin/bash
# Entrypoint of the bug-bounty-box image. First argument selects the role:
#   run     the open-terminal machine (default)
#   caido   the Caido proxy (+ project bootstrap)
#   ca-gen  init step: generate the CA shared by Caido (signs) and Chrome (trusts)
# Anything else is handed to the upstream open-terminal entrypoint untouched.
set -euo pipefail

CA_PUBLIC_DIR="${CA_PUBLIC_DIR:-/ca}"
CA_PRIVATE_DIR="${CA_PRIVATE_DIR:-/ca-private}"
# Only protects a throwaway key that lives in a pod-local emptyDir.
CA_P12_PASS=caido

ca_gen() {
  # Caido only accepts an EC P-256 CA, wrapped in a PKCS12 using the legacy
  # 3DES/SHA1 encryption (RSA keys and OpenSSL 3's default PBE are rejected).
  local tmp
  tmp="$(mktemp -d)"
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
    -keyout "${tmp}/ca.key" -out "${tmp}/ca.crt" -days 3650 \
    -subj "/CN=bug-bounty-box Caido CA" \
    -addext "basicConstraints=critical,CA:TRUE" \
    -addext "keyUsage=critical,keyCertSign,cRLSign" 2>/dev/null
  openssl pkcs12 -export -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 \
    -inkey "${tmp}/ca.key" -in "${tmp}/ca.crt" -out "${tmp}/ca.p12" -passout "pass:${CA_P12_PASS}"
  install -m 0644 "${tmp}/ca.crt" "${CA_PUBLIC_DIR}/ca.crt"
  install -m 0644 "${tmp}/ca.p12" "${CA_PRIVATE_DIR}/ca.p12"
  rm -rf "${tmp}"
  echo "generated the Caido CA"
}

trust_ca() {
  # Chrome on Linux reads the NSS database of the user.
  local db="sql:${HOME}/.pki/nssdb"
  [ -s "${CA_PUBLIC_DIR}/ca.crt" ] || { echo "no ${CA_PUBLIC_DIR}/ca.crt, Caido CA not trusted" >&2; return 0; }
  mkdir -p "${HOME}/.pki/nssdb"
  [ -f "${HOME}/.pki/nssdb/cert9.db" ] || certutil -d "${db}" -N --empty-password
  certutil -d "${db}" -D -n caido-ca >/dev/null 2>&1 || true
  certutil -d "${db}" -A -t "C,," -n caido-ca -i "${CA_PUBLIC_DIR}/ca.crt"
}

merge_mcp_config() {
  # ~/.claude.json lives on the home volume: merge, never overwrite, so MCP
  # servers added by the user survive restarts.
  local cfg="${HOME}/.claude.json" tmp
  [ -s "${cfg}" ] || echo '{}' > "${cfg}"
  tmp="$(mktemp)"
  jq --arg proxy "http://127.0.0.1:${CAIDO_PROXY_PORT}" \
     --arg caido "http://127.0.0.1:${CAIDO_UI_PORT}" '
    .mcpServers = ((.mcpServers // {}) + {
      "chrome-devtools": {
        type: "stdio",
        command: "chrome-devtools-mcp",
        args: [
          "--executablePath=/usr/bin/google-chrome-stable",
          "--userDataDir=/home/user/.chrome-profile",
          "--proxyServer=\($proxy)",
          "--no-usage-statistics",
          "--chromeArg=--no-sandbox",
          "--chromeArg=--disable-dev-shm-usage",
          "--chromeArg=--start-maximized",
          "--chromeArg=--no-first-run",
          "--chromeArg=--password-store=basic"
        ],
        env: {}
      },
      "caido": {
        type: "stdio",
        command: "caido-mcp-wrapper",
        args: [],
        env: { CAIDO_URL: $caido }
      }
    })' "${cfg}" > "${tmp}" && mv "${tmp}" "${cfg}"
}

run_caido() {
  local args=(
    --no-open --no-renderer-sandbox --allow-guests
    --proxy-listen "127.0.0.1:${CAIDO_PROXY_PORT}"
    --ui-listen "127.0.0.1:${CAIDO_UI_PORT}"
    --data-path "${CAIDO_DATA_PATH:-/caido-data}"
    --import-ca-cert "${CA_PRIVATE_DIR}/ca.p12"
    --import-ca-cert-pass "${CA_P12_PASS}"
  )
  [ -z "${CAIDO_UI_DOMAIN:-}" ] || args+=(--ui-domain "${CAIDO_UI_DOMAIN}")
  caido-ensure-project &
  exec caido-cli "${args[@]}"
}

case "${1:-run}" in
  ca-gen) ca_gen ;;
  caido) run_caido ;;
  run)
    trust_ca
    merge_mcp_config
    exec /app/entrypoint.sh "$@"
    ;;
  *) exec /app/entrypoint.sh "$@" ;;
esac
