#!/usr/bin/env bash
# 调试脚本共用：镜像选择、从 k9s 参数解析 Pod/容器
# 调用方要先保存 DEBUG_IMAGE，再 source common.sh，最后 source 本文件
#   _USER_DEBUG_IMAGE="${DEBUG_IMAGE-}"
#   source lib/common.sh
#   source lib/debug.sh

# 原先 plugins.yaml 里写死的调试镜像
PREVIOUS_DEBUG_IMAGE="easzlab.io.local:30500/netshoot:latest"

# 有 bash 用 bash（netshoot）；没有则用 sh（alpine 镜像没有 bash）
DEBUG_SHELL_CMD='if command -v bash >/dev/null 2>&1; then exec bash; else exec sh; fi'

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

is_blank() {
  [ -z "$1" ] || [ "$1" = '$POD' ] || [ "$1" = '$NAME' ] || [ "$1" = '$RESOURCE_NAME' ]
}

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

fit_dns_name() {
  local stem=$1 suffix=$2 name
  name="${stem}${suffix}"
  if [ "${#name}" -le 63 ]; then
    echo "$name"
    return 0
  fi
  stem="${stem:0:$((63 - ${#suffix}))}"
  while [ -n "$stem" ] && [ "${stem: -1}" = "-" ]; do
    stem="${stem%?}"
  done
  if [ -z "$stem" ]; then
    echo "dbg${suffix}"
    return 0
  fi
  echo "${stem}${suffix}"
}

pod_exists() {
  "${KCTL[@]}" get pod "$1" >/dev/null 2>&1
}

make_copy_name() {
  local pod=$1 suffix name
  suffix="-debug"
  name=$(fit_dns_name "$pod" "$suffix")
  if ! pod_exists "$name"; then
    echo "$name"
    return 0
  fi
  suffix="-d$(date +%H%M%S)"
  name=$(fit_dns_name "$pod" "$suffix")
  if ! pod_exists "$name"; then
    echo "$name"
    return 0
  fi
  suffix="-d${RANDOM}"
  fit_dns_name "$pod" "$suffix"
}

# 解析 k9s 传来的 Pod / 容器。容器视图有 POD+容器名；Pod 视图只有 NAME
resolve_target() {
  local pod_var=$1 name=$2 resource=$3
  resource=$(printf '%s' "$resource" | tr '[:upper:]' '[:lower:]')
  TARGET_POD=""
  TARGET_CTR=""
  if ! is_blank "$pod_var" && ! is_blank "$name" && [ "$pod_var" != "$name" ]; then
    TARGET_POD=$pod_var
    TARGET_CTR=$name
  elif [ "$resource" = "containers" ] || [ "$resource" = "container" ]; then
    TARGET_POD=$pod_var
    TARGET_CTR=$name
  else
    if ! is_blank "$name"; then
      TARGET_POD=$name
    else
      TARGET_POD=$pod_var
    fi
  fi
  if is_blank "$TARGET_POD"; then
    echo "缺少 Pod 名称"
    return 1
  fi
  if is_blank "$TARGET_CTR"; then
    TARGET_CTR=""
  fi
  return 0
}

list_containers() {
  local lines
  lines=$("${KCTL[@]}" get pod "$TARGET_POD" -o go-template='{{range .status.containerStatuses}}{{.name}}{{"\t"}}{{if .state.running}}Running{{else if .state.waiting}}{{.state.waiting.reason}}{{else if .state.terminated}}{{.state.terminated.reason}}{{else}}Unknown{{end}}{{"\n"}}{{end}}' 2>/dev/null || true)
  if [ -z "$lines" ]; then
    lines=$("${KCTL[@]}" get pod "$TARGET_POD" -o go-template='{{range .spec.containers}}{{.name}}{{"\t"}}Unknown{{"\n"}}{{end}}' 2>/dev/null || true)
  fi
  printf '%s\n' "$lines"
}

container_state() {
  local want=$1 line name state
  while IFS=$'\t' read -r name state; do
    [ "$name" = "$want" ] || continue
    printf '%s' "$state"
    return 0
  done < <(list_containers)
  return 1
}

# mode=copy 时优先选没起来的容器；mode=dump 时优先选 Running
choose_container() {
  local mode=$1
  local -a names=() states=()
  local line name state i pref
  while IFS=$'\t' read -r name state; do
    [ -n "$name" ] || continue
    names+=("$name")
    states+=("${state:-Unknown}")
  done < <(list_containers)

  if [ "${#names[@]}" -eq 0 ]; then
    echo "Pod 里没有容器: $TARGET_POD"
    return 1
  fi

  if [ -n "$TARGET_CTR" ]; then
    for name in "${names[@]}"; do
      [ "$name" = "$TARGET_CTR" ] && return 0
    done
    echo "Pod $TARGET_POD 里没有容器 $TARGET_CTR"
    return 1
  fi

  if [ "${#names[@]}" -eq 1 ]; then
    TARGET_CTR=${names[0]}
    echo "容器: $TARGET_CTR [${states[0]}]"
    return 0
  fi

  local -a preferred=()
  for i in "${!names[@]}"; do
    if [ "$mode" = "dump" ]; then
      [ "${states[$i]}" = "Running" ] && preferred+=("$i")
    else
      [ "${states[$i]}" != "Running" ] && preferred+=("$i")
    fi
  done
  if [ "${#preferred[@]}" -eq 1 ]; then
    i=${preferred[0]}
    TARGET_CTR=${names[$i]}
    echo "选中容器: $TARGET_CTR [${states[$i]}]"
    return 0
  fi

  echo "选择容器:"
  for i in "${!names[@]}"; do
    printf '  %d) %s  [%s]\n' "$((i + 1))" "${names[$i]}" "${states[$i]}"
  done
  read -rp "序号: " pref </dev/tty
  if ! [[ "$pref" =~ ^[0-9]+$ ]] || [ "$pref" -lt 1 ] || [ "$pref" -gt "${#names[@]}" ]; then
    echo "无效序号"
    return 1
  fi
  TARGET_CTR=${names[$((pref - 1))]}
  echo "容器: $TARGET_CTR"
  return 0
}
