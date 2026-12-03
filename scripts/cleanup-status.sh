#!/bin/bash
## 按状态批量清理垃圾资源
## 用法: cleanup-status.sh <namespace> <context> [name] [resource]
## namespaces 视图: namespace 可能为空，name 为命名空间名
## pods 视图: namespace 为命名空间，name 为 pod 名
## 在 namespaces / pods 视图按 Ctrl-N 调用

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

NAMESPACE="${1:-}"
CONTEXT="${2:-}"
NAME="${3:-}"
RESOURCE="${4:-}"

# namespaces 视图下 $NAME 才是目标命名空间
case "${RESOURCE,,}" in
  namespace|namespaces|ns)
    NAMESPACE="$NAME"
    ;;
esac
# 兜底：未传入 namespace 时用 name
if [ -z "$NAMESPACE" ] || [ "$NAMESPACE" = "all" ]; then
  NAMESPACE="$NAME"
fi

require_args 2 $# "<namespace> <context> [name] [resource]" || exit 1
[ -n "$NAMESPACE" ] || { echo "缺少命名空间参数" >&2; exit 1; }
[ -n "$CONTEXT" ] || { echo "缺少 context 参数" >&2; exit 1; }
kctl_init "$CONTEXT" "$NAMESPACE"

list_targets() {
  local kind=$1
  case "$kind" in
    completed-pods)
      "${KCTL[@]}" get pods --field-selector=status.phase=Succeeded \
        -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' 2>/dev/null
      ;;
    failed-pods)
      "${KCTL[@]}" get pods --field-selector=status.phase=Failed \
        -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' 2>/dev/null
      ;;
    evicted-pods)
      "${KCTL[@]}" get pods --no-headers 2>/dev/null | awk '$3=="Evicted"{print $1}'
      ;;
    completed-jobs)
      "${KCTL[@]}" get jobs \
        -o jsonpath='{range .items[?(@.status.succeeded>=1)]}{.metadata.name}{"\n"}{end}' 2>/dev/null
      ;;
    failed-jobs)
      "${KCTL[@]}" get jobs \
        -o jsonpath='{range .items[?(@.status.failed>=1)]}{.metadata.name}{"\n"}{end}' 2>/dev/null
      ;;
    train-jobs)
      "${KCTL[@]}" get jobs --no-headers 2>/dev/null \
        | awk '$1 ~ /^(rdma-|evalscope-|llm-benchmark|rdma-gpu-test)/ {print $1}'
      ;;
  esac
}

delete_list() {
  local kind=$1
  local resource=$2
  shift 2
  local items=("$@")

  if [ ${#items[@]} -eq 0 ] || [ -z "${items[0]}" ]; then
    echo "没有可清理的 $kind"
    return 0
  fi

  echo ""
  echo "将删除以下 $kind ($resource) 共 ${#items[@]} 个:"
  printf '  - %s\n' "${items[@]}"
  echo ""
  read -rp "确认删除? [y/N]: " confirm
  if [ "$confirm" != "y" ] && [ "$confirm" != "Y" ]; then
    echo "已取消"
    return 0
  fi

  local name
  for name in "${items[@]}"; do
    [ -z "$name" ] && continue
    echo "删除 $resource/$name ..."
    "${KCTL[@]}" delete "$resource" "$name" --wait=false
  done
}

clear
echo "========== 按状态批量清理 =========="
echo "命名空间: $NAMESPACE"
echo "上下文:   $CONTEXT"
echo ""
echo "选择清理类型:"
options=(
  "Completed Pods (Succeeded)"
  "Failed Pods"
  "Evicted Pods"
  "Completed Jobs"
  "Failed Jobs"
  "训练/评测 Jobs (rdma-/evalscope- 等前缀)"
  "一键清理: Completed+Failed+Evicted Pods"
  "一键清理: Completed+Failed Jobs"
  "退出"
)

select opt in "${options[@]}"; do
  case $REPLY in
    1)
      mapfile -t items < <(list_targets completed-pods | awk 'NF' | sort -u)
      delete_list "Completed Pods" pods "${items[@]}"
      ;;
    2)
      mapfile -t items < <(list_targets failed-pods | awk 'NF' | sort -u)
      delete_list "Failed Pods" pods "${items[@]}"
      ;;
    3)
      mapfile -t items < <(list_targets evicted-pods | awk 'NF' | sort -u)
      delete_list "Evicted Pods" pods "${items[@]}"
      ;;
    4)
      mapfile -t items < <(list_targets completed-jobs | awk 'NF' | sort -u)
      delete_list "Completed Jobs" jobs "${items[@]}"
      ;;
    5)
      mapfile -t items < <(list_targets failed-jobs | awk 'NF' | sort -u)
      delete_list "Failed Jobs" jobs "${items[@]}"
      ;;
    6)
      mapfile -t items < <(list_targets train-jobs | awk 'NF' | sort -u)
      delete_list "训练/评测 Jobs" jobs "${items[@]}"
      ;;
    7)
      mapfile -t a < <(list_targets completed-pods | awk 'NF')
      mapfile -t b < <(list_targets failed-pods | awk 'NF')
      mapfile -t c < <(list_targets evicted-pods | awk 'NF')
      mapfile -t items < <(printf '%s\n' "${a[@]}" "${b[@]}" "${c[@]}" | awk 'NF' | sort -u)
      delete_list "异常/完成 Pods" pods "${items[@]}"
      ;;
    8)
      mapfile -t a < <(list_targets completed-jobs | awk 'NF')
      mapfile -t b < <(list_targets failed-jobs | awk 'NF')
      mapfile -t items < <(printf '%s\n' "${a[@]}" "${b[@]}" | awk 'NF' | sort -u)
      delete_list "完成/失败 Jobs" jobs "${items[@]}"
      ;;
    9) break ;;
    *) echo "无效选项"; continue ;;
  esac
  echo ""
  read -rp "继续清理？回车继续，q 退出: " cont
  [ "$cont" = "q" ] && break
  echo ""
  echo "再次选择:"
done

pause_exit
