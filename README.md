# ProxyCore Hybrid v3.3.1 — Quickstart Guide

Công cụ debug HTTP/HTTPS nội bộ cho **iOS, Android, macOS & Windows 11**.  
Mobile SDK chặn request trực tiếp trong app (iOS: bật lúc chạy bằng `ProxyCore.start(...)`; Android: `debugImplementation`) nên **không cần cài Root CA, không bị chặn bởi SSL Pinning**, đồng thời giữ sẵn **MITM Proxy (`:8888`)** làm fallback cho WebView / Browser.


### Ảnh minh hoạ

**Desktop Hub**: danh sách traffic theo thiết bị và domain, chi tiết request/response dạng JSON, các nút Copy cURL, Copy Jira Log và Mock This.

![Desktop Hub: danh sách traffic và chi tiết một request POST](docs/images/desktop-traffic.png)

**SDK Inspector trên iOS**: mở bằng thao tác lắc máy (Simulator: `⌃⌘Z`) hoặc gọi trong code. Inspector xem traffic ngay trên máy, không cần Desktop Hub.

<table>
  <tr>
    <td align="center"><img src="docs/images/ios-inspector.png" width="300" alt="ProxyCore Inspector: danh sách request đã bắt"></td>
    <td align="center"><img src="docs/images/ios-flow-detail.png" width="300" alt="ProxyCore Inspector: header và body của một request"></td>
  </tr>
  <tr>
    <td align="center">Danh sách request, lọc theo lỗi, mock, method</td>
    <td align="center">Chi tiết request: header, body, Copy cURL, gửi sang Desktop</td>
  </tr>
</table>

---

## 1. Kiến trúc cổng & Kết nối
| Thành phần | Port / Service | Ghi chú |
| :--- | :--- | :--- |
| **Desktop Hub (UI + REST + WS)** | `0.0.0.0:8081` | Web UI, `/ws/ui`, `/ws/sdk-ingest` |
| **MITM Fallback Proxy** | `0.0.0.0:8888` | Tự sinh Root CA tại `~/.proxycore/ca.crt` |
| **mDNS Discovery** | `_proxycore._tcp` (`local.`) | TXT: `version=3.3.1`, `ws_port=8081`, `proxy_port=8888` |
| **QR Fallback URI** | `ws://<LAN_IP>:8081/ws/sdk-ingest?pk=<pairing_key>` | Dùng khi Wi-Fi chặn multicast UDP `:5353`; `pk` là khóa ghép cặp, SDK lưu lại và không gửi đi |

---

## 2. Tích hợp cho Mobile Dev

### iOS (`ProxyCoreKit` — v3.3.1, iOS 15+, Swift 6)

#### Cách 1: CocoaPods (Khuyên dùng)
SDK **không** dựa vào `#if DEBUG`: nó trơ hoàn toàn cho tới khi app gọi `ProxyCore.start(...)`. Vì vậy:
- Link pod vào **target dành cho dev/QA** (mọi configuration, kể cả Release, nếu QA cài bản Release-config), **không** link vào target phát hành App Store. Lý do: SDK có mã truy cập camera (quét QR), App Store Connect sẽ đòi `NSCameraUsageDescription` cho mọi binary chứa mã này.
- Quyết định bật lúc chạy, ví dụ theo một khóa Info.plist chỉ đặt cho build dev.

```ruby
target 'MyApp-Dev' do
  pod 'ProxyCoreKit', :git => 'https://github.com/Erul98/ProxyCoreKit.git', :tag => '<version>'
end
```

#### Cách 2: Swift Package Manager (Binary XCFramework hoặc local package)
- Binary XCFramework repo: `https://github.com/Erul98/ProxyCoreKit.git` (tag `3.3.1`)

> Repo `Erul98/ProxyCoreKit` được cập nhật thủ công từ `ProxyCoreKit.xcframework.zip` trong GitHub Release; CI của repo này không tự đẩy Pod/SPM.
- Hoặc local package: `mobile-sdk/ios/ProxyCoreKit`

#### Khởi tạo trong `AppDelegate` / `App.init()` (gọi sớm, trước khi tạo `URLSession` / Alamofire `Session`)
```swift
import ProxyCoreKit

if Bundle.main.object(forInfoDictionaryKey: "ENABLE_NETWORK_LOGGER") as? String == "YES" {
    ProxyCore.start(
        appName: "MyApp Staging",
        enableShakeInspector: true,
        interceptAllSessions: true,                        // bắt cả Alamofire / SDK bên thứ ba
        redaction: .default(addingHeaderNames: ["X-Session-Id"]) // ẩn thêm header riêng của app
    )
}
```
- `interceptAllSessions` (mặc định `true`) chèn `ProxyCoreURLProtocol` vào mọi `URLSessionConfiguration.default` / `.ephemeral` tạo **sau** `start`. Session tạo trước đó: gọi `ProxyCore.configure(sessionConfiguration:)` (an toàn khi gọi vô điều kiện, SDK bỏ qua request khi chưa `start`).
- `redaction` (mặc định `.default`) thay giá trị header/khóa nhạy cảm (`Authorization`, `Cookie`, `password`, `otp`, `access_token`, …) bằng `<redacted>` trước khi lưu hay gửi lên Desktop. App vẫn nhận dữ liệu thật. `.none` để tắt.
- **Ghép cặp:** lần đầu, mở Shake Inspector → **Scan QR** trong **Connect & Certs** của Desktop. QR chứa khóa ghép cặp; sau đó Bonjour tự kết nối lại. SDK không gửi gì cho Hub chưa chứng minh được khóa này. `ProxyCore.unpair()` để quên khóa.

#### Info.plist (target dev)
| Khóa | Giá trị | Vì sao |
| :--- | :--- | :--- |
| `NSLocalNetworkUsageDescription` | Mô tả việc kết nối ProxyCore Desktop | Bắt buộc để kết nối tới máy trong LAN |
| `NSBonjourServices` | `["_proxycore._tcp"]` | Thiếu thì `NWBrowser` không tìm thấy Hub |
| `NSCameraUsageDescription` | Mô tả việc quét QR ghép cặp | Màn Scan QR dùng camera |
| `NSAppTransportSecurity` → `NSAllowsLocalNetworking` | `YES` | Kết nối `ws://` tới IP LAN |

---

### Android (`proxycore-android` — v3.3.1, Gradle Multi-Module, minSdk 24)

#### Cách 1: Gradle multi-module nội bộ, Maven Local (`publishToMavenLocal`) hoặc GitHub Packages
GitHub Packages bắt buộc xác thực, kể cả khi chỉ đọc. Thêm repository vào `settings.gradle.kts` (token cần quyền `read:packages`):
```kotlin
dependencyResolutionManagement {
    repositories {
        maven {
            url = uri("https://maven.pkg.github.com/Erul98/proxycore-internal")
            credentials {
                username = providers.gradleProperty("gpr.user").orNull ?: System.getenv("GITHUB_ACTOR")
                password = providers.gradleProperty("gpr.key").orNull ?: System.getenv("GITHUB_TOKEN")
            }
        }
    }
}
```

> CI không chạy `publish`; gói trên GitHub Packages phải được đẩy thủ công bằng `./gradlew publish` (cần `GITHUB_ACTOR` + `GITHUB_TOKEN` có quyền `write:packages`).

```kotlin
// Nếu dùng từ Maven Local / GitHub Packages (io.github.erul98):
dependencies {
    debugImplementation("io.github.erul98:proxycore-debug:3.3.1")
    releaseImplementation("io.github.erul98:proxycore-no-op:3.3.1")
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
     > ⚠️ DMG build từ CI **chưa ký Developer ID và chưa notarize**, Gatekeeper sẽ chặn lần mở đầu. Chuột phải `ProxyCore.app` → **Open**, hoặc chạy `xattr -dr com.apple.quarantine /Applications/ProxyCore.app`.
   - **Single binary CLI:** Tải `proxycore-darwin-arm64`, `proxycore-darwin-amd64`, hoặc `proxycore-windows-amd64.exe` từ GitHub Releases và chạy trực tiếp — trình duyệt tự mở `http://127.0.0.1:8081`.
2. **Kết nối điện thoại (Zero-Cert)**: lần đầu mỗi thiết bị phải **quét QR trong Connect & Certs** để ghép cặp (QR chứa khóa; SDK chỉ gửi dữ liệu cho Hub giữ khóa đó). Desktop UI và REST API chỉ mở từ chính máy chạy Hub. Hub vẫn nhận SDK đời cũ (chưa hỗ trợ ghép cặp) nếu chạy với `--allow-unpaired`, nhưng lưu lượng của chúng không được xác thực.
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
