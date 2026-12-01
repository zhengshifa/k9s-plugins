#!/usr/bin/env bash
# 一键运行容器内 k9s（插件已内置）
set -euo pipefail
IMAGE="${IMAGE:-k9s-plugins:latest}"
KUBE_DIR="${KUBE_DIR:-$HOME/.kube}"

if [ ! -d "$KUBE_DIR" ]; then
  echo "缺少 $KUBE_DIR，请先配置 kubectl"
  exit 1
fi

# 可选皮肤：K9S_SKIN=dracula|monokai|nord|one-dark|solarized-dark|stock|transparent
exec docker run --rm -it \
  --network host \
  -v "$KUBE_DIR:/root/.kube:ro" \
  -e KUBECONFIG=/root/.kube/config \
  -e TERM="${TERM:-xterm-256color}" \
  -e K9S_SKIN="${K9S_SKIN:-}" \
  "$IMAGE" \
  "$@"
