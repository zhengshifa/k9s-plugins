#!/bin/bash
# 获取资源 YAML（依赖: ketall, kubectl-split-yaml, kubectl-neat）
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

RESOURCE_NAME="${1:-}"
NAME="${2:-}"
NAMESPACE="${3:-}"
CONTEXT="${4:-}"

require_args 4 $# "<resource_name> <name> <namespace> <context>" || exit 1

CURR_DATE="${CONTEXT}_${NAME}_$(date +%Y-%m-%d_%H_%M_%S)"

if [ "$RESOURCE_NAME" = "namespaces" ]; then
  ensure_bin ketall kubectl-split-yaml kubectl-neat
  echo "导出命名空间所有 yaml"
  read -rp "是否保存 yaml 文件到本地 [y/n]: " SIN
  if [ "$SIN" = "y" ]; then
    ketall --context="$CONTEXT" --namespace="$NAME" -oyaml | kubectl-split-yaml -p "/tmp/${CURR_DATE}"
    for file in "/tmp/${CURR_DATE}"/*/*.yaml; do
      [ -f "$file" ] || continue
      mv "$file" "${file}.bak"
      kubectl-neat < "${file}.bak" > "$file"
      rm -f "${file}.bak"
    done
    tar -zcf "/tmp/${CURR_DATE}.tar.gz" -C "/tmp/${CURR_DATE}" .
    rm -rf "/tmp/${CURR_DATE}"
    clear
    echo "已生成: /tmp/${CURR_DATE}.tar.gz"
    echo "下载示例: sz /tmp/${CURR_DATE}.tar.gz"
    pause_exit
  else
    clear
    echo "已取消"
    pause_exit
  fi
else
  ensure_bin kubectl-neat
  echo "---"
  kubectl get "$RESOURCE_NAME" "$NAME" -n "$NAMESPACE" --context="$CONTEXT" -o yaml | kubectl-neat
  echo "---"
  pause_exit
fi
