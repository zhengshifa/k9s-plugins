#!/bin/bash
export PATH=$PATH:~/.config/k9s/bin

## PVC 扩容（带单位校验）
## 用法: resize-pvc.sh <namespace> <name> <context> <size>
## size 示例: 10Gi / 20Gi / 512Mi

NAMESPACE=$1
NAME=$2
CONTEXT=$3
SIZE=$4

if [ -z "$NAMESPACE" ] || [ -z "$NAME" ] || [ -z "$CONTEXT" ] || [ -z "$SIZE" ]; then
  echo "用法: $0 <namespace> <name> <context> <size>"
  echo "size 必须带单位，例如: 10Gi"
  read -rp "按任意键退出: " _
  exit 1
fi

if ! [[ "$SIZE" =~ ^[0-9]+(\.[0-9]+)?(Ei|Pi|Ti|Gi|Mi|Ki|E|P|T|G|M|K)$ ]]; then
  echo "无效容量: '$SIZE'"
  echo "请使用带单位的值，例如: 10Gi / 512Mi（不要只填 10 或 100）"
  read -rp "按任意键退出: " _
  exit 1
fi

KCTL=(kubectl --context="$CONTEXT" -n "$NAMESPACE")

CUR=$("${KCTL[@]}" get pvc "$NAME" -o jsonpath='{.spec.resources.requests.storage}' 2>/dev/null)
CAP=$("${KCTL[@]}" get pvc "$NAME" -o jsonpath='{.status.capacity.storage}' 2>/dev/null)
SC=$("${KCTL[@]}" get pvc "$NAME" -o jsonpath='{.spec.storageClassName}' 2>/dev/null)
EXPAND=$("${KCTL[@]}" get sc "$SC" -o jsonpath='{.allowVolumeExpansion}' 2>/dev/null)

clear
echo "========== PVC 扩容 =========="
echo "PVC:        $NAMESPACE/$NAME"
echo "StorageClass: $SC (allowVolumeExpansion=$EXPAND)"
echo "当前 request: $CUR"
echo "当前 capacity: $CAP"
echo "目标大小:     $SIZE"
echo "────────────────────────────────────────"

if [ "$EXPAND" != "true" ]; then
  echo "该 StorageClass 不允许扩容 (allowVolumeExpansion!=true)"
  read -rp "按任意键退出: " _
  exit 1
fi

# PVC 只能扩大，不能缩小：目标必须 > 当前 capacity（及 request）
to_bytes() {
  python3 - "$1" <<'PY'
import sys,re
s=sys.argv[1].strip()
m=re.fullmatch(r'([0-9]+(?:\.[0-9]+)?)(Ei|Pi|Ti|Gi|Mi|Ki|E|P|T|G|M|K)', s)
if not m:
    print(-1); raise SystemExit
n=float(m.group(1)); u=m.group(2)
bin_u={'Ki':1024,'Mi':1024**2,'Gi':1024**3,'Ti':1024**4,'Pi':1024**5,'Ei':1024**6}
dec_u={'K':1000,'M':1000**2,'G':1000**3,'T':1000**4,'P':1000**5,'E':1000**6}
mul=bin_u.get(u) or dec_u[u]
print(int(n*mul))
PY
}

SIZE_B=$(to_bytes "$SIZE")
CAP_B=$(to_bytes "${CAP:-0}")
CUR_B=$(to_bytes "${CUR:-0}")
BASE_B=$CAP_B
[ "$CUR_B" -gt "$BASE_B" ] 2>/dev/null && BASE_B=$CUR_B

if [ "$SIZE_B" -lt 0 ] || [ "$CAP_B" -lt 0 ]; then
  echo "容量解析失败，请检查单位（推荐 Gi，例如 120Gi）"
  read -rp "按任意键退出: " _
  exit 1
fi

if [ "$SIZE_B" -le "$BASE_B" ]; then
  echo "扩容失败：目标 ($SIZE) 不能小于或等于当前容量 ($CAP) / request ($CUR)"
  echo "Kubernetes 禁止缩小 PVC。请输入更大的值，例如 120Gi / 150Gi"
  read -rp "按任意键退出: " _
  exit 1
fi

echo "正在 patch..."
if ! "${KCTL[@]}" patch pvc "$NAME" --type=merge \
  -p "{\"spec\":{\"resources\":{\"requests\":{\"storage\":\"$SIZE\"}}}}"; then
  echo "扩容失败"
  read -rp "按任意键退出: " _
  exit 1
fi

echo ""
echo "已提交扩容请求。"
echo "若出现 FileSystemResizePending，需要重启挂载该 PVC 的 Pod 才会完成文件系统扩容。"
echo ""
"${KCTL[@]}" get pvc "$NAME" -o custom-columns=\
NAME:.metadata.name,STATUS:.status.phase,CAPACITY:.status.capacity.storage,REQUEST:.spec.resources.requests.storage,SC:.spec.storageClassName
echo ""
"${KCTL[@]}" get pvc "$NAME" -o jsonpath='{range .status.conditions[*]}{.type}={.status} {.message}{"\n"}{end}' 2>/dev/null
echo ""
read -rp "按任意键退出: " _
