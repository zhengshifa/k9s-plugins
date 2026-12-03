#!/bin/bash
## 按状态批量清理垃圾资源
## 用法: cleanup-status.sh <namespace> <resource_name> <context> <name>
## namespaces 视图: name 为命名空间名
## pods 视图: namespace 为命名空间，name 为 pod 名
## 在 namespaces / pods 视图按 Ctrl-N 调用

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

NAMESPACE="${1:-}"
RESOURCE_NAME="${2:-}"
CONTEXT="${3:-}"
NAME="${4:-}"

require_args 4 $# "<namespace> <resource_name> <context> <name>" || exit 1
RESOURCE_NAME="$(normalize_kind "$RESOURCE_NAME")"

# 与 pexec/kor 一致：namespaces 视图下目标 ns 是 $NAME
if [ "$RESOURCE_NAME" = "namespaces" ]; then
  NAMESPACE="$NAME"
fi

if [ -z "$NAMESPACE" ] || [ "$NAMESPACE" = "all" ]; then
  echo "无法确定命名空间（当前视图: $RESOURCE_NAME/$NAME）" >&2
  echo "请在具体命名空间内的 pods 视图，或 namespaces 视图中选中目标 ns 后再试" >&2
  pause_exit 1
fi
[ -n "$CONTEXT" ] || { echo "缺少 context 参数" >&2; pause_exit 1; }

kctl_init "$CONTEXT" "$NAMESPACE"

# 输出: NAME PHASE REASON
pod_rows() {
  "${KCTL[@]}" get pods \
    -o custom-columns=NAME:.metadata.name,PHASE:.status.phase,REASON:.status.reason \
    --no-headers 2>/dev/null
}

# 统一行格式: namespace<TAB>kind<TAB>name<TAB>status
list_targets() {
  local kind=$1
  case "$kind" in
    completed-pods)
      pod_rows | awk -v ns="$NAMESPACE" '$2=="Succeeded" {
        status=($3!="" && $3!="<none>" ? $3 : "Completed")
        printf "%s\tpods\t%s\t%s\n", ns, $1, status
      }'
      ;;
    failed-pods)
      pod_rows | awk -v ns="$NAMESPACE" '$2=="Failed" && $3!="Evicted" {
        status=($3!="" && $3!="<none>" ? $3 : "Failed")
        printf "%s\tpods\t%s\t%s\n", ns, $1, status
      }'
      ;;
    evicted-pods)
      pod_rows | awk -v ns="$NAMESPACE" '$3=="Evicted" {
        printf "%s\tpods\t%s\tEvicted\n", ns, $1
      }'
      ;;
    completed-jobs)
      "${KCTL[@]}" get jobs \
        -o jsonpath='{range .items[?(@.status.succeeded>=1)]}{.metadata.name}{"\n"}{end}' 2>/dev/null \
        | awk -v ns="$NAMESPACE" 'NF {printf "%s\tjobs\t%s\tCompleted\n", ns, $1}'
      ;;
    failed-jobs)
      "${KCTL[@]}" get jobs \
        -o jsonpath='{range .items[?(@.status.failed>=1)]}{.metadata.name}{"\n"}{end}' 2>/dev/null \
        | awk -v ns="$NAMESPACE" 'NF {printf "%s\tjobs\t%s\tFailed\n", ns, $1}'
      ;;
    train-jobs)
      "${KCTL[@]}" get jobs \
        -o custom-columns=NAME:.metadata.name,SUCC:.status.succeeded,FAIL:.status.failed \
        --no-headers 2>/dev/null \
        | awk -v ns="$NAMESPACE" '$1 ~ /^(rdma-|evalscope-|llm-benchmark|rdma-gpu-test)/ {
            if ($3+0>=1) status="Failed"
            else if ($2+0>=1) status="Completed"
            else status="Running"
            printf "%s\tjobs\t%s\t%s\n", ns, $1, status
          }'
      ;;
  esac
}

# 按 name 去重，保留首行（含 status）
uniq_by_name() {
  awk -F'\t' 'NF>=3 && !seen[$3]++ {print}'
}

delete_list() {
  local label=$1
  shift
  local items=("$@")

  if [ ${#items[@]} -eq 0 ] || [ -z "${items[0]}" ]; then
    echo "没有可清理的 $label"
    return 0
  fi

  echo ""
  echo "将删除以下 $label 共 ${#items[@]} 个:"
  printf '  %-20s %-8s %-40s %s\n' "NAMESPACE" "KIND" "NAME" "STATUS"
  printf '  %-20s %-8s %-40s %s\n' "--------------------" "--------" "----------------------------------------" "----------"
  local row ns kind name status
  for row in "${items[@]}"; do
    IFS=$'\t' read -r ns kind name status <<<"$row"
    printf '  %-20s %-8s %-40s %s\n' "$ns" "$kind" "$name" "$status"
  done
  echo ""
  read -rp "确认删除? [y/N]: " confirm
  if [ "$confirm" != "y" ] && [ "$confirm" != "Y" ]; then
    echo "已取消"
    return 0
  fi

  for row in "${items[@]}"; do
    IFS=$'\t' read -r ns kind name status <<<"$row"
    [ -z "$name" ] && continue
    echo "删除 $ns/$kind/$name ($status) ..."
    "${KCTL[@]}" delete "$kind" "$name" --wait=false
  done
}

clear
echo "========== 按状态批量清理 =========="
echo "命名空间: $NAMESPACE"
echo "上下文:   $CONTEXT"
echo "来源视图: $RESOURCE_NAME/$NAME"
echo ""
echo "选择清理类型:"
options=(
  "Completed Pods (Succeeded)"
  "Failed Pods（不含 Evicted）"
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
      mapfile -t items < <(list_targets completed-pods | uniq_by_name)
      delete_list "Completed Pods" "${items[@]}"
      ;;
    2)
      mapfile -t items < <(list_targets failed-pods | uniq_by_name)
      delete_list "Failed Pods" "${items[@]}"
      ;;
    3)
      mapfile -t items < <(list_targets evicted-pods | uniq_by_name)
      delete_list "Evicted Pods" "${items[@]}"
      ;;
    4)
      mapfile -t items < <(list_targets completed-jobs | uniq_by_name)
      delete_list "Completed Jobs" "${items[@]}"
      ;;
    5)
      mapfile -t items < <(list_targets failed-jobs | uniq_by_name)
      delete_list "Failed Jobs" "${items[@]}"
      ;;
    6)
      mapfile -t items < <(list_targets train-jobs | uniq_by_name)
      delete_list "训练/评测 Jobs" "${items[@]}"
      ;;
    7)
      mapfile -t items < <(
        { list_targets completed-pods; list_targets failed-pods; list_targets evicted-pods; } | uniq_by_name
      )
      delete_list "异常/完成 Pods" "${items[@]}"
      ;;
    8)
      mapfile -t items < <(
        { list_targets completed-jobs; list_targets failed-jobs; } | uniq_by_name
      )
      delete_list "完成/失败 Jobs" "${items[@]}"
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
