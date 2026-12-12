# bug-bounty-box

A bug bounty workstation per target, reachable from anywhere over HTTP(S).

One Helm release deploys one pod containing:

- an [Open WebUI **open-terminal**](https://docs.openwebui.com/features/open-terminal)
  machine (the upstream `agents` image: terminal API, Claude Code, Codex) with
  the usual recon tooling — `httpx`, `subfinder`, `alterx`, `dnsx`, `naabu`,
  `katana`, `shuffledns`, `massdns`, `nmap`;
- **Google Chrome**, driven by Claude through
  [`chrome-devtools-mcp`](https://github.com/ChromeDevTools/chrome-devtools-mcp),
  started on demand and visible on a **KasmVNC desktop** (any other X tool you
  run in the terminal shows up there too);
- a **[Caido](https://caido.io) proxy** the browser always goes through (its CA
  is generated per pod and trusted by Chrome), reachable by Claude through
  [`caido-mcp-server`](https://github.com/c0tton-fluff/caido-mcp-server).

Both MCP servers are pre-configured for Claude Code in the terminal
(`~/.claude.json`, merged at every start so your own additions survive).

```
 whatnot.bb.midugh.fr          ─► terminal  :8000  open-terminal API
 desktop.whatnot.bb.midugh.fr  ─► nginx ─► KasmVNC  (X display of the pod)
 caido.whatnot.bb.midugh.fr    ─► nginx ─► Caido UI (proxy itself: loopback only)

 pod "whatnot"
   terminal ── Chrome ──► DISPLAY :1 (shared X socket) ──► kasmvnc
        │         └────► Caido proxy 127.0.0.1:8070 (CA trusted via NSS db)
        └ chrome-devtools-mcp, caido-mcp-server (stdio, spawned by Claude)
   caido     ── same image, `caido` role; temporary project "default"
   kasmvnc   ── Xvnc, loopback only
   nginx     ── plain HTTP, fronts kasmvnc and the Caido UI
```

## Install

```sh
helm upgrade --install whatnot \
  oci://ghcr.io/m1dugh/bug-bounty-box/charts/bug-bounty-box --version X.Y.Z \
  --set hostname=whatnot.bb.midugh.fr \
  --set gateway.name=my-gateway --set gateway.namespace=gateway-system \
  --set httpRoute.enabled=true
```

Values worth knowing (see `chart/values.yaml`):

| value | purpose |
| --- | --- |
| `hostname`, `gateway.*`, `httpRoute.*` | the three routes (`<hostname>`, `desktop.<hostname>`, `caido.<hostname>`) on an existing Gateway; TLS is terminated there |
| `terminal.apiKey.existingSecret` | Secret holding the open-terminal API key (otherwise one is generated and logged) |
| `persistence.size` | home volume of the terminal user (Claude login, Chrome profile, work files), 20Gi by default |
| `extraMounts` | mount any volume (Secret, ConfigMap, …) in the containers, e.g. API tokens |
| `extraManifests` | extra resources shipped with the release (e.g. `ExternalSecret`s for `extraMounts`) |

## Things to know

- **Caido has no authentication.** It runs in guest mode, because a guest
  session can only use temporary projects: a project named `default` is
  recreated at every start and its history is lost when the Caido container
  restarts (a saved project needs a Caido account login; see `AGENTS.md`).
  Anyone who reaches `caido.<hostname>` is in: protect that route at the
  gateway.
- Your gateway's wildcard certificate must cover `*.<hostname>`.
- Raw-socket scans (`nmap -sS`, `naabu`) need the `NET_RAW` capability, which the
  chart adds to the terminal container; the `baseline` Pod Security level rejects
  it (see `terminal.securityContext`).

## Images

Built by GitHub Actions on push to `main`, no scheduled rebuilds:

- `ghcr.io/<owner>/bug-bounty-box` — `image/` (tag `<open-terminal tag>-chrome<version>`);
  versions of the tools are pinned in `image/versions.env`, Chrome is the latest
  stable at build time.
- `ghcr.io/<owner>/bug-bounty-box/kasmvnc` — `kasmvnc/`.

## Releasing a new chart version

**Actions** → **Release and push Helm chart** → **Run workflow**, pick the bump.
It bumps `chart/Chart.yaml`, tags `chart-vX.Y.Z` on `main` and pushes the chart to
`oci://ghcr.io/<owner>/bug-bounty-box/charts`.

`AGENTS.md` holds the design decisions and the verification status.
