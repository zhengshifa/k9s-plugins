#!/usr/bin/env bash
set -euo pipefail

# 确保插件目录完整（支持只读层 + 可选外部挂载）
mkdir -p /root/.config/k9s/{scripts,bin} /root/.local/state/k9s /root/.kube

if [ ! -f /root/.config/k9s/plugins.yaml ] && [ -f /opt/k9s-plugins/plugins.yaml ]; then
  cp -a /opt/k9s-plugins/plugins.yaml /opt/k9s-plugins/aliases.yaml /opt/k9s-plugins/config.yaml \
    /root/.config/k9s/ 2>/dev/null || true
fi
if [ -d /opt/k9s-plugins/scripts ] && [ -z "$(ls -A /root/.config/k9s/scripts 2>/dev/null || true)" ]; then
  cp -a /opt/k9s-plugins/scripts/. /root/.config/k9s/scripts/
fi
if [ -d /opt/k9s-plugins/bin ] && [ -z "$(ls -A /root/.config/k9s/bin 2>/dev/null | grep -v gitkeep || true)" ]; then
  cp -a /opt/k9s-plugins/bin/. /root/.config/k9s/bin/
fi
chmod +x /root/.config/k9s/scripts/* /root/.config/k9s/bin/* 2>/dev/null || true

export PATH="/root/.config/k9s/bin:${PATH}"
export TERM="${TERM:-xterm-256color}"

if [ ! -f "${KUBECONFIG:-/root/.kube/config}" ] && [ ! -d /root/.kube ]; then
  echo "WARN: 未挂载 kubeconfig。请使用:"
  echo "  docker run --rm -it -v \$HOME/.kube:/root/.kube:ro k9s-plugins:latest"
fi

# 默认启动 k9s；传参可覆盖（如 kubectl get nodes）
if [ "$#" -eq 0 ]; then
  set -- k9s
fi

# 若第一个参数不是可执行命令名的绝对/相对路径，且是 k9s 子参数，保持兼容
exec "$@"
