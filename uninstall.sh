#!/usr/bin/env bash
# 卸载本仓库对 ~/.config/k9s 的软链（不删仓库、不删 config.yaml / bin）
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
K9S_CFG="${XDG_CONFIG_HOME:-$HOME/.config}/k9s"

remove_link() {
  local dest=$1
  if [ -L "$dest" ]; then
    local target
    target=$(readlink -f "$dest" 2>/dev/null || readlink "$dest")
    case "$target" in
      "$REPO_ROOT"/*|"$REPO_ROOT")
        rm -f "$dest"
        echo "  removed $dest"
        ;;
      *)
        echo "  skip $dest（软链指向其他路径: $target）"
        ;;
    esac
  elif [ -e "$dest" ]; then
    echo "  keep  $dest（非本仓库软链）"
  fi
}

echo "==> 卸载软链 $K9S_CFG"
remove_link "$K9S_CFG/plugins.yaml"
remove_link "$K9S_CFG/aliases.yaml"
remove_link "$K9S_CFG/scripts"
remove_link "$K9S_CFG/skins"
echo "完成。config.yaml 与 $K9S_CFG/bin（已下载依赖）已保留。"
