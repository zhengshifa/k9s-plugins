#!/bin/bash
## kube-prompt 交互式 kubectl

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

ensure_bin kube-prompt
clear
exec kube-prompt
