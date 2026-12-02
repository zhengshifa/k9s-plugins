#!/bin/bash
## 查看 k8s 未使用的资源（依赖 kor）

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

NAMESPACE="${1:-}"
RESOURCE_NAME="${2:-}"
CONTEXT="${3:-}"
NAME="${4:-}"

require_args 4 $# "<namespace> <resource_name> <context> <name>" || exit 1
ensure_bin kor

# kor 对 --context 支持不一致，优先切换当前上下文
if command -v kubectx >/dev/null 2>&1; then
  kubectx "$CONTEXT" >/dev/null 2>&1 || true
fi

if [ "$RESOURCE_NAME" = "namespaces" ] || [ "$(normalize_kind "$RESOURCE_NAME")" = "namespaces" ]; then
  kor clusterrole,configmap,customresourcedefinition,deployment,daemonset,persistentvolume,persistentvolumeclaim,role,secret,serviceaccount,finalizer,StatefulSet,Job \
    -n "$NAME" --show-reason
else
  kor "$RESOURCE_NAME" -n "$NAMESPACE" --show-reason
fi

pause_exit
