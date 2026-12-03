# ProxyCore Hybrid v3.1 — Quickstart Guide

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

## 2. Tích hợp cho Mobile Dev (5 dòng code)

### iOS (`ProxyCoreKit` — Swift Package, iOS 15+, Swift 6)
1. Thêm local/git Swift Package `mobile-sdk/ios/ProxyCoreKit`.
2. Trong `AppDelegate` / `App.init()` (mọi hàm tự biến thành **no-op ở bản Release App Store**):
```swift
import ProxyCoreKit

// 1) Khởi động SDK + Shake-to-Open Inspector (chỉ chạy trong #if DEBUG)
ProxyCore.start(appName: "MyApp Staging")

// 2) Nếu app dùng URLSessionConfiguration riêng (Alamofire / custom session):
let config = URLSessionConfiguration.default
ProxyCore.configure(sessionConfiguration: config)
```

### Android (`proxycore-android` — Gradle Multi-Module, minSdk 24)
1. Khai báo dependency tách biệt Debug / Release trong `app/build.gradle.kts`:
```kotlin
dependencies {
    debugImplementation(project(":proxycore-debug"))
    releaseImplementation(project(":proxycore-no-op")) // 0 KB overhead, no permissions
}
```
2. Khởi tạo trong `Application.onCreate()` và gắn vào `OkHttpClient`:
```kotlin
import com.company.proxycore.ProxyCore

// 1) Khởi tạo (tự hiện Floating Bubble ở bản debug)
ProxyCore.init(this, appName = "MyApp Staging")

// 2) Gắn vào OkHttpClient.Builder
val client = OkHttpClient.Builder()
    .addInterceptor(ProxyCore.interceptor())
    .build()
```

---

## 3. Hướng dẫn cho QA (macOS & Windows 11)

1. **Khởi chạy Desktop Hub**: Tải single binary từ GitHub Releases (`proxycore-darwin-arm64`, `proxycore-darwin-amd64`, hoặc `proxycore-windows-amd64.exe`) và chạy trực tiếp — trình duyệt tự mở `http://127.0.0.1:8081`.
2. **Kết nối điện thoại (Zero-Cert)**:
   - **macOS / Wi-Fi thông thường**: App debug tự tìm thấy Desktop qua Bonjour/mDNS.
   - **Windows 11 / Wi-Fi công ty chặn mDNS**: Bấm **Connect & Certs** trên Desktop → trên điện thoại mở **Shake Inspector** (iOS) hoặc chạm **Floating Bubble** (Android) → nhập/quét QR URI `ws://<LAN_IP>:8081/ws/sdk-ingest`.
3. **Bắt lỗi & Handoff**: Khi gặp API lỗi (`4xx`/`5xx`), mở Inspector trên điện thoại và bấm **Send to Desktop** → dòng request tự động nhảy lên đầu và phát sáng màu cyan trên máy tính để Dev xem JSON Tree, bấm **Copy cURL** hoặc **Copy Jira Log**.
4. **Mock API nhanh (Map Local Sync)**: Bấm **Mock This** trên một request hoặc mở **Map Local Sync**, bật rule → toàn bộ điện thoại đang kết nối nhận rule ngay lập tức và trả response giả lập trong RAM.
5. **Dùng MITM Fallback cho WebView (`:8888`)**: Mở **Connect & Certs**:
   - **Windows 11**: Bấm **Install Now** (`certutil -addstore -user Root`, **không cần quyền Admin/UAC**) và bật **WinINet Registry System Proxy**.
   - **macOS**: Bấm **Install Root CA** hoặc chạy lệnh `networksetup` + `security` hiển thị sẵn trong modal.
6. **Phím tắt nhanh**: `⌘F` / `Ctrl+F` (Tìm URL) • `⌘K` / `Ctrl+K` (Xóa log) • `⌘⇧C` / `Ctrl+Shift+C` (Copy cURL) • `⌘⇧J` / `Ctrl+Shift+J` (Copy Jira Markdown) • `⌘M` / `Ctrl+M` (Mở Map Local).

---

## 4. Lệnh Dev, Test & Build (tại thư mục gốc)
```bash
make dev        # Chạy song song Go Hub (:8081/:8888) + Vite HMR (:5173)
make test       # Chạy toàn bộ test: UI (tsc + Vitest + Vite) + iOS (swift test) + Android (Gradle) + Go
make build-all  # Đóng gói single binary cho macOS (ARM64/Intel) & Windows (.exe) vào dist/
```
