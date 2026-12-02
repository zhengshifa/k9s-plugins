#!/bin/bash
## Gonzo 日志分析
## 用法: gonzo.sh <namespace> <pod> <context>

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

NAMESPACE="${1:-}"
NAME="${2:-}"
CONTEXT="${3:-}"

require_args 3 $# "<namespace> <pod> <context>" || exit 1
ensure_bin gonzo

kubectl logs --tail=100 -f "$NAME" -n "$NAMESPACE" --context "$CONTEXT" | gonzo
pause_exit
