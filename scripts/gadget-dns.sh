#!/bin/bash
## 兼容旧入口：直接进入 DNS 追踪
exec "$(dirname "$0")/gadget.sh" dns
