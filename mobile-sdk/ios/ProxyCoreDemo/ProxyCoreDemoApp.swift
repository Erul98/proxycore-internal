import SwiftUI
import ProxyCoreKit

@main
struct ProxyCoreDemoApp: App {
    init() {
        ProxyCore.start(
            appName: "ProxyCore iOS Demo",
            appVersion: "3.1.0",
            enableShakeInspector: true
        )
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
