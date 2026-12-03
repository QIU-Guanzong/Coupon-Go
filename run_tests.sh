#!/usr/bin/env bash
# Portable pytest runner for Coupon GO! (macOS & Linux).
# Safely handles spaces, CJK characters, and '!' in parent directory paths.
# Usage: ./run_tests.sh [pytest args...]
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
API_DIR="$REPO_DIR/apps/api"
TMP_ROOT="${COUPON_GO_PYTEST_TMP:-$REPO_DIR/.pytest-tmp}"

mkdir -p "$TMP_ROOT"
export TMPDIR="$TMP_ROOT"
export COUPON_GO_ENV="${COUPON_GO_ENV:-dev}"
export APP_ENV="${APP_ENV:-$COUPON_GO_ENV}"
export SEED_ON_STARTUP="${SEED_ON_STARTUP:-0}"

resolve_python() {
  local candidate
  for candidate in \
    "${COUPON_GO_PYTHON:-}" \
    "$REPO_DIR/.venv/bin/python" \
    "$API_DIR/.venv/bin/python" \
    "/opt/homebrew/bin/python3.12" \
    "/opt/homebrew/bin/python3" \
    "/usr/local/bin/python3" \
    "$(command -v python3 2>/dev/null || true)"; do
    if [[ -n "$candidate" && -x "$candidate" ]]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

PYTHON_BIN="$(resolve_python)" || {
  echo "Error: python3 not found. Set COUPON_GO_PYTHON or create $REPO_DIR/.venv" >&2
  exit 1
}

cd "$API_DIR"
exec "$PYTHON_BIN" -m pytest "$@"
