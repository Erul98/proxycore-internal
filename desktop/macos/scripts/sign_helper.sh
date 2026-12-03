#!/usr/bin/env bash
set -euo pipefail

HELPER_SRC="${SRCROOT}/ProxyCoreMac/Resources/proxycore-engine"
HELPER_DST_DIR="${BUILT_PRODUCTS_DIR}/${CONTENTS_FOLDER_PATH}/Helpers"
HELPER_DST="${HELPER_DST_DIR}/proxycore-engine"
HELPER_ENTITLEMENTS="${SRCROOT}/ProxyCoreMac/Entitlements/ProxyCoreEngine-Sandbox.entitlements"

if [[ ! -f "${HELPER_SRC}" ]]; then
  echo "error: Missing universal Go engine binary at '${HELPER_SRC}'. Run 'make mac-engine' or './desktop/macos/scripts/build_engine_universal.sh' first." >&2
  exit 1
fi

mkdir -p "${HELPER_DST_DIR}"
cp -f "${HELPER_SRC}" "${HELPER_DST}"
chmod +x "${HELPER_DST}"

if [[ "${CODE_SIGNING_ALLOWED:-YES}" == "NO" ]] || [[ -z "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]] || [[ "${EXPANDED_CODE_SIGN_IDENTITY:-}" == "-" ]]; then
  IDENTITY="-"
else
  IDENTITY="${EXPANDED_CODE_SIGN_IDENTITY}"
fi

CODESIGN_ARGS=(--force --sign "${IDENTITY}")

if [[ "${ENABLE_APP_SANDBOX:-NO}" == "YES" ]]; then
  CODESIGN_ARGS+=(--entitlements "${HELPER_ENTITLEMENTS}")
fi

if [[ "${IDENTITY}" != "-" ]] && [[ "${ENABLE_HARDENED_RUNTIME:-NO}" == "YES" ]]; then
  CODESIGN_ARGS+=(--options runtime --timestamp)
fi

echo "Signing helper '${HELPER_DST}' with identity '${IDENTITY}' (sandbox=${ENABLE_APP_SANDBOX:-NO}, hardened_runtime=${ENABLE_HARDENED_RUNTIME:-NO})"
/usr/bin/codesign "${CODESIGN_ARGS[@]}" "${HELPER_DST}"
/usr/bin/codesign --verify --strict "${HELPER_DST}"
