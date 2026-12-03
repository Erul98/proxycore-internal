#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MACOS_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
REPO_ROOT="$(cd "${MACOS_DIR}/../.." && pwd)"

UI_DIR="${REPO_ROOT}/ui"
ENGINE_DIR="${REPO_ROOT}/engine"
OUT_DIR="${MACOS_DIR}/ProxyCoreMac/Resources"
OUT_BIN="${OUT_DIR}/proxycore-engine"

for tool in npm go lipo; do
  if ! command -v "${tool}" >/dev/null 2>&1; then
    echo "error: Required tool '${tool}' not found in PATH." >&2
    exit 1
  fi
done

echo "==> [1/4] Building embedded Web UI..."
cd "${UI_DIR}"
if [[ ! -d node_modules ]]; then
  npm install
fi
npm run build

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

ARM64_BIN="${TMP_DIR}/proxycore-darwin-arm64"
AMD64_BIN="${TMP_DIR}/proxycore-darwin-amd64"

echo "==> [2/4] Building Go engine (darwin/arm64)..."
cd "${ENGINE_DIR}"
go mod tidy
CGO_ENABLED=0 GOOS=darwin GOARCH=arm64 go build -trimpath -ldflags="-s -w" -o "${ARM64_BIN}" ./cmd/proxycore

echo "==> [3/4] Building Go engine (darwin/amd64)..."
CGO_ENABLED=0 GOOS=darwin GOARCH=amd64 go build -trimpath -ldflags="-s -w" -o "${AMD64_BIN}" ./cmd/proxycore

echo "==> [4/4] Creating universal Mach-O binary..."
mkdir -p "${OUT_DIR}"
lipo -create "${ARM64_BIN}" "${AMD64_BIN}" -output "${OUT_BIN}"
chmod +x "${OUT_BIN}"

lipo -info "${OUT_BIN}"
ls -lh "${OUT_BIN}"
