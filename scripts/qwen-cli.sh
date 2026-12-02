#!/bin/bash
## 直接启动交互式 Qwen Code 客户端
## 用法: qwen-cli.sh  （无参数）

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"
# shellcheck source=lib/qwen.sh
source "${SCRIPT_DIR}/lib/qwen.sh"

qwen_launch
# qwen_launch 成功会 exec；失败则停住
pause_exit 1
