#!/usr/bin/env bash
# 本机一键工具链检查、素材解包、Web 构建、双端发版与本地联调脚本
# 自动兼容含中文或感叹号（如 Claude开发/Coupon!Go）的工作区路径
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SOURCE_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
MOBILE_DIR="$SOURCE_DIR/apps/mobile"
API_DIR="$SOURCE_DIR/apps/api"

resolve_flutter() {
  local candidate
  for candidate in \
    "${FLUTTER_BIN:-}" \
    "${HOME}/Library/Developer/flutter-3.35.7/bin/flutter" \
    "/Users/c-gavin.yau/Library/Developer/flutter-3.35.7/bin/flutter" \
    "$(command -v flutter 2>/dev/null || true)" \
    "/opt/homebrew/bin/flutter" \
    "/usr/local/bin/flutter"; do
    if [[ -n "$candidate" && -x "$candidate" ]]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

resolve_python() {
  local candidate
  for candidate in \
    "${COUPON_GO_PYTHON:-}" \
    "$SOURCE_DIR/.venv/bin/python" \
    "$API_DIR/.venv/bin/python" \
    "/opt/homebrew/bin/python3.12" \
    "/opt/homebrew/bin/python3" \
    "$(command -v python3 2>/dev/null || true)"; do
    if [[ -n "$candidate" && -x "$candidate" ]]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

cmd="${1:-doctor}"
shift || true

case "$cmd" in
  doctor)
    echo "=== Coupon!Go 本机路径与环境自检 ==="
    echo "SOURCE_DIR : $SOURCE_DIR"
    echo "API_DIR    : $API_DIR"
    echo "MOBILE_DIR : $MOBILE_DIR"
    if py="$(resolve_python)"; then
      echo "PYTHON     : $py ($("$py" --version 2>&1))"
    else
      echo "PYTHON     : 未找到可执行 python3"
    fi
    if fl="$(resolve_flutter)"; then
      echo "FLUTTER    : $fl"
    else
      echo "FLUTTER    : 当前上下文未检测到可执行 flutter（可在终端指定 FLUTTER_BIN）"
    fi
    ;;
  unpack)
    py="$(resolve_python)"
    cd "$MOBILE_DIR"
    "$py" tools/unpack_assets.py
    ;;
  web-build)
    fl="$(resolve_flutter)"
    py="$(resolve_python)"
    cd "$MOBILE_DIR"
    "$py" tools/unpack_assets.py
    "$fl" pub get
    "$fl" build web --release --no-web-resources-cdn --dart-define=API_BASE_URL="${API_BASE_URL:-}" "$@"
    ;;
  release)
    exec "$SCRIPT_DIR/build_release_bundles.sh" "$@"
    ;;
  deploy)
    exec "$SCRIPT_DIR/deploy_remote_release.sh" "$@"
    ;;
  flutter-test)
    fl="$(resolve_flutter)"
    cd "$MOBILE_DIR"
    "$fl" test "$@"
    ;;
  api)
    py="$(resolve_python)"
    cd "$API_DIR"
    export APP_ENV="${APP_ENV:-dev}"
    export SEED_ON_STARTUP="${SEED_ON_STARTUP:-1}"
    if [[ -d "$MOBILE_DIR/build/web" && -z "${COUPON_WEB_DIR:-}" ]]; then
      export COUPON_WEB_DIR="$MOBILE_DIR/build/web"
    fi
    exec "$py" -m uvicorn app.main:app --reload --port "${PORT:-8000}" "$@"
    ;;
  test)
    exec "$SOURCE_DIR/run_tests.sh" "$@"
    ;;
  *)
    echo "用法: $0 {doctor|unpack|web-build|release|deploy|flutter-test|api|test} [参数...]" >&2
    exit 1
    ;;
esac
