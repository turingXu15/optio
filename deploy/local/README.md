# 本机部署（OrbStack）

fork 自用的本机适配，只新增文件，不改上游文件，方便 `git merge upstream/main`。

| 文件 | 作用 |
| --- | --- |
| `node-slim-cn/Dockerfile` | 把 Debian 源换成 USTC 镜像的 node slim 基础镜像（本机代理下 `http://deb.debian.org` 返回 500），作为 `NODE_SLIM_IMAGE` 构建参数传给 `Dockerfile.api` / `Dockerfile.web` |
| `build.sh` | 带重试的镜像构建：`base-image` / `api` / `web` / `agents` / `all` |
| `values.orbstack.yaml` | 叠加在 `helm/optio/values.local.yaml` 上：全局并发 1、命名空间配额 |
| `redeploy.sh` | 用 `dev-<commit>` tag 重建 api / web，再 `helm upgrade --install`，复用已有加密密钥 |

## 首次部署

```bash
docker context use orbstack && kubectl config use-context orbstack
deploy/local/build.sh all          # 基础镜像、api、web、智能体 base + go
docker builder prune -f
deploy/local/redeploy.sh --no-build
```

metrics-server 需要单独装一次（见 `scripts/setup-local.sh` 第 4 步，加 `--kubelet-insecure-tls`）。

## 改代码后

```bash
deploy/local/redeploy.sh          # api + web
deploy/local/redeploy.sh api      # 只改了 api
helm rollback optio -n optio      # 回滚到上一版
```

## 并发

- 全局：`OPTIO_MAX_CONCURRENT`，由 `redeploy.sh` 写进 Secret `optio-local-tuning`（默认 1，`OPTIO_MAX_CONCURRENT=2 deploy/local/redeploy.sh --no-build` 可改）。
- 每个仓库：Web UI → Repos 里把 `maxConcurrentTasks`、`maxPodInstances`、`maxAgentsPerPod` 设为 1。
