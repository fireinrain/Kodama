# 服务端（Linux VPS）部署与管理

Kodama / yamabiko 是客户端；服务端是一台 Linux VPS 上的 tsubasa。用一键脚本
[`scripts/server/tsubasa-server.sh`](../scripts/server/tsubasa-server.sh) 管理，它会把服务写成一个 systemd 单元 `tsubasa-exit`。

## 前置条件

- Linux VPS（systemd）、root 权限
- tsubasa 可执行文件（来自 [tsubasa releases](https://github.com/AFK-in-RL/tsubasa/releases)）：
  - **exit 模式（yamabiko 客户端用）**：`tsubasa-tun`
  - **relay 模式（承载某个应用的 UDP，例如 WireGuard）**：`tsubasa-server`

## 快速开始：给 yamabiko / Kodama 当出口

在服务器上（root）：

```sh
# 默认就是 exit 模式：TUN + 网关 + NAT，端口 15300，客户端网段 10.9.0.1/24
sudo ./scripts/server/tsubasa-server.sh install --password '你的共享密码'

# 查看 / 管理
sudo ./scripts/server/tsubasa-server.sh status
sudo ./scripts/server/tsubasa-server.sh logs      # journalctl -f
sudo ./scripts/server/tsubasa-server.sh restart
sudo ./scripts/server/tsubasa-server.sh config    # 查看（密码打码）
sudo ./scripts/server/tsubasa-server.sh uninstall # 加 --purge 同时删 /etc/tsubasa
```

安装后等效于运行：

```sh
TSUBASA_PASSWORD='…' tsubasa-tun -mode server -listen :15300 \
  -tun-addr 10.9.0.1/24 -gateway -fec -obfs -streams
```

然后在 Kodama 的 `~/.config/kodama/yamabiko.toml` 里把出口指向它：

```toml
exits = ["home=你的服务器IP:15300"]
# 或者用节点链接：
# nodes = ["tsubasa://你的密码@你的服务器IP:15300#Home"]
```

## 两种模式

| 模式 | 程序 | 用途 | 客户端 |
|---|---|---|---|
| `exit`（默认） | `tsubasa-tun -mode server` | VPN 出口，给整台机器/代理供网 | yamabiko / Kodama |
| `relay` | `tsubasa-server` | 承载**单个应用的 UDP**，转发到 `--upstream` | 该应用（如 WireGuard），**不是** yamabiko |

relay 示例（对应 `-upstream 127.0.0.1:51820`）：

```sh
sudo ./scripts/server/tsubasa-server.sh install --mode relay --upstream 127.0.0.1:51820
```

> 常见误区：relay 模式下手机会话能建立，但 yamabiko 发的是裸 IP 包，upstream（如 WireGuard）
> 不认识它们，结果就是“代理能连、外网全部超时、`bytes_down` 一直是 0”。给 Kodama 用请选 `exit` 模式。

## 常用安装参数

```
--mode exit|relay      默认 exit
--listen ADDR          默认 :15300
--tun-addr CIDR        exit 模式，默认 10.9.0.1/24（客户端默认 10.9.0.2/24）
--upstream HOST:PORT   relay 模式必填
--bin PATH             指定 tsubasa 可执行文件（默认从 PATH 找）
--password SECRET      共享密码（也可用 $TSUBASA_PASSWORD，或交互输入；已存在则沿用）
--obfs / --no-obfs     默认 --obfs（服务端开了 obfs，客户端必须 [obfs] enabled = true）
--streams / --no-streams  exit 模式，默认 --streams（TCP 走流模式，丢包时更快）
--fec / --no-fec       默认 --fec
--workers N            relay 模式，默认 2
```

## 多客户端

- `tsubasa-tun -mode server` 默认就能同时服务多个客户端（最多 64 个），每个设备用不同的 `tun-addr`（如 `10.9.0.2/24`、`10.9.0.3/24`）。
- 默认客户端之间互相隔离；需要互访（远程桌面、文件共享）时，在 `TSUBASA_FLAGS` 里加 `-client-to-client` 后 `restart`。

## 排查

```sh
sudo ./scripts/server/tsubasa-server.sh status   # 服务状态 + UDP 监听端口
sudo ./scripts/server/tsubasa-server.sh logs     # 实时日志
sudo ss -lunp | grep 15300                       # 端口是否监听
sudo journalctl -u tsubasa-exit --since "10 min ago"
```

客户端侧对照（Kodama）：

- `GET /healthz` 返回 ok、`/nodes` 探测正常、但外网超时且 `bytes_down = 0` → 出口侧没转发，先看服务端日志。
- 握手失败 → 检查密码、`obfs` 是否两端一致（服务端 `-obfs` 时客户端必须 `[obfs] enabled = true`）。
