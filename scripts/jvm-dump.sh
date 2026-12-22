#!/usr/bin/env bash
# 一次性抓 Java 线程和堆，不进交互 shell
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_USER_DEBUG_IMAGE="${DEBUG_IMAGE-}"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"
# shellcheck source=lib/debug.sh
source "${SCRIPT_DIR}/lib/debug.sh"

# 容器内找 java：看 /proc/pid/exe，避免把 javascript 当成 JVM
FIND_JAVA='
for p in /proc/[0-9]*; do
  [ -r "$p/cmdline" ] || continue
  pid=${p##*/}
  exe=$(readlink "$p/exe" 2>/dev/null || true)
  base=${exe##*/}
  cmd=$(tr "\0" " " < "$p/cmdline" 2>/dev/null || true)
  first=${cmd%% *}
  first=${first##*/}
  if [ "$base" != "java" ] && [ "$first" != "java" ]; then
    continue
  fi
  printf "%s\t%s\n" "$pid" "$cmd"
done
'

norm_arch() {
  case "$1" in
    x86_64|amd64) echo amd64 ;;
    aarch64|arm64) echo arm64 ;;
    *) echo "$1" ;;
  esac
}

# 按节点架构准备 jattach。拷进容器执行，必须和节点架构一致
ensure_jattach() {
  local arch=$1 host dir dest
  host=$(norm_arch "$(uname -m)")
  if [ "$arch" = "$host" ]; then
    ensure_bin jattach >&2
    if [ -x "${K9S_BIN}/jattach" ]; then
      echo "${K9S_BIN}/jattach"
    else
      command -v jattach
    fi
    return 0
  fi
  dir="${K9S_BIN}/arch-${arch}"
  dest="${dir}/jattach"
  if [ ! -x "$dest" ]; then
    mkdir -p "$dir"
    echo "节点架构是 ${arch}，单独下载 jattach" >&2
    ARCH="$arch" bash "${_SCRIPTS_DIR}/download-bins.sh" "$dir" jattach >&2
  fi
  echo "$dest"
}

dump_root() {
  local stamp root
  root=${DUMP_DIR:-${HOME}/k9s-dumps}
  stamp=$(date +%Y%m%d-%H%M%S)
  DUMP_OUT="${root}/${NAMESPACE}/${TARGET_POD}/${stamp}"
  mkdir -p "$DUMP_OUT"
}

attach_failed() {
  local errfile=$1
  [ -f "$errfile" ] || return 1
  grep -qiE 'not permitted|cannot attach|could not attach|operation not permitted|ptrace' "$errfile"
}

run_jattach() {
  local bin=$1 ctr=$2 pid=$3
  shift 3
  "${KCTL[@]}" exec "$TARGET_POD" -c "$ctr" -- "$bin" "$pid" "$@"
}

install_jattach_into() {
  local ctr=$1 local_bin=$2 remote=$3
  chmod +x "$local_bin"
  if ! "${KCTL[@]}" cp "$local_bin" "${NAMESPACE}/${TARGET_POD}:${remote}" -c "$ctr"; then
    echo "拷贝 jattach 到容器失败（容器里需要有 tar）"
    return 1
  fi
  "${KCTL[@]}" exec "$TARGET_POD" -c "$ctr" -- /bin/sh -c "chmod +x '$remote'" >/dev/null 2>&1 || true
}

cleanup_remote_files() {
  local ctr=$1
  [ -n "$ctr" ] || return 0
  "${KCTL[@]}" exec "$TARGET_POD" -c "$ctr" -- /bin/sh -c 'rm -f /tmp/k9s-jattach /tmp/k9s-heap.hprof /dev/shm/k9s-jattach /dev/shm/k9s-heap.hprof' >/dev/null 2>&1 || true
}

# jattach 无参数也会非 0 退出；能打出用法说明就说明二进制能跑
jattach_runs() {
  local ctr=$1 bin=$2 out
  out=$("${KCTL[@]}" exec "$TARGET_POD" -c "$ctr" -- "$bin" 2>&1 || true)
  case "$out" in
    *"Exec format error"*)
      echo "$out"
      return 2
      ;;
    *"Permission denied"*)
      echo "$out"
      return 1
      ;;
  esac
  return 0
}

# 在能跑 jattach 的容器里抓。heap_path 是 JVM 眼里的路径
capture_dumps() {
  local ctr=$1 bin=$2 pid=$3
  echo "抓线程 pid=${pid}"
  if ! run_jattach "$bin" "$ctr" "$pid" threaddump >"${DUMP_OUT}/thread.txt" 2>"${DUMP_OUT}/thread.err"; then
    echo "线程转储失败"
    [ -s "${DUMP_OUT}/thread.err" ] && cat "${DUMP_OUT}/thread.err"
    [ -s "${DUMP_OUT}/thread.txt" ] && cat "${DUMP_OUT}/thread.txt"
    return 1
  fi
  [ -s "${DUMP_OUT}/thread.err" ] && cat "${DUMP_OUT}/thread.err"
  cat "${DUMP_OUT}/thread.txt"
  echo "线程已保存: ${DUMP_OUT}/thread.txt"

  echo "抓堆（会暂停 JVM，大堆可能要几十秒）"
  if ! run_jattach "$bin" "$ctr" "$pid" dumpheap /tmp/k9s-heap.hprof >"${DUMP_OUT}/heap.err" 2>&1; then
    echo "堆转储失败"
    cat "${DUMP_OUT}/heap.err"
    return 1
  fi
  cat "${DUMP_OUT}/heap.err"
  return 0
}

# 堆文件在 JVM 容器的 /tmp。有 tar 就直接 cp，否则经调试容器从 /proc/pid/root 拷
fetch_heap() {
  local ctr=$1 pid=$2
  echo "正在把堆拷到本机..."
  if "${KCTL[@]}" cp "${NAMESPACE}/${TARGET_POD}:/tmp/k9s-heap.hprof" "${DUMP_OUT}/heap.hprof" -c "$TARGET_CTR" 2>"${DUMP_OUT}/cp.err"; then
    :
  elif [ "$ctr" != "$TARGET_CTR" ] && "${KCTL[@]}" exec "$TARGET_POD" -c "$ctr" -- /bin/sh -c "cp '/proc/${pid}/root/tmp/k9s-heap.hprof' /tmp/k9s-heap.hprof" \
    && "${KCTL[@]}" cp "${NAMESPACE}/${TARGET_POD}:/tmp/k9s-heap.hprof" "${DUMP_OUT}/heap.hprof" -c "$ctr"; then
    :
  else
    [ -s "${DUMP_OUT}/cp.err" ] && cat "${DUMP_OUT}/cp.err"
    echo "kubectl cp 失败。JVM 容器里的堆还在 /tmp/k9s-heap.hprof"
    return 1
  fi
  if [ ! -s "${DUMP_OUT}/heap.hprof" ]; then
    echo "本机堆文件是空的"
    return 1
  fi
  ls -lh "${DUMP_OUT}/thread.txt" "${DUMP_OUT}/heap.hprof"
  echo "堆已保存: ${DUMP_OUT}/heap.hprof"
}

pick_java_pid() {
  local lines count pref
  lines=$(printf '%s\n' "$1" | sed '/^$/d')
  if [ -z "$lines" ]; then
    return 1
  fi
  count=$(printf '%s\n' "$lines" | wc -l)
  count=${count// /}
  if [ "$count" -eq 1 ]; then
    printf '%s\n' "$lines" | awk -F'\t' '{print $1}'
    return 0
  fi
  echo "有多个 Java 进程:" >&2
  printf '%s\n' "$lines" | cat -n >&2
  read -rp "选序号: " pref </dev/tty
  printf '%s\n' "$lines" | awk -F'\t' -v n="$pref" 'NR==n{print $1}'
}

dump_via_ephemeral() {
  local known_pid=$1 local_bin=$2
  local eph="jdump$(date +%H%M%S)" image lines pid cmd
  use_debug_image ""
  image=$IMAGE
  echo "容器里不能直接挂 JVM，改用调试容器 ${eph}（镜像 ${image}）"
  echo "这个调试容器会留在 Pod spec 里，删不掉单个临时容器"
  if ! kubectl debug "$TARGET_POD" \
    --context="$CONTEXT" \
    -n "$NAMESPACE" \
    --container="$eph" \
    --image="$image" \
    --target="$TARGET_CTR" \
    --share-processes \
    -- /bin/sh -c 'sleep 3600'; then
    echo "创建调试容器失败"
    return 1
  fi

  local i started=""
  for i in $(seq 1 40); do
    started=$("${KCTL[@]}" get pod "$TARGET_POD" -o go-template='{{range .status.ephemeralContainerStatuses}}{{if eq .name "'"$eph"'"}}{{if .state.running}}yes{{else if .state.waiting}}{{.state.waiting.reason}}{{end}}{{end}}{{end}}' 2>/dev/null || true)
    [ "$started" = "yes" ] && break
    case "$started" in
      ImagePullBackOff|ErrImagePull|CreateContainerError|RunContainerError|CrashLoopBackOff)
        echo "调试容器起不来: $started"
        return 1
        ;;
    esac
    sleep 3
  done
  if [ "$started" != "yes" ]; then
    echo "调试容器超时未就绪: ${started:-未知}"
    return 1
  fi

  lines=$("${KCTL[@]}" exec "$TARGET_POD" -c "$eph" -- /bin/sh -c "$FIND_JAVA" 2>/dev/null || true)
  if [ -n "$known_pid" ] && printf '%s\n' "$lines" | awk -F'\t' -v p="$known_pid" '$1==p{found=1} END{exit !found}'; then
    pid=$known_pid
  else
    pid=$(pick_java_pid "$lines" || true)
  fi
  if [ -z "$pid" ]; then
    echo "调试容器里没看到 Java 进程（目标容器可能已经退出）"
    return 1
  fi
  cmd=$(printf '%s\n' "$lines" | awk -F'\t' -v p="$pid" '$1==p{print $2; exit}')
  echo "目标 pid=${pid} ${cmd}"

  install_jattach_into "$eph" "$local_bin" /tmp/k9s-jattach || return 1
  if ! jattach_runs "$eph" /tmp/k9s-jattach; then
    cleanup_remote_files "$eph"
    return 1
  fi
  if ! capture_dumps "$eph" /tmp/k9s-jattach "$pid"; then
    cleanup_remote_files "$eph"
    return 1
  fi
  fetch_heap "$eph" "$pid"
  local rc=$?
  "${KCTL[@]}" exec "$TARGET_POD" -c "$eph" -- /bin/sh -c "rm -f /tmp/k9s-jattach /tmp/k9s-heap.hprof '/proc/${pid}/root/tmp/k9s-heap.hprof'" >/dev/null 2>&1 || true
  echo "调试容器 ${eph} 会留在这个 Pod 上，直到 Pod 被删掉"
  return "$rc"
}

cmd_dump() {
  local pod_var=$1 name=$2 resource=$3
  local state node arch local_bin lines need_eph pid cmd remote jr rc
  resolve_target "$pod_var" "$name" "$resource" || return 1
  choose_container dump || return 1
  state=$(container_state "$TARGET_CTR" || true)
  if [ "$state" != "Running" ]; then
    echo "容器 ${TARGET_CTR} 当前是 ${state:-未知}，进程不在，抓不了堆和线程。"
    echo "起不来的 Pod 用 Shift-Z 复制一份，看镜像、环境变量和挂载。"
    return 1
  fi
  echo "堆转储会暂停 JVM（Stop-The-World），大堆可能停几十秒。"
  node=$("${KCTL[@]}" get pod "$TARGET_POD" -o jsonpath='{.spec.nodeName}' 2>/dev/null || true)
  arch=$(norm_arch "$(kubectl --context="$CONTEXT" get node "$node" -o jsonpath='{.status.nodeInfo.architecture}' 2>/dev/null || uname -m)")
  local_bin=$(ensure_jattach "$arch") || return 1
  [ -n "$local_bin" ] && [ -x "$local_bin" ] || {
    echo "没有可用的 jattach"
    return 1
  }
  dump_root
  echo "输出目录: $DUMP_OUT"
  "${KCTL[@]}" exec "$TARGET_POD" -c "$TARGET_CTR" -- df -h /tmp 2>/dev/null | tail -1 || true

  need_eph=0
  lines=""
  if ! lines=$("${KCTL[@]}" exec "$TARGET_POD" -c "$TARGET_CTR" -- /bin/sh -c "$FIND_JAVA" 2>"${DUMP_OUT}/exec.err"); then
    cat "${DUMP_OUT}/exec.err" >&2 || true
    echo "容器里没有 shell，改走调试容器"
    need_eph=1
  elif ! "${KCTL[@]}" exec "$TARGET_POD" -c "$TARGET_CTR" -- /bin/sh -c 'command -v tar >/dev/null'; then
    echo "容器里没有 tar，kubectl cp 不可用，改走调试容器"
    need_eph=1
  fi

  pid=""
  remote=/tmp/k9s-jattach
  if [ "$need_eph" -eq 0 ]; then
    pid=$(pick_java_pid "$lines" || true)
    if [ -z "$pid" ]; then
      echo "容器 ${TARGET_CTR} 里没有 Java 进程"
      return 1
    fi
    cmd=$(printf '%s\n' "$lines" | awk -F'\t' -v p="$pid" '$1==p{print $2; exit}')
    echo "目标 pid=${pid} ${cmd}"
    if ! install_jattach_into "$TARGET_CTR" "$local_bin" "$remote"; then
      need_eph=1
    else
      jattach_runs "$TARGET_CTR" "$remote"
      jr=$?
      if [ "$jr" -eq 2 ]; then
        echo "jattach 架构和容器不一致"
        cleanup_remote_files "$TARGET_CTR"
        return 1
      fi
      if [ "$jr" -ne 0 ]; then
        remote=/dev/shm/k9s-jattach
        if ! install_jattach_into "$TARGET_CTR" "$local_bin" "$remote" || ! jattach_runs "$TARGET_CTR" "$remote"; then
          need_eph=1
        fi
      fi
    fi
  fi

  rc=0
  if [ "$need_eph" -eq 0 ]; then
    if ! capture_dumps "$TARGET_CTR" "$remote" "$pid"; then
      if attach_failed "${DUMP_OUT}/thread.err" || attach_failed "${DUMP_OUT}/heap.err"; then
        echo "当前用户挂不上 JVM，改用调试容器"
        need_eph=1
      else
        rc=1
      fi
    elif ! fetch_heap "$TARGET_CTR" "$pid"; then
      rc=1
    fi
    cleanup_remote_files "$TARGET_CTR"
  fi
  if [ "$need_eph" -eq 1 ]; then
    dump_via_ephemeral "$pid" "$local_bin"
    rc=$?
  fi
  return "$rc"
}

NAMESPACE="${1:-}"
PODV="${2:-}"
NAMEV="${3:-}"
CONTEXT="${4:-}"
RESOURCEV="${5:-}"
require_args 4 $# "<namespace> <pod> <name> <context> [resource]" || exit 1
kctl_init "$CONTEXT" "$NAMESPACE"
cmd_dump "$PODV" "$NAMEV" "$RESOURCEV"
pause_exit $?
