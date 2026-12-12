# bug-bounty-box: an Open WebUI open-terminal machine (upstream `agents`
# image, Claude Code included) carrying the bug bounty tooling, Google
# Chrome driven by chrome-devtools-mcp, and caido-cli. The same image runs
# two containers of the pod, selected by the first argument of the
# entrypoint: `run` (the terminal, default) and `caido` (the proxy), plus
# the `ca-gen` init step. Versions come from versions.env (single source of
# truth, passed as build-args by CI):
#   docker build $(sed 's/^/--build-arg /' versions.env) .
ARG OPEN_TERMINAL_TAG
ARG GO_VERSION
ARG CAIDO_VERSION

FROM caido/caido:${CAIDO_VERSION} AS caido

# ProjectDiscovery tools and massdns, built from source: `go install` of the
# pinned module versions (naabu needs cgo + libpcap).
FROM golang:${GO_VERSION}-trixie AS build
ARG MASSDNS_VERSION
ARG HTTPX_VERSION
ARG SUBFINDER_VERSION
ARG ALTERX_VERSION
ARG DNSX_VERSION
ARG NAABU_VERSION
ARG KATANA_VERSION
ARG SHUFFLEDNS_VERSION
RUN apt-get update -qq \
 && apt-get install -y -qq --no-install-recommends libpcap-dev git make gcc libc6-dev ca-certificates \
 && rm -rf /var/lib/apt/lists/*
ENV GOBIN=/out CGO_ENABLED=1
RUN mkdir -p /out \
 && go install github.com/projectdiscovery/httpx/cmd/httpx@v${HTTPX_VERSION} \
 && go install github.com/projectdiscovery/subfinder/v2/cmd/subfinder@v${SUBFINDER_VERSION} \
 && go install github.com/projectdiscovery/alterx/cmd/alterx@v${ALTERX_VERSION} \
 && go install github.com/projectdiscovery/dnsx/cmd/dnsx@v${DNSX_VERSION} \
 && go install github.com/projectdiscovery/naabu/v2/cmd/naabu@v${NAABU_VERSION} \
 && go install github.com/projectdiscovery/katana/cmd/katana@v${KATANA_VERSION} \
 && go install github.com/projectdiscovery/shuffledns/cmd/shuffledns@v${SHUFFLEDNS_VERSION}
RUN git clone -q --depth 1 --branch v${MASSDNS_VERSION} https://github.com/blechschmidt/massdns /tmp/massdns \
 && make -C /tmp/massdns >/dev/null && install -m 0755 /tmp/massdns/bin/massdns /out/massdns

FROM ghcr.io/open-webui/open-terminal:${OPEN_TERMINAL_TAG}
ARG TARGETARCH
ARG CAIDO_MCP_SERVER_VERSION
ARG CAIDO_MCP_SERVER_SHA256_AMD64
ARG CAIDO_MCP_SERVER_SHA256_ARM64
ARG CHROME_DEVTOOLS_MCP_VERSION
USER root

# nmap, libpcap (naabu), nss tools (trusting the Caido CA in Chrome), jq/openssl
# (entrypoint scripts), x11-utils (xdpyinfo/xprop for X debugging).
# Google Chrome comes from Google's apt repository (amd64 and arm64), latest
# stable at build time; the package re-adds its own source file, dropped after.
RUN install -d -m 0755 /etc/apt/keyrings \
 && curl -fsSL https://dl.google.com/linux/linux_signing_key.pub | gpg --dearmor -o /etc/apt/keyrings/google-chrome.gpg \
 && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/google-chrome.gpg] https://dl.google.com/linux/chrome/deb/ stable main" > /etc/apt/sources.list.d/google-chrome.list \
 && apt-get update -qq \
 && apt-get install -y --no-install-recommends \
      google-chrome-stable nmap libpcap0.8t64 libnss3-tools jq openssl x11-utils \
 && rm -rf /var/lib/apt/lists/* /etc/apt/sources.list.d/google-chrome.list /etc/apt/sources.list.d/google-chrome.sources

COPY --from=build /out/ /usr/local/bin/
COPY --from=caido /usr/bin/caido-cli /usr/local/bin/caido-cli

RUN npm install -g --no-fund --no-audit chrome-devtools-mcp@${CHROME_DEVTOOLS_MCP_VERSION} \
 && npm cache clean --force
RUN case "${TARGETARCH}" in \
      amd64) sha="${CAIDO_MCP_SERVER_SHA256_AMD64}" ;; \
      arm64) sha="${CAIDO_MCP_SERVER_SHA256_ARM64}" ;; \
      *) echo "unsupported arch ${TARGETARCH}" >&2; exit 1 ;; \
    esac \
 && curl -fsSL -o /usr/local/bin/caido-mcp-server \
      "https://github.com/c0tton-fluff/caido-mcp-server/releases/download/v${CAIDO_MCP_SERVER_VERSION}/caido-mcp-server-linux-${TARGETARCH}" \
 && echo "${sha}  /usr/local/bin/caido-mcp-server" | sha256sum -c - \
 && chmod 0755 /usr/local/bin/caido-mcp-server

# Raw sockets for nmap/naabu as the unprivileged user. File capabilities must be
# inside the container's bounding set or exec fails, hence NET_RAW only (the
# chart adds it to the terminal container) -- NET_ADMIN is not granted by default.
RUN setcap cap_net_raw+eip /usr/bin/nmap \
 && setcap cap_net_raw+eip /usr/local/bin/naabu

COPY box-entrypoint.sh caido-ensure-project caido-mcp-wrapper /usr/local/bin/
RUN chmod 0755 /usr/local/bin/box-entrypoint.sh /usr/local/bin/caido-ensure-project /usr/local/bin/caido-mcp-wrapper

# Every X tool of the terminal lands on the KasmVNC desktop of the pod. The
# Xauthority file is the one kasmvnc writes on the shared volume (kasm-user
# is uid 1000 like `user`, so it is readable as is).
ENV DISPLAY=:1 \
    XAUTHORITY=/shared/x11-auth/Xauthority \
    CAIDO_PROXY_PORT=8070 \
    CAIDO_UI_PORT=8071 \
    CHROME_DEVTOOLS_MCP_NO_USAGE_STATISTICS=1 \
    NMAP_PRIVILEGED=1

USER user
ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/box-entrypoint.sh"]
CMD ["run"]
