# Kodama

macOS 状态栏工具：控制 [yamabiko](https://github.com/AFK-in-RL/yamabiko) 核心，切换出口，查看状态与日志。UI 思路借鉴 clashX 的状态栏菜单；底层数据全部来自 yamabiko 本地控制 API。

- 最低 **macOS 14**，**universal binary（arm64 + x86_64）**
- SwiftUI + `MenuBarExtra`，无 Dock 图标
- 设计文档见 [`DESIGN.md`](DESIGN.md)，内核管理层设计见 [`CORE_MANAGER_DESIGN.md`](CORE_MANAGER_DESIGN.md)

## 已实现

- 状态栏图标：停止 / 启动中 / 运行 / 降级 / 切换中 / 异常（颜色区分），可选显示当前出口名与下行速率
- 下拉菜单：
  - 核心状态（缺失 / 未运行 / 运行中，含运行时长与上下行速率）、运行模式、出口、节点、Lane 线路
  - 底部"关于"窗口：版本、版权、构建时间（打开时自动切到前台）
  - 启动 / 停止 / 重启核心
  - 出口列表（来自 `GET /status` 的 `exits`），点击 `POST /switch?exit=NAME`
  - 节点列表（来自 `GET /nodes`，含健康状态与 RTT），按需刷新
  - Lane 线路（来自 `/status` 的 `lanes`），可为每条 lane 选出口
  - 日志窗口（`GET /logs?after=N` + 核心 stdout/stderr，搜索 / 导出）
  - 配置菜单（在 Finder 显示 / 用编辑器打开）、设置窗口
- `CoreProcessManager`（内核生命周期层）：
  - **内置内核（默认）**：app 内附带 `Resources/Core/yamabiko-arm64` 与 `yamabiko-x86_64`，按运行架构自动选择，不依赖 Rosetta
  - **外部内核**：Kodama 下载的更新版，或用户手动指定的可执行文件；在设置里切换时**先优雅停止当前核心，且不回退到内置版**
  - 手动检查 GitHub Releases → 下载 → 校验 `SHA256SUMS` → 原子安装 → 保留旧版可回滚；安装时校验架构与 `-version` 可执行
  - 运行状态由**控制 API**判定：`Running` / `Degraded` 不只看进程是否存活；同时捕获 stdout/stderr 并维护最近日志
  - 停止时先 `POST /quit`，等待核心自行撤销路由与 DNS，超时才 SIGTERM（**绝不 SIGKILL**）
  - 若 yamabiko 已由用户在终端启动，Kodama 会**通过控制地址接管**它
- 控制 API 客户端严格只连 `127.0.0.1`，符合 yamabiko 的 loopback-only 防护

## 构建

```sh
# Debug（本机架构，开发用）
xcodebuild -project Kodama.xcodeproj -scheme Kodama \
  -configuration Debug -destination 'platform=macOS' build

# Release（双架构 universal binary）
xcodebuild -project Kodama.xcodeproj -scheme Kodama \
  -configuration Release -destination 'platform=macOS' \
  ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO build
```

也可以直接用 Xcode 打开 `Kodama.xcodeproj`（shared scheme 已包含）。

### 内置内核从哪来

`Kodama/Resources/Core/` 里的两个可执行文件由 yamabiko 源码自行构建（官方 release 默认**不含** `darwin/amd64`）：

```sh
cd <yamabiko-src>
GOTOOLCHAIN=auto CGO_ENABLED=0 GOOS=darwin GOARCH=arm64 \
  go build -trimpath -o <Kodama>/Kodama/Resources/Core/yamabiko-arm64 ./cmd/yamabiko
GOTOOLCHAIN=auto CGO_ENABLED=0 GOOS=darwin GOARCH=amd64 \
  go build -trimpath -o <Kodama>/Kodama/Resources/Core/yamabiko-x86_64 ./cmd/yamabiko
```

Xcode 工程把整个 `Resources/Core` 文件夹作为 folder reference 加入 Resources 构建阶段，原样复制到 `Kodama.app/Contents/Resources/Core/`。

## 首次使用

1. 复制 `example-yamabiko.toml` 到 `~/Library/Application Support/Kodama/yamabiko.toml`，填入你的服务器与密码。Kodama 需要配置里有：
   - `socks-listen`（代理模式，无需管理员）
   - `control = "127.0.0.1:9301"`（Kodama 通过它读状态）
2. 打开 Kodama，默认直接用内置内核；在菜单里点"启动 yamabiko"。
3. 需要用更新版或自己的二进制时：设置 → 内核来源选"外部内核"→ 检查更新 / 下载安装，或填写手动路径。切换来源会先停止正在运行的核心。
4. 展开菜单即可看到出口列表、节点健康状态与实时速率。

> P0 只支持代理模式。TUN / 网卡模式需要特权 helper（SMAppService + XPC），在 P2 实现。

## 数据来自哪里（对照 yamabiko 源码）

| 用途 | 端点 / 命令 |
|---|---|
| 存活探测 | `GET /healthz` |
| 状态、出口、lane、统计 | `GET /status` |
| 节点健康检查 | `GET /nodes` |
| 切换出口 / lane | `POST /switch?exit=NAME[&lane=LANE]` |
| 日志 | `GET /logs?after=N` |
| 优雅停止 | `POST /quit` |
| 版本 / 架构 / FEC 内核 | `yamabiko -version` |

## 路线

- **P1**：配置生成器 / 编辑器、订阅管理、通知、登录项、核心自动更新提示
- **P2**：特权 helper + 网卡模式（管理员授权、utun、DNS 恢复）
- **P3**：车站看板主窗、连接列表、诊断包、快捷键、三语本地化
- **P4**：无障碍、分发签名与公证（Developer ID，覆盖双架构）

## 说明

Kodama 只做控制器；内置内核是构建时复制进来的 yamabiko 二进制。yamabiko 采用 PolyForm Noncommercial 许可证；Kodama 也仅供非商业使用。
