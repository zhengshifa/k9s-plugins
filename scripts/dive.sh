#!/bin/bash
## Dive 镜像层分析
## 用法: dive.sh <image>
## 首次运行时自动下载 dive 到 ~/.config/k9s/bin

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

IMAGE="${1:-}"

require_args 1 $# "<image>" || exit 1

if [ -z "$IMAGE" ] || [ "$IMAGE" = "<none>" ] || [ "$IMAGE" = "null" ]; then
  echo "无效镜像名: ${IMAGE:-"(空)"}" >&2
  pause_exit 1
fi

ensure_bin dive
dive "$IMAGE"
pause_exit
