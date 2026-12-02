#!/bin/bash
## 复制 deploy/pod（依赖 duplik8s）

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

NAMESPACE="${1:-}"
RESOURCE_NAME="${2:-}"
CONTEXT="${3:-}"
NAME="${4:-}"

require_args 4 $# "<namespace> <resource_name> <context> <name>" || exit 1
ensure_bin duplik8s
RESOURCE_NAME="$(normalize_kind "$RESOURCE_NAME")"

case "$RESOURCE_NAME" in
  deployments) KIND=deploy ;;
  pods) KIND=pod ;;
  *)
    echo "仅支持 pods / deployments，当前: $RESOURCE_NAME"
    pause_exit 1
    ;;
esac

duplik8s "$KIND" "$NAME" -n "$NAMESPACE" --context "$CONTEXT"
pause_exit
