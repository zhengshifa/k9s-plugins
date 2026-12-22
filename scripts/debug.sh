#!/usr/bin/env bash
# kubectl debug：默认沿用原先镜像，弹窗里可改成其他镜像
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# 只认调用前显式导出的 DEBUG_IMAGE；common.sh 里的默认值不覆盖原先镜像
_USER_DEBUG_IMAGE="${DEBUG_IMAGE-}"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

# 原先 plugins.yaml 里写死的调试镜像
PREVIOUS_DEBUG_IMAGE="easzlab.io.local:30500/netshoot:latest"

# 有 bash 用 bash（netshoot）；没有则用 sh（alpine 镜像没有 bash）
DEBUG_SHELL_CMD='if command -v bash >/dev/null 2>&1; then exec bash; else exec sh; fi'

# Arthas 镜像自带的是 Corretto 8，和目标 JVM 不在同一个文件系统。
# 直接 java -jar 会去认调试容器里的 /tmp/.java_pid，那个文件不是 socket。
# 拷到目标容器后，用目标自己的 java，经 chroot 挂载。
ARTHAS_ATTACH_CMD='
pid=""
for p in /proc/[0-9]*; do
  [ -r "$p/cmdline" ] || continue
  cmd=$(tr "\0" " " < "$p/cmdline" 2>/dev/null || true)
  case "$cmd" in
    *arthas-boot*) continue ;;
    *java*) pid=${p##*/}; break ;;
  esac
done
if [ -z "$pid" ]; then
  echo "没找到目标 Java 进程，进入 shell"
  exec sh
fi
echo "目标 Java pid=$pid exe=$(readlink "/proc/$pid/exe" 2>/dev/null || true)"
rm -f "/tmp/.java_pid${pid}"
cp -a /opt/arthas "/proc/${pid}/root/tmp/arthas-home"
echo "用目标容器里的 Java 挂载 Arthas"
chroot "/proc/${pid}/root" "$(readlink "/proc/${pid}/exe")" -jar /tmp/arthas-home/arthas-boot.jar "$pid" || true
rm -rf "/proc/${pid}/root/tmp/arthas-home"
echo "Arthas 已退出，已删除目标容器里的 /tmp/arthas-home"
exec sh
'

# 优先用本次传入的镜像，否则调用前设置的 DEBUG_IMAGE，再否则原先的镜像
use_debug_image() {
  local given="${1:-}"
  given="${given#"${given%%[![:space:]]*}"}"
  given="${given%"${given##*[![:space:]]}"}"
  if [ -n "$given" ]; then
    IMAGE="$given"
  elif [ -n "${_USER_DEBUG_IMAGE}" ]; then
    IMAGE="$_USER_DEBUG_IMAGE"
  else
    IMAGE="$PREVIOUS_DEBUG_IMAGE"
  fi
}

MODE="${1:-}"
shift || true

case "$MODE" in
  pod)
    NAMESPACE="${1:-}"
    POD="${2:-}"
    TARGET="${3:-}"
    CONTEXT="${4:-}"
    GIVEN_IMAGE="${5:-}"
    require_args 4 $# "<namespace> <pod> <container> <context> [image]" || exit 1
    use_debug_image "$GIVEN_IMAGE"
    echo "使用镜像: $IMAGE"
    ENTRY_CMD="$DEBUG_SHELL_CMD"
    case "$IMAGE" in
      *arthas*) ENTRY_CMD="$ARTHAS_ATTACH_CMD" ;;
    esac
    exec kubectl debug -it \
      --context="$CONTEXT" \
      -n="$NAMESPACE" \
      "$POD" \
      --target="$TARGET" \
      --image="$IMAGE" \
      --share-processes \
      -- /bin/sh -c "$ENTRY_CMD"
    ;;
  node)
    NAME="${1:-}"
    CONTEXT="${2:-}"
    GIVEN_IMAGE="${3:-}"
    require_args 2 $# "<node> <context> [image]" || exit 1
    use_debug_image "$GIVEN_IMAGE"
    echo "使用镜像: $IMAGE"
    exec kubectl debug "node/${NAME}" -it \
      --context="$CONTEXT" \
      --image="$IMAGE" \
      --share-processes \
      -- /bin/sh -c "$DEBUG_SHELL_CMD"
    ;;
  *)
    echo "用法: $0 pod <ns> <pod> <container> <context> [image]"
    echo "      $0 node <node> <context> [image]"
    pause_exit 1
    ;;
esac
