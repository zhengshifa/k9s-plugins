# k9s-plugins

为 [k9s](https://k9scli.io/) 提供的插件包：快捷键 + Shell 脚本 + 依赖二进制。

官方项目：https://github.com/derailed/k9s · https://k9scli.io/

## 新机器部署（clone 后）

1. **前置**：本机已有 `kubectl`、`k9s`，且 `~/.kube/config` 能连集群  
2. **安装**：
```bash
git clone https://github.com/zhengshifa/k9s-plugins.git
cd k9s-plugins
./install.sh
# 若该机已有旧的 ~/.config/k9s 配置：
# ./install.sh --force
# GitHub 下载慢（预拉依赖时）：
# GITHUB_PROXY=https://mirror.ghproxy.com/ ./install.sh --bins
```
3. **启动**：`k9s`，进资源视图按插件快捷键即可  
4. **依赖**：插件二进制不进仓库；第一次按对应快捷键时自动下到 `~/.config/k9s/bin`。想一次拉齐：`./install.sh --bins`

`install.sh` 会把仓库的 `plugins.yaml` / `aliases.yaml` / `scripts` / `skins` **软链**到 `~/.config/k9s/`，并生成可写的 `config.yaml`。

```bash
./install.sh --update   # 更新：git pull + 刷新软链
./uninstall.sh          # 卸载软链（保留 config / bin）
```

## 配置文件位置

| 用途 | 路径 |
|------|------|
| Config | `~/.config/k9s/config.yaml`（可写副本） |
| Plugins | `~/.config/k9s/plugins.yaml` → 仓库 |
| Aliases | `~/.config/k9s/aliases.yaml` → 仓库 |
| Skins | `~/.config/k9s/skins` → 仓库 |
| Scripts | `~/.config/k9s/scripts/` → 仓库 |
| Bin | `~/.config/k9s/bin/`（脚本按需下载） |
| Logs | `~/.local/state/k9s/k9s.log` |

可选环境变量：

| 变量 | 用途 |
|------|------|
| `REGISTRY` | 镜像仓库前缀（默认 `easzlab.io.local:30500`） |
| `DEBUG_IMAGE` | browse-pvc / 部署的默认镜像。`Shift-D` 弹窗默认是原先的 `easzlab.io.local:30500/netshoot:latest`，可改成其他镜像 |
| `DUMP_DIR` | `Ctrl-X` 线程和堆、`Ctrl-J` 抓包的保存目录（默认 `~/k9s-dumps`） |
| `IG_IMAGE` / `IG_VERSION` | Inspektor Gadget 镜像（默认 `ghcr.io/inspektor-gadget/ig:v0.59.1`）。内网可设 `IG_IMAGE=${REGISTRY}/inspektor-gadget/ig:v0.59.1` |
| `RUNTIME_PATH` | 节点上 runc 路径，给 Gadget 用（默认 `/host/opt/kube/bin/containerd-bin/runc`） |
| `NFS_SERVER` / `NFS_PATH` | RDMA / LLM / 部署脚本 NFS |
| `GITHUB_PROXY` | 下载 bin 时的 GitHub 代理前缀 |
| `TRIVY_SEVERITY` | Trivy 严重级别过滤（默认 `HIGH,CRITICAL`） |
| `TRIVY_TIMEOUT` | Trivy 超时（默认 `5m`） |
| `PROMETHEUS_URL` | KRR 使用的 Prometheus 地址（默认自动发现） |
| `KRR_HISTORY_HOURS` | KRR 历史窗口（小时） |
| `KRR_EXTRA_ARGS` | 追加传给 `krr simple` 的参数 |
| `DIAG_AUTO_QWEN` | `1` 时 diagnose 后自动启动 Qwen 客户端 |
| `DIAG_SKIP_QWEN` | `1` 时 diagnose 不询问启动 Qwen |
| `RESTART_THRESHOLD` | cluster-health 判定高重启阈值（默认 `5`） |
| `MAX_ROWS` | cluster-health 各段最多展示行数（默认 `30`） |

> 需本机已安装并自行配置好 `qwen`（模型/密钥由 qwen 管理）。`Shift-H` 排障后可选启动；`Ctrl-Q` 可随时直接打开。

## 插件一览

在对应资源视图按快捷键触发（勿用插件显示名当命令输入）。

| key | shortcut | scopes | 说明 |
|-----|----------|--------|------|
| `roll` | `Shift-E` | deploy | 滚动发布管理 |
| `pod-debug` | `Shift-D` | containers | Pod 容器 debug（默认 `easzlab.io.local:30500/netshoot:latest`，可改） |
| `node-debug` | `Shift-D` | node | Node debug（默认 `easzlab.io.local:30500/netshoot:latest`，可改） |
| `copy-debug` | `Shift-Z` | po,containers | 复制起不来的 Pod，原容器改成 sleep 后进 shell |
| `jvm-dump` | `Ctrl-X` | po,containers | 一次性抓 Java 线程和堆，保存到 `~/k9s-dumps` |
| `gadget` | `Ctrl-J` | po,containers,node,nodes | Inspektor Gadget：DNS/TCP/进程/文件，或按秒抓成 pcap |
| `dive` | `d` | containers | Dive 镜像分析（首次自动下载） |
| `trivy` | `t` | containers | Trivy 镜像漏洞扫描（首次自动下载） |
| `krr` / `krr-ns` | `Shift-G` | deploy,sts,ds,cronjobs,jobs / namespaces | KRR 资源用量建议（需 Prometheus；首次自动下载） |
| `updown` | `Shift-U` | containers | 容器文件上传下载 |
| `gyaml` | `Shift-Y` | all | 导出资源 YAML |
| `slogs` | `Shift-L` | containers | 日志跟踪 |
| `pexec` | `Shift-K` | deploy,daemonset,statefulset,namespaces | 批量在 Pod 内执行命令 |
| `modsecret` | `Shift-M` | secrets | 修改 Secret |
| `duplipod` | `Shift-C` | po,deploy | 复制 Pod/Deploy |
| `blame` | `Ctrl-B` | all | kubectl-blame |
| `gdepen` | `Ctrl-V` | all | 资源依赖关系 |
| `Sdeploy` | `Shift-P` | namespaces | 简易资源部署 |
| `Midcli` | `Ctrl-K` | namespaces | 中间件客户端调试 |
| `kor` | `Ctrl-U` | all | 查找未使用资源 |
| `kprompt` | `Ctrl-T` | all | kube-prompt |
| `gonzo` | `Ctrl-L` | po | Gonzo 日志分析 |
| `get-images` | `Shift-I` | namespaces | 列出命名空间镜像 |
| `llm-benchmark` | `Shift-W` | namespaces | LLM benchmark Job |
| `rdma-train` | `Shift-Q` | namespaces | 多机 RDMA 训练 |
| `browse-pvc` | `Shift-B` | pvc | 浏览 PVC |
| `resize-pvc` | `Shift-R` | pvc | PVC 扩容 |
| `diagnose` | `Shift-H` | po,deploy,sts,ds | 一键排障摘要（可选启动 Qwen 客户端） |
| `stern-logs` | `Ctrl-O` | po,deploy,sts,ds,jobs | 多副本日志 |
| `copy-info` | `Ctrl-Y` | po,deploy,sts,ds,svc | 复制常用信息 |
| `cleanup-status` | `Ctrl-N` | namespaces,po | 按状态批量清理 |
| `qwen-cli` | `Ctrl-Q` | all | 启动交互式 Qwen 客户端 |
| `cluster-health` | `Shift-X` | all | 集群异常速览（节点/Pod/Job/PVC/Events） |
| `kubectl-cleaner` | `Shift-T` | namespaces,all | 闲置资源分析 / 安全清理 Completed Job |

## 使用指南

1. `./install.sh` 后执行 `k9s`
2. 进入目标资源视图，按上表快捷键
3. 内置快捷键回顾：`d` 描述 · `e` 编辑 · `l` 日志 · `s` Shell · `/` 搜索
