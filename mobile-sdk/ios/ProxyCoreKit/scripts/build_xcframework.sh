#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KIT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
ROOT_DIR="$(cd "$KIT_DIR/../../.." && pwd)"
PROJECT_PATH="$KIT_DIR/XCFrameworkProject/ProxyCoreKit.xcodeproj"
BUILD_ROOT="/tmp/proxycore-xcframework-build"
DIST_DIR="$ROOT_DIR/dist"
OUT_XCFW="$DIST_DIR/ProxyCoreKit.xcframework"
OUT_ZIP="$DIST_DIR/ProxyCoreKit.xcframework.zip"

rm -rf "$BUILD_ROOT" "$OUT_XCFW" "$OUT_ZIP"
mkdir -p "$BUILD_ROOT" "$DIST_DIR"

echo "==> Archiving iOS Device slice (arm64)..."
xcodebuild archive \
  -project "$PROJECT_PATH" \
  -scheme ProxyCoreKit \
  -configuration Release \
  -destination "generic/platform=iOS" \
  -archivePath "$BUILD_ROOT/ProxyCoreKit-iOS.xcarchive" \
  -derivedDataPath "$BUILD_ROOT/derived" \
  SKIP_INSTALL=NO \
  BUILD_LIBRARY_FOR_DISTRIBUTION=YES \
  CODE_SIGNING_ALLOWED=NO \
  SWIFT_ACTIVE_COMPILATION_CONDITIONS="DEBUG"

echo "==> Archiving iOS Simulator slice (arm64 + x86_64)..."
xcodebuild archive \
  -project "$PROJECT_PATH" \
  -scheme ProxyCoreKit \
  -configuration Release \
  -destination "generic/platform=iOS Simulator" \
  -archivePath "$BUILD_ROOT/ProxyCoreKit-Simulator.xcarchive" \
  -derivedDataPath "$BUILD_ROOT/derived" \
  SKIP_INSTALL=NO \
  BUILD_LIBRARY_FOR_DISTRIBUTION=YES \
  CODE_SIGNING_ALLOWED=NO \
  ONLY_ACTIVE_ARCH=NO \
  SWIFT_ACTIVE_COMPILATION_CONDITIONS="DEBUG"

echo "==> Creating XCFramework..."
xcodebuild -create-xcframework \
  -framework "$BUILD_ROOT/ProxyCoreKit-iOS.xcarchive/Products/Library/Frameworks/ProxyCoreKit.framework" \
  -framework "$BUILD_ROOT/ProxyCoreKit-Simulator.xcarchive/Products/Library/Frameworks/ProxyCoreKit.framework" \
  -output "$OUT_XCFW"

echo "==> Zipping XCFramework..."
(cd "$DIST_DIR" && zip -qry "$(basename "$OUT_ZIP")" "$(basename "$OUT_XCFW")")
shasum -a 256 "$OUT_ZIP"

echo "==> Done: $OUT_XCFW"
