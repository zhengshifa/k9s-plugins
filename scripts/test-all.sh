#!/usr/bin/env bash
# 全量脚本冒烟测试（破坏性：菜单退出 / 超时冒烟 / 明确 SKIP）
set -u
S="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PATH="${XDG_CONFIG_HOME:-$HOME/.config}/k9s/bin:${PATH}"
export GITHUB_PROXY="${GITHUB_PROXY:-https://ghfast.top/}"

CTX="${CTX:-$(kubectl config current-context)}"
NS=default
POD=redis-commander-dff8c44d7-dchlc
CTR=redis-commander
DEPLOY=redis-commander
NODE=master-01
PVC_NS=default
PVC=windows-pvc
SVC=redis-commander-service
DS_NS=kube-system
DS=calico-node
STS_NS=everest-db
STS=mongodb-dev-rs0
JOB_NS=mystock
JOB=$(kubectl get jobs -n "$JOB_NS" --context="$CTX" -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)

PASS=0; FAIL=0; SKIP=0
RESULTS=()

pass() { RESULTS+=("PASS  $1"); PASS=$((PASS+1)); echo "  PASS $1"; }
fail() { RESULTS+=("FAIL  $1"); FAIL=$((FAIL+1)); echo "  FAIL $1"; [ -n "${2:-}" ] && echo "$2" | sed 's/^/    /'; }
skip() { RESULTS+=("SKIP  $1 ($2)"); SKIP=$((SKIP+1)); echo "  SKIP $1 ($2)"; }

# 跑命令：stdin 输入，超时秒数；成功条件：有输出且非明显错误
exec_test() {
  local name=$1 secs=$2 input=$3
  shift 3
  local log="/tmp/k9s-test-${name}.log" rc=0
  echo "▶ $name"
  set +e
  printf '%b' "$input" | timeout "$secs" "$@" >"$log" 2>&1
  rc=$?
  if grep -qiE 'command not found|No such file|下载失败|找不到' "$log"; then
    fail "$name" "$(tail -12 "$log")"
    return
  fi
  if grep -qE '^用法:' "$log" && ! grep -qE '按任意|====|选择|版本' "$log"; then
    fail "$name" "$(tail -12 "$log")"
    return
  fi
  if [ -s "$log" ]; then
    pass "$name"
  elif [ "$rc" -eq 124 ] || [ "$rc" -eq 0 ]; then
    # 部分工具要 TTY（gonzo/browse-pvc），管道下可能无日志但仍正常启动
    pass "$name (tty/no-capture)"
  else
    fail "$name" "rc=$rc empty log"
  fi
}

echo "CTX=$CTX"
echo "========== 开始测试 =========="
set +e

# 二进制工具是否齐
for b in stern kor kubectl-blame kube-lineage kubectl-neat ketall duplik8s \
         kubectl-modify-secret kubectl-split-yaml gonzo kubectl-cleaner kube-prompt kubectl-browse-pvc dive trivy krr jattach; do
  if command -v "$b" >/dev/null 2>&1 || [ -x "${HOME}/.config/k9s/bin/$b" ]; then
    pass "bin:$b"
  else
    fail "bin:$b" "missing"
  fi
done

# 只读类
exec_test blame 40 '\n' bash "$S/blame.sh" nodes "$NODE" "" "$CTX"
exec_test blame-pod 40 '\n' bash "$S/blame.sh" pods "$POD" "$NS" "$CTX"
exec_test get-yaml 40 '\n' bash "$S/get-yaml.sh" pods "$POD" "$NS" "$CTX"
exec_test get-images 40 '\n\n' bash "$S/get-images.sh" "$NS" "$CTX"
exec_test diagnose 60 '\n' bash "$S/diagnose.sh" "$NS" pods "$CTX" "$POD"
exec_test diagnose-deploy 60 '\n' bash "$S/diagnose.sh" "$NS" deployments "$CTX" "$DEPLOY"
exec_test diagnose-ds 60 '\n' bash "$S/diagnose.sh" "$DS_NS" daemonsets "$CTX" "$DS"
exec_test diagnose-sts 60 '\n' bash "$S/diagnose.sh" "$STS_NS" statefulsets "$CTX" "$STS"
exec_test get-depen 60 '\n' bash "$S/get-depen.sh" "$NS" pods "$CTX" "$POD"
exec_test kor-ns 90 '\n' bash "$S/kor.sh" "" namespaces "$CTX" "$NS"
exec_test kor-pods 60 '\n' bash "$S/kor.sh" "$NS" pods "$CTX" "$POD"
exec_test cluster-health 90 '1\n\n' bash "$S/cluster-health.sh" "$NS" namespaces "$CTX" "$NS"
exec_test copy-info 30 '1\n12\n\n' bash "$S/copy-info.sh" "$NS" pods "$CTX" "$POD"
exec_test copy-info-svc 30 '1\n12\n\n' bash "$S/copy-info.sh" "$NS" services "$CTX" "$SVC"
exec_test rollout-history 25 '\n\n' bash "$S/rollout-deploy.sh" "$DEPLOY" "$NS" "$CTX"

# 日志跟随：短超时
exec_test stern-logs 10 '\n' bash "$S/stern-logs.sh" "$NS" deployments "$CTX" "$DEPLOY"
exec_test logtail 10 '\n\n\n' bash "$S/logtail.sh" "$NS" "$POD" "$CTR" "$CTX"
exec_test gonzo 10 '\n' bash "$S/gonzo.sh" "$NS" "$POD" "$CTX"
if [ -n "$JOB" ]; then
  exec_test stern-job 8 '\n' bash "$S/stern-logs.sh" "$JOB_NS" jobs "$CTX" "$JOB"
else
  skip stern-job "无 Job"
fi

# 菜单 / 交互退出
exec_test cleanup-status 20 '1\n9\n\n' bash "$S/cleanup-status.sh" "$NS" "pods" "$CTX" "dummy-pod"
exec_test gadget-menu 25 '10\n\n' \
  env RESOURCE_NAME=pods POD= NAME="$POD" NAMESPACE="$NS" CONTEXT="$CTX" KUBECONFIG="${KUBECONFIG:-}" \
  bash "$S/gadget.sh"
exec_test middleware-cli 15 '\n\n' bash "$S/middleware-cli.sh" "$NS" "$CTX"
exec_test resources-deploy 20 '\n\n\n' bash "$S/resources-deploy.sh" "$NS" "$CTX"
exec_test file-up-down 15 '\n\n' bash "$S/file-up-down.sh" "$POD" "$NS" "$CTR" "$CTX"
exec_test pexec 15 '\n\n\n' bash "$S/pexec.sh" "$NS" deployments "$CTX" "$DEPLOY"

# 会起交互会话：短超时冒烟
exec_test browse-pvc 15 '\n' bash "$S/browse-pvc.sh" "$PVC_NS" "$PVC" "$CTX"
exec_test kube-prompt 6 '\n' bash "$S/kube-prompt.sh"

# 写集群 / 危险：跳过
skip debug-node "会创建 node debugger"
skip debug-pod "会创建 ephemeral debug container"
skip debug-copy "会创建调试副本 Pod"
skip debug-dump "会对 JVM 做堆转储"
skip duplicate-pod "会创建副本"
skip modify-secret "会编辑 Secret"
skip resize-pvc "会扩容 PVC"
skip llm-benchmark "会创建 Job"
skip rdma-train "会创建多机训练 Job"
skip gadget-dns "gadget 辅助脚本，主测 gadget.sh"

# download-bins 再测单个工具幂等
exec_test download-bins-one 60 '\n' bash "$S/download-bins.sh" kubectl-blame

echo ""
echo "========== 汇总 =========="
printf '%s\n' "${RESULTS[@]}"
echo "--------------------------"
echo "PASS=$PASS  FAIL=$FAIL  SKIP=$SKIP"
[ "$FAIL" -eq 0 ]
