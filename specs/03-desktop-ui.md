# Spec 03 — Desktop UI v3.3.0 (`ui/`)

## 1. Tech Stack & Visual Theme
- **React 19 + TypeScript + Vite + Tailwind CSS v4** (`slate-950` / `slate-900` dark theme with `cyan` active/handoff accents and `purple` Map Local Sync accents).
- **State**: Zustand (`useProxyStore`)
- **Virtualization**: `@tanstack/react-virtual` (renders 2,000+ newest-first flows at 60fps)
- **Icons & QR**: `lucide-react`, `qrcode.react`
- **Build Target**: `../engine/internal/webui/dist` (embedded directly into the Go binary)

## 2. OS-Adaptive Window Chrome & Tray (`WindowHeader.tsx`)
- Queries `GET /api/system/info` (`useOSPlatform.ts`) to detect `darwin` vs `windows`:
  - **macOS (`darwin`)**: Left-aligned traffic lights (`#FF5F56`, `#FFBD2E`, `#27C93F`), right-aligned `mDNS _proxycore._tcp (:8081)` status, modifier hints rendered as `⌘`.
  - **Windows 11 (`windows`)**: Fluent Dark titlebar (`#1f242e`) with `Fluent Dark` badge and right-aligned Minimize/Maximize/Close controls (`bg-rose-600` close hover), modifier hints rendered as `Ctrl`. Minimizing/closing enters `SystemTrayView` keeping Hub `:8081` & MITM `:8888` running with a **Restore Window** taskbar bar.
- Toolbar provides collapsible sidebar toggle, search filter (`⌘F` / `Ctrl+F`), method filter, Clear (`⌘K` / `Ctrl+K`), **Horizontal / Vertical Split** layout toggle (`Columns` / `Rows`), MITM System Proxy toggle, **Map Local Sync** modal trigger, and **Connect & Certs** modal trigger.

## 3. Left Sidebar (`DomainSidebar.tsx`)
- **Connected Devices**: Displays `mDNS` (macOS) / `QR/LAN` (Win11) indicator, `All Sources`, connected iOS (`URLProtocol • #if DEBUG`) and Android (`OkHttp • debugImpl`) devices with pulsing emerald online dot, and `MITM Proxy (:8888)` (`Fallback • WebView`).
- **Domains & Pinning**: Persisted in `localStorage` (`proxycore:pinnedDomains`). Star icon pins/unpins any domain; **Pinned Only** filter chip restricts the Traffic Table exclusively to pinned domains. Domains with `status >= 400` show a rose error indicator.

## 4. Virtualized Traffic Table (`TrafficTable.tsx`)
- Newest-first virtualized rows (`Method`, `Status`, `Source` badge `iOS SDK` / `Android SDK` / `MITM`, `Path` + purple `MOCK` badge + `Host`, `Time ms`).
- **Auto-Scroll Lock**: Header `Auto` / `Locked` toggle; scrolling down locks scroll and counts incoming flows, displaying a floating cyan **`New requests (N)`** pill to jump back to top.
- **Handoff Highlight**: Flows received via `HANDOFF_HIGHLIGHT` (alias `flow.handoff`) scroll into view with a glowing cyan highlight (`ring-2 ring-cyan-400 shadow-[0_0_20px_rgba(34,211,238,0.3)]`) and auto-select in the Inspector.

## 5. Resizable Split Inspector (`SplitInspector.tsx` & `JsonTreeViewer.tsx`)
- Resizes horizontally (width) or vertically (height) matching the active `layoutMode`.
- **Actions**: `Copy cURL` (`⌘⇧C` / `Ctrl+Shift+C`), `Copy Jira Log` (secrets redacted unless the adjacent "Secrets in Jira" toggle is on, see `02-api-contract.md` §Sensitive headers), `Mock This` (creates/opens Map Local rule), and `Split ON / OFF` toggle (stacked Request + Response `JsonTreeViewer`s vs tabbed `Request Body` / `Response Body` / `Headers`).
- **JSON Tree Viewer**: Inline `Search JSON...` with `<mark>` highlighting on keys/values, `Expand All` / `Collapse All`, syntax highlighting, and Copy JSON.

## 6. Modals
- **Connect & Certs (`ConnectCertModal.tsx`)**: Scannable QR code (`systemInfo.wsUrl`), `Recommended on Windows 11` callout, Windows User Store CA (`certutil -addstore -user Root ca.crt` — No Admin/UAC Required) + WinINet Registry toggle switch vs macOS Keychain + `networksetup` CLI commands and `ca.crt` download.
- **Map Local Sync (`MapLocalModal.tsx`)**: Purple-themed rule manager (`Toggling broadcasts SYNC_RULES live to iOS & Android SDKs`) with instant pill toggle switches and full CRUD form.
