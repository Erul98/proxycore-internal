# ProxyCore Hybrid v3.1 — API & Protocol Contract

> **Single Source of Truth**: Mọi struct/interface/model và tên event across Go (`engine/`), TypeScript (`ui/`), Swift (`ProxyCoreKit`), và Kotlin (`proxycore-debug`) **BẮT BUỘC** khớp 100% tài liệu này.

---

## 1. Network & Discovery Configuration
* **Desktop Hub REST & WebSocket Port:** `8081` (bind `0.0.0.0:8081` để nhận kết nối từ mạng LAN).
* **Fallback MITM Proxy Port:** `8888` (bind `0.0.0.0:8888`).
* **mDNS / Bonjour Service:**
  * Service Type: `_proxycore._tcp`
  * Domain: `local.`
  * TXT Records: `version=3.1`, `ws_port=8081`, `proxy_port=8888`, `os=darwin|windows`
* **QR Fallback URI (cho mạng chặn mDNS):** `ws://<LAN_IP>:8081/ws/sdk-ingest`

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

SDK gửi **giá trị gốc** của mọi header lên Hub; việc che chỉ diễn ra ở UI. Danh sách dưới đây phải giống nhau ở `ui/src/utils/sensitiveHeaders.ts` và `ProxyCoreKit/SensitiveHeaders.swift`:
- Tên cố định (không phân biệt hoa thường): `authorization`, `proxy-authorization`, `cookie`, `set-cookie`, `x-api-key`, `x-auth-token`, `x-access-token`, `x-refresh-token`, `x-csrf-token`, `x-xsrf-token`.
- Hoặc tên chứa một trong: `auth`, `token`, `cookie`, `session`, `secret`, `apikey` / `api-key` / `api_key`, `signature`, `csrf`, `xsrf`.
- Ngoại lệ (không nhạy cảm): `www-authenticate`, `proxy-authenticate`, `:authority`.

Quy tắc hiển thị và copy (web + iOS):

| Thao tác | Hành vi |
| :--- | :--- |
| Hiển thị | Mặc định che (`••••••••`). Một nút Reveal áp dụng cho cả Request và Response, giữ trong phiên (không lưu xuống đĩa). |
| Copy một dòng | Luôn copy **giá trị gốc** (chỉ value). Header có scheme (`Bearer`, `Basic`, `Token`, `Digest`, `JWT`) có thêm "Copy token" (bỏ scheme). iOS: long-press → Copy value / Copy as header line / Copy token only. |
| Copy All headers (iOS), Copy cURL | Giá trị gốc, vì mục đích là chạy lại request. |
| Copy Jira | Mặc định thay bằng `[REDACTED]` (giữ scheme: `Bearer [REDACTED]`). Web: nút "Secrets hidden / Secrets in Jira"; iOS: long-press "Copy Jira with secrets". Phím tắt `⌘⇧J` luôn che. |

### 2.3. `MapLocalRule`
```json
{
  "id": "string (UUID v4)",
  "name": "string (VD: Bypass Checkout 500)",
  "enabled": true,
  "method": "ANY | GET | POST | PUT | DELETE",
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
  "certInstalled": false
}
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

### 3.1. SDK Ingest Channel (`/ws/sdk-ingest`)
| Direction | `type` | `payload` | Notes |
| :--- | :--- | :--- | :--- |
| SDK -> Hub | `DEVICE_HELLO` | `DeviceInfo` | Đăng ký thiết bị; Hub trả ngay `SYNC_RULES` (chấp nhận alias `device.hello`) |
| SDK -> Hub | `FLOW_CAPTURED` | `TrafficFlow` | Lưu vào RingBuffer & broadcast `FLOW_NEW` tới UI (chấp nhận alias `flow.captured`) |
| SDK -> Hub | `HANDOFF_FOCUS` | `TrafficFlow` \| `{ "flowId": "..." }` | QA bấm "Send to Desktop"; upsert vào RingBuffer & broadcast `HANDOFF_HIGHLIGHT` tới UI |
| SDK -> Hub | `HEARTBEAT` | `{ "deviceId": "..." }` | Giữ kết nối & cập nhật trạng thái online |
| Hub -> SDK | `SYNC_RULES` | `{ "rules": MapLocalRule[] }` | Gửi ngay khi `DEVICE_HELLO` và sau mỗi lần CRUD rule |
| Hub -> SDK | `ACK` | `{ "refType": "...", "ok": true }` | Xác nhận nhận gói tin |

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

---

## 4. REST API Endpoints

| Method | Path | Description |
| :--- | :--- | :--- |
| `GET` | `/api/system/info` | Trả về `SystemInfo` |
| `POST` | `/api/system/proxy` | Body `{"enabled": true\|false}` bật/tắt OS System Proxy `:8888` (alias: `/enable`, `/disable`) |
| `GET` | `/api/cert` | Tải Root CA PEM (`application/x-x509-ca-cert`) (alias: `/api/system/ca.crt`) |
| `POST` | `/api/cert/install` | Cài Root CA vào OS trust store (`security` / `certutil -addstore -user Root`) (alias: `/api/system/cert/install`) |
| `GET` | `/api/devices` | Danh sách `DeviceInfo[]` |
| `GET` | `/api/flows` | Danh sách flows (query: `deviceId`, `host`, `search`, `limit`) |
| `GET` | `/api/flows/{id}` | Chi tiết một `TrafficFlow` |
| `POST` | `/api/flows/clear` | Xóa toàn bộ RingBuffer & broadcast `FLOWS_CLEARED` (alias: `DELETE /api/flows`) |
| `GET` | `/api/rules` | Danh sách `MapLocalRule[]` |
| `POST` | `/api/rules` | Tạo `MapLocalRule` (`201`) & sync SDKs + UI |
| `PUT` | `/api/rules/{id}` | Cập nhật `MapLocalRule` & sync SDKs + UI |
| `DELETE` | `/api/rules/{id}` | Xóa `MapLocalRule` & sync SDKs + UI |
