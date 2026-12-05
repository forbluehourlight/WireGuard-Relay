# WireGuard-Relay（WireGuard + iptables 多机中转组网一键脚本）

把「国内入口 → IX / CM 中转 → 海外落地」这类多机中转组网，变成**一个菜单、几次回车**的事：

- 🧩 **多台机器一处管理**：在任意一台 VPS（通常是入口机）运行脚本作为「控制端」，其余机器通过 SSH **一键推送部署**；连不上 SSH 的机器也能**导出一行命令手动粘贴**。
- 🔀 **自由组合连接通路**：按顺序输入节点 ID（如 `1 2 3`）即可生成链路，**每一跳单独选择** WireGuard-TCP 伪装隧道（FakeTCP）、WireGuard UDP 隧道或 iptables 直转。
- 🎭 **WireGuard-TCP 伪装协议（FakeTCP / Phantun，v1.5）**：把 WireGuard 的 UDP 流量伪装成标准 TCP 流量（完整三次握手、无状态 FakeTCP，**彻底规避 TCP-over-TCP 熔断**），支持作为**机器间组网骨干隧道（`══WG·TCP══►`）**与**落地机接入协议（`WG-TCP`）**，轻松穿透运营商针对 UDP 的封锁与 QoS 限速。
- 🛡️ **每台机器单独决定是否部署 WireGuard**：不支持 WireGuard 的 OpenVZ/LXC 机器可以只做 iptables 转发；**没有公网入口的 IX/NAT 机器**会自动用 WireGuard / WG-TCP 主动连出去，照样能当中转。
- 📱 **自动生成 Surge 配置与分享链接**：落地机可提供 **WireGuard（Surge 原生）**、**WireGuard-TCP 伪装落地（FakeTCP，v1.5）**、**Shadowsocks 2022** 与 **Snell（v4 / v5 / v6，v1.3）**（支持任意组合），脚本直接输出 `wireguard://`、`ss://` 与 Snell 原生导入行（含二维码与 Base64 订阅）、Surge 节点片段、完整 Surge 配置文件、标准 WireGuard `.conf` 配置以及 `phantun_client` 客户端接入指南。
- 🖥️ **Web 可视化控制面板（v1.6）**：运行在控制端 VPS 上的浏览器控制台（支持浅色 / 深色双主题，完整适配桌面端浏览器与 iOS Safari），零外部依赖（纯 Python 3 标准库 + 离线前端 + 本地 SVG 二维码），提供全网/单链路实时流量波形图、可缩放/双指捏合交互拓扑画布、节点/链路/转发/客户端全功能可视化编排、在线实测诊断与 BBR 调优；后端强制仅监听 `127.0.0.1`，内置 5 步式域名反向代理配置向导（支持一键 Caddy 自动 HTTPS、本机 Nginx 或宝塔/1Panel/Cloudflare Tunnel），无论直连还是挂代理均可安全访问。
- 📊 **终端状态面板**：实时查看每台机器在线状态、负载、WireGuard / WG-TCP 握手、每一跳延迟、每条链路的累计流量和实时速率、每个客户端的连接状态。
- 🔌 **无需 SSH 也能集中控制（v1.1 / v1.2）**：被控端只需执行**一次**控制端给出的接入命令，之后控制端的所有修改 30 秒内自动同步，状态实时回传；脚本、配置、shadowsocks-rust / snell-server / Phantun 全部由控制端提供，**被控端完全不需要访问 GitHub**。
- 🌉 **专为无公网 IP 的 IX 机器深度优化（v1.2）**：即使 IX 机只能从前置机（如腾讯云 BGP）SSH 登录、且连控制端也无法直连，也支持**经前置机内网中转接入控制端**、**SSH 跳板机（ProxyJump）**、**前置机一键离线 SSH 推送**以及 **IX 内网直转 / 内网 WireGuard**。
- 🩺 **链路实测 + 故障诊断（v1.1）**：从控制端模拟 Surge 真实走完整条链路，失败时自动定位到「哪台机器、哪个端口、哪个方向」没放行。
- 🚀 **BBR 智能调优与上下行实测优选（v1.4）**：独立主菜单分支，自动探测内核/BBR 版本（v1/v2/v3）、内存与 CPU，按实测 RTT 与带宽动态计算内存安全 BDP 缓冲区，内置零依赖双向测速对比 `fq` / `fq_codel` / `cake` 与窗口方案并自动应用最优组合，支持实时刷新主网卡队列、被控端同步与一键回滚。
- 🔁 **稳定可靠**：规则开机自动恢复；每 2 分钟健康检查，目标为域名（DDNS）时自动更新；规则被其他程序清空会自动补回；配置变更 WireGuard 尽量热更新，不中断现有连接。

---

## 快速开始

在**入口机**（或任意一台你打算用来管理全部机器的 Linux VPS）上以 root 执行：

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/forbluehourlight/WireGuard-Relay/main/wgr.sh)
```

> 机器无法访问 GitHub？见下方 [「无法访问 GitHub 时的部署方式」](#无法访问-github-时的部署方式)。

首次运行选择 **「1) 控制端」**，脚本会进入**新手向导**，3 步完成组网：

1. **添加机器**：名称、管理方式（本机 / SSH / 被控端 / 手动）、公网入站地址（没有就填 `0`）、是否部署 WireGuard、是否作为落地机（WireGuard / SS2022 / Snell v4·v5·v6 / 任意组合）。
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
  7) 链路实测 + 故障诊断（连不上时用这个）
  8) 云防火墙放行清单（每台机器要开哪些端口）
  9) 拓扑总览
  10) 普通端口转发（单机 iptables 转发 / DDNS）
  11) BBR 智能调优（内核/BDP 诊断 · 上下行实测优选 · 回滚）
  12) Web 可视化控制面板（浏览器实时流量图 · 拓扑 · 全功能管理）
  13) 工具箱（接入服务 · 无 GitHub 部署 · 卸载 · 更新）
```

---

## 无法访问 GitHub 时的部署方式

**① 控制端（第一台机器）**——以下任选一条能用的：

```bash
# jsDelivr CDN（国内通常可直接访问）
bash <(curl -fsSL https://fastly.jsdelivr.net/gh/forbluehourlight/WireGuard-Relay@main/wgr.sh)
bash <(curl -fsSL https://gcore.jsdelivr.net/gh/forbluehourlight/WireGuard-Relay@main/wgr.sh)

# GitHub 加速镜像
bash <(curl -fsSL https://ghfast.top/https://raw.githubusercontent.com/forbluehourlight/WireGuard-Relay/main/wgr.sh)
bash <(curl -fsSL https://gh-proxy.com/https://raw.githubusercontent.com/forbluehourlight/WireGuard-Relay/main/wgr.sh)

# 都不行：在电脑上下载 wgr.sh，用 SFTP 上传到 /root 后执行
bash /root/wgr.sh
```

> 建议把控制端放在能访问 GitHub 的机器上（如香港/海外 VPS），国内机器作为被控端接入即可。

**② 其他机器：被控端接入（推荐）**——生成的命令**只访问控制端**，脚本、配置、shadowsocks-rust 均由控制端提供，被控端不需要访问 GitHub：

```bash
curl -fsSL http://<控制端IP>:37820/w -o /tmp/wgr.sh && echo "<sha256>  /tmp/wgr.sh" | sha256sum -c --quiet \
  && install -m 755 /tmp/wgr.sh /usr/local/bin/wgr && /usr/local/bin/wgr join http://<控制端IP>:37820 <接入密钥>
```

（这条命令由控制端自动生成，复制粘贴即可，见下一节。）

**③ 完全手动节点**：导出的命令会依次尝试 控制端 → GitHub → jsDelivr → 镜像 自动下载脚本；全部失败时，先 SFTP 上传 `wgr.sh` 为 `/usr/local/bin/wgr`（`chmod +x`），再执行导出的短命令 `/usr/local/bin/wgr _import <配置包>`。

**④ 自定义加速前缀**（对脚本和 shadowsocks-rust 下载都生效）：`export WGR_GH_PROXY=https://你的加速域名/` 后再运行 `wgr`。

脚本内置了以上所有回退逻辑，菜单「工具箱 → 机器无法访问 GitHub 时的部署方法」也可随时查看。

---

## 无需 SSH：被控端接入

不想（或不能）把 SSH 密码/密钥交给控制端？在「节点管理 → 添加节点」中选择：

```text
3) 远程机器，无需 SSH：在该机执行一条接入命令，之后自动同步、可看实时状态（推荐）
```

```mermaid
sequenceDiagram
    participant C as 控制端（如 HK）
    participant N as 被控端（如国内入口 / IX）
    Note over C: 首次添加被控端时自动开启接入服务（TCP 37820）
    C->>C: 为节点生成独立密钥，加密发布配置包
    N->>C: 执行一次接入命令（下载脚本 + 校验 sha256 + join）
    loop 每 30 秒
        N->>C: 拉取加密配置包（有变化才应用）
        N->>C: 上报加密状态（握手 / 流量 / 延迟 / 应用结果）
    end
    Note over C: 修改链路后点「同步」，被控端 30 秒内自动应用，控制端实时看到结果
```

- 被控端**只需能主动访问控制端的一个 TCP 端口**（默认 `37820`，记得在控制端云防火墙放行），被控端自身不需要开放 SSH，也不需要公网入口。
- 配置包用每台机器独立的密钥 AES-256 加密 + 完整性校验，即使走 HTTP 也不会泄露私钥。
- 控制端脚本升级后，被控端会**自动从控制端更新脚本**（sha256 校验），不访问 GitHub。
- 删除被控端节点时可选择「同时清理」，控制端会下发卸载指令，被控端自动卸载。
- 已有的「手动」节点可在「编辑节点 → 管理方式」中一键切换为被控端。
- 被控端本机可运行 `wgr` 打开节点菜单：自检、立即同步（`wgr sync`）、查看状态。

---

## 无公网 IP 的 IX 机器如何接入与远控（v1.2）

绝大多数国内 IX 机器（深港 IX / 沪港 IX / 广港 IX 等）没有公网 IP，只能在前置机（如腾讯云 BGP）上通过内网/IX IP SSH 登录，也往往无法直连控制端或 GitHub。v1.2 为此提供了完整方案：

### 方案 1（推荐，无需 SSH）：经前置机内网中转接入控制端

当控制端在海外（如 `hk`）、`cn` 是前置机、`ix` 只能连通 `cn` 的内网/IX IP 时：

```mermaid
flowchart LR
    IX["IX 机器<br/>(无公网 IP, IX: 10.20.0.20)"] -->|"① 仅访问前置机内网<br/>http://10.20.0.10:37820"| CN["前置机 cn<br/>(腾讯云 BGP)<br/>自动 iptables 中转 37820"]
    CN -->|"② 转发加密流量"| HK["控制端 hk<br/>(TCP 37820)<br/>AES-256 端到端加密"]
```

1. 先把前置机 `cn` 加入控制端并接入（`cn` 会自动向控制端上报它的所有本机/内网 IP）。
2. 添加（或编辑）`ix` 节点 → 选择 **`被控端接入`** → 选择 **`2) 通过已有前置机中转接入`** → 选 `cn`，脚本会自动提示 `cn` 的内网/IX IP（如 `10.20.0.10`）。
3. 填写 `ix` 公网入口为 `0`，**内网/IX 地址**填写你从 `cn` SSH 登录 `ix` 时用的 IP（如 `10.20.0.20`）。
4. 控制端会**自动先给 `cn` 下发中转规则**（把 `cn` 的 `TCP 37820` 转发到控制端），然后生成 `ix` 的一行接入命令（只访问 `http://10.20.0.10:37820`）。
5. 你只需在前置机 `cn` 里 `ssh root@10.20.0.20` 登录 `ix`，粘贴执行那**一行命令**一次，此后：
   - `ix` 全程无需公网 IP、无需 GitHub、无需直连 `hk:37820`、无需配置 SSH 密钥；
   - `hk` 上修改任何链路后，`ix` 30 秒内自动同步并在状态面板实时显示在线、握手、延迟与流量；
   - `cn → ix` 这一跳可直接选 **`──IX直转──►`**（纯内网 iptables 转发，零加密开销），也可走 **内网 WireGuard**（脚本自动让两端通过内网/IX IP 互相握手，不绕公网）。

### 方案 2（最简）：控制端直接放在前置机上

把 `wgr` 直接装在前置机（如腾讯云 BGP）作为控制端：此时前置机本身就能直连 `ix` 的内网/IX IP，既可以用 SSH 直管 `ix`，也可以让 `ix` 通过前置机内网 IP 接入控制端（添加 `ix` 时选中转接入 → 选本机 → 填本机内网 IP）。

### 方案 3：SSH 跳板机 / 前置机一键离线推送

- **SSH 跳板机（`ProxyJump`）**：当控制端在 `hk` 且通过 SSH 管理 `cn` 时，添加 `ix` 选 SSH 管理并开启「通过已有 SSH 节点作为跳板机」→ 选 `cn`，填写 `ix` 内网 IP 即可全自动跳板部署与采集状态。
- **前置机一键离线 SSH 推送**：即使 `ix` 完全无法访问任何 HTTP 端口（连 `cn:37820` 也不能连），在「完全手动」模式下脚本会额外生成一行前置机推送命令，直接在 `cn` 上执行即可通过 SSH 把 `cn` 本机的 `wgr` 和配置包直接推给 `ix`：
  ```bash
  ssh root@<ix内网IP> 'cat > /usr/local/bin/wgr && chmod +x /usr/local/bin/wgr && /usr/local/bin/wgr _import <配置包>' < /usr/local/bin/wgr
  ```

---

## 连不上？链路实测 + 自检 + 放行清单

### 1. 链路实测（控制端菜单 7 / `wgr test`）

控制端会建立一个临时的 WireGuard 客户端（或 TCP 连接），**像 Surge 一样连接入口公网地址**，真实走完整条链路，并测试经落地访问外网：

```text
▶ HK-IX-WG  [WireGuard]
     Surge ─► cn ══WG══► ix ══WG══► hk ⇒ 🌐
     测试方式：模拟 Surge 连接 193.112.x.x:30001
[✗] WireGuard 连接失败：握手超时
  可能的原因 / 解决办法：
   1. cn ⇄ ix 的 WireGuard 隧道没有握手：请在云防火墙确认 cn 放行 UDP 51820（ix 主动连接它）
```

失败时会自动收集链路上每台机器的状态，指出：哪段隧道没握手、该由哪台机器放行哪个 UDP 端口、入口是否根本没收到流量、内核转发是否被关闭、落地服务是否运行等。

### 2. 云防火墙放行清单（菜单 8 / `wgr ports`）

按实际拓扑**精确计算**每台机器必须放行的入站端口（无公网入口的机器只主动连出，无需放行）：

```text
  ▸ hk (178.219.x.x)
     UDP      51820  WireGuard骨干（供 cn ix 连入）
     TCP      37820  控制端接入服务（被控端拉取配置）
  ▸ cn (193.112.x.x)
     UDP      51820  WireGuard骨干（供 hk ix 连入）
     UDP      30001  链路「HK-IX-WG」入口（Surge 连入）
  ▸ ix (无公网入口)
     无需放行任何入站端口
```

> [!WARNING]
> 请逐位核对端口号——**`UDP 51820` 写成 `51280`** 是最常见的错误：此时没有公网入口的 IX 机无法连上入口机，整条链路都不通。

### 3. 本机自检（任意节点 `wgr check`）

被控端或手动节点上直接运行，检查：内核转发、iptables 规则、WireGuard 接口与监听端口、与每个相邻节点的握手（并提示该放行哪台机器的哪个端口）、下一跳连通性、落地服务、firewalld、能否访问控制端。


---

## 工作原理

```mermaid
flowchart LR
    S["Surge<br/>(iOS / macOS)"] -->|"WG / SS2022 / Snell<br/>连接 入口IP:30001"| A["入口机 cn<br/>iptables DNAT"]
    A ==>|"WireGuard 骨干隧道<br/>10.66.0.0/24"| B["中转机 ix<br/>(可无公网入口)<br/>iptables DNAT"]
    B -->|"iptables 直转<br/>(IX / 专线内网)"| C["落地机 jp<br/>WG / SS2022 / Snell 服务"]
    C --> I(("互联网"))
```

- **客户端协议**由落地机提供：Surge 与落地机之间是端到端的 WireGuard、Shadowsocks 2022 或 Snell（v4/v5/v6）加密，**中间的入口/中转机只做四层转发，看不到明文**。
- **每一跳**四种方式按需选择：

  | 方式 | 适用场景 | 说明 |
  |---|---|---|
  | `══WG·TCP══►` WG-TCP 伪装隧道（FakeTCP） | 跨境公网段、运营商对 UDP 限速/丢包/封锁 | 基于 Phantun 无状态 FakeTCP，将 WireGuard UDP 伪装为真实 TCP 流量（含三次握手），无 TCP-over-TCP 熔断；自动选举服务端/客户端，支持无公网入口节点主动连出 |
  | `══WG══►` WireGuard 隧道（UDP） | 无 UDP QoS 线路、下一跳没有可达入口、内网加密 | 两端都需部署 WireGuard；无公网入口的一端会**主动连出**；若两端通过前置机中转关联，自动优先使用内网/IX IP 握手 |
  | `──IX直转──►` iptables 内网/IX 直转 | 前置机（如腾讯云 BGP）直连 IX 机内网 IP | 纯内核 DNAT + MASQUERADE 到目标节点的**内网/IX 地址**，零额外开销，无需部署 WireGuard |
  | `──直转──►` iptables 公网直转 | 专线 / 同机房 / 不支持 WireGuard 的 OpenVZ/LXC 机器 | 纯内核 DNAT + MASQUERADE 到目标节点的公网地址，零额外开销 |

- 链路端口：入口与中转机都使用同一个链路端口（默认从 `30001` 递增），最后一跳转发到落地服务端口。
- 机器之间的 WireGuard 骨干网使用 `10.66.0.<节点ID>`，接口名 `wgr0`；落地机给客户端用的 WireGuard 接口是 `wgc0`，网段 `10.77.<落地ID>.0/24`；WG-TCP (FakeTCP) 服务端与客户端虚拟网卡网段分别为 `10.67.x.x`（`wgp0`/`wgp1`）与 `10.68.<对端ID>.x`（`wgpc<ID>`）。

---

## WireGuard-TCP 伪装协议（FakeTCP / Phantun，v1.5）

国内运营商（尤其是跨网、跨境晚高峰）普遍对长连接 UDP 流量施加严厉的 QoS 限速或直接封锁。如果简单用 WebSocket/SSH 等真实 TCP 隧道封装 WireGuard，又会在丢包时触发 **TCP-over-TCP 熔断（双层拥塞控制与重传雪崩）**。

v1.5 引入基于 **Phantun（Rust 多核异步无状态 FakeTCP）** 的 **WireGuard-TCP 伪装协议**：

- **无 TCP-over-TCP 熔断**：在 TUN 层构造真实 TCP 三次握手（`SYN`/`SYN-ACK`/`ACK`）与递增序列号，让运营商路由器、NAT、防火墙将其识别为普通 TCP 连接；数据面则保持无状态转发，不执行外层重传，完全保留 WireGuard 自身的抗丢包与低延迟特性。
- **开销极低 + 自动适配内核**：额外封装开销仅约 12 字节（对比 `udp2raw` 的 44+ 字节开销更小、多核吞吐高 ~3 倍），脚本自动将 WG-TCP 骨干 MTU 调整至安全值 `1360`，自动启用 `net.netfilter.nf_conntrack_tcp_be_liberal=1`（防止乱序 FakeTCP 包被内核 conntrack 误丢），并自动配置 `WGR_PRE` DNAT / `WGR_POST` MASQUERADE / `WGR_MSS` 绕行与 `firewalld` 信任区。
- **两种使用方式，可独立或叠加使用**：
  1. **机器间骨干组网（`══WG·TCP══►`，Surge / Clash / 小火箭等代理客户端首选）**：
     - 在节点管理中为两端开启「WireGuard-TCP 伪装」（默认 TCP `51822`，也可设为 `443`），新建链路时选择 `WireGuard-TCP 伪装隧道`。
     - 脚本自动反对称选举服务端与客户端（无公网入口的 IX/NAT 机自动作为客户端主动拨号，落地机优先作为服务端），支持 DDNS 变更与断线自动重连。
     - **推荐客户端组合**（入口机仅做内核转发，零代理进程，落地对主动探测静默）：
       - `Surge / Clash / 小火箭 / Loon / QX ─(SS2022 / Snell)─► 国内入口 ══WG·TCP══► 海外落地`（**全程 100% 纯 TCP**，彻底免疫 UDP QoS，全平台原生支持）
       - `Surge ─(WireGuard)─► 国内入口 ══WG·TCP══► 海外落地`（国内短距直连 UDP + 跨境 FakeTCP）
  2. **落地机纯 TCP 接入协议（`WG-TCP` 落地）**：
     - 在落地机开启「WireGuard-TCP 伪装落地」（默认 TCP `51823`），对外仅暴露 TCP 端口（无需公网开放 UDP）。
     - 适用于 **Linux / OpenWrt / 旁路由 / 桌面客户端** 端到端使用：菜单 5 自动导出 `Endpoint = 127.0.0.1:51820` 的 `.conf` 与一键 `phantun_client` 接入指南；`wgr test` 会自动拉起临时 `phantun_client` 完成真·端到端 FakeTCP + WireGuard 握手与外网实测。
     - > [!NOTE]
       > Surge iOS/macOS 内置 WireGuard 仅支持原生 UDP，无法直接作为 FakeTCP 客户端；Surge / Clash / 小火箭等用户请使用上方的 **方式 1（`══WG·TCP══►` 骨干伪装 + SS2022 / Snell 落地）**。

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

## 节点的四种管理方式

| 方式 | 说明 |
|---|---|
| **本机** | 控制端所在的机器本身（例如入口机），直接本地部署 |
| **SSH（推荐）** | 控制端通过 SSH 推送脚本与配置。向导会自动帮你生成密钥并 `ssh-copy-id`（只需输入一次密码）。IX/NAT 机通常有 SSH 端口映射，填映射后的地址和端口即可 |
| **被控端（推荐，无需 SSH）** | 在该机执行一次控制端生成的接入命令，之后自动拉取配置、上报状态，详见上文 |
| **完全手动** | 该机连控制端都访问不了时使用。每次改动后到「部署 / 同步 → 显示部署命令」复制一行命令，到该机器以 root 粘贴执行 |

> 「公网入站地址」与「SSH 地址」是两回事：IX 机可能只能通过 NAT 端口 SSH，但没有可供其他机器连接的公网入口——这时 SSH 照填，公网入站地址填 `0`。

---

## Surge 使用与客户端导出

部署完成后，在「5) Surge 配置 / 客户端导出」可以按需导出：

1. **分享链接 / 节点行（全部链路）**：一次性导出全部有效链路的 `wireguard://`、`ss://` 与 Snell 原生单行配置（同时保存到 `/etc/wgrelay/ctl/output/uris.txt`），可直接复制导入 Surge / Sub-Store / Shadowrocket / Loon 或订阅转换工具；
2. **分享链接 + 二维码（指定链路）**：输出指定链路（及客户端）的 `wireguard://`、`ss://` 或 Snell 节点行与终端二维码，方便手机扫码导入；
3. **Surge 节点片段**（`/etc/wgrelay/ctl/output/surge-nodes.conf`）：导出全部或单条链路的 `[Proxy]` 与 `[WireGuard ...]` 段，直接粘贴到现有 Surge 配置中；
4. **完整 Surge 配置文件**（`/etc/wgrelay/ctl/output/surge.conf`）：新建配置直接粘贴即可用；
5. **标准 WireGuard 配置 + 二维码**（`/etc/wgrelay/ctl/output/<链路>-<客户端>.conf`）：供官方 WireGuard 客户端导入；
6. **Base64 订阅内容**（`/etc/wgrelay/ctl/output/sub.txt`）：对全部导入行做 Base64 编码，方便 Sub-Store 等订阅管理工具直接导入。

`wireguard://` 分享链接示例：

```text
wireguard://<URL编码私钥>@<入口IP>:30001?publickey=<URL编码公钥>&presharedkey=<URL编码预共享密钥>&address=10.77.3.2%2F32&dns=1.1.1.1%2C8.8.8.8&mtu=1280&keepalive=25#JP-IX-WG
```

WireGuard 落地生成的 Surge 片段示例：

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

Snell 落地生成的片段示例（支持 v4 / v5 / v6，v4/v5 可选 `obfs=http`，v6 支持 `mode=default|unshaped|unsafe-raw`，链路参数可开关 `reuse` 与 `tfo`）：

```ini
[Proxy]
# Snell v5（默认推荐，自动放行 TCP+UDP 支持 QUIC Proxy）
🇯🇵 日本 Snell = snell, <入口IP>, 30003, psk=<32位随机PSK>, version=5, reuse=true

# Snell v6（Beta，仅需 TCP；需 Surge iOS 5.20+ / Mac 6.7+）
🇭🇰 香港 Snell6 = snell, <入口IP>, 30004, psk=<32位随机PSK>, version=6, mode=default, reuse=true
```

> [!TIP]
> 同一份 WireGuard 配置**不能在多台设备上同时使用**（会互相顶掉）。iPhone 和 Mac 请在「链路管理 → 添加客户端」各建一个，脚本会生成各自的配置。SS2022 与 Snell 链路多设备可共用。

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

菜单 `10` 提供经典的单机 iptables 端口转发（与链路互不干扰）：在任意节点上把 `本机端口` 转发到 `任意 IP/域名:端口`，支持 TCP/UDP，目标是域名时自动跟随 DDNS 变化。

---

## BBR 智能调优（v1.4）

主菜单 `11` 或命令 `wgr bbr` 进入 **BBR 智能调优** 独立分支，支持所有节点（含被控端自动下发持久化）：

- **全自动智能调试并择优**：自动探测节点内核支持的拥塞算法（`bbr` / `bbr2`，识别 BBRv1/v2/v3）与队列调度（`fq` / `fq_codel` / `cake`），通过内置免依赖双向测速（支持**节点间真实双向测速**或**单机公网测速**）依次对比 `baseline`、`balanced`、`highspeed`、`fq_codel`、`cake` 等方案的**上行 ↑ / 下行 ↓ 速率、RTT 与 TCP 重传**，综合评分自动选出最优方案并持久化（可选一键双向同步到对端节点）。
- **按硬件与 BDP 智能自计算**：根据机器物理内存（防止 512MB/1GB 小内存 VPS OOM）、CPU 核数、链路 RTT 与目标带宽动态计算最佳 `tcp_rmem` / `tcp_wmem` / `rmem_max` / `wmem_max` / `udp_*_min` / `tcp_notsent_lowat` / `tcp_adv_win_scale` / `tcp_slow_start_after_idle=0` / `tcp_mtu_probing=1` / `tcp_fastopen=3`。
- **实时生效无需重启**：除写入 `/etc/sysctl.d/99-zz-wgrelay-bbr.conf` 外，同步调用 `tc qdisc replace` 立即刷新主网卡当前队列并在开机/规则重载时自动保持。
- **自动备份与一键回滚**：首次调优前自动备份原始内核网络参数与网卡队列到 `/etc/wgrelay/bbr.backup`，随时一键恢复原始状态（含被控端远程下发回滚）。

---

## Web 可视化控制面板（v1.6）

主菜单 `12` 或命令行 `wgr web` 可按向导在控制端 VPS 上一键启用浏览器可视化控制面板：

- **三套双色主题 + 桌面端 & iOS 浏览器深度适配**：内置 **云网标准（默认）**、**青岚网点** 与 **松瓷等高** 三套主题（均含独立浅色 / 深色模式，可在「系统与安全」实时切换）；桌面端提供侧栏 + 多列精密数据视图，iOS Safari 自动切换底部悬浮导航栏、底部弹出表单 Sheet、卡片化数据列表、波形图触控划查与拓扑画布单指拖拽 + 双指捏合缩放，并动态联动状态栏主题色。
- **零外部依赖**：后端纯 Python 3 标准库（`web/server.py`），前端无任何外链 CDN（内置 HiDPI Canvas 实时吞吐波形图、交互 SVG 网络拓扑与检查器、纯 JS 离线 SVG 二维码生成器），国内 VPS 与内网环境同样秒开。
- **全功能可视化覆盖**：
  - **实时概览**：全网 / 单链路 1 分钟 / 10 分钟 / 1 小时实时上下行吞吐波形、骨干隧道握手与 RTT、活跃链路监控、节点硬件健康与 BBR 状态。
  - **交互网络拓扑**：自动分层（客户端 → 入口 → IX/中转 → 落地 → 互联网），按协议区分动态流向连线（`WG·TCP` 紫 / `WG` 绿 / `IX` 琥珀 / `直转` 青）与实测 RTT 标签，支持缩放、拖拽与对象检查器。
  - **可视化编排与导出**：节点增删改（SSH / 被控端 / 手动 / 本机 + Snell v4·v5·v6 / SS2022 / WG / WG-TCP）、多跳链路路径构建器（自动校验跳可行性）、WireGuard 多设备客户端管理、普通端口转发、Surge 配置 / 分享链接 / Base64 订阅 / 离线 SVG 二维码与 `phantun_client` 接入指南一键导出。
  - **在线运维与调优**：实时流式部署日志、云防火墙安全组放行清单、全链路实测诊断、BBR 智能调优与实测优选、控制端配置 `.tar.gz` 一键备份。
- **强制域名反向代理与安全架构**：
  - 后端固定仅监听 `127.0.0.1:<端口>`（公网永不暴露后端端口），并强制校验 `Host` 域名头，彻底阻断裸 IP 扫描访问；配合 PBKDF2-SHA256 密码哈希、HttpOnly + SameSite=Strict + Secure HMAC 会话 Cookie、CSRF 校验头与真实源 IP 连续输错自动锁定。
  - 运行 `wgr web setup` 将按 **5 步向导**自动引导您完成域名解析核验与反向代理配置，支持三种方案：
    1. **Caddy 自动 HTTPS（推荐）**：一键安装并生成 `/etc/caddy/wgr-panel.caddy`，全自动签发并续签 Let's Encrypt HTTPS 证书；
    2. **本机 Nginx 反向代理**：自动生成 `/etc/nginx/conf.d/wgr-panel.conf` 并引导 `certbot` 签发证书；
    3. **外部反代 / 宝塔 / 1Panel / Cloudflare Tunnel**：输出可直接复制的配置片段（使用 Cloudflare Tunnel 甚至无需开放 80/443，且无惧代理环境或源站 IP 不可直连）。
  - **本地零侵入体验（演示模式）**：克隆仓库后无需 root 或 VPS，直接运行 `python3 web/server.py --demo` 即可在 `http://127.0.0.1:37830` 体验 4 节点模拟实时流量与全部面板功能（默认密码 `demo`）。

---

## 命令行

```text
wgr                 打开交互菜单
wgr status          实时状态面板（wgr status --once 只输出一次）
wgr deploy [节点]   同步配置到全部 / 指定节点
wgr surge [--nodes|<链路>]  输出完整 Surge 配置 / 节点片段
wgr uri [<链路>|--b64]      输出 wireguard:// · ss:// · Snell 导入行（--b64 输出 Base64）
wgr topo            拓扑总览
wgr export <节点>   导出手动部署命令 / 被控端接入命令
wgr test            链路实测 + 故障诊断（控制端）
wgr ports           云防火墙放行清单（控制端）
wgr check           本机自检（任意节点）
wgr join <地址> <密钥>  被控端接入控制端（无需 SSH）
wgr sync            被控端立即从控制端同步
wgr bbr [命令]          BBR 智能调优：status | auto [节点] | bench [节点A] [节点B|--public] | profile <节点> <方案> | rollback [节点]
wgr web [命令]          Web 可视化控制面板：setup | proxy | start | stop | restart | status | passwd | update
wgr update          更新脚本
wgr uninstall       卸载本机（含控制端数据）
```

---

## 系统要求与注意事项

- **系统**：使用 systemd 的 Linux（Debian 10+ / Ubuntu 18.04+ / CentOS 8+ / Rocky / Alma / Fedora / Arch），root 权限，bash ≥ 4。
- **WireGuard**：内核 ≥ 5.6 自带；老内核或 OpenVZ/LXC 会尝试使用 `wireguard-go`，仍不行时请把该节点设为「不部署 WireGuard」并使用 iptables 直转。
- **IPv4**：转发与隧道目前基于 IPv4；公网入站地址请填 IPv4 或解析到 IPv4 的域名。
- **云安全组**：部署结束时脚本会按拓扑列出每台机器需要放行的入站端口，菜单 8 / `wgr ports` 可随时查看，请在云厂商控制台逐个核对放行。
- **系统防火墙**：规则插入在 ufw/iptables 规则之前；检测到 firewalld 时会自动放行所需端口、信任 WireGuard 接口并开启转发。
- **内核转发**：每次应用规则和每 2 分钟健康检查都会确保 `ip_forward=1`，避免被云镜像自带的 `ip_forward=0` 在重启后覆盖。
- **跨境公网**：如果某一跳跨境走的是普通公网、裸 UDP 的 WireGuard 被运营商 QoS 或封锁，可在节点开启 **WG-TCP 伪装（FakeTCP / Phantun）** 使用 `══WG·TCP══►` 跨境伪装组网，并搭配 **Snell** / **Shadowsocks 2022** / **WG-TCP** 落地。
- **Snell 依赖与版本**：官方 `snell-server` 依赖 `glibc`（Debian/Ubuntu/CentOS/Rocky/Alma/Fedora/Arch 均自带）；v5 会自动在转发与安全组清单中放行 `TCP+UDP`（支持 QUIC Proxy），v4 / v6 仅需放行 `TCP`；v6 官方暂不提供 `armv7l` 构建。
- **安全**：所有私钥由控制端生成并保存在 `/etc/wgrelay/ctl`（权限 600），请妥善保管；「工具箱 → 备份」可导出用于迁移控制端。

## 文件位置

| 路径 | 说明 |
|---|---|
| `/usr/local/bin/wgr` | 脚本本体 |
| `/etc/wgrelay/ctl/` | 控制端拓扑：节点、链路、客户端、密钥、导出文件（`output/surge.conf`、`surge-nodes.conf`、`uris.txt`、`sub.txt` 等） |
| `/etc/wgrelay/node/` | 节点端：控制端下发的配置包 |
| `/etc/wireguard/wgr0.conf` | 机器间 WireGuard 骨干隧道 |
| `/etc/wireguard/wgc0.conf` | 落地机客户端 WireGuard |
| `wgrelay.service` / `wgrelay-check.timer` | iptables 规则开机恢复 / 每 2 分钟健康检查 |
| `wgr-ss.service` | Shadowsocks 2022 落地（shadowsocks-rust） |
| `wgr-snell.service` | Snell 落地（`/usr/local/bin/snell-server-v4\|v5\|v6` + `/etc/wgrelay/snell.conf`） |
| `wgr-pt-*.service` | WireGuard-TCP 伪装服务（Phantun：`/usr/local/bin/phantun_{server,client}`，TUN `wgp0`/`wgp1`/`wgpc*`） |
| `/etc/sysctl.d/99-zz-wgrelay-bbr.conf` | BBR 智能调优持久化配置（原始备份位于 `/etc/wgrelay/bbr.backup`） |
| `wgrelay-server.service` | 控制端接入服务（被控端拉取配置、上报状态） |
| `wgrelay-web.service` / `/etc/wgrelay/ctl/web/` | Web 可视化控制面板服务与资源（配置位于 `ctl/web.env`，反代配置位于 `/etc/caddy/wgr-panel.caddy` 或 `/etc/nginx/conf.d/wgr-panel.conf`） |
| `wgrelay-agent.timer` / `/etc/wgrelay/agent.env` | 被控端：每 30 秒同步一次 / 接入信息 |

iptables 规则全部位于独立的自定义链 `WGR_PRE / WGR_POST / WGR_FWD / WGR_IN / WGR_MSS` 中，不影响你已有的规则，卸载时完整清除。

## 致谢

- [WireGuard](https://www.wireguard.com/)
- [Phantun](https://github.com/dndx/phantun)（无状态 FakeTCP 伪装引擎）
- [Snell (Surge)](https://kb.nssurge.com/surge-knowledge-base/release-notes/snell)
- [shadowsocks-rust](https://github.com/shadowsocks/shadowsocks-rust)
- 思路参考了 [arloor/iptablesUtils](https://github.com/arloor/iptablesUtils) 等经典 iptables 转发脚本

## License

MIT
