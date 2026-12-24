#!/bin/bash
## Inspektor Gadget 菜单
## 由 plugins.yaml 注入: POD NAME NAMESPACE CONTEXT KUBECONFIG RESOURCE_NAME
## 可选参数: $1 = 预选 gadget（dns|tcp|tcpdrop|tcpretrans|oom|exec|open|sni|pcap）
##
## 不在集群里常驻安装。用 kubectl debug node 在目标节点上跑 ig。
## 依赖 kubectl>=1.30。本集群 runc 路径用 RUNTIME_PATH。
## 内网拉不到 ghcr 时: export IG_IMAGE=${REGISTRY}/inspektor-gadget/ig:${IG_VERSION}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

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
  echo -e "${RED}需要 kubectl 1.30+（当前: ${KUBECTL_VERSION:-未知}）${NC}"
  pause_exit 1
fi

KUBE_ARGS=(--context="$CONTEXT")
[ -n "$KUBECONFIG" ] && [ "$KUBECONFIG" != '$KUBECONFIG' ] && KUBE_ARGS=(--kubeconfig="$KUBECONFIG" "${KUBE_ARGS[@]}")

SCOPE=""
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
  echo -e "${RED}缺少上下文（在 Pod、容器或 Node 视图里按 Ctrl-J）${NC}"
  pause_exit 1
fi

if [ -z "$TARGET_NODE" ]; then
  echo -e "${RED}无法确定目标节点（Pod 可能还没调度）${NC}"
  pause_exit 1
fi

# key|显示名|镜像名|fields（空则用 gadget 默认）
GADGET_LIST=(
  "dns|DNS 查询 (trace_dns)|trace_dns|k8s.podName,src,dst,qr,qtype,name,rcode,latency_ns"
  "tcp|TCP 连接 (trace_tcp)|trace_tcp|k8s.podName,src,dst,type,error"
  "tcpdrop|TCP 丢包 (trace_tcpdrop)|trace_tcpdrop|k8s.podName,src,dst,state,tcpflags"
  "tcpretrans|TCP 重传 (trace_tcpretrans)|trace_tcpretrans|k8s.podName,src,dst,state"
  "oom|OOM (trace_oomkill)|trace_oomkill|"
  "exec|进程执行 (trace_exec)|trace_exec|k8s.podName,comm,pid,args"
  "open|打开文件 (trace_open)|trace_open|k8s.podName,comm,fname,flags"
  "sni|TLS 域名 (trace_sni)|trace_sni|k8s.podName,name"
  "pcap|抓包存文件 (tcpdump)|tcpdump|"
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
  node)      echo "目标:   整节点" ;;
esac
echo "RUNTIME: $RUNTIME_PATH"
echo "提示:   追踪用 Ctrl-C 结束。安静的 Pod 可能一直没有事件"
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
  echo "可选: dns tcp tcpdrop tcpretrans oom exec open sni pcap"
  pause_exit 1
}

GADGET_NAME=$(echo "$LINE" | cut -d'|' -f3)
GADGET_FIELDS=$(echo "$LINE" | cut -d'|' -f4)
GADGET_LABEL=$(echo "$LINE" | cut -d'|' -f2)

base_ig_args() {
  IG_ARGS=(run "${GADGET_NAME}:${IG_VERSION}" --pull=missing)
  if [ "$VERIFY_IMAGE" = "false" ] || [ "$VERIFY_IMAGE" = "0" ]; then
    IG_ARGS+=(--verify-image=false)
  fi
  if [ "$SCOPE" != "node" ] && [ ${#FILTER_ARGS[@]} -gt 0 ]; then
    IG_ARGS+=("${FILTER_ARGS[@]}")
  fi
}

run_pcap() {
  local seconds bpf dest parent
  seconds="${PCAP_SECONDS:-}"
  bpf="${PCAP_FILTER:-}"
  if [ -z "$seconds" ]; then
    read -rp "抓取秒数 [30]: " seconds
    seconds="${seconds:-30}"
  fi
  if ! [[ "$seconds" =~ ^[0-9]+$ ]] || [ "$seconds" -lt 5 ] || [ "$seconds" -gt 1800 ]; then
    echo -e "${RED}秒数需在 5 到 1800 之间${NC}"
    pause_exit 1
  fi
  if [ -z "$bpf" ]; then
    read -rp "tcpdump 过滤（可空，例如 port 80）: " bpf
  fi
  parent="${DUMP_DIR:-$HOME/k9s-dumps}/pcap/${NAMESPACE:-node}/${TARGET_POD:-$TARGET_NODE}"
  mkdir -p "$parent"
  dest="${parent}/$(date +%Y%m%d-%H%M%S).pcapng"
  echo ""
  echo -e "${GREEN}抓 ${seconds} 秒，保存到 ${dest}${NC}"
  if [ "$SCOPE" = "node" ]; then
    echo -e "${YELLOW}当前是整节点，流量会很大，建议填端口过滤${NC}"
  fi
  base_ig_args
  IG_ARGS+=(--timeout "$seconds" -o pcap-ng)
  if [ -n "$bpf" ]; then
    IG_ARGS+=(--pf "$bpf")
  fi
  # 不用 -t，避免 tty 把 pcap 弄坏。-q 去掉 kubectl 自己的提示
  if ! kubectl debug "${KUBE_ARGS[@]}" -i -q --profile=sysadmin \
    --env "RUNTIME_PATH=${RUNTIME_PATH}" \
    --image="$IG_IMAGE" \
    "node/$TARGET_NODE" -- \
    ig "${IG_ARGS[@]}" >"$dest"; then
    echo -e "${YELLOW}抓包命令失败。节点要能拉 ${IG_IMAGE} 和 tcpdump:${IG_VERSION}${NC}"
    echo "若报 container-collection: 检查 RUNTIME_PATH"
    rm -f "$dest"
    pause_exit 1
  fi
  if [ ! -s "$dest" ]; then
    echo -e "${YELLOW}文件是空的。窗口内可能没有流量，或镜像里没有 tcpdump gadget${NC}"
    pause_exit 1
  fi
  echo "已写入: $dest"
  echo "节点上会留下 node-debugger Pod，确认不用后可删"
  pause_exit 0
}

if [ "$GADGET_KEY" = "pcap" ]; then
  run_pcap
fi

echo ""
echo -e "${GREEN}启动: ${BLUE}${GADGET_LABEL}${NC}"
case "$GADGET_KEY" in
  exec|open)
    echo -e "${YELLOW}建议: kubectl -n $NAMESPACE exec -it $TARGET_POD -- sh  再执行 ls/date${NC}"
    ;;
  dns|tcp|sni)
    echo -e "${YELLOW}建议: 在 Pod 里 curl / nslookup，或访问该服务${NC}"
    ;;
  tcpdrop|tcpretrans)
    echo -e "${YELLOW}只有真的丢包或重传时才有事件${NC}"
    ;;
  oom)
    echo -e "${YELLOW}只有发生 OOM Kill 时才有事件${NC}"
    ;;
esac
echo "────────────────────────────────────────"

base_ig_args
if [ -n "$GADGET_FIELDS" ]; then
  IG_ARGS+=(--fields "$GADGET_FIELDS")
fi

kubectl debug "${KUBE_ARGS[@]}" -q --profile=sysadmin -it \
  --env "RUNTIME_PATH=${RUNTIME_PATH}" \
  --image="$IG_IMAGE" \
  "node/$TARGET_NODE" -- \
  ig "${IG_ARGS[@]}"
ec=$?

echo ""
if [ "$ec" -ne 0 ]; then
  echo -e "${YELLOW}退出码: $ec${NC}"
  echo "若报 container-collection: 检查 RUNTIME_PATH / 节点 runc 路径"
  echo "若报 bad CO-RE relocation: 当前内核与该 gadget 不兼容"
  echo "若报 pulling image / not found: 节点访问不了 ghcr.io 时，把镜像同步到内网并设置 IG_IMAGE"
fi
pause_exit "$ec"
