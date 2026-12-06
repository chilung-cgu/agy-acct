#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
SRC_CLI="${REPO_ROOT}/cli/agy-acct"
DEST_DIR="${AGY_ACCT_BIN_DIR:-${HOME}/.local/bin}"
DEST_CLI="${DEST_DIR}/agy-acct"

if [[ ! -f "${SRC_CLI}" ]]; then
  echo "Error: CLI script not found at ${SRC_CLI}" >&2
  exit 1
fi

mkdir -p "${DEST_DIR}"
cp "${SRC_CLI}" "${DEST_CLI}"
chmod 0755 "${DEST_CLI}"
echo "Installed agy-acct to ${DEST_CLI}"

if [[ "${1:-}" == "--setup-aqua" ]]; then
  if [[ "$(uname -s)" == "Darwin" ]]; then
    "${DEST_CLI}" _setup-aqua
  else
    echo "Note: --setup-aqua is only needed on macOS; skipped on $(uname -s)."
  fi
fi

case ":${PATH}:" in
  *":${DEST_DIR}:"*) ;;
  *)
    echo "Warning: ${DEST_DIR} is not in your PATH."
    echo "Add this line to your ~/.zshrc or ~/.bashrc:"
    echo "  export PATH=\"${DEST_DIR}:\$PATH\""
    ;;
esac
