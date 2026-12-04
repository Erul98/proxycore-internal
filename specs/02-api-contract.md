# ProxyCore Hybrid v3.3.1 — API & Protocol Contract

> **Single Source of Truth**: Mọi struct/interface/model và tên event across Go (`engine/`), TypeScript (`ui/`), Swift (`ProxyCoreKit`), và Kotlin (`proxycore-debug`) **BẮT BUỘC** khớp 100% tài liệu này.

---

## 1. Network & Discovery Configuration
* **Desktop Hub REST & WebSocket Port:** `8081` (bind `0.0.0.0:8081` để nhận kết nối từ mạng LAN).
* **Fallback MITM Proxy Port:** `8888` (bind `0.0.0.0:8888`).
* **mDNS / Bonjour Service:**
  * Service Type: `_proxycore._tcp`
  * Domain: `local.`
  * TXT Records: `version=<EngineVersion>` (hiện là `3.3.1`, lấy từ `hub.EngineVersion`), `ws_port=8081`, `proxy_port=8888`, `os=darwin|windows`
* **QR Pairing URI:** `ws://<LAN_IP>:8081/ws/sdk-ingest?pk=<pairing key>`. QR này vừa ghép cặp vừa là đường dự phòng khi mạng chặn mDNS. SDK lưu `pk`, bỏ nó khỏi URL và **không bao giờ gửi `pk` qua mạng** (xem §3.0).

---

## 2. Core Data Schemas (JSON)

### 2.1. `DeviceInfo`
```json
{
  "id": "string (UUID cố định theo thiết bị)",
  "name": "string (VD: iPhone 16 Pro - QA Lan)",
  "platform": "ios | android | macos | windows",
  "osVersion": "string (VD: iOS 18.2, Android 15)",
  "appName": "string (VD: Co.op Online Staging)",
  "appVersion": "string (VD: 3.4.1 (204))",
  "connectedAt": 1733123456789
}
```

### 2.2. `TrafficFlow`
```json
{
  "id": "string (UUID v4)",
  "source": "ios-sdk | android-sdk | mitm",
  "device": { "...DeviceInfo (nullable nếu source == mitm)..." },
  "timestamp": 1733123456789,
  "method": "GET | POST | PUT | PATCH | DELETE | OPTIONS",
  "url": "https://api-staging.company.com/v1/cart/checkout",
  "host": "api-staging.company.com",
  "path": "/v1/cart/checkout",
  "status": 500,
  "durationMs": 312,
  "request": {
    "headers": { "Content-Type": "application/json" },
    "body": "string (UTF-8, cắt tối đa 1MB)",
    "contentType": "application/json",
    "sizeBytes": 128
  },
  "response": {
    "headers": { "Content-Type": "application/json" },
    "body": "string (UTF-8, cắt tối đa 1MB)",
    "contentType": "application/json",
    "sizeBytes": 256
  },
  "isMocked": false,
  "mockRuleId": "string | null"
}
```

**Header nhiều giá trị**: `headers` là map `tên → chuỗi`. Header lặp lại được nối như sau:
- `Set-Cookie`: nối bằng `\n` (mỗi cookie một dòng). Không dùng dấu phẩy vì `Expires=Wed, 04 Dec …` cũng chứa dấu phẩy. iOS tách lại chuỗi Foundation đã gộp bằng dấu phẩy.
- `Cookie`: nối bằng `; `.
- Các header khác: nối bằng `, `.

#### Sensitive headers

Có hai lớp che, độc lập nhau:
- **Ở SDK iOS** (`RedactionPolicy`, mặc định `.default`, xem `04-mobile-sdk.md`): giá trị bị thay bằng `<redacted>` **trước khi** rời máy; UI không thể khôi phục. Muốn QC/dev xem và copy được token thật thì app khởi tạo với `redaction: .none` (hoặc policy tự chọn) trên bản build nội bộ. Android hiện chưa che ở SDK.
- **Ở UI** (mục này): chỉ che khi hiển thị; giá trị nhận được từ SDK vẫn copy được nguyên vẹn.

Danh sách dưới đây phải giống nhau ở `ui/src/utils/sensitiveHeaders.ts` và `ProxyCoreKit/SensitiveHeaders.swift`:
- Tên cố định (không phân biệt hoa thường): `authorization`, `proxy-authorization`, `cookie`, `set-cookie`, `x-api-key`, `x-auth-token`, `x-access-token`, `x-refresh-token`, `x-csrf-token`, `x-xsrf-token`.
- Hoặc tên chứa một trong: `auth`, `token`, `cookie`, `session`, `secret`, `apikey` / `api-key` / `api_key`, `signature`, `csrf`, `xsrf`.
- Ngoại lệ (không nhạy cảm): `www-authenticate`, `proxy-authenticate`, `:authority`.

Quy tắc hiển thị và copy (web + iOS):

| Thao tác | Hành vi |
| :--- | :--- |
| Hiển thị | Mặc định che (`••••••••`). Một nút Reveal áp dụng cho cả Request và Response, giữ trong phiên (không lưu xuống đĩa). |
| Copy một dòng | Luôn copy **giá trị gốc** (chỉ value). Header có scheme (`Bearer`, `Basic`, `Token`, `Digest`, `JWT`) có thêm "Copy token" (bỏ scheme). iOS: long-press → Copy value / Copy as header line / Copy token only. |
| Copy All headers (iOS), Copy cURL | Giá trị gốc, vì mục đích là chạy lại request. |
| Copy Jira | Mặc định thay bằng `<redacted>` (giữ scheme: `Bearer <redacted>`). Web: nút "Secrets hidden / Secrets in Jira"; iOS: long-press "Copy Jira with secrets". Phím tắt `⌘⇧J` luôn che. |

### 2.3. `MapLocalRule`
```json
{
  "id": "string (UUID v4)",
  "name": "string (VD: Bypass Checkout 500)",
  "enabled": true,
  "method": "ANY | GET | POST | PUT | PATCH | DELETE | OPTIONS",
  "urlPattern": "string (Regex hoặc substring match, VD: /v1/cart/checkout)",
  "statusCode": 200,
  "responseHeaders": {
    "Content-Type": "application/json"
  },
  "responseBody": "{\"success\": true, \"mocked\": true}",
  "delayMs": 0
}
```

### 2.4. `SystemInfo`
```json
{
  "os": "darwin | windows",
  "arch": "arm64 | amd64",
  "lanIp": "192.168.1.42",
  "wsUrl": "ws://192.168.1.42:8081/ws/sdk-ingest",
  "proxyPort": 8888,
  "systemProxyEnabled": false,
  "certInstalled": false,
  "sandboxed": false,
  "certPath": "/Users/qa/.proxycore/ca.crt",
  "pairingUrl": "ws://192.168.1.42:8081/ws/sdk-ingest?pk=3f9c…",
  "pairingRequired": true
}
```

* `sandboxed`: `true` khi engine chạy trong App Sandbox của app macOS (không tự bật System Proxy / cài cert được).
* `certPath`: đường dẫn tuyệt đối tới `ca.crt` trong `--data-dir`.
* `pairingUrl`: `wsUrl` + `?pk=<pairing key>`, là nội dung mã QR trên Desktop. Khóa nằm trong `<data-dir>/pairing.key` (quyền `0600`, sinh ngẫu nhiên 128-bit ở lần chạy đầu). Chỉ trả cho request từ chính máy này (§4.1).
* `pairingRequired`: `true` khi Hub bắt buộc handshake ghép cặp.
```

### 2.5. `WSMessage` Envelope
```json
{
  "type": "flow.captured",
  "timestamp": 1733123456789,
  "payload": {}
}
```

---

## 3. WebSocket Events

### 3.0. SDK pairing handshake (`/ws/sdk-ingest`)
Mục tiêu: SDK không gửi gì (thông tin thiết bị, flow) cho một máy chỉ *quảng bá* `_proxycore._tcp` trên LAN, và Hub không nhận flow từ thiết bị chưa ghép cặp. Khóa `pk` không bao giờ đi qua mạng.

1. SDK chỉ quay số khi đã có `pk` (quét QR / dán pairing URL). URL quay số: `ws://<host>:<port>/ws/sdk-ingest?cnonce=<16 byte hex ngẫu nhiên>`.
2. Hub gửi frame đầu tiên `AUTH_CHALLENGE` `{ "hubNonce": "<hex>", "hubProof": "<hex>" }`.
3. SDK kiểm `hubProof`. Sai → đóng socket, trạng thái "Pairing failed", **không reconnect**, không gửi gì thêm. Đúng → gửi `AUTH_RESPONSE` `{ "sdkProof": "<hex>" }`, rồi mới `DEVICE_HELLO`, flow trong hàng đợi, `HEARTBEAT`.
4. Hub kiểm `sdkProof`. Trước khi xác thực xong, mọi frame khác `AUTH_RESPONSE` hoặc proof sai → đóng với close code `4401`, reason `pairing rejected`. Không có `cnonce` → đóng `4401` `pairing required` (trừ khi Hub chạy `--allow-unpaired` / `PROXYCORE_ALLOW_UNPAIRED=true`). Hết `10s` mà chưa có proof → đóng.

Công thức (UTF-8, hex chữ thường):
* `hubProof = HMAC-SHA256(key = pk, msg = "proxycore-hub|" + cnonce + "|" + hubNonce)`
* `sdkProof = HMAC-SHA256(key = pk, msg = "proxycore-sdk|" + cnonce + "|" + hubNonce)`

Vector kiểm thử dùng chung (Go, Swift, Kotlin): `pk = 0123456789abcdef0123456789abcdef`, `cnonce = cnonce-1`, `hubNonce = hnonce-1` → `hubProof = 8ffc9e33c868e8d298b7a638f0890aeeb0e5502a54a9ad59b11b9bd3572bfe07`, `sdkProof = b1b3fa5379d5f6476fa6bbaa8a94c492f14805888436928a721a474c2f785d9d`.

Giới hạn: kênh vẫn là `ws://` không mã hóa; handshake chặn Hub giả mạo chủ động, không chặn người nghe lén thụ động trên cùng Wi-Fi. SDK iOS mặc định ẩn header/khóa nhạy cảm trước khi gửi (spec 04).

### 3.1. SDK Ingest Channel (`/ws/sdk-ingest`)
| Direction | `type` | `payload` | Notes |
| :--- | :--- | :--- | :--- |
| Hub -> SDK | `AUTH_CHALLENGE` | `{ "hubNonce": "...", "hubProof": "..." }` | Frame đầu tiên của mọi kết nối (§3.0) |
| SDK -> Hub | `AUTH_RESPONSE` | `{ "sdkProof": "..." }` | Gửi sau khi SDK kiểm `hubProof`; trước đó SDK không gửi gì khác |
| SDK -> Hub | `DEVICE_HELLO` | `DeviceInfo` | Đăng ký thiết bị; Hub trả ngay `SYNC_RULES` (chấp nhận alias `device.hello`) |
| SDK -> Hub | `FLOW_CAPTURED` | `TrafficFlow` | Lưu vào RingBuffer & broadcast `FLOW_NEW` tới UI (chấp nhận alias `flow.captured`) |
| SDK -> Hub | `HANDOFF_FOCUS` | `TrafficFlow` \| `{ "flowId": "..." }` | QA bấm "Send to Desktop"; upsert vào RingBuffer & broadcast `HANDOFF_HIGHLIGHT` tới UI |
| SDK -> Hub | `HEARTBEAT` | `{ "deviceId": "..." }` | Giữ kết nối & cập nhật trạng thái online |
| Hub -> SDK | `SYNC_RULES` | `{ "rules": MapLocalRule[] }` | Gửi ngay khi `DEVICE_HELLO` và sau mỗi lần CRUD rule |
| Hub -> SDK | `ACK` | `{ "refType": "...", "ok": true }` | Chỉ gửi sau `DEVICE_HELLO`, `HANDOFF_FOCUS` và `HEARTBEAT` (không gửi sau `FLOW_CAPTURED`) |

### 3.2. Desktop UI Channel (`/ws/ui`)
| Direction | `type` | `payload` | Notes |
| :--- | :--- | :--- | :--- |
| Hub -> UI | `INIT_STATE` | `{ "devices": DeviceInfo[], "flows": TrafficFlow[], "rules": MapLocalRule[] }` | Gửi ngay khi UI mở kết nối `/ws/ui` |
| Hub -> UI | `FLOW_NEW` | `TrafficFlow` | Stream flow mới real-time |
| Hub -> UI | `HANDOFF_HIGHLIGHT` | `TrafficFlow` | Highlight + tự động chọn flow được gửi từ thiết bị |
| Hub -> UI | `FLOWS_CLEARED` | `{}` | Khi user nhấn Clear (`POST /api/flows/clear`) |
| Hub -> UI | `DEVICE_CONNECTED` | `DeviceInfo` | Thiết bị mới kết nối |
| Hub -> UI | `DEVICE_DISCONNECTED` | `{ "deviceId": "..." }` | Thiết bị ngắt kết nối |
| Hub -> UI | `SYNC_RULES` | `{ "rules": MapLocalRule[] }` | Đồng bộ rule sau CRUD |
| UI -> Hub | `PING` | `{}` | Keepalive ping |
| Hub -> UI | `PONG` | `{}` | Keepalive pong |

### 3.3. Event Aliases (tương thích ngược)
Hub chấp nhận cả tên có dấu chấm cho các event nhận vào; tên chuẩn (viết hoa) luôn được dùng khi Hub gửi đi. SDK iOS/Android hiện gửi tên chuẩn.

| Tên chuẩn | Alias |
| :--- | :--- |
| `DEVICE_HELLO` | `device.hello` |
| `FLOW_CAPTURED` | `flow.captured` |
| `HANDOFF_FOCUS` | `flow.handoff` |
| `HEARTBEAT` | `heartbeat` |
| `PING` / `PONG` | `ping` / `pong` |
| `SYNC_RULES` | `rules.sync` (SDK), `rules.updated` (UI) |
| `INIT_STATE` | `init.snapshot` |
| `FLOW_NEW` / `FLOWS_CLEARED` | `flow.new` / `flows.cleared` |
| `DEVICE_CONNECTED` / `DEVICE_DISCONNECTED` | `device.connected` / `device.disconnected` |

### 3.4. Keepalive
* Hub gửi WebSocket ping frame mỗi **25s** trên cả hai kênh.
* Read deadline **60s**: client không gửi gì (kể cả pong frame) trong 60s sẽ bị ngắt kết nối.

---

## 4. REST API Endpoints

| Method | Path | Description |
| :--- | :--- | :--- |
| `GET` | `/api/system/info` | Trả về `SystemInfo` |
| `POST` | `/api/system/proxy` | Body `{"enabled": true\|false}` bật/tắt OS System Proxy `:8888` (alias: `/enable`, `/disable`). Trả `{"systemProxyEnabled": bool}` |
| `GET` | `/api/cert` | Tải Root CA PEM (`application/x-x509-ca-cert`) (alias: `/api/system/ca.crt`) |
| `POST` | `/api/cert/install` | Cài Root CA vào OS trust store (`security` / `certutil -addstore -user Root`) (alias: `/api/system/cert/install`). Trả `{"certInstalled": true}` |
| `GET` | `/api/devices` | Danh sách `DeviceInfo[]` |
| `GET` | `/api/flows` | Danh sách flows (query: `deviceId`, `host`, `search`, `limit`) |
| `GET` | `/api/flows/{id}` | Chi tiết một `TrafficFlow` (`404` nếu không tồn tại) |
| `POST` | `/api/flows/clear` | Xóa toàn bộ RingBuffer & broadcast `FLOWS_CLEARED` (alias: `DELETE /api/flows`). Trả `{"cleared": true}` |
| `GET` | `/api/rules` | Danh sách `MapLocalRule[]` |
| `POST` | `/api/rules` | Tạo `MapLocalRule` (`201`) & sync SDKs + UI |
| `PUT` | `/api/rules/{id}` | Cập nhật `MapLocalRule` & sync SDKs + UI (`404` nếu không có rule) |
| `DELETE` | `/api/rules/{id}` | Xóa `MapLocalRule` & sync SDKs + UI. Trả `{"deleted": true, "id": "..."}` (`404` nếu không có rule) |

### 4.1. Lỗi, bảo mật & CORS
* Mọi lỗi trả JSON `{"error": "<message>"}` với mã `400` (payload sai), `404` (không tìm thấy) hoặc `500`.
* Đường dẫn `/api/*` không tồn tại trả `404` dạng JSON (`{"error": "API endpoint not found"}`), không rơi về trang UI.
* **Chỉ máy local** (`hub.LocalOnly`): Desktop UI, `/ws/ui` và mọi `/api/*` chỉ nhận request từ loopback (`127.0.0.1`, `::1`) và, nếu có header `Origin`, chỉ từ trang `localhost` / `127.0.0.1` / `[::1]`. Máy khác trong LAN hoặc trang web lạ mở trong trình duyệt nhận `403`. Ngoại lệ đi được từ LAN: `/ws/sdk-ingest` (đã có handshake §3.0), `/api/cert` và `/api/system/ca.crt` (điện thoại tải Root CA cho MITM).
* CORS chỉ phản hồi `Access-Control-Allow-Origin` cho origin local (Vite dev server); preflight `OPTIONS` trả `204`.
