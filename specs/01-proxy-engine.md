# Spec 01 — ProxyCore Go Engine v3.3.0 (`engine/`)

## 1. Overview
`engine/` is a single-binary, zero-runtime-dependency Go 1.22 desktop hub (`CGO_ENABLED=0`) that serves:
1. **HTTP + Dual WebSocket Server (`0.0.0.0:8081`)**:
   - Embedded React Desktop UI (`//go:embed all:dist`).
   - REST Control Plane (`/api/*`).
   - SDK Ingestion WebSocket (`/ws/sdk-ingest`) for zero-cert iOS/Android debug SDKs.
   - Desktop UI WebSocket (`/ws/ui`) for real-time flow streaming, handoff highlights & live rules updates.
2. **mDNS / Bonjour Advertiser**:
   - Broadcasts `_proxycore._tcp` on `local.` port `8081` with TXT metadata (`version=<EngineVersion>`, currently `3.3.0`; `ws_port=8081`, `proxy_port=8888`, `os=darwin|windows`).
3. **Thread-Safe Ring Buffer Store**:
   - Fixed-capacity FIFO circular buffer (`max = 2,000` flows by default, configurable via `--max-flows`).
   - Constant memory footprint with `O(1)` insertion and `sync.RWMutex` safety.
4. **Map Local Rule Engine**:
   - Thread-safe CRUD with pre-compiled `*regexp.Regexp` + literal substring fallback matchers (`ANY | GET | POST | PUT | PATCH | DELETE | OPTIONS`; any other method string is matched literally).
   - Persisted to `<data-dir>/rules.json` (default `~/.proxycore/rules.json`).
   - Synced in real time to all connected mobile SDKs and Desktop UIs via `SYNC_RULES` (dotted aliases `rules.sync` / `rules.updated` are still accepted), and evaluated in RAM by the fallback MITM proxy before hitting upstream servers.
5. **Fallback MITM Proxy (`0.0.0.0:8888`)**:
   - Powered by `github.com/elazarl/goproxy`.
   - Auto-generates a 2048-bit RSA Root CA at `<data-dir>/ca.crt` and `<data-dir>/ca.key` (default `~/.proxycore/`).
   - Emits `TrafficFlow` with `source: "mitm"`, `device: null`, and UTF-8 body capped at **1 MB** (`1048576` bytes).
6. **OS Abstraction Layer (`internal/osadapter`)**:
   - Uses Go build tags (`//go:build darwin` and `//go:build windows`).
   - **macOS (`darwin`)**: `networksetup` for HTTP/HTTPS web proxy toggle on active network service; `security add-trusted-cert` / `find-certificate` for Root CA trust.
   - **Windows (`windows`)**: `HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings` Registry edits + `wininet.dll` `InternetSetOptionW` refresh; `certutil -user -addstore Root` for user-store Root CA trust.

## 2. CLI Flags & Environment Overrides
| Flag | Env Var | Default | Description |
| :--- | :--- | :--- | :--- |
| `--port` | `PROXYCORE_PORT` | `8081` | Hub HTTP / WS / UI port (`0.0.0.0:8081`) |
| `--proxy-port` | `PROXYCORE_PROXY_PORT` | `8888` | Fallback MITM HTTP/HTTPS proxy port (`0.0.0.0:8888`) |
| `--max-flows` | `PROXYCORE_MAX_FLOWS` | `2000` | Maximum flows retained in Ring Buffer |
| `--no-browser` | `PROXYCORE_NO_BROWSER` | `false` | Do not auto-open browser on startup |
| `--data-dir` | `PROXYCORE_DATA_DIR` | `~/.proxycore` | Directory for `ca.crt`, `ca.key` and `rules.json` |
