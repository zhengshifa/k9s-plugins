#!/bin/bash
## kubectl-cleaner 安全封装
## 用法: kubectl-cleaner.sh <namespace> <resource_name> <context> <name>
## - analyze: 默认 dry-run，仅查看（误报较多，勿盲删）
## - Completed Job: 用 kubectl 列出/删除，不走 cleaner purge
## - 全量 purge 需输入 DELETE，且仍默认 dry-run 预览

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

NAMESPACE="${1:-}"
RESOURCE_NAME="${2:-}"
CONTEXT="${3:-}"
NAME="${4:-}"

require_args 4 $# "<namespace> <resource_name> <context> <name>" || exit 1
ensure_bin kubectl-cleaner

RESOURCE_NAME="$(normalize_kind "$RESOURCE_NAME")"
if [ "$RESOURCE_NAME" = "namespaces" ]; then
  NAMESPACE="$NAME"
fi

if [ -z "$NAMESPACE" ] || [ "$NAMESPACE" = "all" ]; then
  echo "请先进入具体命名空间（namespaces 视图选中 ns，或资源视图下有命名空间）"
  pause_exit 1
fi

[ -n "$CONTEXT" ] || { echo "缺少 context" >&2; pause_exit 1; }

CLEANER=(kubectl-cleaner --namespace "$NAMESPACE")
# cleaner 无 --context；尽量切到目标上下文
if command -v kubectx >/dev/null 2>&1; then
  kubectx "$CONTEXT" >/dev/null 2>&1 || true
elif [ -n "${KUBECONFIG:-}" ] || kubectl config current-context >/dev/null 2>&1; then
  kubectl config use-context "$CONTEXT" >/dev/null 2>&1 || true
fi

hr() { printf '\n%s\n' "────────────────────────────────────────"; }

run_analyze() {
  local extra=("$@")
  hr
  echo "▶ kubectl-cleaner analyze  ns=$NAMESPACE"
  echo "  注意: 列表误报多（含在用的 Service/Secret/CM），仅供参考，不要照单全删"
  hr
  "${CLEANER[@]}" "${extra[@]}" analyze
}

list_completed_jobs() {
  kubectl --context="$CONTEXT" -n "$NAMESPACE" get jobs \
    -o custom-columns=NAME:.metadata.name,COMPLETIONS:.status.succeeded,FAILED:.status.failed,AGE:.metadata.creationTimestamp \
    --no-headers 2>/dev/null | awk '$2+0 >= 1 {print}'
}

delete_completed_jobs() {
  local jobs names
  jobs=$(list_completed_jobs)
  if [ -z "$jobs" ]; then
    echo "没有 Completed（succeeded>=1）的 Job"
    return 0
  fi
  echo "将删除以下 Completed Job:"
  echo "$jobs"
  echo ""
  names=$(echo "$jobs" | awk '{print $1}')
  local count
  count=$(echo "$names" | grep -c . || true)
  read -rp "确认删除以上 ${count} 个 Job？[y/N]: " ans
  if [ "$ans" != "y" ] && [ "$ans" != "Y" ]; then
    echo "已取消"
    return 0
  fi
  # shellcheck disable=SC2086
  echo "$names" | xargs -r kubectl --context="$CONTEXT" -n "$NAMESPACE" delete job --wait=false
  echo "已提交删除"
}

danger_purge() {
  local mode=$1 # full | jobs
  hr
  echo "⚠ 危险操作: kubectl-cleaner purge"
  echo "  工具会把在用资源也标成可删（含 kube-root-ca.crt / 业务 Secret）。"
  echo "  建议优先用菜单「删除 Completed Job」。"
  hr
  echo "先 dry-run 预览："
  if [ "$mode" = "jobs" ]; then
    "${CLEANER[@]}" --jobs-completed-only --dry-run purge
  else
    "${CLEANER[@]}" --dry-run purge
  fi
  echo ""
  read -rp "若仍要真实删除，请输入 DELETE（其他键取消）: " confirm
  if [ "$confirm" != "DELETE" ]; then
    echo "已取消"
    return 0
  fi
  read -rp "再确认命名空间名 [$NAMESPACE]: " ns_confirm
  if [ "$ns_confirm" != "$NAMESPACE" ]; then
    echo "命名空间不匹配，已取消"
    return 0
  fi
  if [ "$mode" = "jobs" ]; then
    "${CLEANER[@]}" --jobs-completed-only --dry-run=false purge
  else
    "${CLEANER[@]}" --dry-run=false purge
  fi
}

clear 2>/dev/null || true
echo "kubectl-cleaner  ns=$NAMESPACE  context=$CONTEXT"
echo "（与 kor/Ctrl-U 互补：这里可清理 Completed Job；analyze 误报多）"
echo ""
echo "请选择:"
PS3="选项编号: "
select opt in \
  "Analyze 全量（dry-run，仅查看）" \
  "Analyze 侧重 Completed Job（仍可能夹带其它类型）" \
  "列出 Completed Job" \
  "删除 Completed Job（kubectl，推荐）" \
  "危险: purge 全量（需输入 DELETE）" \
  "退出"
do
  case $REPLY in
    1) run_analyze; break ;;
    2) run_analyze --jobs-completed-only; break ;;
    3)
      hr
      echo "▶ Completed Job (succeeded>=1)"
      rows=$(list_completed_jobs)
      if [ -z "$rows" ]; then
        echo "  （无）"
      else
        echo "$rows"
      fi
      break
      ;;
    4) delete_completed_jobs; break ;;
    5) danger_purge full; break ;;
    6) exit 0 ;;
    *) echo "无效选项" ;;
  esac
done

pause_exit
