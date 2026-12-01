#!/usr/bin/env bash
# 将镜像内插件包安装到 $OUT（默认 /out，请挂载为 ~/.config/k9s）
set -euo pipefail

OUT="${OUT:-/out}"
SRC="${SRC:-/opt/k9s-plugins}"
SKIP_BINS="${SKIP_BINS:-0}"
FORCE="${FORCE:-0}"

if [ ! -d "$OUT" ]; then
  echo "ERROR: 输出目录不存在: $OUT"
  echo "用法: docker run --rm -v ~/.config/k9s:/out IMAGE"
  exit 1
fi

mkdir -p "$OUT/scripts" "$OUT/bin"

echo "==> 安装 plugins.yaml / aliases.yaml"
cp -f "$SRC/plugins.yaml" "$OUT/plugins.yaml"
cp -f "$SRC/aliases.yaml" "$OUT/aliases.yaml"
# 不强制覆盖用户已有 config.yaml
if [ ! -f "$OUT/config.yaml" ] || [ "$FORCE" = "1" ]; then
  cp -f "$SRC/config.yaml" "$OUT/config.yaml"
  echo "==> 安装 config.yaml"
else
  echo "==> 保留已有 config.yaml（FORCE=1 可覆盖）"
fi

echo "==> 安装 scripts/"
cp -f "$SRC"/scripts/*.sh "$OUT/scripts/"
chmod +x "$OUT"/scripts/*.sh
# 去掉可能的 CRLF
find "$OUT/scripts" -type f -name '*.sh' -exec sed -i 's/\r$//' {} + 2>/dev/null || true

if [ "$SKIP_BINS" = "1" ]; then
  echo "==> SKIP_BINS=1，跳过 bin/"
else
  echo "==> 安装 bin/"
  cp -f "$SRC"/bin/* "$OUT/bin/"
  chmod +x "$OUT"/bin/* 2>/dev/null || true
fi

echo ""
echo "安装完成 -> $OUT"
echo "  plugins.yaml  scripts/  bin/"
echo "启动本机 k9s 即可使用（Shift-H/Ctrl-O/Shift-V 等）"
ls -lh "$OUT/plugins.yaml" "$OUT/scripts" | head -5
echo "bin 数量: $(find "$OUT/bin" -type f | wc -l)"
