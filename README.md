# WireGuard-Relay（WireGuard + iptables 多机中转组网一键脚本）

把「国内入口 → IX / CM 中转 → 海外落地」这类多机中转组网，变成**一个菜单、几次回车**的事：

- 🧩 **多台机器一处管理**：在任意一台 VPS（通常是入口机）运行脚本作为「控制端」，其余机器通过 SSH **一键推送部署**；连不上 SSH 的机器也能**导出一行命令手动粘贴**。
- 🔀 **自由组合连接通路**：按顺序输入节点 ID（如 `1 2 3`）即可生成链路，**每一跳单独选择** WireGuard 隧道或 iptables 直转。
- 🛡️ **每台机器单独决定是否部署 WireGuard**：不支持 WireGuard 的 OpenVZ/LXC 机器可以只做 iptables 转发；**没有公网入口的 IX/NAT 机器**会自动用 WireGuard 主动连出去，照样能当中转。
- 📱 **自动生成 Surge 配置**：落地机可提供 **WireGuard（Surge 原生）** 和/或 **Shadowsocks 2022**，脚本直接输出完整 Surge 配置文件 / 片段、标准 WireGuard 配置与二维码、`ss://` 链接。
- 📊 **可视化状态面板**：实时查看每台机器在线状态、负载、WireGuard 握手、每一跳延迟、每条链路的累计流量和实时速率、每个客户端的连接状态。
- 🔁 **稳定可靠**：规则开机自动恢复；每 2 分钟健康检查，目标为域名（DDNS）时自动更新；规则被其他程序清空会自动补回；配置变更 WireGuard 尽量热更新，不中断现有连接。

---

## 快速开始

在**入口机**（或任意一台你打算用来管理全部机器的 Linux VPS）上以 root 执行：

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/forbluehourlight/WireGuard-Relay/main/wgr.sh)
```

> 国内机器访问 GitHub 慢时，可加速前缀：
> ```bash
> export WGR_GH_PROXY=https://ghfast.top/
> bash <(curl -fsSL ${WGR_GH_PROXY}https://raw.githubusercontent.com/forbluehourlight/WireGuard-Relay/main/wgr.sh)
> ```

首次运行选择 **「1) 控制端」**，脚本会进入**新手向导**，3 步完成组网：

1. **添加机器**：名称、管理方式（本机 / SSH / 手动）、公网入站地址（没有就填 `0`）、是否部署 WireGuard、是否作为落地机（WireGuard / SS2022 / 两者）。
2. **规划链路**：按顺序输入节点 ID，例如 `1 2 3`，并为每一跳选择 WireGuard 隧道或 iptables 直转。
3. **一键部署**：自动 SSH 到每台机器安装依赖、写入 WireGuard 配置、iptables 规则、落地服务，最后直接打印 Surge 配置。

安装完成后，以后在控制端输入 **`wgr`** 即可打开菜单。

```text
  1) 新手向导（一步步完成组网）
  2) 节点管理（添加/编辑机器，选择是否部署 WireGuard）
  3) 链路管理（选择机器连接通路）
  4) 部署 / 同步到服务器
  5) Surge 配置 / 客户端导出
  6) 实时状态面板（流量 · 握手 · 延迟）
  7) 拓扑总览
  8) 普通端口转发（单机 iptables 转发 / DDNS）
  9) 工具箱（BBR · 诊断 · 卸载 · 备份 · 更新）
```

---

## 工作原理

```mermaid
flowchart LR
    S["Surge<br/>(iOS / macOS)"] -->|"WireGuard 或 SS2022<br/>连接 入口IP:30001"| A["入口机 cn<br/>iptables DNAT"]
    A ==>|"WireGuard 骨干隧道<br/>10.66.0.0/24"| B["中转机 ix<br/>(可无公网入口)<br/>iptables DNAT"]
    B -->|"iptables 直转<br/>(IX / 专线内网)"| C["落地机 jp<br/>WireGuard / SS2022 服务"]
    C --> I(("互联网"))
```

- **客户端协议**由落地机提供：Surge 与落地机之间是端到端的 WireGuard 或 Shadowsocks 2022 加密，**中间的入口/中转机只做四层转发，看不到明文**。
- **每一跳**两种方式任选：

  | 方式 | 适用场景 | 说明 |
  |---|---|---|
  | `══WG══►` WireGuard 隧道 | 跨境公网段、下一跳**没有公网入口**、需要加密的段 | 两端都需部署 WireGuard；无公网入口的一端会**主动连出**（PersistentKeepalive），因此 IX / NAT 内网机也能做中转 |
  | `──直转──►` iptables 直转 | IX / CM / 专线内网段、不支持 WireGuard 的 OpenVZ/LXC 机器 | 纯内核 DNAT + MASQUERADE，零额外开销；要求下一跳有可达地址 |

- 链路端口：入口与中转机都使用同一个链路端口（默认从 `30001` 递增），最后一跳转发到落地服务端口。
- 机器之间的 WireGuard 骨干网使用 `10.66.0.<节点ID>`，接口名 `wgr0`；落地机给客户端用的 WireGuard 接口是 `wgc0`，网段 `10.77.<落地ID>.0/24`。

### 常见拓扑示例

```text
# ① 国内 VPS → IX 机（无公网入口）→ 落地机
Surge ─► cn ══WG══► ix ──直转──► jp ⇒ 🌐

# ② 带国内入口的 CM 机直接到海外落地（单跳）
Surge ─► cm ══WG══► us ⇒ 🌐            （或 ──直转──►，取决于是否部署 WG）

# ③ 落地机直连（不中转）
Surge ─► jp ⇒ 🌐

# ④ 多条链路共用机器：同一入口出多个国家
Surge ─► cn ══WG══► ix ──直转──► jp ⇒ 🌐
Surge ─► cn ══WG══► ix ──直转──► sg ⇒ 🌐
```

---

## 节点的三种管理方式

| 方式 | 说明 |
|---|---|
| **本机** | 控制端所在的机器本身（例如入口机），直接本地部署 |
| **SSH（推荐）** | 控制端通过 SSH 推送脚本与配置。向导会自动帮你生成密钥并 `ssh-copy-id`（只需输入一次密码）。IX/NAT 机通常有 SSH 端口映射，填映射后的地址和端口即可 |
| **手动** | 控制端无法 SSH 到这台机器时使用。「部署 / 同步 → 导出手动部署命令」会生成一行命令，到该机器以 root 粘贴执行即可 |

> 「公网入站地址」与「SSH 地址」是两回事：IX 机可能只能通过 NAT 端口 SSH，但没有可供其他机器连接的公网入口——这时 SSH 照填，公网入站地址填 `0`。

---

## Surge 使用

部署完成后，在「5) Surge 配置」可以：

1. **显示完整 Surge 配置文件**（`/etc/wgrelay/ctl/output/surge.conf`），新建配置直接粘贴即可用；
2. **只显示某条链路的片段**，粘贴到你现有配置的 `[Proxy]` 与文件末尾。

WireGuard 落地生成的片段示例：

```ini
[Proxy]
JP-IX-WG = wireguard, section-name = wgr-cn-ix-jp-surge

[WireGuard wgr-cn-ix-jp-surge]
private-key = <自动生成>
self-ip = 10.77.3.2
dns-server = 1.1.1.1, 8.8.8.8
mtu = 1280
peer = (public-key = <落地公钥>, allowed-ips = "0.0.0.0/0", endpoint = <入口IP>:30001, keepalive = 25, preshared-key = <自动生成>)
```

Shadowsocks 2022 落地生成的片段示例：

```ini
[Proxy]
🇯🇵 日本 SS = ss, <入口IP>, 30002, encrypt-method=2022-blake3-aes-128-gcm, password=<自动生成>, udp-relay=true
```

> [!TIP]
> 同一份 WireGuard 配置**不能在多台设备上同时使用**（会互相顶掉）。iPhone 和 Mac 请在「链路管理 → 添加客户端」各建一个，脚本会生成各自的配置。SS2022 链路多设备可共用。

---

## 状态面板

主菜单 `6` 或命令 `wgr status`，每 5 秒刷新：

```text
╔══════════════════ WireGuard-Relay 状态面板 ══════════════════╗
  2026-12-01 18:00:33   节点 4 · 链路 4

▌节点
  名称        状态      负载   内存  运行      组件
  cn          ● 在线    0.00   12%   10分      骨干WG✓ 转发✓
  ix          ● 在线    0.00   12%   10分      骨干WG✓ 转发✓
  jp          ● 在线    0.00   12%   10分      骨干WG✓ 落地WG✓ SS✓ 转发✓
  sg          ● 手动    手动节点无法远程采集，以下由相邻节点视角判断

▌WireGuard 骨干隧道
  cn ⇄ ix             ✓ 已连接    握手 51秒前     ↑ 1.21 GB      ↓ 15.30 GB     延迟 6ms
  ix ⇄ jp             ✓ 已连接    握手 23秒前     ↑ 230.10 MB    ↓ 2.05 GB      延迟 38ms

▌链路
  JP-IX-WG  [WireGuard]  1.2.3.4:30001
     Surge ─► cn ══WG 6ms ══► ix ──直转 38ms ──► jp ⇒ 🌐
     累计 ↑ 1.20 GB  ↓ 15.30 GB    实时 ↑ 1.2 Mbps  ↓ 48.6 Mbps
     客户端：● surge(握手15秒前)  ● mac(握手1分前)
  🇯🇵 日本 SS  [SS2022]  1.2.3.4:30002
     Surge ─► cn ══WG 6ms ══► ix ══WG 38ms ══► jp ⇒ 🌐
     累计 ↑ 35.20 MB  ↓ 410.07 MB    实时 ↑ 0 bps  ↓ 0 bps
     落地 SS2022：运行中
  SG-Direct  [SS2022]  1.2.3.4:30003
     Surge ─► cn ──直转 52ms ──► sg ⇒ 🌐

▌普通端口转发
  cn:40001         ─► 5.6.7.8:8080             ↑ 401 B       ↓ 434 B        ↑ 0 bps  ↓ 0 bps
```

- **节点**：在线/离线、负载、内存、运行时间，以及骨干 WG / 落地 WG / SS / 转发规则是否正常。
- **骨干隧道**：每段 WireGuard 的握手时间、双向流量、延迟。
- **链路**：每一跳的延迟（WG 段断开会标红），链路累计流量与实时速率，每个 WireGuard 客户端的在线状态。

---

## 普通端口转发

菜单 `8` 提供经典的单机 iptables 端口转发（与链路互不干扰）：在任意节点上把 `本机端口` 转发到 `任意 IP/域名:端口`，支持 TCP/UDP，目标是域名时自动跟随 DDNS 变化。

---

## 命令行

```text
wgr                 打开交互菜单
wgr status          实时状态面板（wgr status --once 只输出一次）
wgr deploy [节点]   同步配置到全部 / 指定节点
wgr surge           输出完整 Surge 配置
wgr topo            拓扑总览
wgr export <节点>   导出手动部署命令
wgr bbr             为全部节点开启 BBR
wgr update          更新脚本
wgr uninstall       卸载本机（含控制端数据）
```

---

## 系统要求与注意事项

- **系统**：使用 systemd 的 Linux（Debian 10+ / Ubuntu 18.04+ / CentOS 8+ / Rocky / Alma / Fedora / Arch），root 权限，bash ≥ 4。
- **WireGuard**：内核 ≥ 5.6 自带；老内核或 OpenVZ/LXC 会尝试使用 `wireguard-go`，仍不行时请把该节点设为「不部署 WireGuard」并使用 iptables 直转。
- **IPv4**：转发与隧道目前基于 IPv4；公网入站地址请填 IPv4 或解析到 IPv4 的域名。
- **云安全组**：部署结束时脚本会列出每台机器需要放行的入站端口（WireGuard UDP、链路端口、SS 端口），请在云厂商控制台放行。
- **防火墙**：脚本把规则插入在 ufw/iptables 规则之前，一般无需额外放行；若启用了 firewalld 且出现不通，可 `systemctl disable --now firewalld`。
- **跨境公网**：如果某一跳跨境走的是普通公网，裸 UDP 的 WireGuard 可能被 QoS，此时推荐落地使用 **Shadowsocks 2022**。
- **安全**：所有私钥由控制端生成并保存在 `/etc/wgrelay/ctl`（权限 600），请妥善保管；「工具箱 → 备份」可导出用于迁移控制端。

## 文件位置

| 路径 | 说明 |
|---|---|
| `/usr/local/bin/wgr` | 脚本本体 |
| `/etc/wgrelay/ctl/` | 控制端拓扑：节点、链路、客户端、密钥、生成的 Surge 配置（`output/`） |
| `/etc/wgrelay/node/` | 节点端：控制端下发的配置包 |
| `/etc/wireguard/wgr0.conf` | 机器间 WireGuard 骨干隧道 |
| `/etc/wireguard/wgc0.conf` | 落地机客户端 WireGuard |
| `wgrelay.service` / `wgrelay-check.timer` | iptables 规则开机恢复 / 每 2 分钟健康检查 |
| `wgr-ss.service` | Shadowsocks 2022 落地（shadowsocks-rust） |

iptables 规则全部位于独立的自定义链 `WGR_PRE / WGR_POST / WGR_FWD / WGR_IN / WGR_MSS` 中，不影响你已有的规则，卸载时完整清除。

## 致谢

- [WireGuard](https://www.wireguard.com/)
- [shadowsocks-rust](https://github.com/shadowsocks/shadowsocks-rust)
- 思路参考了 [arloor/iptablesUtils](https://github.com/arloor/iptablesUtils) 等经典 iptables 转发脚本

## License

MIT
