#!/bin/bash
## 查看资源依赖关系（依赖 kube-lineage）

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

NAMESPACE="${1:-}"
RESOURCE_NAME="${2:-}"
CONTEXT="${3:-}"
NAME="${4:-}"

require_args 4 $# "<namespace> <resource_name> <context> <name>" || exit 1
ensure_bin kube-lineage

if [ "$RESOURCE_NAME" = "pods" ]; then
  kube-lineage "$RESOURCE_NAME" "$NAME" --dependencies -n "$NAMESPACE" --context="$CONTEXT"

  labels=$(kubectl get "$RESOURCE_NAME" "$NAME" -n "$NAMESPACE" --context="$CONTEXT" \
    -o jsonpath='{.metadata.labels}' | sed 's/[{}"]//g' | awk -v RS=',' '{gsub(/:/,"="); print}')

  echo "$labels" | while IFS= read -r line; do
    [ -z "$line" ] && continue
    SVC=$(kubectl get svc -n "$NAMESPACE" --context="$CONTEXT" \
      -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.spec.selector}{"\n"}{end}' \
      | sed 's/":"/=/g' | grep "$line" | awk '{print $1}' | head -1)
    [ -n "$SVC" ] && kube-lineage svc "$SVC" --output=split --show-group -n "$NAMESPACE" --context="$CONTEXT"
  done
elif [[ "$RESOURCE_NAME" == "configmaps" || "$RESOURCE_NAME" == "deployments" || "$RESOURCE_NAME" == "cronjobs" || "$RESOURCE_NAME" == "role" || "$RESOURCE_NAME" == "statefulsets" || "$RESOURCE_NAME" == "daemonsets" ]]; then
  kube-lineage "$RESOURCE_NAME" "$NAME" --output=split --show-group -n "$NAMESPACE" --context="$CONTEXT"
elif [[ "$RESOURCE_NAME" == "clusterrolebindings" || "$RESOURCE_NAME" == "clusterroles" ]]; then
  kube-lineage "$RESOURCE_NAME" "$NAME" --output=split --show-group --context="$CONTEXT"
else
  kube-lineage "$RESOURCE_NAME" "$NAME" --dependencies -n "$NAMESPACE" --context="$CONTEXT"
fi

pause_exit
