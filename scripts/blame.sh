#!/bin/bash
## kubectl-blame：标注资源字段由谁修改
## 用法: blame.sh <resource_name> <name> [namespace] [context]

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

RESOURCE_NAME="${1:-}"
NAME="${2:-}"
NAMESPACE="${3:-}"
CONTEXT="${4:-}"

require_args 2 $# "<resource_name> <name> [namespace] [context]" || exit 1
ensure_bin kubectl-blame

args=("$RESOURCE_NAME" "$NAME")

case "$(normalize_kind "$RESOURCE_NAME")" in
  namespaces|nodes|persistentvolumes|clusterroles|clusterrolebindings|storageclasses|csidrivers|csinodes|priorityclasses)
    ;;
  *)
    if [ -n "$NAMESPACE" ]; then
      args+=(-n "$NAMESPACE")
    fi
    ;;
esac

if [ -n "$CONTEXT" ]; then
  args+=(--context "$CONTEXT")
fi

kubectl-blame "${args[@]}"
pause_exit
