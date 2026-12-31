#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
CASK_FILE="${REPO_ROOT}/Casks/agy-acct.rb"
REPO_SLUG="chilung-cgu/agy-acct"

usage() {
  cat <<'EOF'
Usage: update-cask.sh [--cask <path>] <version> [zip-sha256]

Compute or apply the SHA-256 checksum for AgyAcct-v<version>-macos-universal.zip
and update Casks/agy-acct.rb cleanly.

Arguments:
  <version>       Release version (e.g. 0.3.0 or v0.3.0)
  [zip-sha256]    Optional 64-hex SHA-256 override. When omitted, checks:
                  1) dist/AgyAcct-v<version>-macos-universal.zip
                  2) dist/SHA256SUMS.txt
                  3) GitHub Release SHA256SUMS.txt or .zip for tag v<version>

Options:
  --cask <path>   Update an alternate cask file (default: Casks/agy-acct.rb)
  -h, --help      Show this help
EOF
}

POSITIONAL=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --cask)
      if [[ $# -lt 2 || -z "${2}" ]]; then
        echo "Error: --cask requires a path." >&2
        exit 1
      fi
      CASK_FILE="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -*)
      echo "Error: unknown option '$1'" >&2
      usage >&2
      exit 1
      ;;
    *)
      POSITIONAL+=("$1")
      shift
      ;;
  esac
done

if [[ ${#POSITIONAL[@]} -lt 1 || ${#POSITIONAL[@]} -gt 2 ]]; then
  usage >&2
  exit 1
fi

RAW_VERSION="${POSITIONAL[0]}"
VERSION="${RAW_VERSION#v}"
TAG="v${VERSION}"
SHA256="${POSITIONAL[1]:-}"

if [[ ! "${VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+([-.][0-9A-Za-z.]+)?$ ]]; then
  echo "Error: invalid version '${RAW_VERSION}' (expected semver like 0.3.0 or v0.3.0)." >&2
  exit 1
fi

if [[ ! -f "${CASK_FILE}" ]]; then
  echo "Error: cask file not found at ${CASK_FILE}" >&2
  exit 1
fi

sha256_file() {
  local target="$1"
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "${target}" | awk '{print $1}'
  elif command -v sha256sum >/dev/null 2>&1; then
    sha256sum "${target}" | awk '{print $1}'
  else
    echo "Error: neither shasum nor sha256sum is installed." >&2
    exit 1
  fi
}

extract_sha_from_sums() {
  local sums_file="$1"
  local asset_name="$2"
  awk -v asset="${asset_name}" '
    $2 == asset || $2 == ("*" asset) {
      print tolower($1)
      exit
    }
  ' "${sums_file}"
}

TMP_DIR=""
cleanup() {
  if [[ -n "${TMP_DIR}" && -d "${TMP_DIR}" ]]; then
    rm -rf "${TMP_DIR}"
  fi
}
trap cleanup EXIT

ASSET_NAME="AgyAcct-${TAG}-macos-universal.zip"
LOCAL_ZIP="${REPO_ROOT}/dist/${ASSET_NAME}"
LOCAL_SUMS="${REPO_ROOT}/dist/SHA256SUMS.txt"
SHA_SOURCE="argument"

if [[ -z "${SHA256}" ]]; then
  if [[ -f "${LOCAL_ZIP}" ]]; then
    SHA256="$(sha256_file "${LOCAL_ZIP}")"
    SHA_SOURCE="${LOCAL_ZIP}"
  elif [[ -f "${LOCAL_SUMS}" ]]; then
    SHA256="$(extract_sha_from_sums "${LOCAL_SUMS}" "${ASSET_NAME}")"
    if [[ -n "${SHA256}" ]]; then
      SHA_SOURCE="${LOCAL_SUMS}"
    fi
  fi
fi

if [[ -z "${SHA256}" ]]; then
  if ! command -v curl >/dev/null 2>&1; then
    echo "Error: ${LOCAL_ZIP} not found and curl is unavailable for GitHub Release lookup." >&2
    exit 1
  fi
  TMP_DIR="$(mktemp -d)"
  RELEASE_BASE="https://github.com/${REPO_SLUG}/releases/download/${TAG}"
  SUMS_URL="${RELEASE_BASE}/SHA256SUMS.txt"
  ZIP_URL="${RELEASE_BASE}/${ASSET_NAME}"

  if curl -fsSL "${SUMS_URL}" -o "${TMP_DIR}/SHA256SUMS.txt" 2>/dev/null; then
    SHA256="$(extract_sha_from_sums "${TMP_DIR}/SHA256SUMS.txt" "${ASSET_NAME}")"
    if [[ -n "${SHA256}" ]]; then
      SHA_SOURCE="${SUMS_URL}"
    fi
  fi

  if [[ -z "${SHA256}" ]]; then
    echo "Downloading ${ZIP_URL} to compute SHA-256..." >&2
    if curl -fsSL "${ZIP_URL}" -o "${TMP_DIR}/${ASSET_NAME}"; then
      SHA256="$(sha256_file "${TMP_DIR}/${ASSET_NAME}")"
      SHA_SOURCE="${ZIP_URL}"
    else
      echo "Error: could not find ${ASSET_NAME} locally in dist/ or on GitHub Release ${TAG}." >&2
      echo "Run './scripts/package-release.sh ${VERSION}' first, or pass [zip-sha256] explicitly." >&2
      exit 1
    fi
  fi
fi

SHA256="$(printf '%s' "${SHA256}" | tr '[:upper:]' '[:lower:]')"
if [[ ! "${SHA256}" =~ ^[0-9a-f]{64}$ ]]; then
  echo "Error: invalid SHA-256 checksum '${SHA256}' (expected 64 hex characters)." >&2
  exit 1
fi

PYTHON_BIN="/usr/bin/python3"
if [[ ! -x "${PYTHON_BIN}" ]]; then
  PYTHON_BIN="$(command -v python3 || true)"
fi
if [[ -z "${PYTHON_BIN}" ]]; then
  echo "Error: python3 is required to update ${CASK_FILE}." >&2
  exit 1
fi

"${PYTHON_BIN}" - "${CASK_FILE}" "${VERSION}" "${SHA256}" <<'PY'
import os
import re
import sys
import tempfile

cask_path, version, sha256 = sys.argv[1], sys.argv[2], sys.argv[3]
with open(cask_path, "r", encoding="utf-8") as fh:
    content = fh.read()

content, ver_count = re.subn(
    r'(?m)^([ \t]*version[ \t]+)"[^"]+"',
    lambda m: f'{m.group(1)}"{version}"',
    content,
)
if ver_count != 1:
    sys.exit(f"Error: expected 1 version stanza in {cask_path}, found {ver_count}")

content, sha_count = re.subn(
    r'(?m)^([ \t]*sha256[ \t]+)(?:"[^"]+"|:no_check)(?:[ \t]*#.*)?$',
    lambda m: f'{m.group(1)}"{sha256}"',
    content,
)
if sha_count != 1:
    sys.exit(f"Error: expected 1 sha256 stanza in {cask_path}, found {sha_count}")

cask_dir = os.path.dirname(os.path.abspath(cask_path))
fd, tmp_path = tempfile.mkstemp(prefix=".agy-acct-cask-", dir=cask_dir)
try:
    with os.fdopen(fd, "w", encoding="utf-8") as out:
        out.write(content)
    os.chmod(tmp_path, 0o644)
    os.replace(tmp_path, cask_path)
except Exception:
    if os.path.exists(tmp_path):
        os.unlink(tmp_path)
    raise
PY

if command -v ruby >/dev/null 2>&1; then
  ruby -c "${CASK_FILE}" >/dev/null
fi

echo "Updated ${CASK_FILE}"
echo "  version: ${VERSION}"
echo "  sha256:  ${SHA256}"
echo "  source:  ${SHA_SOURCE}"
