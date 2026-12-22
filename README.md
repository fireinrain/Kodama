# Kodama

<p align="center">
  <img src="Kodama/Assets.xcassets/AppIcon.appiconset/AppIcon-512x512@2x.png" width="128" alt="Kodama 图标">
</p>

<p align="center">
  macOS 菜单栏控制器，用于 <a href="https://github.com/AFK-in-RL/yamabiko">yamabiko</a>：启动/停止核心、切换出口、查看状态与日志。
</p>

<p align="center">
  macOS 14+ · Universal (arm64 + x86_64) · SwiftUI
</p>

## 功能

- 菜单栏常驻（Dock 图标可开关），出口、节点与 Lane 一键切换
- 内核管理：内置双架构内核、外部内核下载/更新/回滚、网卡模式（管理员授权）
- 车站看板面板：流量曲线、线路图、Lane、连接、设备密钥与二维码、域名分流、按应用分流、配置表单 / 原始 TOML
- 四语言界面：简体中文 / 繁體中文 / 日本語 / English
- 只做控制器：不实现隧道或路由，全部数据来自 yamabiko 的本地控制 API

## 截图

<details>
<summary>展开查看截图</summary>

<p align="center">
  <img src="docs/image.png" width="420" alt="菜单栏菜单">
  <img src="docs/image2.png" width="420" alt="设置窗口">
  <img src="docs/image3.png" width="420" alt="面板">
</p>

</details>

## 安装

从 [Releases](https://github.com/fireinrain/Kodama/releases) 下载 `Kodama-macos-universal.zip`（附 sha256）：

1. 解压，把 `Kodama.app` 拖到 `/Applications`
2. 首次打开若被 Gatekeeper 拦截：右键 → 打开（应用未签名/未公证）
3. 首次启动会自动生成配置模板 `~/.config/kodama/yamabiko.toml`，填入你的 `password` / `exits`（或 `nodes`）后在菜单栏启动

详细使用、设置项与故障排查见 [`docs/USAGE.md`](docs/USAGE.md)。

## 从源码构建

```sh
# Debug
xcodebuild -project Kodama.xcodeproj -scheme Kodama \
  -configuration Debug -destination 'platform=macOS' build

# Release（universal）
xcodebuild -project Kodama.xcodeproj -scheme Kodama \
  -configuration Release -destination 'platform=macOS' \
  ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO build
```

也可以直接用 Xcode 打开 `Kodama.xcodeproj`。内核如何打包见 [`docs/USAGE.md`](docs/USAGE.md#内核管理)；CI（`.github/workflows/build.yml`）构建单个 universal 包并在 tag 推送时附到 Release。

## 文档

- [使用说明与故障排查](docs/USAGE.md)
- [服务端部署（tsubasa）](docs/SERVER.md) · 一键管理脚本 [`scripts/server/tsubasa-manager.sh`](scripts/server/tsubasa-manager.sh)
- [界面设计](docs/DESIGN.md) · [内核管理层设计](docs/CORE_MANAGER_DESIGN.md)

## 许可证

Kodama 只做控制器，内置内核是构建时打包的 yamabiko 二进制。yamabiko/tsubasa 采用 [PolyForm Noncommercial License](https://polyformproject.org/licenses/noncommercial/1.0.0/)；Kodama 同样仅供非商业使用。
