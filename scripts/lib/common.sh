#!/usr/bin/env bash
# 公共 helper：由各插件脚本 source
# 用法: source "$(dirname "$0")/lib/common.sh"

_COMMON_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_SCRIPTS_DIR="$(cd "${_COMMON_DIR}/.." && pwd)"
K9S_BIN="${XDG_CONFIG_HOME:-$HOME/.config}/k9s/bin"
mkdir -p "$K9S_BIN"
export PATH="${K9S_BIN}:${PATH}"

# 内网默认值（可用环境变量覆盖）
: "${REGISTRY:=easzlab.io.local:30500}"
: "${DEBUG_IMAGE:=${REGISTRY}/netshoot:latest}"
: "${IG_VERSION:=v0.59.1}"
: "${IG_IMAGE:=ghcr.io/inspektor-gadget/ig:${IG_VERSION}}"
: "${RUNTIME_PATH:=/host/opt/kube/bin/containerd-bin/runc}"

# 按需下载缺失二进制到 ~/.config/k9s/bin
ensure_bin() {
  local name missing=()
  for name in "$@"; do
    if command -v "$name" >/dev/null 2>&1; then
      continue
    fi
    if [ -x "${K9S_BIN}/${name}" ]; then
      continue
    fi
    missing+=("$name")
  done
  if [ "${#missing[@]}" -eq 0 ]; then
    return 0
  fi
  echo "缺少依赖，正在下载: ${missing[*]}"
  echo "（目录: ${K9S_BIN}；慢可设 GITHUB_PROXY）"
  if ! bash "${_SCRIPTS_DIR}/download-bins.sh" "$K9S_BIN" "${missing[@]}"; then
    echo "下载失败: ${missing[*]}" >&2
    pause_exit 1
    return 1
  fi
  export PATH="${K9S_BIN}:${PATH}"
  for name in "${missing[@]}"; do
    if [ ! -x "${K9S_BIN}/${name}" ] && ! command -v "$name" >/dev/null 2>&1; then
      echo "下载后仍找不到: $name" >&2
      pause_exit 1
      return 1
    fi
  done
}

require_args() {
  local expected=$1 actual=$2 usage=$3
  if [ "$actual" -lt "$expected" ]; then
    echo "用法: $0 $usage" >&2
    pause_exit 1
    return 1
  fi
  return 0
}

normalize_kind() {
  case "$1" in
    po|pod|pods) echo pods ;;
    deploy|deployment|deployments) echo deployments ;;
    sts|statefulset|statefulsets) echo statefulsets ;;
    ds|daemonset|daemonsets) echo daemonsets ;;
    svc|service|services) echo services ;;
    job|jobs) echo jobs ;;
    cj|cronjob|cronjobs) echo cronjobs ;;
    ns|namespace|namespaces) echo namespaces ;;
    pvc|persistentvolumeclaim|persistentvolumeclaims) echo persistentvolumeclaims ;;
    secret|secrets) echo secrets ;;
    node|nodes) echo nodes ;;
    *) echo "$1" ;;
  esac
}

kctl_init() {
  local context=$1
  local ns=${2:-}
  if [ -n "$ns" ]; then
    KCTL=(kubectl --context="$context" -n "$ns")
  else
    KCTL=(kubectl --context="$context")
  fi
}

pause_exit() {
  local code=${1:-0}
  read -rp "按任意键退出: " _
  exit "$code"
}

pause() {
  read -rp "按任意键继续: " _
}
