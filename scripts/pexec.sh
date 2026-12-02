#!/bin/bash
## 批量在 DaemonSet / StatefulSet / Deployment / Namespace 的 Pod 中执行命令

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

NAMESPACE="${1:-}"
RESOURCE_NAME="${2:-}"
CONTEXT="${3:-}"
NAME="${4:-}"

require_args 4 $# "<namespace> <resource_name> <context> <name>" || exit 1
RESOURCE_NAME="$(normalize_kind "$RESOURCE_NAME")"

read -rp "Enter the command to execute in pods: " COMMAND
if [ -z "$COMMAND" ]; then
  echo "命令不能为空"
  pause_exit 1
fi

if [ "$RESOURCE_NAME" = "namespaces" ]; then
  POD_NAMES=$(kubectl get pods -n "$NAME" --context="$CONTEXT" -o jsonpath='{.items[*].metadata.name}')
  EXEC_NS="$NAME"
else
  LABEL_JSON=$(kubectl get "$RESOURCE_NAME" "$NAME" -n "$NAMESPACE" --context="$CONTEXT" -o jsonpath='{.spec.selector.matchLabels}')
  LABEL_SELECTOR=$(echo "$LABEL_JSON" | sed 's/[{}]//g' | sed 's/"//g' | sed 's/:/=/g' | sed 's/,/ /g' | awk '{$1=$1; print}')
  POD_NAMES=$(kubectl get pods -n "$NAMESPACE" -l "$LABEL_SELECTOR" --context="$CONTEXT" -o jsonpath='{.items[*].metadata.name}' | tr ' ' '\n')
  EXEC_NS="$NAMESPACE"
fi

for POD in $POD_NAMES; do
  [ -z "$POD" ] && continue
  echo "Executing command in pod: $POD"
  kubectl exec -n "$EXEC_NS" "$POD" --context="$CONTEXT" -- /bin/bash -c "timeout 5 $COMMAND" || true
  echo -e '\n\n'
  sleep 1
done

pause_exit
