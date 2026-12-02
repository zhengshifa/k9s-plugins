#!/usr/bin/env bash
# 浏览 PVC（镜像可用 DEBUG_IMAGE / REGISTRY 覆盖）
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

NAMESPACE="${1:-}"
NAME="${2:-}"
CONTEXT="${3:-}"

require_args 3 $# "<namespace> <pvc> <context>" || exit 1
ensure_bin kubectl-browse-pvc

exec kubectl-browse-pvc \
  --image "$DEBUG_IMAGE" \
  --context "$CONTEXT" \
  -n "$NAMESPACE" \
  "$NAME"
