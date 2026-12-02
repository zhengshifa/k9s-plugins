#!/bin/bash
## 启动中间件客户端容器(--rm 退出即清),用于一次性手动调试
## 每个服务配独立的 entrypoint,不再依赖镜像自带 /bin/sh
##
##连接串直接以 URI/host 形式透传给客户端:
##  - postgresql: postgresql://user:password@host:5432/dbname
##  - redis:      redis://:password@host:6379/0
##  - mysql:      mysql://user:password@host:3306/dbname
##  - mongo:      mongodb://user:password@host:27017/dbname?authSource=admin
##  - minio:      http://access_key:secret_key@host:9000   (含 userinfo 的 URL)
##  - rocketmq:   host:9876                                (namesrv 地址)
##密码仅用于临时调试 pod,生产请走 secret
## REGISTRY 环境变量可覆盖镜像仓库前缀

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

NAMESPACE="${1:-}"
CONTEXT="${2:-}"
require_args 2 $# "<namespace> <context>" || exit 1

# 服务名 -> 镜像（REGISTRY 可覆盖）
declare -A images=(
  ["netshoot"]="${REGISTRY}/netshoot:latest"
  ["postgresql"]="${REGISTRY}/postgresql-client:latest"
  ["redis"]="${REGISTRY}/redis:7"
  ["mysql"]="${REGISTRY}/mysql:8.0"
  ["mongo"]="${REGISTRY}/mongo:7"
  ["minio-client"]="${REGISTRY}/minio/mc:RELEASE.2025-08-13T08-35-41Z"
  ["rocketmq"]="${REGISTRY}/apache/rocketmq:5.5.0"
)

# 连接串示例(用于 read prompt 提示,用户可粘贴完整字符串)
declare -A uri_examples=(
  ["postgresql"]="postgresql://user:password@host:5432/dbname"
  ["redis"]="redis://:password@host:6379/0"
  ["mysql"]="mysql://user:password@host:3306/dbname"
  ["mongo"]="mongodb://user:password@host:27017/dbname?authSource=admin"
  ["minio-client"]="http://access_key:secret_key@host:9000"
  ["rocketmq"]="host:9876"
)

# 收集容器内要执行的命令(数组形式,避免 URI 内的 : @ / ? 等被 word-split / glob)
# 输出全局 cmd
build_cmd() {
  local svc=$1 conn
  cmd=()
  case "$svc" in
    netshoot)
      cmd=(bash)
      ;;
    postgresql)
      read -rp "conn str [${uri_examples[$svc]}]: " conn
      [[ -z "$conn" ]] && return 1
      cmd=(psql "$conn")
      ;;
    redis)
      read -rp "conn str [${uri_examples[$svc]}]: " conn
      [[ -z "$conn" ]] && return 1
      cmd=(redis-cli -u "$conn")
      ;;
    mysql)
      read -rp "conn str [${uri_examples[$svc]}]: " conn
      [[ -z "$conn" ]] && return 1
      cmd=(mysql "$conn")
      ;;
    mongo)
      read -rp "conn str [${uri_examples[$svc]}]: " conn
      [[ -z "$conn" ]] && return 1
      cmd=(mongosh "$conn")
      ;;
    minio-client)
      # mc alias set 需要拆 host/access/secret;用临时 alias 名 "tmp",容器退出即丢
      # 跑完 mc alias set 再追加 sh,继续 ls/cp/rb 等操作
      read -rp "minio URL [${uri_examples[$svc]}]: " conn
      [[ -z "$conn" ]] && return 1
      local proto userinfo host rest
      proto="${conn%%://*}"
      rest="${conn#*://}"
      userinfo="${rest%%@*}"
      host="${rest##*@}"
      # 兼容 https 默认 443、http 默认 9000 端口省略;显式带端口则保留
      if [[ "$host" != *:* ]]; then
        if [[ "$proto" == "https" ]]; then host="${host}:443"; else host="${host}:9000"; fi
      fi
      cmd=(mc alias set tmp "$proto://${host}" "${userinfo%%:*}" "${userinfo##*:}" "&&" sh)
      ;;
    rocketmq)
      read -rp "namesrv addr [${uri_examples[$svc]}]: " conn
      [[ -z "$conn" ]] && return 1
      cmd=(mqadmin -n "$conn")
      ;;
  esac
}

echo "请选择要启动的客户端:"
select service in "${!images[@]}"; do
  if [[ -n "$service" && -n "${images[$service]}" ]]; then
    image_name="${images[$service]}"
    pod_name="${service}-pod"
    if ! build_cmd "$service"; then
      echo "已取消"
      break
    fi
    echo "正在部署 ${service} (image=${image_name})"
    echo "执行: ${cmd[*]}"
    kubectl run --rm -it -n "${NAMESPACE}" --context="${CONTEXT}" "${pod_name}" \
      --image="${image_name}" --restart=Never -- "${cmd[@]}"
    break
  else
    echo "无效选项,请重新选择。"
  fi
done