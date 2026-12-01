#!/bin/bash
export PATH=$PATH:~/.config/k9s/bin

## Stern 多副本日志（无 stern 时回退到 kubectl logs -l --all-containers -f）
## 用法: stern-logs.sh <namespace> <resource_name> <context> <name>
## 支持: pods / deployments / statefulsets / daemonsets / jobs

NAMESPACE=$1
RESOURCE_NAME=$2
CONTEXT=$3
NAME=$4

if [ -z "$NAMESPACE" ] || [ -z "$RESOURCE_NAME" ] || [ -z "$CONTEXT" ] || [ -z "$NAME" ]; then
  echo "用法: $0 <namespace> <resource_name> <context> <name>"
  read -rp "按任意键退出: " _
  exit 1
fi

case "$RESOURCE_NAME" in
  po|pod|pods) RESOURCE_NAME=pods ;;
  deploy|deployment|deployments) RESOURCE_NAME=deployments ;;
  sts|statefulset|statefulsets) RESOURCE_NAME=statefulsets ;;
  ds|daemonset|daemonsets) RESOURCE_NAME=daemonsets ;;
  job|jobs) RESOURCE_NAME=jobs ;;
esac

KCTL=(kubectl --context="$CONTEXT" -n "$NAMESPACE")
STERN_BIN=""
if command -v stern >/dev/null 2>&1; then
  STERN_BIN="$(command -v stern)"
elif [ -x "${HOME}/.config/k9s/bin/stern" ]; then
  STERN_BIN="${HOME}/.config/k9s/bin/stern"
fi

SELECTOR=""
QUERY=""
case "$RESOURCE_NAME" in
  pods)
    QUERY="$NAME"
    ;;
  deployments|statefulsets|daemonsets|jobs)
    SELECTOR=$("${KCTL[@]}" get "$RESOURCE_NAME" "$NAME" \
      -o go-template='{{range $k,$v := .spec.selector.matchLabels}}{{$k}}={{$v}},{{end}}' 2>/dev/null | sed 's/,$//')
    if [ -z "$SELECTOR" ]; then
      QUERY="$NAME"
    fi
    ;;
  *)
    QUERY="$NAME"
    ;;
esac

clear
echo "========== Stern 多副本日志 =========="
echo "上下文: $CONTEXT"
echo "命名空间: $NAMESPACE"
echo "资源: $RESOURCE_NAME/$NAME"
if [ -n "$SELECTOR" ]; then
  echo "选择器: $SELECTOR"
else
  echo "匹配: $QUERY"
fi
if [ -n "$STERN_BIN" ]; then
  echo "引擎: stern ($STERN_BIN)"
else
  echo "引擎: kubectl logs 回退（未安装 stern）"
fi
echo "提示: Ctrl-C 退出"
echo "────────────────────────────────────────"

read -rp "tail 行数 [100]: " TAIL
TAIL=${TAIL:-100}
read -rp "since (如 10m/1h，回车跳过): " SINCE

follow_with_stern() {
  local args=(--namespace "$NAMESPACE" --context "$CONTEXT" --tail "$TAIL" --timestamps --color always)
  [ -n "$SINCE" ] && args+=(--since "$SINCE")
  if [ -n "$SELECTOR" ]; then
    "$STERN_BIN" . --selector "$SELECTOR" "${args[@]}"
  else
    "$STERN_BIN" "$QUERY" "${args[@]}"
  fi
}

follow_with_kubectl() {
  local args=(logs --tail="$TAIL" --all-containers=true --prefix=true -f)
  [ -n "$SINCE" ] && args+=(--since="$SINCE")
  if [ -n "$SELECTOR" ]; then
    "${KCTL[@]}" "${args[@]}" -l "$SELECTOR"
  else
    "${KCTL[@]}" "${args[@]}" "$NAME"
  fi
}

echo ""
if [ -n "$STERN_BIN" ] && "$STERN_BIN" --version >/dev/null 2>&1; then
  follow_with_stern
else
  follow_with_kubectl
fi

echo ""
read -rp "按任意键退出: " _
