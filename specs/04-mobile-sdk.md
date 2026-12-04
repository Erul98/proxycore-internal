# Spec 04 — Mobile SDKs (`mobile-sdk/`)

Both mobile SDKs operate **without Root CA installation or Wi-Fi proxy configuration** in debug builds by intercepting HTTP clients inside the app process, evaluating Map Local rules in RAM, and streaming `TrafficFlow` payloads (`1 MB` UTF-8 body cap) to the Go Desktop Hub over WebSocket (`ws://<LAN_IP>:8081/ws/sdk-ingest`).

---

## 1. iOS SDK — `ProxyCoreKit` (`mobile-sdk/ios/ProxyCoreKit/`)
- **Language / Platform**: Swift 6.0 (`strict concurrency`), iOS 15+ (plus macOS 13+ host compatibility for `swift test`).
- **Zero Release Overhead**: All active interception, discovery, WebSocket streaming, and UI views are wrapped in `#if DEBUG`.
- **Components**:
  - `ProxyCore`: Thread-safe singleton entrypoint (`start`, `stop`, `configure(sessionConfiguration:)`, `connectManually(urlString:)`, `sendFlowToDesktop(_:)`).
  - `ProxyCoreURLProtocol`: `URLProtocol` subclass with loop-prevention (`X-ProxyCore-Handled`). Evaluates enabled `MapLocalRule`s in RAM (regex/substring + `delayMs`) before hitting network, emits `source: "ios-sdk"`, nested `request`/`response` (`sizeBytes`, UTF-8 capped at 1 MB).
  - `DesktopDiscovery`: Uses `Network.NWBrowser` for `_proxycore._tcp` (`local.`), reads `ws_port` TXT record (default `8081`), and resolves `ws://<host>:<port>/ws/sdk-ingest`.
  - `WebSocketClient`: `URLSessionWebSocketTask` with exponential backoff (`1s`..`30s`), offline queue, `device.hello`, `flow.captured`, `flow.handoff`, `rules.sync`, and `heartbeat`.
  - `Inspector/ShakeDetector.swift` + `InspectorSheetView.swift`: Shake-to-Open SwiftUI sheet with search, JSON Tree, manual `ws://...:8081/ws/sdk-ingest` connect bar, and **Send to Desktop** (`flow.handoff`).

---

## 2. Android SDK — Multi-Module Gradle (`mobile-sdk/android/`)
- **Modules**: `proxycore-debug` (`debugImplementation`) and `proxycore-no-op` (`releaseImplementation`, 0 KB overhead empty stub).
- **Components (`proxycore-debug`)**:
  - `ProxyCore`: Public entrypoint (`init`, `interceptor()`, `networkInterceptor()`, `connectManually`, `shutdown`, `getCapturedFlows`, `sendFlowToDesktop`).
  - `ProxyCoreInterceptor`: OkHttp `Interceptor` evaluating `MapLocalRule`s in RAM before `chain.proceed`, and calling `response.peekBody(1024 * 1024)` so downstream consumers never see a consumed stream. Emits `source: "android-sdk"` and nested `request`/`response`. As an application interceptor it cannot see `Cookie` (added by OkHttp's `BridgeInterceptor`) or headers from interceptors registered after it.
  - `ProxyCoreNetworkInterceptor` (optional, `addNetworkInterceptor`): records request headers as sent on the wire into a per-call `Request` tag; `ProxyCoreInterceptor` uses them for the flow. Records nothing on its own; no-op module ships a pass-through.
  - `DesktopDiscovery`: Android `NsdManager` discovering `_proxycore._tcp.` and reading `ws_port` TXT attribute (`8081`).
  - `WebSocketClient`: OkHttp `WebSocket` with exponential backoff (`1s`..`30s`), `device.hello`, `flow.captured`, `flow.handoff`, `rules.sync`, and `heartbeat`.
  - `ui/FloatingBubble`: Edge-snapping draggable overlay bubble that dims to 50% alpha after 3s idle and opens Quick Inspector with **Send to Desktop** (`flow.handoff`).
