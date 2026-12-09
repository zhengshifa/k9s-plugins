#!/bin/bash
## Trivy 镜像漏洞扫描
## 用法: trivy.sh <image> [mode]
## mode: vuln (默认) | secret | all
## 环境变量:
##   TRIVY_SEVERITY  严重级别过滤，默认 HIGH,CRITICAL
##   TRIVY_TIMEOUT   超时，默认 5m
##   GITHUB_PROXY    首次下载 trivy 二进制时可用

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

IMAGE="${1:-}"
MODE="${2:-vuln}"
SEVERITY="${TRIVY_SEVERITY:-HIGH,CRITICAL}"
TIMEOUT="${TRIVY_TIMEOUT:-5m}"

require_args 1 $# "<image> [vuln|secret|all]" || exit 1

if [ -z "$IMAGE" ] || [ "$IMAGE" = "<none>" ] || [ "$IMAGE" = "null" ]; then
  echo "无效镜像名: ${IMAGE:-"(空)"}" >&2
  pause_exit 1
fi

ensure_bin trivy

case "$MODE" in
  vuln)
    SCANNERS=vuln
    ;;
  secret)
    SCANNERS=secret
    SEVERITY="${TRIVY_SEVERITY:-CRITICAL,HIGH,MEDIUM}"
    ;;
  all)
    SCANNERS=vuln,secret,misconfig
    ;;
  *)
    echo "不支持的 mode: $MODE（vuln|secret|all）" >&2
    pause_exit 1
    ;;
esac

echo "=== Trivy 扫描 ==="
echo "镜像:     $IMAGE"
echo "扫描器:   $SCANNERS"
echo "严重级别: $SEVERITY"
echo ""

# --exit-code 0：有漏洞也不让插件脚本失败退出，方便在 k9s 里回看结果
trivy image \
  --scanners "$SCANNERS" \
  --severity "$SEVERITY" \
  --timeout "$TIMEOUT" \
  --exit-code 0 \
  "$IMAGE"
rc=$?

if [ "$rc" -ne 0 ]; then
  echo "" >&2
  echo "扫描失败 (exit=$rc)。内网镜像需能拉取，或配置 registry 认证 / TRIVY_* 环境变量。" >&2
  echo "首次运行需下载漏洞库；慢可设 HTTP_PROXY 或提前 trivy image --download-db-only" >&2
fi

pause_exit "$rc"
