#!/bin/bash
## 按状态批量清理垃圾资源
## 用法: cleanup-status.sh <namespace> <resource_name> <context> <name>
## namespaces 视图: name 为命名空间名
## pods 视图: namespace 为命名空间，name 为 pod 名
## 支持当前命名空间 / 所有命名空间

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

[ -n "$CONTEXT" ] || { echo "缺少 context 参数" >&2; pause_exit 1; }

# 当前视图暗示的命名空间（all / 空 表示未限定）
HINT_NS="$NAMESPACE"
if [ "$HINT_NS" = "all" ]; then
  HINT_NS=""
fi

ALL_NS=0
# 注意: --all-namespaces 必须放在资源名后，放在 get 前会与部分 kubectl 插件冲突
KCTL_BASE=(kubectl --context="$CONTEXT")

kctl_delete() {
  local ns=$1 kind=$2 name=$3
  kubectl --context="$CONTEXT" -n "$ns" delete "$kind" "$name" --wait=false
}

kctl_get() {
  # usage: kctl_get <resource> [extra kubectl args...]
  local resource=$1
  shift
  if [ "$ALL_NS" -eq 1 ]; then
    "${KCTL_BASE[@]}" get "$resource" --all-namespaces "$@"
  else
    "${KCTL_BASE[@]}" get "$resource" -n "$NAMESPACE" "$@"
  fi
}

choose_scope() {
  echo "选择清理范围:"
  if [ -n "$HINT_NS" ]; then
    scope_opts=("当前命名空间: $HINT_NS" "所有命名空间" "退出")
  else
    scope_opts=("所有命名空间" "退出")
  fi
  local opt
  select opt in "${scope_opts[@]}"; do
    case $REPLY in
      1)
        if [ -n "$HINT_NS" ]; then
          ALL_NS=0
          NAMESPACE="$HINT_NS"
        else
          ALL_NS=1
          NAMESPACE="(all)"
        fi
        break
        ;;
      2)
        if [ -n "$HINT_NS" ]; then
          ALL_NS=1
          NAMESPACE="(all)"
          break
        else
          exit 0
        fi
        ;;
      3)
        if [ -n "$HINT_NS" ]; then
          exit 0
        fi
        echo "无效选项"
        ;;
      *) echo "无效选项" ;;
    esac
  done
}

# 输出列: NAMESPACE NAME PHASE REASON（单 ns 时 NAMESPACE 固定填入）
pod_rows() {
  if [ "$ALL_NS" -eq 1 ]; then
    kctl_get pods \
      -o custom-columns=NS:.metadata.namespace,NAME:.metadata.name,PHASE:.status.phase,REASON:.status.reason \
      --no-headers 2>/dev/null
  else
    kctl_get pods \
      -o custom-columns=NAME:.metadata.name,PHASE:.status.phase,REASON:.status.reason \
      --no-headers 2>/dev/null \
      | awk -v ns="$NAMESPACE" '{print ns, $0}'
  fi
}

# 统一行格式: namespace<TAB>kind<TAB>name<TAB>status
list_targets() {
  local kind=$1
  case "$kind" in
    completed-pods)
      pod_rows | awk '$3=="Succeeded" {
        status=($4!="" && $4!="<none>" ? $4 : "Completed")
        printf "%s\tpods\t%s\t%s\n", $1, $2, status
      }'
      ;;
    failed-pods)
      pod_rows | awk '$3=="Failed" && $4!="Evicted" {
        status=($4!="" && $4!="<none>" ? $4 : "Failed")
        printf "%s\tpods\t%s\t%s\n", $1, $2, status
      }'
      ;;
    evicted-pods)
      pod_rows | awk '$4=="Evicted" {
        printf "%s\tpods\t%s\tEvicted\n", $1, $2
      }'
      ;;
    completed-jobs)
      if [ "$ALL_NS" -eq 1 ]; then
        kctl_get jobs \
          -o custom-columns=NS:.metadata.namespace,NAME:.metadata.name,SUCC:.status.succeeded \
          --no-headers 2>/dev/null \
          | awk '$3+0>=1 {printf "%s\tjobs\t%s\tCompleted\n", $1, $2}'
      else
        kctl_get jobs \
          -o custom-columns=NAME:.metadata.name,SUCC:.status.succeeded \
          --no-headers 2>/dev/null \
          | awk -v ns="$NAMESPACE" '$2+0>=1 {printf "%s\tjobs\t%s\tCompleted\n", ns, $1}'
      fi
      ;;
    failed-jobs)
      if [ "$ALL_NS" -eq 1 ]; then
        kctl_get jobs \
          -o custom-columns=NS:.metadata.namespace,NAME:.metadata.name,FAIL:.status.failed \
          --no-headers 2>/dev/null \
          | awk '$3+0>=1 {printf "%s\tjobs\t%s\tFailed\n", $1, $2}'
      else
        kctl_get jobs \
          -o custom-columns=NAME:.metadata.name,FAIL:.status.failed \
          --no-headers 2>/dev/null \
          | awk -v ns="$NAMESPACE" '$2+0>=1 {printf "%s\tjobs\t%s\tFailed\n", ns, $1}'
      fi
      ;;
    train-jobs)
      if [ "$ALL_NS" -eq 1 ]; then
        kctl_get jobs \
          -o custom-columns=NS:.metadata.namespace,NAME:.metadata.name,SUCC:.status.succeeded,FAIL:.status.failed \
          --no-headers 2>/dev/null \
          | awk '$2 ~ /^(rdma-|evalscope-|llm-benchmark|rdma-gpu-test)/ {
              if ($4+0>=1) status="Failed"
              else if ($3+0>=1) status="Completed"
              else status="Running"
              printf "%s\tjobs\t%s\t%s\n", $1, $2, status
            }'
      else
        kctl_get jobs \
          -o custom-columns=NAME:.metadata.name,SUCC:.status.succeeded,FAIL:.status.failed \
          --no-headers 2>/dev/null \
          | awk -v ns="$NAMESPACE" '$1 ~ /^(rdma-|evalscope-|llm-benchmark|rdma-gpu-test)/ {
              if ($3+0>=1) status="Failed"
              else if ($2+0>=1) status="Completed"
              else status="Running"
              printf "%s\tjobs\t%s\t%s\n", ns, $1, status
            }'
      fi
      ;;
  esac
}

# 按 ns+kind+name 去重
uniq_by_key() {
  awk -F'\t' 'NF>=3 && !seen[$1 SUBSEP $2 SUBSEP $3]++ {print}'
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
    kctl_delete "$ns" "$kind" "$name"
  done
}

clear
echo "========== 按状态批量清理 =========="
echo "上下文:   $CONTEXT"
echo "来源视图: $RESOURCE_NAME/$NAME"
echo ""
choose_scope
echo ""
echo "清理范围: $NAMESPACE"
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
      mapfile -t items < <(list_targets completed-pods | uniq_by_key)
      delete_list "Completed Pods" "${items[@]}"
      ;;
    2)
      mapfile -t items < <(list_targets failed-pods | uniq_by_key)
      delete_list "Failed Pods" "${items[@]}"
      ;;
    3)
      mapfile -t items < <(list_targets evicted-pods | uniq_by_key)
      delete_list "Evicted Pods" "${items[@]}"
      ;;
    4)
      mapfile -t items < <(list_targets completed-jobs | uniq_by_key)
      delete_list "Completed Jobs" "${items[@]}"
      ;;
    5)
      mapfile -t items < <(list_targets failed-jobs | uniq_by_key)
      delete_list "Failed Jobs" "${items[@]}"
      ;;
    6)
      mapfile -t items < <(list_targets train-jobs | uniq_by_key)
      delete_list "训练/评测 Jobs" "${items[@]}"
      ;;
    7)
      mapfile -t items < <(
        { list_targets completed-pods; list_targets failed-pods; list_targets evicted-pods; } | uniq_by_key
      )
      delete_list "异常/完成 Pods" "${items[@]}"
      ;;
    8)
      mapfile -t items < <(
        { list_targets completed-jobs; list_targets failed-jobs; } | uniq_by_key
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
