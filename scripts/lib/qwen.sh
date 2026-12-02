#!/usr/bin/env bash
# 启动本机交互式 Qwen Code 客户端（配置由 qwen 自己管理，这里不传模型/密钥）

qwen_find_bin() {
  if command -v qwen >/dev/null 2>&1; then
    command -v qwen
  elif [ -x "${HOME}/.local/bin/qwen" ]; then
    echo "${HOME}/.local/bin/qwen"
  else
    echo ""
  fi
}

# 直接进入交互式 qwen 客户端
# 可选: qwen_launch [初始提示词]
qwen_launch() {
  local init_prompt=${1:-}
  local bin
  bin=$(qwen_find_bin)

  if [ -z "$bin" ]; then
    echo "未找到 qwen CLI。请先安装: npm i -g @qwen-code/qwen-code" >&2
    return 1
  fi

  echo "启动 Qwen 客户端: $bin"
  echo "（退出客户端后返回 k9s）"
  echo ""

  if [ -n "$init_prompt" ]; then
    # -y: 免确认；-i: 先执行提示词，再进入交互
    exec "$bin" -y -i "$init_prompt"
  else
    exec "$bin" -y
  fi
}

# 带着报告启动交互式 qwen（-i：先分析再继续聊天）
qwen_launch_with_report() {
  local report=$1
  local title=${2:-K8s 排障报告}
  local bin
  bin=$(qwen_find_bin)

  if [ -z "$bin" ]; then
    echo "未找到 qwen CLI。请先安装: npm i -g @qwen-code/qwen-code" >&2
    return 1
  fi
  if [ ! -f "$report" ]; then
    echo "报告不存在: $report" >&2
    return 1
  fi

  local truncated prompt
  truncated=$(mktemp)
  head -c "${QWEN_MAX_CHARS:-60000}" "$report" >"$truncated"
  prompt="帮我排查下面k8s资源报错（${title}）：

$(cat "$truncated")
"
  rm -f "$truncated"

  echo ""
  echo "▶ 启动 Qwen 交互客户端..."
  "$bin" -y -i "$prompt"
}

# diagnose 用：询问是否带着报告启动交互式 qwen
ask_qwen_analyze() {
  local report=$1
  local title=${2:-K8s 排障报告}
  local bin
  bin=$(qwen_find_bin)

  echo ""
  echo "────────────────────────────────────────"
  echo "是否启动 Qwen 客户端分析？"
  echo "  命令: ${bin:-qwen(未找到)}"
  read -rp "启动? [y/N]: " ans
  case "$ans" in
    y|Y|yes|YES) ;;
    *)
      echo "已跳过"
      return 0
      ;;
  esac

  qwen_launch_with_report "$report" "$title"
}
