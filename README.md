# ProxyCore Hybrid v3.2.1 — Quickstart Guide

Công cụ debug HTTP/HTTPS nội bộ cho **iOS, Android, macOS & Windows 11**.  
Mobile SDK chặn request trực tiếp trong app (`#if DEBUG` / `debugImplementation`) nên **không cần cài Root CA, không bị chặn bởi SSL Pinning**, đồng thời giữ sẵn **MITM Proxy (`:8888`)** làm fallback cho WebView / Browser.

---

## 1. Kiến trúc cổng & Kết nối
| Thành phần | Port / Service | Ghi chú |
| :--- | :--- | :--- |
| **Desktop Hub (UI + REST + WS)** | `0.0.0.0:8081` | Web UI, `/ws/ui`, `/ws/sdk-ingest` |
| **MITM Fallback Proxy** | `0.0.0.0:8888` | Tự sinh Root CA tại `~/.proxycore/ca.crt` |
| **mDNS Discovery** | `_proxycore._tcp` (`local.`) | TXT: `version=3.1`, `ws_port=8081`, `proxy_port=8888` |
| **QR Fallback URI** | `ws://<LAN_IP>:8081/ws/sdk-ingest` | Dùng khi Wi-Fi chặn multicast UDP `:5353` |

---

## 2. Tích hợp cho Mobile Dev

### iOS (`ProxyCoreKit` — v3.2.1, iOS 15+, Swift 6)

#### Cách 1: CocoaPods (Khuyên dùng — chỉ chạy trên Debug)
Thêm vào `Podfile`:
```ruby
pod 'ProxyCoreKit', :git => 'https://github.com/Erul98/ProxyCoreKit.git', :tag => '3.2.1', :configurations => ['Debug']
```

#### Cách 2: Swift Package Manager (Binary XCFramework hoặc local package)
- Binary XCFramework repo: `https://github.com/Erul98/ProxyCoreKit.git` (tag `3.2.1`)
- Hoặc local package: `mobile-sdk/ios/ProxyCoreKit`

#### Khởi tạo trong `AppDelegate` / `App.init()`
```swift
#if DEBUG
import ProxyCoreKit
#endif

// 1) Khởi động SDK + Shake-to-Open Inspector
#if DEBUG
ProxyCore.start(appName: "MyApp Staging", appVersion: "1.0.0", enableShakeInspector: true)
#endif

// 2) Nếu app dùng URLSessionConfiguration riêng (Alamofire / custom session):
let config = URLSessionConfiguration.default
#if DEBUG
ProxyCore.configure(sessionConfiguration: config)
#endif
```

---

### Android (`proxycore-android` — v3.2.1, Gradle Multi-Module, minSdk 24)

#### Cách 1: Gradle multi-module nội bộ hoặc Maven Local (`publishToMavenLocal`)
```kotlin
// Nếu dùng từ Maven Local / GitHub Packages (io.github.erul98):
dependencies {
    debugImplementation("io.github.erul98:proxycore-debug:3.2.1")
    releaseImplementation("io.github.erul98:proxycore-no-op:3.2.1")
}

// Hoặc tham chiếu trực tiếp module trong repo:
dependencies {
    debugImplementation(project(":proxycore-debug"))
    releaseImplementation(project(":proxycore-no-op")) // 0 KB debug logic, no permissions
}
```

#### Khởi tạo trong `Application.onCreate()` và gắn vào `OkHttpClient`
```kotlin
import com.company.proxycore.ProxyCore

// 1) Khởi tạo (tự hiện Floating Bubble ở bản debug)
ProxyCore.init(this, appName = "MyApp Staging")

// 2) Gắn vào OkHttpClient.Builder
val client = OkHttpClient.Builder()
    .addInterceptor(ProxyCore.interceptor())               // Map Local + capture
    .addNetworkInterceptor(ProxyCore.networkInterceptor()) // header đúng như gửi đi: Cookie, Authorization…
    .build()
```

> Không có `networkInterceptor()` thì flow sẽ thiếu `Cookie` (OkHttp gắn sau) và các header do interceptor đăng ký **sau** ProxyCore thêm vào (ví dụ auth interceptor).

---

## 3. Hướng dẫn cho QA (macOS & Windows 11)

1. **Khởi chạy Desktop Hub**:
   - **macOS Native App (`ProxyCoreMac`):** Mở `ProxyCore.app` từ `ProxyCore-Direct.dmg` (hoặc build bằng `make mac-dmg`).
   - **Single binary CLI:** Tải `proxycore-darwin-arm64`, `proxycore-darwin-amd64`, hoặc `proxycore-windows-amd64.exe` từ GitHub Releases và chạy trực tiếp — trình duyệt tự mở `http://127.0.0.1:8081`.
2. **Kết nối điện thoại (Zero-Cert)**:
   - **macOS / Wi-Fi thông thường:** App debug tự tìm Desktop qua Bonjour/mDNS (`_proxycore._tcp`).
   - **Windows 11 / Wi-Fi công ty chặn mDNS:** Bấm **Connect & Certs** trên Desktop → trên iPhone mở **Shake Inspector** (lắc máy hoặc `⌘⌃Z` trên Simulator) → bấm **Scan QR** để quét mã QR (hoặc nhập tay `ws://<LAN_IP>:8081/ws/sdk-ingest`). Trên Android, chạm **Floating Bubble** để nhập/kết nối.
3. **Bắt lỗi & Handoff**: Khi gặp API lỗi (`4xx`/`5xx`), mở Inspector trên điện thoại và bấm **Send to Desktop** → dòng request tự động nhảy lên đầu và phát sáng màu cyan trên máy tính để Dev xem JSON Tree, bấm **Copy cURL** hoặc **Copy Jira Log**.
4. **Mock API nhanh (Map Local Sync)**: Bấm **Mock This** trên một request hoặc mở **Map Local Sync**, bật rule → toàn bộ điện thoại đang kết nối nhận rule ngay lập tức và trả response giả lập trong RAM.
5. **Dùng MITM Fallback cho WebView (`:8888`)**: Mở **Connect & Certs**:
   - **Windows 11:** Bấm **Install Now** (`certutil -addstore -user Root`, **không cần quyền Admin/UAC**) và bật **WinINet Registry System Proxy**.
   - **macOS:** Bấm **Install Root CA** (bản Direct `.dmg` / binary) hoặc chạy lệnh `networksetup` + `security` hiển thị sẵn trong modal.
6. **Phím tắt nhanh**: `⌘F` / `Ctrl+F` (Tìm URL) • `⌘K` / `Ctrl+K` (Xóa log) • `⌘⇧C` / `Ctrl+Shift+C` (Copy cURL) • `⌘⇧J` / `Ctrl+Shift+J` (Copy Jira Markdown) • `⌘M` / `Ctrl+M` (Mở Map Local).

---

## 4. Lệnh Dev, Test & Build (tại thư mục gốc)
```bash
make dev                 # Chạy song song Go Hub (:8081/:8888) + Vite HMR (:5173)
make test                # Chạy toàn bộ test: UI (tsc + Vitest + Vite) + iOS (swift test) + Android (Gradle) + Go
make build-all           # Đóng gói single binary cho macOS (ARM64/Intel) & Windows (.exe) vào dist/
make mac-dmg             # Build macOS native app (ProxyCoreMac) + ProxyCore-Direct.dmg
make mac-build-testflight # Kiểm tra build macOS bản App Sandbox cho TestFlight
```
