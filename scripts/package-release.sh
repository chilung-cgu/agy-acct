#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 || -z "${1}" ]]; then
  echo "Usage: package-release.sh <version>" >&2
  echo "Example: package-release.sh 0.1.0  (or v0.1.0)" >&2
  exit 1
fi

RAW_VERSION="$1"
VERSION="${RAW_VERSION#v}"
TAG="v${VERSION}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
DIST_DIR="${REPO_ROOT}/dist"
APP_BUNDLE="${REPO_ROOT}/build/AgyAcct.app"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Error: package-release.sh must run on macOS." >&2
  exit 1
fi

CLI_VERSION_OUTPUT="$(/usr/bin/python3 "${REPO_ROOT}/cli/agy-acct" --version)"
if [[ "${CLI_VERSION_OUTPUT}" != "agy-acct ${VERSION}" ]]; then
  echo "Error: CLI __version__ mismatch: expected 'agy-acct ${VERSION}', got '${CLI_VERSION_OUTPUT}'" >&2
  exit 1
fi

STAGE_ROOT="$(mktemp -d)"
cleanup() {
  rm -rf "${STAGE_ROOT}"
}
trap cleanup EXIT

echo "==> Building universal AgyAcct.app (${TAG})..."
"${SCRIPT_DIR}/build-app.sh" --universal --version "${VERSION}"

echo "==> Running isolated smoke test..."
SMOKE_HOME="${STAGE_ROOT}/smoke-home"
mkdir -p "${SMOKE_HOME}"
env HOME="${SMOKE_HOME}" XDG_CONFIG_HOME="${SMOKE_HOME}/.config" \
  "${APP_BUNDLE}/Contents/MacOS/AgyAcctApp" --smoke

mkdir -p "${DIST_DIR}"
rm -f \
  "${DIST_DIR}/AgyAcct-${TAG}-macos-universal.zip" \
  "${DIST_DIR}/AgyAcct-${TAG}-macos-universal.dmg" \
  "${DIST_DIR}/agy-acct-${TAG}-cli.tar.gz" \
  "${DIST_DIR}/SHA256SUMS.txt"

ZIP_PATH="${DIST_DIR}/AgyAcct-${TAG}-macos-universal.zip"
DMG_PATH="${DIST_DIR}/AgyAcct-${TAG}-macos-universal.dmg"
CLI_TAR_PATH="${DIST_DIR}/agy-acct-${TAG}-cli.tar.gz"

echo "==> Creating universal macOS zip archive..."
ditto -c -k --sequesterRsrc --keepParent "${APP_BUNDLE}" "${ZIP_PATH}"

echo "==> Creating universal macOS dmg image..."
DMG_STAGE="${STAGE_ROOT}/dmg-stage"
mkdir -p "${DMG_STAGE}"
ditto "${APP_BUNDLE}" "${DMG_STAGE}/AgyAcct.app"
ln -s /Applications "${DMG_STAGE}/Applications"
hdiutil create \
  -volname "AgyAcct ${TAG}" \
  -srcfolder "${DMG_STAGE}" \
  -ov \
  -format UDZO \
  "${DMG_PATH}"

echo "==> Creating cross-platform CLI tarball..."
CLI_PKG_NAME="agy-acct-${TAG}-cli"
CLI_STAGE="${STAGE_ROOT}/${CLI_PKG_NAME}"
mkdir -p "${CLI_STAGE}/cli" "${CLI_STAGE}/scripts"
cp "${REPO_ROOT}/cli/agy-acct" "${CLI_STAGE}/cli/agy-acct"
chmod 0755 "${CLI_STAGE}/cli/agy-acct"
cp "${REPO_ROOT}/scripts/install-cli.sh" "${CLI_STAGE}/scripts/install-cli.sh"
chmod 0755 "${CLI_STAGE}/scripts/install-cli.sh"
cp "${REPO_ROOT}/README.md" "${CLI_STAGE}/README.md"
cp "${REPO_ROOT}/README.zh-TW.md" "${CLI_STAGE}/README.zh-TW.md"
if [[ -f "${REPO_ROOT}/LICENSE" ]]; then
  cp "${REPO_ROOT}/LICENSE" "${CLI_STAGE}/LICENSE"
fi
tar -C "${STAGE_ROOT}" -czf "${CLI_TAR_PATH}" "${CLI_PKG_NAME}"

echo "==> Generating SHA256SUMS.txt..."
(
  cd "${DIST_DIR}"
  shasum -a 256 \
    "AgyAcct-${TAG}-macos-universal.dmg" \
    "AgyAcct-${TAG}-macos-universal.zip" \
    "agy-acct-${TAG}-cli.tar.gz" > SHA256SUMS.txt
)

echo "Release artifacts ready in ${DIST_DIR}:"
ls -lh "${DIST_DIR}"
