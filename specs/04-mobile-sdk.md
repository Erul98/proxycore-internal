# Spec 04 — Mobile SDKs (`mobile-sdk/`)

Both mobile SDKs operate **without Root CA installation or Wi-Fi proxy configuration** in debug builds by intercepting HTTP clients inside the app process, evaluating Map Local rules in RAM, and streaming `TrafficFlow` payloads (`1 MB` UTF-8 body cap) to the Go Desktop Hub over WebSocket (`ws://<LAN_IP>:8081/ws/sdk-ingest`).

---

## 1. iOS SDK — `ProxyCoreKit` (`mobile-sdk/ios/ProxyCoreKit/`)
- **Language / Platform**: Swift 6.0 (`strict concurrency`), iOS 15+ (plus macOS 13+ host compatibility for `swift test`).
- **Inert until `start`**: nothing is compiled out with `#if DEBUG` (a prebuilt XCFramework cannot see the host app's flags). Until `ProxyCore.start(...)` runs there is no `URLProtocol` interception, no swizzling, no discovery and no socket; `ProxyCoreURLProtocol.canInit` returns `false` whenever ProxyCore is stopped. The host app decides which targets link the SDK and when to call `start` (e.g. from an Info.plist flag).
- **All sessions** (`interceptAllSessions`, default `true`): `start` swaps the `URLSessionConfiguration.default` / `.ephemeral` getters so every configuration created afterwards carries `ProxyCoreURLProtocol` (Alamofire `Session`, third-party SDKs). Sessions created before `start` are not affected; `configure(sessionConfiguration:)` still covers those. The SDK's own passthrough and WebSocket sessions strip the protocol.
- **Redaction** (`RedactionPolicy`, default `.default`): before a flow is stored or streamed, values of `Authorization`, `Proxy-Authorization`, `Cookie`, `Set-Cookie`, `X-Api-Key`, `X-Auth-Token`, `X-Access-Token`, `X-Refresh-Token` and of JSON / form / query keys `password`, `passcode`, `pin`, `otp`, `token`, `access_token`, `refresh_token`, `id_token`, `client_secret`, `secret`, `api_key` (and camel variants) become `<redacted>`. JSON is redacted structurally; JSON truncated at 1 MB by pattern. `.default(addingHeaderNames:keys:)` extends it; `.none` turns it off. The app itself still receives the real data.
- **Pairing**: `WebSocketClient` dials only with a stored pairing key and runs the handshake in specs/02 §3.0; `ProxyCore.unpair()` forgets the key.
- **Components**:
  - `ProxyCore`: Thread-safe singleton entrypoint with static API `start`, `stop`, `configure(sessionConfiguration:)`, `connectManually(urlString:)` / `connectManually(wsURL:)`, `connectToHub(rawInput:)`, `resetToAutoDiscovery()`, `normalizeWebSocketURL(_:)`; flow handoff is the instance method `ProxyCore.shared.sendFlowToDesktop(_:)`.
  - `ProxyCoreURLProtocol`: `URLProtocol` subclass with loop-prevention (`X-ProxyCore-Handled`). Evaluates enabled `MapLocalRule`s in RAM (regex/substring + `delayMs`) before hitting network, emits `source: "ios-sdk"`, nested `request`/`response` (`sizeBytes`, UTF-8 capped at 1 MB).
  - `DesktopDiscovery`: Uses `Network.NWBrowser` for `_proxycore._tcp` (`local.`), reads `ws_port` TXT record (default `8081`), and resolves `ws://<host>:<port>/ws/sdk-ingest`.
  - `WebSocketClient`: `URLSessionWebSocketTask` with exponential backoff (`1s`..`30s`), offline queue. Runs the pairing handshake (`AUTH_CHALLENGE` / `AUTH_RESPONSE`), then sends `DEVICE_HELLO`, `FLOW_CAPTURED`, `HANDOFF_FOCUS`, `HEARTBEAT`; receives `SYNC_RULES` and `ACK`.
  - `Inspector/ShakeDetector.swift` + `InspectorSheetView.swift`: Shake-to-Open SwiftUI sheet with search, JSON Tree, manual `ws://...:8081/ws/sdk-ingest` connect bar, and **Send to Desktop** (`HANDOFF_FOCUS`).

---

## 2. Android SDK — Multi-Module Gradle (`mobile-sdk/android/`)
- **Modules**: `proxycore-debug` (`debugImplementation`) and `proxycore-no-op` (`releaseImplementation`, 0 KB overhead empty stub).
- **Components (`proxycore-debug`)**:
  - `ProxyCore`: Public entrypoint (`init`, `interceptor()`, `networkInterceptor()`, `connectManually`, `shutdown`, `getCapturedFlows`, `clearCapturedFlows`, `sendFlowToDesktop`, `connectionStatus()`).
  - `ProxyCoreInterceptor`: OkHttp `Interceptor` evaluating `MapLocalRule`s in RAM before `chain.proceed`, and calling `response.peekBody(1024 * 1024)` so downstream consumers never see a consumed stream. Emits `source: "android-sdk"` and nested `request`/`response`. As an application interceptor it cannot see `Cookie` (added by OkHttp's `BridgeInterceptor`) or headers from interceptors registered after it.
  - `ProxyCoreNetworkInterceptor` (optional, `addNetworkInterceptor`): records request headers as sent on the wire into a per-call `Request` tag; `ProxyCoreInterceptor` uses them for the flow. Records nothing on its own; no-op module ships a pass-through.
  - `DesktopDiscovery`: Android `NsdManager` discovering `_proxycore._tcp.` and reading `ws_port` TXT attribute (`8081`).
  - `WebSocketClient`: OkHttp `WebSocket` with exponential backoff (`1s`..`30s`). Dials only with a stored pairing key (`ProxyCore.connectManually` stores `pk` from the QR URL in SharedPreferences; `ProxyCore.unpair()` clears it) and runs the handshake in specs/02 §3.0 first. Header/body redaction is not implemented on Android yet. Then sends `DEVICE_HELLO`, `FLOW_CAPTURED`, `HANDOFF_FOCUS`, `HEARTBEAT`; receives `SYNC_RULES` and `ACK`.
  - `ui/FloatingBubble`: Edge-snapping draggable overlay bubble that dims to 50% alpha after 3s idle and opens Quick Inspector with **Send to Desktop** (`HANDOFF_FOCUS`).
