#!/usr/bin/env bash
# 下载 plugins 依赖的二进制到目标目录（Docker 构建 / 本地安装共用）
set -euo pipefail

DEST="${1:-${DEST:-./bin}}"
ARCH="${ARCH:-amd64}"
mkdir -p "$DEST"
tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT

fetch() {
  local url=$1 out=$2
  echo ">> $url"
  curl -fsSL --connect-timeout 15 --max-time 600 --retry 3 --retry-delay 2 --retry-all-errors -o "$out" "$url"
}

extract_bin() {
  # extract_bin <archive> <member-glob-or-name> <dest-name>
  local archive=$1 member=$2 dest_name=$3
  case "$archive" in
    *.tar.gz|*.tgz)
      tar -xzf "$archive" -C "$tmpdir"
      ;;
    *.zip)
      unzip -qo "$archive" -d "$tmpdir"
      ;;
    *)
      echo "unknown archive: $archive" >&2
      return 1
      ;;
  esac
  local found
  found=$(find "$tmpdir" -type f -name "$member" | head -1)
  if [ -z "$found" ]; then
    # 某些包解压后就是顶层同名文件
    found=$(find "$tmpdir" -maxdepth 2 -type f -perm -u+x | head -1)
  fi
  if [ -z "$found" ]; then
    echo "cannot find $member in $archive" >&2
    ls -laR "$tmpdir" >&2 || true
    return 1
  fi
  install -m 0755 "$found" "$DEST/$dest_name"
  # 清理解压残留，避免 find 命中旧文件
  find "$tmpdir" -mindepth 1 -maxdepth 1 -exec rm -rf {} +
}

echo "Downloading bins -> $DEST (arch=$ARCH)"

# stern
fetch "https://github.com/stern/stern/releases/download/v1.32.0/stern_1.32.0_linux_${ARCH}.tar.gz" "$tmpdir/stern.tgz"
extract_bin "$tmpdir/stern.tgz" "stern" "stern"

# kor
fetch "https://github.com/yonahd/kor/releases/download/v0.5.5/kor_Linux_x86_64.tar.gz" "$tmpdir/kor.tgz"
extract_bin "$tmpdir/kor.tgz" "kor" "kor"

# kubectl-blame
fetch "https://github.com/knight42/kubectl-blame/releases/download/v0.0.12/kubectl-blame-v0.0.12-linux-${ARCH}.tar.gz" "$tmpdir/blame.tgz"
extract_bin "$tmpdir/blame.tgz" "kubectl-blame" "kubectl-blame"

# kube-lineage
fetch "https://github.com/tohjustin/kube-lineage/releases/download/v0.5.0/kube-lineage_linux_${ARCH}.tar.gz" "$tmpdir/lineage.tgz"
extract_bin "$tmpdir/lineage.tgz" "kube-lineage" "kube-lineage"

# kubectl-neat
fetch "https://github.com/itaysk/kubectl-neat/releases/download/v2.0.4/kubectl-neat_linux_${ARCH}.tar.gz" "$tmpdir/neat.tgz"
extract_bin "$tmpdir/neat.tgz" "kubectl-neat" "kubectl-neat"

# ketall (get-all)
fetch "https://github.com/corneliusweig/ketall/releases/download/v1.3.8/get-all-${ARCH}-linux.tar.gz" "$tmpdir/ketall.tgz"
extract_bin "$tmpdir/ketall.tgz" "get-all*" "ketall"

# duplik8s
fetch "https://github.com/Telemaco019/duplik8s/releases/download/v0.2.1/duplik8s_Linux_x86_64.tar.gz" "$tmpdir/dup.tgz"
extract_bin "$tmpdir/dup.tgz" "duplik8s" "duplik8s"

# kubectl-modify-secret
fetch "https://github.com/rajatjindal/kubectl-modify-secret/releases/download/v0.0.47/kubectl-modify-secret_v0.0.47_linux_${ARCH}.tar.gz" "$tmpdir/modsec.tgz"
extract_bin "$tmpdir/modsec.tgz" "kubectl-modify-secret" "kubectl-modify-secret"

# kubectl-split-yaml
fetch "https://github.com/nathforge/kubectl-split-yaml/releases/download/v0.1.0/kubectl-split-yaml_0.1.0_linux_${ARCH}.tar.gz" "$tmpdir/split.tgz"
extract_bin "$tmpdir/split.tgz" "kubectl-split-yaml" "kubectl-split-yaml"

# gonzo
fetch "https://github.com/control-theory/gonzo/releases/download/v0.3.0/gonzo-0.3.0-linux-${ARCH}.tar.gz" "$tmpdir/gonzo.tgz"
extract_bin "$tmpdir/gonzo.tgz" "gonzo" "gonzo"

# kubectl-cleaner
fetch "https://github.com/ratulbasak/kubectl-cleaner/releases/download/v0.1.0/kubectl-cleaner_linux_${ARCH}.tar.gz" "$tmpdir/cleaner.tgz"
extract_bin "$tmpdir/cleaner.tgz" "kubectl-cleaner" "kubectl-cleaner"

# kube-prompt (zip)
fetch "https://github.com/c-bata/kube-prompt/releases/download/v1.0.11/kube-prompt_v1.0.11_linux_${ARCH}.zip" "$tmpdir/prompt.zip"
extract_bin "$tmpdir/prompt.zip" "kube-prompt" "kube-prompt"

# kubectl-browse-pvc (zip)
fetch "https://github.com/clbx/kubectl-browse-pvc/releases/download/v1.0.7/kubectl-browse-pvc-linux.zip" "$tmpdir/bpvc.zip"
extract_bin "$tmpdir/bpvc.zip" "kubectl-browse-pvc" "kubectl-browse-pvc"

# kftui 单文件
fetch "https://github.com/hcavarsan/kftray/releases/download/v0.14.9/kftui_linux_${ARCH}" "$DEST/kftui"
chmod 0755 "$DEST/kftui"

echo "Done. Binaries:"
ls -lh "$DEST"
