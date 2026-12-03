#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MACOS_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
REPO_ROOT="$(cd "${MACOS_DIR}/../.." && pwd)"

DEFAULT_APP="${REPO_ROOT}/dist/macos-direct/Build/Products/DirectRelease/ProxyCore.app"
APP_PATH="${1:-${DEFAULT_APP}}"
OUT_DMG="${2:-${REPO_ROOT}/dist/ProxyCore-Direct.dmg}"
DIRECT_ENTITLEMENTS="${MACOS_DIR}/ProxyCoreMac/Entitlements/ProxyCoreMac-Direct.entitlements"

if [[ ! -d "${APP_PATH}" ]]; then
  echo "error: ProxyCore.app not found at '${APP_PATH}'." >&2
  echo "Build it first with 'make mac-build-direct' or pass the .app path as \$1." >&2
  exit 1
fi

if [[ -n "${SIGNING_IDENTITY:-}" ]]; then
  echo "==> Re-signing helper and app with '${SIGNING_IDENTITY}'..."
  HELPER_BIN="${APP_PATH}/Contents/Helpers/proxycore-engine"
  if [[ -f "${HELPER_BIN}" ]]; then
    /usr/bin/codesign --force --options runtime --timestamp --sign "${SIGNING_IDENTITY}" "${HELPER_BIN}"
  fi
  /usr/bin/codesign --force --options runtime --timestamp \
    --entitlements "${DIRECT_ENTITLEMENTS}" \
    --sign "${SIGNING_IDENTITY}" "${APP_PATH}"
  /usr/bin/codesign --verify --deep --strict --verbose=2 "${APP_PATH}"
fi

STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "${STAGE_DIR}"' EXIT

echo "==> Staging ProxyCore.app into DMG layout..."
ditto "${APP_PATH}" "${STAGE_DIR}/ProxyCore.app"
ln -s /Applications "${STAGE_DIR}/Applications"

mkdir -p "$(dirname "${OUT_DMG}")"
rm -f "${OUT_DMG}"

echo "==> Creating compressed DMG at '${OUT_DMG}'..."
hdiutil create \
  -volname "ProxyCore" \
  -srcfolder "${STAGE_DIR}" \
  -ov \
  -format UDZO \
  "${OUT_DMG}"

if [[ -n "${SIGNING_IDENTITY:-}" ]]; then
  echo "==> Signing DMG with '${SIGNING_IDENTITY}'..."
  /usr/bin/codesign --force --timestamp --sign "${SIGNING_IDENTITY}" "${OUT_DMG}"
fi

if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  echo "==> Submitting DMG for notarization (profile: ${NOTARY_PROFILE})..."
  xcrun notarytool submit "${OUT_DMG}" --keychain-profile "${NOTARY_PROFILE}" --wait
  xcrun stapler staple "${OUT_DMG}"
  xcrun stapler validate "${OUT_DMG}"
else
  echo ""
  echo "==> DMG ready: ${OUT_DMG}"
  echo "To Developer ID sign, notarize, and staple for public distribution:"
  echo "  SIGNING_IDENTITY=\"Developer ID Application: Your Name (TEAMID)\" \\"
  echo "  NOTARY_PROFILE=\"proxycore-notary\" \\"
  echo "  ${BASH_SOURCE[0]} \"${APP_PATH}\" \"${OUT_DMG}\""
  echo ""
  echo "Or manually submit an already-signed DMG:"
  echo "  xcrun notarytool store-credentials \"proxycore-notary\" --apple-id \"you@example.com\" --team-id \"TEAMID\" --password \"app-specific-password\""
  echo "  xcrun notarytool submit \"${OUT_DMG}\" --keychain-profile \"proxycore-notary\" --wait"
  echo "  xcrun stapler staple \"${OUT_DMG}\""
fi
