# ProxyCore for macOS (`ProxyCoreMac`)

Native SwiftUI + `WKWebView` wrapper around the universal Go `proxycore-engine` helper binary, supporting two distribution channels:

1. **TestFlight / Mac App Store (`ProxyCoreMac-TestFlight` / `Release`)** — App Sandbox enabled (`com.apple.security.app-sandbox`, `network.server`, `network.client`, `files.user-selected.read-write`) with sandbox-inherited helper (`com.apple.security.inherit`).
2. **Direct Distribution `.dmg` (`ProxyCoreMac-Direct` / `DirectRelease`)** — Hardened Runtime enabled, App Sandbox disabled (`ProxyCoreMac-Direct.entitlements`), allowing `networksetup` and `security add-trusted-cert` system proxy/CA automation.

---

## Prerequisites

- macOS 13.0+ SDK / Xcode 16+
- Go toolchain (`go`), Node.js (`npm`), and Apple Command Line Tools (`lipo`, `codesign`, `hdiutil`, `xcrun`)

---

## 1. Build the Universal Go Engine

Builds the embedded React UI (`ui/`) and compiles `proxycore` for `darwin/arm64` and `darwin/amd64` with `CGO_ENABLED=0`, combining them via `lipo` into `ProxyCoreMac/Resources/proxycore-engine`:

```bash
make mac-engine
# or directly:
./desktop/macos/scripts/build_engine_universal.sh
```

Xcode's **"Embed & Sign ProxyCore Go Engine"** Run Script phase (`scripts/sign_helper.sh`) copies this binary into `ProxyCore.app/Contents/Helpers/proxycore-engine` and signs it with the active build identity and sandbox entitlements (when `ENABLE_APP_SANDBOX=YES`).

---

## 2. TestFlight / Mac App Store Archive & Upload

1. Build the universal Go engine first:
   ```bash
   make mac-engine
   ```
2. Verify a local TestFlight-configured build:
   ```bash
   make mac-build-testflight
   ```
3. Archive in Xcode or via `xcodebuild`:
   - Open `desktop/macos/ProxyCoreMac.xcodeproj`
   - Select the **`ProxyCoreMac-TestFlight`** scheme and **Any Mac (Apple Silicon, Intel)** destination
   - Choose **Product → Archive** (uses `Release` configuration with `ProxyCoreMac-Sandbox.entitlements`)
   - Or from CLI:
     ```bash
     xcodebuild -project desktop/macos/ProxyCoreMac.xcodeproj \
       -scheme ProxyCoreMac-TestFlight \
       -configuration Release \
       -archivePath dist/ProxyCore-TestFlight.xcarchive \
       archive
     ```
4. In Xcode Organizer, click **Distribute App → App Store Connect → Upload** (for TestFlight or Mac App Store review).

---

## 3. Direct `.dmg` Build, Signing & Notarization

1. Build the universal engine, `DirectRelease` app, and compressed `.dmg`:
   ```bash
   make mac-dmg
   ```
   Output: `dist/ProxyCore-Direct.dmg`.

2. Store your App Store Connect API / Notary credentials once in Keychain:
   ```bash
   xcrun notarytool store-credentials "proxycore-notary" \
     --apple-id "you@example.com" \
     --team-id "YOUR_TEAM_ID" \
     --password "xxxx-xxxx-xxxx-xxxx"
   ```

3. Re-sign with your **Developer ID Application** certificate, package, notarize, and staple:
   ```bash
   SIGNING_IDENTITY="Developer ID Application: Your Name (YOUR_TEAM_ID)" \
   NOTARY_PROFILE="proxycore-notary" \
   ./desktop/macos/scripts/package_direct_dmg.sh \
     dist/macos-direct/Build/Products/DirectRelease/ProxyCore.app \
     dist/ProxyCore-Direct.dmg
   ```

4. Verify Gatekeeper acceptance before publishing:
   ```bash
   spctl -a -t open --context context:primary-signature -v dist/ProxyCore-Direct.dmg
   ```
