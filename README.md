# k9s guide

## 项目概述
K9sPlugins 是一个为 k9s Kubernetes CLI 工具提供增强功能的插件集合。它包含:
- 自定义插件:通过 plugins.yaml 定义
- 实用脚本:位于 scripts 目录下
- 二进制工具:位于 bin 目录下

## 官方地址
https://github.com/derailed/k9s
https://k9scli.io/

## 配置文件位置
Config:            ~/.config/k9s/config.yaml
Custom Views:      ~/.config/k9s/views.yaml  
Plugins:           ~/.config/k9s/plugins.yaml
Hotkeys:           ~/.config/k9s/hotkeys.yaml
Aliases:           ~/.config/k9s/aliases.yaml
Skins:             ~/.config/k9s/skins
Context Configs:   ~/.local/share/k9s/clusters
Logs:              ~/.local/state/k9s/k9s.log
Benchmarks:        ~/.local/state/k9s/benchmarks
ScreenDumps:       ~/.local/state/k9s/screen-dumps
scripts:           ~/.config/k9s/scripts/
bin:               ~/.config/k9s/bin/

## 插件说明
plugins.yaml 中定义了以下常用插件:
- duplicate-pod: 复制Pod配置
- file-up-down: 文件上传下载
- get-depen: 获取资源依赖关系
- get-yaml: 获取资源YAML
- kftray: Kube Forwarder管理
- kor: 查找未使用资源
- kptop: 资源使用率监控
- logtail: 日志跟踪
- middleware-cli: 中间件管理
- modify-secret: 修改Secret
- pexec: Pod内执行命令
- ptcpdump: Pod网络抓包
- rbac-ac: RBAC权限检查
- rbac-user: 用户权限管理
- resources-deploy: 资源部署
- rollout-deploy: 滚动更新管理
- llm-benchmark: LLM benchmark Job 启动（基于 job.yaml 模板，command 可自定义）
- rdma-train: 多机 RDMA 训练任务启动（**支持 1/2/4/6/8 节点**；默认从 8 节点池取，可手动指定 hostname；8×GPU + IB + NFS；command 用 `__NODE_RANK__` 占位）
- diagnose: 一键排障摘要（`Shift-H`；Pod/Deploy/STS/DS；状态、重启、退出原因、Events、资源配额、最近日志与快速结论）
- stern-logs: 多副本日志（`Ctrl-O`；优先 stern，未安装则回退 kubectl logs -l；Pod/Deploy/STS/DS/Job）
- copy-info: 复制常用信息（`Ctrl-Y`；名称/镜像/IP/节点/selector/常用 kubectl 命令；支持 tmux buffer）
- cleanup-status: 按状态批量清理（`Ctrl-N`；Completed/Failed/Evicted Pod、完成失败 Job、rdma-/evalscope- 前缀）
- resize-pvc: PVC 扩容（`Shift-R`；k9s inputs 输入新容量，需 StorageClass allowVolumeExpansion）
- gadget: Inspektor Gadget 菜单（`Shift-V`；Pod/容器/Node；dns/tcp/tcpdrop/tcpretrans/oom/exec/open/sni；`RUNTIME_PATH`；默认 `--verify-image=false`；安静 Pod 需另开终端造流量；`oom`/`tcpdrop`/`tcpretrans` 属稀有事件，内核 7.x 上 `tcpretrans` 可能 CO-RE 失败；内网可设 `IG_IMAGE`）

## Docker 部署（推荐：拉起来即可用）

镜像内含 **k9s + kubectl + plugins/scripts/bin**（构建时在 Dockerfile 内下载），其它机器只需 Docker 和 kubeconfig：

```bash
# 1) 构建（Dockerfile 内下载 bin/k9s/kubectl）
docker build -t k9s-plugins:latest .

# 2) 运行（默认皮肤 gruvbox-dark，暖棕选中条）
docker run --rm -it --network host \
  -v ~/.kube:/root/.kube:ro \
  -e KUBECONFIG=/root/.kube/config \
  k9s-plugins:latest

# 换皮肤：-e K9S_SKIN=one-dark|dracula|nord|monokai|solarized-dark|gruvbox-dark-hard|...
# 或
./docker/run.sh
# K9S_SKIN=nord docker compose run --rm k9s
```

推到内网后，目标机：

```bash
docker pull easzlab.io.local:30500/k9s-plugins:latest
docker run --rm -it --network host \
  -v ~/.kube:/root/.kube:ro \
  easzlab.io.local:30500/k9s-plugins:latest
```

> 架构为 linux/amd64。目标机需能访问集群 API；插件里的 debug/gadget 镜像名可按环境改 `plugins.yaml` 或设 `IG_IMAGE`。

### 仅安装到本机 k9s（可选）

```bash
mkdir -p ~/.config/k9s/{scripts,bin}
cp plugins.yaml aliases.yaml ~/.config/k9s/
cp scripts/*.sh ~/.config/k9s/scripts/
bash scripts/download-bins.sh ~/.config/k9s/bin
chmod +x ~/.config/k9s/scripts/* ~/.config/k9s/bin/*
```

## 使用指南
1. 启动 k9s（本机或容器）:
   ```bash
   k9s
   # 或 ./docker/run.sh
   ```

2. 使用插件:
   - 按 `:` 进入命令模式
   - 输入插件名称,如 `duplicate-pod`
   - 按提示操作

3. 常用快捷键:
   - `d`:描述资源
   - `e`:编辑资源
   - `l`:查看日志
   - `s`:进入Shell
   - `/`:搜索资源
