#!/usr/bin/env bash
# kubectl debug 包装：镜像可用 DEBUG_IMAGE / REGISTRY 覆盖
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

MODE="${1:-}"
shift || true

case "$MODE" in
  pod)
    NAMESPACE="${1:-}"
    POD="${2:-}"
    TARGET="${3:-}"
    CONTEXT="${4:-}"
    require_args 4 $# "<namespace> <pod> <container> <context>" || exit 1
    exec kubectl debug -it \
      --context="$CONTEXT" \
      -n="$NAMESPACE" \
      "$POD" \
      --target="$TARGET" \
      --image="$DEBUG_IMAGE" \
      --share-processes \
      -- bash
    ;;
  node)
    NAME="${1:-}"
    CONTEXT="${2:-}"
    require_args 2 $# "<node> <context>" || exit 1
    exec kubectl debug "node/${NAME}" -it \
      --context="$CONTEXT" \
      --image="$DEBUG_IMAGE" \
      --share-processes \
      -- bash
    ;;
  *)
    echo "用法: $0 pod <ns> <pod> <container> <context>"
    echo "      $0 node <node> <context>"
    pause_exit 1
    ;;
esac
