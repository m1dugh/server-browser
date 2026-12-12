# bug-bounty-box

`CLAUDE.md` in this repo is a symlink to this file (`AGENTS.md`) — they are
the same file, not two separate documents to keep in sync.

User-intended documentation (what this project is, why it exists, how
the pieces fit together for someone reading the repo rather than working
on it) belongs in `README.md`, not here. This file (`AGENTS.md`) is for
agent/implementation context instead: decisions made, why, and current
progress/status — see the sections below.

## Standing instructions

- When committing, no mention of Claude or any other coding agent must
  be added anywhere in the commit — not in the commit message/name, nor
  in its description (e.g. no `Co-Authored-By` lines referencing an
  agent). The same applies to branch names, tag names, and any other
  git-related entity (PR titles/descriptions, etc.). This overrides any
  default attribution behavior.

A Helm chart (`chart/`) deploying one **bug bounty workstation per target**
(one release = one StatefulSet pod): an Open WebUI *open-terminal* machine
(Claude Code included) with the bug bounty tools, Google Chrome driven by
chrome-devtools-mcp, a KasmVNC desktop to watch/use the X display, and a
Caido proxy the browser always goes through (driven by caido-mcp-server).

This is a standalone project, developed independently of any specific
cluster, meant to be usable by anyone on any Kubernetes cluster — nothing
here should assume or hardcode details of a specific target cluster;
every cluster-specific detail is left to each user's own `values.yaml`.
(The repo was formerly `server-browser`: chromium + CDP/MCP bridge + KasmVNC.)

## Testing methodology

This project is meant to live in Kubernetes: every multi-container
piece of the architecture ultimately runs as sibling containers in a
single pod, sharing one network namespace (hence one hostname, one
loopback interface) — not as independent hosts. When verifying
inter-container behavior locally with disposable Docker containers
(the default way of checking things hands-on before wiring them into
the chart), reproduce that condition as closely as possible rather than
defaulting to Docker's own per-container network isolation: start the
containers on a shared network namespace (e.g. `docker run --network
container:<other>`), not merely a shared user-defined bridge network.

This matters concretely, not just stylistically — it already produced
a wrong conclusion once: X11 authority (`.Xauthority`) lookups are
keyed by the connecting client's own hostname, so a naive Docker test
using separate bridge-networked containers (each with Docker's default
per-container hostname) showed a real-looking authentication failure
and led to designing a whole cookie-extraction/`xauth add` mechanism to
work around it. Re-testing with the containers sharing a network
namespace (matching how they'll actually run, as sibling containers in
one pod) showed the plain, no-extraction approach — kasmvnc writing its
`.Xauthority` to a shared volume via `XAUTHORITY=<path>`, chromium just
pointing its own `XAUTHORITY` at that same path read-only — works
without any extra logic at all, because every container in a pod
shares the same hostname. The simpler design was only discovered by
correcting the test's network conditions, not by reasoning about X11
internals further.

## Architecture

One pod, four containers, one image of our own for two of them:

1. **`terminal`** — `image/` (the BOX image): `FROM
   ghcr.io/open-webui/open-terminal:<tag>-agents` (Debian trixie, user
   `user` uid 1000, Claude Code, Node 22) plus: ProjectDiscovery tools
   (httpx, subfinder, alterx, dnsx, naabu, katana, shuffledns) built with
   `go install` at the versions pinned in `image/versions.env`, massdns
   (built from source), nmap (apt), Google Chrome stable (Google's apt repo,
   amd64+arm64, latest at build time), `chrome-devtools-mcp`,
   `caido-mcp-server` (sha256-checked release binary) and `caido-cli`
   (copied from `caido/caido`). The upstream entrypoint is wrapped by
   `image/box-entrypoint.sh` (role = first arg: `run` default, `caido`,
   `ca-gen`). In `run` it imports the Caido CA into the NSS db
   (`~/.pki/nssdb`, what Linux Chrome trusts), **merges** the two MCP servers
   into `~/.claude.json`, then `exec`s `/app/entrypoint.sh run`.
   `DISPLAY=:1` + `XAUTHORITY=/shared/x11-auth/Xauthority` are image env: every X
   tool lands on the KasmVNC desktop; the Xauthority written by kasmvnc
   (0600, kasm-user uid 1000) is readable as is since `user` is uid 1000 too.
   Home (`/home/user`: Claude login/config, Chrome profile, work files) is the
   `home` volumeClaimTemplate (20Gi).
2. **`caido`** — same image, `args: [caido]`: `caido-cli --allow-guests
   --proxy-listen 127.0.0.1:8070 --ui-listen 127.0.0.1:8071 --import-ca-cert`
   plus the `caido-ensure-project` loop. Data dir is an **emptyDir**.
3. **`kasmvnc`** — `kasmvnc/` image (Kasm Alpine core, Xvnc owns the display,
   loopback only, internal fixed credential `kasm_user` injected by nginx; see below).
4. **`nginx`** — plain HTTP proxy, ConfigMap `<fullname>-nginx`: a kasmvnc
   block (injects the credential, websockets) on `nginx.kasmvncPort` 8080 and a
   Caido-UI block on `nginx.caidoPort` 8082. The terminal API (8000) is exposed
   directly.

Init steps: `ca-gen` (BOX image, uid 1000) generates the CA into two
emptyDirs: `ca` (public cert, mounted in `terminal`) and `ca-private` (PKCS12
with the key, mounted only in `caido`); `fix-x11-socket-permissions` (root,
`chmod 1777 /tmp/.X11-unix`, X refuses a socket dir without the sticky bit).

One Service (ports terminal 8000 / desktop 8080 / caido 8082) and three
HTTPRoutes (`httpRoute.enabled`, one shared `gateway`): `<hostname>` →
terminal, `desktop.<hostname>` → KasmVNC, `caido.<hostname>` → Caido, with
`hostname` e.g. `whatnot.bb.midugh.fr`. `extraMounts` (volume + per-container
mounts, default container `terminal`) and `extraManifests` (rendered with
`tpl`, e.g. ExternalSecrets) let users bring their own secrets/config.

### Caido decisions (all verified hands-on, Caido 0.60.0)

- **Guest mode, temporary `default` project, no persistence.** A guest session
  cannot keep a project (docs: "Projects are not saved"; verified: guest
  `createProject(temporary:false)` and `persistProject` return
  `PermissionDeniedUserError`; temporary projects are deleted on restart).
  A persistent project needs an authenticated, claimed instance (one human
  login; headless afterwards only with a PAT via `@caido/sdk-client`; auto
  claim via registration key is Team-only) — not used. Hence
  `caido-ensure-project` (every 15s: guest login, create temporary `default`
  if missing, select it) because the proxy answers 500 until a project is
  selected. Backups: guests can `createBackup` but not `restoreBackup`
  (denied), and `importData` does not import requests — so no backups.
- **Guest mode = no authentication on the Caido UI/API.** It stays on the
  loopback and is only exposed by the `caido.<hostname>` route: protect that
  route at the gateway.
- **CA injection instead of `--acceptInsecureCerts`.** `caido-cli
  --import-ca-cert` only accepts an **EC P-256** CA (RSA 2048/4096 →
  `InvalidCertificate`) in a PKCS12 using the legacy `PBE-SHA1-3DES`/sha1
  encryption (OpenSSL 3's default is rejected). Chrome trusts it through the NSS db.
- `caido-mcp-server` needs `CAIDO_ACCESS_TOKEN`; `caido-mcp-wrapper` fetches a
  fresh guest token at each start (valid 7 days, no refresh).
- Chrome (`chrome-devtools-mcp`) args live in `box-entrypoint.sh`:
  `--executablePath=/usr/bin/google-chrome-stable`, `--proxyServer` to Caido,
  `--chromeArg=--no-sandbox`, `--start-maximized` (filling the KasmVNC display),
  profile in `/home/user/.chrome-profile`; headful (the MCP default).
- **MCP config via `~/.claude.json`, not `/etc/claude-code/managed-mcp.json`**:
  the managed file takes exclusive control (verified: `claude mcp add` fails,
  only its servers are listed).
- naabu/nmap: file capability `cap_net_raw+eip` (NET_ADMIN is outside Docker's
  default bounding set and makes exec fail) + `NMAP_PRIVILEGED=1`; the chart
  adds `NET_RAW` and keeps `allowPrivilegeEscalation: true` on the terminal
  (needed for file caps; `baseline` Pod Security rejects NET_RAW).

### KasmVNC decisions

KasmVNC's `Xvnc` owns the display (chosen over xpra/Neko/noVNC/Selkies for its
single HTTP port + working live resize; Kasm's `kasmweb/chromium` was rejected
because its wrapper overrides `--user-data-dir`). It is started with
`VNCOPTIONS="-sslOnly=0 -interface 127.0.0.1"` (appended after the flags
`vnc_startup.sh` hard-codes, so they win), password-only mode does not exist so
the chart uses one fixed internal credential (`bug-bounty-box.kasmvncPassword`)
that nginx injects. Its readinessProbe is an exec `curl` against nginx (a
tcpSocket probe targets the pod IP, and a credential-less probe gets
`127.0.0.1` blacklisted by `-BlacklistThreshold=0`). The panel is suppressed by
config (`kasmvnc/xfce-single-app/*.xml`), not package removal. X authority is
shared by pointing both containers' `XAUTHORITY` at a file on the `x11-auth`
emptyDir (every container in a pod has the same hostname). `/tmp/.X11-unix` is
an emptyDir needing `chmod 1777` first (else Xvnc silently falls back to an
abstract socket).

## Disabled kasmvnc services

Kasm's startup script runs a set of optional side services, all on by
default. This chart **deliberately deactivates every one that is not
usable or needed here, to save resources that won't be needed anyway**
(CPU, memory, log noise — ffmpeg/pulseaudio alone cost about 15% of a core
while idle — and the network exposure of listeners nothing uses; they bind
all interfaces and share the internal credential). They are plain env vars
on the `kasmvnc` container in `chart/templates/statefulset.yaml`:

| env var | service switched off | why it is not needed |
| --- | --- | --- |
| `KASM_SVC_AUDIO=0` | audio output (pulseaudio + ffmpeg, ports 4901/8081) | a CDP-driven browser does not need sound |
| `KASM_SVC_AUDIO_INPUT=0` | microphone passthrough | no microphone use |
| `KASM_SVC_GAMEPAD=0` | gamepad forwarding | no `/dev/input` on the nodes |
| `KASM_SVC_PRINTER=0` | print-to-PDF relay | not used |
| `KASM_SVC_WEBCAM=0` | webcam passthrough | no `/dev/video0` on the nodes |
| `KASM_SVC_SMARTCARD=0` | smartcard bridge + `pcscd` | `pcscd` cannot start in the image (`libsystemd.so.0` missing); the monitor loop restarted it every 3s |
| `KASM_SVC_UPLOADS=0` | file upload server (port 4902) | Flask development server, not needed for CDP use |

Re-enable one only if its feature is actually wanted; none of these
features is available through the viewer when off.

Chromium decisions (all in `chromium/entrypoint.sh` / the chart):

## Releasing

- Image `box-image.yaml` and `kasmvnc-image.yaml` build on push to `main` for
  their folder; **no scheduled rebuilds** (Chrome is the latest at build time;
  rebuild by pushing a change to `image/`). BOX tag:
  `<open-terminal tag>-chrome<Chrome version>`, default in `values.yaml`.
- Chart `chart-release.yaml` is manual (`workflow_dispatch`), OCI path
  `oci://ghcr.io/<owner>/bug-bounty-box/charts/bug-bounty-box`.
- Local image build: `cd image && docker build $(sed 's/^/--build-arg /' versions.env) -t bbb:test .`

## Out of scope / still open

- Verified only with disposable Docker containers sharing a network namespace
  (terminal + caido + kasmvnc, amd64): terminal healthy, both MCPs connected in
  `claude mcp list`, Chrome opens pages through Caido with the CA trusted, Caido
  recreates `default` after a restart. **Not verified in a cluster**, nor on arm64.
- TLS: a wildcard like `*.midugh.fr` does not cover `desktop.<target>.bb.midugh.fr`
  (3 levels); the gateway needs `*.<target>.bb.midugh.fr` (or per-target certs).
- Authentication in front of the routes (especially caido), API-key secret and the
  consuming Argo app live in the consumer repo.
