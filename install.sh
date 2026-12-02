#!/usr/bin/env bash
# 一键安装：git clone 后执行 ./install.sh，软链到 ~/.config/k9s
# 用法:
#   ./install.sh              # 软链配置（二进制由各脚本首次运行时下载）
#   ./install.sh --force      # 覆盖已有非软链文件
#   ./install.sh --update     # git pull 后重新装（保留 config.yaml）
#   ./install.sh --bins       # 额外预下载全部依赖到 ~/.config/k9s/bin
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
K9S_CFG="${XDG_CONFIG_HOME:-$HOME/.config}/k9s"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/k9s"
BIN_DIR="${K9S_CFG}/bin"

FORCE=0
UPDATE=0
PREFETCH_BINS=0

for arg in "$@"; do
  case "$arg" in
    --force) FORCE=1 ;;
    --update) UPDATE=1 ;;
    --bins) PREFETCH_BINS=1 ;;
    --skip-bins|--clean-old) ;; # 兼容
    -h|--help)
      sed -n '2,9p' "$0"
      exit 0
      ;;
    *)
      echo "未知参数: $arg" >&2
      exit 1
      ;;
  esac
done

if [ "$UPDATE" -eq 1 ]; then
  if [ -d "$REPO_ROOT/.git" ]; then
    echo "==> git pull"
    git -C "$REPO_ROOT" pull --ff-only || true
  fi
fi

need_cmd() {
  command -v "$1" >/dev/null 2>&1 || {
    echo "缺少依赖: $1" >&2
    exit 1
  }
}

need_cmd kubectl
if ! command -v k9s >/dev/null 2>&1; then
  echo "WARN: 未检测到 k9s，请先安装: https://k9scli.io/topics/install/"
fi

mkdir -p "$K9S_CFG" "$STATE_DIR/screen-dumps" "$BIN_DIR"

link_path() {
  local src=$1 dest=$2
  if [ -L "$dest" ]; then
    ln -sfn "$src" "$dest"
    echo "  link  $dest -> $src"
    return
  fi
  if [ -e "$dest" ]; then
    if [ "$FORCE" -eq 1 ]; then
      rm -rf "$dest"
    else
      echo "  skip  $dest（已存在，使用 --force 覆盖为软链）"
      return
    fi
  fi
  ln -sfn "$src" "$dest"
  echo "  link  $dest -> $src"
}

echo "==> 链接插件资产 -> $K9S_CFG"
link_path "$REPO_ROOT/plugins.yaml" "$K9S_CFG/plugins.yaml"
link_path "$REPO_ROOT/aliases.yaml" "$K9S_CFG/aliases.yaml"
link_path "$REPO_ROOT/scripts" "$K9S_CFG/scripts"
link_path "$REPO_ROOT/skins" "$K9S_CFG/skins"

CFG_DEST="$K9S_CFG/config.yaml"
if [ ! -f "$CFG_DEST" ] || [ "$FORCE" -eq 1 ]; then
  cp -a "$REPO_ROOT/config.yaml" "$CFG_DEST"
  if grep -qE '^[[:space:]]*screenDumpDir:' "$CFG_DEST"; then
    sed -i -E "s|^([[:space:]]*screenDumpDir:).*|\1 ${STATE_DIR}/screen-dumps|" "$CFG_DEST"
  fi
  echo "  copy  $CFG_DEST"
else
  echo "  keep  $CFG_DEST"
fi

find "$REPO_ROOT/scripts" -type f -name '*.sh' -exec chmod +x {} +
chmod +x "$REPO_ROOT/install.sh" "$REPO_ROOT/uninstall.sh" 2>/dev/null || true

if [ "$PREFETCH_BINS" -eq 1 ]; then
  echo "==> 预下载全部依赖 -> $BIN_DIR"
  echo "    慢可设 GITHUB_PROXY=https://mirror.ghproxy.com/"
  bash "$REPO_ROOT/scripts/download-bins.sh" "$BIN_DIR"
fi

# 仓库内不应再放 bin
rm -rf "$REPO_ROOT/bin" "$REPO_ROOT/.bin" 2>/dev/null || true
rm -f "$REPO_ROOT/run.sh" 2>/dev/null || true

echo ""
echo "安装完成。"
echo "  仓库:   $REPO_ROOT"
echo "  配置:   $K9S_CFG（plugins/scripts/skins 软链；config 可写副本；bin 本机目录）"
echo "  依赖:   各插件首次使用时自动下载到 $BIN_DIR"
echo "  启动:   k9s"
echo "  更新:   cd $REPO_ROOT && ./install.sh --update"
echo "  预下载: ./install.sh --bins"
echo "  卸载:   $REPO_ROOT/uninstall.sh"
