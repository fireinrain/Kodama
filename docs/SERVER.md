# 服务端（Linux VPS）部署与管理

Kodama / yamabiko 是客户端；服务端是一台 Linux VPS 上的 tsubasa。仓库里的
[`scripts/server/tsubasa-manager.sh`](../scripts/server/tsubasa-manager.sh) 是一个交互式一键管理脚本（也可以带子命令运行），负责安装、配置、更新、回滚、诊断与卸载。

## 前置条件

- Linux + systemd，root 权限
- 脚本会从 [tsubasa releases](https://github.com/AFK-in-RL/tsubasa/releases) 下载 Linux 版本并校验 `SHA256SUMS`

## 三种角色

| 角色 | 程序 | 用途 | 谁连它 |
|---|---|---|---|
| `tun` | `tsubasa-tun` | 完整 IP VPN 服务端 / 网关（TUN + NAT） | **yamabiko / Kodama** |
| `server` | `tsubasa-server` | 承载单个应用的 UDP，转发到 upstream | 该应用（如 WireGuard） |
| `middle` | `tsubasa-middle` | 链式中继，把会话转给下一跳 | 其他 tsubasa 节点 |

> 给 Kodama 用请选 **`tun`** 角色。`server` + upstream 模式下会话能建立，但 yamabiko 发的是裸 IP 包，
> upstream（如 WireGuard）不认识它们，表现就是“代理能连、外网超时、`bytes_down` 为 0”。

## 快速开始

在服务器上：

```sh
sudo ./scripts/server/tsubasa-manager.sh menu      # 交互菜单（推荐）
# 或直接子命令：
sudo ./scripts/server/tsubasa-manager.sh install tun
```

`install tun` 会依次询问：监听地址（默认 `:15300`）、服务端 TUN 地址（默认 `10.9.0.1/24`）、
是否开启 gateway / FEC / obfs / streams / 多客户端、是否允许客户端互访、可选 `peers.toml`、
`max-rate`、metrics 地址等，然后写入配置并创建 systemd 服务。

客户端（Kodama）的 `~/.config/kodama/yamabiko.toml` 对应：

```toml
exits = ["home=你的服务器IP:15300"]
# 或：nodes = ["tsubasa://你的密码@你的服务器IP:15300#Home"]
```

yamabiko 客户端默认 `tun-addr = 10.9.0.2/24`，正好对应服务端的 `10.9.0.1/24`。

## 常用命令

```sh
sudo ./scripts/server/tsubasa-manager.sh status            # 各角色状态
sudo ./scripts/server/tsubasa-manager.sh logs tun --follow # 实时日志
sudo ./scripts/server/tsubasa-manager.sh show-config tun   # 查看配置（密码打码）
sudo ./scripts/server/tsubasa-manager.sh edit tun          # 编辑配置
sudo ./scripts/server/tsubasa-manager.sh restart tun
sudo ./scripts/server/tsubasa-manager.sh update            # 升级到最新 release（可回滚）
sudo ./scripts/server/tsubasa-manager.sh rollback
sudo ./scripts/server/tsubasa-manager.sh doctor            # 诊断
sudo ./scripts/server/tsubasa-manager.sh firewall status   # 防火墙状态 / 开放端口
sudo ./scripts/server/tsubasa-manager.sh backup            # 备份配置
sudo ./scripts/server/tsubasa-manager.sh uninstall tun [--purge]
```

## 文件位置

- 可执行文件：`/usr/local/bin/tsubasa-*`
- 配置：`/etc/tsubasa/{server,middle,tun}.env`（密码与启动参数）、`/etc/tsubasa/exit.toml`（tun）、`/etc/tsubasa/peers.toml`（多客户端）
- systemd 单元：`tsubasa-{server,middle,tun}.service`
- 备份：`/var/backups/tsubasa/`

## 注意

- **obfs 必须两端一致**：服务端开了 obfs，客户端配置要保留 `[obfs] enabled = true`。
- **gateway 模式**会改 IP 转发与 NAT，启动前确认 SSH 路由和防火墙，避免把自己锁在外面。
- 多客户端时每台设备用不同的 `tun-addr`；默认客户端之间隔离，需要互访再加 `-client-to-client`。
