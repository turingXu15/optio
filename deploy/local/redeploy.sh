#!/usr/bin/env bash
# 安装或升级本机（OrbStack）上的 Optio。
#
# 用法：
#   deploy/local/redeploy.sh            # 用 commit 短 hash 作 tag 重建 api + web，再 helm upgrade --install
#   deploy/local/redeploy.sh --no-build # 不构建，用已有的 latest 镜像安装/升级（首次部署用）
#   deploy/local/redeploy.sh api        # 只重建 api（web 保持当前 tag）
#   deploy/local/redeploy.sh web        # 只重建 web
#
# 每次构建用不同的 tag（dev-<hash>，工作区有改动时再加时间戳）：pullPolicy: Never
# 加固定 tag 时 Pod 感知不到新镜像；换 tag 还能 helm rollback。
#
# 加密密钥：首次安装时生成并存进 Secret optio-config，之后每次都从那里读回复用。
# 换密钥会让库里所有已加密的 secret 解不开，所以绝不重新生成。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

NS=optio
RELEASE=optio
MAX_CONCURRENT="${OPTIO_MAX_CONCURRENT:-1}"

log() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m错误：\033[0m%s\n' "$*" >&2; exit 1; }

[[ "$(docker context show)" == "orbstack" ]] || die "docker context 不是 orbstack，先执行 docker context use orbstack"
[[ "$(kubectl config current-context)" == "orbstack" ]] || die "kubectl context 不是 orbstack，先执行 kubectl config use-context orbstack"

mode="${1:-both}"

new_tag() {
  local tag
  tag="dev-$(git rev-parse --short HEAD)"
  if [[ -n "$(git status --porcelain)" ]]; then
    tag="${tag}-$(date +%m%d%H%M)"
  fi
  echo "$tag"
}

current_tag() {
  # 读当前 release 里的 tag；没有 release 时回退到 latest
  helm get values "$RELEASE" -n "$NS" -a -o json 2>/dev/null \
    | python3 -c "import json,sys; print(json.load(sys.stdin)['$1']['image']['tag'])" 2>/dev/null \
    || echo latest
}

api_tag="$(current_tag api)"
web_tag="$(current_tag web)"

case "$mode" in
  --no-build) ;;
  both)
    tag="$(new_tag)"
    deploy/local/build.sh api "$tag"
    deploy/local/build.sh web "$tag"
    api_tag="$tag"; web_tag="$tag"
    ;;
  api | web)
    tag="$(new_tag)"
    deploy/local/build.sh "$mode" "$tag"
    if [[ "$mode" == api ]]; then api_tag="$tag"; else web_tag="$tag"; fi
    ;;
  *) sed -n '2,16p' "${BASH_SOURCE[0]}"; exit 1 ;;
esac

for img in "optio-api:${api_tag}" "optio-web:${web_tag}"; do
  docker image inspect "$img" >/dev/null 2>&1 || die "镜像 ${img} 不存在，先执行 deploy/local/build.sh"
done

# 命名空间由 chart 创建（createNamespace: true）。为了在安装前放进 tuning Secret，
# 这里先建好命名空间，并带上 Helm 认领所需的标签和注解；
# 没有这些标签时 helm install 会报 Namespace 归属不对。
log "准备命名空间 ${NS} 和 Secret optio-local-tuning（OPTIO_MAX_CONCURRENT=${MAX_CONCURRENT}）"
kubectl apply -f - <<EOF
apiVersion: v1
kind: Namespace
metadata:
  name: ${NS}
  labels:
    app.kubernetes.io/managed-by: Helm
  annotations:
    meta.helm.sh/release-name: ${RELEASE}
    meta.helm.sh/release-namespace: ${NS}
EOF
kubectl -n "$NS" create secret generic optio-local-tuning \
  --from-literal=OPTIO_MAX_CONCURRENT="$MAX_CONCURRENT" \
  --dry-run=client -o yaml | kubectl apply -f -

ENCRYPTION_KEY="$(kubectl get secret optio-config -n "$NS" \
  -o jsonpath='{.data.OPTIO_ENCRYPTION_KEY}' 2>/dev/null | base64 -d || true)"
if [[ -n "$ENCRYPTION_KEY" ]]; then
  log "复用 optio-config 里的加密密钥"
else
  log "首次安装，生成新的加密密钥（存进 Secret optio-config）"
  ENCRYPTION_KEY="$(openssl rand -hex 32)"
fi

log "helm upgrade --install（api=${api_tag}, web=${web_tag}）"
helm upgrade --install "$RELEASE" helm/optio -n "$NS" \
  -f helm/optio/values.local.yaml \
  -f deploy/local/values.orbstack.yaml \
  --set encryption.key="$ENCRYPTION_KEY" \
  --set api.image.tag="$api_tag" \
  --set web.image.tag="$web_tag" \
  --wait --timeout 10m

kubectl get pods -n "$NS"
log "完成：Web http://localhost:30310 ，API http://localhost:30400"
log "回滚：helm rollback ${RELEASE} -n ${NS}"
