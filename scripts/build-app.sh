#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
MACOS_DIR="${REPO_ROOT}/macos"
OUT_DIR="${REPO_ROOT}/build"
APP_BUNDLE="${OUT_DIR}/AgyAcct.app"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Error: build-app.sh only runs on macOS." >&2
  exit 1
fi

echo "Building release binary via SwiftPM..."
swift build --package-path "${MACOS_DIR}" -c release

BIN_PATH="$(swift build --package-path "${MACOS_DIR}" -c release --show-bin-path)/AgyAcctApp"
if [[ ! -x "${BIN_PATH}" ]]; then
  echo "Error: compiled binary not found at ${BIN_PATH}" >&2
  exit 1
fi

rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"

cp "${BIN_PATH}" "${APP_BUNDLE}/Contents/MacOS/AgyAcctApp"
chmod 0755 "${APP_BUNDLE}/Contents/MacOS/AgyAcctApp"

cp "${REPO_ROOT}/cli/agy-acct" "${APP_BUNDLE}/Contents/Resources/agy-acct"
chmod 0755 "${APP_BUNDLE}/Contents/Resources/agy-acct"

cp "${MACOS_DIR}/Resources/Info.plist" "${APP_BUNDLE}/Contents/Info.plist"

echo "Signing bundle with ad-hoc signature..."
codesign --force --deep --sign - "${APP_BUNDLE}"
codesign --verify --deep --strict "${APP_BUNDLE}"

echo "Built and verified: ${APP_BUNDLE}"
echo "Launch with: open \"${APP_BUNDLE}\""
