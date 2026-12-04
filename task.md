# ProxyCore Hybrid v3.3.1 — Master Execution Checklist

## Phase 1: Specs & Go Cross-Platform Engine
- [x] Khởi tạo monorepo (`specs/`, `engine/`, `ui/`, `mobile-sdk/ios/`, `mobile-sdk/android/`)
- [x] Viết `specs/02-api-contract.md` chốt schema `TrafficFlow` & WebSocket protocol
- [x] Implement `engine/internal/osadapter/` (`darwin` + `windows` build tags)
- [x] Implement Go Dual WebSocket Hub (`/ws/sdk-ingest`, `/ws/ui`) + Ring Buffer (2,000 items)
- [x] Implement mDNS Advertiser (`_proxycore._tcp`) + MITM Fallback (`:8888`) + Map Local Engine (`rules.json`)
- [x] Gia cố Go Hub: trả 404 JSON cho `/api/*` không tồn tại & gia hạn WebSocket `SetReadDeadline` trên frame nhận được

## Phase 2: Desktop UI v3.3.1 & Native macOS App (`ProxyCoreMac`)
- [x] Setup project `ui/` & Zustand store kết nối WebSocket + `GET /api/system/info`
- [x] Xây dựng OS-Aware Header/Shortcuts (macOS `⌘` vs Windows 11 `Ctrl`)
- [x] Xây dựng Domain/Device Sidebar (Pin Domain, Pinned Only filter)
- [x] Xây dựng Virtualized Traffic Table + Auto-Scroll Lock + Handoff Highlight
- [x] Xây dựng Resizable Split Inspector + JSON Tree Viewer (Search/Collapse) + Copy cURL/Jira
- [x] Xây dựng Modal Connect & Certs (QR Fallback) + Modal Map Local Sync
- [x] Xây dựng macOS native wrapper `desktop/macos/` (`ProxyCoreMac`, universal Go engine + `Direct .dmg` & `TestFlight` schemes)

## Phase 3: Mobile In-App SDKs & Distribution
- [x] iOS `ProxyCoreKit` (SPM): `ProxyCoreURLProtocol` + `NWBrowser` + `#if DEBUG` guard
- [x] iOS In-App SwiftUI Sheet (Shake-to-Open + QR Scanner + Headers/cURL/Jira + Send to Desktop)
- [x] Đóng gói `ProxyCoreKit.xcframework` & phát hành CocoaPods/SPM tại `Erul98/ProxyCoreKit` (`3.3.1`) + `ProxyCoreDemo`
- [x] Android `proxycore-debug`: OkHttp Interceptor + `NsdManager` + Floating Bubble
- [x] Android `proxycore-no-op`: Release-safe empty stub
- [x] Cấu hình `maven-publish` cho `:proxycore-debug` & `:proxycore-no-op` (`io.github.erul98:*:3.3.1`)
- [ ] Tự động `gradle publish` lên GitHub Packages trong CI (hiện publish thủ công)
- [x] iOS SDK: bỏ `#if DEBUG`, trơ tới khi `start`; bắt mọi `URLSession` (`interceptAllSessions`); ẩn header/khóa nhạy cảm (`RedactionPolicy`)
- [x] Ghép cặp SDK ↔ Hub bằng HMAC (`AUTH_CHALLENGE` / `AUTH_RESPONSE`, QR `?pk=`), Hub giới hạn UI/API trong máy local (iOS + Android + Hub + Desktop UI)
- [ ] Android SDK: ẩn header/khóa nhạy cảm như iOS
- [ ] Nâng version 3.3.1 (EngineVersion, podspec, Gradle, UI, macOS) và phát hành XCFramework mới lên `Erul98/ProxyCoreKit`

## Phase 4: Packaging & Rollout
- [x] Cấu hình `go:embed` đóng gói UI vào Go binary (Single Executable)
- [x] Thiết lập & nâng cấp GitHub Actions (`release.yml`) build UI, iOS XCFramework, Android AARs, Go matrix & `ProxyCore-Direct.dmg`
- [x] Đẩy mã nguồn lên Private repository `Erul98/proxycore-internal`
- [ ] Ký `Developer ID Application` & Notarize `ProxyCore-Direct.dmg` (hoặc upload TestFlight trên App Store Connect)
- [ ] Chạy UAT thực tế với 2 QA trên Wi-Fi văn phòng (macOS + Windows 11 + iOS/Android máy thật)
