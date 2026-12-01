#!/bin/bash
export PATH=$PATH:~/.config/k9s/bin

## Inspektor Gadget 统一菜单
## 由 plugins.yaml 注入: POD NAME NAMESPACE CONTEXT KUBECONFIG RESOURCE_NAME
## 可选参数: $1 = 预选 gadget（dns|tcp|tcpdrop|tcpretrans|oom|exec|open|sni）
##
## 依赖: kubectl>=1.30, kubectl debug node --profile=sysadmin
## 本集群需 RUNTIME_PATH=/host/opt/kube/bin/containerd-bin/runc
## 内网: export IG_IMAGE=easzlab.io.local:30500/inspektor-gadget/ig:v0.43.0

IG_VERSION="${IG_VERSION:-v0.43.0}"
IG_IMAGE="${IG_IMAGE:-ghcr.io/inspektor-gadget/ig:${IG_VERSION}}"
RUNTIME_PATH="${RUNTIME_PATH:-/host/opt/kube/bin/containerd-bin/runc}"
# cosign 验签会拖慢/卡住 ghcr 拉取；集群内排障默认关闭
VERIFY_IMAGE="${VERIFY_IMAGE:-false}"
PRESELECT="${1:-}"

GREEN='\033[0;32m'
RED='\033[0;31m'
BLUE='\033[0;34m'
YELLOW='\033[0;33m'
NC='\033[0m'

KUBECTL_VERSION=$(kubectl version --client 2>/dev/null | awk '/Client Version:/{print $NF}')
MINOR=$(echo "$KUBECTL_VERSION" | sed -E 's/^v?[0-9]+\.([0-9]+).*/\1/')
if [ -z "$MINOR" ] || [ "$MINOR" -lt 30 ]; then
  echo -e "${RED}kubectl version 1.30+ required (current: ${KUBECTL_VERSION:-unknown})${NC}"
  read -rp "按任意键退出: " _
  exit 1
fi

KUBE_ARGS=(--context="$CONTEXT")
[ -n "$KUBECONFIG" ] && [ "$KUBECONFIG" != '$KUBECONFIG' ] && KUBE_ARGS=(--kubeconfig="$KUBECONFIG" "${KUBE_ARGS[@]}")

# ---- 解析作用域 ----
SCOPE=""   # container|pod|node
TARGET_POD=""
TARGET_CONTAINER=""
TARGET_NODE=""
FILTER_ARGS=()

if [ -n "$POD" ] && [ "$POD" != '$POD' ]; then
  SCOPE=container
  TARGET_POD="$POD"
  TARGET_CONTAINER="$NAME"
  TARGET_NODE=$(kubectl get pod "$POD" -n "$NAMESPACE" "${KUBE_ARGS[@]}" -o jsonpath='{.spec.nodeName}')
  FILTER_ARGS=(-F "k8s.podName==$TARGET_POD" -F "k8s.containerName==$TARGET_CONTAINER")
elif [ "$RESOURCE_NAME" = "nodes" ] || [ "$RESOURCE_NAME" = "node" ]; then
  SCOPE=node
  TARGET_NODE="$NAME"
elif [ -n "$NAMESPACE" ] && [ -n "$NAME" ]; then
  SCOPE=pod
  TARGET_POD="$NAME"
  TARGET_NODE=$(kubectl get pod "$NAME" -n "$NAMESPACE" "${KUBE_ARGS[@]}" -o jsonpath='{.spec.nodeName}')
  FILTER_ARGS=(-F "k8s.podName==$TARGET_POD")
else
  echo -e "${RED}缺少必要上下文（请在 Pod / 容器 / Node 视图触发）${NC}"
  read -rp "按任意键退出: " _
  exit 1
fi

if [ -z "$TARGET_NODE" ]; then
  echo -e "${RED}无法确定目标节点（Pod 可能未调度）${NC}"
  read -rp "按任意键退出: " _
  exit 1
fi

# ---- gadget 定义: key|显示名|ig镜像名|默认fields(空=用gadget默认) ----
GADGET_LIST=(
  "dns|DNS 查询追踪 (trace_dns)|trace_dns|k8s.podName,src,dst,qr,qtype,name,rcode,latency_ns"
  "tcp|TCP 连接追踪 (trace_tcp)|trace_tcp|k8s.podName,src,dst,type,error"
  "tcpdrop|TCP 丢包 (trace_tcpdrop)|trace_tcpdrop|k8s.podName,src,dst,state,tcpflags"
  "tcpretrans|TCP 重传 (trace_tcpretrans)|trace_tcpretrans|k8s.podName,src,dst,state"
  "oom|OOM 杀进程 (trace_oomkill)|trace_oomkill|k8s.podName,fuid,fpid,fcomm,tpid,tcomm,pages"
  "exec|进程执行 (trace_exec)|trace_exec|k8s.podName,comm,pid,args"
  "open|打开文件 (trace_open)|trace_open|k8s.podName,comm,fname,flags"
  "sni|TLS SNI 追踪 (trace_sni)|trace_sni|k8s.podName,name"
)

pick_gadget() {
  local key=$1 line
  for line in "${GADGET_LIST[@]}"; do
    if [ "${line%%|*}" = "$key" ]; then
      echo "$line"
      return 0
    fi
  done
  return 1
}

clear
echo "========== Inspektor Gadget =========="
echo "镜像:   $IG_IMAGE"
echo "节点:   $TARGET_NODE"
case "$SCOPE" in
  container) echo "目标:   容器 $TARGET_CONTAINER @ Pod $TARGET_POD / $NAMESPACE" ;;
  pod)       echo "目标:   Pod $TARGET_POD / $NAMESPACE" ;;
  node)      echo "目标:   整节点（不过滤 Pod）" ;;
esac
echo "RUNTIME: $RUNTIME_PATH"
echo "提示:   Ctrl-C 结束追踪"
echo -e "说明:   ${YELLOW}安静 Pod 默认几乎无事件；另开终端 kubectl exec / curl 造流量${NC}"
echo "────────────────────────────────────────"

GADGET_KEY="$PRESELECT"
if [ -z "$GADGET_KEY" ]; then
  echo "选择要运行的 Gadget:"
  options=()
  keys=()
  for line in "${GADGET_LIST[@]}"; do
    keys+=("${line%%|*}")
    options+=("$(echo "$line" | cut -d'|' -f2)")
  done
  options+=("退出")
  select opt in "${options[@]}"; do
    if [ "$REPLY" -eq "${#options[@]}" ]; then
      exit 0
    fi
    if [ -n "$REPLY" ] && [ "$REPLY" -ge 1 ] && [ "$REPLY" -lt "${#options[@]}" ]; then
      GADGET_KEY="${keys[$((REPLY-1))]}"
      break
    fi
    echo "无效选项"
  done
fi

LINE=$(pick_gadget "$GADGET_KEY") || {
  echo -e "${RED}未知 gadget: $GADGET_KEY${NC}"
  echo "可选: dns tcp tcpdrop tcpretrans oom exec open sni"
  read -rp "按任意键退出: " _
  exit 1
}

GADGET_NAME=$(echo "$LINE" | cut -d'|' -f3)
GADGET_FIELDS=$(echo "$LINE" | cut -d'|' -f4)
GADGET_LABEL=$(echo "$LINE" | cut -d'|' -f2)

echo ""
echo -e "${GREEN}启动: ${BLUE}${GADGET_LABEL}${NC}"
case "$GADGET_KEY" in
  exec|open)
    echo -e "${YELLOW}建议: kubectl -n $NAMESPACE exec -it $TARGET_POD -- sh  再执行 ls/date 等${NC}"
    ;;
  dns|tcp|sni)
    echo -e "${YELLOW}建议: 在 Pod 内 wget/curl/nslookup，或访问该服务触发流量${NC}"
    ;;
  tcpdrop|tcpretrans)
    echo -e "${YELLOW}提示: 依赖真实丢包/重传；安静链路可能长时间无输出${NC}"
    if [ "$GADGET_KEY" = "tcpretrans" ]; then
      echo -e "${YELLOW}注意: 内核 7.x 上 trace_tcpretrans 可能因 CO-RE 加载失败${NC}"
    fi
    ;;
  oom)
    echo -e "${YELLOW}提示: 仅在发生 OOM Kill 时有事件；平时为空属正常${NC}"
    ;;
esac
echo "────────────────────────────────────────"

IG_ARGS=(run "${GADGET_NAME}:${IG_VERSION}" --pull=missing)
if [ "$VERIFY_IMAGE" = "false" ] || [ "$VERIFY_IMAGE" = "0" ]; then
  IG_ARGS+=(--verify-image=false)
fi
# node 作用域不加 pod 过滤；其余加
if [ "$SCOPE" != "node" ] && [ ${#FILTER_ARGS[@]} -gt 0 ]; then
  IG_ARGS+=("${FILTER_ARGS[@]}")
fi
if [ -n "$GADGET_FIELDS" ]; then
  IG_ARGS+=(--fields "$GADGET_FIELDS")
fi

# ig 镜像无 sh，必须直接 exec ig；RUNTIME_PATH 用 --env 注入
kubectl debug "${KUBE_ARGS[@]}" -q --profile=sysadmin -it \
  --env "RUNTIME_PATH=${RUNTIME_PATH}" \
  --image="$IG_IMAGE" \
  "node/$TARGET_NODE" -- \
  ig "${IG_ARGS[@]}"
ec=$?

echo ""
if [ $ec -ne 0 ]; then
  echo -e "${YELLOW}退出码: $ec${NC}"
  echo "若报 container-collection: 检查 RUNTIME_PATH / 节点 runc 路径"
  echo "若报 bad CO-RE relocation: 当前内核与该 gadget 不兼容（常见于 tcpretrans）"
  echo "若报 pulling image / not found: 检查节点访问 ghcr.io，或预拉 gadget 镜像"
fi
read -rp "按任意键退出: " _
exit $ec
