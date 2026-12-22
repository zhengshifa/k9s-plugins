#!/usr/bin/env bash
# 下载插件依赖二进制
# 用法:
#   download-bins.sh                         # 全部 -> ~/.config/k9s/bin
#   download-bins.sh kubectl-blame gonzo     # 指定工具
#   download-bins.sh /custom/bin stern       # 指定目录 + 工具
set -euo pipefail

DEST="${XDG_CONFIG_HOME:-$HOME/.config}/k9s/bin"
TOOLS=()
if [ "$#" -gt 0 ]; then
  if [ -d "$1" ] || [[ "$1" == /* ]] || [[ "$1" == ./* ]] || [[ "$1" == ../* ]]; then
    DEST="$1"
    shift
  fi
  TOOLS=("$@")
fi

ARCH="${ARCH:-${TARGETARCH:-amd64}}"
case "$ARCH" in
  amd64|x86_64) ARCH=amd64; ARCH_ALT=x86_64 ;;
  arm64|aarch64) ARCH=arm64; ARCH_ALT=arm64 ;;
  *) ARCH_ALT="$ARCH" ;;
esac
mkdir -p "$DEST"
tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT

DOWNLOAD_CACHE="${DOWNLOAD_CACHE:-}"

proxy_url() {
  local url=$1
  if [ -n "${GITHUB_PROXY:-}" ]; then
    case "$url" in
      https://github.com/*|https://objects.githubusercontent.com/*|https://release-assets.githubusercontent.com/*)
        echo "${GITHUB_PROXY%/}/$url"
        return
        ;;
    esac
  fi
  echo "$url"
}

fetch() {
  local url=$1 out=$2
  local key cache_file fetch_url
  fetch_url=$(proxy_url "$url")
  if [ -n "$DOWNLOAD_CACHE" ]; then
    mkdir -p "$DOWNLOAD_CACHE"
    key=$(printf '%s' "$url" | sha256sum | awk '{print $1}')
    cache_file="${DOWNLOAD_CACHE}/${key}"
    if [ -f "$cache_file" ]; then
      echo ">> cache hit $url"
      cp -a "$cache_file" "$out"
      return 0
    fi
  fi
  echo ">> $fetch_url"
  curl -fsSL --connect-timeout 15 --max-time 600 --retry 3 --retry-delay 2 --retry-all-errors -o "$out" "$fetch_url"
  if [ -n "$DOWNLOAD_CACHE" ] && [ -f "$out" ]; then
    cp -a "$out" "$cache_file"
  fi
}

extract_bin() {
  local archive=$1 member=$2 dest_name=$3
  case "$archive" in
    *.tar.gz|*.tgz) tar -xzf "$archive" -C "$tmpdir" ;;
    *.zip) unzip -qo "$archive" -d "$tmpdir" ;;
    *) echo "unknown archive: $archive" >&2; return 1 ;;
  esac
  local found
  found=$(find "$tmpdir" -type f -name "$member" | head -1)
  if [ -z "$found" ]; then
    found=$(find "$tmpdir" -maxdepth 2 -type f -perm -u+x | head -1)
  fi
  if [ -z "$found" ]; then
    echo "cannot find $member in $archive" >&2
    ls -laR "$tmpdir" >&2 || true
    return 1
  fi
  install -m 0755 "$found" "$DEST/$dest_name"
  find "$tmpdir" -mindepth 1 -maxdepth 1 -exec rm -rf {} +
}

download_one() {
  local name=$1
  case "$name" in
    stern)
      fetch "https://github.com/stern/stern/releases/download/v1.32.0/stern_1.32.0_linux_${ARCH}.tar.gz" "$tmpdir/stern.tgz"
      extract_bin "$tmpdir/stern.tgz" "stern" "stern"
      ;;
    kor)
      fetch "https://github.com/yonahd/kor/releases/download/v0.5.5/kor_Linux_${ARCH_ALT}.tar.gz" "$tmpdir/kor.tgz"
      extract_bin "$tmpdir/kor.tgz" "kor" "kor"
      ;;
    kubectl-blame)
      fetch "https://github.com/knight42/kubectl-blame/releases/download/v0.0.12/kubectl-blame-v0.0.12-linux-${ARCH}.tar.gz" "$tmpdir/blame.tgz"
      extract_bin "$tmpdir/blame.tgz" "kubectl-blame" "kubectl-blame"
      ;;
    kube-lineage)
      fetch "https://github.com/tohjustin/kube-lineage/releases/download/v0.5.0/kube-lineage_linux_${ARCH}.tar.gz" "$tmpdir/lineage.tgz"
      extract_bin "$tmpdir/lineage.tgz" "kube-lineage" "kube-lineage"
      ;;
    kubectl-neat)
      fetch "https://github.com/itaysk/kubectl-neat/releases/download/v2.0.4/kubectl-neat_linux_${ARCH}.tar.gz" "$tmpdir/neat.tgz"
      extract_bin "$tmpdir/neat.tgz" "kubectl-neat" "kubectl-neat"
      ;;
    ketall)
      fetch "https://github.com/corneliusweig/ketall/releases/download/v1.3.8/get-all-${ARCH}-linux.tar.gz" "$tmpdir/ketall.tgz"
      extract_bin "$tmpdir/ketall.tgz" "get-all*" "ketall"
      ;;
    duplik8s)
      fetch "https://github.com/Telemaco019/duplik8s/releases/download/v0.2.1/duplik8s_Linux_${ARCH_ALT}.tar.gz" "$tmpdir/dup.tgz"
      extract_bin "$tmpdir/dup.tgz" "duplik8s" "duplik8s"
      ;;
    kubectl-modify-secret)
      fetch "https://github.com/rajatjindal/kubectl-modify-secret/releases/download/v0.0.47/kubectl-modify-secret_v0.0.47_linux_${ARCH}.tar.gz" "$tmpdir/modsec.tgz"
      extract_bin "$tmpdir/modsec.tgz" "kubectl-modify-secret" "kubectl-modify-secret"
      ;;
    kubectl-split-yaml)
      fetch "https://github.com/nathforge/kubectl-split-yaml/releases/download/v0.1.0/kubectl-split-yaml_0.1.0_linux_${ARCH}.tar.gz" "$tmpdir/split.tgz"
      extract_bin "$tmpdir/split.tgz" "kubectl-split-yaml" "kubectl-split-yaml"
      ;;
    gonzo)
      fetch "https://github.com/control-theory/gonzo/releases/download/v0.3.0/gonzo-0.3.0-linux-${ARCH}.tar.gz" "$tmpdir/gonzo.tgz"
      extract_bin "$tmpdir/gonzo.tgz" "gonzo" "gonzo"
      ;;
    kubectl-cleaner)
      fetch "https://github.com/ratulbasak/kubectl-cleaner/releases/download/v0.1.0/kubectl-cleaner_linux_${ARCH}.tar.gz" "$tmpdir/cleaner.tgz"
      extract_bin "$tmpdir/cleaner.tgz" "kubectl-cleaner" "kubectl-cleaner"
      ;;
    kube-prompt)
      fetch "https://github.com/c-bata/kube-prompt/releases/download/v1.0.11/kube-prompt_v1.0.11_linux_${ARCH}.zip" "$tmpdir/prompt.zip"
      extract_bin "$tmpdir/prompt.zip" "kube-prompt" "kube-prompt"
      ;;
    kubectl-browse-pvc)
      fetch "https://github.com/clbx/kubectl-browse-pvc/releases/download/v1.0.7/kubectl-browse-pvc-linux.zip" "$tmpdir/bpvc.zip"
      extract_bin "$tmpdir/bpvc.zip" "kubectl-browse-pvc" "kubectl-browse-pvc"
      ;;
    dive)
      fetch "https://github.com/wagoodman/dive/releases/download/v0.13.1/dive_0.13.1_linux_${ARCH}.tar.gz" "$tmpdir/dive.tgz"
      extract_bin "$tmpdir/dive.tgz" "dive" "dive"
      ;;
    trivy)
      case "$ARCH" in
        amd64) TRIVY_ARCH=64bit ;;
        arm64) TRIVY_ARCH=ARM64 ;;
        *) TRIVY_ARCH=$ARCH ;;
      esac
      fetch "https://github.com/aquasecurity/trivy/releases/download/v0.77.0/trivy_0.77.0_Linux-${TRIVY_ARCH}.tar.gz" "$tmpdir/trivy.tgz"
      extract_bin "$tmpdir/trivy.tgz" "trivy" "trivy"
      ;;
    jattach)
      # 静态二进制，拷进容器抓 Java 线程和堆。包内文件名就是 jattach
      case "$ARCH" in
        amd64) JATTACH_ASSET=jattach-linux-x64.tgz ;;
        arm64) JATTACH_ASSET=jattach-linux-arm64.tgz ;;
        *)
          echo "jattach 官方包只有 linux/amd64 和 linux/arm64（当前 arch=$ARCH）" >&2
          return 1
          ;;
      esac
      fetch "https://github.com/jattach/jattach/releases/download/v2.2/${JATTACH_ASSET}" "$tmpdir/jattach.tgz"
      extract_bin "$tmpdir/jattach.tgz" "jattach" "jattach"
      ;;
    krr)
      # PyInstaller onedir：需保留 krr-bundle/ 与 wrapper
      if [ "$ARCH" != "amd64" ]; then
        echo "krr 官方仅提供 linux/amd64 包（当前 arch=$ARCH）" >&2
        return 1
      fi
      fetch "https://github.com/robusta-dev/krr/releases/download/v1.31.3/krr-ubuntu-latest-v1.31.3.zip" "$tmpdir/krr.zip"
      rm -rf "$DEST/krr-bundle"
      mkdir -p "$DEST/krr-bundle" "$tmpdir/krr-extract"
      unzip -qo "$tmpdir/krr.zip" -d "$tmpdir/krr-extract"
      if [ -d "$tmpdir/krr-extract/krr" ]; then
        cp -a "$tmpdir/krr-extract/krr/." "$DEST/krr-bundle/"
      else
        cp -a "$tmpdir/krr-extract/." "$DEST/krr-bundle/"
      fi
      chmod +x "$DEST/krr-bundle/krr"
      cat > "$DEST/krr" <<'EOF'
#!/usr/bin/env bash
exec "$(cd "$(dirname "$0")" && pwd)/krr-bundle/krr" "$@"
EOF
      chmod +x "$DEST/krr"
      ;;
    *)
      echo "未知工具: $name" >&2
      return 1
      ;;
  esac
}

ALL_BINS=(
  stern kor kubectl-blame kube-lineage kubectl-neat ketall duplik8s
  kubectl-modify-secret kubectl-split-yaml gonzo kubectl-cleaner kube-prompt kubectl-browse-pvc dive trivy krr jattach
)

echo "Downloading -> $DEST (arch=$ARCH)"
if [ "${#TOOLS[@]}" -eq 0 ]; then
  for b in "${ALL_BINS[@]}"; do
    download_one "$b"
  done
else
  for b in "${TOOLS[@]}"; do
    download_one "$b"
  done
fi
echo "Done:"
ls -lh "$DEST"
