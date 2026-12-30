#!/usr/bin/env bash
# Coupon!Go 双端公网发布产物一键打包脚本（macOS / Linux 通用，兼容中文与 ! 目录名）
# 产物输出至：<仓库根目录>/work/release-YYYYMMDD-<short_rev>/
#   ├── preview-web/                 公网只读目录预览版静态目录 (/coupongo/)
#   ├── trial-web/                   模拟交互体验沙盒版静态目录 (/coupongo-trial/)
#   ├── package/
#   │   ├── coupongo-preview-<rev>.tar.gz
#   │   └── coupongo-trial-<rev>.tar.gz
#   └── package-receipt.jsonl        构建版本、SHA-256 与文件数收据
#
# 用法：
#   ./scripts/build_release_bundles.sh                  # 标准双端独立模式（preview=PUBLIC_DEMO, trial=PUBLIC_TRIAL）
#   ./scripts/build_release_bundles.sh --unified-trial  # 双路径均使用交互沙盒网关 (/coupongo-trial)
#   ./scripts/build_release_bundles.sh --skip-tests     # 跳过打包前 flutter test，直接构建
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SOURCE_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
PROJECT_ROOT="$(cd "${SOURCE_DIR}/.." && pwd)"
MOBILE_DIR="${SOURCE_DIR}/apps/mobile"

UNIFIED_TRIAL=0
RUN_TESTS=1
for arg in "$@"; do
  case "${arg}" in
    --unified-trial)
      UNIFIED_TRIAL=1
      ;;
    --skip-tests)
      RUN_TESTS=0
      ;;
    -h|--help)
      sed -n '2,15p' "${BASH_SOURCE[0]}"
      exit 0
      ;;
    *)
      echo "未知参数: ${arg}" >&2
      echo "可用参数: --unified-trial | --skip-tests | --help" >&2
      exit 2
      ;;
  esac
done

resolve_python() {
  local candidates=(
    "${COUPON_GO_PYTHON:-}"
    "${PYTHON_BIN:-}"
    "${SOURCE_DIR}/.venv/bin/python"
    "${SOURCE_DIR}/apps/api/.venv/bin/python"
    "/opt/homebrew/bin/python3.12"
    "/opt/homebrew/bin/python3"
    "$(command -v python3 2>/dev/null || true)"
  )
  for candidate in "${candidates[@]}"; do
    if [[ -n "${candidate}" && -x "${candidate}" ]]; then
      printf '%s\n' "${candidate}"
      return 0
    fi
  done
  echo "未找到可用的 Python3 解释器。" >&2
  exit 1
}

resolve_flutter() {
  local candidates=(
    "${FLUTTER_BIN:-}"
    "${HOME}/Library/Developer/flutter-3.35.7/bin/flutter"
    "/Users/c-gavin.yau/Library/Developer/flutter-3.35.7/bin/flutter"
    "$(command -v flutter 2>/dev/null || true)"
    "/opt/homebrew/bin/flutter"
    "/usr/local/bin/flutter"
  )
  for candidate in "${candidates[@]}"; do
    if [[ -n "${candidate}" && -x "${candidate}" ]]; then
      printf '%s\n' "${candidate}"
      return 0
    fi
  done
  echo "未找到可用的 Flutter SDK，请在系统终端运行或设置 FLUTTER_BIN。" >&2
  exit 1
}

PYTHON_EXE="$(resolve_python)"
FLUTTER_EXE="$(resolve_flutter)"

REV="$(git -C "${SOURCE_DIR}" rev-parse HEAD)"
SHORT_REV="$(git -C "${SOURCE_DIR}" rev-parse --short=7 HEAD)"
DIRTY_SUFFIX=""
if [[ -n "$(git -C "${SOURCE_DIR}" status --porcelain --untracked-files=no -- . ':!apps/mobile/ios/Flutter')" ]]; then
  DIRTY_SUFFIX="-local"
fi

DATE_TAG="$(date -u +%Y%m%d)"
BUILT_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
RELEASE_DIR="${RELEASE_OUT_DIR:-${PROJECT_ROOT}/work/release-${DATE_TAG}-${SHORT_REV}${DIRTY_SUFFIX}}"
PREVIEW_WEB_DIR="${RELEASE_DIR}/preview-web"
TRIAL_WEB_DIR="${RELEASE_DIR}/trial-web"
PACKAGE_DIR="${RELEASE_DIR}/package"

PUBLIC_ORIGIN="${PUBLIC_ORIGIN:-https://gavin.astock.top}"
PREVIEW_WEB_URL="${PUBLIC_WEB_URL:-${PUBLIC_ORIGIN}/coupongo}"
TRIAL_WEB_URL="${TRIAL_WEB_URL:-${PUBLIC_ORIGIN}/coupongo-trial}"

echo "=== [1/5] 解包校验前端静态素材 ==="
(cd "${MOBILE_DIR}" && "${PYTHON_EXE}" tools/unpack_assets.py)

if [[ "${RUN_TESTS}" -eq 1 ]]; then
  echo "=== [2/5] 执行 Flutter Widget 回归测试 ==="
  (cd "${MOBILE_DIR}" && "${FLUTTER_EXE}" test)
else
  echo "=== [2/5] 已按 --skip-tests 跳过测试 ==="
fi

slim_web_dir() {
  local dir="$1"
  # Drop browser-unused Wasm debug symbol maps (~6.4MB per bundle)
  rm -f "${dir}/canvaskit/"*.js.symbols "${dir}/canvaskit/chromium/"*.js.symbols
  # Drop unreferenced legacy APK images from the web release output only
  rm -f \
    "${dir}/assets/assets/images/splash.gif" \
    "${dir}/assets/assets/images/dummy_image_1.png" \
    "${dir}/assets/assets/images/bg_main.png"
}

precompress_web_dir() {
  local dir="$1"
  # Only gzip compressible text/wasm/font/svg assets; skip already-compressed images
  find "${dir}" -type f \
    ! -name "*.gz" \
    ! -name "*.png" \
    ! -name "*.jpg" \
    ! -name "*.jpeg" \
    ! -name "*.webp" \
    ! -name "*.gif" \
    ! -name "*.woff2" \
    -exec gzip -9 -k -f {} +
}

mkdir -p "${RELEASE_DIR}" "${PACKAGE_DIR}"
rm -rf "${PREVIEW_WEB_DIR}" "${TRIAL_WEB_DIR}"

echo "=== [3/5] 构建公网浏览版 (/coupongo/) ==="
rm -rf "${MOBILE_DIR}/build/web"
if [[ "${UNIFIED_TRIAL}" -eq 1 ]]; then
  (
    cd "${MOBILE_DIR}"
    "${FLUTTER_EXE}" pub get --offline || "${FLUTTER_EXE}" pub get
    "${FLUTTER_EXE}" build web --no-pub --release --wasm --pwa-strategy=none --no-web-resources-cdn \
      --base-href=/coupongo/ \
      --dart-define=PUBLIC_TRIAL=true \
      --dart-define=API_BASE_URL=/coupongo-trial \
      --dart-define="PUBLIC_WEB_URL=${PREVIEW_WEB_URL}"
  )
else
  (
    cd "${MOBILE_DIR}"
    "${FLUTTER_EXE}" pub get --offline || "${FLUTTER_EXE}" pub get
    "${FLUTTER_EXE}" build web --no-pub --release --wasm --pwa-strategy=none --no-web-resources-cdn \
      --base-href=/coupongo/ \
      --dart-define=PUBLIC_DEMO=true \
      --dart-define=API_BASE_URL= \
      --dart-define="PUBLIC_WEB_URL=${PREVIEW_WEB_URL}"
  )
fi
cp -R "${MOBILE_DIR}/build/web" "${PREVIEW_WEB_DIR}"
slim_web_dir "${PREVIEW_WEB_DIR}"
precompress_web_dir "${PREVIEW_WEB_DIR}"

echo "=== [4/5] 构建模拟交互体验版 (/coupongo-trial/) ==="
rm -rf "${MOBILE_DIR}/build/web"
(
  cd "${MOBILE_DIR}"
  "${FLUTTER_EXE}" build web --no-pub --release --wasm --pwa-strategy=none --no-web-resources-cdn \
    --base-href=/coupongo-trial/ \
    --dart-define=PUBLIC_TRIAL=true \
    --dart-define=API_BASE_URL=/coupongo-trial \
    --dart-define="PUBLIC_WEB_URL=${TRIAL_WEB_URL}"
)
cp -R "${MOBILE_DIR}/build/web" "${TRIAL_WEB_DIR}"
slim_web_dir "${TRIAL_WEB_DIR}"
precompress_web_dir "${TRIAL_WEB_DIR}"
rm -rf "${MOBILE_DIR}/build/web"

echo "=== [5/5] 归档 tar.gz 并生成 package-receipt.jsonl ==="
PREVIEW_TAR_NAME="coupongo-preview-${REV}${DIRTY_SUFFIX}.tar.gz"
TRIAL_TAR_NAME="coupongo-trial-${REV}${DIRTY_SUFFIX}.tar.gz"
PREVIEW_TAR_PATH="${PACKAGE_DIR}/${PREVIEW_TAR_NAME}"
TRIAL_TAR_PATH="${PACKAGE_DIR}/${TRIAL_TAR_NAME}"

COPYFILE_DISABLE=1 tar -czf "${PREVIEW_TAR_PATH}" -C "${PREVIEW_WEB_DIR}" .
COPYFILE_DISABLE=1 tar -czf "${TRIAL_TAR_PATH}" -C "${TRIAL_WEB_DIR}" .

"${PYTHON_EXE}" - "${RELEASE_DIR}" "${REV}" "${SHORT_REV}${DIRTY_SUFFIX}" "${BUILT_AT}" "${PREVIEW_TAR_PATH}" "${TRIAL_TAR_PATH}" "${UNIFIED_TRIAL}" <<'PY'
import hashlib, json, pathlib, sys

release_dir = pathlib.Path(sys.argv[1])
rev, short_rev, built_at = sys.argv[2], sys.argv[3], sys.argv[4]
preview_tar = pathlib.Path(sys.argv[5])
trial_tar = pathlib.Path(sys.argv[6])
unified_trial = sys.argv[7] == "1"

def sha256_of(path: pathlib.Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()

def count_files(directory: pathlib.Path) -> int:
    return sum(1 for p in directory.rglob("*") if p.is_file())

preview_dir = release_dir / "preview-web"
trial_dir = release_dir / "trial-web"
preview_js_sha = sha256_of(preview_dir / "main.dart.js")
preview_wasm_sha = sha256_of(preview_dir / "main.dart.wasm")
trial_js_sha = sha256_of(trial_dir / "main.dart.js")
trial_wasm_sha = sha256_of(trial_dir / "main.dart.wasm")
preview_tar_sha = sha256_of(preview_tar)
trial_tar_sha = sha256_of(trial_tar)

summary_record = {
    "rev": rev,
    "short": short_rev,
    "built_at": built_at,
    "mode": "unified_trial" if unified_trial else "split_preview_and_trial",
    "preview_main_dart_js_sha256": preview_js_sha,
    "preview_main_dart_wasm_sha256": preview_wasm_sha,
    "main_dart_js_sha256": trial_js_sha,
    "main_dart_wasm_sha256": trial_wasm_sha,
    "preview_tar": preview_tar.name,
    "preview_tar_sha256": preview_tar_sha,
    "preview_files": count_files(preview_dir),
    "trial_tar": trial_tar.name,
    "trial_tar_sha256": trial_tar_sha,
    "trial_files": count_files(trial_dir),
}

receipt_path = release_dir / "package-receipt.jsonl"
with receipt_path.open("w", encoding="utf-8") as out:
    out.write(json.dumps(summary_record, ensure_ascii=False) + "\n")

print(json.dumps(summary_record, indent=2, ensure_ascii=False))
PY

# 本机滑动窗口保留最近 3 套完整 READY 构建产物，更早目录瘦身为 RECEIPT_ONLY（仅保留 package-receipt.jsonl）
"${PYTHON_EXE}" - "${PROJECT_ROOT}/work" <<'PY'
import pathlib, shutil, sys

work = pathlib.Path(sys.argv[1])
releases = sorted(
    [d for d in work.glob("release-*") if d.is_dir() and (d / "package-receipt.jsonl").is_file()],
    key=lambda d: d.stat().st_mtime,
    reverse=True,
)
for old_dir in releases[3:]:
    for sub in ("preview-web", "trial-web", "package"):
        target = old_dir / sub
        if target.exists():
            shutil.rmtree(target, ignore_errors=True)
PY

echo ""
echo "=== 双端发布产物已生成完毕 ==="
echo "目录：${RELEASE_DIR}"
echo "公网浏览版压缩包：${PREVIEW_TAR_PATH}"
echo "模拟交互版压缩包：${TRIAL_TAR_PATH}"
echo "校验收据：${RELEASE_DIR}/package-receipt.jsonl"
