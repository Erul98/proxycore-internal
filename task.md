# ProxyCore Hybrid v3.1 — Master Execution Checklist

## Phase 1: Specs & Go Cross-Platform Engine
- [x] Khởi tạo monorepo (`specs/`, `engine/`, `ui/`, `mobile-sdk/ios/`, `mobile-sdk/android/`)
- [x] Viết `specs/02-api-contract.md` chốt schema `TrafficFlow` & WebSocket protocol
- [x] Implement `engine/internal/osadapter/` (`darwin` + `windows` build tags)
- [x] Implement Go Dual WebSocket Hub (`/ws/sdk-ingest`, `/ws/ui`) + Ring Buffer (2,000 items)
- [x] Implement mDNS Advertiser (`_proxycore._tcp`) + MITM Fallback (`:8888`) + Map Local Engine

## Phase 2: Desktop UI v3.1 (React + Vite + Tailwind + Zustand)
- [x] Setup project `ui/` & Zustand store kết nối WebSocket + `GET /api/system/info`
- [x] Xây dựng OS-Aware Header/Shortcuts (macOS `⌘` vs Windows 11 `Ctrl`)
- [x] Xây dựng Domain/Device Sidebar (Pin Domain, Pinned Only filter)
- [x] Xây dựng Virtualized Traffic Table + Auto-Scroll Lock + Handoff Highlight
- [x] Xây dựng Resizable Split Inspector + JSON Tree Viewer (Search/Collapse) + Copy cURL/Jira
- [x] Xây dựng Modal Connect & Certs (QR Fallback) + Modal Map Local Sync

## Phase 3: Mobile In-App SDKs
- [x] iOS `ProxyCoreKit` (SPM): `ProxyCoreURLProtocol` + `NWBrowser` + `#if DEBUG` guard
- [x] iOS In-App SwiftUI Sheet (Shake-to-Open + Send to Desktop)
- [x] Android `proxycore-debug`: OkHttp Interceptor + `NsdManager` + Floating Bubble
- [x] Android `proxycore-no-op`: Release-safe empty stub

## Phase 4: Packaging & Rollout
- [x] Cấu hình `go:embed` đóng gói UI vào Go binary (Single Executable)
- [x] Thiết lập GitHub Actions build song song macOS (ARM64/AMD64) & Windows (AMD64)
- [ ] Chạy UAT thực tế với 2 QA trên Wi-Fi văn phòng
