#!/bin/bash
## 一键排障摘要
## 用法: diagnose.sh <namespace> <resource_name> <context> <name>
## 支持: pods / deployments / statefulsets / daemonsets
## 输出: 状态、重启、退出原因、Events、镜像问题、最近日志

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"
# shellcheck source=lib/qwen.sh
source "${SCRIPT_DIR}/lib/qwen.sh"

NAMESPACE="${1:-}"
RESOURCE_NAME="${2:-}"
CONTEXT="${3:-}"
NAME="${4:-}"

require_args 4 $# "<namespace> <resource_name> <context> <name>" || exit 1
kctl_init "$CONTEXT" "$NAMESPACE"
RESOURCE_NAME="$(normalize_kind "$RESOURCE_NAME")"

hr() { printf '\n%s\n' "────────────────────────────────────────"; }
title() { hr; echo "▶ $1"; }

# DIAG_SKIP_QWEN=1 跳过询问；DIAG_AUTO_QWEN=1 自动带着报告启动 Qwen 客户端
DIAG_SKIP_QWEN="${DIAG_SKIP_QWEN:-0}"
DIAG_AUTO_QWEN="${DIAG_AUTO_QWEN:-0}"


resolve_pods() {
  case "$RESOURCE_NAME" in
    pods)
      echo "$NAME"
      ;;
    deployments|statefulsets|daemonsets)
      local selector
      selector=$("${KCTL[@]}" get "$RESOURCE_NAME" "$NAME" \
        -o go-template='{{range $k,$v := .spec.selector.matchLabels}}{{$k}}={{$v}},{{end}}' 2>/dev/null | sed 's/,$//')
      if [ -z "$selector" ]; then
        echo ""
        return
      fi
      # 优先异常 Pod，再补 Ready
      "${KCTL[@]}" get pods -l "$selector" \
        --sort-by=.status.startTime \
        -o jsonpath='{range .items[*]}{.metadata.name}{"\t"}{.status.phase}{"\t"}{range .status.containerStatuses[*]}{.ready}{","}{end}{"\n"}{end}' 2>/dev/null \
        | awk -F'\t' '
          {
            ready=$3; gsub(/,/,"",ready)
            bad = ($2!="Running") || (ready ~ /false/) || (ready=="")
            if (bad) print $1
            else ok[++n]=$1
          }
          END { for (i=1;i<=n;i++) print ok[i] }
        ' | head -5
      ;;
    *)
      echo ""
      ;;
  esac
}

diagnose_pod() {
  local pod=$1
  title "Pod 基本信息: $pod"

  if ! "${KCTL[@]}" get pod "$pod" >/dev/null 2>&1; then
    echo "Pod 不存在: $pod"
    return 1
  fi

  "${KCTL[@]}" get pod "$pod" -o go-template='  名称:   {{.metadata.name}}
  状态:   {{.status.phase}}
  节点:   {{if .spec.nodeName}}{{.spec.nodeName}}{{else}}-{{end}}
  IP:     {{if .status.podIP}}{{.status.podIP}}{{else}}-{{end}}
  QoS:    {{if .status.qosClass}}{{.status.qosClass}}{{else}}-{{end}}
  启动:   {{if .status.startTime}}{{.status.startTime}}{{else}}-{{end}}
  归属:   {{if .metadata.ownerReferences}}{{(index .metadata.ownerReferences 0).kind}}/{{(index .metadata.ownerReferences 0).name}}{{else}}-{{end}}
' 2>/dev/null

  title "Conditions"
  "${KCTL[@]}" get pod "$pod" \
    -o go-template='{{range .status.conditions}}  {{.type}}={{.status}}{{if .reason}} reason={{.reason}}{{end}}{{if .message}} msg={{.message}}{{end}}
{{end}}' 2>/dev/null

  title "容器状态 (含上次退出)"
  "${KCTL[@]}" get pod "$pod" -o go-template='{{range .status.containerStatuses}}
  容器: {{.name}}
    镜像:     {{.image}}
    Ready:    {{.ready}}
    重启:     {{.restartCount}}
    当前状态: {{if .state.running}}Running ({{.state.running.startedAt}}){{else if .state.waiting}}Waiting reason={{.state.waiting.reason}} msg={{.state.waiting.message}}{{else if .state.terminated}}Terminated reason={{.state.terminated.reason}} exit={{.state.terminated.exitCode}} finished={{.state.terminated.finishedAt}}{{else}}Unknown{{end}}
    上次状态: {{if .lastState.terminated}}Terminated reason={{.lastState.terminated.reason}} exit={{.lastState.terminated.exitCode}} finished={{.lastState.terminated.finishedAt}} msg={{.lastState.terminated.message}}{{else if .lastState.waiting}}Waiting reason={{.lastState.waiting.reason}}{{else}}-{{end}}
{{end}}{{range .status.initContainerStatuses}}
  Init容器: {{.name}}
    镜像:     {{.image}}
    Ready:    {{.ready}}
    重启:     {{.restartCount}}
    当前状态: {{if .state.running}}Running{{else if .state.waiting}}Waiting reason={{.state.waiting.reason}} msg={{.state.waiting.message}}{{else if .state.terminated}}Terminated reason={{.state.terminated.reason}} exit={{.state.terminated.exitCode}}{{else}}Unknown{{end}}
{{end}}' 2>/dev/null

  title "资源 Requests / Limits"
  "${KCTL[@]}" get pod "$pod" -o go-template='{{range .spec.containers}}
  容器: {{.name}}
    requests: cpu={{if .resources.requests.cpu}}{{index .resources.requests "cpu"}}{{else}}-{{end}}  mem={{if .resources.requests.memory}}{{index .resources.requests "memory"}}{{else}}-{{end}}
    limits:   cpu={{if .resources.limits.cpu}}{{index .resources.limits "cpu"}}{{else}}-{{end}}  mem={{if .resources.limits.memory}}{{index .resources.limits "memory"}}{{else}}-{{end}}
{{end}}' 2>/dev/null

  title "最近 Events (按时间)"
  local events
  events=$("${KCTL[@]}" get events \
    --field-selector="involvedObject.name=$pod,involvedObject.kind=Pod" \
    --sort-by=.lastTimestamp 2>/dev/null)
  if [ -z "$events" ] || echo "$events" | grep -q 'No resources found'; then
    # 兼容部分集群 field-selector 行为差异，退回 grep
    events=$("${KCTL[@]}" get events --sort-by=.lastTimestamp 2>/dev/null | grep -E "(^LAST SEEN|$pod)" | tail -20)
  else
    events=$(echo "$events" | tail -20)
  fi
  echo "$events"

  title "最近日志 (每个容器尾 100 行；失败容器优先 --previous)"
  local cname reason
  while IFS= read -r line; do
    [ -z "$line" ] && continue
    cname=${line%%$'\t'*}
    reason=${line#*$'\t'}
    echo ""
    echo "  --- logs: $cname ---"
    if echo "$reason" | grep -qE 'CrashLoopBackOff|Error|OOMKilled|Completed'; then
      if ! "${KCTL[@]}" logs "$pod" -c "$cname" --tail=100 --previous 2>/dev/null; then
        "${KCTL[@]}" logs "$pod" -c "$cname" --tail=100 2>/dev/null || echo "  (无日志)"
      fi
    else
      "${KCTL[@]}" logs "$pod" -c "$cname" --tail=100 2>/dev/null || echo "  (无日志)"
    fi
  done < <("${KCTL[@]}" get pod "$pod" \
    -o go-template='{{range .status.containerStatuses}}{{.name}}{{"\t"}}{{if .state.waiting}}{{.state.waiting.reason}}{{else if .state.terminated}}{{.state.terminated.reason}}{{else}}Running{{end}}{{"\n"}}{{end}}' 2>/dev/null)
}

run_diagnose() {
  echo "========== 一键排障摘要 =========="
  echo "集群上下文: $CONTEXT"
  echo "命名空间:   $NAMESPACE"
  echo "资源:       $RESOURCE_NAME/$NAME"
  echo "时间:       $(date '+%Y-%m-%d %H:%M:%S')"

  PODS=$(resolve_pods)
  if [ -z "$PODS" ]; then
    hr
    echo "未找到可诊断的 Pod（资源类型需为 pods/deployments/statefulsets/daemonsets）"
    return 1
  fi

  if [ "$RESOURCE_NAME" != "pods" ]; then
    title "关联 Pod 列表（优先异常，最多 5 个）"
    echo "$PODS" | sed 's/^/  - /'
  fi

  local count=0 pod
  for pod in $PODS; do
    diagnose_pod "$pod"
    count=$((count + 1))
    # 工作负载最多深入 2 个 Pod，避免刷屏
    if [ "$RESOURCE_NAME" != "pods" ] && [ "$count" -ge 2 ]; then
      hr
      echo "仅深入诊断前 $count 个 Pod；其余见上方列表"
      break
    fi
  done
  hr
  return 0
}

clear
REPORT=$(mktemp)
trap 'rm -f "$REPORT"' EXIT

set +e
run_diagnose | tee "$REPORT"
diag_rc=${PIPESTATUS[0]}
set -e

if [ "$diag_rc" -ne 0 ]; then
  pause_exit "$diag_rc"
fi

if [ "$DIAG_SKIP_QWEN" = "1" ]; then
  pause_exit 0
fi

if [ "$DIAG_AUTO_QWEN" = "1" ]; then
  echo ""
  echo "▶ DIAG_AUTO_QWEN=1，启动 Qwen 客户端..."
  qwen_launch_with_report "$REPORT" "$RESOURCE_NAME/$NAME" || true
else
  ask_qwen_analyze "$REPORT" "$RESOURCE_NAME/$NAME" || true
fi

pause_exit 0
