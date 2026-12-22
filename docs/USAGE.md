# 使用说明

Kodama 是 [yamabiko](https://github.com/AFK-in-RL/yamabiko) 的 macOS 状态栏控制器：它启动/停止核心、切换出口，并通过 yamabiko 的本地控制 API 读取状态、节点、Lane 与日志。

## 首次使用

1. 首次启动时 Kodama 会自动创建默认模板配置：`~/.config/kodama/yamabiko.toml`（不存在才创建）。请按需修改其中的 `password` / `exits` / `nodes` 等字段。Kodama 需要配置里有：
   - `socks-listen`（代理模式，无需管理员）或 `tun-addr`（网卡模式，需要管理员授权）
   - `control = "127.0.0.1:9301"`（Kodama 通过它读状态）
2. 打开 Kodama，默认直接用内置内核；在菜单里点“启动 yamabiko”。
3. 需要用更新版或自己的二进制时：设置 → 内核来源选“外部内核”→ 检查更新 / 下载安装，或填写手动路径。切换来源会先停止正在运行的核心。
4. 展开菜单即可看到出口列表、节点健康状态与实时速率。

> 代理模式无需权限；网卡模式（配置里写 `tun-addr`、不留 `socks-listen`）启动时会通过系统授权弹窗请求管理员权限，核心以 root 运行，退出时通过 `POST /quit` 恢复路由与 DNS。免密的特权 helper（SMAppService + XPC）仍是后续计划。

## 功能

- 状态栏图标：`KodamaStatus` 模板图（随明暗自动着色），停止 / 启动中 / 运行 / 降级 / 切换中 / 异常用颜色区分；可选显示出口标记与下行速率。
- 下拉菜单：核心状态（含运行时长与上下行速率）、运行模式、出口、节点（tsubasa://，含健康状态与 RTT）、Lane 线路、日志、配置、关于。
- 出口切换：`POST /switch?exit=NAME`（可带 `lane`）。
- 面板窗口（车站看板）：站牌、前后车站切换、Line 流量曲线与数据卡、Route 线路图、Lane、设备密钥与二维码、连接列表、域名分流（规则编辑 + 解析测试）、按应用分流（拖拽分桶）、配置表单 / 原始 TOML。
- 四语言界面：简体中文 / 繁體中文 / 日本語 / English。

## 内核管理

`Kodama/Resources/Core/` 里的可执行文件由 yamabiko 源码自行构建（官方 release 默认**不含** `darwin/amd64`，所以不能只依赖官方资产）：

```sh
# 本地一键刷新（默认取 yamabiko 最新 release tag，同时构建 arm64 + x86_64）
./scripts/update-bundled-core.sh

# 指定版本 / 指定架构 / 指定本地源码
./scripts/update-bundled-core.sh v1.310.29
YAMABIKO_ARCHES="arm64 amd64" ./scripts/update-bundled-core.sh latest
YAMABIKO_SRC=/path/to/yamabiko ./scripts/update-bundled-core.sh
```

脚本输出到 `Kodama/Resources/Core/yamabiko-arm64` 与 `yamabiko-x86_64`。Xcode 工程把整个 `Resources/Core` 文件夹作为 folder reference 加入 Resources 构建阶段，原样复制到 `Kodama.app/Contents/Resources/Core/`。

外部内核（Kodama 下载或手动路径）支持：检查 GitHub Releases → 下载 → 校验 `SHA256SUMS` → 原子安装 → 保留旧版可回滚。

## 设置项

- **内核**：来源（内置 / 外部）、当前使用的内核与路径、外部内核的检查更新 / 下载并安装 / 回退
- **配置**：配置文件路径、控制端口（只读，来自配置）、**详细日志（verbose）**（启动核心时追加 `-v`，下次启动生效）
- **菜单栏**：显示出口标记、显示实时下行速率、**在 Dock 中显示图标**
- **刷新**：状态刷新间隔（2 / 3 / 5 / 10 秒）

## 故障排查：SOCKS5 能连但上不了网

症状：`127.0.0.1:1080` 能连、`/healthz` 返回 ok、`/nodes` 探测正常，但经代理访问外网约 10 秒后 `connection to proxy closed`，且 `/status` 里 `bytes_down = 0`。

这说明本地代理和隧道握手都正常，问题在出口侧：

1. 确认 `exits` 填的是**出口**地址，而不是中继/入口。
2. 服务器上 `tsubasa-server -upstream 127.0.0.1:51820` 只是“承载某个应用的 UDP”（如 WireGuard），**不能给 yamabiko 当出口**。yamabiko 需要的是 `tsubasa-tun -mode server`（Linux + root）：
   ```sh
   TSUBASA_PASSWORD='…' tsubasa-tun -mode server -tun-addr 10.9.0.1/24 -gateway -fec -obfs -streams
   ```
   客户端（yamabiko）默认 `tun-addr = 10.9.0.2/24`，正好对应。部署见 [`SERVER.md`](SERVER.md)。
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
- **P2**：特权 helper + 免密网卡模式（管理员授权、utun、DNS 恢复）
- **P3**：连接列表、诊断包、快捷键
- **P4**：无障碍、分发签名与公证（Developer ID，覆盖双架构）
