#!/usr/bin/env bash
# Coupon!Go 双端发布包远程同步、POSIX 原子软链切换与一键回滚脚本模板
# 兼容含中文与感叹号（如 Claude开发/Coupon!Go）的本机路径，配套 build_release_bundles.sh 使用。
#
# 远端目录结构约定（与 nginx-coupongo-dual-site.conf.template 对齐）：
#   /var/www/coupongo/
#   ├── preview-web -> /var/www/coupongo/releases/<release_id>/preview-web   (原子软链)
#   ├── trial-web   -> /var/www/coupongo/releases/<release_id>/trial-web     (原子软链)
#   ├── releases/<release_id>/{preview-web,trial-web,package-receipt.jsonl}
#   ├── .current_release                                                     (当前生效版本 ID)
#   ├── .previous_release                                                    (上一版可一键回滚 ID)
#   └── deploy-history.jsonl                                                 (上线与回滚审计日志)
#
# 用法示例：
#   ./scripts/deploy_remote_release.sh list-local
#   ./scripts/deploy_remote_release.sh deploy --host ubuntu@gavin.astock.top --dry-run
#   ./scripts/deploy_remote_release.sh deploy --host ubuntu@gavin.astock.top --restart-services
#   ./scripts/deploy_remote_release.sh status --host ubuntu@gavin.astock.top
#   ./scripts/deploy_remote_release.sh rollback --host ubuntu@gavin.astock.top
#   ./scripts/deploy_remote_release.sh rollback --host ubuntu@gavin.astock.top --to release-20261203-9ea5458
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SOURCE_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
PROJECT_ROOT="$(cd "${SOURCE_DIR}/.." && pwd)"
WORK_DIR="${PROJECT_ROOT}/work"

DEPLOY_HOST="${DEPLOY_HOST:-}"
DEPLOY_PORT="${DEPLOY_PORT:-22}"
DEPLOY_IDENTITY="${DEPLOY_IDENTITY:-}"
REMOTE_ROOT="${REMOTE_ROOT:-/var/www/coupongo}"
PUBLIC_ORIGIN="${PUBLIC_ORIGIN:-https://gavin.astock.top}"
KEEP_RELEASES="${KEEP_RELEASES:-5}"
RELEASE_DIR=""
ROLLBACK_TARGET=""
RESTART_SERVICES=0
SKIP_SMOKE=0
DRY_RUN=0

resolve_python() {
  local candidate
  for candidate in \
    "${COUPON_GO_PYTHON:-}" \
    "${PYTHON_BIN:-}" \
    "${SOURCE_DIR}/.venv/bin/python" \
    "${SOURCE_DIR}/apps/api/.venv/bin/python" \
    "/opt/homebrew/bin/python3.12" \
    "/opt/homebrew/bin/python3" \
    "$(command -v python3 2>/dev/null || true)"; do
    if [[ -n "${candidate}" && -x "${candidate}" ]]; then
      printf '%s\n' "${candidate}"
      return 0
    fi
  done
  echo "未找到可用的 Python3 解释器。" >&2
  exit 1
}

usage() {
  cat <<'EOF'
用法:
  ./scripts/deploy_remote_release.sh <command> [options]

子命令 (command):
  list-local    列出本机 work/ 下所有已打包且含收据的 release-* 产物
  deploy        校验本地压缩包并上传至服务器，执行 SHA-256 核验与双端软链原子切换
  rollback      将服务器 preview-web 与 trial-web 原子切回上一版本（或 --to 指定版本）
  status        查看服务器当前生效版本、可回滚版本列表及 Nginx / API 守护进程状态

通用参数 (options):
  --host <user@host>     目标服务器 SSH 地址（也可通过环境变量 DEPLOY_HOST 指定）
  --port <port>          SSH 端口（默认: 22，或 DEPLOY_PORT）
  --identity <pem_path>  SSH 私钥路径（可选，或 DEPLOY_IDENTITY）
  --remote-root <path>   远端站点根目录（默认: /var/www/coupongo，或 REMOTE_ROOT）
  --release-dir <path>   [deploy] 指定本机发版目录（默认自动选取 work/ 下最新有效 release-*）
  --to <release_id>      [rollback] 指定回滚目标目录名（默认读取远端 .previous_release）
  --keep <N>             [deploy] 远端保留最近 N 个历史版本（默认: 5）
  --restart-services     切换软链后同步重启 coupongo-preview-api 与 coupongo-trial-api
  --skip-smoke           跳过切换后的公网 HTTPS 连通性自检
  --dry-run              仅执行本地包完整性校验并打印远端原子切换计划，不发起网络连接
  -h, --help             显示本帮助说明
EOF
}

ACTION="${1:-}"
if [[ -z "${ACTION}" || "${ACTION}" == "-h" || "${ACTION}" == "--help" ]]; then
  usage
  exit 0
fi
shift || true

while [[ $# -gt 0 ]]; do
  case "$1" in
    --host)
      DEPLOY_HOST="${2:-}"
      shift 2
      ;;
    --port)
      DEPLOY_PORT="${2:-}"
      shift 2
      ;;
    --identity)
      DEPLOY_IDENTITY="${2:-}"
      shift 2
      ;;
    --remote-root)
      REMOTE_ROOT="${2:-}"
      shift 2
      ;;
    --release-dir)
      RELEASE_DIR="${2:-}"
      shift 2
      ;;
    --to)
      ROLLBACK_TARGET="${2:-}"
      shift 2
      ;;
    --keep)
      KEEP_RELEASES="${2:-5}"
      shift 2
      ;;
    --restart-services)
      RESTART_SERVICES=1
      shift
      ;;
    --skip-smoke)
      SKIP_SMOKE=1
      shift
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "未知参数: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

PYTHON_EXE="$(resolve_python)"

build_ssh_opts() {
  SSH_OPTS=(-p "${DEPLOY_PORT}" -o StrictHostKeyChecking=accept-new)
  SCP_OPTS=(-P "${DEPLOY_PORT}" -o StrictHostKeyChecking=accept-new)
  if [[ -n "${DEPLOY_IDENTITY}" ]]; then
    SSH_OPTS+=(-i "${DEPLOY_IDENTITY}")
    SCP_OPTS+=(-i "${DEPLOY_IDENTITY}")
  fi
}

require_host() {
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    DEPLOY_HOST="${DEPLOY_HOST:-<user@your-server>}"
    return 0
  fi
  if [[ -z "${DEPLOY_HOST}" ]]; then
    echo "错误: 请通过 --host <user@host> 或环境变量 DEPLOY_HOST 指定目标服务器（本地预演可加 --dry-run）。" >&2
    exit 2
  fi
}

# 解析或自动发现最新有效本地 release 目录，输出 TAB 分隔元数据：
# release_dir | release_id | rev | preview_tar_path | preview_sha256 | trial_tar_path | trial_sha256
inspect_local_release() {
  local target_dir="${1:-}"
  "${PYTHON_EXE}" - "${WORK_DIR}" "${target_dir}" <<'PY'
import hashlib, json, pathlib, sys

work_dir = pathlib.Path(sys.argv[1])
explicit = sys.argv[2].strip()

def sha256_file(p: pathlib.Path) -> str:
    h = hashlib.sha256()
    with p.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()

def resolve_tar(d: pathlib.Path, name: str):
    if not name:
        return None
    for cand in (d / "package" / name, d / name):
        if cand.is_file():
            return cand
    return None

def load_candidate(d: pathlib.Path):
    receipt = d / "package-receipt.jsonl"
    if not receipt.is_file():
        return None
    lines = [ln.strip() for ln in receipt.read_text(encoding="utf-8").splitlines() if ln.strip()]
    if not lines:
        return None
    meta = json.loads(lines[-1])
    p_tar = resolve_tar(d, meta.get("preview_tar", ""))
    t_tar = resolve_tar(d, meta.get("trial_tar", ""))
    if not (p_tar and t_tar):
        return None
    return d, meta, p_tar, t_tar

if explicit:
    cand_path = pathlib.Path(explicit).expanduser().resolve()
    loaded = load_candidate(cand_path)
    if loaded is None:
        sys.exit(f"指定的发版目录缺少有效 package-receipt.jsonl 或 tar.gz 产物: {cand_path}")
else:
    if not work_dir.is_dir():
        sys.exit(f"未找到 work 目录: {work_dir}")
    candidates = []
    for child in work_dir.iterdir():
        if child.is_dir() and child.name.startswith("release-"):
            res = load_candidate(child)
            if res is not None:
                candidates.append((child.stat().st_mtime, res))
    if not candidates:
        sys.exit("work/ 下尚未生成包含双端 tar.gz 产物的发版目录，请先运行 ./scripts/local_dev.sh release")
    candidates.sort(key=lambda x: x[0], reverse=True)
    loaded = candidates[0][1]

d, meta, p_tar, t_tar = loaded
p_actual = sha256_file(p_tar)
t_actual = sha256_file(t_tar)
p_expected = meta.get("preview_tar_sha256")
t_expected = meta.get("trial_tar_sha256")
if p_expected and p_expected != p_actual:
    sys.exit(f"预览版压缩包 SHA-256 校验不匹配: {p_tar.name}")
if t_expected and t_expected != t_actual:
    sys.exit(f"体验版压缩包 SHA-256 校验不匹配: {t_tar.name}")

print("\t".join([
    str(d),
    d.name,
    str(meta.get("rev", "unknown")),
    str(p_tar),
    p_actual,
    str(t_tar),
    t_actual,
]))
PY
}

case "${ACTION}" in
  list-local)
    "${PYTHON_EXE}" - "${WORK_DIR}" <<'PY'
import json, pathlib, sys

work_dir = pathlib.Path(sys.argv[1])
if not work_dir.is_dir():
    print(f"未找到目录: {work_dir}")
    sys.exit(0)

rows = []
for d in sorted(work_dir.glob("release-*"), key=lambda p: p.stat().st_mtime, reverse=True):
    receipt = d / "package-receipt.jsonl"
    if not receipt.is_file():
        continue
    lines = [ln.strip() for ln in receipt.read_text(encoding="utf-8").splitlines() if ln.strip()]
    if not lines:
        continue
    meta = json.loads(lines[-1])
    p_name = meta.get("preview_tar", "__none__")
    t_name = meta.get("trial_tar", "__none__")
    p_ok = (d / "package" / p_name).is_file() or (d / p_name).is_file()
    t_ok = (d / "package" / t_name).is_file() or (d / t_name).is_file()
    status = "READY" if (p_ok and t_ok) else "RECEIPT_ONLY"
    rows.append((d.name, meta.get("short", meta.get("rev", "")[:7]), meta.get("built_at", "-"), status))

if not rows:
    print("暂无本地 release-* 归档记录。")
else:
    print(f"{'RELEASE_ID':<34} {'REV':<14} {'BUILT_AT':<22} {'STATUS'}")
    for r in rows:
        print(f"{r[0]:<34} {r[1]:<14} {r[2]:<22} {r[3]}")
PY
    ;;

  deploy)
    require_host
    build_ssh_opts

    if META_LINE="$(inspect_local_release "${RELEASE_DIR}" 2>/dev/null)"; then
      IFS=$'\t' read -r RESOLVED_DIR RELEASE_ID GIT_REV PREVIEW_TAR PREVIEW_SHA TRIAL_TAR TRIAL_SHA \
        <<< "${META_LINE}"
      RECEIPT_FILE="${RESOLVED_DIR}/package-receipt.jsonl"
    elif [[ "${DRY_RUN}" -eq 1 && -z "${RELEASE_DIR}" ]]; then
      GIT_REV="$(git -C "${SOURCE_DIR}" rev-parse HEAD)"
      SHORT_REV="$(git -C "${SOURCE_DIR}" rev-parse --short=7 HEAD)"
      RELEASE_ID="release-$(date -u +%Y%m%d)-${SHORT_REV}"
      RESOLVED_DIR="${WORK_DIR}/${RELEASE_ID}"
      PREVIEW_TAR="${RESOLVED_DIR}/package/coupongo-preview-${GIT_REV}.tar.gz"
      TRIAL_TAR="${RESOLVED_DIR}/package/coupongo-trial-${GIT_REV}.tar.gz"
      PREVIEW_SHA="<待执行 local_dev.sh release 后生成>"
      TRIAL_SHA="<待执行 local_dev.sh release 后生成>"
      RECEIPT_FILE="${RESOLVED_DIR}/package-receipt.jsonl"
    else
      inspect_local_release "${RELEASE_DIR}"
      exit 1
    fi

    if [[ ! "${RELEASE_ID}" =~ ^[A-Za-z0-9._-]+$ ]]; then
      echo "非法的 release 目录名: ${RELEASE_ID}" >&2
      exit 1
    fi
    if [[ ! "${KEEP_RELEASES}" =~ ^[0-9]+$ ]] || [[ "${KEEP_RELEASES}" -lt 2 ]]; then
      echo "--keep 参数必须是不小于 2 的整数（当前: ${KEEP_RELEASES}）" >&2
      exit 2
    fi

    echo "=== [1/4] 本地发布包完整性与 SHA-256 校验通过 ==="
    echo "发版标识 : ${RELEASE_ID} (rev: ${GIT_REV})"
    echo "本地目录 : ${RESOLVED_DIR}"
    echo "浏览版包 : $(basename "${PREVIEW_TAR}") (${PREVIEW_SHA:0:16}...)"
    echo "体验版包 : $(basename "${TRIAL_TAR}") (${TRIAL_SHA:0:16}...)"
    echo "目标主机 : ${DEPLOY_HOST}:${DEPLOY_PORT} -> ${REMOTE_ROOT}"

    if [[ "${DRY_RUN}" -eq 1 ]]; then
      cat <<EOF

=== [DRY-RUN 预演模式] 计划执行的远端原子上线步骤 ===
1. 创建远端暂存与版本目录：
   ${REMOTE_ROOT}/staging/${RELEASE_ID}
   ${REMOTE_ROOT}/releases/${RELEASE_ID}/{preview-web,trial-web}
2. 上传双端压缩包与收据（scp -P ${DEPLOY_PORT}）：
   - ${PREVIEW_TAR}
   - ${TRIAL_TAR}
   - ${RECEIPT_FILE}
3. 远端二次核验 SHA-256，解压并检查 index.html 与 main.dart.js 存在性。
4. 记录当前生效版本至 ${REMOTE_ROOT}/.previous_release，并通过 ln -sfn + mv -Tf 原子替换软链：
   - ${REMOTE_ROOT}/preview-web -> ${REMOTE_ROOT}/releases/${RELEASE_ID}/preview-web
   - ${REMOTE_ROOT}/trial-web   -> ${REMOTE_ROOT}/releases/${RELEASE_ID}/trial-web
5. 守护进程重启开关: RESTART_SERVICES=${RESTART_SERVICES}；保留历史版本数: KEEP_RELEASES=${KEEP_RELEASES}。
EOF
      exit 0
    fi

    echo "=== [2/4] 上传双端归档包至远端暂存区 ==="
    ssh "${SSH_OPTS[@]}" "${DEPLOY_HOST}" \
      "mkdir -p '${REMOTE_ROOT}/staging/${RELEASE_ID}' '${REMOTE_ROOT}/releases'"
    scp "${SCP_OPTS[@]}" \
      "${PREVIEW_TAR}" "${TRIAL_TAR}" "${RECEIPT_FILE}" \
      "${DEPLOY_HOST}:${REMOTE_ROOT}/staging/${RELEASE_ID}/"

    echo "=== [3/4] 远端校验解压并执行 POSIX 原子软链切换 ==="
    PREVIEW_BASENAME="$(basename "${PREVIEW_TAR}")"
    TRIAL_BASENAME="$(basename "${TRIAL_TAR}")"

    ssh "${SSH_OPTS[@]}" "${DEPLOY_HOST}" "bash -s" -- \
      "${REMOTE_ROOT}" "${RELEASE_ID}" "${GIT_REV}" \
      "${PREVIEW_BASENAME}" "${PREVIEW_SHA}" \
      "${TRIAL_BASENAME}" "${TRIAL_SHA}" \
      "${RESTART_SERVICES}" "${KEEP_RELEASES}" <<'REMOTE_SH'
set -euo pipefail

REMOTE_ROOT="$1"
RELEASE_ID="$2"
GIT_REV="$3"
PREVIEW_TAR_NAME="$4"
PREVIEW_SHA="$5"
TRIAL_TAR_NAME="$6"
TRIAL_SHA="$7"
RESTART_SERVICES="$8"
KEEP_RELEASES="$9"

STAGE_DIR="${REMOTE_ROOT}/staging/${RELEASE_ID}"
REL_DIR="${REMOTE_ROOT}/releases/${RELEASE_ID}"
TS="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

# 1. 远端 SHA-256 強校验
(
  cd "${STAGE_DIR}"
  printf '%s  %s\n%s  %s\n' \
    "${PREVIEW_SHA}" "${PREVIEW_TAR_NAME}" \
    "${TRIAL_SHA}" "${TRIAL_TAR_NAME}" | sha256sum -c -
)

# 2. 解压至独立版本目录并校验核心入口文件
rm -rf "${REL_DIR}"
mkdir -p "${REL_DIR}/preview-web" "${REL_DIR}/trial-web"
tar -xzf "${STAGE_DIR}/${PREVIEW_TAR_NAME}" -C "${REL_DIR}/preview-web"
tar -xzf "${STAGE_DIR}/${TRIAL_TAR_NAME}" -C "${REL_DIR}/trial-web"
cp "${STAGE_DIR}/package-receipt.jsonl" "${REL_DIR}/package-receipt.jsonl"
rm -rf "${STAGE_DIR}"

for sub in preview-web trial-web; do
  if [[ ! -f "${REL_DIR}/${sub}/index.html" || ! -f "${REL_DIR}/${sub}/main.dart.js" ]]; then
    echo "错误: ${REL_DIR}/${sub} 缺少 index.html 或 main.dart.js，中止切换！" >&2
    exit 1
  fi
done

# 3. 备份首次迁移时可能存在的非软链实体目录，并记录上一版本以便一键回滚
PREV_ID=""
if [[ -L "${REMOTE_ROOT}/preview-web" ]]; then
  CURRENT_TARGET="$(readlink "${REMOTE_ROOT}/preview-web")"
  PREV_ID="$(basename "$(dirname "${CURRENT_TARGET}")")"
elif [[ -d "${REMOTE_ROOT}/preview-web" ]]; then
  mv "${REMOTE_ROOT}/preview-web" "${REMOTE_ROOT}/preview-web.legacy-${RELEASE_ID}"
fi

if [[ -d "${REMOTE_ROOT}/trial-web" && ! -L "${REMOTE_ROOT}/trial-web" ]]; then
  mv "${REMOTE_ROOT}/trial-web" "${REMOTE_ROOT}/trial-web.legacy-${RELEASE_ID}"
fi

if [[ -n "${PREV_ID}" && "${PREV_ID}" != "${RELEASE_ID}" ]]; then
  printf '%s\n' "${PREV_ID}" > "${REMOTE_ROOT}/.previous_release"
fi

# 4. 使用临时软链 + mv -Tf 执行内核级 rename(2) 原子切换（零请求中断）
ln -sfn "${REL_DIR}/preview-web" "${REMOTE_ROOT}/.preview-web.next"
mv -Tf "${REMOTE_ROOT}/.preview-web.next" "${REMOTE_ROOT}/preview-web"

ln -sfn "${REL_DIR}/trial-web" "${REMOTE_ROOT}/.trial-web.next"
mv -Tf "${REMOTE_ROOT}/.trial-web.next" "${REMOTE_ROOT}/trial-web"

printf '%s\n' "${RELEASE_ID}" > "${REMOTE_ROOT}/.current_release"
printf '{"ts":"%s","action":"deploy","release":"%s","previous":"%s","rev":"%s"}\n' \
  "${TS}" "${RELEASE_ID}" "${PREV_ID}" "${GIT_REV}" >> "${REMOTE_ROOT}/deploy-history.jsonl"

# 5. 按需重启后端网关守护进程
if [[ "${RESTART_SERVICES}" == "1" ]]; then
  sudo systemctl restart coupongo-preview-api.service coupongo-trial-api.service
fi

# 6. 清理超期旧版本（严格保护当前版本与 .previous_release）
SAFE_PREV="$(cat "${REMOTE_ROOT}/.previous_release" 2>/dev/null || true)"
mapfile -t ALL_RELS < <(ls -1dt "${REMOTE_ROOT}/releases"/release-* 2>/dev/null || true)
idx=0
for dir in "${ALL_RELS[@]}"; do
  idx=$((idx + 1))
  name="$(basename "${dir}")"
  if [[ "${idx}" -le "${KEEP_RELEASES}" || "${name}" == "${RELEASE_ID}" || "${name}" == "${SAFE_PREV}" ]]; then
    continue
  fi
  rm -rf "${dir}"
done

echo "远端软链已原子切换至: ${RELEASE_ID} (可回滚上一版: ${SAFE_PREV:-无})"
REMOTE_SH

    if [[ "${SKIP_SMOKE}" -eq 0 ]]; then
      echo "=== [4/4] 执行公网双站点 HTTPS 连通性冒烟检查 ==="
      curl -fsSI "${PUBLIC_ORIGIN}/coupongo/" | head -n 5
      curl -fsSI "${PUBLIC_ORIGIN}/coupongo-trial/" | head -n 5
    else
      echo "=== [4/4] 已按 --skip-smoke 跳过公网冒烟检查 ==="
    fi
    echo "=== 上线完成：${RELEASE_ID} ==="
    ;;

  rollback)
    require_host
    build_ssh_opts

    if [[ -n "${ROLLBACK_TARGET}" && ! "${ROLLBACK_TARGET}" =~ ^[A-Za-z0-9._-]+$ ]]; then
      echo "非法的回滚目标名称: ${ROLLBACK_TARGET}" >&2
      exit 2
    fi

    if [[ "${DRY_RUN}" -eq 1 ]]; then
      cat <<EOF
=== [DRY-RUN 预演模式] 计划执行的远端一键回滚步骤 ===
目标主机 : ${DEPLOY_HOST}:${DEPLOY_PORT}
站点目录 : ${REMOTE_ROOT}
回滚目标 : ${ROLLBACK_TARGET:-自动读取 ${REMOTE_ROOT}/.previous_release}
执行动作 : 校验目标版本下 preview-web / trial-web 完整性 -> mv -Tf 原子回切双软链 -> 记录 deploy-history.jsonl（RESTART_SERVICES=${RESTART_SERVICES}）
EOF
      exit 0
    fi

    echo "=== 正在执行远端双站点原子回滚 ==="
    ssh "${SSH_OPTS[@]}" "${DEPLOY_HOST}" "bash -s" -- \
      "${REMOTE_ROOT}" "${ROLLBACK_TARGET}" "${RESTART_SERVICES}" <<'REMOTE_RB'
set -euo pipefail

REMOTE_ROOT="$1"
TARGET_ID="$2"
RESTART_SERVICES="$3"
TS="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

if [[ -z "${TARGET_ID}" ]]; then
  if [[ ! -f "${REMOTE_ROOT}/.previous_release" ]]; then
    echo "错误: 未找到 ${REMOTE_ROOT}/.previous_release，请通过 --to <release_id> 显式指定回滚版本。" >&2
    exit 1
  fi
  TARGET_ID="$(tr -d '[:space:]' < "${REMOTE_ROOT}/.previous_release")"
fi

TARGET_DIR="${REMOTE_ROOT}/releases/${TARGET_ID}"
for sub in preview-web trial-web; do
  if [[ ! -f "${TARGET_DIR}/${sub}/index.html" || ! -f "${TARGET_DIR}/${sub}/main.dart.js" ]]; then
    echo "错误: 目标回滚版本不完整或不存在: ${TARGET_DIR}/${sub}" >&2
    exit 1
  fi
done

CUR_ID="$(cat "${REMOTE_ROOT}/.current_release" 2>/dev/null || true)"

ln -sfn "${TARGET_DIR}/preview-web" "${REMOTE_ROOT}/.preview-web.rollback"
mv -Tf "${REMOTE_ROOT}/.preview-web.rollback" "${REMOTE_ROOT}/preview-web"

ln -sfn "${TARGET_DIR}/trial-web" "${REMOTE_ROOT}/.trial-web.rollback"
mv -Tf "${REMOTE_ROOT}/.trial-web.rollback" "${REMOTE_ROOT}/trial-web"

printf '%s\n' "${TARGET_ID}" > "${REMOTE_ROOT}/.current_release"
if [[ -n "${CUR_ID}" && "${CUR_ID}" != "${TARGET_ID}" ]]; then
  printf '%s\n' "${CUR_ID}" > "${REMOTE_ROOT}/.previous_release"
fi
printf '{"ts":"%s","action":"rollback","release":"%s","from":"%s"}\n' \
  "${TS}" "${TARGET_ID}" "${CUR_ID}" >> "${REMOTE_ROOT}/deploy-history.jsonl"

if [[ "${RESTART_SERVICES}" == "1" ]]; then
  sudo systemctl restart coupongo-preview-api.service coupongo-trial-api.service
fi

echo "已成功将双端软链原子回滚至: ${TARGET_ID}（回滚前版本: ${CUR_ID:-未知}）"
REMOTE_RB

    if [[ "${SKIP_SMOKE}" -eq 0 ]]; then
      curl -fsSI "${PUBLIC_ORIGIN}/coupongo/" | head -n 5
      curl -fsSI "${PUBLIC_ORIGIN}/coupongo-trial/" | head -n 5
    fi
    ;;

  status)
    require_host
    build_ssh_opts

    if [[ "${DRY_RUN}" -eq 1 ]]; then
      echo "[DRY-RUN] 将通过 SSH 查询 ${DEPLOY_HOST}:${REMOTE_ROOT} 当前软链、历史版本及 systemd 状态。"
      exit 0
    fi

    ssh "${SSH_OPTS[@]}" "${DEPLOY_HOST}" "bash -s" -- "${REMOTE_ROOT}" <<'REMOTE_ST'
set -euo pipefail
REMOTE_ROOT="$1"
echo "=== 软链与版本指针 ==="
echo "current_release  : $(cat "${REMOTE_ROOT}/.current_release" 2>/dev/null || echo '未记录')"
echo "previous_release : $(cat "${REMOTE_ROOT}/.previous_release" 2>/dev/null || echo '无')"
ls -ld "${REMOTE_ROOT}/preview-web" "${REMOTE_ROOT}/trial-web" 2>/dev/null || true
echo ""
echo "=== 已缓存的历史版本 ==="
ls -1dt "${REMOTE_ROOT}/releases"/release-* 2>/dev/null || echo "(空)"
echo ""
echo "=== 最近 5 条发版/回滚记录 ==="
tail -n 5 "${REMOTE_ROOT}/deploy-history.jsonl" 2>/dev/null || echo "(暂无记录)"
echo ""
echo "=== 网关与 Nginx 服务状态 ==="
systemctl is-active nginx coupongo-preview-api.service coupongo-trial-api.service 2>/dev/null || true
REMOTE_ST
    ;;

  *)
    echo "未知子命令: ${ACTION}" >&2
    usage >&2
    exit 2
    ;;
esac
