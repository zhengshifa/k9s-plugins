#!/bin/bash
export PATH=$PATH:~/.config/k9s/bin

## 复制常用信息到剪贴板（无图形环境时写入 tmux buffer / 文件）
## 用法: copy-info.sh <namespace> <resource_name> <context> <name>

NAMESPACE=$1
RESOURCE_NAME=$2
CONTEXT=$3
NAME=$4

if [ -z "$NAMESPACE" ] || [ -z "$RESOURCE_NAME" ] || [ -z "$CONTEXT" ] || [ -z "$NAME" ]; then
  echo "用法: $0 <namespace> <resource_name> <context> <name>"
  read -rp "按任意键退出: " _
  exit 1
fi

KCTL=(kubectl --context="$CONTEXT" -n "$NAMESPACE")

case "$RESOURCE_NAME" in
  po|pod|pods) RESOURCE_NAME=pods ;;
  deploy|deployment|deployments) RESOURCE_NAME=deployments ;;
  sts|statefulset|statefulsets) RESOURCE_NAME=statefulsets ;;
  ds|daemonset|daemonsets) RESOURCE_NAME=daemonsets ;;
  svc|service|services) RESOURCE_NAME=services ;;
  node|nodes) RESOURCE_NAME=nodes ;;
esac

copy_text() {
  local text=$1
  local ok=0

  if [ -n "$text" ] && command -v tmux >/dev/null 2>&1 && [ -n "$TMUX" ]; then
    printf '%s' "$text" | tmux load-buffer - 2>/dev/null && ok=1
  fi
  if [ "$ok" -eq 0 ] && command -v xclip >/dev/null 2>&1 && [ -n "$DISPLAY" ]; then
    printf '%s' "$text" | xclip -selection clipboard 2>/dev/null && ok=1
  fi
  if [ "$ok" -eq 0 ] && command -v xsel >/dev/null 2>&1 && [ -n "$DISPLAY" ]; then
    printf '%s' "$text" | xsel --clipboard --input 2>/dev/null && ok=1
  fi
  if [ "$ok" -eq 0 ] && command -v wl-copy >/dev/null 2>&1; then
    printf '%s' "$text" | wl-copy 2>/dev/null && ok=1
  fi

  local out="/tmp/k9s-copy-${NAME}-$(date +%H%M%S).txt"
  printf '%s\n' "$text" >"$out"

  echo ""
  echo "──── 已准备复制内容 ────"
  echo "$text"
  echo "────────────────────────"
  if [ "$ok" -eq 1 ]; then
    echo "已写入剪贴板/tmux buffer"
  else
    echo "当前无图形剪贴板，内容已保存: $out"
    echo "可手动复制上方文本，或: cat $out"
  fi
}

get_pod_images() {
  "${KCTL[@]}" get pod "$NAME" \
    -o go-template='{{range .spec.containers}}{{.image}}{{"\n"}}{{end}}' 2>/dev/null
}

get_workload_images() {
  "${KCTL[@]}" get "$RESOURCE_NAME" "$NAME" \
    -o go-template='{{range .spec.template.spec.containers}}{{.image}}{{"\n"}}{{end}}' 2>/dev/null
}

get_selector() {
  case "$RESOURCE_NAME" in
    pods)
      "${KCTL[@]}" get pod "$NAME" \
        -o go-template='{{range $k,$v := .metadata.labels}}{{$k}}={{$v}},{{end}}' 2>/dev/null | sed 's/,$//'
      ;;
    deployments|statefulsets|daemonsets|services)
      "${KCTL[@]}" get "$RESOURCE_NAME" "$NAME" \
        -o go-template='{{range $k,$v := .spec.selector.matchLabels}}{{$k}}={{$v}},{{end}}' 2>/dev/null | sed 's/,$//'
      ;;
    *)
      echo ""
      ;;
  esac
}

clear
echo "========== 复制常用信息 =========="
echo "资源: $RESOURCE_NAME/$NAME  ns=$NAMESPACE  ctx=$CONTEXT"
echo ""
echo "选择要复制的内容:"
options=(
  "资源名称"
  "命名空间"
  "镜像列表"
  "Pod IP / ClusterIP"
  "所在节点"
  "Label Selector"
  "kubectl get 命令"
  "kubectl describe 命令"
  "kubectl logs 命令"
  "kubectl exec 命令"
  "全部摘要"
  "退出"
)
select opt in "${options[@]}"; do
  text=""
  case $REPLY in
    1) text="$NAME" ;;
    2) text="$NAMESPACE" ;;
    3)
      if [ "$RESOURCE_NAME" = "pods" ]; then
        text=$(get_pod_images | paste -sd ',' -)
      else
        text=$(get_workload_images | paste -sd ',' -)
      fi
      ;;
    4)
      if [ "$RESOURCE_NAME" = "pods" ]; then
        text=$("${KCTL[@]}" get pod "$NAME" -o jsonpath='{.status.podIP}' 2>/dev/null)
      elif [ "$RESOURCE_NAME" = "services" ]; then
        text=$("${KCTL[@]}" get svc "$NAME" -o jsonpath='{.spec.clusterIP}' 2>/dev/null)
      else
        text=$("${KCTL[@]}" get "$RESOURCE_NAME" "$NAME" -o jsonpath='{.status.podIP}' 2>/dev/null)
        [ -z "$text" ] && text="(该资源类型无 IP，请对 Pod/Service 使用)"
      fi
      ;;
    5)
      if [ "$RESOURCE_NAME" = "pods" ]; then
        text=$("${KCTL[@]}" get pod "$NAME" -o jsonpath='{.spec.nodeName}' 2>/dev/null)
      else
        text="(请对 Pod 使用)"
      fi
      ;;
    6) text=$(get_selector) ;;
    7) text="kubectl --context=$CONTEXT -n $NAMESPACE get $RESOURCE_NAME $NAME -o yaml" ;;
    8) text="kubectl --context=$CONTEXT -n $NAMESPACE describe $RESOURCE_NAME $NAME" ;;
    9)
      if [ "$RESOURCE_NAME" = "pods" ]; then
        text="kubectl --context=$CONTEXT -n $NAMESPACE logs $NAME --tail=100 -f"
      else
        sel=$(get_selector)
        text="kubectl --context=$CONTEXT -n $NAMESPACE logs -l $sel --tail=100 -f --all-containers=true"
      fi
      ;;
    10)
      if [ "$RESOURCE_NAME" = "pods" ]; then
        text="kubectl --context=$CONTEXT -n $NAMESPACE exec -it $NAME -- bash"
      else
        text="(请对 Pod 使用)"
      fi
      ;;
    11)
      img=""; ip=""; node=""; sel=""
      if [ "$RESOURCE_NAME" = "pods" ]; then
        img=$(get_pod_images | paste -sd ',' -)
        ip=$("${KCTL[@]}" get pod "$NAME" -o jsonpath='{.status.podIP}' 2>/dev/null)
        node=$("${KCTL[@]}" get pod "$NAME" -o jsonpath='{.spec.nodeName}' 2>/dev/null)
      else
        img=$(get_workload_images | paste -sd ',' -)
      fi
      sel=$(get_selector)
      text=$(cat <<EOF
name=$NAME
namespace=$NAMESPACE
context=$CONTEXT
kind=$RESOURCE_NAME
image=$img
ip=$ip
node=$node
selector=$sel
get=kubectl --context=$CONTEXT -n $NAMESPACE get $RESOURCE_NAME $NAME -o yaml
describe=kubectl --context=$CONTEXT -n $NAMESPACE describe $RESOURCE_NAME $NAME
EOF
)
      ;;
    12) break ;;
    *) echo "无效选项"; continue ;;
  esac

  if [ -z "$text" ]; then
    echo "未获取到内容"
  else
    copy_text "$text"
  fi
  echo ""
  read -rp "继续选择？直接回车继续，输入 q 退出: " cont
  [ "$cont" = "q" ] && break
  echo ""
  echo "再次选择:"
done

read -rp "按任意键退出: " _
