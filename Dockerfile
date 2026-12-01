# k9s-plugins 运行镜像：docker build 时在镜像内下载全部依赖
#
# 构建：
#   docker build -t k9s-plugins:latest .
#
# 使用：
#   docker run --rm -it --network host \
#     -v ~/.kube:/root/.kube:ro \
#     -e KUBECONFIG=/root/.kube/config \
#     k9s-plugins:latest

ARG K9S_VERSION=v0.51.0
ARG KUBECTL_VERSION=v1.31.4

FROM alpine:3.21 AS fetch
ARG K9S_VERSION
ARG KUBECTL_VERSION

RUN apk add --no-cache bash curl tar gzip unzip ca-certificates

WORKDIR /build
COPY scripts/download-bins.sh /build/download-bins.sh
RUN sed -i 's/\r$//' /build/download-bins.sh \
 && chmod +x /build/download-bins.sh \
 && mkdir -p /out/bin \
 && echo "=== download plugin bins ===" \
 && bash /build/download-bins.sh /out/bin \
 && echo "=== download k9s ${K9S_VERSION} ===" \
 && curl -fsSL --connect-timeout 20 --max-time 600 --retry 3 --retry-delay 2 --retry-all-errors \
      -o /tmp/k9s.tgz \
      "https://github.com/derailed/k9s/releases/download/${K9S_VERSION}/k9s_Linux_amd64.tar.gz" \
 && tar -xzf /tmp/k9s.tgz -C /out k9s \
 && echo "=== download kubectl ${KUBECTL_VERSION} ===" \
 && curl -fsSL --connect-timeout 20 --max-time 600 --retry 3 --retry-delay 2 --retry-all-errors \
      -o /out/kubectl \
      "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/amd64/kubectl" \
 && chmod +x /out/k9s /out/kubectl \
 && ls -lh /out /out/bin

FROM alpine:3.21
RUN apk add --no-cache \
      bash ca-certificates curl jq \
      ncurses tmux \
      bind-tools \
      libc6-compat

COPY --from=fetch /out/k9s /usr/local/bin/k9s
COPY --from=fetch /out/kubectl /usr/local/bin/kubectl
COPY --from=fetch /out/bin /opt/k9s-plugins/bin

WORKDIR /opt/k9s-plugins
COPY plugins.yaml aliases.yaml config.yaml LICENSE README.md ./
COPY scripts/ ./scripts/
COPY skins/ ./skins/
COPY docker/entrypoint.sh /entrypoint.sh

RUN sed -i 's/\r$//' /entrypoint.sh scripts/*.sh \
 && chmod +x /entrypoint.sh scripts/*.sh \
 && mkdir -p /root/.config/k9s/scripts /root/.config/k9s/bin /root/.config/k9s/skins \
             /root/.local/state/k9s \
 && cp plugins.yaml aliases.yaml config.yaml /root/.config/k9s/ \
 && cp scripts/*.sh /root/.config/k9s/scripts/ \
 && cp -a /opt/k9s-plugins/bin/. /root/.config/k9s/bin/ \
 && cp -a /opt/k9s-plugins/skins/. /root/.config/k9s/skins/ \
 && find /root/.config/k9s/scripts /root/.config/k9s/bin -type f -exec chmod +x {} +

ENV HOME=/root \
    PATH="/root/.config/k9s/bin:/usr/local/bin:/usr/bin:/bin" \
    TERM=xterm-256color \
    KUBECONFIG=/root/.kube/config \
    K9S_SKIN=

WORKDIR /root
ENTRYPOINT ["/entrypoint.sh"]
CMD ["k9s"]
