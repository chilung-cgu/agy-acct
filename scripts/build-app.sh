#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
MACOS_DIR="${REPO_ROOT}/macos"
OUT_DIR="${REPO_ROOT}/build"
APP_BUNDLE="${OUT_DIR}/AgyAcct.app"

UNIVERSAL=0
VERSION=""

usage() {
  cat <<'EOF'
Usage: build-app.sh [--universal] [--version <semver>]

Options:
  --universal        Build a universal macOS binary (arm64 + x86_64)
  --version <ver>    Override CFBundleShortVersionString in built Info.plist (e.g. 0.1.0 or v0.1.0)
  -h, --help         Show this help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --universal)
      UNIVERSAL=1
      shift
      ;;
    --version)
      if [[ $# -lt 2 || -z "${2}" ]]; then
        echo "Error: --version requires a value." >&2
        exit 1
      fi
      VERSION="${2#v}"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Error: unknown argument '$1'" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Error: build-app.sh only runs on macOS." >&2
  exit 1
fi

ARCH_ARGS=()
if [[ "${UNIVERSAL}" -eq 1 ]]; then
  ARCH_ARGS=(--arch arm64 --arch x86_64)
  echo "Building universal release binary (arm64 + x86_64) via SwiftPM..."
else
  echo "Building release binary via SwiftPM..."
fi

swift build --package-path "${MACOS_DIR}" -c release "${ARCH_ARGS[@]}"

BIN_PATH="$(swift build --package-path "${MACOS_DIR}" -c release "${ARCH_ARGS[@]}" --show-bin-path)/AgyAcctApp"
if [[ ! -x "${BIN_PATH}" ]]; then
  echo "Error: compiled binary not found at ${BIN_PATH}" >&2
  exit 1
fi

rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"

cp "${BIN_PATH}" "${APP_BUNDLE}/Contents/MacOS/AgyAcctApp"
chmod 0755 "${APP_BUNDLE}/Contents/MacOS/AgyAcctApp"

if [[ "${UNIVERSAL}" -eq 1 ]]; then
  LIPO_OUT="$(lipo -info "${APP_BUNDLE}/Contents/MacOS/AgyAcctApp")"
  echo "Binary architectures: ${LIPO_OUT}"
  if [[ "${LIPO_OUT}" != *"arm64"* || "${LIPO_OUT}" != *"x86_64"* ]]; then
    echo "Error: universal build missing expected architectures: ${LIPO_OUT}" >&2
    exit 1
  fi
fi

cp "${REPO_ROOT}/cli/agy-acct" "${APP_BUNDLE}/Contents/Resources/agy-acct"
chmod 0755 "${APP_BUNDLE}/Contents/Resources/agy-acct"

cp "${MACOS_DIR}/Resources/Info.plist" "${APP_BUNDLE}/Contents/Info.plist"
if [[ -n "${VERSION}" ]]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${VERSION}" "${APP_BUNDLE}/Contents/Info.plist"
fi

echo "Signing bundle with ad-hoc signature..."
codesign --force --deep --sign - "${APP_BUNDLE}"
codesign --verify --deep --strict "${APP_BUNDLE}"

echo "Built and verified: ${APP_BUNDLE}"
echo "Launch with: open \"${APP_BUNDLE}\""
