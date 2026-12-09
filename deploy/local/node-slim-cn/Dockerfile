# 本地网络补丁：本机代理下 http://deb.debian.org 返回 500，换成 USTC 镜像。
# 用法：作为 Dockerfile.api / Dockerfile.web 的 NODE_SLIM_IMAGE 构建参数传入，
# 不改上游 Dockerfile。基础镜像与上游 Dockerfile.api 的默认值保持一致，
# 上游升级 Node 时同步这里的 tag 和 digest（以及 build.sh 的 NODE_SLIM_TAG）。
FROM node:26.13.1-bookworm-slim@sha256:5df79989ed685e09f0a98019db4cebfb22fb9df1a53c0161664a011f7ff6b0f1
RUN sed -i 's|http://deb.debian.org|http://mirrors.ustc.edu.cn|g' /etc/apt/sources.list.d/debian.sources
