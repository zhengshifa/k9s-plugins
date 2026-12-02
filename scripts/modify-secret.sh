#!/bin/bash
## 直接读取 secret 明文并支持修改（依赖 kubectl-modify-secret）

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

NAMESPACE="${1:-}"
RESOURCE_NAME="${2:-}"
CONTEXT="${3:-}"
NAME="${4:-}"

require_args 4 $# "<namespace> <resource_name> <context> <name>" || exit 1
ensure_bin kubectl-modify-secret

kubectl modify_secret "$NAME" -n "$NAMESPACE" --context="$CONTEXT"
pause_exit
