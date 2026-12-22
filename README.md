# Kodama

<p align="center">
  <img src="Kodama/Assets.xcassets/AppIcon.appiconset/AppIcon-512x512@2x.png" width="128" alt="Kodama 图标">
</p>

macOS 状态栏工具：控制 [yamabiko](https://github.com/AFK-in-RL/yamabiko) 核心，切换出口，查看状态与日志。UI 思路借鉴 clashX 的状态栏菜单；底层数据全部来自 yamabiko 本地控制 API。

- 最低 **macOS 14**，**universal binary（arm64 + x86_64）**
- SwiftUI + `MenuBarExtra`；Dock 图标可在设置里开关（默认显示）
- 设计文档见 [`docs/DESIGN.md`](docs/DESIGN.md)，内核管理层设计见 [`docs/CORE_MANAGER_DESIGN.md`](docs/CORE_MANAGER_DESIGN.md)
- 服务端一键管理脚本：[`scripts/server/tsubasa-manager.sh`](scripts/server/tsubasa-manager.sh)（部署说明见 [`docs/SERVER.md`](docs/SERVER.md)）

## 截图

<details>
<summary>展开查看截图</summary>

<p align="center">
  <img src="docs/image.png" width="420" alt="菜单栏菜单">
  <img src="docs/image2.png" width="420" alt="设置窗口">
  <img src="docs/image3.png" width="420" alt="面板">
</p>

</details>

## 已实现

- 状态栏图标：使用 `Assets.xcassets` 里的 `KodamaStatus` 模板图（随明暗自动着色），停止 / 启动中 / 运行 / 降级 / 切换中 / 异常用颜色区分，可选显示当前出口名与下行速率
- App 图标：`AppIcon`（按 macOS 标准栅格：824/1024 画面 + squircle 圆角）；关于窗口使用 `KodamaColor`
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
  - **网卡模式（TUN）**：配置含 `tun-addr` 且无 `socks-listen` 时，通过 `osascript` 管理员授权以 root 启动，日志写入 `~/Library/Logs/Kodama/tun-core.log`
  - 停止时先 `POST /quit`，等待核心自行撤销路由与 DNS，超时才 SIGTERM（**绝不 SIGKILL**）
  - **退出 Kodama 时也会同步停止核心**（同样先 `POST /quit`，超时才 SIGTERM），不会留下孤儿进程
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

`Kodama/Resources/Core/` 里的两个可执行文件由 yamabiko 源码自行构建（官方 release 默认**不含** `darwin/amd64`，所以不能只依赖官方资产）：

```sh
# 本地一键刷新（默认取 yamabiko 最新 release tag，同时构建 arm64 + x86_64）
./scripts/update-bundled-core.sh

# 指定版本 / 指定架构 / 指定本地源码
./scripts/update-bundled-core.sh v1.310.29
YAMABIKO_ARCHES="arm64 amd64" ./scripts/update-bundled-core.sh latest
YAMABIKO_SRC=/path/to/yamabiko ./scripts/update-bundled-core.sh
```

脚本输出到 `Kodama/Resources/Core/yamabiko-arm64` 与 `yamabiko-x86_64`。Xcode 工程把整个 `Resources/Core` 文件夹作为 folder reference 加入 Resources 构建阶段，原样复制到 `Kodama.app/Contents/Resources/Core/`。

GitHub Actions（`.github/workflows/build.yml`）只构建**一个 universal 包**（同时含 arm64 与 x86_64，内置双架构 yamabiko 核心），tag 推送时会把 zip 及 sha256 附到 GitHub Release。

## 首次使用

1. 首次启动时 Kodama 会自动创建默认模板配置：`~/.config/kodama/yamabiko.toml`（不存在才创建）。请按需修改其中的 `password` / `exits` 等字段。Kodama 需要配置里有：
   - `socks-listen`（代理模式，无需管理员）
   - `control = "127.0.0.1:9301"`（Kodama 通过它读状态）
2. 打开 Kodama，默认直接用内置内核；在菜单里点"启动 yamabiko"。
3. 需要用更新版或自己的二进制时：设置 → 内核来源选"外部内核"→ 检查更新 / 下载安装，或填写手动路径。切换来源会先停止正在运行的核心。
4. 展开菜单即可看到出口列表、节点健康状态与实时速率。

> 支持代理模式与网卡模式：代理模式无需权限；网卡模式（配置里写 `tun-addr`、不留 `socks-listen`）启动时会通过系统授权弹窗请求管理员权限，核心以 root 运行，退出时通过 `POST /quit` 恢复路由与 DNS。免密的特权 helper（SMAppService + XPC）仍是后续计划。

## 设置项

- **内核**：来源（内置 / 外部）、当前使用的内核与路径、外部内核的检查更新 / 下载并安装 / 回退
- **配置**：配置文件路径、控制端口（只读，来自配置）、**详细日志（verbose）**（启动核心时追加 `-v`，下次启动生效）
- **菜单栏**：显示当前出口名称、显示实时下行速率、**在 Dock 中显示图标**
- **刷新**：状态刷新间隔（2 / 3 / 5 / 10 秒）

## 故障排查：SOCKS5 能连但上不了网

症状：`127.0.0.1:1080` 能连、`/healthz` 返回 ok、`/nodes` 探测正常，但经代理访问外网约 10 秒后 `connection to proxy closed`，且 `/status` 里 `bytes_down = 0`。

这说明本地代理和隧道握手都正常，问题在出口侧：

1. 确认 `exits` 填的是**出口**地址，而不是中继/入口。
2. 服务器上 `tsubasa-server -upstream 127.0.0.1:51820` 只是"承载某个应用的 UDP"（如 WireGuard），**不能给 yamabiko 当出口**。yamabiko 需要的是 `tsubasa-tun -mode server`（Linux + root）：
   ```sh
   TSUBASA_PASSWORD='…' tsubasa-tun -mode server -tun-addr 10.9.0.1/24 -gateway -fec -obfs -streams
   ```
   客户端（yamabiko）默认 `tun-addr = 10.9.0.2/24`，正好对应。
3. 服务端加了 `-obfs` 时，客户端配置必须保留 `[obfs] enabled = true`（否则握手直接失败）。
4. 若坚持 `tsubasa-server + upstream` 的用法，客户端应是 `tsubasa-client` + WireGuard（把 WireGuard 的 Endpoint 指向 tsubasa-client 的监听地址），而不是 yamabiko。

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
