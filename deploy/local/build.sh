#!/usr/bin/env bash
# 本机（OrbStack）构建 Optio 镜像，带重试，适配本机代理网络。
#
# 用法（在仓库根目录或任意位置执行均可）：
#   deploy/local/build.sh base-image      # 换源的 node slim 基础镜像
#   deploy/local/build.sh api   [TAG]     # optio-api:TAG（默认 latest）
#   deploy/local/build.sh web   [TAG]     # optio-web:TAG（默认 latest）
#   deploy/local/build.sh agents          # 智能体镜像 base + go：有 arm64 就拉 GHCR，否则本地构建
#   deploy/local/build.sh all             # 以上全部（TAG=latest）
#
# 环境变量：
#   RETRIES=3      每个步骤的重试次数
#   AGENT_PRESETS="base go"   要准备的智能体镜像
#   FORCE_LOCAL_AGENTS=1      不拉 GHCR，强制本地构建智能体镜像
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

RETRIES="${RETRIES:-3}"
AGENT_PRESETS="${AGENT_PRESETS:-base go}"
NODE_SLIM_TAG="optio-node-slim-cn:26.13.1"
GHCR_PREFIX="ghcr.io/jonwiggins/optio-agent-"

log() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m错误：\033[0m%s\n' "$*" >&2; exit 1; }

retry() {
  local n=1
  until "$@"; do
    if (( n >= RETRIES )); then
      die "重试 ${RETRIES} 次仍失败：$*"
    fi
    log "第 ${n} 次失败，10 秒后重试：$*"
    n=$((n + 1))
    sleep 10
  done
}

check_context() {
  local ctx
  ctx="$(docker context show)"
  [[ "$ctx" == "orbstack" ]] || die "当前 docker context 是 ${ctx}，先执行 docker context use orbstack"
}

build_base_image() {
  log "构建换源基础镜像 ${NODE_SLIM_TAG}"
  retry docker build -t "$NODE_SLIM_TAG" deploy/local/node-slim-cn
}

ensure_base_image() {
  docker image inspect "$NODE_SLIM_TAG" >/dev/null 2>&1 || build_base_image
}

build_app() {
  local app="$1" tag="${2:-latest}"
  ensure_base_image
  log "构建 optio-${app}:${tag}"
  retry docker build -t "optio-${app}:${tag}" -f "Dockerfile.${app}" \
    --build-arg NODE_SLIM_IMAGE="$NODE_SLIM_TAG" .
}

# 返回 0：有 arm64；1：确认没有 arm64；2：查询失败（网络问题）。
# 经代理时 docker manifest inspect 偶尔返回 EOF，不能把查询失败当成“没有 arm64”，
# 否则会误走约 4GB 的本地构建。
has_arm64() {
  local out n
  for ((n = 1; n <= RETRIES; n++)); do
    if out="$(docker manifest inspect "$1" 2>/dev/null)"; then
      grep -q '"architecture": *"arm64"' <<<"$out"
      return
    fi
    log "查询 $1 的清单失败（第 ${n} 次），5 秒后重试"
    sleep 5
  done
  return 2
}

prepare_agents() {
  local preset remote rc
  for preset in $AGENT_PRESETS; do
    remote="${GHCR_PREFIX}${preset}:latest"
    rc=1
    if [[ -z "${FORCE_LOCAL_AGENTS:-}" ]]; then
      rc=0
      has_arm64 "$remote" || rc=$?
      if (( rc == 2 )); then
        die "查不到 ${remote} 的清单（网络问题）。稍后重试，或设 FORCE_LOCAL_AGENTS=1 强制本地构建"
      fi
    fi
    if (( rc == 0 )); then
      log "拉取 ${remote}（有 arm64）"
      retry docker pull --platform linux/arm64 "$remote"
      docker tag "$remote" "optio-${preset}:latest"
    else
      log "本地构建 optio-${preset}:latest"
      retry docker build -t "optio-${preset}:latest" -f "images/${preset}.Dockerfile" .
    fi
  done
  # values.local.yaml 的 agent.image.repository 是 optio-base；optio-agent 是旧名字，留个别名
  if docker image inspect optio-base:latest >/dev/null 2>&1; then
    docker tag optio-base:latest optio-agent:latest
  fi
}

main() {
  check_context
  case "${1:-}" in
    base-image) build_base_image ;;
    api | web) build_app "$1" "${2:-latest}" ;;
    agents) prepare_agents ;;
    all)
      build_base_image
      build_app api latest
      build_app web latest
      prepare_agents
      ;;
    *) sed -n '2,15p' "${BASH_SOURCE[0]}"; exit 1 ;;
  esac
  log "完成。docker images | grep optio："
  docker images --format '{{.Repository}}:{{.Tag}}  {{.Size}}' | grep '^optio' || true
}

main "$@"
