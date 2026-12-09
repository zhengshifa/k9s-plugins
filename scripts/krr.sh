#!/usr/bin/env bash
## Robusta KRR：根据 Prometheus 历史用量推荐 CPU/Memory requests/limits
## 用法: krr.sh <namespace> <resource_name> <context> <name>
## resource_name: namespaces | deployments | statefulsets | daemonsets | cronjobs | jobs
## 环境变量:
##   PROMETHEUS_URL       显式指定 Prometheus（默认自动发现）
##   KRR_HISTORY_HOURS    历史窗口小时数（默认跟 krr 自身）
##   KRR_EXTRA_ARGS       追加参数（空格分隔）
##   GITHUB_PROXY         首次下载 krr 时可用

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

NAMESPACE="${1:-}"
RESOURCE_NAME="${2:-}"
CONTEXT="${3:-}"
NAME="${4:-}"

require_args 4 $# "<namespace> <resource_name> <context> <name>" || exit 1
ensure_bin krr

RESOURCE_NAME="$(normalize_kind "$RESOURCE_NAME")"

krr_resource_type() {
  case "$1" in
    deployments) echo Deployment ;;
    statefulsets) echo StatefulSet ;;
    daemonsets) echo DaemonSet ;;
    cronjobs) echo CronJob ;;
    jobs) echo Job ;;
    *) echo "" ;;
  esac
}

ARGS=(simple --cluster "$CONTEXT")

if [ -n "${PROMETHEUS_URL:-}" ]; then
  ARGS+=(--prometheus-url "$PROMETHEUS_URL")
fi
if [ -n "${KRR_HISTORY_HOURS:-}" ]; then
  ARGS+=(--history_duration "$KRR_HISTORY_HOURS")
fi
# shellcheck disable=SC2206
if [ -n "${KRR_EXTRA_ARGS:-}" ]; then
  EXTRA=( $KRR_EXTRA_ARGS )
  ARGS+=("${EXTRA[@]}")
fi

if [ "$RESOURCE_NAME" = "namespaces" ]; then
  echo "=== KRR 命名空间建议: $NAME (context=$CONTEXT) ==="
  ARGS+=(-n "$NAME")
else
  RTYPE="$(krr_resource_type "$RESOURCE_NAME")"
  if [ -z "$RTYPE" ]; then
    echo "不支持的资源类型: $RESOURCE_NAME" >&2
    echo "支持: namespaces / deployments / statefulsets / daemonsets / cronjobs / jobs" >&2
    pause_exit 1
  fi

  kctl_init "$CONTEXT" "$NAMESPACE"
  SELECTOR=$("${KCTL[@]}" get "$RESOURCE_NAME" "$NAME" \
    -o go-template='{{range $k,$v := .metadata.labels}}{{$k}}={{$v}},{{end}}' 2>/dev/null | sed 's/,$//')

  echo "=== KRR 资源建议: $RESOURCE_NAME/$NAME (ns=$NAMESPACE, context=$CONTEXT) ==="
  ARGS+=(-n "$NAMESPACE" -r "$RTYPE")
  if [ -n "$SELECTOR" ]; then
    echo "selector: $SELECTOR"
    ARGS+=(--selector "$SELECTOR")
  else
    echo "WARN: 资源无 labels，将扫描该命名空间下全部 $RTYPE" >&2
  fi
fi

echo ""
if ! krr "${ARGS[@]}"; then
  echo "" >&2
  echo "KRR 失败。常见原因：集群无 Prometheus / 指标不足 / 无法自动发现。" >&2
  echo "可设 PROMETHEUS_URL=http://... 后重试。" >&2
  pause_exit 1
fi

pause_exit
