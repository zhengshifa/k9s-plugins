#!/usr/bin/env bash
# 复制起不来的 Pod：原容器改成 sleep 后进 shell，不改线上 Pod
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_USER_DEBUG_IMAGE="${DEBUG_IMAGE-}"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"
# shellcheck source=lib/debug.sh
source "${SCRIPT_DIR}/lib/debug.sh"

fit_dns_name() {
  local stem=$1 suffix=$2 name
  name="${stem}${suffix}"
  if [ "${#name}" -le 63 ]; then
    echo "$name"
    return 0
  fi
  stem="${stem:0:$((63 - ${#suffix}))}"
  while [ -n "$stem" ] && [ "${stem: -1}" = "-" ]; do
    stem="${stem%?}"
  done
  if [ -z "$stem" ]; then
    echo "dbg${suffix}"
    return 0
  fi
  echo "${stem}${suffix}"
}

pod_exists() {
  "${KCTL[@]}" get pod "$1" >/dev/null 2>&1
}

make_copy_name() {
  local pod=$1 suffix name
  suffix="-debug"
  name=$(fit_dns_name "$pod" "$suffix")
  if ! pod_exists "$name"; then
    echo "$name"
    return 0
  fi
  suffix="-d$(date +%H%M%S)"
  name=$(fit_dns_name "$pod" "$suffix")
  if ! pod_exists "$name"; then
    echo "$name"
    return 0
  fi
  suffix="-d${RANDOM}"
  fit_dns_name "$pod" "$suffix"
}

# 解析 k9s 传来的 Pod / 容器。容器视图有 POD+容器名；Pod 视图只有 NAME
resolve_target() {
  local pod_var=$1 name=$2 resource=$3
  resource=$(printf '%s' "$resource" | tr '[:upper:]' '[:lower:]')
  TARGET_POD=""
  TARGET_CTR=""
  if ! is_blank "$pod_var" && ! is_blank "$name" && [ "$pod_var" != "$name" ]; then
    TARGET_POD=$pod_var
    TARGET_CTR=$name
  elif [ "$resource" = "containers" ] || [ "$resource" = "container" ]; then
    TARGET_POD=$pod_var
    TARGET_CTR=$name
  else
    if ! is_blank "$name"; then
      TARGET_POD=$name
    else
      TARGET_POD=$pod_var
    fi
  fi
  if is_blank "$TARGET_POD"; then
    echo "缺少 Pod 名称"
    return 1
  fi
  if is_blank "$TARGET_CTR"; then
    TARGET_CTR=""
  fi
  return 0
}

list_containers() {
  local lines
  lines=$("${KCTL[@]}" get pod "$TARGET_POD" -o go-template='{{range .status.containerStatuses}}{{.name}}{{"\t"}}{{if .state.running}}Running{{else if .state.waiting}}{{.state.waiting.reason}}{{else if .state.terminated}}{{.state.terminated.reason}}{{else}}Unknown{{end}}{{"\n"}}{{end}}' 2>/dev/null || true)
  if [ -z "$lines" ]; then
    lines=$("${KCTL[@]}" get pod "$TARGET_POD" -o go-template='{{range .spec.containers}}{{.name}}{{"\t"}}Unknown{{"\n"}}{{end}}' 2>/dev/null || true)
  fi
  printf '%s\n' "$lines"
}

container_state() {
  local want=$1 line name state
  while IFS=$'\t' read -r name state; do
    [ "$name" = "$want" ] || continue
    printf '%s' "$state"
    return 0
  done < <(list_containers)
  return 1
}

# mode=copy 时优先选没起来的容器；mode=dump 时优先选 Running
choose_container() {
  local mode=$1
  local -a names=() states=()
  local line name state i pref
  while IFS=$'\t' read -r name state; do
    [ -n "$name" ] || continue
    names+=("$name")
    states+=("${state:-Unknown}")
  done < <(list_containers)

  if [ "${#names[@]}" -eq 0 ]; then
    echo "Pod 里没有容器: $TARGET_POD"
    return 1
  fi

  if [ -n "$TARGET_CTR" ]; then
    for name in "${names[@]}"; do
      [ "$name" = "$TARGET_CTR" ] && return 0
    done
    echo "Pod $TARGET_POD 里没有容器 $TARGET_CTR"
    return 1
  fi

  if [ "${#names[@]}" -eq 1 ]; then
    TARGET_CTR=${names[0]}
    echo "容器: $TARGET_CTR [${states[0]}]"
    return 0
  fi

  local -a preferred=()
  for i in "${!names[@]}"; do
    if [ "$mode" = "dump" ]; then
      [ "${states[$i]}" = "Running" ] && preferred+=("$i")
    else
      [ "${states[$i]}" != "Running" ] && preferred+=("$i")
    fi
  done
  if [ "${#preferred[@]}" -eq 1 ]; then
    i=${preferred[0]}
    TARGET_CTR=${names[$i]}
    echo "选中容器: $TARGET_CTR [${states[$i]}]"
    return 0
  fi

  echo "选择容器:"
  for i in "${!names[@]}"; do
    printf '  %d) %s  [%s]\n' "$((i + 1))" "${names[$i]}" "${states[$i]}"
  done
  read -rp "序号: " pref </dev/tty
  if ! [[ "$pref" =~ ^[0-9]+$ ]] || [ "$pref" -lt 1 ] || [ "$pref" -gt "${#names[@]}" ]; then
    echo "无效序号"
    return 1
  fi
  TARGET_CTR=${names[$((pref - 1))]}
  echo "容器: $TARGET_CTR"
  return 0
}

print_copy_brief() {
  echo "原 Pod:  ${NAMESPACE}/${TARGET_POD}"
  echo "容器:    ${TARGET_CTR}"
  local arch=amd64 node
  node=$("${KCTL[@]}" get pod "$TARGET_POD" -o jsonpath='{.spec.nodeName}' 2>/dev/null || true)
  if [ -n "$node" ]; then
    arch=$(kubectl --context="$CONTEXT" get node "$node" -o jsonpath='{.status.nodeInfo.architecture}' 2>/dev/null || echo amd64)
  fi
  case "$arch" in
    x86_64) arch=amd64 ;;
    aarch64) arch=arm64 ;;
  esac
  # 镜像仓库要账号时，用 Pod 的 imagePullSecrets，没有再用本机 docker login
  local pull_auths="{}" secret_names secret_name docker_cfg
  secret_names=$("${KCTL[@]}" get pod "$TARGET_POD" -o go-template='{{range .spec.imagePullSecrets}}{{.name}}{{"\n"}}{{end}}' 2>/dev/null || true)
  docker_cfg="${DOCKER_CONFIG:-$HOME/.docker}/config.json"
  pull_auths=$(python3 - "$docker_cfg" <<'PY'
import json, os, sys
path = sys.argv[1]
auths = {}
if os.path.isfile(path):
    try:
        cfg = json.load(open(path))
    except Exception:
        cfg = {}
    for host, item in (cfg.get("auths") or {}).items():
        token = item.get("auth")
        if token:
            auths[host] = token
print(json.dumps(auths))
PY
  )
  while IFS= read -r secret_name; do
    [ -n "$secret_name" ] || continue
    raw=$("${KCTL[@]}" get secret "$secret_name" -o jsonpath='{.data.\.dockerconfigjson}' 2>/dev/null || true)
    [ -n "$raw" ] || continue
    pull_auths=$(printf '%s' "$raw" | PULL="$pull_auths" python3 -c '
import json,sys,base64,os
cur=json.loads(os.environ["PULL"])
cfg=json.loads(base64.b64decode(sys.stdin.read()))
for host, item in (cfg.get("auths") or {}).items():
    token=item.get("auth")
    if token:
        cur[host]=token
print(json.dumps(cur))
')
  done <<< "$secret_names"
  # ENTRYPOINT 为空时，进程是镜像 CMD。这两项都在镜像配置里，不在 Pod spec。
  # 脚本走 heredoc 占了 stdin，Pod JSON 必须另给文件，不能再管道进去。
  local pod_json
  pod_json=$(mktemp)
  if ! "${KCTL[@]}" get pod "$TARGET_POD" -o json >"$pod_json"; then
    rm -f "$pod_json"
    echo "读取 Pod JSON 失败"
    return 1
  fi
  ARCH="$arch" CONTAINER="$TARGET_CTR" REGISTRY_AUTHS="$pull_auths" python3 - "$pod_json" <<'PY'
import json, os, ssl, sys, urllib.error, urllib.parse, urllib.request

pod = json.load(open(sys.argv[1]))
name = os.environ["CONTAINER"]
arch = os.environ.get("ARCH") or "amd64"
ctr = next((c for c in pod.get("spec", {}).get("containers", []) if c.get("name") == name), None)
if ctr is None:
    print("找不到容器", name)
    raise SystemExit(0)

def q(s):
    return "'" + str(s).replace("'", "'\"'\"'") + "'"

def lines(title, argv):
    print(title)
    if not argv:
        print("  (空)")
        return
    print("  " + " ".join(q(a) for a in argv))

image = ctr.get("image") or ""
print("镜像:", image)
print("工作目录:", ctr.get("workingDir") or "(镜像默认)")

def parse_ref(image):
    digest = None
    if "@" in image:
        image, digest = image.rsplit("@", 1)
    parts = image.split("/")
    if len(parts) > 1 and ("." in parts[0] or ":" in parts[0] or parts[0] == "localhost"):
        host, rest = parts[0], "/".join(parts[1:])
    else:
        host = "docker.io"
        rest = image if "/" in image else "library/" + image
    tag = "latest"
    last = rest.rsplit("/", 1)[-1]
    if ":" in last:
        rest, tag = rest.rsplit(":", 1)
    return host, rest, digest or tag

ACCEPT = ",".join([
    "application/vnd.oci.image.index.v1+json",
    "application/vnd.docker.distribution.manifest.list.v2+json",
    "application/vnd.oci.image.manifest.v1+json",
    "application/vnd.docker.distribution.manifest.v2+json",
    "application/vnd.docker.distribution.manifest.v1+json",
])

def parse_www(header):
    if not header or not header.lower().startswith("bearer"):
        return None
    body = header.split(None, 1)[1]
    out = {}
    for part in body.split(","):
        if "=" not in part:
            continue
        k, v = part.split("=", 1)
        out[k.strip().lower()] = v.strip().strip('"')
    return out

def registry_basic(host):
    raw = os.environ.get("REGISTRY_AUTHS") or "{}"
    try:
        auths = json.loads(raw)
    except Exception:
        return None
    keys = [host, "https://" + host, "http://" + host]
    if host == "docker.io":
        keys += ["https://index.docker.io/v1/", "https://index.docker.io/v1"]
    for key in keys:
        if auths.get(key):
            return auths[key]
    return None

def fetch(url, repo, accept, basic, timeout=6):
    def once(insecure, token):
        headers = {"Accept": accept}
        if token:
            headers["Authorization"] = "Bearer " + token
        elif basic:
            headers["Authorization"] = "Basic " + basic
        ctx = ssl._create_unverified_context() if insecure else ssl.create_default_context()
        req = urllib.request.Request(url, headers=headers)
        try:
            with urllib.request.urlopen(req, context=ctx, timeout=timeout) as resp:
                return resp.read()
        except urllib.error.HTTPError as e:
            if e.code == 401 and token is None:
                www = parse_www(e.headers.get("WWW-Authenticate"))
                if not www or "realm" not in www:
                    raise
                qs = {}
                if www.get("service"):
                    qs["service"] = www["service"]
                qs["scope"] = www.get("scope") or ("repository:%s:pull" % repo)
                tok_url = www["realm"] + "?" + urllib.parse.urlencode(qs)
                tok_headers = {}
                if basic:
                    tok_headers["Authorization"] = "Basic " + basic
                tok_req = urllib.request.Request(tok_url, headers=tok_headers)
                with urllib.request.urlopen(tok_req, context=ctx, timeout=timeout) as tr:
                    body = json.loads(tr.read().decode())
                token = body.get("token") or body.get("access_token")
                if not token:
                    raise
                return once(insecure, token)
            raise
    try:
        return once(False, None)
    except Exception:
        return once(True, None)

def get_bytes(host, repo, path, accept):
    api = "registry-1.docker.io" if host == "docker.io" else host
    schemes = ["https"] if host in ("docker.io", "registry-1.docker.io") else ["https", "http"]
    basic = registry_basic(host) or registry_basic(api)
    err = None
    for scheme in schemes:
        try:
            return fetch("%s://%s%s" % (scheme, api, path), repo, accept, basic)
        except Exception as e:
            err = e
    raise err

def image_config(image):
    host, repo, ref = parse_ref(image)
    ref_path = urllib.parse.quote(ref, safe=":")
    raw = get_bytes(host, repo, "/v2/%s/manifests/%s" % (repo, ref_path), ACCEPT)
    man = json.loads(raw.decode())
    if isinstance(man.get("manifests"), list):
        want = None
        for m in man["manifests"]:
            plat = m.get("platform") or {}
            if plat.get("os") == "linux" and plat.get("architecture") == arch:
                want = m
                break
        if want is None:
            for m in man["manifests"]:
                if (m.get("platform") or {}).get("os") == "linux":
                    want = m
                    break
        if want is None:
            raise RuntimeError("镜像索引里没有 linux 配置")
        dig = urllib.parse.quote(want["digest"], safe=":")
        man = json.loads(get_bytes(host, repo, "/v2/%s/manifests/%s" % (repo, dig), ACCEPT).decode())
    if isinstance(man.get("history"), list) and "config" not in man:
        compat = json.loads(man["history"][0]["v1Compatibility"])
        return (compat.get("config") or {}).get("Entrypoint"), (compat.get("config") or {}).get("Cmd")
    digest = (man.get("config") or {}).get("digest")
    if not digest:
        raise RuntimeError("manifest 里没有 config")
    blob = json.loads(get_bytes(host, repo, "/v2/%s/blobs/%s" % (repo, urllib.parse.quote(digest, safe=":")), "application/octet-stream").decode())
    cfg = blob.get("config") or {}
    return cfg.get("Entrypoint"), cfg.get("Cmd")

entrypoint = cmd = None
cfg_err = None
try:
    entrypoint, cmd = image_config(image)
except Exception as e:
    cfg_err = str(e).splitlines()[0][:180]

pod_cmd = ctr.get("command")
pod_args = ctr.get("args")
if pod_cmd is not None:
    effective = list(pod_cmd) + (list(pod_args) if pod_args is not None else [])
elif entrypoint is not None or cmd is not None or pod_args is not None:
    ep = list(entrypoint or [])
    args = list(pod_args) if pod_args is not None else list(cmd or [])
    effective = ep + args
else:
    effective = None

if cfg_err:
    print("镜像 ENTRYPOINT / CMD: 没读到（%s）" % cfg_err)
else:
    lines("镜像 ENTRYPOINT:", entrypoint)
    lines("镜像 CMD:", cmd)
lines("原来的启动命令:", effective)
env = " ".join(e.get("name", "") for e in ctr.get("env") or [])
print("环境变量:", env or "-")
mounts = " ".join(m.get("mountPath", "") for m in ctr.get("volumeMounts") or [])
print("挂载:", mounts or "-")
PY
  rm -f "$pod_json"

  local inits
  inits=$("${KCTL[@]}" get pod "$TARGET_POD" -o go-template='{{range .status.initContainerStatuses}}{{if not .state.terminated}}{{.name}} {{if .state.waiting}}{{.state.waiting.reason}}{{else}}Running{{end}}{{"\n"}}{{end}}{{end}}' 2>/dev/null || true)
  if [ -n "$inits" ]; then
    echo "卡在 Init:"
    printf '%s\n' "$inits" | sed 's/^/  /'
    echo "副本会跳过 Init，只把业务容器换成 sleep"
  fi

  local claim modes
  while IFS= read -r claim; do
    [ -n "$claim" ] || continue
    modes=$("${KCTL[@]}" get pvc "$claim" -o jsonpath='{.spec.accessModes}' 2>/dev/null || true)
    case "$modes" in
      *ReadWriteOnce*)
        echo "警告: PVC ${claim} 是 ${modes}。原 Pod 还占着卷时，副本可能 Pending"
        ;;
    esac
  done < <("${KCTL[@]}" get pod "$TARGET_POD" -o go-template='{{range .spec.volumes}}{{if .persistentVolumeClaim}}{{.persistentVolumeClaim.claimName}}{{"\n"}}{{end}}{{end}}' 2>/dev/null || true)
}

copy_events() {
  local pod=$1
  echo "副本事件:"
  "${KCTL[@]}" get events --field-selector="involvedObject.name=${pod},involvedObject.kind=Pod" --sort-by=.lastTimestamp 2>/dev/null | tail -15 || true
}

delete_copy() {
  local pod=$1
  echo "删除失败的副本 ${pod}"
  "${KCTL[@]}" delete pod "$pod" --wait=true --ignore-not-found >/dev/null 2>&1 || \
    "${KCTL[@]}" delete pod "$pod" --ignore-not-found >/dev/null 2>&1 || true
}

# 返回 0 表示容器在跑。失败原因写入全局 COPY_FAIL（shell|sleep|other）
wait_copy_running() {
  local pod=$1 ctr=$2
  local i reason message
  COPY_FAIL=other
  echo "等待副本 ${pod} 的容器 ${ctr} 起来..."
  for i in $(seq 1 40); do
    reason=$("${KCTL[@]}" get pod "$pod" -o go-template='{{range .status.containerStatuses}}{{if eq .name "'"$ctr"'"}}{{if .state.running}}Running{{else if .state.waiting}}{{.state.waiting.reason}}{{else if .state.terminated}}{{.state.terminated.reason}}{{else}}Unknown{{end}}{{end}}{{end}}' 2>/dev/null || true)
    message=$("${KCTL[@]}" get pod "$pod" -o go-template='{{range .status.containerStatuses}}{{if eq .name "'"$ctr"'"}}{{if .state.waiting}}{{.state.waiting.message}}{{else if .state.terminated}}{{.state.terminated.message}}{{end}}{{end}}{{end}}' 2>/dev/null || true)
    case "$reason" in
      Running)
        return 0
        ;;
      ContainerCreating|PodInitializing|"")
        sleep 3
        ;;
      *)
        echo "副本容器状态: ${reason:-未知} ${message}"
        case "$message" in
          *"/bin/sh"*|*"stat /bin/sh"*|*"executable file not found"*)
            COPY_FAIL=shell
            ;;
          *sleep*)
            COPY_FAIL=sleep
            ;;
          *)
            COPY_FAIL=other
            ;;
        esac
        copy_events "$pod"
        return 1
        ;;
    esac
  done
  echo "副本超时未就绪"
  copy_events "$pod"
  COPY_FAIL=other
  return 1
}

start_copy() {
  local pod=$1 script=$2
  kubectl debug "$TARGET_POD" \
    --context="$CONTEXT" \
    -n "$NAMESPACE" \
    --copy-to="$pod" \
    "${SAME_NODE[@]}" \
    --keep-init-containers=false \
    --container="$TARGET_CTR" \
    -- /bin/sh -c "$script"
}

enter_copy_shell() {
  local pod=$1
  echo "进入副本 shell。退出后原 Pod 仍在，副本需要的话自己删。"
  kubectl exec -it \
    --context="$CONTEXT" \
    -n "$NAMESPACE" \
    "$pod" \
    -c "$TARGET_CTR" \
    -- /bin/sh -c "$DEBUG_SHELL_CMD"
}

note_copy() {
  [ "${COPY_READY:-0}" = 1 ] || return 0
  echo "调试副本还在: ${NAMESPACE}/${COPY}"
  echo "删除: kubectl delete pod ${COPY} -n ${NAMESPACE} --context ${CONTEXT}"
  COPY_READY=0
}

cmd_copy() {
  local pod_var=$1 name=$2 resource=$3 node
  resolve_target "$pod_var" "$name" "$resource" || return 1
  choose_container copy || return 1
  echo "========== 复制调试 =========="
  echo "原 Pod 不改。副本去掉探针和原标签，不会接到 Service。"
  print_copy_brief
  node=$("${KCTL[@]}" get pod "$TARGET_POD" -o jsonpath='{.spec.nodeName}' 2>/dev/null || true)
  SAME_NODE=()
  if [ -n "$node" ]; then
    SAME_NODE=(--same-node)
    echo "调度到同一节点: $node"
  else
    echo "原 Pod 还没有节点，副本不指定节点"
  fi
  COPY=$(make_copy_name "$TARGET_POD")
  COPY_READY=0
  trap 'note_copy' EXIT
  trap 'note_copy; exit 130' INT

  echo "创建副本 ${COPY}，容器 ${TARGET_CTR} 的命令改为 sleep"
  start_copy "$COPY" 'sleep 2147483647' || true
  if ! pod_exists "$COPY"; then
    echo "创建副本失败"
    return 1
  fi
  if wait_copy_running "$COPY" "$TARGET_CTR"; then
    COPY_READY=1
    enter_copy_shell "$COPY" || true
    note_copy
    return 0
  fi
  if [ "$COPY_FAIL" = "sleep" ]; then
    delete_copy "$COPY"
    echo "镜像里没有 sleep，改为停住 shell"
    start_copy "$COPY" 'kill -STOP $$' || true
    if pod_exists "$COPY" && wait_copy_running "$COPY" "$TARGET_CTR"; then
      COPY_READY=1
      enter_copy_shell "$COPY" || true
      note_copy
      return 0
    fi
  fi
  if [ "$COPY_FAIL" = "shell" ]; then
    delete_copy "$COPY"
    use_debug_image ""
    echo "镜像里没有 /bin/sh，在副本上加 ${IMAGE}"
    echo "这个容器看不到业务镜像里的文件；命令和挂载已经打印在上面"
    COPY_READY=1
    kubectl debug "$TARGET_POD" -it \
      --context="$CONTEXT" \
      -n "$NAMESPACE" \
      --copy-to="$COPY" \
      "${SAME_NODE[@]}" \
      --keep-init-containers=false \
      --image="$IMAGE" \
      --target="$TARGET_CTR" \
      --share-processes \
      -- /bin/sh -c "$DEBUG_SHELL_CMD" || true
    note_copy
    return 0
  fi
  delete_copy "$COPY"
  return 1
}

NAMESPACE="${1:-}"
PODV="${2:-}"
NAMEV="${3:-}"
CONTEXT="${4:-}"
RESOURCEV="${5:-}"
require_args 4 $# "<namespace> <pod> <name> <context> [resource]" || exit 1
kctl_init "$CONTEXT" "$NAMESPACE"
cmd_copy "$PODV" "$NAMEV" "$RESOURCEV"
pause_exit $?
