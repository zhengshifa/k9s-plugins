#!/bin/bash
## 集群异常速览
## 用法: cluster-health.sh <namespace> <resource_name> <context> <name>
## namespaces 视图: 以当前 ns 为提示；其它视图可扫当前 ns 或全集群
## 输出: NotReady 节点、异常 Pod、Failed Job、Pending PVC、近期 Warning Events

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

NAMESPACE="${1:-}"
RESOURCE_NAME="${2:-}"
CONTEXT="${3:-}"
NAME="${4:-}"

require_args 4 $# "<namespace> <resource_name> <context> <name>" || exit 1
RESOURCE_NAME="$(normalize_kind "$RESOURCE_NAME")"

[ -n "$CONTEXT" ] || { echo "缺少 context 参数" >&2; pause_exit 1; }

if [ "$RESOURCE_NAME" = "namespaces" ]; then
  NAMESPACE="$NAME"
fi

HINT_NS="$NAMESPACE"
if [ "$HINT_NS" = "all" ] || [ "$HINT_NS" = "<all>" ]; then
  HINT_NS=""
fi

ALL_NS=0
MAX_ROWS="${MAX_ROWS:-30}"
KCTL_BASE=(kubectl --context="$CONTEXT")

hr() { printf '\n%s\n' "────────────────────────────────────────"; }
title() { hr; echo "▶ $1"; }

choose_scope() {
  echo "选择扫描范围:"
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

# 打印列表并截断；参数为多行文本；返回实际总行数到全局 LAST_TOTAL
# 注意: 不可对函数使用管道（会进子 shell，丢失 LAST_TOTAL）
print_capped() {
  local text=${1:-}
  local total=0 shown=0 line
  while IFS= read -r line || [ -n "$line" ]; do
    [ -z "$line" ] && continue
    total=$((total + 1))
    if [ "$shown" -lt "$MAX_ROWS" ]; then
      echo "  $line"
      shown=$((shown + 1))
    fi
  done <<<"$text"
  LAST_TOTAL=$total
  if [ "$total" -eq 0 ]; then
    echo "  (无)"
  elif [ "$total" -gt "$MAX_ROWS" ]; then
    echo "  … 还有 $((total - MAX_ROWS)) 条（可用 MAX_ROWS 调整上限，当前 $MAX_ROWS）"
  fi
}

# ---------- 节点（始终全集群）----------
section_nodes() {
  title "节点异常 (NotReady / SchedulingDisabled)"
  local rows
  rows=$("${KCTL_BASE[@]}" get nodes -o go-template='{{range .items}}{{.metadata.name}}{{"\t"}}{{range .status.conditions}}{{if eq .type "Ready"}}{{.status}}{{end}}{{end}}{{"\t"}}{{if .spec.unschedulable}}true{{else}}false{{end}}{{"\n"}}{{end}}' 2>/dev/null \
    | awk -F'\t' 'NF>=2 {
        name=$1; ready=$2; unsched=$3
        bad=0; reason=""
        if (ready != "True") { bad=1; reason="NotReady" }
        if (unsched == "true") {
          bad=1
          reason=(reason=="" ? "SchedulingDisabled" : reason"+SchedulingDisabled")
        }
        if (bad) printf "%-40s %s\n", name, reason
      }')
  if [ -z "$rows" ]; then
    # go-template 失败时退回 get nodes 文本列
    rows=$("${KCTL_BASE[@]}" get nodes --no-headers 2>/dev/null \
      | awk '{
          name=$1; status=$2
          if (status ~ /NotReady/ || status ~ /Unknown/ || status ~ /SchedulingDisabled/) {
            printf "%-40s %s\n", name, status
          }
        }')
  fi
  print_capped "$rows"
  NODE_BAD=$LAST_TOTAL
}

# ---------- 异常 Pod ----------
# 判定: 非 Running/Succeeded；或 READY 未满；或 RESTARTS>=阈值
section_pods() {
  title "异常 Pod (非正常运行 / 未 Ready / 高重启)"
  local restart_thr=${RESTART_THRESHOLD:-5}
  local raw
  if [ "$ALL_NS" -eq 1 ]; then
    raw=$("${KCTL_BASE[@]}" get pods --all-namespaces --no-headers 2>/dev/null)
  else
    raw=$("${KCTL_BASE[@]}" get pods -n "$NAMESPACE" --no-headers 2>/dev/null \
      | awk -v ns="$NAMESPACE" '{print ns, $0}')
  fi

  # -A 列: NS NAME READY STATUS RESTARTS AGE ...
  # 单 ns 补了 NS 后同样: NS NAME READY STATUS RESTARTS AGE
  local rows
  rows=$(printf '%s\n' "$raw" | awk -v thr="$restart_thr" '
    NF < 5 { next }
    {
      ns=$1; name=$2; ready=$3; status=$4; restarts=$5
      gsub(/\(.*\)/, "", restarts)  # 去掉 (xh ago)
      bad=0; why=""
      if (status != "Running" && status != "Completed" && status != "Succeeded") {
        bad=1; why=status
      }
      n=split(ready, a, "/")
      if (n==2 && a[1]+0 < a[2]+0) {
        bad=1
        why=(why=="" ? "NotReady(" ready ")" : why "+NotReady(" ready ")")
      }
      if (restarts+0 >= thr) {
        bad=1
        why=(why=="" ? "Restarts=" restarts : why "+Restarts=" restarts)
      }
      if (bad) printf "%-20s %-40s %-8s %-28s %s\n", ns, name, ready, status, why
    }')
  echo "  (规则: STATUS∉Running/Succeeded · READY 未满 · RESTARTS≥${restart_thr}；可用 RESTART_THRESHOLD 调整)"
  print_capped "$rows"
  POD_BAD=$LAST_TOTAL
}

# ---------- Failed Jobs ----------
section_jobs() {
  title "失败 Job (status.failed ≥ 1)"
  local rows
  if [ "$ALL_NS" -eq 1 ]; then
    rows=$("${KCTL_BASE[@]}" get jobs --all-namespaces \
      -o custom-columns=NS:.metadata.namespace,NAME:.metadata.name,COMP:.status.succeeded,FAIL:.status.failed,ACTIVE:.status.active \
      --no-headers 2>/dev/null \
      | awk '$4+0>=1 {printf "%-20s %-40s succeeded=%s failed=%s active=%s\n", $1,$2,($3=="<none>"||$3==""?"0":$3),$4,($5=="<none>"||$5==""?"0":$5)}')
  else
    rows=$("${KCTL_BASE[@]}" get jobs -n "$NAMESPACE" \
      -o custom-columns=NAME:.metadata.name,COMP:.status.succeeded,FAIL:.status.failed,ACTIVE:.status.active \
      --no-headers 2>/dev/null \
      | awk -v ns="$NAMESPACE" '$3+0>=1 {printf "%-20s %-40s succeeded=%s failed=%s active=%s\n", ns,$1,($2=="<none>"||$2==""?"0":$2),$3,($4=="<none>"||$4==""?"0":$4)}')
  fi
  print_capped "$rows"
  JOB_BAD=$LAST_TOTAL
}

# ---------- Pending PVC ----------
section_pvcs() {
  title "Pending / 异常 PVC"
  local raw rows
  if [ "$ALL_NS" -eq 1 ]; then
    raw=$("${KCTL_BASE[@]}" get pvc --all-namespaces --no-headers 2>/dev/null)
    # NS NAME STATUS VOLUME CAPACITY ACCESS MODES STORAGECLASS AGE
    rows=$(printf '%s\n' "$raw" | awk '$3!="Bound" {printf "%-20s %-40s %s\n", $1,$2,$3}')
  else
    raw=$("${KCTL_BASE[@]}" get pvc -n "$NAMESPACE" --no-headers 2>/dev/null)
    # NAME STATUS VOLUME CAPACITY ACCESS MODES STORAGECLASS AGE
    rows=$(printf '%s\n' "$raw" | awk -v ns="$NAMESPACE" '$2!="Bound" {printf "%-20s %-40s %s\n", ns,$1,$2}')
  fi
  print_capped "$rows"
  PVC_BAD=$LAST_TOTAL
}

# ---------- Warning Events ----------
section_events() {
  title "近期 Warning Events (最多 ${MAX_ROWS} 条)"
  local raw
  if [ "$ALL_NS" -eq 1 ]; then
    raw=$("${KCTL_BASE[@]}" get events --all-namespaces \
      --field-selector type=Warning \
      --sort-by=.lastTimestamp 2>/dev/null | tail -n "+2" | tail -n "$MAX_ROWS")
  else
    raw=$("${KCTL_BASE[@]}" get events -n "$NAMESPACE" \
      --field-selector type=Warning \
      --sort-by=.lastTimestamp 2>/dev/null | tail -n "+2" | tail -n "$MAX_ROWS")
  fi
  if [ -z "$raw" ]; then
    echo "  (无)"
    EVENT_BAD=0
  else
    # 缩进展示；统计行数
    local n=0
    while IFS= read -r line; do
      [ -z "$line" ] && continue
      echo "  $line"
      n=$((n + 1))
    done <<<"$raw"
    EVENT_BAD=$n
  fi
}

run_report() {
  NODE_BAD=0
  POD_BAD=0
  JOB_BAD=0
  PVC_BAD=0
  EVENT_BAD=0

  echo "========== 集群异常速览 =========="
  echo "上下文:   $CONTEXT"
  echo "范围:     $NAMESPACE"
  echo "时间:     $(date '+%Y-%m-%d %H:%M:%S')"
  echo "来源视图: $RESOURCE_NAME/$NAME"
  echo ""
  echo "扫描中…"

  section_nodes
  section_pods
  section_jobs
  section_pvcs
  section_events

  hr
  echo "▶ 摘要"
  echo "  异常节点:     $NODE_BAD"
  echo "  异常 Pod:     $POD_BAD"
  echo "  失败 Job:     $JOB_BAD"
  echo "  异常 PVC:     $PVC_BAD"
  echo "  Warning Events(展示): $EVENT_BAD"
  local total=$((NODE_BAD + POD_BAD + JOB_BAD + PVC_BAD))
  echo ""
  if [ "$total" -eq 0 ]; then
    echo "  ✓ 未发现节点/Pod/Job/PVC 异常（Events 见上）"
  else
    echo "  ✗ 共 $total 项资源异常，可配合 Shift-H(diagnose) / Ctrl-G(gadget) 深入"
  fi
  hr
}

clear
choose_scope
echo ""

REPORT=$(mktemp)
trap 'rm -f "$REPORT"' EXIT

set +e
run_report | tee "$REPORT"
set -e

OUT_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/k9s/plugin-out"
mkdir -p "$OUT_DIR"
STAMP=$(date '+%Y%m%d-%H%M%S')
SAVE_PATH="${OUT_DIR}/cluster-health-${STAMP}.txt"
cp "$REPORT" "$SAVE_PATH"
echo "报告已保存: $SAVE_PATH"

pause_exit 0
