#!/usr/bin/env bash
# shellcheck disable=SC1090,SC2034,SC2155,SC2016
#
#  WireGuard-Relay (wgr)
#  WireGuard + iptables 多机中转组网一键脚本 · 自动生成 Surge 配置 · 可视化状态面板
#  https://github.com/forbluehourlight/WireGuard-Relay
#
#  用法:  bash <(curl -fsSL https://raw.githubusercontent.com/forbluehourlight/WireGuard-Relay/main/wgr.sh)
#  安装后直接输入  wgr  即可打开菜单
#
VERSION="1.6.3"
REPO="forbluehourlight/WireGuard-Relay"
RAW_URL="${WGR_RAW_URL:-https://raw.githubusercontent.com/${REPO}/main/wgr.sh}"
GH_PROXY="${WGR_GH_PROXY:-}"          # 可选: GitHub 加速前缀, 例如 https://ghfast.top/
BASE=/etc/wgrelay
CTL=$BASE/ctl                         # 控制端: 拓扑数据库
NODE_DIR=$BASE/node                   # 节点端: 已下发的配置包
BIN=/usr/local/bin/wgr
BB_NET=10.66.0                        # 机器间 WireGuard 骨干网 10.66.0.0/24
CL_NET=10.77                          # 客户端网段 10.77.<落地ID>.0/24
PT_SRV_NET=10.67                      # FakeTCP 服务端 TUN 网段 10.67.{0,1}.{1,2}
PT_CLI_NET=10.68                      # FakeTCP 客户端 TUN 网段 10.68.<对端ID>.{1,2}
PT_LOCAL_BASE=52000                   # FakeTCP 客户端本机 UDP 端口基址 (52000 + 对端ID)
PHANTUN_VER=v0.8.1
SS_FALLBACK_VER=v1.25.0
SNELL_V4_VER=v4.1.1
SNELL_V5_VER=v5.0.1
SNELL_V6_VER=v6.0.0
MARK="# managed-by: wgrelay"
AGENT_ENV=$BASE/agent.env             # 被控端（无需 SSH）接入信息
SRV_PORT_DEFAULT=37820                # 控制端接入服务默认端口（TCP）
WEB_DIR=$CTL/web                      # Web 可视化控制面板前端与服务端文件
WEB_ENV=$CTL/web.env                  # Web 控制面板配置与密码哈希
WEB_PORT_DEFAULT=37830                # Web 控制面板默认监听端口
BBR_CONF=/etc/sysctl.d/99-zz-wgrelay-bbr.conf
BBR_BAK=$BASE/bbr.backup
BBR_BENCH_PORT=37891                  # BBR 节点间测速临时端口（测完自动关闭）

if [ -z "${BASH_VERSION:-}" ]; then echo "请使用 bash 运行此脚本"; exit 1; fi
if [ "${BASH_VERSINFO[0]}" -lt 4 ]; then
  echo "需要 bash >= 4（当前 $BASH_VERSION）。请在 Linux VPS 上以 root 运行。"; exit 1
fi
shopt -s extglob
umask 022
export PATH="$PATH:/usr/local/sbin:/usr/local/bin:/usr/sbin:/sbin"

# ============================================================
#  界面 / 通用工具
# ============================================================
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  RED=$'\033[31m'; GRN=$'\033[32m'; YLW=$'\033[33m'; BLU=$'\033[34m'
  MAG=$'\033[35m'; CYN=$'\033[36m'; BLD=$'\033[1m'; DIM=$'\033[2m'; RST=$'\033[0m'
else
  RED=; GRN=; YLW=; BLU=; MAG=; CYN=; BLD=; DIM=; RST=
fi

ok()    { printf '%s\n' "${GRN}[✓]${RST} $*"; }
info()  { printf '%s\n' "${CYN}[i]${RST} $*"; }
warn()  { printf '%s\n' "${YLW}[!]${RST} $*" >&2; }
err()   { printf '%s\n' "${RED}[✗]${RST} $*" >&2; }
die()   { err "$*"; exit 1; }
hr()    { printf '%s\n' "${DIM}──────────────────────────────────────────────────────────────────${RST}"; }
title() { printf '\n%s\n' "${BLD}${BLU}━━━ $* ━━━${RST}"; }
cls()   { printf '\033[H\033[2J\033[3J'; }
has()   { command -v "$1" >/dev/null 2>&1; }

ask() { # ask 变量名 "提示" "默认值"
  local __v=$1 __p=$2 __d=${3-} __a=
  if [ -n "$__d" ]; then
    read -r -p "${CYN}?${RST} ${__p} ${DIM}[${__d}]${RST}: " __a </dev/tty
  else
    read -r -p "${CYN}?${RST} ${__p}: " __a </dev/tty
  fi
  __a=${__a##+([[:space:]])}; __a=${__a%%+([[:space:]])}
  [ -z "$__a" ] && __a=$__d
  printf -v "$__v" '%s' "$__a"
}
yesno() { # yesno "提示" [y|n]  -> 0=是
  local d=${2:-y} a hint
  [ "$d" = y ] && hint="Y/n" || hint="y/N"
  read -r -p "${CYN}?${RST} $1 ${DIM}[$hint]${RST}: " a </dev/tty
  a=${a:-$d}
  case $a in y|Y|yes|YES|是) return 0 ;; *) return 1 ;; esac
}
pause() { local _; read -r -p "${DIM}按回车键继续...${RST}" _ </dev/tty; }

# 计算显示宽度（兼容中文双宽、制表符号单宽、ANSI 颜色）
_DW=0
dw() {
  local LC_ALL=C s=$1 e=$'\342'
  s=${s//$'\033'\[*([0-9;])m/}
  local b=${#s} na=${s//[ -~]/} k=${s//[^$e]/}
  local n=${#na} kk=${#k}
  _DW=$(( (b - n) + kk + 2 * ((n - 3 * kk) / 3) ))
}
pad() { dw "$1"; printf '%s' "$1"; [ "$_DW" -lt "$2" ] && printf '%*s' $(( $2 - _DW )) ''; }

valid_name() { [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9_-]{0,15}$ ]]; }
valid_port() { [[ $1 =~ ^[0-9]+$ ]] && [ "$1" -ge 1 ] && [ "$1" -le 65535 ]; }
is_ipv4()    { [[ $1 =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; }
resolve4()   { if is_ipv4 "$1"; then echo "$1"; else getent ahostsv4 "$1" 2>/dev/null | awk 'NR==1{print $1}'; fi; }
rand_port()  { echo $(( (RANDOM % 20000) + 20000 )); }

human() {
  awk -v b="${1:-0}" 'BEGIN{split("B KB MB GB TB",u," ");i=1;while(b>=1024&&i<5){b/=1024;i++}
    if(i==1)printf "%d %s",b,u[i]; else printf "%.2f %s",b,u[i]}'
}
human_rate() { # bytes per second
  awk -v b="${1:-0}" 'BEGIN{b*=8;split("bps Kbps Mbps Gbps",u," ");i=1;while(b>=1000&&i<4){b/=1000;i++}
    if(i==1)printf "%d %s",b,u[i]; else printf "%.1f %s",b,u[i]}'
}
fmt_ago() { # fmt_ago 时间戳 当前时间
  local t=${1:-0} now=${2:-$(date +%s)}
  if [ "$t" -le 0 ] 2>/dev/null; then echo "从未"; return; fi
  local d=$(( now - t )); [ $d -lt 0 ] && d=0
  if   [ $d -lt 60 ];    then echo "${d}秒前"
  elif [ $d -lt 3600 ];  then echo "$((d/60))分前"
  elif [ $d -lt 86400 ]; then echo "$((d/3600))时前"
  else echo "$((d/86400))天前"; fi
}
fmt_uptime() {
  local s=${1:-0}
  if [ "$s" -ge 86400 ]; then echo "$((s/86400))天$((s%86400/3600))时"
  elif [ "$s" -ge 3600 ]; then echo "$((s/3600))时$((s%3600/60))分"
  else echo "$((s/60))分"; fi
}
need_root() { [ "$(id -u)" = 0 ] || die "请使用 root 用户运行（可先执行 sudo -i）"; }

# ============================================================
#  下载：GitHub 无法访问时自动切换 控制端 / CDN / 镜像
# ============================================================
script_urls() {
  local p="$REPO/main/wgr.sh" cb; cb=$(date +%s)
  if [ -f "$AGENT_ENV" ]; then ( . "$AGENT_ENV"; [ -n "${AG_URL:-}" ] && echo "$AG_URL/w" ); fi
  [ -n "$GH_PROXY" ] && echo "${GH_PROXY}https://raw.githubusercontent.com/$p?_=$cb"
  echo "${RAW_URL}?_=$cb"
  echo "https://ghfast.top/https://raw.githubusercontent.com/$p?_=$cb"
  echo "https://gh-proxy.com/https://raw.githubusercontent.com/$p?_=$cb"
  echo "https://fastly.jsdelivr.net/gh/$REPO@main/wgr.sh"
  echo "https://gcore.jsdelivr.net/gh/$REPO@main/wgr.sh"
  echo "https://cdn.jsdelivr.net/gh/$REPO@main/wgr.sh"
}
fetch_script() { # fetch_script 输出文件 —— 依次尝试所有来源
  local out=$1 u
  for u in $(script_urls | awk '!x[$0]++'); do
    if curl -fsSL -H "Cache-Control: no-cache" --connect-timeout 8 --max-time 120 "$u" -o "$out.dl" 2>/dev/null \
       && grep -q "WireGuard-Relay" "$out.dl" && bash -n "$out.dl" 2>/dev/null; then
      mv -f "$out.dl" "$out"; FETCHED_FROM=$u; return 0
    fi
  done
  rm -f "$out.dl"; return 1
}
release_urls() { # GitHub Release 下载地址（含镜像）
  [ -n "$GH_PROXY" ] && echo "${GH_PROXY}https://github.com/$1"
  echo "https://github.com/$1"
  echo "https://ghfast.top/https://github.com/$1"
  echo "https://gh-proxy.com/https://github.com/$1"
}

# ============================================================
#  依赖安装
# ============================================================
PM=""
detect_pm() {
  [ -n "$PM" ] && return
  if has apt-get; then PM=apt; elif has dnf; then PM=dnf; elif has yum; then PM=yum
  elif has pacman; then PM=pacman; elif has zypper; then PM=zypper; elif has apk; then PM=apk
  else PM=none; fi
}
pkg_name() {
  case "$PM:$1" in
    apt:ping) echo iputils-ping ;; apt:xz) echo xz-utils ;; apt:ssh) echo openssh-client ;; apt:iproute) echo iproute2 ;;
    dnf:ping|yum:ping|pacman:ping|zypper:ping|apk:ping) echo iputils ;;
    dnf:ssh|yum:ssh|zypper:ssh) echo openssh-clients ;; pacman:ssh) echo openssh ;; apk:ssh) echo openssh-client ;;
    dnf:iproute|yum:iproute) echo iproute ;; *:iproute) echo iproute2 ;;
    *) echo "$1" ;;
  esac
}
APT_UPDATED=0
USE_PKG_PROXY=""
pkg_pick_proxy() { # 无公网的 IX 机器自动检测并启用控制端经 SSH 提供的临时代理
  [ -n "$USE_PKG_PROXY" ] && return 0
  [ -n "${WGR_APT_PROXY:-}" ] || { USE_PKG_PROXY=no; return 0; }
  local ph=${WGR_APT_PROXY#http://}; local h=${ph%:*} p=${ph#*:}
  if ! timeout 2 bash -c "exec 3<>/dev/tcp/$h/$p" 2>/dev/null; then USE_PKG_PROXY=no; return 0; fi
  # 快速检测能否直连公网软件源（2秒），直连不通则立刻走控制端临时代理，避免 apt 卡死
  if timeout 3 bash -c 'exec 3<>/dev/tcp/deb.debian.org/80 || exec 3<>/dev/tcp/archive.ubuntu.com/80 || exec 3<>/dev/tcp/mirrors.tencentyun.com/80' 2>/dev/null; then
    USE_PKG_PROXY=no
  else
    USE_PKG_PROXY=yes
    export http_proxy="$WGR_APT_PROXY" https_proxy="$WGR_APT_PROXY" HTTP_PROXY="$WGR_APT_PROXY" HTTPS_PROXY="$WGR_APT_PROXY"
    info "检测到本机无法直连公网软件源，自动通过控制端临时代理安装依赖..."
  fi
}

pkg_install() {
  detect_pm
  local p list=()
  for p in "$@"; do list+=("$(pkg_name "$p")"); done
  [ ${#list[@]} -eq 0 ] && return 0
  pkg_pick_proxy
  info "安装依赖: ${list[*]}"
  local rc=0
  case $PM in
    apt)
      export DEBIAN_FRONTEND=noninteractive
      local aopts=(-o Acquire::http::Timeout=15 -o Acquire::https::Timeout=15 -o Acquire::Retries=1 -o Acquire::ForceIPv4=true -o DPkg::Lock::Timeout=30)
      [ "$USE_PKG_PROXY" = yes ] && aopts+=(-o "Acquire::http::Proxy=$WGR_APT_PROXY" -o "Acquire::https::Proxy=$WGR_APT_PROXY")
      if [ $APT_UPDATED = 0 ]; then
        if ! timeout 60 apt-get "${aopts[@]}" update -qq >/dev/null 2>&1; then
          # 直连更新失败但有临时代理时，自动改走代理再试一次
          if [ "$USE_PKG_PROXY" = no ] && [ -n "${WGR_APT_PROXY:-}" ]; then
            USE_PKG_PROXY=yes
            export http_proxy="$WGR_APT_PROXY" https_proxy="$WGR_APT_PROXY"
            aopts+=(-o "Acquire::http::Proxy=$WGR_APT_PROXY" -o "Acquire::https::Proxy=$WGR_APT_PROXY")
            info "直连软件源超时，自动切换控制端临时代理重试..."
            timeout 90 apt-get "${aopts[@]}" update -qq >/dev/null 2>&1
          fi
        fi
        APT_UPDATED=1
      fi
      timeout 180 apt-get "${aopts[@]}" install -y -qq --no-install-recommends "${list[@]}" >/dev/null 2>&1 \
        || timeout 180 apt-get "${aopts[@]}" install -y --no-install-recommends "${list[@]}" || rc=1 ;;
    dnf) timeout 180 dnf install -y -q "${list[@]}" >/dev/null 2>&1 || { timeout 120 dnf install -y -q epel-release >/dev/null 2>&1; timeout 180 dnf install -y "${list[@]}"; } || rc=1 ;;
    yum) timeout 180 yum install -y -q "${list[@]}" >/dev/null 2>&1 || { timeout 120 yum install -y -q epel-release >/dev/null 2>&1; timeout 180 yum install -y "${list[@]}"; } || rc=1 ;;
    pacman) timeout 180 pacman -Sy --noconfirm --needed "${list[@]}" || rc=1 ;;
    zypper) timeout 180 zypper -n install "${list[@]}" || rc=1 ;;
    apk) timeout 180 apk add --no-cache "${list[@]}" || rc=1 ;;
    *) warn "未识别的包管理器，请手动安装: ${list[*]}"; return 1 ;;
  esac
  if [ $rc != 0 ]; then
    warn "依赖安装失败或超时（本机可能无法直连软件源）。提示：若本机仅做 IX/SD-WAN 直转，可关闭链路上的 WireGuard 以跳过 wireguard-tools 安装。"
  fi
  return $rc
}
need_cmds() { # need_cmds 命令:包名 ...
  local x miss=()
  for x in "$@"; do has "${x%%:*}" || [[ " ${miss[*]} " == *" ${x#*:} "* ]] || miss+=("${x#*:}"); done
  [ ${#miss[@]} -gt 0 ] && pkg_install "${miss[@]}"
  local bad=0
  for x in "$@"; do has "${x%%:*}" || { err "缺少命令 ${x%%:*}，请手动安装 ${x#*:}"; bad=1; }; done
  return $bad
}

# ============================================================
#  节点端：应用配置（由控制端推送后执行，或手动导入）
# ============================================================
ipt() { iptables -w "$@"; }

wg_kernel_ok() {
  if ip link add dev wgrprobe type wireguard >/dev/null 2>&1; then ip link del dev wgrprobe; return 0; fi
  modprobe wireguard >/dev/null 2>&1
  if ip link add dev wgrprobe type wireguard >/dev/null 2>&1; then ip link del dev wgrprobe; return 0; fi
  return 1
}
ensure_wg() {
  need_cmds wg:wireguard-tools wg-quick:wireguard-tools || return 1
  if ! wg_kernel_ok; then
    has wireguard-go || pkg_install wireguard-go >/dev/null 2>&1
    if has wireguard-go; then
      warn "内核不支持 WireGuard，将使用 wireguard-go 用户态实现（性能较低）"
    else
      err "此机器内核不支持 WireGuard（常见于 OpenVZ/LXC），且无法安装 wireguard-go。"
      err "请在控制端编辑该节点：关闭 WireGuard，链路改用 iptables 直转。"
      return 1
    fi
  fi
}

sysctl_setup() {
  rm -f /etc/sysctl.d/98-wgrelay.conf
  modprobe nf_conntrack 2>/dev/null || true
  # 用 zz 前缀保证排在最后加载，避免被云厂商镜像自带的 ip_forward=0 覆盖
  # nf_conntrack_tcp_be_liberal=1 防止 FakeTCP (WG-TCP) 乱序包被内核 conntrack 丢弃
  cat > /etc/sysctl.d/99-zz-wgrelay.conf <<'EOF'
# managed-by: wgrelay
net.ipv4.ip_forward = 1
net.ipv4.conf.all.rp_filter = 2
net.ipv4.conf.default.rp_filter = 2
net.netfilter.nf_conntrack_tcp_be_liberal = 1
EOF
  sysctl -q -e -p /etc/sysctl.d/99-zz-wgrelay.conf >/dev/null 2>&1
  force_forwarding
}
force_forwarding() {
  [ "$(cat /proc/sys/net/ipv4/ip_forward 2>/dev/null)" = 1 ] && return 0
  sysctl -qw net.ipv4.ip_forward=1 >/dev/null 2>&1 || echo 1 > /proc/sys/net/ipv4/ip_forward 2>/dev/null
}

iface_section() { awk '/^\[Peer\]/{exit} {print}' "$1" 2>/dev/null; }

wg_sync_iface() {
  local ifc=$1 src="$NODE_DIR/$1.conf" dst="/etc/wireguard/$1.conf"
  if [ -f "$src" ]; then
    mkdir -p /etc/wireguard && chmod 700 /etc/wireguard
    local up=0; ip link show "$ifc" >/dev/null 2>&1 && up=1
    if [ $up = 1 ] && cmp -s "$src" "$dst"; then ok "$ifc 配置无变化"; return 0; fi
    local hot=0
    if [ $up = 1 ] && [ -f "$dst" ] && [ "$(iface_section "$src")" = "$(iface_section "$dst")" ]; then hot=1; fi
    install -m 600 "$src" "$dst"
    systemctl enable "wg-quick@$ifc" >/dev/null 2>&1
    if [ $hot = 1 ] && wg syncconf "$ifc" <(wg-quick strip "$ifc") 2>/dev/null; then
      ok "$ifc 已热更新（不中断现有连接）"; return 0
    fi
    if systemctl restart "wg-quick@$ifc"; then
      ok "$ifc 已启动"
    else
      err "$ifc 启动失败："; journalctl -u "wg-quick@$ifc" -n 15 --no-pager 2>/dev/null; return 1
    fi
  else
    if [ -f "$dst" ] && grep -q "$MARK" "$dst"; then
      systemctl disable --now "wg-quick@$ifc" >/dev/null 2>&1
      rm -f "$dst"; info "已移除不再需要的 $ifc"
    fi
  fi
  return 0
}

ss_target() {
  case $(uname -m) in
    x86_64|amd64) echo x86_64-unknown-linux-musl ;;
    aarch64|arm64) echo aarch64-unknown-linux-musl ;;
    armv7l|armv7) echo armv7-unknown-linux-musleabihf ;;
    i?86) echo i686-unknown-linux-musl ;;
    *) return 1 ;;
  esac
}
ss_install_bin() {
  [ -x /usr/local/bin/ssserver ] && return 0
  need_cmds xz:xz tar:tar curl:curl || return 1
  local target ver tmp u got=0
  target=$(ss_target) || { err "不支持的架构: $(uname -m)"; return 1; }
  tmp=$(mktemp -d)
  # 1) 优先从控制端缓存下载（被控端模式，无需访问 GitHub）
  if [ -f "$AGENT_ENV" ]; then
    u=$( . "$AGENT_ENV"; echo "${AG_URL:-}" )
    if [ -n "$u" ] && curl -fsS --connect-timeout 8 --max-time 300 "$u/f/ss-$target.tar.xz" -o "$tmp/ss.tar.xz" 2>/dev/null \
       && xz -t "$tmp/ss.tar.xz" 2>/dev/null; then got=1; info "已从控制端获取 shadowsocks-rust"; fi
  fi
  # 2) GitHub 及镜像
  if [ $got = 0 ]; then
    ver=$(curl -fsSL --max-time 8 https://api.github.com/repos/shadowsocks/shadowsocks-rust/releases/latest 2>/dev/null \
          | grep -m1 '"tag_name"' | cut -d'"' -f4)
    [ -z "$ver" ] && ver=$SS_FALLBACK_VER
    info "下载 shadowsocks-rust $ver ($target)"
    for u in $(release_urls "shadowsocks/shadowsocks-rust/releases/download/${ver}/shadowsocks-${ver}.${target}.tar.xz"); do
      if curl -fsSL --connect-timeout 10 --max-time 300 -o "$tmp/ss.tar.xz" "$u" 2>/dev/null && xz -t "$tmp/ss.tar.xz" 2>/dev/null; then
        got=1; break
      fi
    done
  fi
  if [ $got = 1 ] && tar -xJf "$tmp/ss.tar.xz" -C "$tmp" 2>/dev/null && [ -f "$tmp/ssserver" ]; then
    install -m 755 "$tmp/ssserver" /usr/local/bin/ssserver; rm -rf "$tmp"
    ok "ssserver 安装完成"
  else
    rm -rf "$tmp"
    err "shadowsocks-rust 下载失败（GitHub 及镜像均不可达）。解决办法任选其一："
    err "  ① 把该节点改为「被控端接入」模式，自动从控制端获取；"
    err "  ② 手动上传 ssserver 到 /usr/local/bin/ssserver 后重新执行；"
    err "  ③ export WGR_GH_PROXY=<可用的 GitHub 加速前缀> 后重试。"
    return 1
  fi
}

ss_sync() {
  local unit=/etc/systemd/system/wgr-ss.service
  if [ -f "$NODE_DIR/ss.json" ]; then
    ss_install_bin || return 1
    cat > "$unit.new" <<EOF
$MARK
[Unit]
Description=WireGuard-Relay Shadowsocks-2022 exit
After=network-online.target
Wants=network-online.target

[Service]
ExecStart=/usr/local/bin/ssserver -c $BASE/ss.json
Restart=on-failure
RestartSec=3
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
EOF
    local changed=0
    cmp -s "$unit.new" "$unit" || { mv -f "$unit.new" "$unit"; systemctl daemon-reload; changed=1; }
    rm -f "$unit.new"
    cmp -s "$NODE_DIR/ss.json" "$BASE/ss.json" || { install -m 600 "$NODE_DIR/ss.json" "$BASE/ss.json"; changed=1; }
    systemctl enable wgr-ss >/dev/null 2>&1
    if [ $changed = 1 ] || ! systemctl is-active -q wgr-ss; then
      systemctl restart wgr-ss; sleep 1
    fi
    if systemctl is-active -q wgr-ss; then ok "Shadowsocks-2022 落地服务运行中"
    else err "Shadowsocks 服务启动失败："; journalctl -u wgr-ss -n 15 --no-pager 2>/dev/null; return 1; fi
  elif [ -f "$unit" ]; then
    systemctl disable --now wgr-ss >/dev/null 2>&1
    rm -f "$unit" "$BASE/ss.json"; systemctl daemon-reload
    info "已移除 Shadowsocks 落地服务"
  fi
  return 0
}

snell_arch() {
  case $(uname -m) in
    x86_64|amd64) echo linux-amd64 ;;
    aarch64|arm64) echo linux-aarch64 ;;
    i?86) echo linux-i386 ;;
    armv7l|armv7) echo linux-armv7l ;;
    *) return 1 ;;
  esac
}
snell_full_ver() { # snell_full_ver 4|5|6 -> v4.1.1 | v5.0.1 | v6.0.0
  case ${1:-5} in
    4) echo "$SNELL_V4_VER" ;;
    6) echo "$SNELL_V6_VER" ;;
    *) echo "$SNELL_V5_VER" ;;
  esac
}
snell_zip_ok() {
  [ -s "$1" ] \
    && [ "$(head -c 4 "$1" | od -An -tx1 | tr -d ' \n')" = 504b0304 ] \
    && [ "$(wc -c < "$1" 2>/dev/null || echo 0)" -gt 50000 ]
}
snell_unzip() { # snell_unzip zip文件 目标目录
  if has unzip; then
    unzip -oq "$1" -d "$2" 2>/dev/null
  elif has python3; then
    python3 -c 'import sys,zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])' "$1" "$2" 2>/dev/null
  else
    need_cmds unzip:unzip && unzip -oq "$1" -d "$2" 2>/dev/null
  fi
}
snell_urls() { # snell_urls 完整版本 架构
  local fver=$1 arch=$2
  [ -n "${WGR_SNELL_MIRROR:-}" ] && echo "${WGR_SNELL_MIRROR%/}/snell-server-${fver}-${arch}.zip"
  echo "https://dl.nssurge.com/snell/snell-server-${fver}-${arch}.zip"
}
snell_install_bin() { # snell_install_bin 4|5|6
  local ver=${1:-5} bin="/usr/local/bin/snell-server-v${1:-5}"
  [ -x "$bin" ] && return 0
  need_cmds curl:curl || return 1
  local arch fver tmp u got=0
  arch=$(snell_arch) || { err "Snell 不支持的架构: $(uname -m)"; return 1; }
  if [ "$ver" = 6 ] && [ "$arch" = linux-armv7l ]; then
    err "Snell v6 官方不提供 armv7l 构建，请在控制端将该节点 Snell 版本改为 v5 或 v4"
    return 1
  fi
  fver=$(snell_full_ver "$ver")
  tmp=$(mktemp -d)
  # 1) 优先从控制端缓存下载（被控端模式，无需直连外网）
  if [ -f "$AGENT_ENV" ]; then
    u=$( . "$AGENT_ENV"; echo "${AG_URL:-}" )
    if [ -n "$u" ] && curl -fsS --connect-timeout 8 --max-time 300 "$u/f/snell-v${ver}-${arch}.zip" -o "$tmp/snell.zip" 2>/dev/null \
       && snell_zip_ok "$tmp/snell.zip"; then
      got=1; info "已从控制端获取 snell-server $fver"
    fi
  fi
  # 2) 官方 Surge 下载源（支持 WGR_SNELL_MIRROR 自定义镜像）
  if [ $got = 0 ]; then
    pkg_pick_proxy
    info "下载 snell-server $fver ($arch)"
    for u in $(snell_urls "$fver" "$arch"); do
      if curl -fsSL --connect-timeout 10 --max-time 300 -o "$tmp/snell.zip" "$u" 2>/dev/null && snell_zip_ok "$tmp/snell.zip"; then
        got=1; break
      fi
    done
  fi
  if [ $got = 1 ] && snell_unzip "$tmp/snell.zip" "$tmp" && [ -f "$tmp/snell-server" ]; then
    install -m 755 "$tmp/snell-server" "$bin"; rm -rf "$tmp"
    ok "snell-server $fver 安装完成（$bin）"
  else
    rm -rf "$tmp"
    err "snell-server $fver 下载或解压失败。解决办法任选其一："
    err "  ① 把该节点改为「被控端接入」模式，由控制端缓存分发；"
    err "  ② 手动下载 snell-server-${fver}-${arch}.zip 解压放到 $bin 并 chmod +x；"
    err "  ③ export WGR_SNELL_MIRROR=<镜像前缀> 后重试。"
    return 1
  fi
}

snell_sync() {
  local unit=/etc/systemd/system/wgr-snell.service
  if [ -f "$NODE_DIR/snell.conf" ]; then
    local ver=${SNELL_VER:-5} bin="/usr/local/bin/snell-server-v${SNELL_VER:-5}"
    snell_install_bin "$ver" || return 1
    sysctl -qw net.ipv4.tcp_fastopen=3 >/dev/null 2>&1 || true
    cat > "$unit.new" <<EOF
$MARK
[Unit]
Description=WireGuard-Relay Snell v$ver exit
After=network-online.target
Wants=network-online.target

[Service]
ExecStart=$bin -c $BASE/snell.conf
Restart=on-failure
RestartSec=3
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
EOF
    local changed=0
    cmp -s "$unit.new" "$unit" || { mv -f "$unit.new" "$unit"; systemctl daemon-reload; changed=1; }
    rm -f "$unit.new"
    cmp -s "$NODE_DIR/snell.conf" "$BASE/snell.conf" || { install -m 600 "$NODE_DIR/snell.conf" "$BASE/snell.conf"; changed=1; }
    systemctl enable wgr-snell >/dev/null 2>&1
    if [ $changed = 1 ] || ! systemctl is-active -q wgr-snell; then
      systemctl restart wgr-snell; sleep 1
    fi
    if systemctl is-active -q wgr-snell; then ok "Snell v$ver 落地服务运行中"
    else err "Snell v$ver 服务启动失败（官方二进制依赖 glibc）："; journalctl -u wgr-snell -n 15 --no-pager 2>/dev/null; return 1; fi
  elif [ -f "$unit" ]; then
    systemctl disable --now wgr-snell >/dev/null 2>&1
    rm -f "$unit" "$BASE/snell.conf"; systemctl daemon-reload
    info "已移除 Snell 落地服务"
  fi
  return 0
}

# ---------- WireGuard-TCP 伪装引擎（Phantun 无状态 FakeTCP，防 UDP QoS/封锁） ----------
phantun_target() { ss_target; }
phantun_install_bin() {
  [ -x /usr/local/bin/phantun_server ] && [ -x /usr/local/bin/phantun_client ] && return 0
  need_cmds curl:curl || return 1
  local target tmp u got=0
  target=$(phantun_target) || { err "Phantun 不支持的架构: $(uname -m)"; return 1; }
  tmp=$(mktemp -d)
  # 1) 优先从控制端缓存下载（被控端模式，无需访问 GitHub）
  if [ -f "$AGENT_ENV" ]; then
    u=$( . "$AGENT_ENV"; echo "${AG_URL:-}" )
    if [ -n "$u" ] && curl -fsS --connect-timeout 8 --max-time 300 "$u/f/phantun-$target.zip" -o "$tmp/pt.zip" 2>/dev/null \
       && snell_zip_ok "$tmp/pt.zip"; then
      got=1; info "已从控制端获取 Phantun $PHANTUN_VER"
    fi
  fi
  # 2) GitHub 及镜像
  if [ $got = 0 ]; then
    pkg_pick_proxy
    info "下载 Phantun $PHANTUN_VER ($target)"
    for u in $(release_urls "dndx/phantun/releases/download/${PHANTUN_VER}/phantun_${target}.zip"); do
      if curl -fsSL --connect-timeout 10 --max-time 300 -o "$tmp/pt.zip" "$u" 2>/dev/null && snell_zip_ok "$tmp/pt.zip"; then
        got=1; break
      fi
    done
  fi
  if [ $got = 1 ] && snell_unzip "$tmp/pt.zip" "$tmp" && [ -f "$tmp/phantun_server" ] && [ -f "$tmp/phantun_client" ]; then
    install -m 755 "$tmp/phantun_server" /usr/local/bin/phantun_server
    install -m 755 "$tmp/phantun_client" /usr/local/bin/phantun_client
    rm -rf "$tmp"
    ok "Phantun $PHANTUN_VER（WG-TCP 伪装引擎）安装完成"
  else
    rm -rf "$tmp"
    err "Phantun 下载或解压失败（GitHub 及镜像均不可达）。解决办法任选其一："
    err "  ① 把该节点改为「被控端接入」模式，由控制端缓存分发；"
    err "  ② 手动下载 phantun_${target}.zip 解压放到 /usr/local/bin/phantun_{server,client}；"
    err "  ③ export WGR_GH_PROXY=<可用的 GitHub 加速前缀> 后重试。"
    return 1
  fi
}

phantun_sync() { # 同步本机所有 WireGuard-TCP (FakeTCP) 伪装实例
  local keep=" " reload=0 rc=0 f bn role tun laddr raddr tloc tpeer unit uname cmd
  local -a active_units=() changed_units=()
  if [ -s "$NODE_DIR/phantun.list" ]; then
    if [ ! -c /dev/net/tun ]; then
      modprobe tun 2>/dev/null || true
      [ -c /dev/net/tun ] || { err "系统缺少 /dev/net/tun 设备，无法运行 WG-TCP (FakeTCP) 伪装（常见于受限 OpenVZ/LXC 容器）"; return 1; }
    fi
    phantun_install_bin || return 1
    while read -r role tun laddr raddr tloc tpeer; do
      [ -z "$role" ] || [ "${role:0:1}" = "#" ] && continue
      uname="wgr-pt-${tun}"
      unit="/etc/systemd/system/${uname}.service"
      keep+="${uname}.service "
      active_units+=("$uname")
      case $role in
        srv|exit)
          cmd="/usr/local/bin/phantun_server --ipv4-only --local ${laddr} --remote ${raddr} --tun ${tun} --tun-local ${tloc} --tun-peer ${tpeer}" ;;
        cli)
          cmd="/usr/local/bin/phantun_client --ipv4-only --local ${laddr} --remote ${raddr} --tun ${tun} --tun-local ${tloc} --tun-peer ${tpeer}" ;;
        *) continue ;;
      esac
      cat > "$unit.new" <<EOF
$MARK
[Unit]
Description=WireGuard-Relay WG-TCP FakeTCP ($role:$tun)
After=network-online.target
Wants=network-online.target

[Service]
Environment=RUST_LOG=warn
ExecStart=$cmd
Restart=always
RestartSec=3
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
EOF
      if ! cmp -s "$unit.new" "$unit"; then
        mv -f "$unit.new" "$unit"
        reload=1
        changed_units+=("$uname")
      else
        rm -f "$unit.new"
      fi
    done < "$NODE_DIR/phantun.list"
  fi
  for f in /etc/systemd/system/wgr-pt-*.service; do
    [ -e "$f" ] || continue
    bn=$(basename "$f")
    [[ $keep == *" $bn "* ]] && continue
    systemctl disable --now "$bn" >/dev/null 2>&1
    rm -f "$f"; reload=1
    info "已移除不再需要的 WG-TCP 伪装服务 ${bn%.service}"
  done
  [ $reload = 1 ] && systemctl daemon-reload
  local started=0
  for uname in "${active_units[@]}"; do
    systemctl enable "$uname" >/dev/null 2>&1
    if [[ " ${changed_units[*]} " == *" $uname "* ]] || ! systemctl is-active -q "$uname"; then
      systemctl restart "$uname"; started=1
    fi
  done
  [ $started = 1 ] && sleep 1
  for uname in "${active_units[@]}"; do
    if systemctl is-active -q "$uname"; then
      ok "WG-TCP 伪装服务 $uname 运行中"
    else
      err "WG-TCP 伪装服务 $uname 启动失败："
      journalctl -u "$uname" -n 15 --no-pager 2>/dev/null
      rc=1
    fi
  done
  return $rc
}

pt_endpoint_refresh() { # 定期检查 WG-TCP 伪装进程、DDNS 变化与死连接自愈
  [ -s "$NODE_DIR/phantun.list" ] || return 0
  mkdir -p "$BASE/run"
  local now role tun laddr raddr tloc tpeer host cur old lp pub hs uname restart_why
  now=$(date +%s)
  while read -r role tun laddr raddr tloc tpeer; do
    [ -z "$role" ] || [ "${role:0:1}" = "#" ] && continue
    uname="wgr-pt-${tun}"
    if ! systemctl is-active -q "$uname" 2>/dev/null; then
      systemctl restart "$uname" >/dev/null 2>&1 && echo "wgrelay: restarted $uname"
      continue
    fi
    [ "$role" = cli ] || continue
    restart_why=""
    host=${raddr%:*}
    if ! is_ipv4 "$host"; then
      cur=$(resolve4 "$host")
      old=$(cat "$BASE/run/pt-${tun}.ip" 2>/dev/null || true)
      if [ -n "$cur" ] && [ -n "$old" ] && [ "$cur" != "$old" ]; then
        restart_why="DDNS $host -> $cur"
      fi
      [ -n "$cur" ] && echo "$cur" > "$BASE/run/pt-${tun}.ip"
    fi
    if [ -z "$restart_why" ] && [ -f /etc/wireguard/wgr0.conf ] && ip link show wgr0 >/dev/null 2>&1; then
      lp=${laddr##*:}
      pub=$(awk -v ep="127.0.0.1:$lp" '/^\[Peer\]/{p=""} /^PublicKey/{p=$3} /^Endpoint/{if($3==ep && p!="") print p}' /etc/wireguard/wgr0.conf | head -1)
      if [ -n "$pub" ]; then
        hs=$(wg show wgr0 latest-handshakes 2>/dev/null | awk -v k="$pub" '$1==k{print $2}')
        if [ $(( now - ${hs:-0} )) -gt 180 ]; then
          restart_why="handshake stale >180s"
        fi
      fi
    fi
    if [ -n "$restart_why" ]; then
      systemctl restart "$uname" >/dev/null 2>&1 && echo "wgrelay: restarted $uname ($restart_why)"
    fi
  done < "$NODE_DIR/phantun.list"
}

units_install() {
  local d=/etc/systemd/system changed=0 f
  f=$(mktemp)
  cat > "$f" <<EOF
$MARK
[Unit]
Description=WireGuard-Relay iptables forwarding rules
After=network-online.target wg-quick@wgr0.service wg-quick@wgc0.service
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=$BIN _rules
ExecStop=$BIN _flush

[Install]
WantedBy=multi-user.target
EOF
  cmp -s "$f" "$d/wgrelay.service" || { install -m 644 "$f" "$d/wgrelay.service"; changed=1; }
  cat > "$f" <<EOF
$MARK
[Unit]
Description=WireGuard-Relay health check (DDNS / rules / endpoints)

[Service]
Type=oneshot
ExecStart=$BIN _rules --check
EOF
  cmp -s "$f" "$d/wgrelay-check.service" || { install -m 644 "$f" "$d/wgrelay-check.service"; changed=1; }
  cat > "$f" <<EOF
$MARK
[Unit]
Description=WireGuard-Relay periodic health check

[Timer]
OnBootSec=90s
OnUnitActiveSec=120s

[Install]
WantedBy=timers.target
EOF
  cmp -s "$f" "$d/wgrelay-check.timer" || { install -m 644 "$f" "$d/wgrelay-check.timer"; changed=1; }
  rm -f "$f"
  [ $changed = 1 ] && systemctl daemon-reload
  systemctl enable wgrelay.service >/dev/null 2>&1
  systemctl enable --now wgrelay-check.timer >/dev/null 2>&1
}

# ---------- iptables 规则 ----------
fwd_counters() { # 输出: 标签 上行字节 下行字节
  ipt -nvx -L WGR_FWD 2>/dev/null | awk '
    { if (match($0, /\/\* wgr:[^ ]+ \*\//)) {
        c=substr($0, RSTART+7, RLENGTH-10); n=split(c, a, ":"); d=a[n]; t=substr(c, 1, length(c)-length(d)-1)
        if (d=="up") U[t]+=$2; else D[t]+=$2; T[t]=1 } }
    END { for (t in T) print t, U[t]+0, D[t]+0 }'
}
sum_counters() { awk 'NF==3{U[$1]+=$2; D[$1]+=$3; T[$1]=1} END{for (t in T) print t, U[t]+0, D[t]+0}'; }
HOOKS=("nat PREROUTING WGR_PRE" "nat POSTROUTING WGR_POST" "filter FORWARD WGR_FWD" "filter INPUT WGR_IN" "mangle FORWARD WGR_MSS")

hooks_ok() {
  local h t c j
  for h in "${HOOKS[@]}"; do
    read -r t c j <<<"$h"
    ipt -t "$t" -C "$c" -j "$j" >/dev/null 2>&1 || return 1
  done
}

rules_flush() {
  local h t c j
  for h in "${HOOKS[@]}"; do
    read -r t c j <<<"$h"
    while ipt -t "$t" -D "$c" -j "$j" >/dev/null 2>&1; do :; done
    ipt -t "$t" -F "$j" >/dev/null 2>&1
    ipt -t "$t" -X "$j" >/dev/null 2>&1
  done
}

load_node_env() {
  NODE_NAME=; NODE_ID=; BB_IP=; WG_PORT=; WG_TCP_PORT=; EXIT_WG_PORT=; EXIT_WGTCP_PORT=; EXIT_WGTCP_LOCAL_UDP=; PT_CLI_ACTIVE=; CL_SUBNET=; SS_PORT=; SNELL_PORT=; SNELL_VER=
  [ -f "$NODE_DIR/node.env" ] && . "$NODE_DIR/node.env"
}

wg_endpoint_refresh() { # 域名 Endpoint 长时间无握手时重新解析
  [ -f /etc/wireguard/wgr0.conf ] && ip link show wgr0 >/dev/null 2>&1 || return 0
  local now pub ep host hs
  now=$(date +%s)
  awk '/^\[Peer\]/{p="";e=""} /^PublicKey/{p=$3} /^Endpoint/{e=$3; if(p!="")print p, e}' /etc/wireguard/wgr0.conf |
  while read -r pub ep; do
    host=${ep%:*}
    is_ipv4 "$host" && continue
    hs=$(wg show wgr0 latest-handshakes 2>/dev/null | awk -v k="$pub" '$1==k{print $2}')
    if [ $(( now - ${hs:-0} )) -gt 180 ]; then
      wg set wgr0 peer "$pub" endpoint "$ep" >/dev/null 2>&1 && echo "wgrelay: re-resolved endpoint $ep"
    fi
  done
}

rules_apply() {
  local mode=${1:-}
  [ -f "$NODE_DIR/node.env" ] || return 0
  load_node_env
  [ -f "$NODE_DIR/forwards" ] || touch "$NODE_DIR/forwards" 2>/dev/null
  mkdir -p "$BASE/run"
  local tmp proto lp th tp tag ip
  tmp=$(mktemp)
  while read -r proto lp th tp tag; do
    [ -z "$proto" ] && continue
    [ "${proto:0:1}" = "#" ] && continue
    ip=$(resolve4 "$th"); [ -z "$ip" ] && ip=UNRESOLVED
    echo "$proto $lp $ip $tp $tag" >> "$tmp"
  done < "$NODE_DIR/forwards"

  if [ "$mode" = --check ]; then
    local ifc
    for ifc in wgr0 wgc0; do
      [ -f "/etc/wireguard/$ifc.conf" ] && ! ip link show "$ifc" >/dev/null 2>&1 && systemctl restart "wg-quick@$ifc" >/dev/null 2>&1
    done
    pt_endpoint_refresh
    wg_endpoint_refresh
    force_forwarding
    if cmp -s "$tmp" "$BASE/run/resolved" && hooks_ok; then rm -f "$tmp"; return 0; fi
    echo "wgrelay: 检测到解析变化或规则丢失，重新应用"
  fi
  mv -f "$tmp" "$BASE/run/resolved"
  force_forwarding
  if [ -n "$WG_TCP_PORT" ] || [ -n "$EXIT_WGTCP_PORT" ] || [ "$PT_CLI_ACTIVE" = 1 ]; then
    modprobe nf_conntrack 2>/dev/null || true
    sysctl -qw net.netfilter.nf_conntrack_tcp_be_liberal=1 >/dev/null 2>&1 || true
  fi
  # 重建规则前保存流量计数，保证“累计流量”不因重新部署而清零
  if ipt -n -L WGR_FWD >/dev/null 2>&1; then
    { [ -f "$BASE/run/acc" ] && cat "$BASE/run/acc"; fwd_counters; } | sum_counters > "$BASE/run/acc.tmp" \
      && mv -f "$BASE/run/acc.tmp" "$BASE/run/acc"
  fi

  local h t c j
  for h in "${HOOKS[@]}"; do
    read -r t c j <<<"$h"
    ipt -t "$t" -N "$j" >/dev/null 2>&1
    ipt -t "$t" -F "$j"
    ipt -t "$t" -C "$c" -j "$j" >/dev/null 2>&1 || ipt -t "$t" -I "$c" 1 -j "$j"
  done

  # TCP MSS 钳制，避免隧道内大包黑洞（跳过 Phantun FakeTCP 虚拟网卡，避免篡改伪装 SYN 包）
  if [ -n "$WG_TCP_PORT" ] || [ -n "$EXIT_WGTCP_PORT" ]; then
    ipt -t mangle -A WGR_MSS -s "${PT_SRV_NET}.0.0/16" -j RETURN
    ipt -t mangle -A WGR_MSS -d "${PT_SRV_NET}.0.0/16" -j RETURN
  fi
  if [ "$PT_CLI_ACTIVE" = 1 ]; then
    ipt -t mangle -A WGR_MSS -i wgpc+ -j RETURN
    ipt -t mangle -A WGR_MSS -o wgpc+ -j RETURN
  fi
  ipt -t mangle -A WGR_MSS -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu
  # 放行本机监听端口（插在防火墙规则之前）
  if [ -n "$WG_TCP_PORT" ] || [ -n "$EXIT_WGTCP_PORT" ] || [ "$PT_CLI_ACTIVE" = 1 ]; then
    ipt -A WGR_IN -i lo -m comment --comment "wgr-pt:lo" -j ACCEPT
  fi
  if [ -n "$WG_PORT" ]; then
    ipt -A WGR_IN -p udp --dport "$WG_PORT" -m comment --comment "wgr-in:backbone" -j ACCEPT
    ipt -A WGR_IN -i wgr0 -j ACCEPT
  fi
  [ -n "$EXIT_WG_PORT" ] && ipt -A WGR_IN -p udp --dport "$EXIT_WG_PORT" -m comment --comment "wgr-in:exit-wg" -j ACCEPT
  if [ -n "$SS_PORT" ]; then
    ipt -A WGR_IN -p tcp --dport "$SS_PORT" -m comment --comment "wgr-in:exit-ss" -j ACCEPT
    ipt -A WGR_IN -p udp --dport "$SS_PORT" -m comment --comment "wgr-in:exit-ss" -j ACCEPT
  fi
  if [ -n "$SNELL_PORT" ]; then
    ipt -A WGR_IN -p tcp --dport "$SNELL_PORT" -m comment --comment "wgr-in:exit-snell" -j ACCEPT
    [ "${SNELL_VER:-5}" = 5 ] && ipt -A WGR_IN -p udp --dport "$SNELL_PORT" -m comment --comment "wgr-in:exit-snell" -j ACCEPT
  fi
  # WireGuard-TCP 伪装（Phantun FakeTCP：DNAT 到服务端 TUN，客户端 TUN 出站 MASQUERADE）
  if [ -n "$WG_TCP_PORT" ]; then
    ipt -t nat -A WGR_PRE -m addrtype --dst-type LOCAL -p tcp --dport "$WG_TCP_PORT" \
        -m comment --comment "wgr-pt:srv" -j DNAT --to-destination "${PT_SRV_NET}.0.2:$WG_TCP_PORT"
    ipt -A WGR_FWD -d "${PT_SRV_NET}.0.2" -p tcp --dport "$WG_TCP_PORT" -m comment --comment "wgr-pt:srv-in" -j ACCEPT
    ipt -A WGR_FWD -s "${PT_SRV_NET}.0.2" -p tcp --sport "$WG_TCP_PORT" -m comment --comment "wgr-pt:srv-out" -j ACCEPT
  fi
  if [ -n "$EXIT_WGTCP_PORT" ]; then
    ipt -t nat -A WGR_PRE -m addrtype --dst-type LOCAL -p tcp --dport "$EXIT_WGTCP_PORT" \
        -m comment --comment "wgr-pt:exit" -j DNAT --to-destination "${PT_SRV_NET}.1.2:$EXIT_WGTCP_PORT"
    ipt -A WGR_FWD -d "${PT_SRV_NET}.1.2" -p tcp --dport "$EXIT_WGTCP_PORT" -m comment --comment "wgr-pt:exit-in" -j ACCEPT
    ipt -A WGR_FWD -s "${PT_SRV_NET}.1.2" -p tcp --sport "$EXIT_WGTCP_PORT" -m comment --comment "wgr-pt:exit-out" -j ACCEPT
  fi
  if [ "$PT_CLI_ACTIVE" = 1 ]; then
    ipt -t nat -A WGR_POST -s "${PT_CLI_NET}.0.0/16" ! -o wgpc+ -m comment --comment "wgr-pt:snat" -j MASQUERADE
    ipt -A WGR_FWD -i wgpc+ -m comment --comment "wgr-pt:cli-out" -j ACCEPT
    ipt -A WGR_FWD -o wgpc+ -m comment --comment "wgr-pt:cli-in" -j ACCEPT
  fi
  # 落地: WireGuard 客户端出网 NAT
  if [ -n "$CL_SUBNET" ]; then
    ipt -t nat -A WGR_POST -s "$CL_SUBNET" ! -o wgc0 -m comment --comment "wgr-exit:nat" -j MASQUERADE
    ipt -A WGR_IN -i wgc0 -p icmp -m comment --comment "wgr-exit:probe" -j ACCEPT
    ipt -A WGR_FWD -i wgc0 -m comment --comment "wgr-exit:out" -j ACCEPT
    ipt -A WGR_FWD -o wgc0 -m conntrack --ctstate RELATED,ESTABLISHED -m comment --comment "wgr-exit:in" -j ACCEPT
  fi
  # 端口转发（链路中转 + 普通转发）
  local n=0 p protos
  while read -r proto lp ip tp tag; do
    if [ "$ip" = UNRESOLVED ]; then echo "wgrelay: 无法解析目标，跳过 $tag" >&2; continue; fi
    case $proto in both) protos="tcp udp" ;; *) protos=$proto ;; esac
    for p in $protos; do
      ipt -t nat -A WGR_PRE -m addrtype --dst-type LOCAL -p "$p" --dport "$lp" \
          -m comment --comment "wgr:$tag" -j DNAT --to-destination "$ip:$tp"
      ipt -t nat -A WGR_POST -d "$ip" -p "$p" --dport "$tp" -m comment --comment "wgr:$tag" -j MASQUERADE
      ipt -A WGR_FWD -d "$ip" -p "$p" --dport "$tp" -m conntrack --ctorigdstport "$lp" \
          -m comment --comment "wgr:$tag:up" -j ACCEPT
      ipt -A WGR_FWD -s "$ip" -p "$p" --sport "$tp" -m conntrack --ctorigdstport "$lp" \
          -m comment --comment "wgr:$tag:dn" -j ACCEPT
    done
    n=$((n + 1))
  done < "$BASE/run/resolved"
  bbr_reapply_qdisc_if_managed
  [ "$mode" = --quiet ] || ok "iptables 规则已应用（$n 条转发）"
}

firewall_hint() {
  load_node_env
  if [ -s "$NODE_DIR/ports" ]; then
    echo "${BLD}${YLW}▌本机需在云厂商防火墙/安全组放行的入站端口（请逐个核对端口号与协议）：${RST}"
    local proto port desc
    while read -r proto port desc; do printf '   %s %-6s %s\n' "$(pad "$proto" 8)" "$port" "${DIM}$desc${RST}"; done < "$NODE_DIR/ports"
  else
    info "本机无需放行任何入站端口（仅主动连出）"
  fi
}

firewall_open() { # 自动放行系统防火墙（firewalld 使用独立的 nftables 表，必须单独放行）
  if has firewall-cmd && systemctl is-active -q firewalld 2>/dev/null; then
    local z proto port desc p i
    z=$(firewall-cmd --get-default-zone 2>/dev/null)
    if [ -s "$NODE_DIR/ports" ]; then
      while read -r proto port desc; do
        for p in $(echo "$proto" | tr 'A-Z+' 'a-z '); do
          firewall-cmd -q --zone="$z" --add-port="$port/$p" 2>/dev/null
          firewall-cmd -q --permanent --zone="$z" --add-port="$port/$p" 2>/dev/null
        done
      done < "$NODE_DIR/ports"
    fi
    for i in wgr0 wgc0; do
      [ -f "$NODE_DIR/$i.conf" ] || continue
      firewall-cmd -q --zone=trusted --add-interface="$i" 2>/dev/null
      firewall-cmd -q --permanent --zone=trusted --add-interface="$i" 2>/dev/null
    done
    if [ -s "$NODE_DIR/phantun.list" ]; then
      local _pr _pt _prest
      while read -r _pr _pt _prest; do
        [ -n "$_pt" ] || continue
        firewall-cmd -q --zone=trusted --add-interface="$_pt" 2>/dev/null
        firewall-cmd -q --permanent --zone=trusted --add-interface="$_pt" 2>/dev/null
      done < "$NODE_DIR/phantun.list"
    fi
    firewall-cmd -q --zone="$z" --add-masquerade 2>/dev/null
    firewall-cmd -q --permanent --zone="$z" --add-masquerade 2>/dev/null
    firewall-cmd -q --zone="$z" --add-forward 2>/dev/null
    firewall-cmd -q --permanent --zone="$z" --add-forward 2>/dev/null
    if ! firewall-cmd --permanent --get-policies 2>/dev/null | grep -qw wgr-fwd; then
      firewall-cmd -q --permanent --new-policy=wgr-fwd 2>/dev/null
    fi
    if firewall-cmd --permanent --get-policies 2>/dev/null | grep -qw wgr-fwd; then
      firewall-cmd -q --permanent --policy=wgr-fwd --set-target=ACCEPT 2>/dev/null
      firewall-cmd -q --permanent --policy=wgr-fwd --add-ingress-zone=ANY 2>/dev/null
      firewall-cmd -q --permanent --policy=wgr-fwd --add-egress-zone=ANY 2>/dev/null
      firewall-cmd -q --reload 2>/dev/null
    fi
    ok "已在 firewalld 中放行所需端口并允许转发"
  fi
  if has ufw && ufw status 2>/dev/null | grep -q "Status: active"; then
    info "检测到 ufw：WireGuard-Relay 规则插在 ufw 之前，已自动放行"
  fi
}

agent_cleanup_local() { # 非被控端模式部署时，自动清理旧的被控端定时任务，防止拉回旧配置覆盖新配置
  [ -n "${WGR_FROM_AGENT:-}" ] && return 0
  if [ -f "$AGENT_ENV" ] || [ -f /etc/systemd/system/wgrelay-agent.timer ]; then
    systemctl disable --now wgrelay-agent.timer wgrelay-agent.service >/dev/null 2>&1
    rm -f /etc/systemd/system/wgrelay-agent.timer /etc/systemd/system/wgrelay-agent.service "$AGENT_ENV" "$BASE"/run/agent.*
    systemctl daemon-reload >/dev/null 2>&1
    info "已清理旧的被控端定时任务（避免旧配置回滚）"
  fi
}

apply_local() {
  need_root
  has systemctl || die "需要使用 systemd 的 Linux 发行版（Debian/Ubuntu/CentOS/Rocky/Alma 等）"
  [ -f "$NODE_DIR/node.env" ] || die "未找到节点配置 $NODE_DIR/node.env"
  load_node_env
  title "应用节点配置：$NODE_NAME ($(hostname))"
  agent_cleanup_local
  need_cmds iptables:iptables ip:iproute ping:ping curl:curl || return 1
  local rc=0
  if [ -f "$NODE_DIR/wgr0.conf" ] || [ -f "$NODE_DIR/wgc0.conf" ]; then ensure_wg || return 1; fi
  sysctl_setup
  phantun_sync || rc=1
  wg_sync_iface wgr0 || rc=1
  wg_sync_iface wgc0 || rc=1
  ss_sync || rc=1
  snell_sync || rc=1
  if [ -f "$NODE_DIR/bbr.env" ]; then
    bbr_apply_local || rc=1
  elif [ -f "$NODE_DIR/bbr.rollback" ] && { [ -f "$BBR_CONF" ] || [ -f /etc/sysctl.d/99-wgrelay-bbr.conf ] || [ -f "$BBR_BAK" ]; }; then
    bbr_rollback_local || rc=1
  fi
  units_install
  firewall_open
  rules_apply || rc=1
  systemctl is-active -q wgrelay.service || systemctl start wgrelay.service >/dev/null 2>&1
  firewall_hint
  if [ $rc = 0 ]; then ok "节点 ${BLD}$NODE_NAME${RST} 部署完成"; else warn "节点 $NODE_NAME 有步骤失败，请检查上方输出"; fi
  return $rc
}

uninstall_local() { # uninstall_local [all]
  need_root
  rules_flush
  if has firewall-cmd && systemctl is-active -q firewalld 2>/dev/null; then
    firewall-cmd -q --permanent --delete-policy=wgr-fwd 2>/dev/null && firewall-cmd -q --reload 2>/dev/null
  fi
  systemctl disable --now wgrelay.service wgrelay-check.timer wgr-ss.service wgr-snell.service wgrelay-agent.timer >/dev/null 2>&1
  local _ptf
  for _ptf in /etc/systemd/system/wgr-pt-*.service; do
    [ -e "$_ptf" ] || continue
    systemctl disable --now "$(basename "$_ptf")" >/dev/null 2>&1
    rm -f "$_ptf"
  done
  local ifc
  for ifc in wgr0 wgc0; do
    if [ -f "/etc/wireguard/$ifc.conf" ] && grep -q "$MARK" "/etc/wireguard/$ifc.conf"; then
      systemctl disable --now "wg-quick@$ifc" >/dev/null 2>&1
      rm -f "/etc/wireguard/$ifc.conf"
    fi
  done
  rm -f /etc/systemd/system/wgrelay.service /etc/systemd/system/wgrelay-check.service \
        /etc/systemd/system/wgrelay-check.timer /etc/systemd/system/wgr-ss.service \
        /etc/systemd/system/wgr-snell.service \
        /etc/sysctl.d/98-wgrelay.conf /etc/sysctl.d/99-zz-wgrelay.conf \
        /etc/sysctl.d/99-wgrelay-bbr.conf "$BBR_CONF" \
        /etc/systemd/system/wgrelay-agent.service /etc/systemd/system/wgrelay-agent.timer
  systemctl daemon-reload 2>/dev/null
  rm -rf "$NODE_DIR" "$BASE/run" "$BASE/ss.json" "$BASE/snell.conf" "$BBR_BAK" "$AGENT_ENV"
  if [ "${1:-}" = all ]; then
    systemctl disable --now wgrelay-server.service wgrelay-web.service >/dev/null 2>&1
    web_fw_close 2>/dev/null || true
    rm -f /etc/systemd/system/wgrelay-server.service /etc/systemd/system/wgrelay-web.service \
          /etc/caddy/wgr-panel.caddy /etc/nginx/conf.d/wgr-panel.conf \
          /etc/nginx/sites-enabled/wgr-panel.conf /etc/nginx/sites-available/wgr-panel.conf
    systemctl reload caddy 2>/dev/null || true
    systemctl reload nginx 2>/dev/null || true
    systemctl daemon-reload 2>/dev/null
    rm -rf "$BASE" /usr/local/bin/ssserver /usr/local/bin/snell-server /usr/local/bin/snell-server-v4 /usr/local/bin/snell-server-v5 /usr/local/bin/snell-server-v6 /usr/local/bin/phantun_server /usr/local/bin/phantun_client "$BIN"
    ok "已彻底卸载 WireGuard-Relay（含控制端数据与脚本）"
  else
    ok "已卸载本机节点配置（WireGuard/转发规则/落地服务）"
  fi
}

import_bundle() { # import_bundle <base64>
  need_root
  local b64=${1:-}
  [ -z "$b64" ] && { echo "请粘贴配置包（base64）:"; read -r b64; }
  local tmp; tmp=$(mktemp -d)
  if ! printf '%s' "$b64" | base64 -d 2>/dev/null | tar -xzf - -C "$tmp" 2>/dev/null || [ ! -f "$tmp/node.env" ]; then
    rm -rf "$tmp"; die "配置包无效，请确认完整复制了命令"
  fi
  self_install >/dev/null 2>&1
  mkdir -p "$BASE"; rm -rf "$NODE_DIR"; mv "$tmp" "$NODE_DIR"; chmod 700 "$NODE_DIR"
  apply_local
}

# ---------- 加密封装（控制端 <-> 被控端，HTTP 明文传输也不泄露私钥） ----------
agent_id() { printf 'wgr-id:%s' "$1" | sha256sum | cut -c1-32; }
seal() { # seal 密钥 < 明文 > 密文(文本)
  local k=$1 enc mac
  enc=$(WGR_K="$k" openssl enc -aes-256-cbc -pbkdf2 -iter 20000 -salt -pass env:WGR_K 2>/dev/null | base64 | tr -d '\n')
  [ -n "$enc" ] || return 1
  mac=$(printf '%s|%s|%s' "$k" "$enc" "$k" | sha256sum | cut -c1-64)
  printf 'WGR1 %s\n%s\n' "$mac" "$enc"
}
unseal() { # unseal 密钥 < 密文 > 明文
  local k=$1 h mac enc
  read -r h mac || return 1; read -r enc || return 1
  [ "$h" = WGR1 ] || return 1
  [ "$(printf '%s|%s|%s' "$k" "$enc" "$k" | sha256sum | cut -c1-64)" = "$mac" ] || return 1
  printf '%s' "$enc" | base64 -d 2>/dev/null | WGR_K="$k" openssl enc -d -aes-256-cbc -pbkdf2 -iter 20000 -pass env:WGR_K 2>/dev/null
}

# ---------- 被控端：无需 SSH，定时从控制端拉取配置并上报状态 ----------
agent_units() {
  local d=/etc/systemd/system f changed=0
  f=$(mktemp)
  cat > "$f" <<EOF
$MARK
[Unit]
Description=WireGuard-Relay agent (pull config from controller, report status)
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=$BIN _agent
TimeoutStartSec=900
EOF
  cmp -s "$f" "$d/wgrelay-agent.service" || { install -m 644 "$f" "$d/wgrelay-agent.service"; changed=1; }
  cat > "$f" <<EOF
$MARK
[Unit]
Description=WireGuard-Relay agent timer

[Timer]
OnBootSec=15s
OnUnitActiveSec=30s
AccuracySec=3s

[Install]
WantedBy=timers.target
EOF
  cmp -s "$f" "$d/wgrelay-agent.timer" || { install -m 644 "$f" "$d/wgrelay-agent.timer"; changed=1; }
  rm -f "$f"
  [ $changed = 1 ] && systemctl daemon-reload
  systemctl enable --now wgrelay-agent.timer >/dev/null 2>&1
}

agent_join() { # agent_join 控制端地址 密钥
  need_root
  has systemctl || die "需要使用 systemd 的 Linux 发行版"
  local url=${1%/} key=${2:-}
  [ -n "$url" ] && [ -n "$key" ] || die "用法: wgr join <控制端地址> <接入密钥>"
  need_cmds curl:curl openssl:openssl tar:tar sha256sum:coreutils base64:coreutils || die "依赖安装失败"
  self_install >/dev/null 2>&1
  if ! curl -fsS --connect-timeout 8 --max-time 10 "$url/ping" >/dev/null 2>&1; then
    die "无法访问控制端 $url —— 请确认控制端云防火墙已放行该 TCP 端口，且本机能访问控制端公网地址"
  fi
  mkdir -p "$BASE/run"
  ( umask 077; printf "AG_URL='%s'\nAG_KEY='%s'\nAG_ID='%s'\n" "$url" "$key" "$(agent_id "$key")" > "$AGENT_ENV" )
  rm -f "$BASE/run/agent.applied" "$BASE/run/agent.fail"
  agent_units
  ok "已接入控制端 $url，正在拉取本机配置..."
  if AGENT_VERBOSE=1 agent_run; then
    [ "$(cat "$BASE/run/agent.rc" 2>/dev/null)" = 0 ] && ok "接入完成！以后控制端的修改会在 30 秒内自动同步到本机，无需 SSH。"
  else
    warn "暂未拉取到配置（控制端可能尚未发布本节点），本机会每 30 秒自动重试。"
  fi
}

agent_run() {
  [ -f "$AGENT_ENV" ] || return 0
  local AG_URL="" AG_KEY="" AG_ID=""; . "$AGENT_ENV"
  mkdir -p "$BASE/run"
  if has flock; then exec 9>"$BASE/run/agent.lock"; flock -n 9 || return 0; fi
  local tmp msg=fetch rc
  tmp=$(mktemp -d)
  if curl -fsS --connect-timeout 8 --max-time 30 "$AG_URL/b/$AG_ID" -o "$tmp/b.sealed" 2>/dev/null; then
    msg=decrypt
    if unseal "$AG_KEY" < "$tmp/b.sealed" > "$tmp/b.tgz" && mkdir "$tmp/b" && tar -xzf "$tmp/b.tgz" -C "$tmp/b" 2>/dev/null \
       && [ -f "$tmp/b/meta" ] && [ -f "$tmp/b/node.env" ]; then
      msg=ok
      local HASH="" SCRIPT_SHA="" UNINSTALL=""; . "$tmp/b/meta"
      if [ "$UNINSTALL" = 1 ]; then rm -rf "$tmp"; ( uninstall_local ) >/dev/null 2>&1; return 0; fi
      # 控制端脚本更新后，自动从控制端更新本机脚本（不访问 GitHub）
      if [ -n "$SCRIPT_SHA" ] && [ -z "${AGENT_UPDATED:-}" ] && [ "$(sha256sum "$BIN" 2>/dev/null | cut -c1-64)" != "$SCRIPT_SHA" ]; then
        if curl -fsS --max-time 120 "$AG_URL/w" -o "$tmp/w" 2>/dev/null && [ "$(sha256sum "$tmp/w" | cut -c1-64)" = "$SCRIPT_SHA" ]; then
          install -m 755 "$tmp/w" "$BIN.new" && mv -f "$BIN.new" "$BIN"
          rm -rf "$tmp"; exec 9>&-
          AGENT_UPDATED=1 exec "$BIN" _agent
        fi
      fi
      local fh="" ft=0 skip_fail=0
      if [ -f "$BASE/run/agent.fail" ]; then
        read -r fh ft < "$BASE/run/agent.fail"
        [ "$fh" = "$HASH" ] && [ $(( $(date +%s) - ${ft:-0} )) -lt 120 ] && skip_fail=1
      fi
      if [ "$HASH" != "$(cat "$BASE/run/agent.applied" 2>/dev/null)" ] && [ "$skip_fail" = 0 ]; then
        rm -f "$tmp/b/meta"
        rm -rf "$NODE_DIR.new"; cp -a "$tmp/b" "$NODE_DIR.new"; rm -rf "$NODE_DIR"; mv "$NODE_DIR.new" "$NODE_DIR"; chmod 700 "$NODE_DIR"
        if [ -n "${AGENT_VERBOSE:-}" ]; then
          ( WGR_FROM_AGENT=1 apply_local ) 2>&1 | tee "$BASE/run/agent.log"; rc=${PIPESTATUS[0]}
        else
          ( WGR_FROM_AGENT=1 apply_local ) > "$BASE/run/agent.log" 2>&1; rc=$?
        fi
        echo "$rc" > "$BASE/run/agent.rc"; echo "$HASH" > "$BASE/run/agent.last"; date +%s > "$BASE/run/agent.time"
        if [ "$rc" = 0 ]; then echo "$HASH" > "$BASE/run/agent.applied"; rm -f "$BASE/run/agent.fail"
        else echo "$HASH $(date +%s)" > "$BASE/run/agent.fail"; fi
      fi
    fi
  fi
  echo "$msg $(date +%s)" > "$BASE/run/agent.pull"
  {
    status_local
    echo "AGENT $(cat "$BASE/run/agent.time" 2>/dev/null || echo 0) $(cat "$BASE/run/agent.rc" 2>/dev/null || echo -) $(cat "$BASE/run/agent.last" 2>/dev/null || cat "$BASE/run/agent.applied" 2>/dev/null || echo -)"
    if [ "$(cat "$BASE/run/agent.rc" 2>/dev/null)" != 0 ] && [ -f "$BASE/run/agent.log" ]; then
      sed 's/\x1b\[[0-9;]*m//g' "$BASE/run/agent.log" | grep -v '^\s*$' | tail -n 12 | sed 's/^/LOG /'
    fi
  } | seal "$AG_KEY" | curl -fsS --connect-timeout 8 --max-time 20 -X POST --data-binary @- "$AG_URL/s/$AG_ID" >/dev/null 2>&1
  rm -rf "$tmp"
  [ -n "${AGENT_VERBOSE:-}" ] && case $msg in
    fetch) err "无法从控制端下载配置（$AG_URL）" ;;
    decrypt) err "配置解密失败：接入密钥不匹配，请在控制端重新生成接入命令" ;;
  esac
  [ "$msg" = ok ]
}

# ---------- 本机自检（被控端/手动节点在本机运行 wgr check） ----------
check_local() {
  load_node_env
  title "本机自检：${NODE_NAME:-未部署} ($(hostname))"
  [ -f "$NODE_DIR/node.env" ] || { err "本机还没有部署任何配置"; return 1; }
  local bad=0 now; now=$(date +%s)
  _ck() { if [ "$1" = 0 ]; then ok "$2"; else err "$2"; [ -n "${3:-}" ] && printf '      %s\n' "${YLW}→ $3${RST}"; bad=$((bad + 1)); fi; }
  [ "$(cat /proc/sys/net/ipv4/ip_forward)" = 1 ]; _ck $? "内核 IP 转发已开启" "执行 sysctl -w net.ipv4.ip_forward=1，或 wgr sync / 重新应用配置"
  hooks_ok; _ck $? "iptables 转发规则已加载" "执行: wgr _rules"
  local ifc port
  for ifc in wgr0 wgc0; do
    [ -f "$NODE_DIR/$ifc.conf" ] || continue
    ip link show "$ifc" >/dev/null 2>&1; _ck $? "WireGuard 接口 $ifc 已启动" "执行: systemctl restart wg-quick@$ifc; journalctl -u wg-quick@$ifc -n 20"
    port=$(awk '/^ListenPort/{print $3}' "$NODE_DIR/$ifc.conf")
    ss -lun 2>/dev/null | grep -q ":$port\b"; _ck $? "$ifc 正在监听 UDP $port" "端口可能被其他程序占用：ss -lunp | grep $port"
  done
  # 骨干隧道握手
  if [ -f "$NODE_DIR/wgr0.conf" ]; then
    local name pub ep hs
    while read -r name pub ep; do
      hs=$(wg show wgr0 latest-handshakes 2>/dev/null | awk -v k="$pub" '$1==k{print $2}')
      if [ "${hs:-0}" -gt 0 ] && [ $((now - hs)) -lt 180 ]; then
        ok "与 $name 的 WireGuard 隧道已握手（$(fmt_ago "$hs" "$now")）"
      elif [[ $ep == 127.0.0.1:* ]]; then
        local pt_r=""
        [ -s "$NODE_DIR/phantun.list" ] && pt_r=$(awk -v l="$ep" '$1=="cli" && $3==l {print $4; exit}' "$NODE_DIR/phantun.list")
        _ck 1 "与 $name 的 WG-TCP 伪装隧道未握手（经 FakeTCP 连接 ${pt_r:-$ep}）" "请确认 $name 云防火墙放行 TCP ${pt_r##*:}，且两端 wgr-pt-* 与 wgr0 均正常运行"
      elif [ "$ep" != "-" ]; then
        _ck 1 "与 $name 的 WireGuard 隧道未握手（本机主动连接 $ep）" "请确认 $name 的云防火墙放行 UDP ${ep##*:}（逐位核对端口号）；且 $name 已部署并启动 wgr0"
      else
        if [ -n "$WG_TCP_PORT" ]; then
          _ck 1 "与 $name 的 WireGuard 隧道未握手（等待 $name 主动连入本机）" "请确认本机云防火墙放行 TCP $WG_TCP_PORT（WG-TCP伪装）或 UDP $WG_PORT，且 $name 已部署"
        else
          _ck 1 "与 $name 的 WireGuard 隧道未握手（等待 $name 主动连入本机）" "请确认本机云防火墙放行 UDP $WG_PORT，且 $name 已部署"
        fi
      fi
    done < <(awk 'function out(){ if (p != "") print n, p, e } /^\[Peer\]/{out(); n=""; p=""; e="-"} /^# node:/{n=$3} /^PublicKey/{p=$3} /^Endpoint/{e=$3} END{out()}' "$NODE_DIR/wgr0.conf")
  fi
  # WireGuard-TCP 伪装（Phantun）服务检查
  if [ -s "$NODE_DIR/phantun.list" ]; then
    local _pr _pt _pl _pre _ptl _ptp
    while read -r _pr _pt _pl _pre _ptl _ptp; do
      [ -z "$_pr" ] || [ "${_pr:0:1}" = "#" ] && continue
      systemctl is-active -q "wgr-pt-$_pt"; _ck $? "WG-TCP 伪装服务 wgr-pt-$_pt ($_pr: $_pl → $_pre) 运行中" "journalctl -u wgr-pt-$_pt -n 20"
    done < "$NODE_DIR/phantun.list"
    if [ -f /proc/sys/net/netfilter/nf_conntrack_tcp_be_liberal ]; then
      [ "$(cat /proc/sys/net/netfilter/nf_conntrack_tcp_be_liberal 2>/dev/null)" = 1 ]
      _ck $? "内核 conntrack FakeTCP 乱序宽容模式已开启" "执行: sysctl -w net.netfilter.nf_conntrack_tcp_be_liberal=1"
    fi
  fi
  # 下一跳连通性
  if [ -s "$BASE/run/resolved" ]; then
    local proto lp tip tp tag r
    while read -r proto lp tip tp tag; do
      [ "$tip" = UNRESOLVED ] && { _ck 1 "转发 $tag 目标无法解析" "检查域名解析"; continue; }
      local disp=${tag#chain:}
      [[ $tag == sys:ctlrelay-* ]] && disp="控制端中转接入"
      if [ "$proto" != udp ]; then
        timeout 4 bash -c "exec 3<>/dev/tcp/$tip/$tp" 2>/dev/null; _ck $? "转发 $disp → $tip:$tp TCP 可达" "目标端口不通：检查下一跳是否已部署、其防火墙是否放行 TCP $tp"
      else
        r=$(ping -c 2 -W 2 -q "$tip" 2>/dev/null | awk -F/ '/^rtt|^round/{printf "%.0f",$5}')
        if [ -n "$r" ]; then ok "转发 $disp → $tip:$tp（UDP）下一跳在线，延迟 ${r}ms"
        else warn "转发 $disp → $tip:$tp（UDP）下一跳不响应 ping（若是公网 IP 可能只是禁 ping）"; fi
      fi
    done < "$BASE/run/resolved"
  fi
  if [ -f "$NODE_DIR/ss.json" ]; then
    systemctl is-active -q wgr-ss; _ck $? "Shadowsocks 2022 服务运行中" "journalctl -u wgr-ss -n 20"
  fi
  if [ -f "$NODE_DIR/snell.conf" ]; then
    systemctl is-active -q wgr-snell; _ck $? "Snell v${SNELL_VER:-5} 服务运行中" "journalctl -u wgr-snell -n 20"
  fi
  if has firewall-cmd && systemctl is-active -q firewalld 2>/dev/null; then warn "firewalld 运行中（已自动放行端口；若仍不通可尝试 systemctl disable --now firewalld）"; fi
  if [ -f "$AGENT_ENV" ]; then
    local AG_URL=; . "$AGENT_ENV"
    curl -fsS --connect-timeout 5 --max-time 8 "$AG_URL/ping" >/dev/null 2>&1; _ck $? "可以访问控制端 $AG_URL" "检查控制端云防火墙是否放行该 TCP 端口"
    local pull; pull=$(cat "$BASE/run/agent.pull" 2>/dev/null)
    [ -n "$pull" ] && info "最近一次拉取：${pull%% *}（$(fmt_ago "${pull##* }" "$now")）"
  fi
  echo; firewall_hint
  echo; [ $bad = 0 ] && ok "${BLD}自检通过${RST}" || warn "发现 $bad 个问题，请按上面的 → 提示处理"
}

# ---------- 状态采集（机器可读，供控制端解析） ----------
status_local() {
  load_node_env
  echo "OK $(hostname 2>/dev/null || echo -) $VERSION"
  local mem
  mem=$(awk '/^MemTotal/{t=$2} /^MemAvailable/{a=$2} END{if(t>0)printf "%d",(t-a)*100/t; else print 0}' /proc/meminfo 2>/dev/null)
  echo "SYS $(cut -d. -f1 /proc/uptime) $(cut -d' ' -f1 /proc/loadavg) ${mem:-0}"
  echo "NOW $(date +%s)"
  echo "FWDON $(cat /proc/sys/net/ipv4/ip_forward 2>/dev/null || echo 0)"
  local b_cca b_qd b_nic b_nq b_prof b_mem b_cpu b_ver
  b_cca=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo -)
  b_qd=$(sysctl -n net.core.default_qdisc 2>/dev/null || echo -)
  b_nic=$(bbr_default_nic); b_nq=""; [ -n "$b_nic" ] && has tc && b_nq=$(tc qdisc show dev "$b_nic" 2>/dev/null | awk 'NR==1{print $2}')
  b_prof=$(awk -F= '/^# profile=/{print $2; exit}' "$BBR_CONF" 2>/dev/null || true)
  b_mem=$(awk '/^MemTotal/{printf "%d", $2/1024}' /proc/meminfo 2>/dev/null || echo 0)
  b_cpu=$(nproc 2>/dev/null || echo 1)
  b_ver=$(bbr_detect_ver)
  echo "BBR ${b_cca:-?} ${b_nq:-${b_qd:-?}} ${b_prof:-none} ${b_ver:-none} $(uname -r 2>/dev/null || echo -) ${b_mem:-0} ${b_cpu:-1}"
  local ips
  ips=$(ip -o -4 addr show scope global 2>/dev/null | awk '$2!="wgr0" && $2!="wgc0" && $2!~/^wgp|^docker|^br-|^veth|^lo/{split($4,a,"/"); print a[1]}' | paste -sd' ' -)
  [ -n "$ips" ] && echo "IPS $ips"
  local ifc
  for ifc in wgr0 wgc0; do
    if ip link show "$ifc" >/dev/null 2>&1; then
      echo "IF $ifc up"
      wg show "$ifc" dump 2>/dev/null | tail -n +2 | awk -v i="$ifc" '{print "PEER", i, $1, $5, $6, $7, $3}'
    elif [ -f "$NODE_DIR/$ifc.conf" ]; then
      echo "IF $ifc down"
    fi
  done
  if [ -s "$NODE_DIR/phantun.list" ]; then
    local _pt_ok=1 _pt_tot=0 _pr _pt _prest
    while read -r _pr _pt _prest; do
      [ -z "$_pr" ] || [ "${_pr:0:1}" = "#" ] && continue
      _pt_tot=$((_pt_tot + 1))
      if systemctl is-active -q "wgr-pt-$_pt" 2>/dev/null; then
        echo "PT $_pt up $_pr"
      else
        _pt_ok=0
        echo "PT $_pt down $_pr"
      fi
    done < "$NODE_DIR/phantun.list"
    if [ $_pt_tot -gt 0 ]; then
      if [ $_pt_ok = 1 ]; then echo "SVC pt up"; else echo "SVC pt down"; fi
    fi
  fi
  if [ -f "$NODE_DIR/ss.json" ]; then
    if systemctl is-active -q wgr-ss 2>/dev/null; then echo "SVC ss up"; else echo "SVC ss down"; fi
  fi
  if [ -f "$NODE_DIR/snell.conf" ]; then
    if systemctl is-active -q wgr-snell 2>/dev/null; then echo "SVC snell up"; else echo "SVC snell down"; fi
  fi
  if ipt -n -L WGR_FWD >/dev/null 2>&1; then
    echo "RULES ok"
    { [ -f "$BASE/run/acc" ] && cat "$BASE/run/acc"; fwd_counters; } | sum_counters | sed 's/^/FWD /'
  elif [ -s "$NODE_DIR/forwards" ]; then
    echo "RULES missing"
  fi
  # 到下一跳的延迟
  if [ -s "$BASE/run/resolved" ]; then
    local ip
    for ip in $(awk '$3!="UNRESOLVED"{print $3}' "$BASE/run/resolved" | sort -u); do
      ( r=$(ping -c 3 -i 0.2 -W 1 -q "$ip" 2>/dev/null | awk -F'/' '/^rtt|^round-trip/{printf "%.0f", $5}')
        echo "PING $ip ${r:--1}" ) &
    done
    wait
  fi
}

diag_local() {
  load_node_env
  title "节点 $NODE_NAME 诊断信息"
  echo "${BLD}# WireGuard${RST}"; wg show 2>/dev/null || echo "(未运行)"
  echo; echo "${BLD}# 转发规则 (nat WGR_PRE)${RST}"; ipt -t nat -nvL WGR_PRE 2>/dev/null || echo "(无)"
  echo; echo "${BLD}# 流量计数 (filter WGR_FWD)${RST}"; ipt -nvxL WGR_FWD 2>/dev/null || echo "(无)"
  echo; echo "${BLD}# 服务状态${RST}"
  local u
  for u in wgrelay.service wgrelay-check.timer wg-quick@wgr0 wg-quick@wgc0 wgr-ss wgr-snell; do
    printf '  %-22s %s\n' "$u" "$(systemctl is-active "$u" 2>/dev/null)"
  done
  local _ptf _ptn
  for _ptf in /etc/systemd/system/wgr-pt-*.service; do
    [ -e "$_ptf" ] || continue
    _ptn=$(basename "$_ptf" .service)
    printf '  %-22s %s\n' "$_ptn" "$(systemctl is-active "$_ptn" 2>/dev/null)"
  done
  echo; echo "${BLD}# 内核转发${RST} ip_forward=$(sysctl -n net.ipv4.ip_forward 2>/dev/null)  tcp_be_liberal=$(sysctl -n net.netfilter.nf_conntrack_tcp_be_liberal 2>/dev/null || echo -)  拥塞控制=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null)  队列=$(sysctl -n net.core.default_qdisc 2>/dev/null)"
}

# ============================================================
#  BBR 智能调优引擎（节点端：硬件/BDP 计算 · 应用/回滚 · 双向测速）
# ============================================================
BBR_SYSCTL_KEYS="net.core.default_qdisc net.ipv4.tcp_congestion_control net.core.rmem_max net.core.wmem_max net.core.rmem_default net.core.wmem_default net.ipv4.tcp_rmem net.ipv4.tcp_wmem net.ipv4.udp_rmem_min net.ipv4.udp_wmem_min net.ipv4.tcp_notsent_lowat net.ipv4.tcp_adv_win_scale net.core.netdev_max_backlog net.core.somaxconn net.ipv4.tcp_max_syn_backlog net.core.optmem_max net.ipv4.tcp_slow_start_after_idle net.ipv4.tcp_mtu_probing net.ipv4.tcp_window_scaling net.ipv4.tcp_sack net.ipv4.tcp_timestamps net.ipv4.tcp_fastopen net.ipv4.tcp_tw_reuse net.ipv4.tcp_fin_timeout net.ipv4.tcp_keepalive_time net.ipv4.tcp_keepalive_intvl net.ipv4.tcp_keepalive_probes net.ipv4.tcp_ecn"

bbr_default_nic() {
  ip -4 route show default 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}'
}
bbr_detect_ver() {
  local avail mv krel
  avail=$(cat /proc/sys/net/ipv4/tcp_available_congestion_control 2>/dev/null)
  mv=$(cat /sys/module/tcp_bbr/version 2>/dev/null || modinfo -F version tcp_bbr 2>/dev/null)
  krel=$(uname -r 2>/dev/null)
  if [[ $mv == 3* ]]; then echo v3
  elif [[ $mv == 2* ]]; then echo v2
  elif [[ $avail == *bbr* ]]; then
    if [[ ${krel,,} == *xanmod* ]] && [ "$(printf '%s\n6.6\n' "${krel%%-*}" | sort -V | head -1)" = 6.6 ]; then
      echo v3
    else
      echo v1
    fi
  elif [[ $avail == *bbr2* ]]; then echo v2
  elif [[ $avail == *bbrplus* ]]; then echo plus
  else echo none; fi
}
bbr_qdisc_ok() { # bbr_qdisc_ok fq|fq_codel|cake
  local q=$1 krel
  krel=$(uname -r 2>/dev/null)
  modprobe -q "sch_$q" 2>/dev/null || true
  if [ "$(sysctl -n net.core.default_qdisc 2>/dev/null)" = "$q" ]; then return 0; fi
  grep -qw "sch_$q" /proc/modules 2>/dev/null && return 0
  grep -q "sch_${q}\.ko" "/lib/modules/$krel/modules.builtin" 2>/dev/null && return 0
  grep -q "sch_${q}\.ko" "/lib/modules/$krel/modules.dep" 2>/dev/null && return 0
  [ "$q" = fq ] || [ "$q" = fq_codel ]
}
bbr_apply_qdisc_live() { # bbr_apply_qdisc_live fq|fq_codel|cake —— 立即刷新主网卡队列（无需重启）
  local q=$1 nic
  has tc || return 0
  nic=$(bbr_default_nic)
  [ -n "$nic" ] || return 0
  if [ "$q" = cake ]; then
    tc qdisc replace dev "$nic" root cake besteffort nat wash 2>/dev/null \
      || tc qdisc replace dev "$nic" root cake 2>/dev/null \
      || tc qdisc replace dev "$nic" root fq_codel 2>/dev/null \
      || tc qdisc replace dev "$nic" root fq 2>/dev/null || true
  else
    tc qdisc replace dev "$nic" root "$q" 2>/dev/null || true
  fi
}
bbr_backup_local() { # 首次调优前自动备份原始内核网络参数，支持一键回滚
  [ -f "$BBR_BAK" ] && return 0
  mkdir -p "$BASE"
  local k v nic nq
  nic=$(bbr_default_nic)
  nq=""; [ -n "$nic" ] && has tc && nq=$(tc qdisc show dev "$nic" 2>/dev/null | awk 'NR==1{print $2}')
  {
    echo "# wgrelay bbr backup $(date '+%F %T')"
    echo "# orig_nic=${nic:-}"
    echo "# orig_qdisc=${nq:-}"
    for k in $BBR_SYSCTL_KEYS; do
      v=$(sysctl -n "$k" 2>/dev/null) || continue
      [ -n "$v" ] && printf '%s = %s\n' "$k" "$v"
    done
  } > "$BBR_BAK.tmp" && mv -f "$BBR_BAK.tmp" "$BBR_BAK"
  chmod 600 "$BBR_BAK"
}
bbr_calc_conf() { # bbr_calc_conf profile mem_mb cpus rtt_ms bw_mbps [cca] [qdisc] -> 输出 sysctl 配置文本
  local prof=${1:-auto} mem=${2:-1024} cpus=${3:-1} rtt=${4:-60} bw=${5:-500} cca=${6:-} qdisc=${7:-}
  [[ $mem =~ ^[0-9]+$ ]] || mem=1024; [ "$mem" -lt 128 ] && mem=128
  [[ $cpus =~ ^[0-9]+$ ]] || cpus=1;  [ "$cpus" -lt 1 ] && cpus=1
  [[ $rtt =~ ^[0-9]+$ ]] || rtt=60;   [ "$rtt" -lt 5 ] && rtt=5; [ "$rtt" -gt 500 ] && rtt=500
  [[ $bw =~ ^[0-9]+$ ]] || bw=500;    [ "$bw" -lt 20 ] && bw=20; [ "$bw" -gt 10000 ] && bw=10000

  # 按物理内存计算安全缓冲区上限（防止低配 512M/1G VPS OOM）
  local cap=33554432
  if   [ "$mem" -lt 384 ];  then cap=8388608
  elif [ "$mem" -lt 768 ];  then cap=16777216
  elif [ "$mem" -lt 1800 ]; then cap=33554432
  elif [ "$mem" -lt 3800 ]; then cap=67108864
  else cap=134217728; fi

  # BDP (bytes) = bw(Mbps) * rtt(ms) * 125
  local bdp=$(( bw * rtt * 125 )) target min_b max_b notsent adv_win tcp_rdef tcp_wdef backlog somax optmem buf_def
  case $prof in
    balanced)
      [ -z "$qdisc" ] && qdisc=fq
      min_b=8388608; max_b=$(( cap < 33554432 ? cap : 33554432 ))
      target=$(( bdp * 2 ))
      notsent=131072; adv_win=1; tcp_rdef=131072; tcp_wdef=65536 ;;
    highspeed)
      [ -z "$qdisc" ] && qdisc=fq
      min_b=$(( cap < 33554432 ? cap : 33554432 )); max_b=$cap
      target=$(( bdp * 4 ))
      notsent=524288; adv_win=2; tcp_rdef=262144; tcp_wdef=131072 ;;
    cake)
      [ -z "$qdisc" ] && qdisc=cake
      min_b=8388608; max_b=$(( cap < 33554432 ? cap : 33554432 ))
      target=$(( bdp * 2 ))
      notsent=65536; adv_win=1; tcp_rdef=131072; tcp_wdef=65536 ;;
    fq_codel)
      [ -z "$qdisc" ] && qdisc=fq_codel
      min_b=8388608; max_b=$(( cap < 33554432 ? cap : 33554432 ))
      target=$(( bdp * 2 ))
      notsent=131072; adv_win=1; tcp_rdef=131072; tcp_wdef=65536 ;;
    *) # auto / custom
      [ -z "$qdisc" ] && qdisc=fq
      if [ "$rtt" -ge 100 ] || [ "$bw" -ge 800 ]; then
        min_b=$(( cap < 16777216 ? cap : 16777216 )); max_b=$cap
        target=$(( bdp * 3 ))
        notsent=262144; adv_win=2; tcp_rdef=262144; tcp_wdef=131072
      else
        min_b=$(( cap < 16777216 ? cap : 16777216 )); max_b=$(( cap < 33554432 ? cap : 33554432 ))
        target=$(( bdp * 2 ))
        notsent=131072; adv_win=1; tcp_rdef=131072; tcp_wdef=65536
      fi ;;
  esac
  [ -z "$cca" ] && cca=bbr
  [ "$target" -lt "$min_b" ] && target=$min_b
  [ "$target" -gt "$max_b" ] && target=$max_b

  # 向上规整到 4M/8M/16M/32M/64M/128M（不超过 max_b）
  local buf_max=4194304 s
  for s in 4194304 8388608 16777216 33554432 67108864 134217728; do
    buf_max=$s
    [ "$s" -ge "$target" ] && break
  done
  [ "$buf_max" -gt "$max_b" ] && buf_max=$max_b

  if [ "$mem" -lt 768 ]; then
    buf_def=262144; backlog=4096; somax=4096; optmem=65536
  elif [ "$mem" -lt 1800 ]; then
    buf_def=1048576; backlog=16384; somax=8192; optmem=131072
  else
    buf_def=2097152; backlog=32768; somax=16384; optmem=262144
    [ "$prof" = highspeed ] && [ "$cpus" -ge 2 ] && backlog=65536
  fi

  cat <<EOF
$MARK  bbr
# profile=$prof
# rtt=$rtt
# bw=$bw
# cca=$cca
# qdisc=$qdisc
# bdp_kb=$(( bdp / 1024 ))
# buf_mb=$(( buf_max / 1048576 ))
net.core.default_qdisc = $qdisc
net.ipv4.tcp_congestion_control = $cca
net.core.rmem_max = $buf_max
net.core.wmem_max = $buf_max
net.core.rmem_default = $buf_def
net.core.wmem_default = $buf_def
net.core.optmem_max = $optmem
net.core.netdev_max_backlog = $backlog
net.core.somaxconn = $somax
net.ipv4.tcp_max_syn_backlog = $somax
net.ipv4.tcp_rmem = 4096 $tcp_rdef $buf_max
net.ipv4.tcp_wmem = 4096 $tcp_wdef $buf_max
net.ipv4.udp_rmem_min = 16384
net.ipv4.udp_wmem_min = 16384
net.ipv4.tcp_notsent_lowat = $notsent
net.ipv4.tcp_adv_win_scale = $adv_win
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.tcp_mtu_probing = 1
net.ipv4.tcp_window_scaling = 1
net.ipv4.tcp_sack = 1
net.ipv4.tcp_timestamps = 1
net.ipv4.tcp_fastopen = 3
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_fin_timeout = 15
net.ipv4.tcp_keepalive_time = 300
net.ipv4.tcp_keepalive_intvl = 30
net.ipv4.tcp_keepalive_probes = 5
net.ipv4.tcp_ecn = 2
EOF
}

bbr_probe_local() { # 输出机器可读的本机 BBR 与内核网络参数
  modprobe -q tcp_bbr 2>/dev/null || true
  modprobe -q tcp_bbr2 2>/dev/null || true
  modprobe -q tcp_bbrplus 2>/dev/null || true
  local nic nq mem cpus avail qlist="" q prof
  nic=$(bbr_default_nic)
  nq=""; [ -n "$nic" ] && has tc && nq=$(tc qdisc show dev "$nic" 2>/dev/null | awk 'NR==1{print $2}')
  mem=$(awk '/^MemTotal/{printf "%d", $2/1024}' /proc/meminfo 2>/dev/null || echo 512)
  cpus=$(nproc 2>/dev/null || grep -c '^processor' /proc/cpuinfo 2>/dev/null || echo 1)
  avail=$(cat /proc/sys/net/ipv4/tcp_available_congestion_control 2>/dev/null)
  for q in fq fq_codel cake; do bbr_qdisc_ok "$q" && qlist+="$q "; done
  prof=$(awk -F= '/^# profile=/{print $2; exit}' "$BBR_CONF" 2>/dev/null)
  echo "KERNEL=$(uname -r 2>/dev/null || echo -)"
  echo "MEM_MB=${mem:-512}"
  echo "CPUS=${cpus:-1}"
  echo "NIC=${nic:--}"
  echo "BBR_VER=$(bbr_detect_ver)"
  echo "AVAIL_CCA=${avail:-cubic}"
  echo "AVAIL_QDISC=${qlist% }"
  echo "CCA=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo -)"
  echo "DEF_QDISC=$(sysctl -n net.core.default_qdisc 2>/dev/null || echo -)"
  echo "NIC_QDISC=${nq:--}"
  echo "RMEM_MAX=$(sysctl -n net.core.rmem_max 2>/dev/null || echo 0)"
  echo "WMEM_MAX=$(sysctl -n net.core.wmem_max 2>/dev/null || echo 0)"
  echo "TCP_RMEM=$(sysctl -n net.ipv4.tcp_rmem 2>/dev/null | tr '\t' ' ')"
  echo "TCP_WMEM=$(sysctl -n net.ipv4.tcp_wmem 2>/dev/null | tr '\t' ' ')"
  echo "NOTSENT=$(sysctl -n net.ipv4.tcp_notsent_lowat 2>/dev/null || echo -)"
  echo "SLOW_START=$(sysctl -n net.ipv4.tcp_slow_start_after_idle 2>/dev/null || echo -)"
  echo "MTU_PROBE=$(sysctl -n net.ipv4.tcp_mtu_probing 2>/dev/null || echo -)"
  echo "TFO=$(sysctl -n net.ipv4.tcp_fastopen 2>/dev/null || echo -)"
  echo "ADV_WIN=$(sysctl -n net.ipv4.tcp_adv_win_scale 2>/dev/null || echo -)"
  echo "BACKLOG=$(sysctl -n net.core.netdev_max_backlog 2>/dev/null || echo -)"
  echo "ECN=$(sysctl -n net.ipv4.tcp_ecn 2>/dev/null || echo -)"
  echo "PROFILE=${prof:-none}"
  echo "HAS_BACKUP=$([ -f "$BBR_BAK" ] && echo 1 || echo 0)"
  echo "HAS_PY3=$(has python3 && echo 1 || echo 0)"
  echo "HAS_TC=$(has tc && echo 1 || echo 0)"
}

bbr_apply_local() { # bbr_apply_local [profile] [rtt] [bw] [cca] [qdisc] [--temp]
  need_root
  local prof=${1:-} rtt=${2:-} bw=${3:-} cca=${4:-} qdisc=${5:-} temp=0
  [ "${6:-}" = --temp ] && temp=1
  if [ -z "$prof" ] && [ -f "$NODE_DIR/bbr.env" ]; then
    local BBR_PROFILE="" BBR_RTT="" BBR_BW="" BBR_CCA="" BBR_QDISC=""
    . "$NODE_DIR/bbr.env"
    prof=$BBR_PROFILE; rtt=$BBR_RTT; bw=$BBR_BW; cca=$BBR_CCA; qdisc=$BBR_QDISC
  fi
  [ -z "$prof" ] && prof=auto
  [ -z "$rtt" ] && rtt=60
  [ -z "$bw" ] && bw=500

  bbr_backup_local

  # 探测并回退可用的 CCA / qdisc
  [ -z "$cca" ] && cca=bbr
  modprobe -q "tcp_$cca" 2>/dev/null || true
  modprobe -q tcp_bbr 2>/dev/null || true
  local avail; avail=$(cat /proc/sys/net/ipv4/tcp_available_congestion_control 2>/dev/null)
  if [[ " $avail " != *" $cca "* ]]; then
    if [[ " $avail " == *" bbr "* ]]; then
      [ $temp = 0 ] && warn "内核不支持拥塞算法 $cca，已自动切换为 bbr"
      cca=bbr
    else
      [ $temp = 0 ] && warn "内核不支持 BBR（当前 $(uname -r)，需内核 ≥ 4.9），将保留 cubic 并仅优化缓冲区参数"
      cca=cubic
    fi
  fi
  if [ -z "$qdisc" ]; then
    case $prof in cake) qdisc=cake ;; fq_codel) qdisc=fq_codel ;; *) qdisc=fq ;; esac
  fi
  if ! bbr_qdisc_ok "$qdisc"; then
    if [ "$qdisc" = cake ] && bbr_qdisc_ok fq_codel; then
      [ $temp = 0 ] && warn "内核不支持 sch_cake，已自动降级为 fq_codel"
      qdisc=fq_codel
    elif bbr_qdisc_ok fq; then
      [ $temp = 0 ] && warn "内核不支持队列算法 $qdisc，已自动降级为 fq"
      qdisc=fq
    else
      qdisc=fq_codel
    fi
  fi

  local mem cpus tmp
  mem=$(awk '/^MemTotal/{printf "%d", $2/1024}' /proc/meminfo 2>/dev/null || echo 1024)
  cpus=$(nproc 2>/dev/null || grep -c '^processor' /proc/cpuinfo 2>/dev/null || echo 1)
  tmp=$(mktemp)
  bbr_calc_conf "$prof" "$mem" "$cpus" "$rtt" "$bw" "$cca" "$qdisc" > "$tmp"

  if [ $temp = 1 ]; then
    sysctl -q -e -p "$tmp" >/dev/null 2>&1
    bbr_apply_qdisc_live "$qdisc"
    rm -f "$tmp"
  else
    rm -f /etc/sysctl.d/99-wgrelay-bbr.conf
    install -m 644 "$tmp" "$BBR_CONF"
    rm -f "$tmp"
    sysctl -q -e -p "$BBR_CONF" >/dev/null 2>&1
    bbr_apply_qdisc_live "$qdisc"
    local cur_cca cur_q nic nq bmb
    cur_cca=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null)
    cur_q=$(sysctl -n net.core.default_qdisc 2>/dev/null)
    nic=$(bbr_default_nic); nq=""; [ -n "$nic" ] && has tc && nq=$(tc qdisc show dev "$nic" 2>/dev/null | awk 'NR==1{print $2}')
    bmb=$(awk -F= '/^# buf_mb=/{print $2; exit}' "$BBR_CONF" 2>/dev/null)
    ok "BBR 已应用：方案=${BLD}$prof${RST} · CCA=${GRN}$cur_cca($(bbr_detect_ver))${RST} · 队列=${CYN}${nq:-$cur_q}${RST} · 窗口=${bmb:-?}MB（RTT=${rtt}ms · 带宽=${bw}M · 内存=${mem}MB）"
  fi
}

bbr_rollback_local() { # 一键恢复调优前的原始内核网络参数
  need_root
  rm -f /etc/sysctl.d/99-wgrelay-bbr.conf "$BBR_CONF"
  if [ -f "$BBR_BAK" ]; then
    sysctl -q -e -p "$BBR_BAK" >/dev/null 2>&1
    local onic oq
    onic=$(awk -F= '/^# orig_nic=/{print $2; exit}' "$BBR_BAK")
    oq=$(awk -F= '/^# orig_qdisc=/{print $2; exit}' "$BBR_BAK")
    if [ -n "$onic" ] && has tc; then
      if [ -n "$oq" ] && [ "$oq" != noqueue ] && [ "$oq" != mq ]; then
        tc qdisc replace dev "$onic" root "$oq" 2>/dev/null || tc qdisc del dev "$onic" root 2>/dev/null || true
      else
        tc qdisc del dev "$onic" root 2>/dev/null || true
      fi
    fi
    rm -f "$BBR_BAK"
    ok "已恢复原始内核网络参数（CCA=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null), 队列=$(sysctl -n net.core.default_qdisc 2>/dev/null)）"
  else
    sysctl --system >/dev/null 2>&1 || true
    local nic; nic=$(bbr_default_nic)
    [ -n "$nic" ] && has tc && tc qdisc del dev "$nic" root 2>/dev/null || true
    ok "已清除 WireGuard-Relay BBR 配置并重载系统默认参数"
  fi
}

bbr_reapply_qdisc_if_managed() { # 开机或规则重建时确保主网卡实时队列与 BBR 配置一致
  [ -f "$BBR_CONF" ] || return 0
  local q; q=$(awk -F= '/^# qdisc=/{print $2; exit}' "$BBR_CONF" 2>/dev/null)
  [ -n "$q" ] && bbr_apply_qdisc_live "$q"
}

bbr_bench_srv_local() { # bbr_bench_srv_local <port> <token> [timeout] —— 节点间双向测速临时服务端
  need_root
  local port=${1:-$BBR_BENCH_PORT} tok=${2:-} tout=${3:-180}
  [ -n "$tok" ] || die "缺少测速 token"
  need_cmds python3:python3 || die "需要 python3 运行内置测速服务"
  _bbr_srv_cleanup() {
    while iptables -w -D INPUT -p tcp --dport "$port" -m comment --comment wgr-bbr-bench -j ACCEPT 2>/dev/null; do :; done
    if has firewall-cmd && systemctl is-active -q firewalld 2>/dev/null; then
      firewall-cmd -q --remove-port="$port/tcp" 2>/dev/null || true
    fi
  }
  trap _bbr_srv_cleanup EXIT INT TERM
  iptables -w -C INPUT -p tcp --dport "$port" -m comment --comment wgr-bbr-bench -j ACCEPT 2>/dev/null \
    || iptables -w -I INPUT 1 -p tcp --dport "$port" -m comment --comment wgr-bbr-bench -j ACCEPT 2>/dev/null || true
  if has firewall-cmd && systemctl is-active -q firewalld 2>/dev/null; then
    firewall-cmd -q --add-port="$port/tcp" 2>/dev/null || true
  fi
  python3 - "$port" "$tok" "$tout" <<'PY'
import socket, socketserver, sys, threading, time
PORT, TOK, TOUT = int(sys.argv[1]), sys.argv[2], int(sys.argv[3])
CHUNK = b'W' * 131072
class H(socketserver.BaseRequestHandler):
    def handle(self):
        c = self.request; c.settimeout(15)
        buf = b''
        while b'\n' not in buf and len(buf) < 256:
            d = c.recv(256)
            if not d: return
            buf += d
        line, rest = buf.split(b'\n', 1)
        parts = line.decode('latin1').strip().split()
        if len(parts) < 2 or parts[1] != TOK: return
        cmd = parts[0]
        if cmd == 'PING':
            c.sendall(b'PONG\n')
        elif cmd == 'UP':
            total = len(rest)
            while True:
                try: d = c.recv(131072)
                except OSError: break
                if not d: break
                total += len(d)
            try: c.sendall(f'OK {total}\n'.encode())
            except OSError: pass
        elif cmd == 'DN':
            secs = min(max(float(parts[2]) if len(parts) > 2 else 4.0, 1.0), 20.0)
            end = time.monotonic() + secs
            try:
                while time.monotonic() < end:
                    c.sendall(CHUNK)
            except OSError: pass
class S(socketserver.ThreadingMixIn, socketserver.TCPServer):
    daemon_threads = True; allow_reuse_address = True
srv = S(('0.0.0.0', PORT), H)
t = threading.Timer(TOUT, srv.shutdown); t.daemon = True; t.start()
print('READY', flush=True)
try: srv.serve_forever()
finally: srv.server_close()
PY
}

bbr_bench_cli_local() { # bbr_bench_cli_local <host> <port> <token> [secs] [streams] -> BENCH_OK up dn rtt retrans
  local host=$1 port=${2:-$BBR_BENCH_PORT} tok=${3:-} secs=${4:-4} streams=${5:-4}
  has python3 || { echo "BENCH_ERR 缺少python3"; return 1; }
  python3 - "$host" "$port" "$tok" "$secs" "$streams" <<'PY'
import socket, sys, threading, time
HOST, PORT, TOK, SECS, N = sys.argv[1], int(sys.argv[2]), sys.argv[3], float(sys.argv[4]), int(sys.argv[5])
CHUNK = b'W' * 131072
def get_retrans():
    try:
        lines = open('/proc/net/snmp').read().splitlines()
        for i in range(0, len(lines) - 1):
            if lines[i].startswith('Tcp:') and lines[i+1].startswith('Tcp:'):
                ks = lines[i].split(); vs = lines[i+1].split()
                if 'RetransSegs' in ks: return int(vs[ks.index('RetransSegs')])
    except Exception: pass
    return 0
rtts = []
for _ in range(3):
    try:
        t0 = time.monotonic()
        s = socket.create_connection((HOST, PORT), 5)
        s.settimeout(5)
        s.sendall(f'PING {TOK}\n'.encode())
        r = s.recv(16); s.close()
        if b'PONG' in r: rtts.append((time.monotonic() - t0) * 1000.0)
    except OSError as e:
        print(f'BENCH_ERR 无法连接测速端({e})'); sys.exit(1)
if not rtts:
    print('BENCH_ERR 测速端鉴权失败'); sys.exit(1)
rtt = sorted(rtts)[len(rtts) // 2]

ret0 = get_retrans()
# 上行测试（本机 -> 对端）
up_bytes = [0] * N
def run_up(idx):
    try:
        s = socket.create_connection((HOST, PORT), 5)
        s.settimeout(SECS + 5)
        s.sendall(f'UP {TOK}\n'.encode())
        end = time.monotonic() + SECS; sent = 0
        while time.monotonic() < end:
            s.sendall(CHUNK); sent += len(CHUNK)
        s.shutdown(socket.SHUT_WR)
        try:
            resp = s.recv(64).decode('latin1').strip().split()
            if len(resp) >= 2 and resp[0] == 'OK': sent = int(resp[1])
        except OSError: pass
        s.close(); up_bytes[idx] = sent
    except OSError: pass
t0 = time.monotonic()
ts = [threading.Thread(target=run_up, args=(i,)) for i in range(N)]
for t in ts: t.start()
for t in ts: t.join()
dt_up = max(time.monotonic() - t0, 0.2)
up_mbps = (sum(up_bytes) * 8.0) / (dt_up * 1e6)

time.sleep(0.3)
# 下行测试（对端 -> 本机）
dn_bytes = [0] * N
def run_dn(idx):
    try:
        s = socket.create_connection((HOST, PORT), 5)
        s.settimeout(SECS + 5)
        s.sendall(f'DN {TOK} {SECS}\n'.encode())
        got = 0
        while True:
            d = s.recv(131072)
            if not d: break
            got += len(d)
        s.close(); dn_bytes[idx] = got
    except OSError: pass
t0 = time.monotonic()
ts = [threading.Thread(target=run_dn, args=(i,)) for i in range(N)]
for t in ts: t.start()
for t in ts: t.join()
dt_dn = max(time.monotonic() - t0, 0.2)
dn_mbps = (sum(dn_bytes) * 8.0) / (dt_dn * 1e6)
ret_delta = max(get_retrans() - ret0, 0)
if up_mbps <= 0 and dn_mbps <= 0:
    print('BENCH_ERR 测速吞吐为0'); sys.exit(1)
print(f'BENCH_OK {up_mbps:.2f} {dn_mbps:.2f} {rtt:.1f} {ret_delta}')
PY
}

bbr_bench_pub_local() { # bbr_bench_pub_local [secs] [dn_url] [up_url] —— 单机公网双向测速（无需第二台机器）
  local secs=${1:-6} dn_url=${2:-https://speed.cloudflare.com/__down?bytes=67108864} up_url=${3:-https://speed.cloudflare.com/__up}
  has curl || { echo "BENCH_ERR 缺少curl"; return 1; }
  local ret0=0 ret1=0 rtt up_mbps dn_mbps tmp_dn tmp_up
  ret0=$(awk '/^Tcp:/{if(!h){for(i=1;i<=NF;i++)if($i=="RetransSegs")c=i;h=1}else if(c){print $c;exit}}' /proc/net/snmp 2>/dev/null || echo 0)
  tmp_dn=$(mktemp); tmp_up=$(mktemp)
  # 双流并行下行测速
  ( curl -4 -sS -o /dev/null --connect-timeout 5 --max-time "$secs" -w '%{speed_download} %{time_connect}\n' "$dn_url" 2>/dev/null > "$tmp_dn.1" ) &
  ( curl -4 -sS -o /dev/null --connect-timeout 5 --max-time "$secs" -w '%{speed_download} %{time_connect}\n' "$dn_url" 2>/dev/null > "$tmp_dn.2" ) &
  wait
  dn_mbps=$(awk '{s+=$1} END{printf "%.2f", (s*8)/1000000}' "$tmp_dn.1" "$tmp_dn.2" 2>/dev/null)
  rtt=$(awk '$2>0{s+=$2;n++} END{if(n>0)printf "%.1f", (s/n)*1000; else print "0.0"}' "$tmp_dn.1" "$tmp_dn.2" 2>/dev/null)
  sleep 0.3
  # 双流并行上行测速（每流最多 20MB，受 secs 限制）
  ( dd if=/dev/zero bs=1M count=20 2>/dev/null | curl -4 -sS -o /dev/null --connect-timeout 5 --max-time "$secs" -X POST --data-binary @- -w '%{speed_upload}\n' "$up_url" 2>/dev/null > "$tmp_up.1" ) &
  ( dd if=/dev/zero bs=1M count=20 2>/dev/null | curl -4 -sS -o /dev/null --connect-timeout 5 --max-time "$secs" -X POST --data-binary @- -w '%{speed_upload}\n' "$up_url" 2>/dev/null > "$tmp_up.2" ) &
  wait
  up_mbps=$(awk '{s+=$1} END{printf "%.2f", (s*8)/1000000}' "$tmp_up.1" "$tmp_up.2" 2>/dev/null)
  rm -f "$tmp_dn" "$tmp_dn.1" "$tmp_dn.2" "$tmp_up" "$tmp_up.1" "$tmp_up.2"
  ret1=$(awk '/^Tcp:/{if(!h){for(i=1;i<=NF;i++)if($i=="RetransSegs")c=i;h=1}else if(c){print $c;exit}}' /proc/net/snmp 2>/dev/null || echo 0)
  local ret_delta=$(( ${ret1:-0} - ${ret0:-0} )); [ $ret_delta -lt 0 ] && ret_delta=0
  if awk -v u="${up_mbps:-0}" -v d="${dn_mbps:-0}" 'BEGIN{exit !(u<=0 && d<=0)}'; then
    echo "BENCH_ERR 公网测速失败（请检查出网连通性或改用节点间测速）"; return 1
  fi
  printf 'BENCH_OK %s %s %s %s\n' "${up_mbps:-0.00}" "${dn_mbps:-0.00}" "${rtt:-0.0}" "$ret_delta"
}

bbr_score() { # bbr_score up_mbps dn_mbps retrans [secs] -> 综合评分（兼顾上下行均衡与低重传）
  awk -v up="${1:-0}" -v dn="${2:-0}" -v ret="${3:-0}" -v secs="${4:-4}" 'BEGIN{
    tot = up + dn
    mn = (up < dn) ? up : dn
    eff = 0.7 * tot + 0.6 * mn
    mb = (tot * secs) / 8.0; if (mb < 1) mb = 1
    r100 = (ret * 100.0) / mb
    pen = 1.0 / (1.0 + r100 * 0.005)
    if (pen < 0.85) pen = 0.85
    printf "%.1f", eff * pen
  }'
}

BBR_CMD="$BIN _bbr_apply auto"

self_install() {
  [ "$(readlink -f "$0" 2>/dev/null)" = "$BIN" ] && return 0
  mkdir -p "$(dirname "$BIN")"
  if [ -f "$0" ] && grep -q "WireGuard-Relay" "$0" 2>/dev/null; then
    cp -f "$0" "$BIN.new"
  elif ! fetch_script "$BIN.new"; then
    warn "无法安装脚本到 $BIN（GitHub/镜像均下载失败）"; return 1
  fi
  chmod 755 "$BIN.new" && mv -f "$BIN.new" "$BIN"
}

# ============================================================
#  控制端：拓扑数据模型
# ============================================================
NODE_KEYS="N_NAME N_ID N_MODE N_SSH_HOST N_SSH_PORT N_SSH_USER N_PUB N_WG N_WG_PORT N_WG_TCP N_WG_TCP_PORT N_WG_PRIV N_WG_PUB N_MTU N_EXIT_WG N_EXIT_WG_PORT N_EXIT_WG_PRIV N_EXIT_WG_PUB N_EXIT_WGTCP N_EXIT_WGTCP_PORT N_EXIT_SS N_SS_PORT N_SS_METHOD N_SS_KEY N_EXIT_SNELL N_SNELL_PORT N_SNELL_VER N_SNELL_PSK N_SNELL_OBFS N_SNELL_OBFS_HOST N_SNELL_MODE N_BBR_PROFILE N_BBR_RTT N_BBR_BW N_BBR_CCA N_BBR_QDISC N_PROBE_PRIV N_PROBE_PUB N_AGENT_KEY N_LAN N_RELAY_VIA N_RELAY_HOST N_RELAY_PORT N_SSH_JUMP"
CHAIN_KEYS="C_NAME C_LABEL C_NODES C_HOPS C_PORT C_SVC C_ENTRY_ADDR C_MTU C_DNS C_SNELL_REUSE C_SNELL_TFO"
CLIENT_KEYS="K_NAME K_IP K_PRIV K_PUB K_PSK"

declare -A NV CV CHAIN_ERR
NODES=(); CHAINS=()

kv_save() { # kv_save 文件 键列表
  local f=$1 k; shift
  mkdir -p "$(dirname "$f")"
  { for k in $*; do printf "%s='%s'\n" "$k" "${!k//\'/}"; done; } > "$f.tmp" && mv -f "$f.tmp" "$f"
  chmod 600 "$f"
}
kv_clear() { local k; for k in $*; do unset "$k"; done; }

node_list() {
  local f
  for f in "$CTL"/nodes/*.env; do
    [ -e "$f" ] || continue
    printf '%s %s\n' "$(sed -n "s/^N_ID='\{0,1\}\([0-9]*\).*/\1/p" "$f")" "$(basename "$f" .env)"
  done | sort -n | awk '{print $2}'
}
chain_list() {
  local f
  for f in "$CTL"/chains/*.env; do [ -e "$f" ] && basename "$f" .env; done | sort
}
client_list() { # client_list 链路
  local f
  for f in "$CTL/clients/$1"/*.env; do [ -e "$f" ] && basename "$f" .env; done | sort \
    | awk '$0=="surge"||$0=="default"{print; next} {a[++n]=$0} END{for(i=1;i<=n;i++) print a[i]}'
}
node_load()   { kv_clear $NODE_KEYS;   [ -f "$CTL/nodes/$1.env" ]  && . "$CTL/nodes/$1.env"; }
chain_load()  { kv_clear $CHAIN_KEYS;  [ -f "$CTL/chains/$1.env" ] && . "$CTL/chains/$1.env"; }
client_load() { kv_clear $CLIENT_KEYS; [ -f "$CTL/clients/$1/$2.env" ] && . "$CTL/clients/$1/$2.env"; }
node_save()   { kv_save "$CTL/nodes/$N_NAME.env" $NODE_KEYS; }
chain_save()  { kv_save "$CTL/chains/$C_NAME.env" $CHAIN_KEYS; }
client_save() { kv_save "$CTL/clients/$1/$K_NAME.env" $CLIENT_KEYS; }

load_all() {
  NV=(); CV=(); CHAIN_ERR=(); NODES=(); CHAINS=()
  local n c k
  for n in $(node_list); do
    node_load "$n"; NODES+=("$n")
    for k in $NODE_KEYS; do NV[$n.$k]=${!k}; done
  done
  for c in $(chain_list); do
    chain_load "$c"; CHAINS+=("$c")
    for k in $CHAIN_KEYS; do CV[$c.$k]=${!k}; done
  done
  for c in "${CHAINS[@]}"; do CHAIN_ERR[$c]=$(chain_check "$c"); done
}

ctl_migrate() { # 为旧版本数据补充新字段
  local n changed=0
  for n in $(node_list); do
    node_load "$n"
    if { [ "$N_EXIT_WG" = 1 ] || [ "$N_EXIT_WGTCP" = 1 ]; } && [ -z "$N_PROBE_PRIV" ]; then
      N_PROBE_PRIV=$(wg genkey); N_PROBE_PUB=$(printf '%s' "$N_PROBE_PRIV" | wg pubkey); node_save; changed=1
    fi
  done
  [ $changed = 1 ] && mark_dirty
  return 0
}
node_exists()  { [ -f "$CTL/nodes/$1.env" ]; }
chain_exists() { [ -f "$CTL/chains/$1.env" ]; }
node_by_id()   { local n; for n in "${NODES[@]}"; do [ "${NV[$n.N_ID]}" = "$1" ] && { echo "$n"; return 0; }; done; return 1; }
local_node()   { local n; for n in "${NODES[@]}"; do [ "${NV[$n.N_MODE]}" = local ] && { echo "$n"; return 0; }; done; return 1; }
bb_ip()        { echo "$BB_NET.${NV[$1.N_ID]}"; }

next_node_id() {
  local i n used=" "
  for n in "${NODES[@]}"; do used+="${NV[$n.N_ID]} "; done
  for ((i = 1; i <= 250; i++)); do [[ $used == *" $i "* ]] || { echo $i; return; }; done
}

peer_endpoint() { # peer_endpoint 本端 对端 -> 对端供本端拨号的 IP:Port（为空表示等待对端连入）
  local x=$1 p=$2 port=${NV[$2.N_WG_PORT]}
  if [ "${NV[$x.N_RELAY_VIA]}" = "$p" ]; then
    if [ -n "${NV[$x.N_RELAY_HOST]}" ]; then echo "${NV[$x.N_RELAY_HOST]}:$port"; return; fi
    if [ -n "${NV[$p.N_LAN]}" ]; then echo "${NV[$p.N_LAN]}:$port"; return; fi
    if [ -n "${NV[$p.N_PUB]}" ]; then echo "${NV[$p.N_PUB]}:$port"; return; fi
  elif [ "${NV[$p.N_RELAY_VIA]}" = "$x" ] || [ "${NV[$p.N_SSH_JUMP]}" = "$x" ]; then
    if [ -n "${NV[$p.N_LAN]}" ]; then echo "${NV[$p.N_LAN]}:$port"; return; fi
    if [ -n "${NV[$p.N_PUB]}" ]; then echo "${NV[$p.N_PUB]}:$port"; return; fi
  elif [ "${NV[$p.N_MODE]}" = local ] && [ "${NV[$x.N_MODE]}" = ssh ] && [ -z "${NV[$x.N_SSH_JUMP]}" ] && [ -z "${NV[$x.N_PUB]}" ] && [ -n "${NV[$p.N_LAN]}" ]; then
    echo "${NV[$p.N_LAN]}:$port"; return
  elif [ "${NV[$x.N_MODE]}" = local ] && [ "${NV[$p.N_MODE]}" = ssh ] && [ -z "${NV[$p.N_SSH_JUMP]}" ] && [ -z "${NV[$p.N_PUB]}" ] && [ -n "${NV[$p.N_SSH_HOST]}" ]; then
    echo "${NV[$p.N_SSH_HOST]}:$port"; return
  elif [ -n "${NV[$p.N_PUB]}" ]; then
    echo "${NV[$p.N_PUB]}:$port"; return
  fi
}

peer_tcp_endpoint() { # peer_tcp_endpoint 本端 对端 -> 对端供本端拨号的 WG-TCP 伪装 IP:Port
  local x=$1 p=$2 port=${NV[$2.N_WG_TCP_PORT]}
  [ -n "$port" ] || return 0
  if [ "${NV[$x.N_RELAY_VIA]}" = "$p" ]; then
    if [ -n "${NV[$x.N_RELAY_HOST]}" ]; then echo "${NV[$x.N_RELAY_HOST]}:$port"; return; fi
    if [ -n "${NV[$p.N_LAN]}" ]; then echo "${NV[$p.N_LAN]}:$port"; return; fi
    if [ -n "${NV[$p.N_PUB]}" ]; then echo "${NV[$p.N_PUB]}:$port"; return; fi
  elif [ "${NV[$p.N_RELAY_VIA]}" = "$x" ] || [ "${NV[$p.N_SSH_JUMP]}" = "$x" ]; then
    if [ -n "${NV[$p.N_LAN]}" ]; then echo "${NV[$p.N_LAN]}:$port"; return; fi
    if [ -n "${NV[$p.N_PUB]}" ]; then echo "${NV[$p.N_PUB]}:$port"; return; fi
  elif [ "${NV[$p.N_MODE]}" = local ] && [ "${NV[$x.N_MODE]}" = ssh ] && [ -z "${NV[$x.N_SSH_JUMP]}" ] && [ -z "${NV[$x.N_PUB]}" ] && [ -n "${NV[$p.N_LAN]}" ]; then
    echo "${NV[$p.N_LAN]}:$port"; return
  elif [ "${NV[$x.N_MODE]}" = local ] && [ "${NV[$p.N_MODE]}" = ssh ] && [ -z "${NV[$x.N_SSH_JUMP]}" ] && [ -z "${NV[$x.N_PUB]}" ] && [ -n "${NV[$p.N_SSH_HOST]}" ]; then
    echo "${NV[$p.N_SSH_HOST]}:$port"; return
  elif [ -n "${NV[$p.N_PUB]}" ]; then
    echo "${NV[$p.N_PUB]}:$port"; return
  fi
}

is_exit_node() { # is_exit_node 节点 -> 0=该节点开启了任意落地服务
  [ "${NV[$1.N_EXIT_WG]}" = 1 ] || [ "${NV[$1.N_EXIT_WGTCP]}" = 1 ] || [ "${NV[$1.N_EXIT_SS]}" = 1 ] || [ "${NV[$1.N_EXIT_SNELL]}" = 1 ]
}

wgtcp_role() { # wgtcp_role 本端 对端 -> server | client（严格反对称：一方为 server 另一方必为 client）
  local x=$1 p=$2 ep_xp ep_px
  ep_xp=$(peer_tcp_endpoint "$x" "$p")
  ep_px=$(peer_tcp_endpoint "$p" "$x")
  if [ -n "$ep_xp" ] && [ -z "$ep_px" ]; then echo client; return; fi
  if [ -z "$ep_xp" ] && [ -n "$ep_px" ]; then echo server; return; fi
  local ex=0 ep=0
  is_exit_node "$x" && ex=1
  is_exit_node "$p" && ep=1
  if [ "$ex" != "$ep" ]; then
    [ "$ex" = 1 ] && echo server || echo client
    return
  fi
  if [ "${NV[$x.N_ID]:-0}" -gt "${NV[$p.N_ID]:-0}" ]; then echo server; else echo client; fi
}

hop_ok() { # hop_ok A B wg|wg-tcp|direct|direct-lan -> 0=可行
  local a=$1 b=$2 t=$3
  case $t in
    direct)     [ -n "${NV[$b.N_PUB]}" ] ;;
    direct-lan) [ -n "${NV[$b.N_LAN]}" ] ;;
    wg)         [ "${NV[$a.N_WG]}" = 1 ] && [ "${NV[$b.N_WG]}" = 1 ] && [ -n "$(peer_endpoint "$a" "$b")$(peer_endpoint "$b" "$a")" ] ;;
    wg-tcp)     [ "${NV[$a.N_WG]}" = 1 ] && [ "${NV[$b.N_WG]}" = 1 ] && [ "${NV[$a.N_WG_TCP]}" = 1 ] && [ "${NV[$b.N_WG_TCP]}" = 1 ] \
                && [ -n "$(peer_tcp_endpoint "$a" "$b")$(peer_tcp_endpoint "$b" "$a")" ] ;;
    *) return 1 ;;
  esac
}

chain_check() { # 输出错误信息；为空表示有效
  local c=$1 ns hs j n k
  read -ra ns <<<"${CV[$c.C_NODES]}"; read -ra hs <<<"${CV[$c.C_HOPS]}"
  k=$(( ${#ns[@]} - 1 ))
  for n in "${ns[@]}"; do [ -n "${NV[$n.N_ID]}" ] || { echo "节点 $n 不存在"; return; }; done
  [ ${#hs[@]} -eq $k ] || { echo "跳数配置错误"; return; }
  [ -n "${CV[$c.C_ENTRY_ADDR]}${NV[${ns[0]}.N_PUB]}" ] || { echo "入口 ${ns[0]} 没有公网入口地址"; return; }
  case ${CV[$c.C_SVC]} in
    wg)    [ "${NV[${ns[k]}.N_EXIT_WG]}" = 1 ]    || { echo "落地 ${ns[k]} 未开启 WireGuard 落地服务"; return; } ;;
    wgtcp) [ "${NV[${ns[k]}.N_EXIT_WGTCP]}" = 1 ] || { echo "落地 ${ns[k]} 未开启 WireGuard-TCP 伪装落地服务"; return; } ;;
    ss)    [ "${NV[${ns[k]}.N_EXIT_SS]}" = 1 ]    || { echo "落地 ${ns[k]} 未开启 SS2022 落地服务"; return; } ;;
    snell) [ "${NV[${ns[k]}.N_EXIT_SNELL]}" = 1 ] || { echo "落地 ${ns[k]} 未开启 Snell 落地服务"; return; } ;;
    *)     echo "未知的落地服务类型：${CV[$c.C_SVC]}"; return ;;
  esac
  for ((j = 0; j < k; j++)); do
    hop_ok "${ns[j]}" "${ns[j+1]}" "${hs[j]}" || { echo "${ns[j]} → ${ns[j+1]} 无法使用 $(hop_label "${hs[j]}")"; return; }
  done
}

hop_label() {
  case $1 in
    wg)         echo "WireGuard 隧道" ;;
    wg-tcp)     echo "WireGuard-TCP 伪装隧道 (FakeTCP)" ;;
    direct-lan) echo "iptables 内网/IX 直转" ;;
    *)          echo "iptables 直转" ;;
  esac
}
svc_label() { # svc_label wg|wgtcp|ss|snell [落地节点]
  case $1 in
    wg)    echo "WireGuard" ;;
    wgtcp) echo "WG-TCP" ;;
    ss)    echo "SS2022" ;;
    snell)
      if [ -n "${2:-}" ] && [ -n "${NV[$2.N_SNELL_VER]}" ]; then
        echo "Snell v${NV[$2.N_SNELL_VER]}"
      else
        echo "Snell"
      fi ;;
    *) echo "$1" ;;
  esac
}
svc_port() { # svc_port 节点 wg|wgtcp|ss|snell
  case $2 in
    wg)    echo "${NV[$1.N_EXIT_WG_PORT]}" ;;
    wgtcp) echo "${NV[$1.N_EXIT_WGTCP_PORT]}" ;;
    ss)    echo "${NV[$1.N_SS_PORT]}" ;;
    snell) echo "${NV[$1.N_SNELL_PORT]}" ;;
  esac
}
chain_proto() { # chain_proto 链路 -> udp | tcp | both（iptables 转发协议）
  local c=$1 exit
  case ${CV[$c.C_SVC]} in
    wg)    echo udp ;;
    wgtcp) echo tcp ;;
    ss)    echo both ;;
    snell)
      exit=$(last_of "${CV[$c.C_NODES]}")
      # Snell v5 支持 QUIC Proxy（需同端口 UDP），v4/v6 为 UDP-over-TCP（仅需 TCP）
      if [ "${NV[$exit.N_SNELL_VER]:-5}" = 5 ]; then echo both; else echo tcp; fi ;;
    *) echo both ;;
  esac
}
chain_fw_proto() { # chain_fw_proto 链路 -> UDP | TCP | TCP+UDP
  case $(chain_proto "$1") in
    udp) echo UDP ;;
    tcp) echo TCP ;;
    *)   echo TCP+UDP ;;
  esac
}
gen_snell_psk() { # 生成 32 位随机字母数字 PSK（符合 Snell v4/v5/v6 官方要求）
  local s=""
  while [ ${#s} -lt 32 ]; do
    s+=$(head -c 64 /dev/urandom | base64 | LC_ALL=C tr -dc 'A-Za-z0-9')
  done
  printf '%s' "${s:0:32}"
}

link_psk() { # 骨干链路预共享密钥（双方一致）
  local a=$1 b=$2 f
  [[ $a > $b ]] && { f=$a; a=$b; b=$f; }
  f="$CTL/links/${a}__${b}.psk"
  if [ ! -s "$f" ]; then mkdir -p "$CTL/links"; ( umask 077; wg genpsk > "$f" ); fi
  cat "$f"
}

used_ports() { # 所有已占用端口（全局）
  local n c f
  for n in "${NODES[@]}"; do
    echo "${NV[$n.N_SSH_PORT]:-22}"
    [ "${NV[$n.N_WG]}" = 1 ] && echo "${NV[$n.N_WG_PORT]}"
    [ "${NV[$n.N_WG]}" = 1 ] && [ "${NV[$n.N_WG_TCP]}" = 1 ] && echo "${NV[$n.N_WG_TCP_PORT]}"
    { [ "${NV[$n.N_EXIT_WG]}" = 1 ] || [ "${NV[$n.N_EXIT_WGTCP]}" = 1 ]; } && [ -n "${NV[$n.N_EXIT_WG_PORT]}" ] && echo "${NV[$n.N_EXIT_WG_PORT]}"
    [ "${NV[$n.N_EXIT_WGTCP]}" = 1 ] && echo "${NV[$n.N_EXIT_WGTCP_PORT]}"
    [ "${NV[$n.N_EXIT_SS]}" = 1 ] && echo "${NV[$n.N_SS_PORT]}"
    [ "${NV[$n.N_EXIT_SNELL]}" = 1 ] && echo "${NV[$n.N_SNELL_PORT]}"
    [ -n "${NV[$n.N_RELAY_PORT]}" ] && echo "${NV[$n.N_RELAY_PORT]}"
  done
  for c in "${CHAINS[@]}"; do echo "${CV[$c.C_PORT]}"; done
  for f in "$CTL"/forwards/*.list; do [ -e "$f" ] && awk '{print $2}' "$f"; done
  srv_enabled && echo "$SRV_PORT"
  echo 22
}
port_used() { used_ports | grep -qx "$1"; }
free_port() { local p=${1:-30001}; while port_used "$p"; do p=$((p + 1)); done; echo "$p"; }

next_client_ip() { # next_client_ip 落地节点
  local exit=$1 c k used=" " i ns
  for c in "${CHAINS[@]}"; do
    read -ra ns <<<"${CV[$c.C_NODES]}"
    [ "${ns[${#ns[@]}-1]}" = "$exit" ] || continue
    for k in $(client_list "$c"); do client_load "$c" "$k"; used+="${K_IP##*.} "; done
  done
  for ((i = 2; i <= 250; i++)); do [[ $used == *" $i "* ]] || { echo "$CL_NET.${NV[$exit.N_ID]}.$i"; return; }; done
}

client_create() { # client_create 链路 名称
  local c=$1 name=$2 ns
  read -ra ns <<<"${CV[$c.C_NODES]}"
  kv_clear $CLIENT_KEYS
  K_NAME=$name
  K_IP=$(next_client_ip "${ns[${#ns[@]}-1]}")
  [ -z "$K_IP" ] && { err "客户端地址已用尽"; return 1; }
  K_PRIV=$(wg genkey); K_PUB=$(printf '%s' "$K_PRIV" | wg pubkey); K_PSK=$(wg genpsk)
  client_save "$c"
}

# ---------- 编译：为某节点生成配置包 ----------
compile_node() { # compile_node 节点 输出目录
  local X=$1 out=$2 id=${NV[$1.N_ID]}
  rm -rf "$out"; mkdir -p "$out"; chmod 700 "$out"
  local c j k ns hs a b p
  declare -A peers=() pt_peers=()
  for c in "${CHAINS[@]}"; do
    [ -n "${CHAIN_ERR[$c]}" ] && continue
    read -ra ns <<<"${CV[$c.C_NODES]}"; read -ra hs <<<"${CV[$c.C_HOPS]}"
    for ((j = 0; j < ${#hs[@]}; j++)); do
      [ "${hs[j]}" = wg ] || [ "${hs[j]}" = wg-tcp ] || continue
      a=${ns[j]}; b=${ns[j+1]}
      if [ "$a" = "$X" ]; then
        peers[$b]=1; [ "${hs[j]}" = wg-tcp ] && pt_peers[$b]=1
      elif [ "$b" = "$X" ]; then
        peers[$a]=1; [ "${hs[j]}" = wg-tcp ] && pt_peers[$a]=1
      fi
    done
  done
  local pt_srv_need=0 pt_cli_need=0 pt_exit_need=0 role pid pep
  local -a pt_lines=()
  for p in $(printf '%s\n' "${!pt_peers[@]}" | sort); do
    role=$(wgtcp_role "$X" "$p")
    if [ "$role" = server ]; then
      pt_srv_need=1
    else
      pt_cli_need=1
      pid=${NV[$p.N_ID]}
      pep=$(peer_tcp_endpoint "$X" "$p")
      pt_lines+=("cli wgpc${pid} 127.0.0.1:$((PT_LOCAL_BASE + pid)) ${pep} ${PT_CLI_NET}.${pid}.1 ${PT_CLI_NET}.${pid}.2")
    fi
  done
  [ "${NV[$X.N_EXIT_WGTCP]}" = 1 ] && pt_exit_need=1
  if [ "$pt_srv_need" = 1 ] || [ "$pt_exit_need" = 1 ] || [ "$pt_cli_need" = 1 ]; then
    {
      echo "$MARK  node=$X phantun"
      [ "$pt_srv_need" = 1 ] && echo "srv wgp0 ${NV[$X.N_WG_TCP_PORT]} 127.0.0.1:${NV[$X.N_WG_PORT]} ${PT_SRV_NET}.0.1 ${PT_SRV_NET}.0.2"
      [ "$pt_exit_need" = 1 ] && echo "exit wgp1 ${NV[$X.N_EXIT_WGTCP_PORT]} 127.0.0.1:${NV[$X.N_EXIT_WG_PORT]} ${PT_SRV_NET}.1.1 ${PT_SRV_NET}.1.2"
      local _pl; for _pl in "${pt_lines[@]}"; do echo "$_pl"; done
    } > "$out/phantun.list"
  fi
  {
    echo "NODE_NAME='$X'"; echo "NODE_ID='$id'"; echo "BB_IP='$BB_NET.$id'"
    [ ${#peers[@]} -gt 0 ] && echo "WG_PORT='${NV[$X.N_WG_PORT]}'"
    [ "$pt_srv_need" = 1 ] && echo "WG_TCP_PORT='${NV[$X.N_WG_TCP_PORT]}'"
    [ "$pt_cli_need" = 1 ] && echo "PT_CLI_ACTIVE='1'"
    [ "${NV[$X.N_EXIT_WG]}" = 1 ] && echo "EXIT_WG_PORT='${NV[$X.N_EXIT_WG_PORT]}'"
    if [ "${NV[$X.N_EXIT_WGTCP]}" = 1 ]; then
      echo "EXIT_WGTCP_PORT='${NV[$X.N_EXIT_WGTCP_PORT]}'"
      echo "EXIT_WGTCP_LOCAL_UDP='${NV[$X.N_EXIT_WG_PORT]}'"
    fi
    if [ "${NV[$X.N_EXIT_WG]}" = 1 ] || [ "${NV[$X.N_EXIT_WGTCP]}" = 1 ]; then
      echo "CL_SUBNET='$CL_NET.$id.0/24'"
    fi
    [ "${NV[$X.N_EXIT_SS]}" = 1 ] && echo "SS_PORT='${NV[$X.N_SS_PORT]}'"
    if [ "${NV[$X.N_EXIT_SNELL]}" = 1 ]; then
      echo "SNELL_PORT='${NV[$X.N_SNELL_PORT]}'"
      echo "SNELL_VER='${NV[$X.N_SNELL_VER]:-5}'"
    fi
  } > "$out/node.env"

  # 骨干 WireGuard（wgr0）
  if [ ${#peers[@]} -gt 0 ]; then
    local wg_mtu=${NV[$X.N_MTU]:-1380}
    [ ${#pt_peers[@]} -gt 0 ] && [ "$wg_mtu" -gt 1360 ] && wg_mtu=1360
    {
      echo "[Interface]"
      echo "$MARK  node=$X"
      echo "Address = $BB_NET.$id/24"
      echo "ListenPort = ${NV[$X.N_WG_PORT]}"
      echo "PrivateKey = ${NV[$X.N_WG_PRIV]}"
      echo "MTU = $wg_mtu"
      for p in $(printf '%s\n' "${!peers[@]}" | sort); do
        echo
        echo "[Peer]"
        echo "# node: $p"
        if [ -n "${pt_peers[$p]:-}" ]; then
          role=$(wgtcp_role "$X" "$p")
          echo "# transport: wg-tcp ($role)"
          echo "PublicKey = ${NV[$p.N_WG_PUB]}"
          echo "PresharedKey = $(link_psk "$X" "$p")"
          echo "AllowedIPs = $BB_NET.${NV[$p.N_ID]}/32"
          if [ "$role" = client ]; then
            echo "Endpoint = 127.0.0.1:$((PT_LOCAL_BASE + ${NV[$p.N_ID]}))"
            echo "PersistentKeepalive = 25"
          fi
        else
          echo "PublicKey = ${NV[$p.N_WG_PUB]}"
          echo "PresharedKey = $(link_psk "$X" "$p")"
          echo "AllowedIPs = $BB_NET.${NV[$p.N_ID]}/32"
          local ep; ep=$(peer_endpoint "$X" "$p")
          if [ -n "$ep" ]; then
            echo "Endpoint = $ep"
            echo "PersistentKeepalive = 25"
          fi
        fi
      done
    } > "$out/wgr0.conf"
  fi

  # 转发规则
  : > "$out/forwards"
  local th tp proto
  for c in "${CHAINS[@]}"; do
    [ -n "${CHAIN_ERR[$c]}" ] && continue
    read -ra ns <<<"${CV[$c.C_NODES]}"; read -ra hs <<<"${CV[$c.C_HOPS]}"
    k=$(( ${#ns[@]} - 1 ))
    for ((j = 0; j < k; j++)); do
      [ "${ns[j]}" = "$X" ] || continue
      b=${ns[j+1]}
      case ${hs[j]} in
        wg|wg-tcp)  th=$(bb_ip "$b") ;;
        direct-lan) th=${NV[$b.N_LAN]} ;;
        *)          th=${NV[$b.N_PUB]} ;;
      esac
      if [ $((j + 1)) -eq $k ]; then tp=$(svc_port "$b" "${CV[$c.C_SVC]}"); else tp=${CV[$c.C_PORT]}; fi
      proto=$(chain_proto "$c")
      echo "$proto ${CV[$c.C_PORT]} $th $tp chain:$c" >> "$out/forwards"
    done
  done
  if [ -f "$CTL/forwards/$X.list" ]; then
    awk 'NF>=5{print $1, $2, $3, $4, "fwd:"$5}' "$CTL/forwards/$X.list" >> "$out/forwards"
  fi
  # 控制端中转接入：为经本机中转的无公网 IP 被控端（如 IX 机）转发控制端 TCP 端口
  if [ "${NV[$X.N_MODE]}" != local ] && srv_enabled; then
    local m rp rseen=" "
    for m in "${NODES[@]}"; do
      [ "${NV[$m.N_MODE]}" = agent ] && [ "${NV[$m.N_RELAY_VIA]}" = "$X" ] || continue
      rp=${NV[$m.N_RELAY_PORT]:-$SRV_PORT}
      [[ $rseen == *" $rp "* ]] && continue
      rseen+="$rp "
      echo "tcp $rp $SRV_HOST $SRV_PORT sys:ctlrelay-$rp" >> "$out/forwards"
    done
  fi

  # 落地：WireGuard / WireGuard-TCP 客户端接入（wgc0）
  if [ "${NV[$X.N_EXIT_WG]}" = 1 ] || [ "${NV[$X.N_EXIT_WGTCP]}" = 1 ]; then
    {
      echo "[Interface]"
      echo "$MARK  node=$X exit"
      echo "Address = $CL_NET.$id.1/24"
      echo "ListenPort = ${NV[$X.N_EXIT_WG_PORT]}"
      echo "PrivateKey = ${NV[$X.N_EXIT_WG_PRIV]}"
      echo "MTU = 1280"
      for c in "${CHAINS[@]}"; do
        [ -n "${CHAIN_ERR[$c]}" ] && continue
        [ "${CV[$c.C_SVC]}" = wg ] || [ "${CV[$c.C_SVC]}" = wgtcp ] || continue
        read -ra ns <<<"${CV[$c.C_NODES]}"
        [ "${ns[${#ns[@]}-1]}" = "$X" ] || continue
        for k in $(client_list "$c"); do
          client_load "$c" "$k"
          echo; echo "[Peer]"; echo "# client: $c/$k"
          echo "PublicKey = $K_PUB"; echo "PresharedKey = $K_PSK"; echo "AllowedIPs = $K_IP/32"
        done
      done
      if [ -n "${NV[$X.N_PROBE_PUB]}" ]; then
        echo; echo "[Peer]"; echo "# probe (链路实测专用)"
        echo "PublicKey = ${NV[$X.N_PROBE_PUB]}"; echo "AllowedIPs = $CL_NET.$id.254/32"
      fi
    } > "$out/wgc0.conf"
  fi

  # 落地：Shadowsocks 2022
  if [ "${NV[$X.N_EXIT_SS]}" = 1 ]; then
    cat > "$out/ss.json" <<EOF
{
    "server": "0.0.0.0",
    "server_port": ${NV[$X.N_SS_PORT]},
    "method": "${NV[$X.N_SS_METHOD]}",
    "password": "${NV[$X.N_SS_KEY]}",
    "mode": "tcp_and_udp",
    "timeout": 300
}
EOF
  fi

  # 落地：Snell（v4 / v5 / v6）
  if [ "${NV[$X.N_EXIT_SNELL]}" = 1 ]; then
    local sv=${NV[$X.N_SNELL_VER]:-5}
    {
      echo "[snell-server]"
      echo "listen = 0.0.0.0:${NV[$X.N_SNELL_PORT]}"
      echo "psk = ${NV[$X.N_SNELL_PSK]}"
      if [ "$sv" = 6 ]; then
        echo "mode = ${NV[$X.N_SNELL_MODE]:-default}"
        echo "dns-ip-preference = default"
      else
        echo "ipv6 = false"
        [ "${NV[$X.N_SNELL_OBFS]:-off}" = http ] && echo "obfs = http"
      fi
    } > "$out/snell.conf"
  fi
  # BBR 智能调优配置（持久化到节点，被控端/手动节点自动同步生效）
  if [ "${NV[$X.N_BBR_PROFILE]}" = rollback ]; then
    : > "$out/bbr.rollback"
  elif [ -n "${NV[$X.N_BBR_PROFILE]}" ]; then
    {
      echo "BBR_PROFILE='${NV[$X.N_BBR_PROFILE]}'"
      echo "BBR_RTT='${NV[$X.N_BBR_RTT]:-60}'"
      echo "BBR_BW='${NV[$X.N_BBR_BW]:-500}'"
      echo "BBR_CCA='${NV[$X.N_BBR_CCA]:-bbr}'"
      echo "BBR_QDISC='${NV[$X.N_BBR_QDISC]:-}'"
    } > "$out/bbr.env"
  fi
  fw_ports "$X" > "$out/ports"
  [ -s "$out/ports" ] || rm -f "$out/ports"
  chmod 600 "$out"/*
}

bundle_hash() { (cd "$1" && for f in $(ls | sort); do echo "== $f"; cat "$f"; done) | md5sum | cut -c1-12; }
node_sync_state() { # 输出: synced | pending | never
  local n=$1 tmp h
  tmp=$(mktemp -d); compile_node "$n" "$tmp/b"; h=$(bundle_hash "$tmp/b"); rm -rf "$tmp"
  if [ ! -f "$CTL/state/$n.hash" ]; then echo never
  elif [ "$(cat "$CTL/state/$n.hash")" = "$h" ]; then echo synced
  else echo pending; fi
}
sync_dirty_flag() { # 若全部节点均已同步，自动清除全局 dirty 标记
  local n
  for n in "${NODES[@]}"; do
    [ "$(node_sync_state "$n")" = synced ] || return 0
  done
  rm -f "$CTL/state/dirty"
}

# ============================================================
#  控制端：SSH / 远程执行
# ============================================================
SSH_OPTS=(-o BatchMode=yes -o ConnectTimeout=6 -o StrictHostKeyChecking=accept-new -o ServerAliveInterval=15
          -o ServerAliveCountMax=3 -o LogLevel=ERROR -o "ControlPath=/tmp/.wgr-ssh-%C")

ssh_proxy_cmd() { # 若节点配置了 SSH 跳板机（且跳板机本身为 SSH 节点），返回 ProxyCommand
  local j=${NV[$1.N_SSH_JUMP]}
  [ -n "$j" ] && [ "${NV[$j.N_MODE]}" = ssh ] && [ -n "${NV[$j.N_SSH_HOST]}" ] || return 0
  local jh=${NV[$j.N_SSH_HOST]} jp=${NV[$j.N_SSH_PORT]:-22} ju=${NV[$j.N_SSH_USER]:-root}
  printf 'ssh -o StrictHostKeyChecking=accept-new -o ConnectTimeout=8 -o LogLevel=ERROR -p %s %s@%s -W %%h:%%p' "$jp" "$ju" "$jh"
}

rsh() { # rsh 节点 命令（stdin 透传）；自动复用 SSH 连接，支持 SSH 跳板机
  local n=$1; shift
  local h=${NV[$n.N_SSH_HOST]} p=${NV[$n.N_SSH_PORT]:-22} u=${NV[$n.N_SSH_USER]:-root} cmd="$*"
  [ -z "$h" ] && return 255
  [ "$u" != root ] && cmd="sudo -n bash -c $(printf '%q' "$cmd")"
  local pc jopt=(); pc=$(ssh_proxy_cmd "$n"); [ -n "$pc" ] && jopt=(-o "ProxyCommand=$pc")
  if ! ssh "${SSH_OPTS[@]}" "${jopt[@]}" -p "$p" -O check "$u@$h" >/dev/null 2>&1; then
    ssh "${SSH_OPTS[@]}" "${jopt[@]}" -o ControlMaster=yes -o ControlPersist=180 -fN -p "$p" "$u@$h" </dev/null >/dev/null 2>&1 || return 255
  fi
  ssh "${SSH_OPTS[@]}" "${jopt[@]}" -o ControlMaster=no -p "$p" "$u@$h" "$cmd"
}
ssh_test() { rsh "$1" true </dev/null >/dev/null 2>&1; }

ssh_setup_key() { # ssh_setup_key 节点
  local n=$1 h=${NV[$1.N_SSH_HOST]} p=${NV[$1.N_SSH_PORT]:-22} u=${NV[$1.N_SSH_USER]:-root}
  need_cmds ssh:ssh ssh-keygen:ssh || return 1
  mkdir -p ~/.ssh && chmod 700 ~/.ssh
  [ -f ~/.ssh/id_ed25519 ] || ssh-keygen -t ed25519 -N "" -f ~/.ssh/id_ed25519 -q -C "wgrelay@$(hostname)"
  local pc jopt=(); pc=$(ssh_proxy_cmd "$n")
  if [ -n "$pc" ]; then
    jopt=(-o "ProxyCommand=$pc")
    info "将通过跳板机 ${NV[$n.N_SSH_JUMP]} 写入公钥到 $u@$h:$p，请按提示输入密码（仅此一次）"
  else
    info "即将把本机公钥写入 $u@$h:$p，请按提示输入该服务器的 SSH 密码（仅此一次）"
  fi
  if has ssh-copy-id && [ -z "$pc" ]; then
    ssh-copy-id -i ~/.ssh/id_ed25519.pub -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 -p "$p" "$u@$h" </dev/tty
  else
    ssh "${jopt[@]}" -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 -p "$p" "$u@$h" \
      'umask 077; mkdir -p ~/.ssh; cat >> ~/.ssh/authorized_keys' < ~/.ssh/id_ed25519.pub
  fi
  if ssh_test "$n"; then ok "SSH 免密登录 $n 成功"; return 0; else err "SSH 免密登录仍失败"; return 1; fi
}

node_exec() { # node_exec 节点 命令 —— 在本机/远程执行
  local n=$1; shift
  case ${NV[$n.N_MODE]} in
    local) bash -c "$*" ;;
    ssh) rsh "$n" "$*" ;;
    *) warn "$n 为手动节点，请登录该机器执行：$*"; return 1 ;;
  esac
}

# ============================================================
#  控制端：部署
# ============================================================
manual_command() { # manual_command 配置包目录 —— 一行命令：自动多来源下载脚本（含控制端/CDN/镜像）后导入
  local b64 urls="" u
  b64=$(tar -C "$1" -czf - . | base64 | tr -d '\n')
  srv_enabled && urls="'$(srv_url)/w'"
  for u in $(script_urls | grep -v '/w$' | awk '!x[$0]++'); do urls+=" '$u'"; done
  printf 'if [ "$(%s version 2>/dev/null)" != "WireGuard-Relay v%s" ]; then for u in %s; do curl -fsSL --connect-timeout 8 -m 120 "$u" -o /tmp/wgr.sh && grep -q WireGuard-Relay /tmp/wgr.sh && break; rm -f /tmp/wgr.sh; done; install -m 755 /tmp/wgr.sh %s && rm -f /tmp/wgr.sh; fi && %s _import %s\n' \
    "$BIN" "$VERSION" "$urls" "$BIN" "$BIN" "$b64"
}
manual_short() { # 已手动上传脚本时使用的短命令
  printf '%s _import %s\n' "$BIN" "$(tar -C "$1" -czf - . | base64 | tr -d '\n')"
}
show_manual() { # show_manual 节点 配置包目录
  local b64 target
  b64=$(tar -C "$2" -czf - . | base64 | tr -d '\n')
  target=${NV[$1.N_LAN]:-${NV[$1.N_PUB]:-<$1的内网IP>}}
  warn "$1 是手动节点：请登录该机器，以 root 粘贴执行下面整行命令（自动尝试控制端/GitHub/CDN/镜像下载脚本）："
  echo; printf '%s\n' "${GRN}$(manual_command "$2")${RST}"; echo
  info "若 $1 是无公网 IP 且完全无法联网下载的 IX 机器，可直接在前置机上执行这一行（直接通过 SSH 把脚本与配置推给 $1）："
  printf '%s\n' "${CYN}ssh root@${target} 'cat > $BIN && chmod +x $BIN && $BIN _import $b64' < $BIN${RST}"; echo
  info "若已用 SFTP 上传脚本为 $BIN，只需在 $1 上执行：${DIM}$BIN _import $b64${RST}"
  info "更推荐把 $1 改为「被控端接入（经前置机中转）」模式：只需执行一次，以后自动同步、实时看状态。"
}

start_local_proxy() { # 在 127.0.0.1 临时启动 HTTP/CONNECT 代理供无外网的 SSH 节点安装依赖，设置 _PROXY_PID / _PROXY_PORT
  _PROXY_PID=""; _PROXY_PORT=""
  has python3 || return 1
  local pf; pf=$(mktemp)
  python3 - "$pf" <<'PY' >/dev/null 2>&1 &
import os, select, socket, socketserver, sys, urllib.parse
pf = sys.argv[1]
def relay(a, b):
    s = [a, b]
    while True:
        r, _, _ = select.select(s, [], [], 60)
        if not r: break
        for x in r:
            try: d = x.recv(16384)
            except OSError: d = b''
            if not d: return
            (b if x is a else a).sendall(d)
class H(socketserver.BaseRequestHandler):
    def handle(self):
        c = self.request; c.settimeout(20); buf = b''
        while b'\r\n\r\n' not in buf and len(buf) < 65536:
            d = c.recv(4096)
            if not d: return
            buf += d
        head, rest = buf.split(b'\r\n\r\n', 1)
        lines = head.decode('latin1').split('\r\n')
        parts = lines[0].split(' ')
        if len(parts) < 3: return
        method, target, ver = parts[0], parts[1], parts[2]
        if method == 'CONNECT':
            host, _, port = target.rpartition(':'); port = int(port or 443)
            try: s = socket.create_connection((host, port), 15)
            except OSError: c.sendall(b'HTTP/1.1 502 Bad Gateway\r\n\r\n'); return
            c.sendall(b'HTTP/1.1 200 Connection Established\r\n\r\n')
            if rest: s.sendall(rest)
            try: relay(c, s)
            finally: s.close()
        else:
            u = urllib.parse.urlsplit(target)
            host = u.hostname; port = u.port or 80
            if not host: return
            path = (u.path or '/') + (('?' + u.query) if u.query else '')
            hdrs = [f'{method} {path} {ver}']
            for l in lines[1:]:
                if not l.lower().startswith(('proxy-connection:', 'connection:')): hdrs.append(l)
            hdrs.append('Connection: close')
            try: s = socket.create_connection((host, port), 15)
            except OSError: c.sendall(b'HTTP/1.1 502 Bad Gateway\r\n\r\n'); return
            s.sendall(('\r\n'.join(hdrs) + '\r\n\r\n').encode('latin1') + rest)
            try: relay(c, s)
            finally: s.close()
class S(socketserver.ThreadingMixIn, socketserver.TCPServer):
    daemon_threads = True; allow_reuse_address = True
srv = S(('127.0.0.1', 0), H)
with open(pf, 'w') as fh: fh.write(str(srv.server_address[1]))
srv.serve_forever()
PY
  _PROXY_PID=$!
  local i; for i in 1 2 3 4 5 6 7 8 9 10; do [ -s "$pf" ] && break; sleep 0.1; done
  _PROXY_PORT=$(cat "$pf" 2>/dev/null); rm -f "$pf"
  [ -n "$_PROXY_PORT" ] || { kill "$_PROXY_PID" 2>/dev/null; _PROXY_PID=""; return 1; }
}
stop_local_proxy() { [ -n "${_PROXY_PID:-}" ] && kill "$_PROXY_PID" 2>/dev/null; _PROXY_PID=""; _PROXY_PORT=""; }

rsh_apply_with_proxy() { # 在远程节点执行 _apply，同时经 SSH 反向隧道提供临时代理（仅 127.0.0.1，部署完即销毁）
  local n=$1 h=${NV[$1.N_SSH_HOST]} p=${NV[$1.N_SSH_PORT]:-22} u=${NV[$1.N_SSH_USER]:-root}
  if ! start_local_proxy; then rsh "$n" "$BIN _apply" </dev/null; return; fi
  local cmd="WGR_APT_PROXY=http://127.0.0.1:37829 $BIN _apply"
  [ "$u" != root ] && cmd="sudo -n env WGR_APT_PROXY=http://127.0.0.1:37829 $BIN _apply"
  local pc jopt=(); pc=$(ssh_proxy_cmd "$n"); [ -n "$pc" ] && jopt=(-o "ProxyCommand=$pc")
  local rc=0
  ssh -o BatchMode=yes -o ConnectTimeout=8 -o StrictHostKeyChecking=accept-new -o ServerAliveInterval=15 \
      -o ServerAliveCountMax=3 -o LogLevel=ERROR -o ControlMaster=no -o ControlPath=none \
      -o ExitOnForwardFailure=no -R "127.0.0.1:37829:127.0.0.1:$_PROXY_PORT" "${jopt[@]}" \
      -p "$p" "$u@$h" "$cmd" </dev/null || rc=$?
  stop_local_proxy
  return $rc
}

deploy_node() { # deploy_node 节点
  local n=$1 tmp rc=0
  [ -f "$BIN" ] || self_install || { err "本机缺少 $BIN，无法推送脚本"; return 1; }
  tmp=$(mktemp -d)
  compile_node "$n" "$tmp/b"
  local h; h=$(bundle_hash "$tmp/b")
  printf '\n%s\n' "${BLD}${MAG}▶ 部署节点 $n${RST} ${DIM}(${NV[$n.N_MODE]})${RST}"
  case ${NV[$n.N_MODE]} in
    local)
      mkdir -p "$BASE"; rm -rf "$NODE_DIR"; cp -a "$tmp/b" "$NODE_DIR"; chmod 700 "$NODE_DIR"
      ( apply_local ) || rc=1
      ;;
    ssh)
      if ! ssh_test "$n"; then
        err "无法通过 SSH 免密登录 $n（${NV[$n.N_SSH_USER]}@${NV[$n.N_SSH_HOST]}:${NV[$n.N_SSH_PORT]}）"
        if [ -t 0 ] && yesno "现在配置 SSH 免密登录？" y; then ssh_setup_key "$n" || { rm -rf "$tmp"; return 1; }
        else rm -rf "$tmp"; return 1; fi
      fi
      agent_revoke "$n"
      info "推送脚本与配置..."
      if rsh "$n" "systemctl disable --now wgrelay-agent.timer wgrelay-agent.service >/dev/null 2>&1; rm -f /etc/systemd/system/wgrelay-agent.timer /etc/systemd/system/wgrelay-agent.service $AGENT_ENV $BASE/run/agent.*; mkdir -p /usr/local/bin && cat > $BIN.new && chmod 755 $BIN.new && mv -f $BIN.new $BIN" < "$BIN" \
         && tar -C "$tmp/b" -czf - . | rsh "$n" "rm -rf $NODE_DIR.new && mkdir -p $NODE_DIR.new && tar -xzf - -C $NODE_DIR.new && rm -rf $NODE_DIR && mv $NODE_DIR.new $NODE_DIR && chmod 700 $NODE_DIR"; then
        rsh_apply_with_proxy "$n" || rc=1
      else
        err "推送到 $n 失败"; rc=1
      fi
      ;;
    agent)
      server_ensure || { rm -rf "$tmp"; return 1; }
      agent_publish "$n"; h=$PUB_HASH
      ok "已发布 $n 的新配置，被控端会在 30 秒内自动拉取"
      if [ -z "${DEPLOY_BATCH:-}" ]; then agent_wait "$n" || rc=1; else AGENT_PENDING+=("$n"); fi
      ;;
    manual)
      show_manual "$n" "$tmp/b"
      ;;
  esac
  rm -rf "$tmp"
  if [ $rc = 0 ]; then mkdir -p "$CTL/state"; echo "$h" > "$CTL/state/$n.hash"; fi
  return $rc
}

deploy_all() {
  load_all
  [ ${#NODES[@]} -eq 0 ] && { warn "还没有节点"; return 1; }
  serve_gc
  local c bad=0
  for c in "${CHAINS[@]}"; do
    [ -n "${CHAIN_ERR[$c]}" ] && { warn "链路 $c 配置无效，将跳过：${CHAIN_ERR[$c]}"; bad=1; }
  done
  local n ok_n=() fail_n=()
  DEPLOY_BATCH=1; AGENT_PENDING=()
  for n in "${NODES[@]}"; do
    if deploy_node "$n"; then ok_n+=("$n"); else fail_n+=("$n"); fi
  done
  unset DEPLOY_BATCH
  if [ ${#AGENT_PENDING[@]} -gt 0 ]; then
    echo; agent_wait "${AGENT_PENDING[@]}"
    local keep=()
    for n in "${ok_n[@]}"; do [[ " ${AGENT_FAILED[*]} " == *" $n "* ]] && fail_n+=("$n") || keep+=("$n"); done
    ok_n=("${keep[@]}")
  fi
  echo; show_fw_checklist
  echo; hr
  [ ${#ok_n[@]} -gt 0 ] && ok "成功: ${ok_n[*]}"
  [ ${#fail_n[@]} -gt 0 ] && err "失败: ${fail_n[*]}"
  write_outputs
  if [ ${#fail_n[@]} -eq 0 ]; then rm -f "$CTL/state/dirty"; else sync_dirty_flag; fi
  [ ${#fail_n[@]} -eq 0 ]
}

# ============================================================
#  控制端：接入服务（被控端无需 SSH，主动拉取配置 / 上报状态）
# ============================================================
SRV_ENV=$CTL/server.env
srv_load()    { SRV_PORT=; SRV_HOST=; [ -f "$SRV_ENV" ] && . "$SRV_ENV"; }
srv_enabled() { srv_load; [ -n "$SRV_PORT" ] && [ -n "$SRV_HOST" ]; }
srv_url()     { srv_load; echo "http://$SRV_HOST:$SRV_PORT"; }
gen_key()     { head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n'; }

server_write_py() {
  cat > "$CTL/server.py" <<'PY'
# WireGuard-Relay 控制端接入服务：只提供加密配置包下载与加密状态上报，不执行任何命令
import os, re, sys, socketserver, http.server
PORT, ROOT = int(sys.argv[1]), sys.argv[2]
ID = re.compile(r'^[a-f0-9]{32}$'); FN = re.compile(r'^[A-Za-z0-9._-]{1,80}$')
class H(http.server.BaseHTTPRequestHandler):
    server_version = 'wgrelay'; sys_version = ''
    def log_message(self, *a): pass
    def reply(self, code, body=b'', ctype='application/octet-stream'):
        self.send_response(code); self.send_header('Content-Type', ctype)
        self.send_header('Content-Length', str(len(body))); self.end_headers()
        if self.command != 'HEAD': self.wfile.write(body)
    def do_GET(self):
        p = self.path.split('?')[0].strip('/').split('/')
        if p == ['ping']: return self.reply(200, b'wgrelay\n', 'text/plain')
        if p == ['w']: f = os.path.join(ROOT, 'wgr.sh')
        elif len(p) == 2 and p[0] == 'b' and ID.match(p[1]): f = os.path.join(ROOT, 'b', p[1])
        elif len(p) == 2 and p[0] == 'f' and FN.match(p[1]): f = os.path.join(ROOT, 'f', p[1])
        else: return self.reply(404)
        try:
            with open(f, 'rb') as fh: data = fh.read()
        except OSError: return self.reply(404)
        self.reply(200, data)
    do_HEAD = do_GET
    def do_POST(self):
        p = self.path.strip('/').split('/')
        if len(p) == 2 and p[0] == 's' and ID.match(p[1]) and os.path.exists(os.path.join(ROOT, 'b', p[1])):
            n = int(self.headers.get('Content-Length') or 0)
            if 0 < n <= 262144:
                data = self.rfile.read(n); t = os.path.join(ROOT, 's', p[1] + '.tmp')
                with open(t, 'wb') as fh: fh.write(data)
                os.replace(t, os.path.join(ROOT, 's', p[1])); return self.reply(200, b'ok')
        self.reply(404)
class S(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True; allow_reuse_address = True
S(('0.0.0.0', PORT), H).serve_forever()
PY
}

serve_sync_script() {
  srv_enabled || return 0
  mkdir -p "$CTL/serve"
  [ -f "$BIN" ] && ! cmp -s "$BIN" "$CTL/serve/wgr.sh" && install -m 644 "$BIN" "$CTL/serve/wgr.sh"
  return 0
}

srv_fw() { # 放行接入服务端口（ExecStartPre 调用）
  srv_load; [ -n "$SRV_PORT" ] || return 0
  iptables -w -C INPUT -p tcp --dport "$SRV_PORT" -m comment --comment wgr-server -j ACCEPT 2>/dev/null \
    || iptables -w -I INPUT 1 -p tcp --dport "$SRV_PORT" -m comment --comment wgr-server -j ACCEPT 2>/dev/null
  if has firewall-cmd && systemctl is-active -q firewalld 2>/dev/null; then
    firewall-cmd -q --add-port="$SRV_PORT/tcp" 2>/dev/null; firewall-cmd -q --permanent --add-port="$SRV_PORT/tcp" 2>/dev/null
  fi
  return 0
}

server_start() {
  srv_load
  need_cmds python3:python3 openssl:openssl iptables:iptables || return 1
  mkdir -p "$CTL/serve/b" "$CTL/serve/s" "$CTL/serve/f"; chmod 700 "$CTL/serve"
  server_write_py; serve_sync_script
  cat > /etc/systemd/system/wgrelay-server.service <<EOF
$MARK
[Unit]
Description=WireGuard-Relay controller agent service (port $SRV_PORT)
After=network-online.target
Wants=network-online.target

[Service]
ExecStartPre=-$BIN _srvfw
ExecStart=/usr/bin/env python3 $CTL/server.py $SRV_PORT $CTL/serve
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload; systemctl enable wgrelay-server >/dev/null 2>&1; systemctl restart wgrelay-server
  local i; for i in 1 2 3 4 5; do curl -fsS --max-time 2 "http://127.0.0.1:$SRV_PORT/ping" >/dev/null 2>&1 && break; sleep 1; done
  if curl -fsS --max-time 3 "http://127.0.0.1:$SRV_PORT/ping" >/dev/null 2>&1; then
    ok "控制端接入服务已运行：$(srv_url)"
    warn "请在控制端的云防火墙/安全组放行 ${BLD}TCP $SRV_PORT${RST}（被控端需要访问它）"
  else
    err "接入服务启动失败："; journalctl -u wgrelay-server -n 15 --no-pager 2>/dev/null; return 1
  fi
}

server_setup() {
  title "设置控制端接入服务"
  cat <<EOF
  被控端无需开放 SSH：它们只需能访问本控制端的一个 TCP 端口，就会每 30 秒
  ${BLD}主动拉取${RST}加密配置并上报状态。配置包使用每台机器独立的密钥加密（AES-256）。
EOF
  srv_load
  local ln dp a
  ln=$(local_node); dp=${NV[$ln.N_PUB]}
  [ -z "$SRV_HOST" ] && SRV_HOST=${dp:-$(detect_pub_local)}
  ask SRV_HOST "被控端访问本控制端使用的公网 IP/域名" "$SRV_HOST"
  [ -z "$SRV_HOST" ] && { err "地址不能为空"; return 1; }
  while :; do ask a "接入服务端口（TCP）" "${SRV_PORT:-$SRV_PORT_DEFAULT}"; valid_port "$a" && break; err "端口无效"; done
  local old_port=$SRV_PORT
  if [ -n "$old_port" ] && [ "$old_port" != "$a" ]; then
    iptables -w -D INPUT -p tcp --dport "$old_port" -m comment --comment wgr-server -j ACCEPT 2>/dev/null
  fi
  SRV_PORT=$a
  kv_save "$SRV_ENV" SRV_HOST SRV_PORT
  server_start
}

server_ensure() {
  if srv_enabled; then
    systemctl is-active -q wgrelay-server 2>/dev/null || server_start
    return
  fi
  if [ -t 0 ]; then server_setup; else err "尚未设置控制端接入服务，请在菜单「工具箱 → 控制端接入服务」中设置"; return 1; fi
}

ss_prefetch() { # 为被控端缓存 shadowsocks-rust（被控端无需访问 GitHub）
  local t ver u f
  for t in x86_64-unknown-linux-musl aarch64-unknown-linux-musl; do
    f="$CTL/serve/f/ss-$t.tar.xz"; [ -s "$f" ] && continue
    [ -z "$ver" ] && { ver=$(curl -fsSL --max-time 8 https://api.github.com/repos/shadowsocks/shadowsocks-rust/releases/latest 2>/dev/null | grep -m1 '"tag_name"' | cut -d'"' -f4); ver=${ver:-$SS_FALLBACK_VER}; }
    info "控制端缓存 shadowsocks-rust $ver ($t) 供被控端下载..."
    for u in $(release_urls "shadowsocks/shadowsocks-rust/releases/download/${ver}/shadowsocks-${ver}.${t}.tar.xz"); do
      if curl -fsSL --connect-timeout 10 --max-time 300 "$u" -o "$f.tmp" 2>/dev/null \
         && [ "$(head -c 6 "$f.tmp" | od -An -tx1 | tr -d ' \n')" = fd377a585a00 ] \
         && [ "$(stat -c %s "$f.tmp" 2>/dev/null || echo 0)" -gt 100000 ]; then
        mv -f "$f.tmp" "$f"; break
      fi
    done
    rm -f "$f.tmp"
  done
}

snell_prefetch() { # snell_prefetch 4|5|6 —— 为被控端缓存 snell-server（被控端无需访问外网）
  local v=${1:-5} fver a f u
  fver=$(snell_full_ver "$v")
  for a in linux-amd64 linux-aarch64; do
    f="$CTL/serve/f/snell-v${v}-${a}.zip"; [ -s "$f" ] && continue
    info "控制端缓存 snell-server $fver ($a) 供被控端下载..."
    for u in $(snell_urls "$fver" "$a"); do
      if curl -fsSL --connect-timeout 10 --max-time 300 "$u" -o "$f.tmp" 2>/dev/null && snell_zip_ok "$f.tmp"; then
        mv -f "$f.tmp" "$f"; break
      fi
    done
    rm -f "$f.tmp"
  done
}

phantun_prefetch() { # 为被控端缓存 Phantun（WG-TCP 伪装引擎，被控端无需访问 GitHub）
  local t f u
  for t in x86_64-unknown-linux-musl aarch64-unknown-linux-musl; do
    f="$CTL/serve/f/phantun-$t.zip"; [ -s "$f" ] && continue
    info "控制端缓存 Phantun $PHANTUN_VER ($t) 供被控端下载..."
    for u in $(release_urls "dndx/phantun/releases/download/${PHANTUN_VER}/phantun_${t}.zip"); do
      if curl -fsSL --connect-timeout 10 --max-time 300 "$u" -o "$f.tmp" 2>/dev/null && snell_zip_ok "$f.tmp"; then
        mv -f "$f.tmp" "$f"; break
      fi
    done
    rm -f "$f.tmp"
  done
}

agent_revoke() { # 删除某节点在控制端接入服务中残留的加密配置包与状态
  local key=${NV[$1.N_AGENT_KEY]:-} id
  [ -n "$key" ] || return 0
  id=$(agent_id "$key")
  rm -f "$CTL/serve/b/$id" "$CTL/serve/s/$id" "$CTL/serve/u/$id"
}

serve_gc() { # 清理不再处于被控端模式的残留配置包（保留 24 小时内的待卸载指令）
  [ -d "$CTL/serve/b" ] || return 0
  local keep_ids=" " n f id
  for n in "${NODES[@]}"; do
    [ "${NV[$n.N_MODE]}" = agent ] && [ -n "${NV[$n.N_AGENT_KEY]}" ] && keep_ids+="$(agent_id "${NV[$n.N_AGENT_KEY]}") "
  done
  [ -d "$CTL/serve/u" ] && find "$CTL/serve/u" -type f -mmin +1440 -delete 2>/dev/null
  for f in "$CTL/serve/b"/*; do
    [ -e "$f" ] || continue
    id=$(basename "$f")
    [[ $keep_ids == *" $id "* ]] && continue
    [ -f "$CTL/serve/u/$id" ] && continue
    rm -f "$CTL/serve/b/$id" "$CTL/serve/s/$id"
  done
}

agent_publish() { # agent_publish 节点 [uninstall] —— 加密发布配置包，设置 PUB_HASH
  local n=$1 key=${NV[$1.N_AGENT_KEY]} id tmp h
  [ -n "$key" ] || { err "$n 缺少接入密钥"; return 1; }
  id=$(agent_id "$key"); mkdir -p "$CTL/serve/b" "$CTL/serve/s" "$CTL/serve/f"
  serve_sync_script
  tmp=$(mktemp -d); compile_node "$n" "$tmp/b"; h=$(bundle_hash "$tmp/b")
  local need_pt=0; [ -s "$tmp/b/phantun.list" ] && need_pt=1
  {
    echo "HASH='$h'"
    echo "SCRIPT_SHA='$(sha256sum "$CTL/serve/wgr.sh" | cut -c1-64)'"
    echo "CTL_VERSION='$VERSION'"
    [ "${2:-}" = uninstall ] && echo "UNINSTALL=1"
  } > "$tmp/b/meta"
  tar -C "$tmp/b" -czf - . | seal "$key" > "$CTL/serve/b/$id.tmp" && mv -f "$CTL/serve/b/$id.tmp" "$CTL/serve/b/$id"
  rm -rf "$tmp"
  if [ "${2:-}" = uninstall ]; then mkdir -p "$CTL/serve/u"; touch "$CTL/serve/u/$id"; return 0; fi
  [ "${NV[$n.N_EXIT_SS]}" = 1 ] && ss_prefetch
  [ "${NV[$n.N_EXIT_SNELL]}" = 1 ] && snell_prefetch "${NV[$n.N_SNELL_VER]:-5}"
  [ "$need_pt" = 1 ] && phantun_prefetch
  PUB_HASH=$h; mkdir -p "$CTL/state"; echo "$h" > "$CTL/state/$n.hash"
}

agent_status() { # 解密被控端上报的状态；超过 120 秒未上报输出 STALE
  local n=$1 key=${NV[$1.N_AGENT_KEY]} f out age
  f="$CTL/serve/s/$(agent_id "$key")"
  [ -s "$f" ] || { echo "NEVER"; return; }
  out=$(unseal "$key" < "$f") || { echo "BADSIG"; return; }
  age=$(( $(date +%s) - $(stat -c %Y "$f") ))
  if [ $age -gt 120 ]; then echo "STALE $age"; else printf '%s\n' "$out"; fi
}

agent_wait() { # agent_wait 节点... —— 等待被控端拉取并应用；失败的写入 AGENT_FAILED
  local pend=("$@") n line t rc h still k deadline
  AGENT_FAILED=()
  deadline=$(( $(date +%s) + 150 ))
  info "等待被控端拉取新配置（每 30 秒检查一次，首次部署需安装依赖可能更久；按任意键跳过等待）"
  while [ ${#pend[@]} -gt 0 ] && [ "$(date +%s)" -lt $deadline ]; do
    still=()
    for n in "${pend[@]}"; do
      line=$(agent_status "$n" | awk '$1=="AGENT"'); read -r _ t rc h <<<"$line"
      if [ -n "$h" ] && [ "$h" = "$(cat "$CTL/state/$n.hash" 2>/dev/null)" ]; then
        printf '\r\033[K'
        if [ "$rc" = 0 ]; then ok "$n 已自动应用新配置"
        else err "$n 应用配置失败，节点日志："; agent_status "$n" | sed -n 's/^LOG /     /p'; AGENT_FAILED+=("$n"); fi
      else still+=("$n"); fi
    done
    pend=("${still[@]}")
    if [ ${#pend[@]} -gt 0 ]; then
      printf '\r\033[K  ⏳ 等待 %s 拉取... 剩余 %ss' "${pend[*]}" $(( deadline - $(date +%s) ))
      k=""; if [ -t 0 ]; then read -rsn1 -t 3 k </dev/tty && break; else sleep 3; fi
    fi
  done
  printf '\r\033[K'
  for n in "${pend[@]}"; do
    case $(agent_status "$n" | head -1) in
      NEVER) warn "$n 还没有接入：请在 $n 上执行接入命令（节点管理 → 显示被控端接入命令）" ;;
      STALE*) warn "$n 当前离线（无法访问控制端），上线后会自动同步" ;;
      *) warn "$n 尚未完成拉取，稍后会自动同步；也可在 $n 上执行 wgr sync 立即同步" ;;
    esac
    AGENT_FAILED+=("$n")
  done
  [ ${#AGENT_FAILED[@]} -eq 0 ]
}

node_agent_url() { # node_agent_url 节点 -> 节点实际访问控制端的地址（直连或经前置机中转）
  local n=$1; srv_load
  if [ -n "${NV[$n.N_RELAY_VIA]}" ] && [ -n "${NV[$n.N_RELAY_HOST]}" ]; then
    echo "http://${NV[$n.N_RELAY_HOST]}:${NV[$n.N_RELAY_PORT]:-$SRV_PORT}"
  else
    srv_url
  fi
}

join_command() { # 被控端一次性接入命令（只访问控制端或其前置中转机）
  local n=$1 url sha
  url=$(node_agent_url "$n"); serve_sync_script
  sha=$(sha256sum "$CTL/serve/wgr.sh" | cut -c1-64)
  printf 'curl -fsSL %s/w -o /tmp/wgr.sh && echo "%s  /tmp/wgr.sh" | sha256sum -c --quiet && install -m 755 /tmp/wgr.sh %s && rm -f /tmp/wgr.sh && %s join %s %s\n' \
    "$url" "$sha" "$BIN" "$BIN" "$url" "${NV[$n.N_AGENT_KEY]}"
}
show_join() {
  local n=$1 url via rp; srv_load
  url=$(node_agent_url "$n"); via=${NV[$n.N_RELAY_VIA]}; rp=${NV[$n.N_RELAY_PORT]:-$SRV_PORT}
  echo
  if [ -n "$via" ]; then
    echo "在 ${BLD}$n${RST} 上以 root 执行下面这一条命令（经前置机 ${BLD}$via${RST} 中转接入，${BLD}无需公网 IP、无需 GitHub、无需 SSH${RST}）："
  else
    echo "在 ${BLD}$n${RST} 上以 root 执行下面这一条命令（只访问控制端，${BLD}不需要 GitHub、不需要 SSH${RST}）："
  fi
  echo; printf '%s\n' "${GRN}$(join_command "$n")${RST}"; echo
  info "只需执行一次。之后控制端的任何修改都会在 30 秒内自动同步到 $n，状态面板也能看到它的实时状态。"
  if [ -n "$via" ]; then
    if [ "${NV[$via.N_MODE]}" = local ]; then
      info "前提：$n 能访问本机 $url（请确保本机内网/安全组放行 TCP $SRV_PORT）。密钥属于敏感信息，请勿泄露。"
    else
      info "前提：前置机 $via 已同步最新规则，且 $n 能访问 $url（若 $via 安全组过滤内网流量，请放行 TCP $rp）。密钥属于敏感信息，请勿泄露。"
    fi
  else
    info "前提：$n 能访问 $url（控制端云防火墙需放行 TCP $SRV_PORT）。密钥属于敏感信息，请勿泄露。"
  fi
}

node_ips_hint() { # 读取某节点已知的内网/本机 IP 列表
  local n=$1 ips=""
  if [ "${NV[$n.N_MODE]}" = local ]; then
    ips=$(ip -o -4 addr show scope global 2>/dev/null | awk '$2!="wgr0" && $2!="wgc0" && $2!~/^wgp|^docker|^br-|^veth|^lo/{split($4,a,"/"); print a[1]}' | paste -sd' ' -)
  elif [ -f "$CTL/state/$n.ips" ]; then
    ips=$(cat "$CTL/state/$n.ips")
  elif [ "${NV[$n.N_MODE]}" = agent ]; then
    ips=$(agent_status "$n" 2>/dev/null | awk '$1=="IPS"{$1=""; sub(/^ /,""); print}')
    [ -n "$ips" ] && { mkdir -p "$CTL/state"; echo "$ips" > "$CTL/state/$n.ips"; }
  fi
  [ -n "${NV[$n.N_LAN]}" ] && [[ " $ips " != *" ${NV[$n.N_LAN]} "* ]] && ips="${NV[$n.N_LAN]} $ips"
  echo "${ips# }"
}

ask_agent_relay() { # 设置 N_RELAY_VIA / N_RELAY_HOST / N_RELAY_PORT（调用前已 load_all）
  srv_load
  local cands=() n
  for n in "${NODES[@]}"; do [ "$n" != "${N_NAME:-}" ] && cands+=("$n"); done
  if [ ${#cands[@]} -eq 0 ]; then N_RELAY_VIA=""; N_RELAY_HOST=""; N_RELAY_PORT=""; return 0; fi
  echo "  这台机器如何连接控制端（$(srv_url)）？"
  echo "   1) 直接连接控制端（该机器能直连 $(srv_url) 时选这个）"
  echo "   2) ${BLD}通过已有前置机中转接入${RST}（无公网 IP / 仅能连前置机的 IX 机器选这个！）"
  local m d=1; [ -n "${N_RELAY_VIA:-}" ] && d=2
  ask m "请选择" "$d"
  if [ "$m" != 2 ]; then N_RELAY_VIA=""; N_RELAY_HOST=""; N_RELAY_PORT=""; return 0; fi
  echo "  选择作为接入中转的前置机："
  local i=1 ips desc
  for n in "${cands[@]}"; do
    ips=$(node_ips_hint "$n")
    desc="公网:${NV[$n.N_PUB]:-无}"; [ -n "$ips" ] && desc+="  本机/内网IP: $ips"
    printf '   %s) %s  %s\n' "$i" "$(pad "$n" 12)" "${DIM}$desc${RST}"
    i=$((i + 1))
  done
  local pick; ask pick "请选择前置机（序号）" 1
  if ! [[ $pick =~ ^[0-9]+$ ]] || [ "$pick" -lt 1 ] || [ "$pick" -gt ${#cands[@]} ]; then
    err "无效选择，已回退为直连控制端"; N_RELAY_VIA=""; N_RELAY_HOST=""; N_RELAY_PORT=""; return 0
  fi
  local via=${cands[$((pick - 1))]}
  N_RELAY_VIA=$via
  ips=$(node_ips_hint "$via")
  local def_h=${N_RELAY_HOST:-}
  if [ -z "$def_h" ]; then
    def_h=${NV[$via.N_LAN]:-}
    if [ -z "$def_h" ] && [ -n "$ips" ]; then
      local ip_c
      for ip_c in $ips; do
        [ "$ip_c" = "${NV[$via.N_PUB]}" ] && continue
        if [[ $ip_c =~ ^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.|100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.) ]]; then
          def_h=$ip_c; break
        fi
      done
      [ -z "$def_h" ] && def_h=${ips%% *}
    fi
    [ -z "$def_h" ] && def_h=${NV[$via.N_PUB]}
  fi
  echo "  ${DIM}填写无公网 IP 机器访问 $via 时使用的 IP（例如 $via 的内网/IX IP${ips:+，检测到: $ips}）${RST}"
  ask N_RELAY_HOST "访问 $via 的地址（内网/IX IP 或公网 IP）" "$def_h"
  if [ "${NV[$via.N_MODE]}" = local ]; then
    N_RELAY_PORT=$SRV_PORT
  else
    local def_p=${N_RELAY_PORT:-$SRV_PORT} a
    while :; do
      ask a "在 $via 上用于中转接入的 TCP 端口" "$def_p"
      valid_port "$a" && break; err "端口无效"
    done
    N_RELAY_PORT=$a
  fi
}

sync_relay_if_needed() { # sync_relay_if_needed 节点 —— 若该节点经非本机前置机中转，先同步前置机
  local n=$1 via=${NV[$1.N_RELAY_VIA]}
  [ -n "$via" ] && [ "${NV[$via.N_MODE]}" != local ] || return 0
  info "正在先同步前置机 ${BLD}$via${RST} 以开启中转接入端口 ${NV[$n.N_RELAY_PORT]:-$SRV_PORT}..."
  deploy_node "$via"
}

# ============================================================
#  控制端：云防火墙放行清单（精确到每台机器、每个端口）
# ============================================================
fw_ports() { # fw_ports 节点 -> 每行: 协议 端口 说明
  local X=$1 c ns hs k j o lbl proto dialers=() tcp_dialers=() seen=" " tseen=" "
  declare -A _fw_pt=()
  if [ "${NV[$X.N_WG]}" = 1 ]; then
    for c in "${CHAINS[@]}"; do
      [ -n "${CHAIN_ERR[$c]}" ] && continue
      read -ra ns <<<"${CV[$c.C_NODES]}"; read -ra hs <<<"${CV[$c.C_HOPS]}"
      for ((j = 0; j < ${#hs[@]}; j++)); do
        [ "${hs[j]}" = wg-tcp ] || continue
        o=""; [ "${ns[j]}" = "$X" ] && o=${ns[j+1]}; [ "${ns[j+1]}" = "$X" ] && o=${ns[j]}
        [ -n "$o" ] && _fw_pt[$o]=1
      done
    done
    for c in "${CHAINS[@]}"; do
      [ -n "${CHAIN_ERR[$c]}" ] && continue
      read -ra ns <<<"${CV[$c.C_NODES]}"; read -ra hs <<<"${CV[$c.C_HOPS]}"
      for ((j = 0; j < ${#hs[@]}; j++)); do
        [ "${hs[j]}" = wg ] || [ "${hs[j]}" = wg-tcp ] || continue
        o=""; [ "${ns[j]}" = "$X" ] && o=${ns[j+1]}; [ "${ns[j+1]}" = "$X" ] && o=${ns[j]}
        [ -n "$o" ] || continue
        if [ -n "${_fw_pt[$o]:-}" ]; then
          if [ "$(wgtcp_role "$X" "$o")" = server ] && [[ $tseen != *" $o "* ]]; then
            tseen+="$o "; tcp_dialers+=("$o")
          fi
        else
          [ -n "$(peer_endpoint "$o" "$X")" ] && [[ $seen != *" $o "* ]] && { seen+="$o "; dialers+=("$o"); }
        fi
      done
    done
    if [ ${#dialers[@]} -gt 0 ]; then
      if [ -n "${NV[$X.N_PUB]}" ]; then echo "UDP ${NV[$X.N_WG_PORT]} WireGuard骨干（供 ${dialers[*]} 连入）"
      else echo "UDP ${NV[$X.N_WG_PORT]} WireGuard骨干（仅内网/IX：供 ${dialers[*]} 连入）"; fi
    fi
    if [ ${#tcp_dialers[@]} -gt 0 ]; then
      if [ -n "${NV[$X.N_PUB]}" ]; then echo "TCP ${NV[$X.N_WG_TCP_PORT]} WireGuard-TCP伪装骨干（FakeTCP，供 ${tcp_dialers[*]} 连入）"
      else echo "TCP ${NV[$X.N_WG_TCP_PORT]} WireGuard-TCP伪装骨干（仅内网/IX：供 ${tcp_dialers[*]} 连入）"; fi
    fi
  fi
  for c in "${CHAINS[@]}"; do
    [ -n "${CHAIN_ERR[$c]}" ] && continue
    read -ra ns <<<"${CV[$c.C_NODES]}"; read -ra hs <<<"${CV[$c.C_HOPS]}"
    k=$(( ${#ns[@]} - 1 )); lbl=$(proxy_name "$c")
    proto=$(chain_fw_proto "$c")
    local cli_hint="Surge 连入" direct_hint="Surge 直连"
    if [ "${CV[$c.C_SVC]}" = wgtcp ]; then cli_hint="WG-TCP客户端连入"; direct_hint="WG-TCP客户端直连"; fi
    for ((j = 0; j <= k; j++)); do
      [ "${ns[j]}" = "$X" ] || continue
      if [ $j -eq 0 ] && [ $k -gt 0 ]; then echo "$proto ${CV[$c.C_PORT]} 链路「$lbl」入口（$cli_hint）"
      elif [ $j -gt 0 ] && [ $j -lt $k ] && [ "${hs[j-1]}" = direct ]; then echo "$proto ${CV[$c.C_PORT]} 链路「$lbl」中转（${ns[j-1]} 直转连入）"
      elif [ $j -gt 0 ] && [ $j -lt $k ] && [ "${hs[j-1]}" = direct-lan ]; then echo "$proto ${CV[$c.C_PORT]} 链路「$lbl」中转（仅内网/IX：${ns[j-1]} 直转连入）"
      elif [ $j -eq $k ] && [ $k -eq 0 ]; then echo "$proto $(svc_port "$X" "${CV[$c.C_SVC]}") 链路「$lbl」落地（$direct_hint）"
      elif [ $j -eq $k ] && [ "${hs[j-1]}" = direct ]; then echo "$proto $(svc_port "$X" "${CV[$c.C_SVC]}") 链路「$lbl」落地（${ns[j-1]} 直转连入）"
      elif [ $j -eq $k ] && [ "${hs[j-1]}" = direct-lan ]; then echo "$proto $(svc_port "$X" "${CV[$c.C_SVC]}") 链路「$lbl」落地（仅内网/IX：${ns[j-1]} 直转连入）"
      fi
    done
  done
  if [ -f "$CTL/forwards/$X.list" ]; then
    awk '{p=toupper($1); if(p=="BOTH")p="TCP+UDP"; print p, $2, "普通转发 → " $3 ":" $4}' "$CTL/forwards/$X.list"
  fi
  if [ "${NV[$X.N_MODE]}" = local ] && srv_enabled; then echo "TCP $SRV_PORT 控制端接入服务（被控端拉取配置）"; fi
  if [ "${NV[$X.N_MODE]}" = local ] && web_enabled; then
    if [ "$WEB_PROXY" = caddy ] || [ "$WEB_PROXY" = nginx ]; then
      echo "TCP 80 Web 控制面板反向代理（HTTPS 证书签发与 HTTP 跳转）"
      echo "TCP 443 Web 控制面板反向代理（HTTPS 域名访问：${WEB_DOMAIN}）"
    fi
  fi
  if [ "${NV[$X.N_MODE]}" != local ] && srv_enabled; then
    local m rp; declare -A rby=()
    for m in "${NODES[@]}"; do
      [ "${NV[$m.N_MODE]}" = agent ] && [ "${NV[$m.N_RELAY_VIA]}" = "$X" ] || continue
      rp=${NV[$m.N_RELAY_PORT]:-$SRV_PORT}; rby[$rp]+="$m "
    done
    for rp in "${!rby[@]}"; do echo "TCP $rp 控制端中转接入（供 ${rby[$rp]% } 经本机连入控制端）"; done
  fi
}

show_fw_checklist() {
  load_all
  title "云防火墙 / 安全组放行清单"
  echo "  ${DIM}只列出必须允许「外部主动连入」的端口；没有公网入口的机器只主动连出，无需放行。${RST}"
  echo "  ${YLW}请在云厂商控制台逐个核对端口号与协议（例如 UDP 51820 不要写成 51280）。${RST}"
  local n lines proto port desc
  for n in "${NODES[@]}"; do
    lines=$(fw_ports "$n")
    local addr="${NV[$n.N_PUB]:-无公网入口}"; [ -n "${NV[$n.N_LAN]}" ] && addr+=" / IX:${NV[$n.N_LAN]}"
    echo; printf '  %s %s\n' "${BLD}▸ $n${RST}" "${DIM}($addr)${RST}"
    if [ -z "$lines" ]; then echo "     ${GRN}无需放行任何入站端口${RST}"; continue; fi
    while read -r proto port desc; do printf '     %s %s %s\n' "$(pad "$proto" 8)" "$(pad "$port" 6)" "${DIM}$desc${RST}"; done <<<"$lines"
  done
}

# ============================================================
#  控制端：链路实测 + 故障诊断
# ============================================================
probe_wg() { # probe_wg 目标IP 端口 落地公钥 探测私钥 探测地址 落地网关 -> "ok 延迟 外网延迟" | "hs - 外网" | "fail 原因"
  local ip=$1 p=$2 pub=$3 priv=$4 addr=$5 gw=$6 pns="wgrp$$" r rtt hs inet
  has wg && has ip || { echo "fail 控制端缺少 wireguard-tools/iproute2"; return; }
  ip link del wgrp0 2>/dev/null; ip netns del "$pns" 2>/dev/null
  ip netns add "$pns" 2>/dev/null || { echo "fail 控制端无法创建网络命名空间（容器/OpenVZ 限制）"; return; }
  if ip link add wgrp0 type wireguard 2>/dev/null; then
    wg set wgrp0 private-key <(printf '%s' "$priv") peer "$pub" endpoint "$ip:$p" allowed-ips 0.0.0.0/0
    ip link set wgrp0 netns "$pns"
    ip -n "$pns" addr add "$addr/32" dev wgrp0
    ip -n "$pns" link set lo up; ip -n "$pns" link set wgrp0 mtu 1280 up
    ip -n "$pns" route add default dev wgrp0
    rtt=$(ip netns exec "$pns" ping -c 4 -i 0.3 -W 2 -q "$gw" 2>/dev/null | awk -F/ '/^rtt|^round/{printf "%.0f",$5}')
    hs=$(ip netns exec "$pns" wg show wgrp0 latest-handshakes 2>/dev/null | awk '{print $2}')
    inet=$(ip netns exec "$pns" bash -c 'for t in 1.1.1.1 8.8.8.8 223.5.5.5; do s=$(date +%s%N); timeout 5 bash -c "exec 3<>/dev/tcp/$t/443" 2>/dev/null && { echo $(( ($(date +%s%N) - s) / 1000000 )); exit; }; done' 2>/dev/null)
    if [ -n "$rtt" ]; then r="ok $rtt ${inet:--}"
    elif [ "${hs:-0}" -gt 0 ]; then r="hs - ${inet:--}"
    else r="fail 握手超时"; fi
  else
    r="fail 控制端内核不支持 WireGuard，无法实测 WG 链路"
  fi
  ip netns del "$pns" 2>/dev/null; ip link del wgrp0 2>/dev/null
  echo "$r"
}

probe_wgtcp() { # probe_wgtcp 目标IP TCP端口 落地公钥 探测私钥 探测地址 落地网关 -> "ok 延迟 外网" | "hs - 外网" | "notun" | "fail 原因"
  local ip=$1 p=$2 pub=$3 priv=$4 addr=$5 gw=$6 lp=52999 tun=wgpprb pid="" r
  if [ ! -c /dev/net/tun ]; then
    modprobe tun 2>/dev/null || true
    [ -c /dev/net/tun ] || { echo "notun"; return; }
  fi
  if [ ! -x /usr/local/bin/phantun_client ]; then
    phantun_install_bin >/dev/null 2>&1 || { echo "notun"; return; }
  fi
  modprobe nf_conntrack 2>/dev/null || true
  sysctl -qw net.netfilter.nf_conntrack_tcp_be_liberal=1 >/dev/null 2>&1 || true
  ip link del "$tun" 2>/dev/null
  ipt -t nat -I POSTROUTING 1 -s "${PT_CLI_NET}.254.2/32" ! -o "$tun" -m comment --comment "wgr-probe" -j MASQUERADE 2>/dev/null
  ipt -I FORWARD 1 -i "$tun" -m comment --comment "wgr-probe" -j ACCEPT 2>/dev/null
  ipt -I FORWARD 1 -o "$tun" -m comment --comment "wgr-probe" -j ACCEPT 2>/dev/null
  RUST_LOG=error /usr/local/bin/phantun_client --ipv4-only --local "127.0.0.1:$lp" --remote "$ip:$p" \
    --tun "$tun" --tun-local "${PT_CLI_NET}.254.1" --tun-peer "${PT_CLI_NET}.254.2" >/dev/null 2>&1 &
  pid=$!
  local i; for i in 1 2 3 4 5 6 7 8; do ip link show "$tun" >/dev/null 2>&1 && break; sleep 0.2; done
  if kill -0 "$pid" 2>/dev/null; then
    r=$(probe_wg 127.0.0.1 "$lp" "$pub" "$priv" "$addr" "$gw")
  else
    r="fail 临时 phantun_client 启动失败"
  fi
  kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
  ipt -t nat -D POSTROUTING -s "${PT_CLI_NET}.254.2/32" ! -o "$tun" -m comment --comment "wgr-probe" -j MASQUERADE 2>/dev/null
  ipt -D FORWARD -i "$tun" -m comment --comment "wgr-probe" -j ACCEPT 2>/dev/null
  ipt -D FORWARD -o "$tun" -m comment --comment "wgr-probe" -j ACCEPT 2>/dev/null
  ip link del "$tun" 2>/dev/null
  echo "$r"
}

node_fwd_up() { # 读取节点上某链路的转发计数（仅本机/SSH 节点可实时读取）
  local n=$1 tag=$2
  case ${NV[$n.N_MODE]} in
    local) status_local 2>/dev/null ;;
    ssh) rsh "$n" "$BIN _status" </dev/null 2>/dev/null ;;
    *) return ;;
  esac | awk -v t="$tag" '$1=="FWD" && $2==t {print $3, $4}'
}

chain_test() { # chain_test 链路 -> 0 通过
  local c=$1 ns hs k entry exit svc h p ip via ln b r before after t0 t1
  read -ra ns <<<"${CV[$c.C_NODES]}"; read -ra hs <<<"${CV[$c.C_HOPS]}"
  k=$(( ${#ns[@]} - 1 )); entry=${ns[0]}; exit=${ns[k]}; svc=${CV[$c.C_SVC]}
  printf '\n%s  %s[%s]%s\n     %s\n' "${BLD}▶ $(proxy_name "$c")${RST}" "$MAG" "$(svc_label "$svc" "$exit")" "$RST" "$(chain_path_plain "$c")"
  if [ -n "${CHAIN_ERR[$c]}" ]; then err "链路配置无效：${CHAIN_ERR[$c]}"; return 1; fi
  ln=$(local_node)
  h=$(chain_host "$c"); p=$(chain_port "$c")
  if [ "$svc" = wgtcp ]; then via="模拟 WG-TCP (FakeTCP) 客户端连接 $h:$p"; else via="模拟 Surge 连接 $h:$p"; fi
  if [ "$ln" = "$entry" ] && [ $k -gt 0 ]; then
    b=${ns[1]}
    case ${hs[0]} in wg|wg-tcp) h=$(bb_ip "$b") ;; direct-lan) h=${NV[$b.N_LAN]} ;; *) h=${NV[$b.N_PUB]} ;; esac
    if [ $k -eq 1 ]; then p=$(svc_port "$b" "$svc"); else p=${CV[$c.C_PORT]}; fi
    via="控制端就是入口（本机发出的流量不经过本机转发规则），从第一跳开始测试 $h:$p"
  elif [ "$ln" = "$exit" ] && [ $k -eq 0 ] && [ "$svc" != wgtcp ]; then h=127.0.0.1
  fi
  ip=$(resolve4 "$h")
  echo "     ${DIM}测试方式：$via${RST}"
  [ -z "$ip" ] && { err "无法解析 $h"; return 1; }
  [ $k -gt 0 ] && before=$(node_fwd_up "$entry" "chain:$c")
  if [ "$svc" = wg ]; then
    if [ -z "${NV[$exit.N_PROBE_PRIV]}" ]; then warn "落地 $exit 缺少探测密钥，请先「同步全部」后再测试"; return 1; fi
    r=$(probe_wg "$ip" "$p" "${NV[$exit.N_EXIT_WG_PUB]}" "${NV[$exit.N_PROBE_PRIV]}" "$CL_NET.${NV[$exit.N_ID]}.254" "$CL_NET.${NV[$exit.N_ID]}.1")
    set -- $r
    case $1 in
      ok) ok "WireGuard 握手成功，经整条链路到落地延迟 ${BLD}${2}ms${RST}$([ "$3" != - ] && echo "，经落地访问外网正常（TCP 建连 ${3}ms）" || echo "，${YLW}但经落地访问外网失败（检查落地机能否出网 / NAT）${RST}")"; return 0 ;;
      hs) ok "WireGuard 握手成功（落地禁 ping 网关）$([ "$3" != - ] && echo "，经落地访问外网正常（TCP 建连 ${3}ms）")"; return 0 ;;
      *) shift; err "WireGuard 连接失败：$*" ;;
    esac
  elif [ "$svc" = wgtcp ]; then
    if [ -z "${NV[$exit.N_PROBE_PRIV]}" ]; then warn "落地 $exit 缺少探测密钥，请先「同步全部」后再测试"; return 1; fi
    r=$(probe_wgtcp "$ip" "$p" "${NV[$exit.N_EXIT_WG_PUB]}" "${NV[$exit.N_PROBE_PRIV]}" "$CL_NET.${NV[$exit.N_ID]}.254" "$CL_NET.${NV[$exit.N_ID]}.1")
    set -- $r
    case $1 in
      ok) ok "WG-TCP (FakeTCP) 握手成功，经整条链路到落地延迟 ${BLD}${2}ms${RST}$([ "$3" != - ] && echo "，经落地访问外网正常（TCP 建连 ${3}ms）" || echo "，${YLW}但经落地访问外网失败（检查落地机能否出网 / NAT）${RST}")"; return 0 ;;
      hs) ok "WG-TCP (FakeTCP) 握手成功（落地禁 ping 网关）$([ "$3" != - ] && echo "，经落地访问外网正常（TCP 建连 ${3}ms）")"; return 0 ;;
      notun)
        t0=$(date +%s%N)
        if timeout 6 bash -c "exec 3<>/dev/tcp/$ip/$p" 2>/dev/null; then
          t1=$(date +%s%N); ok "TCP 经整条链路连接到落地 WG-TCP 端口成功，耗时 ${BLD}$(( (t1 - t0) / 1000000 ))ms${RST}（控制端无法创建 TUN，未做 WG 内层握手）"; return 0
        fi
        err "WG-TCP 端口 TCP 建连失败（超时或被拒绝）" ;;
      *) shift; err "WG-TCP (FakeTCP) 连接失败：$*" ;;
    esac
  else
    t0=$(date +%s%N)
    if timeout 6 bash -c "exec 3<>/dev/tcp/$ip/$p" 2>/dev/null; then
      t1=$(date +%s%N); ok "TCP 经整条链路连接到落地 $(svc_label "$svc" "$exit") 成功，耗时 ${BLD}$(( (t1 - t0) / 1000000 ))ms${RST}"; return 0
    fi
    err "TCP 连接失败（超时或被拒绝）"
  fi
  [ $k -gt 0 ] && after=$(node_fwd_up "$entry" "chain:$c")
  chain_diagnose "$c" "$before" "$after"
  return 1
}

chain_diagnose() { # chain_diagnose 链路 入口计数(前) 入口计数(后)
  local c=$1 before=$2 after=$3 ns hs k j a b n d hints=() lst st hsv proto port entry exit
  read -ra ns <<<"${CV[$c.C_NODES]}"; read -ra hs <<<"${CV[$c.C_HOPS]}"
  k=$(( ${#ns[@]} - 1 )); entry=${ns[0]}; exit=${ns[k]}
  info "正在收集链路上各节点状态以定位问题..."
  d=$(mktemp -d); collect_status "$d"; parse_status "$d"; rm -rf "$d"
  local now; now=$(date +%s)
  for n in "${ns[@]}"; do
    if [ -z "${S[$n.ok]}" ]; then
      case ${NV[$n.N_MODE]} in
        manual) hints+=("$n 是手动节点，控制端看不到它的状态：请在 $n 上执行 ${BLD}wgr check${RST} 自检；并确认已执行过最新的部署命令（改动后需要重新粘贴）") ;;
        agent)  hints+=("$n 被控端未在线上报：请在 $n 上执行 ${BLD}wgr check${RST}，确认能访问 $(node_agent_url "$n")$([ -n "${NV[$n.N_RELAY_VIA]}" ] && echo "（前置机 ${NV[$n.N_RELAY_VIA]} 需同步且放行 TCP ${NV[$n.N_RELAY_PORT]:-$SRV_PORT}）")") ;;
        ssh)    hints+=("无法 SSH 获取 $n 的状态（SSH 不通或尚未部署）") ;;
        *)      hints+=("本机节点 $n 尚未部署") ;;
      esac
      continue
    fi
    [ "${S[$n.fwdon]}" = 0 ] && hints+=("$n 的内核 IP 转发被关闭（net.ipv4.ip_forward=0）：重新同步即可修复")
    [ "${S[$n.rules]}" = missing ] && hints+=("$n 的转发规则丢失（可能被其他防火墙程序清空）：重新同步")
    [ "${NV[$n.N_MODE]}" = agent ] && [ "${S[$n.agent]##* }" != "$(cat "$CTL/state/$n.hash" 2>/dev/null)" ] && hints+=("$n 还没有应用最新配置（被控端拉取中），稍后再测")
  done
  for ((j = 0; j < k; j++)); do
    a=${ns[j]}; b=${ns[j+1]}
    if [ "${hs[j]}" = wg ] || [ "${hs[j]}" = wg-tcp ]; then
      hsv=""; local obs_now=$now
      if [ -n "${S[$a.ok]}" ]; then read -r hsv _ <<<"${S[$a.peer.wgr0.${NV[$b.N_WG_PUB]}]:-0}"; obs_now=${S[$a.now]:-$now}; fi
      if [ "${hsv:-0}" = 0 ] && [ -n "${S[$b.ok]}" ]; then read -r hsv _ <<<"${S[$b.peer.wgr0.${NV[$a.N_WG_PUB]}]:-0}"; obs_now=${S[$b.now]:-$now}; fi
      if [ -z "${S[$a.ok]}${S[$b.ok]}" ]; then continue; fi
      st=$(hs_state "${hsv:-0}" "$obs_now")
      if [ "$st" = dead ]; then
        if [ "${hs[j]}" = wg-tcp ]; then
          local srv=$b cli=$a
          [ "$(wgtcp_role "$a" "$b")" = server ] && { srv=$a; cli=$b; }
          local sid=${NV[$srv.N_ID]} tport=${NV[$srv.N_WG_TCP_PORT]}
          [ -n "${S[$srv.ok]}" ] && [ "${S[$srv.pt.wgp0]}" != up ] && hints+=("$srv 的 WG-TCP 伪装服务端 wgr-pt-wgp0 未运行：在 $srv 执行 journalctl -u wgr-pt-wgp0 -n 20")
          [ -n "${S[$cli.ok]}" ] && [ "${S[$cli.pt.wgpc$sid]}" != up ] && hints+=("$cli 的 WG-TCP 伪装客户端 wgr-pt-wgpc$sid 未运行：在 $cli 执行 journalctl -u wgr-pt-wgpc$sid -n 20")
          hints+=("$a ⇄ $b 的 WG-TCP 伪装隧道没有握手：请确认 $srv 云防火墙放行 ${BLD}TCP $tport${RST}（由 $cli 主动发起 FakeTCP 连接），且两端已部署最新配置")
        else
          lst=()
          local ep1 ep2; ep1=$(peer_endpoint "$a" "$b"); ep2=$(peer_endpoint "$b" "$a")
          [ -n "$ep1" ] && lst+=("$b 放行 UDP ${ep1##*:}（$a 连接 $ep1）")
          [ -n "$ep2" ] && lst+=("$a 放行 UDP ${ep2##*:}（$b 连接 $ep2）")
          hints+=("$a ⇄ $b 的 WireGuard 隧道没有握手：请确认 $(IFS='/'; echo "${lst[*]}")；两端都需已部署最新配置")
        fi
      fi
    elif [ "${hs[j]}" = direct-lan ]; then
      proto=$(chain_fw_proto "$c")
      [ $((j + 1)) -eq $k ] && port=$(svc_port "$b" "${CV[$c.C_SVC]}") || port=${CV[$c.C_PORT]}
      hints+=("$a → $b 为内网/IX 直转：请确认 $a 能访问 $b 的内网/IX 地址 ${NV[$b.N_LAN]}:$port（$proto）")
    else
      proto=$(chain_fw_proto "$c")
      [ $((j + 1)) -eq $k ] && port=$(svc_port "$b" "${CV[$c.C_SVC]}") || port=${CV[$c.C_PORT]}
      hints+=("$a → $b 为 iptables 直转：请确认 $b（${NV[$b.N_PUB]}）的云防火墙放行 $proto $port")
    fi
  done
  if [ -n "${S[$exit.ok]}" ]; then
    [ "${CV[$c.C_SVC]}" = wg ] && [ "${S[$exit.if.wgc0]}" != up ] && hints+=("落地 $exit 的 WireGuard 落地接口 wgc0 未运行：在 $exit 上执行 wgr check")
    if [ "${CV[$c.C_SVC]}" = wgtcp ]; then
      [ "${S[$exit.if.wgc0]}" != up ] && hints+=("落地 $exit 的 WireGuard 落地接口 wgc0 未运行：在 $exit 上执行 wgr check")
      [ "${S[$exit.pt.wgp1]}" != up ] && hints+=("落地 $exit 的 WG-TCP 伪装服务 wgr-pt-wgp1 未运行：在 $exit 上执行 journalctl -u wgr-pt-wgp1 -n 30")
    fi
    [ "${CV[$c.C_SVC]}" = ss ] && [ "${S[$exit.svc.ss]}" != up ] && hints+=("落地 $exit 的 Shadowsocks 服务未运行：在 $exit 上执行 journalctl -u wgr-ss -n 30")
    [ "${CV[$c.C_SVC]}" = snell ] && [ "${S[$exit.svc.snell]}" != up ] && hints+=("落地 $exit 的 Snell 服务未运行：在 $exit 上执行 journalctl -u wgr-snell -n 30")
  fi
  if [ $k -gt 0 ] && [ -n "$before" ] && [ -n "$after" ]; then
    local bu bd au ad; read -r bu bd <<<"$before"; read -r au ad <<<"$after"
    proto=$(chain_fw_proto "$c")
    if [ "$au" = "$bu" ]; then
      hints=("${BLD}入口 $entry 完全没有收到测试流量${RST}：请在 $entry 的云防火墙放行 $proto ${CV[$c.C_PORT]}（逐位核对端口号）" "${hints[@]}")
    elif [ "$ad" = "$bd" ]; then
      hints=("入口 $entry 已收到并转发流量，但没有任何回包：问题在 $entry 之后的链路" "${hints[@]}")
    fi
  elif [ $k -gt 0 ] && [ ${#hints[@]} -eq 0 ]; then
    hints+=("各节点状态正常但仍不通，最常见原因是入口 $entry 的云防火墙未放行链路端口 ${CV[$c.C_PORT]}（协议 $(chain_fw_proto "$c")），请逐位核对")
  fi
  [ ${#hints[@]} -eq 0 ] && hints+=("未发现明显问题，请在链路上各节点执行 wgr check 自检")
  echo "  ${BLD}${YLW}可能的原因 / 解决办法：${RST}"
  local i=1 x
  for x in "${hints[@]}"; do printf '   %s %s\n' "${YLW}$i.${RST}" "$x"; i=$((i + 1)); done
}

test_all() {
  load_all
  title "链路实测（从控制端模拟 Surge 客户端，真实走完整条链路）"
  [ ${#CHAINS[@]} -eq 0 ] && { warn "还没有链路"; return 1; }
  local c pass=0 fail=0
  for c in "${CHAINS[@]}"; do if chain_test "$c"; then pass=$((pass + 1)); else fail=$((fail + 1)); fi; done
  echo; hr
  [ $fail = 0 ] && ok "全部 $pass 条链路测试通过" || warn "通过 $pass 条，失败 $fail 条（见上方原因提示）"
  [ $fail = 0 ]
}

show_offline_help() {
  cls; title "机器无法访问 GitHub 时如何部署"
  cat <<EOF

  ${BLD}① 控制端（第一台机器）安装${RST} —— 以下任选一条可用的即可：
     ${GRN}bash <(curl -fsSL https://fastly.jsdelivr.net/gh/$REPO@main/wgr.sh)${RST}
     ${GRN}bash <(curl -fsSL https://gcore.jsdelivr.net/gh/$REPO@main/wgr.sh)${RST}
     ${GRN}bash <(curl -fsSL https://ghfast.top/https://raw.githubusercontent.com/$REPO/main/wgr.sh)${RST}
     ${DIM}都不行时：在电脑上下载 wgr.sh，用 SFTP 上传到 /root，执行 bash /root/wgr.sh${RST}

  ${BLD}② 其他机器（推荐）：被控端接入${RST}
     节点管理 → 添加节点 → 选择「无需 SSH，在该机执行一条接入命令」。
     生成的命令${BLD}只访问控制端${RST}，脚本、配置、shadowsocks-rust / snell-server / Phantun 全部由控制端提供，
     完全不需要 GitHub，也不需要 SSH。之后控制端的修改会自动同步。

  ${BLD}③ 完全手动节点${RST}
     导出的命令会自动依次尝试：控制端 → GitHub → jsDelivr CDN → 镜像。
     若都无法下载：先 SFTP 上传 wgr.sh 为 /usr/local/bin/wgr 并 chmod +x，再执行导出的短命令
     /usr/local/bin/wgr _import <配置包>

  ${BLD}④ 无公网 IP 的 IX 机器（仅能从前置机 SSH 登录）${RST}
     • ${BLD}推荐${RST}：添加节点选「无需 SSH（被控端接入）」→「通过前置机中转接入」，选前置机（如 cn）及其内网/IX IP。
       前置机会自动中转控制端端口，IX 机只需执行一次接入命令，全程无需公网 IP、无需 GitHub、无需 SSH！
     • ${BLD}替代 1${RST}：把控制端直接建在前置机（如腾讯云 BGP）上，直接 SSH 或内网接入 IX。
     • ${BLD}替代 2${RST}：使用 SSH 跳板机（添加 SSH 节点时选前置机作跳板）或手动模式生成的「前置机一键 SSH 推送命令」。

  ${BLD}⑤ 自定义加速前缀${RST}（对脚本与 shadowsocks-rust 下载都生效）
     export WGR_GH_PROXY=https://你的加速域名/   然后再运行 wgr
EOF
  if srv_enabled; then
    echo; echo "  ${BLD}本控制端已提供脚本下载：${RST}${GRN}curl -fsSL $(srv_url)/w -o /usr/local/bin/wgr && chmod +x /usr/local/bin/wgr${RST}"
  fi
}

# ============================================================
#  控制端：Surge / 客户端配置
# ============================================================
last_of() { local a; read -ra a <<<"$1"; echo "${a[${#a[@]}-1]}"; }
first_of() { local a; read -ra a <<<"$1"; echo "${a[0]}"; }

chain_host() { local c=$1; echo "${CV[$c.C_ENTRY_ADDR]:-${NV[$(first_of "${CV[$c.C_NODES]}").N_PUB]}}"; }
chain_port() {
  local c=$1 ns; read -ra ns <<<"${CV[$c.C_NODES]}"
  if [ ${#ns[@]} -eq 1 ]; then svc_port "${ns[0]}" "${CV[$c.C_SVC]}"; else echo "${CV[$c.C_PORT]}"; fi
}
uri_enc() { # RFC 3986 percent-encoding（兼容 ASCII 与 UTF-8 中文/emoji）
  local LC_ALL=C
  local s=$1 i c h out=""
  for ((i = 0; i < ${#s}; i++)); do
    c=${s:i:1}
    case $c in
      [A-Za-z0-9.~_-]) out+=$c ;;
      *) printf -v h '%02X' "'$c"; out+="%${h: -2}" ;;
    esac
  done
  printf '%s' "$out"
}

proxy_name() { # proxy_name 链路 [客户端]
  local c=$1 k=${2:-} l=${CV[$1.C_LABEL]:-$1}
  l=${l//,/ }; l=${l//=/ }
  # 第一个客户端（surge/default）沿用链路名，后加的客户端追加后缀，已有 Surge 配置不受影响
  [ -n "$k" ] && [ "$k" != surge ] && [ "$k" != default ] && l="$l-$k"
  echo "$l"
}

snell_surge_line() { # snell_surge_line 链路 -> Surge / Sub-Store 原生单行 Snell 配置
  local c=$1 exit ver line obfs mode reuse tfo
  exit=$(last_of "${CV[$c.C_NODES]}")
  ver=${NV[$exit.N_SNELL_VER]:-5}
  line="$(proxy_name "$c") = snell, $(chain_host "$c"), $(chain_port "$c"), psk=${NV[$exit.N_SNELL_PSK]}, version=${ver}"
  if [ "$ver" = 6 ]; then
    mode=${NV[$exit.N_SNELL_MODE]:-default}
    line+=", mode=${mode}"
  else
    obfs=${NV[$exit.N_SNELL_OBFS]:-off}
    if [ "$obfs" = http ]; then
      line+=", obfs=http"
      [ -n "${NV[$exit.N_SNELL_OBFS_HOST]}" ] && line+=", obfs-host=${NV[$exit.N_SNELL_OBFS_HOST]}"
    fi
  fi
  reuse=${CV[$c.C_SNELL_REUSE]:-true}
  [ "$reuse" = true ] && line+=", reuse=true"
  tfo=${CV[$c.C_SNELL_TFO]:-false}
  [ "$tfo" = true ] && line+=", tfo=true"
  printf '%s\n' "$line"
}

surge_proxies() { # [Proxy] 行
  local c=$1 exit k
  exit=$(last_of "${CV[$c.C_NODES]}")
  case ${CV[$c.C_SVC]} in
    wg)    for k in $(client_list "$c"); do echo "$(proxy_name "$c" "$k") = wireguard, section-name = wgr-$c-$k"; done ;;
    ss)    echo "$(proxy_name "$c") = ss, $(chain_host "$c"), $(chain_port "$c"), encrypt-method=${NV[$exit.N_SS_METHOD]}, password=${NV[$exit.N_SS_KEY]}, udp-relay=true" ;;
    snell) snell_surge_line "$c" ;;
  esac
}
surge_sections() { # [WireGuard xxx] 段
  local c=$1 exit k psk
  [ "${CV[$c.C_SVC]}" = wg ] || return 0
  exit=$(last_of "${CV[$c.C_NODES]}")
  for k in $(client_list "$c"); do
    client_load "$c" "$k"
    psk=""; [ -n "$K_PSK" ] && psk=", preshared-key = $K_PSK"
    cat <<EOF
[WireGuard wgr-$c-$k]
private-key = $K_PRIV
self-ip = $K_IP
dns-server = ${CV[$c.C_DNS]:-1.1.1.1, 8.8.8.8}
mtu = ${CV[$c.C_MTU]:-1280}
peer = (public-key = ${NV[$exit.N_EXIT_WG_PUB]}, allowed-ips = "0.0.0.0/0", endpoint = $(chain_host "$c"):$(chain_port "$c"), keepalive = 25${psk})

EOF
  done
}
surge_snippet() { # 单条链路
  local c=$1
  if [ "${CV[$c.C_SVC]}" = wgtcp ]; then
    warn "链路「$(proxy_name "$c")」为 WG-TCP (FakeTCP) 落地，需配合本地 phantun_client 使用（请使用导出菜单选项 5 获取 .conf 与启动命令）"
    return 0
  fi
  echo "[Proxy]"; surge_proxies "$c"; echo
  surge_sections "$c"
}
surge_snippets_all() { # 全部有效链路的 Surge 节点片段（[Proxy] + [WireGuard ...]）
  local c has_wg=0
  echo "[Proxy]"
  for c in "${CHAINS[@]}"; do
    [ -n "${CHAIN_ERR[$c]}" ] && continue
    surge_proxies "$c"
    [ "${CV[$c.C_SVC]}" = wg ] && has_wg=1
  done
  if [ $has_wg = 1 ]; then
    echo
    for c in "${CHAINS[@]}"; do
      [ -n "${CHAIN_ERR[$c]}" ] && continue
      surge_sections "$c"
    done
  fi
}
surge_full() {
  local c names=() line
  for c in "${CHAINS[@]}"; do
    [ -n "${CHAIN_ERR[$c]}" ] && continue
    while IFS= read -r line; do names+=("${line%% = *}"); done < <(surge_proxies "$c")
  done
  local group; group=$(IFS=,; echo "${names[*]}"); group=${group//,/, }
  cat <<EOF
# ==========================================================
#  Surge 配置 —— 由 WireGuard-Relay v$VERSION 生成 $(date '+%F %T')
#  可整份导入，也可只复制 [Proxy] / [Proxy Group] / [WireGuard ...] 段
# ==========================================================
[General]
loglevel = notify
ipv6 = false
dns-server = 223.5.5.5, 119.29.29.29, system
skip-proxy = 127.0.0.1, 192.168.0.0/16, 10.0.0.0/8, 172.16.0.0/12, 100.64.0.0/10, 17.0.0.0/8, localhost, *.local
internet-test-url = http://www.gstatic.com/generate_204
proxy-test-url = http://www.gstatic.com/generate_204

[Proxy]
EOF
  for c in "${CHAINS[@]}"; do [ -z "${CHAIN_ERR[$c]}" ] && surge_proxies "$c"; done
  cat <<EOF

[Proxy Group]
WGRelay = select, ${group:-DIRECT}, DIRECT

[Rule]
DOMAIN-SUFFIX,local,DIRECT
GEOIP,CN,DIRECT
FINAL,WGRelay,dns-failed

EOF
  for c in "${CHAINS[@]}"; do [ -z "${CHAIN_ERR[$c]}" ] && surge_sections "$c"; done
}

client_wgconf() { # 标准 WireGuard / WG-TCP 客户端配置
  local c=$1 k=$2 exit ep; exit=$(last_of "${CV[$c.C_NODES]}")
  client_load "$c" "$k"
  if [ "${CV[$c.C_SVC]}" = wgtcp ]; then
    ep="127.0.0.1:51820"
    cat <<EOF
# WireGuard-TCP (FakeTCP / Phantun) 客户端配置
# 远端 FakeTCP 入口: $(chain_host "$c"):$(chain_port "$c") (TCP)
# 请先在本机启动 phantun_client 监听 127.0.0.1:51820，再启动此 WireGuard 配置
EOF
  else
    ep="$(chain_host "$c"):$(chain_port "$c")"
  fi
  cat <<EOF
[Interface]
PrivateKey = $K_PRIV
Address = $K_IP/32
DNS = ${CV[$c.C_DNS]:-1.1.1.1, 8.8.8.8}
MTU = ${CV[$c.C_MTU]:-1280}

[Peer]
PublicKey = ${NV[$exit.N_EXIT_WG_PUB]}
EOF
  [ -n "$K_PSK" ] && echo "PresharedKey = $K_PSK"
  cat <<EOF
AllowedIPs = 0.0.0.0/0
Endpoint = $ep
PersistentKeepalive = 25
EOF
}

client_wgtcp_guide() { # WG-TCP 客户端启动指南（Linux / OpenWrt / 旁路由）
  local c=$1 k=$2 host port; host=$(chain_host "$c"); port=$(chain_port "$c")
  cat <<EOF
# ==========================================================
#  WireGuard-TCP (FakeTCP / Phantun) 客户端接入命令
#  链路: $(proxy_name "$c" "$k")    远端: $host:$port (纯 TCP)
#  配套 WireGuard 配置: $CTL/output/$c-$k.conf
# ==========================================================
# 1) 安装 phantun_client (Linux x86_64/arm64 静态二进制):
#    https://github.com/dndx/phantun/releases/tag/$PHANTUN_VER
#
# 2) 在客户端开启内核转发与 FakeTCP 伪装 NAT（Linux / OpenWrt 以 root 执行）:
sysctl -w net.ipv4.ip_forward=1
sysctl -w net.netfilter.nf_conntrack_tcp_be_liberal=1
iptables -t nat -C POSTROUTING -s 192.168.200.2/32 ! -o wgpc0 -j MASQUERADE 2>/dev/null \\
  || iptables -t nat -A POSTROUTING -s 192.168.200.2/32 ! -o wgpc0 -j MASQUERADE
iptables -C FORWARD -i wgpc0 -j ACCEPT 2>/dev/null || iptables -A FORWARD -i wgpc0 -j ACCEPT
iptables -C FORWARD -o wgpc0 -j ACCEPT 2>/dev/null || iptables -A FORWARD -o wgpc0 -j ACCEPT
#
# 3) 启动 phantun_client（将本地 WireGuard UDP 伪装为 TCP 连向 $host:$port）:
phantun_client --ipv4-only --local 127.0.0.1:51820 --remote ${host}:${port} \\
  --tun wgpc0 --tun-local 192.168.200.1 --tun-peer 192.168.200.2
#
# 4) 启动 WireGuard 客户端（Endpoint 已自动指向 127.0.0.1:51820）:
wg-quick up $c-$k.conf
#
# 说明: Surge iOS/Mac 内置 WireGuard 仅支持原生 UDP。
# Surge / Clash / 小火箭等用户防 UDP QoS 推荐方案:
#   在服务器之间（如 国内入口 ══WG·TCP══► 海外落地）使用 WG-TCP 骨干伪装，
#   落地协议选用 Snell 或 Shadowsocks 2022（全平台原生支持，对主动探测静默，全程纯 TCP）
#   或 WireGuard（国内短距 UDP + 跨境 FakeTCP）。
EOF
}
wg_uri() { # wg_uri 链路 客户端 -> wireguard:// 分享链接（兼容 Surge / Sub-Store / Shadowrocket 等导入）
  local c=$1 k=$2 exit raw_dns _d=() dns mtu q
  exit=$(last_of "${CV[$c.C_NODES]}")
  client_load "$c" "$k"
  raw_dns=${CV[$c.C_DNS]:-1.1.1.1, 8.8.8.8}
  read -ra _d <<<"${raw_dns//,/ }"
  dns=$(IFS=,; echo "${_d[*]}")
  mtu=${CV[$c.C_MTU]:-1280}
  q="publickey=$(uri_enc "${NV[$exit.N_EXIT_WG_PUB]}")"
  [ -n "$K_PSK" ] && q+="&presharedkey=$(uri_enc "$K_PSK")"
  q+="&address=$(uri_enc "$K_IP/32")"
  [ -n "$dns" ] && q+="&dns=$(uri_enc "$dns")"
  [ -n "$mtu" ] && q+="&mtu=$mtu"
  q+="&keepalive=25"
  printf 'wireguard://%s@%s:%s?%s#%s\n' \
    "$(uri_enc "$K_PRIV")" "$(chain_host "$c")" "$(chain_port "$c")" "$q" "$(uri_enc "$(proxy_name "$c" "$k")")"
}
ss_uri() { # ss_uri 链路 -> ss:// 分享链接（SIP022）
  local c=$1 exit; exit=$(last_of "${CV[$c.C_NODES]}")
  printf 'ss://%s:%s@%s:%s#%s\n' \
    "${NV[$exit.N_SS_METHOD]}" "$(uri_enc "${NV[$exit.N_SS_KEY]}")" \
    "$(chain_host "$c")" "$(chain_port "$c")" "$(uri_enc "$(proxy_name "$c")")"
}
chain_uris() { # chain_uris 链路 -> 输出该链路全部客户端的分享链接 / 节点行（wireguard:// · ss:// · Snell 行）
  local c=$1 k
  case ${CV[$c.C_SVC]} in
    wg)    for k in $(client_list "$c"); do wg_uri "$c" "$k"; done ;;
    ss)    ss_uri "$c" ;;
    snell) snell_surge_line "$c" ;;
  esac
}
all_uris() { # 输出全部有效链路的分享链接（每行一条）
  local c
  for c in "${CHAINS[@]}"; do
    [ -n "${CHAIN_ERR[$c]}" ] && continue
    chain_uris "$c"
  done
}
all_uris_b64() { # 输出全部有效链路分享链接的 Base64 订阅内容
  local u; u=$(all_uris)
  [ -n "$u" ] || return 0
  printf '%s\n' "$u" | base64 | tr -d '\n'
  printf '\n'
}
print_qr() { # print_qr 内容 —— 终端打印二维码
  if has qrencode || pkg_install qrencode >/dev/null 2>&1; then
    printf '%s' "$1" | qrencode -t ansiutf8
  else
    warn "未安装 qrencode，跳过二维码显示（可直接复制上方内容）"
  fi
}

write_outputs() {
  mkdir -p "$CTL/output"; chmod 700 "$CTL/output"
  rm -f "$CTL/output"/*.conf "$CTL/output"/*-wgtcp.txt "$CTL/output/uris.txt" "$CTL/output/sub.txt"
  surge_full > "$CTL/output/surge.conf"
  surge_snippets_all > "$CTL/output/surge-nodes.conf"
  all_uris > "$CTL/output/uris.txt"
  if [ -s "$CTL/output/uris.txt" ]; then
    base64 < "$CTL/output/uris.txt" | tr -d '\n' > "$CTL/output/sub.txt"
    printf '\n' >> "$CTL/output/sub.txt"
  fi
  local c k
  for c in "${CHAINS[@]}"; do
    [ -n "${CHAIN_ERR[$c]}" ] && continue
    [ "${CV[$c.C_SVC]}" = wg ] || [ "${CV[$c.C_SVC]}" = wgtcp ] || continue
    for k in $(client_list "$c"); do
      client_wgconf "$c" "$k" > "$CTL/output/$c-$k.conf"
      [ "${CV[$c.C_SVC]}" = wgtcp ] && client_wgtcp_guide "$c" "$k" > "$CTL/output/$c-$k-wgtcp.txt"
    done
  done
  chmod 600 "$CTL/output"/* 2>/dev/null
}

# ============================================================
#  控制端：展示（节点表 / 拓扑图）
# ============================================================
mode_label() { case $1 in local) echo "本机" ;; ssh) echo "SSH" ;; agent) echo "被控端" ;; *) echo "手动" ;; esac; }

print_nodes() {
  if [ ${#NODES[@]} -eq 0 ]; then echo "  ${DIM}（暂无节点）${RST}"; return; fi
  printf '  %s%s%s%s%s%s%s\n' "$BLD" "$(pad ID 4)" "$(pad 名称 12)" "$(pad 管理 13)" "$(pad '公网 / IX入口' 24)" "$(pad WireGuard 20)" "落地服务$RST"
  local n wg ex pub ml
  for n in "${NODES[@]}"; do
    ml=$(mode_label "${NV[$n.N_MODE]}")
    [ "${NV[$n.N_MODE]}" = agent ] && [ -n "${NV[$n.N_RELAY_VIA]}" ] && ml+="→${NV[$n.N_RELAY_VIA]}"
    [ "${NV[$n.N_MODE]}" = ssh ] && [ -n "${NV[$n.N_SSH_JUMP]}" ] && ml+="↗${NV[$n.N_SSH_JUMP]}"
    if [ -n "${NV[$n.N_PUB]}" ]; then
      pub=${NV[$n.N_PUB]}
      [ -n "${NV[$n.N_LAN]}" ] && pub+=" ${DIM}(IX)${RST}"
    elif [ -n "${NV[$n.N_LAN]}" ]; then
      pub="${CYN}IX:${NV[$n.N_LAN]}${RST}"
    else
      pub="${DIM}无公网入口${RST}"
    fi
    if [ "${NV[$n.N_WG]}" = 1 ]; then
      wg="${GRN}✓${RST} :${NV[$n.N_WG_PORT]}"
      [ "${NV[$n.N_WG_TCP]}" = 1 ] && wg+="${MAG}+T:${NV[$n.N_WG_TCP_PORT]}${RST}"
    else
      wg="${DIM}✗ 不部署${RST}"
    fi
    ex=""
    [ "${NV[$n.N_EXIT_WG]}" = 1 ] && ex+="WG:${NV[$n.N_EXIT_WG_PORT]} "
    [ "${NV[$n.N_EXIT_WGTCP]}" = 1 ] && ex+="WG-TCP:${NV[$n.N_EXIT_WGTCP_PORT]} "
    [ "${NV[$n.N_EXIT_SS]}" = 1 ] && ex+="SS:${NV[$n.N_SS_PORT]} "
    [ "${NV[$n.N_EXIT_SNELL]}" = 1 ] && ex+="Snell${NV[$n.N_SNELL_VER]:-5}:${NV[$n.N_SNELL_PORT]}"
    ex=${ex% }
    printf '  %s%s%s%s%s%s\n' "$(pad "${NV[$n.N_ID]}" 4)" "$(pad "$n" 12)" "$(pad "$ml" 13)" \
      "$(pad "$pub" 24)" "$(pad "$wg" 20)" "${ex:-${DIM}-${RST}}"
  done
}

chain_path_plain() { # 链路示意图（静态）
  local c=$1 ns hs j s cli="Surge"
  read -ra ns <<<"${CV[$c.C_NODES]}"; read -ra hs <<<"${CV[$c.C_HOPS]}"
  [ "${CV[$c.C_SVC]}" = wgtcp ] && cli="WG-TCP客户端"
  s="${DIM}${cli}${RST} ─► ${BLD}${ns[0]}${RST}"
  for ((j = 0; j < ${#hs[@]}; j++)); do
    case ${hs[j]} in
      wg)         s+=" ${GRN}══WG══►${RST} " ;;
      wg-tcp)     s+=" ${MAG}══WG·TCP══►${RST} " ;;
      direct-lan) s+=" ${YLW}──IX直转──►${RST} " ;;
      *)          s+=" ${CYN}──直转──►${RST} " ;;
    esac
    s+="${BLD}${ns[j+1]}${RST}"
  done
  s+=" ⇒ 🌐"
  echo "$s"
}

print_chains() {
  if [ ${#CHAINS[@]} -eq 0 ]; then echo "  ${DIM}（暂无链路）${RST}"; return; fi
  local c i=1 exit
  for c in "${CHAINS[@]}"; do
    exit=$(last_of "${CV[$c.C_NODES]}")
    printf '  %s %s  %s[%s]%s  客户端连接 %s\n' "${BLD}$i)${RST}" "${BLD}$(proxy_name "$c")${RST}" "$MAG" "$(svc_label "${CV[$c.C_SVC]}" "$exit")" "$RST" "$(chain_host "$c"):$(chain_port "$c")"
    printf '     %s\n' "$(chain_path_plain "$c")"
    [ -n "${CHAIN_ERR[$c]}" ] && printf '     %s\n' "${RED}⚠ 无效：${CHAIN_ERR[$c]}${RST}"
    i=$((i + 1))
  done
}

print_forwards() {
  local n f any=0 proto lp th tp name
  for n in "${NODES[@]}"; do
    f="$CTL/forwards/$n.list"; [ -s "$f" ] || continue
    while read -r proto lp th tp name; do
      [ -z "$proto" ] && continue; any=1
      printf '  %s  %s :%s ─► %s:%s  %s\n' "$(pad "$name" 12)" "$(pad "$n" 10)" "$lp" "$th" "$tp" "${DIM}${proto/both/tcp+udp}${RST}"
    done < "$f"
  done
  [ $any = 0 ] && echo "  ${DIM}（暂无普通转发）${RST}"
}

show_topology() {
  load_all; cls
  title "拓扑总览"
  echo; echo "${BLD}节点${RST}"; print_nodes
  echo; echo "${BLD}链路${RST}"; print_chains
  echo; echo "${BLD}普通端口转发${RST}"; print_forwards
  echo
  echo "${DIM}图例：══WG·TCP══► WG-TCP 伪装隧道(FakeTCP)   ══WG══► WireGuard UDP 隧道   ──直转──► 公网直转   ──IX直转──► 内网/IX 直转${RST}"
}

# ============================================================
#  控制端：节点管理
# ============================================================
detect_pub_local() { curl -4 -fsS --max-time 6 https://api.ipify.org 2>/dev/null || curl -4 -fsS --max-time 6 https://ip.sb 2>/dev/null; }
DETECT_CMD='curl -4 -fsS --max-time 6 https://api.ipify.org 2>/dev/null || curl -4 -fsS --max-time 6 https://ip.sb 2>/dev/null'

ask_port() { # ask_port 变量 提示 默认 [排除端口...]
  local _pv=$1 _pp=$2 _pd=$3; shift 3
  local _px _pa
  while :; do
    ask _pa "$_pp" "$_pd"
    valid_port "$_pa" || { err "端口无效"; continue; }
    for _px in "$@"; do [ "$_pa" = "$_px" ] && { err "端口 $_pa 与本机其他端口冲突"; continue 2; }; done
    if chain_or_fwd_port "$_pa"; then err "端口 $_pa 已被链路/转发占用"; continue; fi
    break
  done
  printf -v "$_pv" '%s' "$_pa"
}
chain_or_fwd_port() {
  local c f
  for c in "${CHAINS[@]}"; do [ "${CV[$c.C_PORT]}" = "$1" ] && return 0; done
  for f in "$CTL"/forwards/*.list; do [ -e "$f" ] && awk -v p="$1" '$2==p{f=1} END{exit !f}' "$f" && return 0; done
  return 1
}

ask_pub() { # ask_pub 默认值 -> N_PUB
  local a
  while :; do
    echo "  ${DIM}公网入口 = Surge 或其他机器能主动连进来的 IPv4/域名。IX 内网机、无公网 IP 的 NAT 机请输入 0${RST}"
    ask a "公网入站地址" "${1:-0}"
    case $a in 0|none|no|无) N_PUB=""; return ;; esac
    [[ $a == *:* ]] && { err "暂不支持 IPv6 地址，请填写 IPv4 或解析到 IPv4 的域名"; continue; }
    if ! is_ipv4 "$a" && [ -z "$(resolve4 "$a")" ]; then warn "域名 $a 当前无法解析，仍会保存（支持 DDNS 自动更新）"; fi
    N_PUB=$a; return
  done
}

ask_exit() { # 设置 N_EXIT_*（支持 WireGuard / WG-TCP / SS2022 / Snell 任意组合）
  echo "  是否作为${BLD}落地机${RST}（流量最终从这台机器出去）？"
  echo "   1) 否，仅做入口/中转"
  echo "   2) WireGuard 落地（Surge 原生 WireGuard，UDP）"
  echo "   3) WireGuard-TCP 伪装落地（FakeTCP / Phantun，纯 TCP 穿透 UDP 封锁与 QoS）"
  echo "   4) Shadowsocks 2022 落地（TCP+UDP，多客户端通用）"
  echo "   5) Snell 落地（Surge 专属高性能协议，支持 v4 / v5 / v6）"
  echo "   6) 自定义组合（可同时开启 WG / WG-TCP / SS2022 / Snell 中的多个）"
  local m d=1 cnt=$(( ${N_EXIT_WG:-0} + ${N_EXIT_WGTCP:-0} + ${N_EXIT_SS:-0} + ${N_EXIT_SNELL:-0} ))
  if [ "$cnt" -gt 1 ]; then d=6
  elif [ "${N_EXIT_WG:-0}" = 1 ]; then d=2
  elif [ "${N_EXIT_WGTCP:-0}" = 1 ]; then d=3
  elif [ "${N_EXIT_SS:-0}" = 1 ]; then d=4
  elif [ "${N_EXIT_SNELL:-0}" = 1 ]; then d=5
  fi
  ask m "请选择" "$d"
  case $m in
    2) N_EXIT_WG=1; N_EXIT_WGTCP=0; N_EXIT_SS=0; N_EXIT_SNELL=0 ;;
    3) N_EXIT_WG=0; N_EXIT_WGTCP=1; N_EXIT_SS=0; N_EXIT_SNELL=0 ;;
    4) N_EXIT_WG=0; N_EXIT_WGTCP=0; N_EXIT_SS=1; N_EXIT_SNELL=0 ;;
    5) N_EXIT_WG=0; N_EXIT_WGTCP=0; N_EXIT_SS=0; N_EXIT_SNELL=1 ;;
    6) if yesno "  开启 WireGuard 落地（UDP）？"             "$([ "${N_EXIT_WG:-0}" = 1 ] && echo y || echo n)"; then N_EXIT_WG=1; else N_EXIT_WG=0; fi
       if yesno "  开启 WireGuard-TCP 伪装落地（FakeTCP）？" "$([ "${N_EXIT_WGTCP:-0}" = 1 ] && echo y || echo n)"; then N_EXIT_WGTCP=1; else N_EXIT_WGTCP=0; fi
       if yesno "  开启 Shadowsocks 2022 落地？"             "$([ "${N_EXIT_SS:-0}" = 1 ] && echo y || echo n)"; then N_EXIT_SS=1; else N_EXIT_SS=0; fi
       if yesno "  开启 Snell 落地？"                        "$([ "${N_EXIT_SNELL:-0}" = 1 ] && echo y || echo n)"; then N_EXIT_SNELL=1; else N_EXIT_SNELL=0; fi ;;
    *) N_EXIT_WG=0; N_EXIT_WGTCP=0; N_EXIT_SS=0; N_EXIT_SNELL=0 ;;
  esac
  local excl=("${N_SSH_PORT:-22}")
  [ "${N_WG:-0}" = 1 ] && [ -n "${N_WG_PORT:-}" ] && excl+=("$N_WG_PORT")
  [ "${N_WG:-0}" = 1 ] && [ "${N_WG_TCP:-0}" = 1 ] && [ -n "${N_WG_TCP_PORT:-}" ] && excl+=("$N_WG_TCP_PORT")
  if [ "$N_EXIT_WG" = 1 ]; then
    ask_port N_EXIT_WG_PORT "WireGuard 落地监听 UDP 端口" "${N_EXIT_WG_PORT:-51821}" "${excl[@]}"
    excl+=("$N_EXIT_WG_PORT")
  fi
  if [ "$N_EXIT_WGTCP" = 1 ]; then
    ask_port N_EXIT_WGTCP_PORT "WireGuard-TCP 伪装落地监听 TCP 端口（建议 51823 或 443）" "${N_EXIT_WGTCP_PORT:-51823}" "${excl[@]}"
    excl+=("$N_EXIT_WGTCP_PORT")
    if [ "$N_EXIT_WG" != 1 ]; then
      # 仅开启 WG-TCP 落地时，wgc0 仅监听本机内部 UDP 端口（无需公网放行）
      if [ -z "${N_EXIT_WG_PORT:-}" ] || [ "$N_EXIT_WG_PORT" = "$N_EXIT_WGTCP_PORT" ] || [ "$N_EXIT_WG_PORT" = "${N_WG_PORT:-}" ]; then
        N_EXIT_WG_PORT=$(free_port 51821)
        while [[ " ${excl[*]} " == *" $N_EXIT_WG_PORT "* ]]; do N_EXIT_WG_PORT=$((N_EXIT_WG_PORT + 1)); done
      fi
      excl+=("$N_EXIT_WG_PORT")
    fi
    info "WG-TCP 落地使用 Phantun 无状态 FakeTCP（无 TCP-over-TCP 熔断），对外仅暴露 TCP $N_EXIT_WGTCP_PORT"
    info "${DIM}客户端提示：Linux/OpenWrt 配合 phantun_client 即可直连；Surge/Clash/小火箭用户推荐用「══WG·TCP══► 骨干伪装 + SS2022/Snell/WG 落地」${RST}"
  fi
  if [ "$N_EXIT_WG" = 1 ] || [ "$N_EXIT_WGTCP" = 1 ]; then
    if [ -z "$N_EXIT_WG_PRIV" ]; then N_EXIT_WG_PRIV=$(wg genkey); N_EXIT_WG_PUB=$(printf '%s' "$N_EXIT_WG_PRIV" | wg pubkey); fi
    if [ -z "$N_PROBE_PRIV" ]; then N_PROBE_PRIV=$(wg genkey); N_PROBE_PUB=$(printf '%s' "$N_PROBE_PRIV" | wg pubkey); fi
  fi
  if [ "$N_EXIT_SS" = 1 ]; then
    ask_port N_SS_PORT "Shadowsocks 2022 监听端口" "${N_SS_PORT:-$(rand_port)}" "${excl[@]}"
    excl+=("$N_SS_PORT")
    if [ -z "$N_SS_KEY" ]; then
      echo "   加密方式: 1) 2022-blake3-aes-128-gcm（推荐）  2) 2022-blake3-aes-256-gcm  3) 2022-blake3-chacha20-poly1305"
      ask m "请选择" 1
      case $m in
        2) N_SS_METHOD=2022-blake3-aes-256-gcm; N_SS_KEY=$(head -c 32 /dev/urandom | base64) ;;
        3) N_SS_METHOD=2022-blake3-chacha20-poly1305; N_SS_KEY=$(head -c 32 /dev/urandom | base64) ;;
        *) N_SS_METHOD=2022-blake3-aes-128-gcm; N_SS_KEY=$(head -c 16 /dev/urandom | base64) ;;
      esac
    fi
  fi
  if [ "$N_EXIT_SNELL" = 1 ]; then
    ask_port N_SNELL_PORT "Snell 监听端口" "${N_SNELL_PORT:-$(rand_port)}" "${excl[@]}"
    echo "   Snell 版本:"
    echo "     1) v5（推荐，支持 QUIC Proxy 与动态分片，向下兼容 v4 客户端）"
    echo "     2) v6（最新 Beta，PSK 派生流量多样性，需 Surge iOS 5.20+ / Mac 6.7+，不支持 armv7l）"
    echo "     3) v4（经典稳定版，仅 TCP，兼容老版本客户端）"
    local vd=1; [ "${N_SNELL_VER:-5}" = 6 ] && vd=2; [ "${N_SNELL_VER:-5}" = 4 ] && vd=3
    ask m "请选择 Snell 版本" "$vd"
    case $m in
      2) N_SNELL_VER=6 ;;
      3) N_SNELL_VER=4 ;;
      *) N_SNELL_VER=5 ;;
    esac
    [ -z "$N_SNELL_PSK" ] && N_SNELL_PSK=$(gen_snell_psk)
    if [ "$N_SNELL_VER" = 6 ]; then
      N_SNELL_OBFS=off; N_SNELL_OBFS_HOST=""
      echo "   Snell v6 传输模式（服务端与客户端必须一致）:"
      echo "     1) default（推荐，AES 加密 + PSK 派生流量整形）"
      echo "     2) unshaped（仅 AES 加密，吞吐高约 10%，无流量整形）"
      echo "     3) unsafe-raw（明文无加密，仅限内网或已有外层加密隧道时使用）"
      local md=1; [ "${N_SNELL_MODE:-default}" = unshaped ] && md=2; [ "${N_SNELL_MODE:-default}" = unsafe-raw ] && md=3
      ask m "请选择传输模式" "$md"
      case $m in
        2) N_SNELL_MODE=unshaped ;;
        3) N_SNELL_MODE=unsafe-raw ;;
        *) N_SNELL_MODE=default ;;
      esac
    else
      N_SNELL_MODE=""
      if yesno "   开启 Snell HTTP 混淆（obfs=http）？（一般中转无需开启）" "$([ "${N_SNELL_OBFS:-off}" = http ] && echo y || echo n)"; then
        N_SNELL_OBFS=http
        ask N_SNELL_OBFS_HOST "   HTTP 混淆域名（obfs-host）" "${N_SNELL_OBFS_HOST:-bing.com}"
      else
        N_SNELL_OBFS=off; N_SNELL_OBFS_HOST=""
      fi
    fi
  fi
}

ask_lan() { # 可选内网/IX 地址 -> N_LAN
  local a def=${1:-}
  while :; do
    echo "  ${DIM}内网/IX 地址 = 前置机能直连该机器的私网/IX IP（例如从腾讯云 SSH 登录 IX 用的 IP）；不需要可填 0 或直接回车${RST}"
    ask a "内网/IX 地址（可选）" "${def:-0}"
    case $a in ""|0|none|no|无) N_LAN=""; return ;; esac
    [[ $a == *:* ]] && { err "暂不支持 IPv6，请填写 IPv4 或域名"; continue; }
    N_LAN=$a; return
  done
}

ask_wg() {
  local d=y; [ "${N_WG:-1}" = 0 ] && d=n
  if [ -z "$N_PUB" ] && [ -z "$N_LAN" ]; then
    info "该机器既无公网入口也无内网/IX 地址，必须通过 WireGuard 主动连出去组网，已自动开启 WireGuard"
    N_WG=1
  elif yesno "在该机器部署 WireGuard？（用于机器之间建立加密隧道；选否则使用 iptables 直转）" "$d"; then
    N_WG=1
  else
    N_WG=0
    N_WG_TCP=0
  fi
  if [ "$N_WG" = 1 ]; then
    ask_port N_WG_PORT "WireGuard 骨干隧道监听 UDP 端口" "${N_WG_PORT:-51820}" "${N_SSH_PORT:-22}"
    if [ -z "$N_WG_PRIV" ]; then N_WG_PRIV=$(wg genkey); N_WG_PUB=$(printf '%s' "$N_WG_PRIV" | wg pubkey); fi
    N_MTU=${N_MTU:-1380}
    local td=n; [ "${N_WG_TCP:-0}" = 1 ] && td=y
    if yesno "同时开启 WireGuard-TCP 伪装？（FakeTCP / Phantun，把 WG UDP 伪装成 TCP，穿透运营商 UDP QoS/封锁）" "$td"; then
      N_WG_TCP=1
      ask_port N_WG_TCP_PORT "WireGuard-TCP 伪装监听 TCP 端口（建议 51822 或 443）" "${N_WG_TCP_PORT:-51822}" "${N_SSH_PORT:-22}" "$N_WG_PORT"
    else
      N_WG_TCP=0
    fi
  fi
}

ask_ssh() {
  local a jumps=() n
  for n in "${NODES[@]}"; do [ "$n" != "${N_NAME:-}" ] && [ "${NV[$n.N_MODE]}" = ssh ] && jumps+=("$n"); done
  if [ ${#jumps[@]} -gt 0 ]; then
    if yesno "是否通过已有 SSH 节点作为跳板机登录？（无公网 IP 的 IX 机器选 y）" "$([ -n "${N_SSH_JUMP:-}" ] && echo y || echo n)"; then
      local i=1; for n in "${jumps[@]}"; do echo "   $i) $n (${NV[$n.N_SSH_USER]}@${NV[$n.N_SSH_HOST]}:${NV[$n.N_SSH_PORT]})"; i=$((i + 1)); done
      ask a "选择跳板机（序号）" 1
      if [[ $a =~ ^[0-9]+$ ]] && [ "$a" -ge 1 ] && [ "$a" -le ${#jumps[@]} ]; then N_SSH_JUMP=${jumps[$((a - 1))]}; else N_SSH_JUMP=""; fi
    else
      N_SSH_JUMP=""
    fi
  else
    N_SSH_JUMP=""
  fi
  ask N_SSH_HOST "SSH 地址（IP/域名，IX 机填内网/IX IP）" "$N_SSH_HOST"
  ask a "SSH 端口" "${N_SSH_PORT:-22}"; valid_port "$a" && N_SSH_PORT=$a || N_SSH_PORT=22
  ask N_SSH_USER "SSH 用户（非 root 需配置免密 sudo）" "${N_SSH_USER:-root}"
}

node_add() {
  load_all
  title "添加节点 #$(( ${#NODES[@]} + 1 ))"
  kv_clear $NODE_KEYS
  local name m d
  while :; do
    ask name "节点名称（英文/数字，如 cn、ix、hk、jp）"
    valid_name "$name" || { err "名称只能包含字母、数字、-、_，以字母或数字开头，最长 16 位"; continue; }
    node_exists "$name" && { err "节点 $name 已存在"; continue; }
    break
  done
  N_NAME=$name; N_ID=$(next_node_id)
  local has_local=0; local_node >/dev/null && has_local=1
  echo "  该节点如何管理？"
  [ $has_local = 0 ] && echo "   1) 就是当前这台机器（本机）"
  echo "   2) 远程机器，通过 SSH 一键管理（需要 SSH 密码或密钥）"
  echo "   3) 远程机器，${BLD}无需 SSH${RST}：在该机执行一条接入命令，之后自动同步、可看实时状态（推荐）"
  echo "   4) 远程机器，完全手动：每次改动后到该机粘贴命令（该机连控制端也访问不了时使用）"
  d=2; [ $has_local = 0 ] && [ ${#NODES[@]} -eq 0 ] && d=1
  ask m "请选择" "$d"
  [ "$m" = 1 ] && [ $has_local = 1 ] && m=2
  local detected=""
  case $m in
    1) N_MODE=local; N_SSH_PORT=$(ss -tlnp 2>/dev/null | awk '/sshd/{split($4,a,":"); print a[length(a)]; exit}')
       info "正在检测本机公网 IPv4..."; detected=$(detect_pub_local) ;;
    3) N_MODE=agent; server_ensure || return 1; N_AGENT_KEY=$(gen_key); ask_agent_relay ;;
    4) N_MODE=manual ;;
    *) N_MODE=ssh; ask_ssh
       NV[$N_NAME.N_SSH_HOST]=$N_SSH_HOST; NV[$N_NAME.N_SSH_PORT]=$N_SSH_PORT; NV[$N_NAME.N_SSH_USER]=$N_SSH_USER; NV[$N_NAME.N_SSH_JUMP]=$N_SSH_JUMP
       if ssh_test "$N_NAME"; then ok "SSH 免密连接正常"
       elif yesno "尚未配置 SSH 免密登录，现在配置？（需要输入一次该机器密码）" y; then ssh_setup_key "$N_NAME"
       fi
       if ssh_test "$N_NAME"; then
         info "正在检测该机器公网 IPv4..."; detected=$(rsh "$N_NAME" "$DETECT_CMD" </dev/null 2>/dev/null | tr -d '\r')
       fi
       [ -z "$detected" ] && ! [[ $N_SSH_HOST == *:* ]] && detected=$N_SSH_HOST ;;
  esac
  N_SSH_PORT=${N_SSH_PORT:-22}
  [ -n "$detected" ] && info "检测到出口 IPv4：$detected（若该机器只能出不能进，请输入 0）"
  ask_pub "$detected"
  if [ -z "$N_PUB" ]; then
    local lan_def=""
    [ "$N_MODE" = ssh ] && [ -n "$N_SSH_HOST" ] && lan_def=$N_SSH_HOST
    ask_lan "$lan_def"
  fi
  ask_wg
  ask_exit
  node_save; mark_dirty
  local newn=$N_NAME mode=$N_MODE
  load_all
  ok "已添加节点 ${BLD}$newn${RST}"
  if [ "$mode" = agent ]; then
    sync_relay_if_needed "$newn"
    agent_publish "$newn"
    show_join "$newn"
    if yesno "现在去 $newn 上执行这条命令，然后在这里等待它接入？" y; then agent_wait "$newn"; fi
  fi
}

node_pick() { # node_pick 提示 -> PICKED
  PICKED=""
  [ ${#NODES[@]} -eq 0 ] && { warn "还没有节点"; return 1; }
  print_nodes
  local a; ask a "$1（输入 ID）"
  PICKED=$(node_by_id "$a"); [ -z "$PICKED" ] && [ -n "$a" ] && node_exists "$a" && PICKED=$a
  [ -n "$PICKED" ] || { err "无效的节点"; return 1; }
}

report_invalid() {
  load_all
  local c bad=0
  for c in "${CHAINS[@]}"; do
    [ -n "${CHAIN_ERR[$c]}" ] && { warn "链路 $c 已失效：${CHAIN_ERR[$c]}"; bad=1; }
  done
  return $bad
}

node_edit() {
  load_all; title "编辑节点"
  node_pick "选择要编辑的节点" || return
  node_load "$PICKED"
  echo "   1) 管理方式 / 中转接入   2) 公网入站地址   3) 内网/IX 地址（当前 ${N_LAN:-无}）"
  echo "   4) WireGuard / WG-TCP 伪装   5) 落地服务       6) 骨干隧道 MTU（当前 ${N_MTU:-1380}）"
  local m; ask m "要修改哪一项" 1
  case $m in
    1) [ "$N_MODE" = local ] && { warn "本机节点无需切换"; return; }
       echo "   1) SSH 管理   2) 被控端接入（无需 SSH，支持经前置机中转，推荐）   3) 完全手动粘贴"
       local mm cur=1; [ "$N_MODE" = agent ] && cur=2; [ "$N_MODE" = manual ] && cur=3
       ask mm "管理方式" "$cur"
       case $mm in
         2) N_MODE=agent; server_ensure || return; [ -z "$N_AGENT_KEY" ] && N_AGENT_KEY=$(gen_key); ask_agent_relay ;;
         3) agent_revoke "$N_NAME"; N_MODE=manual; N_RELAY_VIA=""; N_RELAY_HOST=""; N_RELAY_PORT="" ;;
         *) agent_revoke "$N_NAME"; N_MODE=ssh; N_RELAY_VIA=""; N_RELAY_HOST=""; N_RELAY_PORT=""; ask_ssh ;;
       esac ;;
    2) ask_pub "$N_PUB"; [ -z "$N_PUB" ] && [ -z "$N_LAN" ] && [ "$N_WG" != 1 ] && { info "无公网/内网入口的机器需开启 WireGuard"; ask_wg; } ;;
    3) ask_lan "$N_LAN" ;;
    4) ask_wg ;;
    5) ask_exit ;;
    6) local a; ask a "MTU" "${N_MTU:-1380}"; [[ $a =~ ^[0-9]+$ ]] && [ "$a" -ge 1280 ] && [ "$a" -le 1500 ] && N_MTU=$a ;;
    *) return ;;
  esac
  node_save; mark_dirty
  local en=$N_NAME em=$N_MODE
  ok "已保存，请到「部署 / 同步」使改动生效"
  report_invalid
  if [ "$m" = 1 ] && [ "$em" = agent ]; then
    load_all; sync_relay_if_needed "$en"; agent_publish "$en"; show_join "$en"
  fi
}

node_delete() {
  load_all; title "删除节点"
  node_pick "选择要删除的节点" || return
  local n=$PICKED c ns used=()
  for c in "${CHAINS[@]}"; do [[ " ${CV[$c.C_NODES]} " == *" $n "* ]] && used+=("$c"); done
  if [ ${#used[@]} -gt 0 ]; then
    warn "以下链路经过 $n，将一并删除：${used[*]}"
  fi
  yesno "确认删除节点 $n？" n || return
  if [ "${NV[$n.N_MODE]}" != manual ] && yesno "同时清理该服务器上已部署的 WireGuard/转发/落地服务？" y; then
    case ${NV[$n.N_MODE]} in
      local) ( uninstall_local ) ;;
      agent) agent_publish "$n" uninstall && info "已下发卸载指令，$n 会在 30 秒内自动卸载" ;;
      *) agent_revoke "$n"; node_exec "$n" "$BIN _uninstall" </dev/null ;;
    esac
  else
    agent_revoke "$n"
  fi
  for c in "${used[@]}"; do rm -rf "$CTL/chains/$c.env" "$CTL/clients/$c"; done
  local o
  for o in "${NODES[@]}"; do
    [ "$o" = "$n" ] && continue
    if [ "${NV[$o.N_RELAY_VIA]}" = "$n" ] || [ "${NV[$o.N_SSH_JUMP]}" = "$n" ]; then
      node_load "$o"
      [ "$N_RELAY_VIA" = "$n" ] && { N_RELAY_VIA=""; N_RELAY_HOST=""; N_RELAY_PORT=""; warn "节点 $o 原先经 $n 中转接入，已改为直连控制端，请在编辑节点中重新设置"; }
      [ "$N_SSH_JUMP" = "$n" ] && { N_SSH_JUMP=""; warn "节点 $o 原先以 $n 为 SSH 跳板机，已清除跳板设置"; }
      node_save
    fi
  done
  rm -f "$CTL/nodes/$n.env" "$CTL/state/$n.hash" "$CTL/state/$n.ips" "$CTL/forwards/$n.list" "$CTL"/links/"$n"__*.psk "$CTL"/links/*__"$n".psk
  mark_dirty; ok "已删除节点 $n。其余节点请执行一次「同步全部」以清理残留规则"
}

node_ssh_menu() {
  load_all; title "配置 SSH 免密登录"
  node_pick "选择节点" || return
  [ "${NV[$PICKED.N_MODE]}" = ssh ] || { warn "该节点不是 SSH 管理模式"; return; }
  ssh_setup_key "$PICKED"
}

node_test_all() {
  load_all; title "测试节点连接"
  local n
  for n in "${NODES[@]}"; do
    case ${NV[$n.N_MODE]} in
      local) ok "$(pad "$n" 12) 本机" ;;
      manual) info "$(pad "$n" 12) 手动节点（无需 SSH）" ;;
      agent) case $(agent_status "$n" | head -1) in
               NEVER) warn "$(pad "$n" 12) 被控端尚未接入" ;;
               STALE*) err "$(pad "$n" 12) 被控端离线（停止上报）" ;;
               BADSIG) err "$(pad "$n" 12) 被控端密钥不匹配" ;;
               *) ok "$(pad "$n" 12) 被控端在线（30 秒内有上报）" ;;
             esac ;;
      ssh) if ssh_test "$n"; then ok "$(pad "$n" 12) SSH 正常 (${NV[$n.N_SSH_USER]}@${NV[$n.N_SSH_HOST]}:${NV[$n.N_SSH_PORT]})"
           else err "$(pad "$n" 12) SSH 失败 (${NV[$n.N_SSH_USER]}@${NV[$n.N_SSH_HOST]}:${NV[$n.N_SSH_PORT]})"; fi ;;
    esac
  done
}

menu_nodes() {
  while :; do
    load_all; cls; title "节点管理"; echo; print_nodes; echo
    echo "  1) 添加节点        2) 编辑节点（含切换管理方式）    3) 删除节点"
    echo "  4) 配置 SSH 免密   5) 测试全部连接                   6) 显示被控端接入命令"
    echo "  0) 返回"
    local m; ask m "请选择" 0
    case $m in
      1) node_add; pause ;; 2) node_edit; pause ;; 3) node_delete; pause ;;
      4) node_ssh_menu; pause ;; 5) node_test_all; pause ;;
      6) node_pick "选择节点" && { if [ "${NV[$PICKED.N_MODE]}" = agent ]; then server_ensure && { sync_relay_if_needed "$PICKED"; show_join "$PICKED"; }; else warn "该节点不是被控端模式，可在「编辑节点 → 管理方式」中切换"; fi; }; pause ;;
      *) return ;;
    esac
  done
}

# ============================================================
#  控制端：链路管理
# ============================================================
chain_add() {
  load_all; title "新建链路"
  [ ${#NODES[@]} -eq 0 ] && { warn "请先添加节点"; return 1; }
  print_nodes; echo
  echo "  ${DIM}按顺序输入链路经过的节点 ID，用空格分隔：第一个是入口（Surge 连接它），最后一个是落地。${RST}"
  echo "  ${DIM}例如 1 2 3 表示 Surge → 节点1 → 节点2 → 节点3 → 互联网；只输一个 ID 表示 Surge 直连该落地。${RST}"
  local path ids=() ns=() id n
  ask path "链路节点顺序"
  read -ra ids <<<"${path//[,>-]/ }"
  [ ${#ids[@]} -eq 0 ] && { err "未输入"; return 1; }
  for id in "${ids[@]}"; do
    n=$(node_by_id "$id"); [ -z "$n" ] && node_exists "$id" && n=$id
    [ -z "$n" ] && { err "无效的节点：$id"; return 1; }
    [[ " ${ns[*]} " == *" $n "* ]] && { err "同一节点不能出现两次"; return 1; }
    ns+=("$n")
  done
  local k=$(( ${#ns[@]} - 1 )) entry=${ns[0]} exit=${ns[$(( ${#ns[@]} - 1 ))]}
  [ -n "${NV[$entry.N_PUB]}" ] || { err "入口 $entry 没有公网入口，Surge 无法连接它。请换一个有公网 IP 的入口"; return 1; }
  # 落地服务
  local svc="" svcs=() slabs=()
  [ "${NV[$exit.N_EXIT_WG]}" = 1 ]    && { svcs+=(wg);    slabs+=("WireGuard（Surge 原生 UDP）"); }
  [ "${NV[$exit.N_EXIT_WGTCP]}" = 1 ] && { svcs+=(wgtcp); slabs+=("WireGuard-TCP 伪装落地（FakeTCP 纯 TCP 穿透，需 phantun_client）"); }
  [ "${NV[$exit.N_EXIT_SS]}" = 1 ]    && { svcs+=(ss);    slabs+=("Shadowsocks 2022（TCP+UDP）"); }
  [ "${NV[$exit.N_EXIT_SNELL]}" = 1 ] && { svcs+=(snell); slabs+=("Snell v${NV[$exit.N_SNELL_VER]:-5}（Surge 高性能协议）"); }
  if [ ${#svcs[@]} -eq 0 ]; then
    err "最后一个节点 $exit 未开启落地服务。请先在「节点管理 → 编辑节点 → 落地服务」开启"; return 1
  elif [ ${#svcs[@]} -eq 1 ]; then
    svc=${svcs[0]}
  else
    echo "  落地 $exit 提供多种服务："
    local si sm
    for ((si = 0; si < ${#svcs[@]}; si++)); do echo "   $((si + 1))) ${slabs[si]}"; done
    ask sm "该链路使用" 1
    if ! [[ $sm =~ ^[0-9]+$ ]] || [ "$sm" -lt 1 ] || [ "$sm" -gt ${#svcs[@]} ]; then sm=1; fi
    svc=${svcs[$((sm - 1))]}
  fi
  # 每一跳的传输方式（支持 WG-TCP 伪装 / WireGuard / 公网直转 / 内网IX直转）
  local hs=() j a b opts=() labs=() m
  for ((j = 0; j < k; j++)); do
    a=${ns[j]}; b=${ns[j+1]}; opts=(); labs=()
    if hop_ok "$a" "$b" wg-tcp; then
      opts+=(wg-tcp); labs+=("WireGuard-TCP 伪装隧道（FakeTCP，防运营商 UDP QoS/封锁，推荐跨境段）")
    fi
    if hop_ok "$a" "$b" wg; then
      opts+=(wg); labs+=("WireGuard 隧道（原生 UDP，加密 + 抗 NAT）")
    fi
    if hop_ok "$a" "$b" direct-lan; then
      opts+=(direct-lan); labs+=("iptables 内网/IX 直转 → ${NV[$b.N_LAN]}（零额外开销，适合前置机直连 IX 机）")
    fi
    if hop_ok "$a" "$b" direct; then
      opts+=(direct); labs+=("iptables 公网直转 → ${NV[$b.N_PUB]}（零额外开销，适合专线/同机房）")
    fi
    if [ ${#opts[@]} -eq 0 ]; then
      err "第 $((j + 1)) 跳 $a → $b 无法连通：$b 没有可达地址，且两端未同时启用 WireGuard（或两端都没有可达地址）"
      return 1
    elif [ ${#opts[@]} -eq 1 ]; then
      info "第 $((j + 1)) 跳 $a → $b：自动使用 $(hop_label "${opts[0]}")"
      hs+=("${opts[0]}")
    else
      echo "  第 $((j + 1)) 跳 ${BLD}$a → $b${RST}："
      local oi; for ((oi = 0; oi < ${#opts[@]}; oi++)); do echo "     $((oi + 1))) ${labs[oi]}"; done
      if hop_ok "$a" "$b" wg && ! hop_ok "$a" "$b" wg-tcp; then
        echo "     ${DIM}提示：在「节点管理 → 编辑节点 → WireGuard / WG-TCP 伪装」为 $a 和 $b 开启伪装后，此处可选 WG-TCP${RST}"
      fi
      ask m "选择" 1
      if ! [[ $m =~ ^[0-9]+$ ]] || [ "$m" -lt 1 ] || [ "$m" -gt ${#opts[@]} ]; then m=1; fi
      hs+=("${opts[$((m - 1))]}")
    fi
  done
  # 名称/端口
  kv_clear $CHAIN_KEYS
  local name; name=$(IFS=-; echo "${ns[*]}"); name=${name:0:24}
  local base=$name i=2; while chain_exists "$name"; do name="$base-$i"; i=$((i + 1)); done
  C_NAME=$name; C_NODES="${ns[*]}"; C_HOPS="${hs[*]}"; C_SVC=$svc
  if [ $k -gt 0 ]; then
    local pexcl=()
    for n in "${ns[@]}"; do pexcl+=("${NV[$n.N_SSH_PORT]:-22}")
      [ "${NV[$n.N_WG]}" = 1 ] && pexcl+=("${NV[$n.N_WG_PORT]}")
      [ "${NV[$n.N_WG]}" = 1 ] && [ "${NV[$n.N_WG_TCP]}" = 1 ] && pexcl+=("${NV[$n.N_WG_TCP_PORT]}")
      { [ "${NV[$n.N_EXIT_WG]}" = 1 ] || [ "${NV[$n.N_EXIT_WGTCP]}" = 1 ]; } && [ -n "${NV[$n.N_EXIT_WG_PORT]}" ] && pexcl+=("${NV[$n.N_EXIT_WG_PORT]}")
      [ "${NV[$n.N_EXIT_WGTCP]}" = 1 ] && pexcl+=("${NV[$n.N_EXIT_WGTCP_PORT]}")
      [ "${NV[$n.N_EXIT_SS]}" = 1 ] && pexcl+=("${NV[$n.N_SS_PORT]}")
      [ "${NV[$n.N_EXIT_SNELL]}" = 1 ] && pexcl+=("${NV[$n.N_SNELL_PORT]}"); done
    local dp; dp=$(free_port 30001)
    ask_port C_PORT "入口监听端口（客户端连接 $entry 的端口，中转机也使用此端口）" "$dp" "${pexcl[@]}"
  fi
  ask C_LABEL "节点显示名称（可中文/emoji）" "$name"
  C_LABEL=${C_LABEL//\'/}
  if [ "$svc" = wg ] || [ "$svc" = wgtcp ]; then C_DNS="1.1.1.1, 8.8.8.8"; C_MTU=1280; fi
  if [ "$svc" = snell ]; then C_SNELL_REUSE=true; C_SNELL_TFO=false; fi
  # 预览
  CV[$C_NAME.C_NODES]=$C_NODES; CV[$C_NAME.C_HOPS]=$C_HOPS; CV[$C_NAME.C_SVC]=$C_SVC; CV[$C_NAME.C_PORT]=$C_PORT; CV[$C_NAME.C_LABEL]=$C_LABEL
  echo; echo "  预览：$(chain_path_plain "$C_NAME")"
  echo "  落地服务：$(svc_label "$svc" "$exit")   客户端连接地址：${NV[$entry.N_PUB]}:$(chain_port "$C_NAME")"
  yesno "确认创建？" y || return 1
  chain_save
  local newc=$C_NAME
  CHAINS+=("$newc")
  [ "$svc" = wg ] && client_create "$newc" surge
  [ "$svc" = wgtcp ] && client_create "$newc" default
  mark_dirty; load_all
  ok "已创建链路 ${BLD}$newc${RST}"
}

chain_pick() { # -> PICKED
  PICKED=""
  [ ${#CHAINS[@]} -eq 0 ] && { warn "还没有链路"; return 1; }
  print_chains
  local a; ask a "$1（输入序号）"
  [[ $a =~ ^[0-9]+$ ]] && [ "$a" -ge 1 ] && [ "$a" -le ${#CHAINS[@]} ] && PICKED=${CHAINS[$((a - 1))]}
  [ -n "$PICKED" ] || { err "无效的序号"; return 1; }
}

chain_delete() {
  load_all; title "删除链路"
  chain_pick "选择要删除的链路" || return
  yesno "确认删除链路 $PICKED？" n || return
  rm -rf "$CTL/chains/$PICKED.env" "$CTL/clients/$PICKED"
  mark_dirty; ok "已删除，请执行「同步全部」使其在服务器上生效"
}

chain_edit() {
  load_all; title "修改链路参数"
  chain_pick "选择链路" || return
  chain_load "$PICKED"
  echo "   1) Surge 显示名称（当前 ${C_LABEL:-$C_NAME}）"
  echo "   2) 客户端连接地址（当前 $(chain_host "$PICKED")，可改为域名）"
  { [ "$C_SVC" = wg ] || [ "$C_SVC" = wgtcp ]; } && echo "   3) 客户端 DNS（当前 $C_DNS）     4) 客户端 MTU（当前 $C_MTU）"
  [ "$C_SVC" = snell ] && echo "   3) 连接复用 reuse（当前 ${C_SNELL_REUSE:-true}）   4) TCP Fast Open tfo（当前 ${C_SNELL_TFO:-false}）"
  local m a; ask m "修改哪一项" 1
  case $m in
    1) ask C_LABEL "显示名称" "${C_LABEL:-$C_NAME}"; C_LABEL=${C_LABEL//\'/} ;;
    2) ask a "连接地址（留空恢复为入口公网地址）" "$C_ENTRY_ADDR"; C_ENTRY_ADDR=$a ;;
    3) if [ "$C_SVC" = wg ] || [ "$C_SVC" = wgtcp ]; then ask C_DNS "DNS" "$C_DNS"
       elif [ "$C_SVC" = snell ]; then
         if yesno "开启连接复用 reuse？（推荐开启，提升性能）" "$([ "${C_SNELL_REUSE:-true}" = true ] && echo y || echo n)"; then C_SNELL_REUSE=true; else C_SNELL_REUSE=false; fi
       else return; fi ;;
    4) if [ "$C_SVC" = wg ] || [ "$C_SVC" = wgtcp ]; then ask a "MTU" "$C_MTU"; [[ $a =~ ^[0-9]+$ ]] && C_MTU=$a
       elif [ "$C_SVC" = snell ]; then
         if yesno "开启 TCP Fast Open（tfo）？（部分国内线路可能丢弃 TFO 包）" "$([ "${C_SNELL_TFO:-false}" = true ] && echo y || echo n)"; then C_SNELL_TFO=true; else C_SNELL_TFO=false; fi
       else return; fi ;;
    *) return ;;
  esac
  chain_save; load_all; write_outputs
  ok "已保存并更新导出文件（仅影响客户端配置，无需重新部署）"
}

chain_client_add() {
  load_all; title "为链路添加 WireGuard / WG-TCP 客户端"
  echo "  ${DIM}同一份 WireGuard 配置不能在多台设备同时使用，iPhone、Mac、路由器请各建一个客户端。${RST}"
  chain_pick "选择链路" || return
  if [ "${CV[$PICKED.C_SVC]}" != wg ] && [ "${CV[$PICKED.C_SVC]}" != wgtcp ]; then
    warn "$(svc_label "${CV[$PICKED.C_SVC]}") 链路无需单独客户端，多设备可共用同一配置"; return
  fi
  echo "  现有客户端：$(client_list "$PICKED" | tr '\n' ' ')"
  local k; ask k "新客户端名称（如 iphone、mac、openwrt）"
  valid_name "$k" || { err "名称无效"; return; }
  [ -f "$CTL/clients/$PICKED/$k.env" ] && { err "已存在"; return; }
  client_create "$PICKED" "$k" && { mark_dirty; ok "已添加客户端 $k，需同步落地机后生效"; }
}

chain_client_del() {
  load_all; title "删除 WireGuard / WG-TCP 客户端"
  chain_pick "选择链路" || return
  if [ "${CV[$PICKED.C_SVC]}" != wg ] && [ "${CV[$PICKED.C_SVC]}" != wgtcp ]; then
    warn "$(svc_label "${CV[$PICKED.C_SVC]}") 链路没有独立客户端"; return
  fi
  local list; list=$(client_list "$PICKED" | tr '\n' ' ')
  echo "  现有客户端：$list"
  local k; ask k "要删除的客户端名称"
  [ -f "$CTL/clients/$PICKED/$k.env" ] || { err "不存在"; return; }
  [ "$(client_list "$PICKED" | wc -l)" -le 1 ] && { err "至少保留一个客户端"; return; }
  rm -f "$CTL/clients/$PICKED/$k.env"; mark_dirty; ok "已删除，需同步落地机后生效"
}

menu_chains() {
  while :; do
    load_all; cls; title "链路管理"; echo; print_chains; echo
    echo "  1) 新建链路      2) 删除链路      3) 修改名称/地址/参数"
    echo "  4) 添加客户端    5) 删除客户端    0) 返回"
    local m; ask m "请选择" 0
    case $m in
      1) chain_add && yesno "现在就部署到服务器？" y && deploy_all; pause ;;
      2) chain_delete; pause ;; 3) chain_edit; pause ;;
      4) chain_client_add; pause ;; 5) chain_client_del; pause ;;
      *) return ;;
    esac
  done
}

# ============================================================
#  控制端：普通端口转发
# ============================================================
fwd_add() {
  load_all; title "添加普通端口转发"
  echo "  ${DIM}在某台节点上把 本机端口 转发到 任意目标IP/域名:端口（经典 iptables 中转，支持 DDNS）${RST}"
  node_pick "在哪台节点上监听" || return
  local n=$PICKED proto lp th tp name m
  echo "   1) TCP+UDP   2) 仅 TCP   3) 仅 UDP"; ask m "协议" 1
  case $m in 2) proto=tcp ;; 3) proto=udp ;; *) proto=both ;; esac
  local excl=("${NV[$n.N_SSH_PORT]:-22}")
  [ "${NV[$n.N_WG]}" = 1 ] && excl+=("${NV[$n.N_WG_PORT]}")
  [ "${NV[$n.N_WG]}" = 1 ] && [ "${NV[$n.N_WG_TCP]}" = 1 ] && excl+=("${NV[$n.N_WG_TCP_PORT]}")
  { [ "${NV[$n.N_EXIT_WG]}" = 1 ] || [ "${NV[$n.N_EXIT_WGTCP]}" = 1 ]; } && [ -n "${NV[$n.N_EXIT_WG_PORT]}" ] && excl+=("${NV[$n.N_EXIT_WG_PORT]}")
  [ "${NV[$n.N_EXIT_WGTCP]}" = 1 ] && excl+=("${NV[$n.N_EXIT_WGTCP_PORT]}")
  [ "${NV[$n.N_EXIT_SS]}" = 1 ] && excl+=("${NV[$n.N_SS_PORT]}")
  [ "${NV[$n.N_EXIT_SNELL]}" = 1 ] && excl+=("${NV[$n.N_SNELL_PORT]}")
  ask_port lp "本机监听端口" "$(free_port 40001)" "${excl[@]}"
  ask th "目标地址（IPv4 或域名）"
  [ -z "$th" ] || [[ $th == *:* ]] && { err "目标地址无效（不支持 IPv6）"; return; }
  ask tp "目标端口" "$lp"; valid_port "$tp" || { err "端口无效"; return; }
  name="f$lp"
  mkdir -p "$CTL/forwards"; echo "$proto $lp $th $tp $name" >> "$CTL/forwards/$n.list"
  mark_dirty; ok "已添加 $n:$lp → $th:$tp"
  yesno "现在同步到 $n？" y && { load_all; deploy_node "$n"; }
}

fwd_delete() {
  load_all; title "删除普通端口转发"
  local rows=() n f proto lp th tp name i=1
  for n in "${NODES[@]}"; do
    f="$CTL/forwards/$n.list"; [ -s "$f" ] || continue
    while read -r proto lp th tp name; do
      [ -z "$proto" ] && continue
      rows+=("$n $lp"); printf '  %s) %s :%s → %s:%s (%s)\n' "$i" "$n" "$lp" "$th" "$tp" "$proto"; i=$((i + 1))
    done < "$f"
  done
  [ ${#rows[@]} -eq 0 ] && { warn "没有普通转发"; return; }
  local a; ask a "删除哪一条（序号）"
  [[ $a =~ ^[0-9]+$ ]] && [ "$a" -ge 1 ] && [ "$a" -le ${#rows[@]} ] || { err "无效"; return; }
  read -r n lp <<<"${rows[$((a - 1))]}"
  awk -v p="$lp" '$2!=p' "$CTL/forwards/$n.list" > "$CTL/forwards/$n.list.tmp" && mv -f "$CTL/forwards/$n.list.tmp" "$CTL/forwards/$n.list"
  mark_dirty; ok "已删除"
  yesno "现在同步到 $n？" y && { load_all; deploy_node "$n"; }
}

menu_forwards() {
  while :; do
    load_all; cls; title "普通端口转发"; echo; print_forwards; echo
    echo "  1) 添加转发   2) 删除转发   0) 返回"
    local m; ask m "请选择" 0
    case $m in 1) fwd_add; pause ;; 2) fwd_delete; pause ;; *) return ;; esac
  done
}

# ============================================================
#  控制端：部署 / Surge 菜单
# ============================================================
mark_dirty() { mkdir -p "$CTL/state"; touch "$CTL/state/dirty"; }

menu_deploy() {
  while :; do
    load_all; cls; title "部署 / 同步到服务器"; echo
    local n st ack line t rc h
    for n in "${NODES[@]}"; do
      st=$(node_sync_state "$n")
      case $st in
        synced)  st="${GRN}● 已同步${RST}" ;;
        pending) st="${YLW}● 有改动待同步${RST}" ;;
        *)       st="${RED}● 从未部署${RST}" ;;
      esac
      ack=""
      if [ "${NV[$n.N_MODE]}" = agent ]; then
        line=$(agent_status "$n"); read -r _ t rc h <<<"$(awk '$1=="AGENT"' <<<"$line")"
        case $(head -1 <<<"$line") in
          NEVER) ack="${RED}被控端未接入${RST}" ;;
          STALE*) ack="${RED}被控端离线${RST}" ;;
          *) if [ "$h" = "$(cat "$CTL/state/$n.hash" 2>/dev/null)" ]; then
               [ "$rc" = 0 ] && ack="${GRN}节点已应用${RST}" || ack="${RED}节点应用失败${RST}"
             else ack="${YLW}等待节点拉取${RST}"; fi ;;
        esac
      elif [ "${NV[$n.N_MODE]}" = manual ] && [ "$(node_sync_state "$n")" = synced ]; then
        ack="${DIM}已导出命令（请确认已在该机执行）${RST}"
      fi
      printf '  %s%s%s%s %s\n' "$(pad "${NV[$n.N_ID]}" 4)" "$(pad "$n" 12)" "$(pad "$(mode_label "${NV[$n.N_MODE]}")" 8)" "$(pad "$st" 16)" "$ack"
    done
    [ ${#NODES[@]} -eq 0 ] && echo "  ${DIM}（暂无节点）${RST}"
    echo
    echo "  1) 一键同步全部节点（推荐）"
    echo "  2) 只同步某一台节点"
    echo "  3) 显示某节点的接入/部署命令（被控端 / 手动节点）"
    echo "  4) 查看云防火墙放行清单"
    echo "  0) 返回"
    local m; ask m "请选择" 1
    case $m in
      1) if deploy_all; then echo; ok "全部完成！建议执行「链路实测」验证"; fi; pause ;;
      2) node_pick "选择节点" && deploy_node "$PICKED"; write_outputs; pause ;;
      3) node_pick "选择节点" && {
           case ${NV[$PICKED.N_MODE]} in
             agent) server_ensure && { sync_relay_if_needed "$PICKED"; show_join "$PICKED"; } ;;
             manual) local tmp; tmp=$(mktemp -d); compile_node "$PICKED" "$tmp/b"; show_manual "$PICKED" "$tmp/b"
                     mkdir -p "$CTL/state"; bundle_hash "$tmp/b" > "$CTL/state/$PICKED.hash"; rm -rf "$tmp" ;;
             *) info "$PICKED 由控制端直接部署，无需命令" ;;
           esac; }
         pause ;;
      4) show_fw_checklist; pause ;;
      *) return ;;
    esac
  done
}

show_all_uris_view() { # 交互展示全部链路的 wireguard:// · ss:// · Snell 节点导入行
  write_outputs
  local c k exit idx=0 skipped=() wgtcp_c=()
  for c in "${CHAINS[@]}"; do
    if [ -n "${CHAIN_ERR[$c]}" ]; then skipped+=("$c"); continue; fi
    exit=$(last_of "${CV[$c.C_NODES]}")
    if [ "${CV[$c.C_SVC]}" = wgtcp ]; then
      wgtcp_c+=("$(proxy_name "$c")")
    elif [ "${CV[$c.C_SVC]}" = wg ]; then
      for k in $(client_list "$c"); do
        idx=$((idx + 1))
        printf '  %s %s  %s[WireGuard · 客户端 %s]%s\n' "${DIM}$idx.${RST}" "${BLD}$(proxy_name "$c" "$k")${RST}" "$MAG" "$k" "$RST"
      done
    else
      idx=$((idx + 1))
      printf '  %s %s  %s[%s]%s\n' "${DIM}$idx.${RST}" "${BLD}$(proxy_name "$c")${RST}" "$MAG" "$(svc_label "${CV[$c.C_SVC]}" "$exit")" "$RST"
    fi
  done
  [ ${#skipped[@]} -gt 0 ] && warn "已跳过无效链路：${skipped[*]}"
  [ ${#wgtcp_c[@]} -gt 0 ] && info "WG-TCP (FakeTCP) 落地链路（${wgtcp_c[*]}）需搭配本地 phantun_client 使用，请用选项 2 或 5 导出 .conf 与启动命令"
  if [ $idx -eq 0 ]; then [ ${#wgtcp_c[@]} -eq 0 ] && warn "还没有有效链路"; return 0; fi
  echo; hr
  cat "$CTL/output/uris.txt"
  hr
  ok "共 $idx 条节点导入行，已保存到 $CTL/output/uris.txt"
  info "可直接复制整块导入 Surge / Sub-Store / Shadowrocket / Loon 等（Snell 为原生单行格式；命令行：wgr uri）"
}

show_chain_uri_qr() { # 指定链路的分享链接 / 节点行 + 二维码
  chain_pick "选择链路" || return
  if [ -n "${CHAIN_ERR[$PICKED]}" ]; then err "链路 $PICKED 无效：${CHAIN_ERR[$PICKED]}"; return 1; fi
  local u exit; exit=$(last_of "${CV[$PICKED.C_NODES]}")
  case ${CV[$PICKED.C_SVC]} in
    wg)
      local ks=() k sel=()
      while IFS= read -r k; do [ -n "$k" ] && ks+=("$k"); done < <(client_list "$PICKED")
      if [ ${#ks[@]} -eq 0 ]; then warn "该链路还没有 WireGuard 客户端"; return 1; fi
      if [ ${#ks[@]} -gt 1 ]; then
        local i=1 a
        echo; echo "  现有客户端："
        for k in "${ks[@]}"; do printf '   %s) %s (%s)\n' "$i" "$k" "$(proxy_name "$PICKED" "$k")"; i=$((i + 1)); done
        ask a "选择客户端（输入序号，直接回车显示全部）" "全部"
        case $a in
          ""|全部|all|0) sel=("${ks[@]}") ;;
          *) if [[ $a =~ ^[0-9]+$ ]] && [ "$a" -ge 1 ] && [ "$a" -le ${#ks[@]} ]; then
               sel=("${ks[$((a - 1))]}")
             else
               err "无效的序号"; return 1
             fi ;;
        esac
      else
        sel=("${ks[@]}")
      fi
      for k in "${sel[@]}"; do
        u=$(wg_uri "$PICKED" "$k")
        echo; echo "${BLD}# $(proxy_name "$PICKED" "$k")${RST} ${DIM}(WireGuard · 客户端 $k)${RST}"
        printf '%s\n' "$u"
        echo
        print_qr "$u"
      done ;;
    wgtcp)
      write_outputs
      local k conf
      for k in $(client_list "$PICKED"); do
        conf=$(client_wgconf "$PICKED" "$k")
        echo; echo "${BLD}# $(proxy_name "$PICKED" "$k")${RST} ${DIM}(WG-TCP FakeTCP · 客户端 $k · 配置文件 $CTL/output/$PICKED-$k.conf)${RST}"
        printf '%s\n' "$conf"
        echo; echo "${BLD}# phantun_client 配套接入命令${RST} ${DIM}($CTL/output/$PICKED-$k-wgtcp.txt)${RST}"
        client_wgtcp_guide "$PICKED" "$k"
      done ;;
    ss)
      u=$(ss_uri "$PICKED")
      echo; echo "${BLD}# $(proxy_name "$PICKED")${RST} ${DIM}(SS2022)${RST}"
      printf '%s\n' "$u"
      echo
      print_qr "$u" ;;
    snell)
      u=$(snell_surge_line "$PICKED")
      echo; echo "${BLD}# $(proxy_name "$PICKED")${RST} ${DIM}($(svc_label snell "$exit") · Surge / Sub-Store 单行格式)${RST}"
      printf '%s\n' "$u"
      echo
      info "Snell 无通用 URI 协议，可直接粘贴上方整行到 Surge [Proxy] 或 Sub-Store 导入"
      echo
      print_qr "$u" ;;
  esac
}

menu_surge() {
  while :; do
    load_all; cls; title "Surge 配置 / 客户端导出"; echo; print_chains; echo
    echo "  1) 分享链接 / 节点行（全部链路：wireguard:// · ss:// · Snell，可直接导入 / 转换）"
    echo "  2) 分享链接 + 二维码（指定链路：wireguard:// / ss:// / Snell / WG-TCP）"
    echo "  3) Surge 节点片段（[Proxy] + [WireGuard ...]，粘贴到现有配置）"
    echo "  4) 完整 Surge 配置文件（新建配置直接导入）"
    echo "  5) 标准 WireGuard / WG-TCP 客户端配置（.conf + phantun_client 接入指南）"
    echo "  6) Base64 订阅内容（全部节点行 Base64，供 Sub-Store 等导入）"
    echo "  0) 返回"
    local m; ask m "请选择" 1
    case $m in
      1) echo; show_all_uris_view; pause ;;
      2) show_chain_uri_qr; pause ;;
      3) write_outputs
         if [ ${#CHAINS[@]} -eq 0 ]; then warn "还没有链路"
         elif [ ${#CHAINS[@]} -eq 1 ]; then
           if [ -n "${CHAIN_ERR[${CHAINS[0]}]}" ]; then err "链路 ${CHAINS[0]} 无效：${CHAIN_ERR[${CHAINS[0]}]}"
           else echo; surge_snippet "${CHAINS[0]}"; hr; ok "已保存到 $CTL/output/surge-nodes.conf"; fi
         else
           echo; print_chains; echo
           local a; ask a "选择链路（输入序号，直接回车显示全部）" "全部"
           case $a in
             ""|全部|all|0)
               if [ -s "$CTL/output/uris.txt" ]; then echo; surge_snippets_all; hr; ok "已保存到 $CTL/output/surge-nodes.conf"
               else warn "还没有可直接导入 Surge 的有效链路（WG-TCP 落地请使用选项 5）"; fi ;;
             *)
               if [[ $a =~ ^[0-9]+$ ]] && [ "$a" -ge 1 ] && [ "$a" -le ${#CHAINS[@]} ]; then
                 local pc=${CHAINS[$((a - 1))]}
                 if [ -n "${CHAIN_ERR[$pc]}" ]; then err "链路 $pc 无效：${CHAIN_ERR[$pc]}"
                 else echo; surge_snippet "$pc"; hr; fi
               else
                 err "无效的序号"
               fi ;;
           esac
         fi
         pause ;;
      4) write_outputs; cls; cat "$CTL/output/surge.conf"; hr
         ok "已保存到 $CTL/output/surge.conf"
         info "导入方法：复制上方内容 → Surge「配置」→「新建空配置」/ 编辑文本 → 粘贴保存；或使用选项 1/3 导入到现有配置"
         pause ;;
      5) chain_pick "选择链路" && {
           if [ -n "${CHAIN_ERR[$PICKED]}" ]; then err "链路 $PICKED 无效：${CHAIN_ERR[$PICKED]}"
           elif [ "${CV[$PICKED.C_SVC]}" != wg ] && [ "${CV[$PICKED.C_SVC]}" != wgtcp ]; then
             warn "该链路是 $(svc_label "${CV[$PICKED.C_SVC]}" "$(last_of "${CV[$PICKED.C_NODES]}")")，请使用选项 1/2/3 导出"
           else
             write_outputs
             local k conf
             for k in $(client_list "$PICKED"); do
               conf=$(client_wgconf "$PICKED" "$k")
               echo; echo "${BLD}# 客户端 $k${RST} ${DIM}($CTL/output/$PICKED-$k.conf)${RST}"
               printf '%s\n' "$conf"
               echo
               if [ "${CV[$PICKED.C_SVC]}" = wgtcp ]; then
                 echo "${BLD}# phantun_client 配套命令${RST} ${DIM}($CTL/output/$PICKED-$k-wgtcp.txt)${RST}"
                 client_wgtcp_guide "$PICKED" "$k"
               else
                 print_qr "$conf"
               fi
             done
           fi; }
         pause ;;
      6) write_outputs
         if [ -s "$CTL/output/sub.txt" ]; then
           echo; hr; cat "$CTL/output/sub.txt"; hr
           ok "已保存到 $CTL/output/sub.txt（命令行：wgr uri --b64）"
         else
           warn "还没有有效链路"
         fi
         pause ;;
      *) return ;;
    esac
  done
}

# ============================================================
#  控制端：实时状态面板
# ============================================================
declare -A S PREV
collect_status() { # collect_status 目录
  local d=$1 n
  for n in "${NODES[@]}"; do
    case ${NV[$n.N_MODE]} in
      local)  ( status_local > "$d/$n" 2>/dev/null ) & ;;
      ssh)    ( rsh "$n" "$BIN _status" </dev/null > "$d/$n" 2>/dev/null ) & ;;
      agent)  agent_status "$n" > "$d/$n" 2>/dev/null ;;
      *)      echo "MANUAL" > "$d/$n" ;;
    esac
  done
  wait
}
parse_status() {
  local d=$1 n t a b c e f g
  S=()
  for n in "${NODES[@]}"; do
    [ -s "$d/$n" ] || continue
    while read -r t a b c e f g; do
      case $t in
        OK)     S[$n.ok]=1; S[$n.host]=$a; S[$n.ver]=$b ;;
        MANUAL) S[$n.manual]=1 ;;
        SYS)    S[$n.up]=$a; S[$n.load]=$b; S[$n.mem]=$c ;;
        NOW)    S[$n.now]=$a ;;
        IF)     S[$n.if.$a]=$b ;;
        SVC)    S[$n.svc.$a]=$b ;;
        PT)     S[$n.pt.$a]=$b ;;
        RULES)  S[$n.rules]=$a ;;
        PEER)   S[$n.peer.$a.$b]="$c $e $f $g" ;;
        FWD)    S[$n.fwd.$a]="$b $c" ;;
        PING)   S[$n.ping.$a]=$b ;;
        FWDON)  S[$n.fwdon]=$a ;;
        BBR)    S[$n.bbr.cca]=$a; S[$n.bbr.qdisc]=$b; S[$n.bbr.prof]=$c; S[$n.bbr.ver]=$e; S[$n.bbr.kern]=$f; S[$n.bbr.hw]=$g ;;
        AGENT)  S[$n.agent]="$a $b $c" ;;
        STALE)  S[$n.stale]=$a ;;
        NEVER)  S[$n.never]=1 ;;
        BADSIG) S[$n.badsig]=1 ;;
        IPS)    S[$n.ips]="$a $b $c $e $f $g"; S[$n.ips]=${S[$n.ips]%%+([[:space:]])}
                mkdir -p "$CTL/state"; echo "${S[$n.ips]}" > "$CTL/state/$n.ips" ;;
        LOG)    S[$n.log]+="$a $b $c $e $f $g"$'\n' ;;
      esac
    done < "$d/$n"
  done
}

lat_str() { # lat_str 毫秒|-1|空
  case ${1:-} in
    "") echo "${DIM}?${RST}" ;;
    -1) echo "${YLW}ICMP不通${RST}" ;;
    *) if [ "$1" -lt 80 ]; then echo "${GRN}${1}ms${RST}"; elif [ "$1" -lt 200 ]; then echo "${YLW}${1}ms${RST}"; else echo "${RED}${1}ms${RST}"; fi ;;
  esac
}
hs_state() { # hs_state 握手时间戳 当前时间 -> good|stale|dead
  local t=${1:-0} now=$2
  [ "$t" -le 0 ] 2>/dev/null && { echo dead; return; }
  if [ $((now - t)) -le 180 ]; then echo good; elif [ $((now - t)) -le 600 ]; then echo stale; else echo dead; fi
}
declare -A RES
res_cached() { [ -n "${RES[$1]}" ] || RES[$1]=$(resolve4 "$1"); echo "${RES[$1]}"; }

speed_of() { # speed_of 键 上行 下行 -> 设置 _SPEED（不能在子 shell 中调用）
  local key=$1 up=$2 dn=$3 now; now=$(date +%s)
  local prev=${PREV[$key]:-}
  PREV[$key]="$up $dn $now"
  [ -z "$prev" ] && { _SPEED="${DIM}采样中…${RST}"; return; }
  local pu pd pt; read -r pu pd pt <<<"$prev"
  local dt=$((now - pt)); [ $dt -le 0 ] && dt=1
  local su=$(( (up - pu) / dt )) sd=$(( (dn - pd) / dt ))
  [ $su -lt 0 ] && su=0; [ $sd -lt 0 ] && sd=0
  _SPEED="${GRN}↑ $(human_rate $su)${RST}  ${CYN}↓ $(human_rate $sd)${RST}"
}

render_dashboard() {
  local now; now=$(date +%s)
  printf '%s\n' "${BLD}${BLU}╔══════════════════ WireGuard-Relay 状态面板 ══════════════════╗${RST}"
  printf '  %s   节点 %s · 链路 %s\n' "$(date '+%F %T')" "${#NODES[@]}" "${#CHAINS[@]}"

  # ---- 节点 ----
  echo; echo "${BLD}▌节点${RST}"
  printf '  %s%s%s%s%s%s%s\n' "$DIM" "$(pad 名称 12)" "$(pad 状态 10)" "$(pad 负载 7)" "$(pad 内存 6)" "$(pad 运行 10)" "组件$RST"
  local n st comp nnow
  for n in "${NODES[@]}"; do
    if [ -n "${S[$n.ok]}" ]; then
      st="${GRN}● 在线${RST}"
      comp=""
      [ -n "${S[$n.if.wgr0]}" ] && { [ "${S[$n.if.wgr0]}" = up ] && comp+="${GRN}骨干WG✓${RST} " || comp+="${RED}骨干WG✗${RST} "; }
      [ -n "${S[$n.svc.pt]}" ] && { [ "${S[$n.svc.pt]}" = up ] && comp+="${MAG}WG-TCP✓${RST} " || comp+="${RED}WG-TCP✗${RST} "; }
      [ -n "${S[$n.if.wgc0]}" ] && { [ "${S[$n.if.wgc0]}" = up ] && comp+="${GRN}落地WG✓${RST} " || comp+="${RED}落地WG✗${RST} "; }
      [ -n "${S[$n.svc.ss]}" ] && { [ "${S[$n.svc.ss]}" = up ] && comp+="${GRN}SS✓${RST} " || comp+="${RED}SS✗${RST} "; }
      [ -n "${S[$n.svc.snell]}" ] && { [ "${S[$n.svc.snell]}" = up ] && comp+="${GRN}Snell✓${RST} " || comp+="${RED}Snell✗${RST} "; }
      [ "${S[$n.rules]}" = ok ] && comp+="${GRN}转发✓${RST} "
      [ "${S[$n.rules]}" = missing ] && comp+="${RED}转发规则丢失${RST} "
      [ "${S[$n.ver]}" != "$VERSION" ] && comp+="${YLW}(脚本 v${S[$n.ver]}，建议同步)${RST}"
      printf '  %s%s%s%s%s%s\n' "$(pad "$n" 12)" "$(pad "$st" 10)" "$(pad "${S[$n.load]}" 7)" "$(pad "${S[$n.mem]}%" 6)" \
        "$(pad "$(fmt_uptime "${S[$n.up]}")" 10)" "${comp:-${DIM}未部署${RST}}"
    elif [ -n "${S[$n.manual]}" ]; then
      printf '  %s%s%s\n' "$(pad "$n" 12)" "$(pad "${YLW}● 手动${RST}" 10)" "${DIM}手动节点无法远程采集（可改为「被控端接入」模式）${RST}"
    elif [ "${NV[$n.N_MODE]}" = agent ]; then
      local why="被控端尚未接入（请在该机执行接入命令）"
      [ -n "${S[$n.stale]}" ] && why="被控端 $(fmt_ago $(( $(date +%s) - ${S[$n.stale]} ))) 停止上报（离线或无法访问控制端）"
      [ -n "${S[$n.badsig]}" ] && why="上报数据校验失败（接入密钥不匹配，请重新接入）"
      printf '  %s%s%s\n' "$(pad "$n" 12)" "$(pad "${RED}● 离线${RST}" 10)" "${DIM}$why${RST}"
    else
      printf '  %s%s%s\n' "$(pad "$n" 12)" "$(pad "${RED}● 离线${RST}" 10)" "${DIM}SSH 无法连接或未部署${RST}"
    fi
  done

  # ---- 骨干隧道 ----
  local c ns hs j a b k pairs=() p seen=" "
  declare -A _pair_tcp=()
  for c in "${CHAINS[@]}"; do
    [ -n "${CHAIN_ERR[$c]}" ] && continue
    read -ra ns <<<"${CV[$c.C_NODES]}"; read -ra hs <<<"${CV[$c.C_HOPS]}"
    for ((j = 0; j < ${#hs[@]}; j++)); do
      [ "${hs[j]}" = wg ] || [ "${hs[j]}" = wg-tcp ] || continue
      if [ "${hs[j]}" = wg-tcp ]; then
        _pair_tcp["${ns[j]}~${ns[j+1]}"]=1; _pair_tcp["${ns[j+1]}~${ns[j]}"]=1
      fi
      p="${ns[j]} ${ns[j+1]}"
      [[ $seen == *" ${ns[j]}~${ns[j+1]} "* || $seen == *" ${ns[j+1]}~${ns[j]} "* ]] && continue
      seen+="${ns[j]}~${ns[j+1]} "; pairs+=("$p")
    done
  done
  if [ ${#pairs[@]} -gt 0 ]; then
    echo; echo "${BLD}▌WireGuard 骨干隧道${RST}"
    local obs other info hsv rx tx ep stt lat plbl
    for p in "${pairs[@]}"; do
      read -r a b <<<"$p"
      plbl="$a ⇄ $b"
      [ -n "${_pair_tcp["$a~$b"]:-}" ] && plbl+=" ${MAG}[TCP]${RST}"
      obs=""; other=""
      if [ -n "${S[$a.ok]}" ]; then obs=$a; other=$b; elif [ -n "${S[$b.ok]}" ]; then obs=$b; other=$a; fi
      lat=${S[$a.ping.$(bb_ip "$b")]:-${S[$b.ping.$(bb_ip "$a")]}}
      if [ -z "$obs" ]; then
        printf '  %s %s\n' "$(pad "$plbl" 26)" "${DIM}两端都无法采集${RST}"; continue
      fi
      info=${S[$obs.peer.wgr0.${NV[$other.N_WG_PUB]}]:-}
      read -r hsv rx tx ep <<<"$info"
      nnow=${S[$obs.now]:-$now}
      stt=$(hs_state "${hsv:-0}" "$nnow")
      case $stt in
        good)  stt="${GRN}✓ 已连接${RST}" ;;
        stale) stt="${YLW}● 空闲${RST}" ;;
        *)     stt="${RED}✗ 未握手${RST}" ;;
      esac
      printf '  %s%s %s  ↑ %s  ↓ %s  延迟 %s\n' "$(pad "$plbl" 26)" "$(pad "$stt" 11)" \
        "$(pad "握手 $(fmt_ago "${hsv:-0}" "$nnow")" 14)" "$(pad "$(human "${tx:-0}")" 11)" "$(pad "$(human "${rx:-0}")" 11)" "$(lat_str "$lat")"
    done
  fi

  # ---- 链路 ----
  echo; echo "${BLD}▌链路${RST}"
  [ ${#CHAINS[@]} -eq 0 ] && echo "  ${DIM}（暂无链路）${RST}"
  local entry exit seg tgt up dn hsv2 cl
  for c in "${CHAINS[@]}"; do
    read -ra ns <<<"${CV[$c.C_NODES]}"; read -ra hs <<<"${CV[$c.C_HOPS]}"
    k=$(( ${#ns[@]} - 1 )); entry=${ns[0]}; exit=${ns[k]}
    printf '  %s  %s[%s]%s  %s%s:%s%s\n' "${BLD}$(proxy_name "$c")${RST}" "$MAG" "$(svc_label "${CV[$c.C_SVC]}" "$exit")" "$RST" "$DIM" "$(chain_host "$c")" "$(chain_port "$c")" "$RST"
    if [ -n "${CHAIN_ERR[$c]}" ]; then echo "     ${RED}⚠ 链路无效：${CHAIN_ERR[$c]}${RST}"; continue; fi
    local cli_tag="Surge"; [ "${CV[$c.C_SVC]}" = wgtcp ] && cli_tag="WG-TCP客户端"
    local line="     ${DIM}${cli_tag}${RST} ─► ${BLD}$entry${RST}"
    for ((j = 0; j < k; j++)); do
      a=${ns[j]}; b=${ns[j+1]}
      if [ "${hs[j]}" = wg ]; then
        tgt=$(bb_ip "$b")
        read -r hsv2 _ <<<"${S[$a.peer.wgr0.${NV[$b.N_WG_PUB]}]:-${S[$b.peer.wgr0.${NV[$a.N_WG_PUB]}]:-0}}"
        if [ "$(hs_state "${hsv2:-0}" "$now")" = dead ]; then seg="${RED}══WG ✗══►${RST}"
        else seg="${GRN}══WG${RST} $(lat_str "${S[$a.ping.$tgt]}") ${GRN}══►${RST}"; fi
      elif [ "${hs[j]}" = wg-tcp ]; then
        tgt=$(bb_ip "$b")
        read -r hsv2 _ <<<"${S[$a.peer.wgr0.${NV[$b.N_WG_PUB]}]:-${S[$b.peer.wgr0.${NV[$a.N_WG_PUB]}]:-0}}"
        if [ "$(hs_state "${hsv2:-0}" "$now")" = dead ]; then seg="${RED}══WG·TCP ✗══►${RST}"
        else seg="${MAG}══WG·TCP${RST} $(lat_str "${S[$a.ping.$tgt]}") ${MAG}══►${RST}"; fi
      elif [ "${hs[j]}" = direct-lan ]; then
        tgt=$(res_cached "${NV[$b.N_LAN]}")
        seg="${YLW}──IX直转${RST} $(lat_str "${S[$a.ping.$tgt]}") ${YLW}──►${RST}"
      else
        tgt=$(res_cached "${NV[$b.N_PUB]}")
        seg="${CYN}──直转${RST} $(lat_str "${S[$a.ping.$tgt]}") ${CYN}──►${RST}"
      fi
      line+=" $seg ${BLD}$b${RST}"
    done
    echo "$line ⇒ 🌐"
    # 流量
    up=""; dn=""
    if [ $k -gt 0 ] && [ -n "${S[$entry.fwd.chain:$c]}" ]; then
      read -r up dn <<<"${S[$entry.fwd.chain:$c]}"
    elif { [ "${CV[$c.C_SVC]}" = wg ] || [ "${CV[$c.C_SVC]}" = wgtcp ]; } && [ -n "${S[$exit.ok]}" ]; then
      up=0; dn=0
      for cl in $(client_list "$c"); do
        client_load "$c" "$cl"; read -r _ rx tx _ <<<"${S[$exit.peer.wgc0.$K_PUB]:-0 0 0 -}"
        up=$((up + ${rx:-0})); dn=$((dn + ${tx:-0}))
      done
    fi
    if [ -n "$up" ]; then
      speed_of "chain:$c" "$up" "$dn"
      printf '     累计 %s  %s    实时 %s\n' "${GRN}↑ $(human "$up")${RST}" "${CYN}↓ $(human "$dn")${RST}" "$_SPEED"
    elif [ $k -eq 0 ] && [ -n "${S[$exit.ok]}" ]; then
      echo "     ${DIM}流量：单机直连落地（不经中转转发计数）${RST}"
    else
      echo "     ${DIM}流量：入口节点 $entry 未采集到数据${RST}"
    fi
    # 客户端 / 落地服务
    case ${CV[$c.C_SVC]} in
      wg|wgtcp)
        local cls_s=""
        for cl in $(client_list "$c"); do
          client_load "$c" "$cl"
          if [ -n "${S[$exit.ok]}" ]; then
            read -r hsv2 rx tx ep <<<"${S[$exit.peer.wgc0.$K_PUB]:-0 0 0 -}"
            case $(hs_state "$hsv2" "${S[$exit.now]:-$now}") in
              good) cls_s+="${GRN}● $cl${RST}${DIM}(握手$(fmt_ago "$hsv2" "${S[$exit.now]}"))${RST}  " ;;
              stale) cls_s+="${YLW}● $cl${RST}${DIM}(握手$(fmt_ago "$hsv2" "${S[$exit.now]}"))${RST}  " ;;
              *) cls_s+="${DIM}○ $cl(未连接)${RST}  " ;;
            esac
          else cls_s+="${DIM}○ $cl${RST}  "; fi
        done
        echo "     客户端：$cls_s"
        if [ "${CV[$c.C_SVC]}" = wgtcp ] && [ -n "${S[$exit.pt.wgp1]}" ]; then
          echo "     落地 WG-TCP 伪装：$([ "${S[$exit.pt.wgp1]}" = up ] && echo "${GRN}运行中${RST}" || echo "${RED}未运行${RST}")"
        fi ;;
      ss)
        [ -n "${S[$exit.svc.ss]}" ] && echo "     落地 SS2022：$([ "${S[$exit.svc.ss]}" = up ] && echo "${GRN}运行中${RST}" || echo "${RED}未运行${RST}")" ;;
      snell)
        [ -n "${S[$exit.svc.snell]}" ] && echo "     落地 $(svc_label snell "$exit")：$([ "${S[$exit.svc.snell]}" = up ] && echo "${GRN}运行中${RST}" || echo "${RED}未运行${RST}")" ;;
    esac
  done

  # ---- 普通转发 ----
  local f proto lp th tp name any=0
  for n in "${NODES[@]}"; do
    f="$CTL/forwards/$n.list"; [ -s "$f" ] || continue
    [ $any = 0 ] && { echo; echo "${BLD}▌普通端口转发${RST}"; any=1; }
    while read -r proto lp th tp name; do
      [ -z "$proto" ] && continue
      read -r up dn <<<"${S[$n.fwd.fwd:$name]:-0 0}"
      speed_of "fwd:$n:$name" "$up" "$dn"
      printf '  %s ─► %s ↑ %s ↓ %s  %s\n' "$(pad "$n:$lp" 16)" "$(pad "$th:$tp" 24)" "$(pad "$(human "$up")" 11)" "$(pad "$(human "$dn")" 11)" "$_SPEED"
    done < "$f"
  done
}

dashboard() { # dashboard [刷新秒数] [once]
  load_all
  [ ${#NODES[@]} -eq 0 ] && { warn "还没有节点"; return; }
  local interval=${1:-5} once=${2:-0} d key
  PREV=(); RES=()
  while :; do
    d=$(mktemp -d)
    collect_status "$d"; parse_status "$d"; rm -rf "$d"
    [ "$once" = 1 ] || cls
    render_dashboard
    [ "$once" = 1 ] && break
    echo; printf '%s' "${DIM}每 ${interval}s 自动刷新 · 按 q 返回 · 其他键立即刷新${RST}"
    key=""; read -rsn1 -t "$interval" key </dev/tty
    [ "$key" = q ] || [ "$key" = Q ] && { echo; break; }
  done
}

# ============================================================
#  控制端：BBR 智能调优（内核诊断 · BDP 自计算 · 多方案实测择优）
# ============================================================
bbr_ensure_node_bin() { # 确保 SSH 远程节点拥有当前版本的 wgr（以便执行 _bbr_* 子命令）
  local n=$1
  [ "${NV[$n.N_MODE]}" = ssh ] || return 0
  [ -f "$BIN" ] || self_install || return 1
  if [ "$(rsh "$n" "$BIN version 2>/dev/null" </dev/null 2>/dev/null)" != "WireGuard-Relay v$VERSION" ]; then
    info "同步新版脚本到 $n..."
    rsh "$n" "mkdir -p /usr/local/bin && cat > $BIN.new && chmod 755 $BIN.new && mv -f $BIN.new $BIN" < "$BIN" || return 1
  fi
}

bbr_node_probe() { # bbr_node_probe 节点 -> 输出 KEY=VALUE（仅 local/ssh 可实时探测）
  local n=$1
  case ${NV[$n.N_MODE]} in
    local) bbr_probe_local ;;
    ssh)   bbr_ensure_node_bin "$n" >/dev/null 2>&1 || return 1
           rsh "$n" "$BIN _bbr_info" </dev/null 2>/dev/null ;;
    *)     return 1 ;;
  esac
}

bbr_parse_probe() { # bbr_parse_probe 文本 -> 填充关联数组 BP[]
  BP=()
  local line k v
  while IFS= read -r line; do
    [[ $line == *=* ]] || continue
    k=${line%%=*}; v=${line#*=}
    BP[$k]=$v
  done <<<"$1"
}

bbr_guess_rtt() { # bbr_guess_rtt 节点 -> 估算该节点典型链路 RTT (ms)
  local n=$1 r="" c ns hs j b tgt ip
  # 优先使用已配置的 RTT
  [ -n "${NV[$n.N_BBR_RTT]}" ] && { echo "${NV[$n.N_BBR_RTT]}"; return; }
  # 其次从链路中找一个相邻节点实测 ping
  for c in "${CHAINS[@]}"; do
    [ -n "${CHAIN_ERR[$c]}" ] && continue
    read -ra ns <<<"${CV[$c.C_NODES]}"; read -ra hs <<<"${CV[$c.C_HOPS]}"
    for ((j = 0; j < ${#hs[@]}; j++)); do
      b=""
      [ "${ns[j]}" = "$n" ] && b=${ns[j+1]}
      [ "${ns[j+1]}" = "$n" ] && b=${ns[j]}
      [ -n "$b" ] || continue
      if [ "${hs[j]}" = wg ] || [ "${hs[j]}" = wg-tcp ]; then tgt=$(bb_ip "$b")
      elif [ "${hs[j]}" = direct-lan ] && [ -n "${NV[$b.N_LAN]}" ]; then tgt=${NV[$b.N_LAN]}
      else tgt=${NV[$b.N_PUB]}; fi
      [ -n "$tgt" ] || continue
      if [ "${NV[$n.N_MODE]}" = local ]; then
        r=$(ping -c 3 -i 0.2 -W 1 -q "$tgt" 2>/dev/null | awk -F'/' '/^rtt|^round-trip/{printf "%.0f", $5}')
      elif [ "${NV[$n.N_MODE]}" = ssh ]; then
        r=$(rsh "$n" "ping -c 3 -i 0.2 -W 1 -q '$tgt' 2>/dev/null | awk -F'/' '/^rtt|^round-trip/{printf \"%.0f\", \$5}'" </dev/null 2>/dev/null)
      fi
      [[ $r =~ ^[0-9]+$ ]] && [ "$r" -gt 0 ] && { echo "$r"; return; }
    done
  done
  echo 60
}

bbr_node_apply() { # bbr_node_apply 节点 方案 [rtt] [bw] [cca] [qdisc] [--nowait]
  local n=$1 prof=${2:-auto} rtt=${3:-} bw=${4:-500} cca=${5:-bbr} qdisc=${6:-} nowait=0
  [ "${7:-}" = --nowait ] && nowait=1
  [ -z "$rtt" ] && rtt=$(bbr_guess_rtt "$n")
  node_load "$n"
  N_BBR_PROFILE=$prof; N_BBR_RTT=$rtt; N_BBR_BW=$bw; N_BBR_CCA=$cca; N_BBR_QDISC=$qdisc
  node_save
  NV[$n.N_BBR_PROFILE]=$prof; NV[$n.N_BBR_RTT]=$rtt; NV[$n.N_BBR_BW]=$bw; NV[$n.N_BBR_CCA]=$cca; NV[$n.N_BBR_QDISC]=$qdisc
  printf '%s ' "${BLD}$n:${RST}"
  case ${NV[$n.N_MODE]} in
    local)
      bbr_apply_local "$prof" "$rtt" "$bw" "$cca" "$qdisc"
      if [ -f "$CTL/state/$n.hash" ]; then
        local tmp; tmp=$(mktemp -d); compile_node "$n" "$tmp/b"; cp -f "$tmp/b/bbr.env" "$NODE_DIR/bbr.env" 2>/dev/null
        bundle_hash "$tmp/b" > "$CTL/state/$n.hash"; rm -rf "$tmp"
      fi ;;
    ssh)
      if bbr_ensure_node_bin "$n"; then
        rsh "$n" "$BIN _bbr_apply $(printf '%q ' "$prof" "$rtt" "$bw" "$cca" "$qdisc")" </dev/null || { err "$n 应用 BBR 失败"; return 1; }
      else
        err "无法 SSH 连接到 $n"; return 1
      fi ;;
    agent)
      echo
      if server_ensure; then
        agent_publish "$n"
        ok "已发布 $n 的 BBR 调优配置（方案=$prof），被控端将在 30 秒内自动同步应用"
        [ $nowait = 0 ] && agent_wait "$n"
      fi ;;
    manual)
      echo
      warn "$n 为手动节点：已保存配置，请在该机执行以下命令立即生效（下次导入配置包也会自动应用）："
      printf '  %s\n' "${GRN}$BIN _bbr_apply $prof $rtt $bw $cca${qdisc:+ $qdisc}${RST}" ;;
  esac
}

bbr_node_rollback() { # bbr_node_rollback 节点 [--nowait]
  local n=$1 nowait=0; [ "${2:-}" = --nowait ] && nowait=1
  node_load "$n"
  printf '%s ' "${BLD}$n:${RST}"
  case ${NV[$n.N_MODE]} in
    local)
      bbr_rollback_local
      N_BBR_PROFILE=""; N_BBR_RTT=""; N_BBR_BW=""; N_BBR_CCA=""; N_BBR_QDISC=""; node_save
      rm -f "$NODE_DIR/bbr.env" "$NODE_DIR/bbr.rollback" ;;
    ssh)
      if bbr_ensure_node_bin "$n" && rsh "$n" "$BIN _bbr_rollback" </dev/null; then
        N_BBR_PROFILE=""; N_BBR_RTT=""; N_BBR_BW=""; N_BBR_CCA=""; N_BBR_QDISC=""; node_save
      else
        err "$n 回滚失败"; return 1
      fi ;;
    agent)
      echo
      N_BBR_PROFILE="rollback"; N_BBR_RTT=""; N_BBR_BW=""; N_BBR_CCA=""; N_BBR_QDISC=""; node_save
      NV[$n.N_BBR_PROFILE]=rollback
      if server_ensure; then
        agent_publish "$n"
        ok "已向被控端 $n 下发 BBR 回滚指令，将在 30 秒内恢复原始参数"
        [ $nowait = 0 ] && agent_wait "$n"
      fi ;;
    manual)
      echo
      N_BBR_PROFILE=""; N_BBR_RTT=""; N_BBR_BW=""; N_BBR_CCA=""; N_BBR_QDISC=""; node_save
      warn "$n 为手动节点，请在该机执行：${GRN}$BIN _bbr_rollback${RST}" ;;
  esac
  load_all
}

bbr_show_diag_pretty() { # bbr_show_diag_pretty 标题 探测文本
  local label=$1 raw=$2
  declare -A BP
  bbr_parse_probe "$raw"
  title "BBR 与内核网络诊断：$label"
  local rmb=$(( ${BP[RMEM_MAX]:-0} / 1048576 )) wmb=$(( ${BP[WMEM_MAX]:-0} / 1048576 ))
  printf '  %-16s %s\n' "内核版本:" "${BP[KERNEL]:-?}  (${BP[MEM_MB]:-?} MB 内存 · ${BP[CPUS]:-?} 核 CPU · 主网卡 ${BP[NIC]:-?})"
  printf '  %-16s %s\n' "拥塞控制:" "${GRN}${BP[CCA]:-?}${RST} (BBR 版本: ${BLD}${BP[BBR_VER]:-none}${RST})   可用算法: ${DIM}${BP[AVAIL_CCA]:-?}${RST}"
  printf '  %-16s %s\n' "队列调度:" "默认=${CYN}${BP[DEF_QDISC]:-?}${RST}   网卡实时=${CYN}${BP[NIC_QDISC]:-?}${RST}   支持: ${DIM}${BP[AVAIL_QDISC]:-?}${RST}"
  printf '  %-16s %s\n' "最大缓冲区:" "rmem_max=${rmb}MB  wmem_max=${wmb}MB"
  printf '  %-16s %s\n' "TCP 缓冲:" "tcp_rmem=[${BP[TCP_RMEM]:-?}]"
  printf '  %-16s %s\n' "" "tcp_wmem=[${BP[TCP_WMEM]:-?}]"
  printf '  %-16s %s\n' "关键参数:" "notsent_lowat=${BP[NOTSENT]:-?}  adv_win_scale=${BP[ADV_WIN]:-?}  slow_start_after_idle=${BP[SLOW_START]:-?}"
  printf '  %-16s %s\n' "" "mtu_probing=${BP[MTU_PROBE]:-?}  tfo=${BP[TFO]:-?}  backlog=${BP[BACKLOG]:-?}  ecn=${BP[ECN]:-?}"
  printf '  %-16s %s\n' "WGR 调优方案:" "${BLD}${BP[PROFILE]:-none}${RST}   原始参数备份: $([ "${BP[HAS_BACKUP]:-0}" = 1 ] && echo "${GRN}已备份（可一键回滚）${RST}" || echo "${DIM}无${RST}")"
  echo
  local tips=()
  [[ "${BP[CCA]:-}" != bbr* ]] && tips+=("当前未启用 BBR（正在使用 ${BP[CCA]:-?}），建议执行智能调优或实测择优")
  [ "${BP[NIC_QDISC]:--}" != - ] && [ "${BP[NIC_QDISC]}" != "${BP[DEF_QDISC]}" ] && [[ "${BP[NIC_QDISC]}" != cake* ]] && tips+=("主网卡实时队列（${BP[NIC_QDISC]}）与默认队列（${BP[DEF_QDISC]}）不一致，重新应用 BBR 即可无需重启立即生效")
  [ "$rmb" -lt 8 ] && tips+=("rmem_max 仅 ${rmb}MB，高延迟跨境链路单线程速率会受窗口限制，建议调优")
  [ "${BP[SLOW_START]:-1}" = 1 ] && tips+=("tcp_slow_start_after_idle=1，代理复用连接空闲后会重置拥塞窗口，建议设为 0")
  if [ ${#tips[@]} -eq 0 ]; then
    ok "内核网络栈参数健康（可通过「全自动智能调试」进一步实测优选最佳上下行组合）"
  else
    echo "  ${BLD}${YLW}优化建议：${RST}"
    local i=1 t; for t in "${tips[@]}"; do printf '   %s %s\n' "${YLW}$i.${RST}" "$t"; i=$((i + 1)); done
  fi
}

bbr_pick_peer_ips() { # bbr_pick_peer_ips 客户端节点 服务端节点 -> 按优先级输出可达目标 IP 列表
  local a=$1 b=$2 ips=()
  # 1) 同内网/IX 关联优先走内网 IP
  if [ -n "${NV[$b.N_LAN]}" ] && { [ -n "${NV[$a.N_LAN]}" ] || [ "${NV[$b.N_RELAY_VIA]}" = "$a" ] || [ "${NV[$a.N_RELAY_VIA]}" = "$b" ] || [ "${NV[$b.N_SSH_JUMP]}" = "$a" ] || [ "${NV[$a.N_SSH_JUMP]}" = "$b" ]; }; then
    ips+=("${NV[$b.N_LAN]}")
  fi
  # 2) 公网地址（实测真实公网物理链路）
  [ -n "${NV[$b.N_PUB]}" ] && ips+=("${NV[$b.N_PUB]}")
  # 3) WireGuard 骨干隧道内网（免开额外云防火墙端口）
  [ "${NV[$a.N_WG]}" = 1 ] && [ "${NV[$b.N_WG]}" = 1 ] && ips+=("$(bb_ip "$b")")
  printf '%s\n' "${ips[@]}" | awk 'NF && !x[$0]++'
}

bbr_bench_run_on() { # bbr_bench_run_on 节点 模式(peer|public) host port tok secs streams [dn_url] [up_url]
  local n=$1 mode=$2 host=$3 port=$4 tok=$5 secs=$6 streams=$7 dn_url=${8:-} up_url=${9:-}
  if [ "$mode" = peer ]; then
    if [ "${NV[$n.N_MODE]}" = local ]; then
      bbr_bench_cli_local "$host" "$port" "$tok" "$secs" "$streams"
    else
      rsh "$n" "$BIN _bbr_bench_cli $(printf '%q ' "$host" "$port" "$tok" "$secs" "$streams")" </dev/null 2>/dev/null
    fi
  else
    if [ "${NV[$n.N_MODE]}" = local ]; then
      bbr_bench_pub_local "$secs" "$dn_url" "$up_url"
    else
      rsh "$n" "$BIN _bbr_bench_pub $(printf '%q ' "$secs" "$dn_url" "$up_url")" </dev/null 2>/dev/null
    fi
  fi
}

bbr_temp_apply_on() { # bbr_temp_apply_on 节点 方案 rtt bw cca qdisc
  local n=$1 prof=$2 rtt=$3 bw=$4 cca=$5 qdisc=$6
  if [ "${NV[$n.N_MODE]}" = local ]; then
    bbr_apply_local "$prof" "$rtt" "$bw" "$cca" "$qdisc" --temp
  else
    rsh "$n" "$BIN _bbr_apply $(printf '%q ' "$prof" "$rtt" "$bw" "$cca" "$qdisc") --temp" </dev/null >/dev/null 2>&1
  fi
}

bbr_restore_pre_bench() { # 若测速中断或最优为 baseline，恢复调优前原状态
  local n=$1 prev_prof=$2 prev_rtt=$3 prev_bw=$4 prev_cca=$5 prev_qd=$6
  if [ -n "$prev_prof" ] && [ "$prev_prof" != none ] && [ "$prev_prof" != rollback ]; then
    bbr_temp_apply_on "$n" "$prev_prof" "${prev_rtt:-60}" "${prev_bw:-500}" "${prev_cca:-bbr}" "${prev_qd:-}"
  else
    if [ "${NV[$n.N_MODE]}" = local ]; then bbr_rollback_local >/dev/null 2>&1
    elif [ "${NV[$n.N_MODE]}" = ssh ]; then rsh "$n" "$BIN _bbr_rollback" </dev/null >/dev/null 2>&1
    fi
  fi
}

bbr_bench_auto() { # bbr_bench_auto 节点 [peer节点|--public] [secs] [streams] [bw_hint]
  local n=$1 peer=${2:---public} secs=${3:-4} streams=${4:-4} bw=${5:-500}
  local mode=public
  [ "$peer" != --public ] && [ -n "$peer" ] && mode=peer

  case ${NV[$n.N_MODE]} in
    local|ssh) ;;
    *) warn "节点 $n 为 $(mode_label "${NV[$n.N_MODE]}") 模式，控制端无法实时驱动多方案测速。"
       info "你可以直接登录 $n 运行：${GRN}wgr bbr bench --public${RST}（本机独立实测择优），或在本菜单使用「2) 一键智能自适应调优」下发。"
       return 1 ;;
  esac

  title "BBR 全自动智能调试并择优：$n $([ "$mode" = peer ] && echo "(对端 $peer)" || echo "(公网测速)")"
  info "正在探测 $n 的内核、内存、拥塞算法与队列能力..."
  local raw; raw=$(bbr_node_probe "$n") || { err "无法探测 $n（请检查 SSH 连接）"; return 1; }
  declare -A BP; bbr_parse_probe "$raw"
  printf '  内核: %s  内存: %sMB  CPU: %s核  BBR: %s  支持队列: %s\n' \
    "${BP[KERNEL]}" "${BP[MEM_MB]}" "${BP[CPUS]}" "${BP[BBR_VER]}" "${BP[AVAIL_QDISC]}"

  local srv_pid="" srv_host="" tok="" port=$BBR_BENCH_PORT
  _bbr_stop_srv() {
    if [ -n "${srv_pid:-}" ]; then kill "$srv_pid" 2>/dev/null || true; wait "$srv_pid" 2>/dev/null || true; srv_pid=""; fi
    if [ "$mode" = peer ] && [ -n "${peer:-}" ] && [ -n "${tok:-}" ]; then
      if [ "${NV[$peer.N_MODE]}" = ssh ]; then
        rsh "$peer" "pkill -f ' $tok ' 2>/dev/null || true" </dev/null >/dev/null 2>&1 || true
      fi
    fi
  }

  # 若为节点间测速，在对端启动一次性鉴权测速服务并自动选择可达地址
  if [ "$mode" = peer ]; then
    case ${NV[$peer.N_MODE]} in
      local|ssh) ;;
      *) err "对端节点 $peer 必须为本机或 SSH 管理模式（当前为 $(mode_label "${NV[$peer.N_MODE]}")）"; return 1 ;;
    esac
    bbr_ensure_node_bin "$peer" || { err "无法同步脚本到对端 $peer"; return 1; }
    bbr_ensure_node_bin "$n" || { err "无法同步脚本到 $n"; return 1; }
    tok=$(gen_key)
    local rdy; rdy=$(mktemp)
    info "在对端 $peer 启动临时双向测速服务（TCP $port，测完自动关闭并清理规则）..."
    if [ "${NV[$peer.N_MODE]}" = local ]; then
      ( bbr_bench_srv_local "$port" "$tok" 240 > "$rdy" 2>&1 ) &
      srv_pid=$!
    else
      ( rsh "$peer" "$BIN _bbr_bench_srv $port $tok 240" </dev/null > "$rdy" 2>&1 ) &
      srv_pid=$!
    fi
    local wi
    for wi in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
      grep -q READY "$rdy" 2>/dev/null && break
      sleep 0.3
    done
    if ! grep -q READY "$rdy" 2>/dev/null; then
      err "对端 $peer 测速服务启动失败（$(cat "$rdy" 2>/dev/null | head -n 2)）"
      rm -f "$rdy"; _bbr_stop_srv; return 1
    fi
    rm -f "$rdy"

    local cand_ip probe_res
    for cand_ip in $(bbr_pick_peer_ips "$n" "$peer"); do
      info "检测 $n → $peer ($cand_ip:$port) 连通性..."
      if [ "${NV[$n.N_MODE]}" = local ]; then
        probe_res=$(python3 -c "import socket,sys; s=socket.create_connection((sys.argv[1],int(sys.argv[2])),3); s.settimeout(3); s.sendall(f'PING {sys.argv[3]}\n'.encode()); print(s.recv(16).decode('latin1').strip()); s.close()" "$cand_ip" "$port" "$tok" 2>/dev/null)
      else
        probe_res=$(rsh "$n" "python3 -c \"import socket,sys; s=socket.create_connection((sys.argv[1],int(sys.argv[2])),3); s.settimeout(3); s.sendall(('PING '+sys.argv[3]+'\n').encode()); print(s.recv(16).decode('latin1').strip()); s.close()\" '$cand_ip' '$port' '$tok'" </dev/null 2>/dev/null)
      fi
      if [ "$probe_res" = PONG ]; then srv_host=$cand_ip; ok "测速通路就绪：$n ⇄ $peer ($srv_host:$port)"; break; fi
    done
    if [ -z "$srv_host" ]; then
      _bbr_stop_srv
      err "无法从 $n 连接到 $peer:$port（可能是云安全组拦截了临时端口 TCP $port）。"
      info "解决办法：① 在 $peer 安全组临时放行 TCP $port；② 确保两机 WireGuard 骨干隧道已握手；③ 改用「公网测速」模式。"
      return 1
    fi
  else
    bbr_ensure_node_bin "$n" >/dev/null 2>&1 || true
    [ "$secs" -lt 6 ] && secs=6
  fi

  # 构造候选调优方案列表：baseline + 支持的方案
  local cands=("baseline|${BP[CCA]:-?}|${BP[NIC_QDISC]:-${BP[DEF_QDISC]:-?}}|调优前基准")
  if [[ " ${BP[AVAIL_CCA]} " == *" bbr "* ]]; then
    cands+=("balanced|bbr|fq|均衡低延迟(2xBDP)")
    cands+=("highspeed|bbr|fq|高带宽大窗口(4xBDP)")
    [[ " ${BP[AVAIL_QDISC]} " == *" fq_codel "* ]] && cands+=("fq_codel|bbr|fq_codel|低队列延迟")
    [[ " ${BP[AVAIL_QDISC]} " == *" cake "* ]] && cands+=("cake|bbr|cake|CAKE抗抖动")
  else
    warn "$n 内核暂不支持 BBR，将在当前算法下对比缓冲与队列方案"
    cands+=("balanced|${BP[CCA]:-cubic}|fq|均衡缓冲")
    cands+=("highspeed|${BP[CCA]:-cubic}|fq|大窗口缓冲")
  fi
  [[ " ${BP[AVAIL_CCA]} " == *" bbr2 "* ]] && cands+=("highspeed|bbr2|fq|BBRv2大窗口")

  local prev_prof=${NV[$n.N_BBR_PROFILE]:-${BP[PROFILE]:-}}
  local prev_rtt=${NV[$n.N_BBR_RTT]:-60} prev_bw=${NV[$n.N_BBR_BW]:-500}
  local prev_cca=${NV[$n.N_BBR_CCA]:-bbr} prev_qd=${NV[$n.N_BBR_QDISC]:-}

  # 测速结果数组（支持 Ctrl-C 安全中断并恢复原参数）
  trap '_bbr_stop_srv; bbr_restore_pre_bench "$n" "$prev_prof" "$prev_rtt" "$prev_bw" "$prev_cca" "$prev_qd"; trap - INT TERM; echo; warn "已中断测速并恢复原配置"; return 1' INT TERM
  local res_rows=() best_score="-1" best_idx=-1 base_tot=0 meas_rtt=60
  local idx=0 item prof cca qd desc bres st up dn rtt ret sc tot
  echo
  info "开始依次实测 ${#cands[@]} 套方案（每套双向各测 ${secs}s，请耐心等待）..."
  for item in "${cands[@]}"; do
    IFS='|' read -r prof cca qd desc <<<"$item"
    printf '  ⏳ [%d/%d] 正在测试 %-10s (%s/%s · %s)...' "$((idx + 1))" "${#cands[@]}" "$prof" "$cca" "$qd" "$desc"
    if [ "$prof" != baseline ]; then
      bbr_temp_apply_on "$n" "$prof" "$meas_rtt" "$bw" "$cca" "$qd"
      sleep 1
    fi
    bres=$(bbr_bench_run_on "$n" "$mode" "$srv_host" "$port" "$tok" "$secs" "$streams")
    read -r st up dn rtt ret <<<"$bres"
    if [ "$st" != BENCH_OK ]; then
      printf '\r\033[K  %s [%d/%d] %-10s 失败：%s\n' "${RED}✗${RST}" "$((idx + 1))" "${#cands[@]}" "$prof" "${bres#BENCH_ERR }"
      idx=$((idx + 1)); continue
    fi
    if [ "$prof" = baseline ]; then
      local r_int=${rtt%.*}
      [[ $r_int =~ ^[0-9]+$ ]] && [ "$r_int" -gt 0 ] && meas_rtt=$r_int
      base_tot=$(awk -v u="$up" -v d="$dn" 'BEGIN{printf "%.2f", u+d}')
    fi
    tot=$(awk -v u="$up" -v d="$dn" 'BEGIN{printf "%.2f", u+d}')
    sc=$(bbr_score "$up" "$dn" "$ret" "$secs")
    res_rows+=("$idx|$prof|$cca|$qd|$desc|$up|$dn|$tot|$rtt|$ret|$sc")
    printf '\r\033[K  %s [%d/%d] %-10s (%s/%s)  ↑ %7s Mbps  ↓ %7s Mbps  RTT %5sms  重传 %-4s  评分 %s\n' \
      "${GRN}✓${RST}" "$((idx + 1))" "${#cands[@]}" "$prof" "$cca" "$qd" "$up" "$dn" "$rtt" "$ret" "$sc"
    if awk -v a="$sc" -v b="$best_score" 'BEGIN{exit !(a > b)}'; then
      best_score=$sc; best_idx=$idx
    fi
    idx=$((idx + 1))
  done

  _bbr_stop_srv
  trap - INT TERM

  if [ $best_idx -lt 0 ] || [ ${#res_rows[@]} -eq 0 ]; then
    err "所有方案均测速失败，正在恢复 $n 原始状态..."
    bbr_restore_pre_bench "$n" "$prev_prof" "$prev_rtt" "$prev_bw" "$prev_cca" "$prev_qd"
    return 1
  fi

  # 输出完整对比表
  echo; hr
  printf '  %s%s%s%s%s%s%s%s\n' "$BLD" "$(pad 方案 12)" "$(pad 'CCA/队列' 15)" "$(pad '上行 ↑' 13)" "$(pad '下行 ↓' 13)" "$(pad '总吞吐' 13)" "$(pad 重传 7)" "综合评分$RST"
  local w_prof="" w_cca="" w_qd="" w_tot="0" row r_i mark
  for row in "${res_rows[@]}"; do
    IFS='|' read -r r_i prof cca qd desc up dn tot rtt ret sc <<<"$row"
    mark=""
    if [ "$r_i" = "$best_idx" ]; then
      mark=" ${GRN}${BLD}★ 最优${RST}"
      w_prof=$prof; w_cca=$cca; w_qd=$qd; w_tot=$tot
    fi
    printf '  %s%s%s%s%s%s%s%s\n' \
      "$(pad "$prof" 12)" "$(pad "$cca/$qd" 15)" \
      "$(pad "${up} Mbps" 13)" "$(pad "${dn} Mbps" 13)" "$(pad "${tot} Mbps" 13)" \
      "$(pad "$ret" 7)" "$sc" "$mark"
  done
  hr

  local gain=""
  if awk -v b="$base_tot" 'BEGIN{exit !(b > 0)}'; then
    gain=$(awk -v w="$w_tot" -v b="$base_tot" 'BEGIN{printf "%+.1f%%", ((w-b)/b)*100}')
  fi
  if [ "$w_prof" = baseline ]; then
    ok "当前配置（baseline）已是本次实测最优（总吞吐 ${w_tot} Mbps），保持原配置不变"
    bbr_restore_pre_bench "$n" "$prev_prof" "$prev_rtt" "$prev_bw" "$prev_cca" "$prev_qd"
  else
    ok "最优方案：${BLD}$w_prof${RST}（$w_cca / $w_qd · 总吞吐 ${w_tot} Mbps${gain:+，较调优前 $gain} · 实测 RTT ${meas_rtt}ms）"
    # 根据实测峰值动态调整带宽 BDP 估算值
    local est_bw; est_bw=$(awk -v t="$w_tot" -v bh="$bw" 'BEGIN{v=int(t*1.2); if(v<bh)v=bh; if(v>10000)v=10000; print v}')
    info "正在将最优方案持久化应用到 $n..."
    bbr_node_apply "$n" "$w_prof" "$meas_rtt" "$est_bw" "$w_cca" "$w_qd"
    if [ "$mode" = peer ] && [ -t 0 ] && yesno "是否也将此最优方案（$w_prof · $w_cca/$w_qd）同步应用到对端 $peer？（双向同调可进一步提升速度）" y; then
      bbr_node_apply "$peer" "$w_prof" "$meas_rtt" "$est_bw" "$w_cca" "$w_qd"
    fi
  fi
}

bbr_autotune_local() { # 本机独立多方案公网测速并自动应用最优方案（供被控端/单机使用）
  need_root
  local secs=${1:-6} bw=${2:-500}
  title "本机 BBR 全自动智能调试（公网双向实测择优）"
  local raw; raw=$(bbr_probe_local)
  declare -A BP; bbr_parse_probe "$raw"
  printf '  内核: %s  内存: %sMB  CPU: %s核  BBR: %s  支持队列: %s\n' \
    "${BP[KERNEL]}" "${BP[MEM_MB]}" "${BP[CPUS]}" "${BP[BBR_VER]}" "${BP[AVAIL_QDISC]}"
  bbr_backup_local
  local cands=("baseline|${BP[CCA]:-?}|${BP[NIC_QDISC]:-${BP[DEF_QDISC]:-?}}|调优前基准")
  if [[ " ${BP[AVAIL_CCA]} " == *" bbr "* ]]; then
    cands+=("balanced|bbr|fq|均衡低延迟")
    cands+=("highspeed|bbr|fq|高带宽大窗口")
    [[ " ${BP[AVAIL_QDISC]} " == *" fq_codel "* ]] && cands+=("fq_codel|bbr|fq_codel|低队列延迟")
    [[ " ${BP[AVAIL_QDISC]} " == *" cake "* ]] && cands+=("cake|bbr|cake|CAKE抗抖动")
  else
    cands+=("balanced|${BP[CCA]:-cubic}|fq|均衡缓冲")
    cands+=("highspeed|${BP[CCA]:-cubic}|fq|大窗口缓冲")
  fi
  local res_rows=() best_score="-1" best_idx=-1 meas_rtt=60 idx=0 item prof cca qd desc bres st up dn rtt ret sc tot
  echo
  for item in "${cands[@]}"; do
    IFS='|' read -r prof cca qd desc <<<"$item"
    printf '  ⏳ [%d/%d] 正在测试 %-10s (%s/%s)...' "$((idx + 1))" "${#cands[@]}" "$prof" "$cca" "$qd"
    if [ "$prof" != baseline ]; then bbr_apply_local "$prof" "$meas_rtt" "$bw" "$cca" "$qd" --temp; sleep 1; fi
    bres=$(bbr_bench_pub_local "$secs")
    read -r st up dn rtt ret <<<"$bres"
    if [ "$st" != BENCH_OK ]; then
      printf '\r\033[K  %s [%d/%d] %-10s 失败：%s\n' "${RED}✗${RST}" "$((idx + 1))" "${#cands[@]}" "$prof" "${bres#BENCH_ERR }"
      idx=$((idx + 1)); continue
    fi
    if [ "$prof" = baseline ]; then
      local r_int=${rtt%.*}
      [[ $r_int =~ ^[0-9]+$ ]] && [ "$r_int" -gt 0 ] && meas_rtt=$r_int
    fi
    tot=$(awk -v u="$up" -v d="$dn" 'BEGIN{printf "%.2f", u+d}')
    sc=$(bbr_score "$up" "$dn" "$ret" "$secs")
    res_rows+=("$idx|$prof|$cca|$qd|$up|$dn|$tot|$rtt|$ret|$sc")
    printf '\r\033[K  %s [%d/%d] %-10s (%s/%s)  ↑ %7s Mbps  ↓ %7s Mbps  RTT %5sms  重传 %-4s  评分 %s\n' \
      "${GRN}✓${RST}" "$((idx + 1))" "${#cands[@]}" "$prof" "$cca" "$qd" "$up" "$dn" "$rtt" "$ret" "$sc"
    if awk -v a="$sc" -v b="$best_score" 'BEGIN{exit !(a > b)}'; then best_score=$sc; best_idx=$idx; fi
    idx=$((idx + 1))
  done
  if [ $best_idx -lt 0 ]; then err "公网测速失败，未修改原配置"; return 1; fi
  local row r_i w_prof="" w_cca="" w_qd=""
  for row in "${res_rows[@]}"; do
    IFS='|' read -r r_i prof cca qd up dn tot rtt ret sc <<<"$row"
    [ "$r_i" = "$best_idx" ] && { w_prof=$prof; w_cca=$cca; w_qd=$qd; }
  done
  echo
  if [ "$w_prof" = baseline ]; then
    ok "当前原始配置已是最优，已保留"
    if [ -f "$BBR_CONF" ]; then
      sysctl -q -e -p "$BBR_CONF" >/dev/null 2>&1
      bbr_reapply_qdisc_if_managed
    else
      bbr_rollback_local >/dev/null 2>&1 || true
    fi
  else
    ok "已选出最优方案：$w_prof（$w_cca/$w_qd），正在持久化应用..."
    bbr_apply_local "$w_prof" "$meas_rtt" "$bw" "$w_cca" "$w_qd"
  fi
}

bbr_status_table() { # 打印全部节点的 BBR 状态总览
  if [ ${#NODES[@]} -eq 0 ]; then echo "  ${DIM}（暂无节点）${RST}"; return; fi
  local d; d=$(mktemp -d)
  collect_status "$d"; parse_status "$d"; rm -rf "$d"
  printf '  %s%s%s%s%s%s\n' "$BLD" "$(pad 节点 12)" "$(pad 内核 18)" "$(pad 'CCA / 队列' 19)" "$(pad '内存/核' 12)" "WGR 调优方案$RST"
  local n cca qd ver kern hw prof cfg
  for n in "${NODES[@]}"; do
    if [ -n "${S[$n.ok]}" ]; then
      cca=${S[$n.bbr.cca]:-?}; qd=${S[$n.bbr.qdisc]:-?}; ver=${S[$n.bbr.ver]:-}
      kern=${S[$n.bbr.kern]:-?}; kern=${kern:0:16}
      hw=${S[$n.bbr.hw]:-}
      [ -n "$hw" ] && hw="${hw% *}M/${hw#* }c" || hw="-"
      prof=${S[$n.bbr.prof]:-none}
      local cca_s="$cca"; [ "$cca" = bbr ] && [ -n "$ver" ] && [ "$ver" != none ] && cca_s="bbr($ver)"
      local cq="${cca_s}/${qd}"
      [[ $cca == bbr* ]] && cq="${GRN}$cq${RST}" || cq="${YLW}$cq${RST}"
      cfg=${NV[$n.N_BBR_PROFILE]:-}
      local ps
      if [ "$prof" != none ]; then
        ps="${GRN}$prof${RST}"
        [ -n "${NV[$n.N_BBR_RTT]}" ] && ps+=" ${DIM}(RTT ${NV[$n.N_BBR_RTT]}ms · ${NV[$n.N_BBR_BW]:-500}M)${RST}"
      elif [ -n "$cfg" ] && [ "$cfg" != rollback ]; then
        ps="${YLW}$cfg (待同步)${RST}"
      else
        ps="${DIM}未调优${RST}"
      fi
      printf '  %s%s%s%s%s\n' "$(pad "$n" 12)" "$(pad "$kern" 18)" "$(pad "$cq" 19)" "$(pad "$hw" 12)" "$ps"
    else
      local st_m="${DIM}离线/手动${RST}"
      [ -n "${NV[$n.N_BBR_PROFILE]}" ] && [ "${NV[$n.N_BBR_PROFILE]}" != rollback ] && st_m+=" ${YLW}(配置: ${NV[$n.N_BBR_PROFILE]})${RST}"
      printf '  %s%s\n' "$(pad "$n" 12)" "$st_m"
    fi
  done
}

bbr_bench_only_ui() { # 仅执行上下行吞吐实测（不改内核参数）
  title "上下行吞吐实测（只测速，不修改内核参数）"
  node_pick "选择测速节点（客户端）" || return
  local a=$PICKED
  if [ "${NV[$a.N_MODE]}" != local ] && [ "${NV[$a.N_MODE]}" != ssh ]; then
    warn "$a 为 $(mode_label "${NV[$a.N_MODE]}") 模式，请登录 $a 执行：wgr _bbr_bench_pub 6"; return
  fi
  echo "  选择测速方式："
  echo "   1) 节点间真实双向测速（推荐：测两台机器之间的真实上行与下行）"
  echo "   2) 公网双向测速（Cloudflare 测速节点，测试出网上下行）"
  local m; ask m "请选择" 1
  if [ "$m" = 2 ]; then
    info "正在从 $a 进行公网双向测速（约 12 秒）..."
    local r; r=$(bbr_bench_run_on "$a" public "" "" "" 6 2)
    local st up dn rtt ret; read -r st up dn rtt ret <<<"$r"
    if [ "$st" = BENCH_OK ]; then
      ok "$a 公网测速：↑ ${BLD}${up} Mbps${RST}   ↓ ${BLD}${dn} Mbps${RST}   RTT ${rtt}ms   重传 ${ret}"
    else err "${r#BENCH_ERR }"; fi
    return
  fi
  node_pick "选择对端测速节点（服务端）" || return
  local b=$PICKED
  [ "$a" = "$b" ] && { err "不能选择同一台机器"; return; }
  if [ "${NV[$b.N_MODE]}" != local ] && [ "${NV[$b.N_MODE]}" != ssh ]; then
    err "对端 $b 必须为本机或 SSH 管理模式"; return
  fi
  bbr_ensure_node_bin "$a" || return
  bbr_ensure_node_bin "$b" || return
  local tok rdy srv_pid="" port=$BBR_BENCH_PORT srv_host=""
  tok=$(gen_key); rdy=$(mktemp)
  if [ "${NV[$b.N_MODE]}" = local ]; then
    ( bbr_bench_srv_local "$port" "$tok" 60 > "$rdy" 2>&1 ) & srv_pid=$!
  else
    ( rsh "$b" "$BIN _bbr_bench_srv $port $tok 60" </dev/null > "$rdy" 2>&1 ) & srv_pid=$!
  fi
  local wi; for wi in 1 2 3 4 5 6 7 8 9 10; do grep -q READY "$rdy" 2>/dev/null && break; sleep 0.3; done
  rm -f "$rdy"
  local cip
  for cip in $(bbr_pick_peer_ips "$a" "$b"); do
    local r; r=$(bbr_bench_run_on "$a" peer "$cip" "$port" "$tok" 5 4)
    local st up dn rtt ret; read -r st up dn rtt ret <<<"$r"
    if [ "$st" = BENCH_OK ]; then
      srv_host=$cip
      ok "$a ⇄ $b ($cip)：↑ ${BLD}${up} Mbps${RST}   ↓ ${BLD}${dn} Mbps${RST}   RTT ${rtt}ms   重传 ${ret}"
      break
    fi
  done
  [ -n "$srv_pid" ] && { kill "$srv_pid" 2>/dev/null || true; wait "$srv_pid" 2>/dev/null || true; }
  [ "${NV[$b.N_MODE]}" = ssh ] && rsh "$b" "pkill -f ' $tok ' 2>/dev/null || true" </dev/null >/dev/null 2>&1 || true
  [ -z "$srv_host" ] && err "无法从 $a 连通 $b:$port（请检查安全组或改用公网测速）"
}

menu_bbr() {
  while :; do
    load_all; cls; title "BBR 智能调优（内核检测 · BDP 自计算 · 上下行实测优选）"; echo
    bbr_status_table; echo
    echo "  1) ${BLD}全自动智能调试并择优${RST}（多方案双向实测上下行速率，自动应用最优方案 ★ 推荐）"
    echo "  2) 一键智能自适应调优（按内存/CPU/链路 RTT 与带宽自动计算 BDP，秒级生效）"
    echo "  3) 手动选择预设方案（均衡 / 高带宽大窗口 / CAKE 抗抖动 / fq_codel / 自定义）"
    echo "  4) 查看某节点详细内核网络参数与 BBR 诊断报告"
    echo "  5) 仅执行上下行吞吐实测（节点间双向测速 / 公网测速，不改参数）"
    echo "  6) 一键恢复原始内核网络参数（回滚单节点 / 全部节点）"
    echo "  0) 返回"
    local m; ask m "请选择" 1
    case $m in
      1)
        node_pick "选择要智能调试的节点" || { pause; continue; }
        local target=$PICKED
        echo "  选择实测对端方式："
        echo "   1) 与组网中的另一台节点双向实测（最精准，实测真实中转链路上下行）"
        echo "   2) 公网双向实测（无需第二台机器，适合单机或测试落地出网速率）"
        local bm d_bm=1; [ ${#NODES[@]} -lt 2 ] && d_bm=2
        ask bm "请选择" "$d_bm"
        local peer="--public"
        if [ "$bm" = 1 ]; then
          if node_pick "选择作为测速对端的节点" && [ "$PICKED" != "$target" ]; then
            peer=$PICKED
          else
            err "对端无效"; pause; continue
          fi
        fi
        local bw secs
        ask bw "预计带宽上限 (Mbps，用于 BDP 计算)" "${NV[$target.N_BBR_BW]:-500}"
        ask secs "每套方案单向测速时长 (秒，建议 4-6)" "$([ "$peer" = --public ] && echo 6 || echo 4)"
        [[ $secs =~ ^[0-9]+$ ]] && [ "$secs" -ge 2 ] && [ "$secs" -le 15 ] || secs=4
        bbr_bench_auto "$target" "$peer" "$secs" 4 "$bw"
        pause ;;
      2)
        [ ${#NODES[@]} -eq 0 ] && { warn "还没有节点"; pause; continue; }
        echo; print_nodes; echo
        local a bw rtt n
        ask a "选择节点（输入 ID/名称，直接回车调优全部节点）" "全部"
        ask bw "目标链路带宽 (Mbps，用于 BDP 缓冲计算)" 500
        case $a in
          ""|全部|all|0)
            for n in "${NODES[@]}"; do bbr_node_apply "$n" auto "" "$bw" bbr "" --nowait; done ;;
          *)
            n=$(node_by_id "$a"); [ -z "$n" ] && node_exists "$a" && n=$a
            [ -n "$n" ] || { err "无效节点"; pause; continue; }
            rtt=$(bbr_guess_rtt "$n")
            ask rtt "目标链路 RTT (ms，已自动估算)" "$rtt"
            bbr_node_apply "$n" auto "$rtt" "$bw" bbr "" ;;
        esac
        pause ;;
      3)
        [ ${#NODES[@]} -eq 0 ] && { warn "还没有节点"; pause; continue; }
        echo; print_nodes; echo
        local a n prof="" cca="bbr" qd="" rtt="" bw="" pm
        ask a "选择节点（输入 ID/名称，直接回车应用到全部节点）" "全部"
        echo "  选择 BBR 调优方案："
        echo "   1) balanced  — 均衡低延迟（BBR + fq，2xBDP，适合近海/IX 低延迟链路）"
        echo "   2) highspeed — 高带宽大窗口（BBR + fq，4xBDP + 大发送队列，适合跨境高延迟大带宽）"
        echo "   3) cake      — CAKE 抗抖动防缓冲膨胀（BBR + cake，适合晚高峰丢包/抖动公网）"
        echo "   4) fq_codel  — 低队列延迟（BBR + fq_codel，适合游戏/高频小包并发）"
        echo "   5) custom    — 自定义算法/队列/RTT/带宽"
        ask pm "请选择方案" 2
        case $pm in
          1) prof=balanced; qd=fq ;;
          2) prof=highspeed; qd=fq ;;
          3) prof=cake; qd=cake ;;
          4) prof=fq_codel; qd=fq_codel ;;
          5) prof=custom
             ask cca "拥塞控制算法（如 bbr / bbr2 / cubic）" bbr
             ask qd "队列调度算法（fq / cake / fq_codel）" fq
             ask rtt "链路 RTT (ms)" 80
             ask bw "目标带宽 (Mbps)" 500 ;;
          *) continue ;;
        esac
        [ -z "$bw" ] && ask bw "目标带宽 (Mbps)" 500
        case $a in
          ""|全部|all|0)
            for n in "${NODES[@]}"; do bbr_node_apply "$n" "$prof" "$rtt" "$bw" "$cca" "$qd" --nowait; done ;;
          *)
            n=$(node_by_id "$a"); [ -z "$n" ] && node_exists "$a" && n=$a
            [ -n "$n" ] || { err "无效节点"; pause; continue; }
            bbr_node_apply "$n" "$prof" "$rtt" "$bw" "$cca" "$qd" ;;
        esac
        pause ;;
      4)
        node_pick "选择要诊断的节点" && {
          local raw
          if raw=$(bbr_node_probe "$PICKED"); then
            bbr_show_diag_pretty "$PICKED" "$raw"
          else
            warn "$PICKED 为 $(mode_label "${NV[$PICKED.N_MODE]}") 模式或离线，无法实时采集详情；可在该机执行：wgr bbr status"
          fi
        }
        pause ;;
      5) bbr_bench_only_ui; pause ;;
      6)
        [ ${#NODES[@]} -eq 0 ] && { warn "还没有节点"; pause; continue; }
        echo; print_nodes; echo
        local a n
        ask a "回滚哪个节点？（输入 ID/名称，输入 all 回滚全部）"
        case $a in
          all|全部)
            yesno "确认恢复全部节点的原始内核网络参数？" n && {
              for n in "${NODES[@]}"; do bbr_node_rollback "$n" --nowait; done
            } ;;
          *)
            n=$(node_by_id "$a"); [ -z "$n" ] && node_exists "$a" && n=$a
            [ -n "$n" ] && yesno "确认恢复节点 $n 的原始内核网络参数？" y && bbr_node_rollback "$n" ;;
        esac
        pause ;;
      *) return ;;
    esac
  done
}

menu_bbr_local() { # 节点端独立 BBR 调优子菜单
  while :; do
    cls
    local raw; raw=$(bbr_probe_local)
    bbr_show_diag_pretty "${NODE_NAME:-本机}" "$raw"
    echo; hr
    echo "  1) 本机全自动公网实测并应用最优 BBR 方案（推荐）"
    echo "  2) 本机一键智能自适应调优（按内存/CPU/RTT/带宽计算 BDP）"
    echo "  3) 手动选择预设方案（balanced / highspeed / cake / fq_codel）"
    echo "  4) 仅执行本机公网双向测速（不修改参数）"
    echo "  5) 一键恢复原始内核网络参数（回滚）"
    echo "  0) 返回"
    local m; ask m "请选择" 1
    case $m in
      1) local bw; ask bw "预计带宽上限 (Mbps)" 500; bbr_autotune_local 6 "$bw"; pause ;;
      2) local rtt bw; ask rtt "典型链路 RTT (ms)" 60; ask bw "目标带宽 (Mbps)" 500
         bbr_apply_local auto "$rtt" "$bw" bbr fq; pause ;;
      3) echo "   1) balanced   2) highspeed   3) cake   4) fq_codel"
         local pm rtt bw prof=balanced qd=fq
         ask pm "选择方案" 2
         case $pm in 1) prof=balanced; qd=fq ;; 2) prof=highspeed; qd=fq ;; 3) prof=cake; qd=cake ;; 4) prof=fq_codel; qd=fq_codel ;; esac
         ask rtt "典型链路 RTT (ms)" 60; ask bw "目标带宽 (Mbps)" 500
         bbr_apply_local "$prof" "$rtt" "$bw" bbr "$qd"; pause ;;
      4) info "正在执行公网双向测速..."
         local r st up dn rtt ret; r=$(bbr_bench_pub_local 6); read -r st up dn rtt ret <<<"$r"
         if [ "$st" = BENCH_OK ]; then ok "公网测速：↑ ${BLD}${up} Mbps${RST}   ↓ ${BLD}${dn} Mbps${RST}   RTT ${rtt}ms   重传 ${ret}"
         else err "${r#BENCH_ERR }"; fi; pause ;;
      5) yesno "确认恢复原始内核网络参数？" y && bbr_rollback_local; pause ;;
      *) return ;;
    esac
  done
}

# ============================================================
#  Web 可视化控制面板（强制域名反代 · 实时流量图 · 拓扑 · 桌面与 iOS 适配）
# ============================================================
valid_domain() {
  local d=$1
  [ -n "$d" ] || return 1
  is_ipv4 "$d" && return 1
  [[ $d == *.* ]] || return 1
  [[ $d =~ ^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)+$ ]]
}

web_load() {
  WEB_DOMAIN=""; WEB_PROXY=""; WEB_PORT=""; WEB_PASS_HASH=""; WEB_SECRET=""
  WEB_HOST="127.0.0.1"; WEB_TLS="0"
  [ -f "$WEB_ENV" ] && . "$WEB_ENV"
  WEB_HOST="127.0.0.1"
}
web_enabled() { web_load; [ -n "$WEB_DOMAIN" ] && [ -n "$WEB_PORT" ] && [ -n "$WEB_PASS_HASH" ]; }

web_raw_urls() { # web_raw_urls web/server.py -> 多镜像下载地址（附带时间戳防 CDN 缓存旧文件）
  local rel=$1 cb; cb=$(date +%s)
  local p="$REPO/main/$rel"
  [ -n "$GH_PROXY" ] && echo "${GH_PROXY}https://raw.githubusercontent.com/$p?_=$cb"
  echo "https://raw.githubusercontent.com/$p?_=$cb"
  echo "https://ghfast.top/https://raw.githubusercontent.com/$p?_=$cb"
  echo "https://gh-proxy.com/https://raw.githubusercontent.com/$p?_=$cb"
  echo "https://fastly.jsdelivr.net/gh/$REPO@main/$rel"
  echo "https://gcore.jsdelivr.net/gh/$REPO@main/$rel"
  echo "https://cdn.jsdelivr.net/gh/$REPO@main/$rel"
}

web_fetch_files() { # 同步 web/{server.py,index.html,styles.css,app.js} 到 $WEB_DIR
  mkdir -p "$WEB_DIR"
  chmod 700 "$WEB_DIR"
  local self_dir="" f u tmp
  if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]}" ]; then
    self_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)
  fi
  if [ -n "$self_dir" ] && [ -f "$self_dir/web/server.py" ] && [ -f "$self_dir/web/index.html" ] \
     && [ -f "$self_dir/web/styles.css" ] && [ -f "$self_dir/web/app.js" ]; then
    for f in server.py index.html styles.css app.js; do
      install -m 644 "$self_dir/web/$f" "$WEB_DIR/$f"
    done
    chmod 700 "$WEB_DIR/server.py"
    return 0
  fi

  info "正在下载 Web 控制面板资源到 $WEB_DIR..."
  tmp=$(mktemp -d)
  for f in server.py index.html styles.css app.js; do
    local ok_f=0
    for u in $(web_raw_urls "web/$f" | awk '!x[$0]++'); do
      if curl -fsSL -H "Cache-Control: no-cache" --connect-timeout 8 --max-time 60 "$u" -o "$tmp/$f" 2>/dev/null && [ -s "$tmp/$f" ]; then
        if [ "$f" = server.py ]; then
          python3 -m py_compile "$tmp/$f" 2>/dev/null || continue
        elif [ "$f" = index.html ]; then
          grep -q "WireGuard-Relay" "$tmp/$f" || continue
        fi
        ok_f=1; break
      fi
    done
    if [ "$ok_f" != 1 ]; then
      rm -rf "$tmp"
      err "下载 web/$f 失败（可设置 WGR_GH_PROXY 加速前缀后重试）"
      return 1
    fi
  done
  for f in server.py index.html styles.css app.js; do
    install -m 644 "$tmp/$f" "$WEB_DIR/$f"
  done
  chmod 700 "$WEB_DIR/server.py"
  rm -rf "$tmp"
  ok "已安装 Web 控制面板资源（$WEB_DIR）"
}

web_hash_pass() {
  WGR_WEB_PW="$1" python3 - <<'PY'
import hashlib, os, secrets
pw = os.environ["WGR_WEB_PW"].encode("utf-8")
salt = secrets.token_hex(16)
dk = hashlib.pbkdf2_hmac("sha256", pw, bytes.fromhex(salt), 200000)
print(f"pbkdf2_sha256$200000${salt}${dk.hex()}")
PY
}

web_fw_close() { # 清理旧的直连 Web 端口规则及反代放行规则
  local p="${1:-}"
  if [ -z "$p" ]; then
    web_load; p="${WEB_PORT:-}"
  fi
  if [ -n "$p" ]; then
    while iptables -w -D INPUT -p tcp --dport "$p" -m comment --comment wgr-web -j ACCEPT 2>/dev/null; do :; done
    if has firewall-cmd && systemctl is-active -q firewalld 2>/dev/null; then
      firewall-cmd -q --remove-port="$p/tcp" 2>/dev/null || true
      firewall-cmd -q --permanent --remove-port="$p/tcp" 2>/dev/null || true
    fi
  fi
  local rp
  for rp in 80 443; do
    while iptables -w -D INPUT -p tcp --dport "$rp" -m comment --comment wgr-web-proxy -j ACCEPT 2>/dev/null; do :; done
  done
  return 0
}

web_fw() { # 后端永不对外暴露端口；仅在使用本机 Caddy/Nginx 反代时放行 80/443
  web_load
  [ -n "$WEB_PORT" ] || return 0
  # 清理历史遗留的后端端口对外放行规则
  while iptables -w -D INPUT -p tcp --dport "$WEB_PORT" -m comment --comment wgr-web -j ACCEPT 2>/dev/null; do :; done
  if [ "$WEB_PROXY" = caddy ] || [ "$WEB_PROXY" = nginx ]; then
    local rp
    for rp in 80 443; do
      if ! iptables -w -C INPUT -p tcp --dport "$rp" -m comment --comment wgr-web-proxy -j ACCEPT 2>/dev/null; then
        iptables -w -I INPUT 1 -p tcp --dport "$rp" -m comment --comment wgr-web-proxy -j ACCEPT 2>/dev/null || true
      fi
    done
    if has firewall-cmd && systemctl is-active -q firewalld 2>/dev/null; then
      firewall-cmd -q --add-service=http --add-service=https 2>/dev/null || true
      firewall-cmd -q --permanent --add-service=http --add-service=https 2>/dev/null || true
    fi
  fi
  return 0
}

web_install_caddy() { # 安装 Caddy（优先系统源，失败则自动通过 GitHub/镜像下载官方静态二进制）
  if has caddy; then return 0; fi
  info "正在安装 Caddy 反向代理（用于全自动申请与续签 HTTPS 证书）..."
  if pkg_install caddy >/dev/null 2>&1 && has caddy; then
    ok "已通过系统软件源安装 Caddy"
    return 0
  fi
  local arch="" cver="2.8.4" tmp u
  case $(uname -m) in
    x86_64|amd64) arch=amd64 ;;
    aarch64|arm64) arch=arm64 ;;
    *) err "暂不支持架构 $(uname -m) 自动下载 Caddy，请改用 Nginx 或手动反代"; return 1 ;;
  esac
  tmp=$(mktemp -d)
  local dl_ok=0
  for u in $(release_urls "caddyserver/caddy/releases/download/v${cver}/caddy_${cver}_linux_${arch}.tar.gz"); do
    if curl -fsSL --connect-timeout 10 --max-time 180 "$u" -o "$tmp/caddy.tgz" 2>/dev/null \
       && tar -xzf "$tmp/caddy.tgz" -C "$tmp" caddy 2>/dev/null && [ -s "$tmp/caddy" ]; then
      dl_ok=1; break
    fi
  done
  if [ "$dl_ok" != 1 ]; then
    rm -rf "$tmp"
    err "Caddy 下载失败（可设置 WGR_GH_PROXY 或选择 Nginx / 外部反代）"
    return 1
  fi
  install -m 755 "$tmp/caddy" /usr/local/bin/caddy
  rm -rf "$tmp"
  mkdir -p /etc/caddy /var/lib/caddy
  cat > /etc/systemd/system/caddy.service <<EOF
$MARK
[Unit]
Description=Caddy Reverse Proxy
After=network-online.target
Wants=network-online.target

[Service]
Type=notify
ExecStart=/usr/local/bin/caddy run --environ --config /etc/caddy/Caddyfile
ExecReload=/usr/local/bin/caddy reload --config /etc/caddy/Caddyfile --force
TimeoutStopSec=5s
LimitNOFILE=1048576
AmbientCapabilities=CAP_NET_BIND_SERVICE
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  ok "已安装 Caddy v${cver}（/usr/local/bin/caddy）"
}

web_setup_caddy() {
  web_install_caddy || return 1
  mkdir -p /etc/caddy
  cat > /etc/caddy/wgr-panel.caddy <<EOF
$MARK
${WEB_DOMAIN} {
    encode zstd gzip
    reverse_proxy 127.0.0.1:${WEB_PORT} {
        header_up Host {host}
        header_up X-Real-IP {remote_host}
        header_up X-Forwarded-Proto {scheme}
    }
    header {
        Strict-Transport-Security "max-age=31536000; includeSubDomains"
        -Server
    }
}
EOF
  if [ ! -f /etc/caddy/Caddyfile ]; then
    printf '%s\nimport /etc/caddy/wgr-panel.caddy\n' "$MARK" > /etc/caddy/Caddyfile
  elif ! grep -q "wgr-panel.caddy" /etc/caddy/Caddyfile; then
    printf '\nimport /etc/caddy/wgr-panel.caddy\n' >> /etc/caddy/Caddyfile
  fi
  local cbin; cbin=$(command -v caddy)
  if ! "$cbin" validate --config /etc/caddy/Caddyfile >/dev/null 2>&1; then
    err "Caddyfile 校验失败，请检查 /etc/caddy/Caddyfile"
    "$cbin" validate --config /etc/caddy/Caddyfile || true
    return 1
  fi
  web_fw
  systemctl enable caddy >/dev/null 2>&1 || true
  if systemctl is-active -q caddy 2>/dev/null; then
    systemctl reload caddy 2>/dev/null || systemctl restart caddy
  else
    systemctl restart caddy
  fi
  if systemctl is-active -q caddy 2>/dev/null; then
    ok "Caddy 反向代理已生效：https://${WEB_DOMAIN} → 127.0.0.1:${WEB_PORT}"
    info "Caddy 将在后台自动向 Let's Encrypt 签发并续签 HTTPS 证书（通常 10-30 秒内就绪）。"
  else
    err "Caddy 启动失败（请检查 80/443 端口是否被其他程序占用）："
    journalctl -u caddy -n 15 --no-pager 2>/dev/null || true
    return 1
  fi
}

web_setup_nginx() {
  if ! has nginx; then
    if yesno "本机未检测到 Nginx，是否现在自动安装 Nginx？" y; then
      pkg_install nginx || { err "Nginx 安装失败"; return 1; }
    else
      warn "已跳过 Nginx 安装，以下为您展示手动配置模板："
      web_print_external_guide
      return 0
    fi
  fi
  local conf_file="/etc/nginx/conf.d/wgr-panel.conf"
  if [ ! -d /etc/nginx/conf.d ] && [ -d /etc/nginx/sites-available ]; then
    conf_file="/etc/nginx/sites-available/wgr-panel.conf"
  fi
  local cert="/etc/letsencrypt/live/${WEB_DOMAIN}/fullchain.pem"
  local key="/etc/letsencrypt/live/${WEB_DOMAIN}/privkey.pem"
  if [ -s "$cert" ] && [ -s "$key" ]; then
    cat > "$conf_file" <<EOF
$MARK
server {
    listen 80;
    listen [::]:80;
    server_name ${WEB_DOMAIN};
    return 301 https://\$host\$request_uri;
}

server {
    listen 443 ssl http2;
    listen [::]:443 ssl http2;
    server_name ${WEB_DOMAIN};

    ssl_certificate     ${cert};
    ssl_certificate_key ${key};
    ssl_protocols       TLSv1.2 TLSv1.3;
    ssl_session_cache   shared:WGRSSL:10m;

    add_header Strict-Transport-Security "max-age=31536000; includeSubDomains" always;

    location / {
        proxy_pass http://127.0.0.1:${WEB_PORT};
        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_read_timeout 120s;
    }
}
EOF
  else
    cat > "$conf_file" <<EOF
$MARK
server {
    listen 80;
    listen [::]:80;
    server_name ${WEB_DOMAIN};

    location / {
        proxy_pass http://127.0.0.1:${WEB_PORT};
        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_read_timeout 120s;
    }
}
EOF
  fi
  if [ "$conf_file" = "/etc/nginx/sites-available/wgr-panel.conf" ] && [ -d /etc/nginx/sites-enabled ]; then
    ln -sf "$conf_file" /etc/nginx/sites-enabled/wgr-panel.conf
  fi
  web_fw
  if ! nginx -t >/dev/null 2>&1; then
    err "Nginx 配置语法测试失败："
    nginx -t || true
    return 1
  fi
  systemctl enable nginx >/dev/null 2>&1 || true
  systemctl reload nginx 2>/dev/null || systemctl restart nginx
  ok "已写入 Nginx 反代配置并重载：${conf_file}"

  if [ ! -s "$cert" ]; then
    echo
    info "${BLD}下一步：为 ${WEB_DOMAIN} 签发 HTTPS 证书${RST}"
    if has certbot; then
      if yesno "检测到本机已安装 certbot，是否立即自动为 ${WEB_DOMAIN} 申请 Let's Encrypt 证书？" y; then
        certbot --nginx -d "$WEB_DOMAIN" --redirect || warn "自动签发失败，请确认域名已解析且 80 端口已放行后手动执行：certbot --nginx -d ${WEB_DOMAIN}"
      fi
    else
      echo "  可执行以下命令一键申请免费 HTTPS 证书（或使用宝塔/1Panel/Cloudflare 源站证书）："
      echo "    ${GRN}apt-get install -y certbot python3-certbot-nginx && certbot --nginx -d ${WEB_DOMAIN}${RST}"
    fi
  fi
}

web_print_external_guide() {
  web_load
  local dom="${WEB_DOMAIN:-panel.example.com}"
  local port="${WEB_PORT:-$WEB_PORT_DEFAULT}"
  title "反向代理手动配置指引（${dom} → 127.0.0.1:${port}）"
  cat <<EOF
  ${BLD}后端服务仅监听本机 127.0.0.1:${port}，并强制校验 Host = ${dom}。${RST}
  请按您使用的反向代理平台复制对应配置：

  ${BLD}▶ 方案 A：Nginx / 宝塔面板 / 1Panel / Nginx Proxy Manager${RST}
    • 网站域名：${CYN}${dom}${RST}（务必开启 SSL / HTTPS）
    • 反代目标：${CYN}http://127.0.0.1:${port}${RST}
    • 核心配置片段：
      location / {
          proxy_pass http://127.0.0.1:${port};
          proxy_http_version 1.1;
          proxy_set_header Host \$host;
          proxy_set_header X-Real-IP \$remote_addr;
          proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
          proxy_set_header X-Forwarded-Proto \$scheme;
          proxy_read_timeout 120s;
      }

  ${BLD}▶ 方案 B：自有 Caddy${RST}
      ${dom} {
          reverse_proxy 127.0.0.1:${port}
      }

  ${BLD}▶ 方案 C：Cloudflare Tunnel (cloudflared) — 无需开放 80/443，IP 被墙也能访问${RST}
    1) 在 Cloudflare Zero Trust → Networks → Tunnels 创建隧道并在本机安装 cloudflared
    2) 添加 Public Hostname：
       • Subdomain / Domain：${CYN}${dom}${RST}
       • Service Type：${CYN}HTTP${RST}    URL：${CYN}127.0.0.1:${port}${RST}
       • Additional application settings → HTTP Settings → HTTP Host Header：填写 ${CYN}${dom}${RST}
    3) 保存后直接通过 ${GRN}https://${dom}${RST} 访问（桌面端与 iOS 浏览器均原生适配）
EOF
}

web_access_info() {
  web_load
  local pmode_lbl="外部反向代理"
  case "${WEB_PROXY:-external}" in
    caddy) pmode_lbl="Caddy 自动 HTTPS 反向代理" ;;
    nginx) pmode_lbl="本机 Nginx 反向代理" ;;
  esac
  echo
  ok "Web 控制面板已运行：${CYN}https://${WEB_DOMAIN}${RST}"
  echo "  反向代理：${BLD}${pmode_lbl}${RST}   后端回环：${DIM}127.0.0.1:${WEB_PORT}（公网不可直连 · 强制域名 Host 校验）${RST}"
  echo "  终端支持：${DIM}已同步适配桌面端浏览器与 iOS Safari，挂代理或直连均可随时访问${RST}"
  if [ "$WEB_PROXY" = caddy ] || [ "$WEB_PROXY" = nginx ]; then
    warn "请确认控制端云防火墙/安全组已放行 ${BLD}TCP 80${RST} 与 ${BLD}TCP 443${RST}（后端端口 ${WEB_PORT} 无需放行）。"
  else
    info "您选择了外部反向代理模式，可随时执行 ${GRN}wgr web proxy${RST} 查看反代配置指引。"
  fi
}

web_start() {
  web_load
  if [ -z "$WEB_DOMAIN" ] || [ -z "$WEB_PORT" ] || [ -z "$WEB_PASS_HASH" ]; then
    err "尚未完成反向代理域名与密码配置，请先运行向导：wgr web setup"; return 1
  fi
  need_cmds python3:python3 openssl:openssl curl:curl || return 1
  if [ ! -f "$WEB_DIR/server.py" ] || [ ! -f "$WEB_DIR/app.js" ]; then
    web_fetch_files || return 1
  fi
  cat > /etc/systemd/system/wgrelay-web.service <<EOF
$MARK
[Unit]
Description=WireGuard-Relay Web Control Panel (127.0.0.1:${WEB_PORT} via ${WEB_DOMAIN})
After=network-online.target
Wants=network-online.target

[Service]
ExecStartPre=-$BIN _webfw
ExecStart=/usr/bin/env python3 $WEB_DIR/server.py --host 127.0.0.1 --port ${WEB_PORT} --ctl $CTL --bin $BIN --web-dir $WEB_DIR --env $WEB_ENV --domain ${WEB_DOMAIN} --proxy-mode ${WEB_PROXY:-external} --trust-proxy
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable wgrelay-web >/dev/null 2>&1
  systemctl restart wgrelay-web
  local i ok_h=0
  for i in 1 2 3 4 5; do
    if curl -fsS --max-time 2 "http://127.0.0.1:${WEB_PORT}/api/health" >/dev/null 2>&1; then
      ok_h=1; break
    fi
    sleep 1
  done
  if [ "$ok_h" = 1 ]; then
    web_access_info
  else
    err "Web 控制面板启动失败，最近日志："
    journalctl -u wgrelay-web -n 20 --no-pager 2>/dev/null
    return 1
  fi
}

web_stop() {
  web_load
  systemctl disable --now wgrelay-web.service >/dev/null 2>&1 || true
  web_fw_close "${WEB_PORT:-}"
  ok "已停止 Web 控制面板"
}

web_setup() {
  title "配置 Web 可视化控制面板（强制域名反向代理向导）"
  cat <<EOF
  控制面板直接运行在本控制端 VPS 上，零外部依赖（纯 Python 3 标准库 + 离线前端），
  提供实时流量波形、交互拓扑、节点/链路/转发管理、二维码导出与 BBR 调优，并同时适配桌面端与 iOS 浏览器。

  ${BLD}安全访问机制：${RST}
  控制面板后端强制仅监听本机回环 ${BLD}127.0.0.1${RST}，必须通过「域名 + HTTPS 反向代理」访问：
   • 彻底避免裸 IP / 端口暴露扫描，同时完美兼容代理、CDN（Cloudflare）与手机浏览器随时访问。
EOF

  web_load
  local old_port="${WEB_PORT:-}" pub="" ln=""
  ln=$(local_node 2>/dev/null || true)
  if [ -n "$ln" ] && [ -n "${NV[$ln.N_PUB]:-}" ]; then
    pub="${NV[$ln.N_PUB]}"
  else
    pub=$(detect_pub_local 2>/dev/null || true)
  fi

  # ---- 步骤 1/5：域名与 DNS 引导 ----
  echo
  title "步骤 1 / 5：准备面板域名并验证 DNS 解析"
  echo "  请先在您的域名服务商（Cloudflare / 阿里云 / 腾讯云 / Namecheap 等）完成以下解析："
  if [ -n "$pub" ]; then
    echo "   1) 添加一条 ${BLD}A 记录${RST}：将面板域名（如 ${CYN}panel.yourdomain.com${RST}）指向本机公网 IP：${GRN}${pub}${RST}"
  else
    echo "   1) 添加一条 ${BLD}A 记录${RST}：将面板域名指向本控制端 VPS 的公网 IP"
  fi
  echo "   2) 若开启 Cloudflare 代理（橙色云朵），请将 SSL/TLS 模式设为 ${BLD}完全 (Full)${RST} 或 ${BLD}完全(严格)${RST}"
  echo "   3) 若计划使用 ${BLD}Cloudflare Tunnel${RST}（无需暴露 VPS IP），可直接输入目标域名继续"
  echo

  local dom raw_dom resolved=""
  while :; do
    ask raw_dom "请输入控制面板专用域名（不含 https://）" "${WEB_DOMAIN:-}"
    dom=$(printf '%s' "$raw_dom" | sed -E 's#^https?://##; s#/.*$##; s#:[0-9]+$##' | tr '[:upper:]' '[:lower:]')
    if ! valid_domain "$dom"; then
      err "域名格式无效（不支持裸 IP，请填写完整域名，例如 panel.example.com）"
      continue
    fi
    info "正在检测域名 ${dom} 的 DNS 解析..."
    resolved=$(resolve4 "$dom" 2>/dev/null || true)
    if [ -n "$resolved" ] && [ -n "$pub" ] && [ "$resolved" = "$pub" ]; then
      ok "DNS 校验通过：${dom} → ${resolved}（已正确指向本机）"
      break
    elif [ -n "$resolved" ]; then
      warn "${dom} 当前解析到 ${resolved}（本机公网 IP 为 ${pub:-未知}）"
      info "若您启用了 Cloudflare 代理、CDN 或外部前置反代，属正常情况。"
      if yesno "确认使用域名 ${dom} 继续配置？" y; then break; fi
    else
      warn "暂未查询到 ${dom} 的 A 记录（可能 DNS 尚未生效，或您准备使用 Cloudflare Tunnel）。"
      if yesno "仍要使用域名 ${dom} 继续配置？" y; then break; fi
    fi
  done
  WEB_DOMAIN=$dom

  # ---- 步骤 2/5：本机回环端口 ----
  echo
  title "步骤 2 / 5：配置后端本机回环端口"
  echo "  ${DIM}后端固定绑定 127.0.0.1（仅允许本机反代转发，公网无法直连，无需在云防火墙开放此端口）。${RST}"
  local a
  while :; do
    ask a "后端本机监听端口 (127.0.0.1)" "${WEB_PORT:-$WEB_PORT_DEFAULT}"
    if valid_port "$a"; then break; fi
    err "端口无效 (1-65535)"
  done
  if [ -n "$old_port" ] && [ "$old_port" != "$a" ]; then
    web_fw_close "$old_port"
  fi
  WEB_PORT=$a

  # ---- 步骤 3/5：选择反向代理方案 ----
  echo
  title "步骤 3 / 5：选择 HTTPS 反向代理方案"
  local p80="" p443=""
  p80=$(ss -tlnp 2>/dev/null | awk '$4~/:80$/{print $6; exit}' || true)
  p443=$(ss -tlnp 2>/dev/null | awk '$4~/:443$/{print $6; exit}' || true)
  if [ -n "$p80" ] || [ -n "$p443" ]; then
    info "当前本机 Web 端口占用：80=${p80:-空闲}  443=${p443:-空闲}"
  fi
  echo "   1) ${GRN}自动安装并配置 Caddy（推荐 · 全自动签发/续签 HTTPS 证书，一步到位）${RST}"
  echo "   2) 本机 Nginx 自动生成反代配置（适合已装 Nginx / 复用 443 端口的服务器）"
  echo "   3) 外部反向代理 / 宝塔 / 1Panel / NPM / Cloudflare Tunnel（输出分步配置模板）"
  local m def_m=1
  case "${WEB_PROXY:-}" in nginx) def_m=2 ;; external) def_m=3 ;; esac
  if [ -z "${WEB_PROXY:-}" ] && has nginx && [ -n "$p443" ]; then def_m=2; fi
  ask m "请选择反向代理方案" "$def_m"
  case $m in
    2) WEB_PROXY="nginx" ;;
    3) WEB_PROXY="external" ;;
    *) WEB_PROXY="caddy" ;;
  esac

  # ---- 步骤 4/5：管理员密码 ----
  echo
  title "步骤 4 / 5：设置控制台登录密码"
  if [ -z "$WEB_PASS_HASH" ] || yesno "是否重新设置控制台登录密码？" n; then
    local rand_pw pw
    rand_pw=$(python3 -c 'import secrets; print(secrets.token_urlsafe(12))' 2>/dev/null || gen_snell_psk | cut -c1-16)
    while :; do
      ask pw "设置登录密码（至少 8 位，直接回车使用随机强密码）" "$rand_pw"
      if [ "${#pw}" -ge 8 ]; then break; fi
      err "密码长度不能少于 8 位"
    done
    WEB_PASS_HASH=$(web_hash_pass "$pw")
    ok "控制台登录密码已设定为：${BLD}${pw}${RST}（请妥善保存，系统仅存储 PBKDF2-SHA256 哈希）"
  fi
  if [ -z "$WEB_SECRET" ]; then
    WEB_SECRET=$(python3 -c 'import secrets; print(secrets.token_hex(32))')
  fi
  WEB_HOST="127.0.0.1"
  WEB_TLS="0"
  kv_save "$WEB_ENV" WEB_DOMAIN WEB_PROXY WEB_HOST WEB_PORT WEB_TLS WEB_PASS_HASH WEB_SECRET

  # ---- 步骤 5/5：启动后端并应用反向代理 ----
  echo
  title "步骤 5 / 5：启动控制面板并应用反向代理"
  web_fetch_files || return 1
  web_start || return 1

  case "$WEB_PROXY" in
    caddy)    web_setup_caddy ;;
    nginx)    web_setup_nginx ;;
    external) web_print_external_guide ;;
  esac
}

web_passwd() {
  web_load
  if [ -z "$WEB_PORT" ]; then
    err "尚未初始化 Web 控制面板，请先运行 wgr web setup"; return 1
  fi
  local pw
  while :; do
    ask pw "请输入新的控制台登录密码（至少 8 位）" ""
    if [ "${#pw}" -ge 8 ]; then break; fi
    err "密码长度不能少于 8 位"
  done
  WEB_PASS_HASH=$(web_hash_pass "$pw")
  WEB_SECRET=$(python3 -c 'import secrets; print(secrets.token_hex(32))')
  kv_save "$WEB_ENV" WEB_DOMAIN WEB_PROXY WEB_HOST WEB_PORT WEB_TLS WEB_PASS_HASH WEB_SECRET
  systemctl is-active -q wgrelay-web 2>/dev/null && systemctl restart wgrelay-web
  ok "控制台登录密码已更新（旧会话已自动失效）"
}

web_status_show() {
  web_load
  title "Web 可视化控制面板状态"
  if systemctl is-active -q wgrelay-web 2>/dev/null; then
    echo "  服务状态：${GRN}● 运行中 (wgrelay-web.service)${RST}"
    if [ -n "$WEB_DOMAIN" ]; then
      web_access_info
    else
      warn "检测到旧版配置尚未绑定反向代理域名，请运行「1) 启动 / 配置 Web 控制面板」完成域名反代配置。"
    fi
  elif web_enabled; then
    echo "  服务状态：${YLW}● 已停止${RST}（已绑定域名 ${BLD}https://${WEB_DOMAIN}${RST} → 127.0.0.1:${WEB_PORT}）"
  else
    echo "  服务状态：${DIM}未配置（选择「1) 启动 / 配置向导」按步骤完成域名反向代理配置）${RST}"
  fi
}

menu_web() {
  while :; do
    load_all; cls; web_status_show
    echo; hr
    echo "  1) 启动 / 配置 Web 控制面板（分步域名反向代理向导）"
    echo "  2) 查看 / 重新应用反向代理配置（Caddy / Nginx / 外部反代模板）"
    echo "  3) 重启 Web 控制面板"
    echo "  4) 停止 Web 控制面板"
    echo "  5) 修改控制台登录密码"
    echo "  6) 更新 Web 控制面板前端与后端文件"
    echo "  7) 查看运行日志（最近 30 行）"
    echo "  0) 返回"
    local m d=1; systemctl is-active -q wgrelay-web 2>/dev/null && d=0
    ask m "请选择" "$d"
    case $m in
      1) web_setup; pause ;;
      2) web_load
         if [ -z "$WEB_DOMAIN" ]; then
           warn "尚未配置反向代理域名，请先选 1 完成向导"
         else
           case "$WEB_PROXY" in
             caddy) web_setup_caddy ;;
             nginx) web_setup_nginx ;;
             *)     web_print_external_guide ;;
           esac
         fi
         pause ;;
      3) web_start; pause ;;
      4) web_stop; pause ;;
      5) web_passwd; pause ;;
      6) web_fetch_files && { systemctl is-active -q wgrelay-web 2>/dev/null && systemctl restart wgrelay-web && ok "已更新并重启 Web 控制面板"; }; pause ;;
      7) journalctl -u wgrelay-web -n 30 --no-pager 2>/dev/null || info "暂无日志"; pause ;;
      *) return ;;
    esac
  done
}

# ============================================================
#  工具箱
# ============================================================
menu_tools() {
  while :; do
    load_all; cls; title "工具箱"
    echo "  1) BBR 智能调优（进入 BBR 调优与实测优选菜单）"
    echo "  2) 查看某节点诊断信息（wg show / iptables / 服务状态）"
    echo "  3) 从某台服务器卸载已部署的组件（保留控制端记录）"
    echo "  4) 备份控制端数据（迁移控制端用）"
    echo "  5) 更新脚本到最新版"
    echo "  6) 彻底卸载本机（含控制端数据）"
    echo "  7) 控制端接入服务设置（被控端无需 SSH）"
    echo "  8) 机器无法访问 GitHub 时的部署方法"
    echo "  0) 返回"
    local m; ask m "请选择" 0
    case $m in
      1) menu_bbr ;;
      2) node_pick "选择节点" && { case ${NV[$PICKED.N_MODE]} in local) check_local; diag_local ;; ssh) node_exec "$PICKED" "$BIN check; $BIN _diag" </dev/null ;; *) info "请在 $PICKED 上执行: wgr check" ;; esac; }; pause ;;
      3) node_pick "选择节点" && yesno "确认卸载 $PICKED 上的 WireGuard/转发/落地服务？" n && {
           case ${NV[$PICKED.N_MODE]} in
             local) ( uninstall_local ) ;;
             agent) agent_publish "$PICKED" uninstall && info "已下发卸载指令，$PICKED 会在 30 秒内自动卸载" ;;
             *) node_exec "$PICKED" "$BIN _uninstall" </dev/null ;;
           esac
           rm -f "$CTL/state/$PICKED.hash"; }; pause ;;
      4) local fbk="/root/wgrelay-backup-$(date +%Y%m%d-%H%M%S).tar.gz"
         tar -C "$BASE" -czf "$fbk" ctl && chmod 600 "$fbk" && ok "已备份到 $fbk（含私钥，请妥善保管）"
         info "在新控制端恢复：mkdir -p $BASE && tar -C $BASE -xzf 备份文件，然后运行 wgr"; pause ;;
      5) do_update; pause ;;
      6) yesno "确认彻底卸载本机 WireGuard-Relay（包括控制端拓扑数据）？" n && { uninstall_local all; exit 0; }; pause ;;
      7) server_setup; pause ;;
      8) show_offline_help; pause ;;
      *) return ;;
    esac
  done
}

do_update() {
  local tmp; tmp=$(mktemp)
  if fetch_script "$tmp"; then
    local nv; nv=$(sed -n 's/^VERSION="\(.*\)"/\1/p' "$tmp" | head -1)
    chmod 755 "$tmp"; mv -f "$tmp" "$BIN"
    ok "已更新到 v$nv（来源 $FETCHED_FROM）。远程节点会在下次「同步」时自动更新脚本"
    [ -d "$CTL" ] && serve_sync_script
    if [ -d "$WEB_DIR" ]; then
      web_fetch_files && { systemctl is-active -q wgrelay-web 2>/dev/null && systemctl restart wgrelay-web && ok "已同步更新并重启 Web 控制面板"; }
    fi
  else
    rm -f "$tmp"; err "所有下载来源均失败（可设置 WGR_GH_PROXY 加速前缀后重试）"
  fi
}

# ============================================================
#  新手向导
# ============================================================
wizard() {
  cls
  cat <<EOF
${BLD}${BLU}━━━ 新手向导：3 步完成多机中转组网 ━━━${RST}

  ${BLD}概念${RST}
   • ${BLD}入口机${RST}：Surge 直接连接的机器，需要公网 IP（如国内 VPS、带国内入口的 CM 机）
   • ${BLD}中转机${RST}：中间经过的机器（如 IX 机），${BLD}可以没有公网入口${RST}——它会用 WireGuard 主动连出去
   • ${BLD}落地机${RST}：流量最终出口（海外 VPS），提供 WireGuard / WG-TCP (FakeTCP) / Shadowsocks 2022 / Snell（v4/v5/v6）服务

  ${BLD}每一跳可以选${RST}
   ${MAG}══WG·TCP══►${RST} WG-TCP 伪装隧道（FakeTCP）：把 WireGuard UDP 伪装成 TCP，穿透 UDP 封锁与运营商 QoS 限速
   ${GRN}══WG══►${RST} WireGuard 隧道（原生 UDP）：加密、抗 NAT，可连无公网入口的机器
   ${CYN}──直转──►${RST} iptables 直转：零开销，适合 IX/专线内网

  ${DIM}例：Surge → 国内入口 ══WG·TCP══► 海外落地（Snell / SS2022 / WG）⇒ 互联网${RST}
EOF
  echo
  title "第 1 步：添加机器"
  load_all
  if [ ${#NODES[@]} -gt 0 ]; then echo; print_nodes; echo; fi
  while :; do
    load_all
    if [ ${#NODES[@]} -gt 0 ]; then
      yesno "继续添加机器？（已有 ${#NODES[@]} 台）" "$([ ${#NODES[@]} -lt 2 ] && echo y || echo n)" || break
    fi
    node_add
    echo; print_nodes; echo
  done
  title "第 2 步：规划链路"
  while :; do
    chain_add || { yesno "重新规划链路？" y && continue; }
    yesno "再建一条链路？" n || break
  done
  title "第 3 步：部署到服务器"
  if yesno "现在一键部署到所有服务器？" y; then
    if deploy_all; then
      rm -f "$CTL/state/dirty"; load_all; write_outputs
      echo; ok "${BLD}部署完成！${RST}"
      if [ -s "$CTL/output/uris.txt" ]; then
        echo; echo "${BLD}分享链接 / 节点行（wireguard:// · ss:// · Snell，可直接导入或转换）：${RST}"; hr
        cat "$CTL/output/uris.txt"
        hr
        echo; echo "${BLD}Surge 配置片段（可直接粘贴到现有配置）：${RST}"; hr
        surge_snippets_all
        hr
      fi
      info "导出文件已保存到 $CTL/output/（uris.txt · surge-nodes.conf · surge.conf，主菜单 5 可随时查看）"
      info "主菜单 6 可查看实时流量与各机器连接状态"
    fi
  fi
}

# ============================================================
#  菜单
# ============================================================
banner() {
  printf '%s\n' "${BLD}${CYN}"
  cat <<'EOF'
  __        ______       ____      _
  \ \      / / ___|     |  _ \ ___| | __ _ _   _
   \ \ /\ / / |  _ _____| |_) / _ \ |/ _` | | | |
    \ V  V /| |_| |_____|  _ <  __/ | (_| | |_| |
     \_/\_/  \____|     |_| \_\___|_|\__,_|\__, |
                                           |___/
EOF
  printf '%s\n' "${RST}  ${DIM}WireGuard + iptables 多机中转组网 · Surge 一键配置   v$VERSION${RST}"
}

ctl_prepare() {
  need_root
  has systemctl || warn "未检测到 systemd，本机无法作为节点部署（仍可作为控制端）"
  need_cmds wg:wireguard-tools ssh:ssh curl:curl tar:tar base64:coreutils md5sum:coreutils openssl:openssl || die "依赖安装失败"
  self_install >/dev/null 2>&1
  mkdir -p "$CTL"/{nodes,chains,clients,forwards,links,state,output}; chmod 700 "$CTL"
  ctl_migrate
  if srv_enabled; then
    serve_sync_script
    systemctl is-active -q wgrelay-server 2>/dev/null || server_start >/dev/null 2>&1
  fi
}

menu_main() {
  while :; do
    load_all; cls; banner; echo
    local dirty=""; [ -f "$CTL/state/dirty" ] && dirty="  ${YLW}⚠ 有改动尚未同步到服务器${RST}"
    printf '  控制端：%s   节点 %s 台 · 链路 %s 条%s\n' "$(hostname)" "${#NODES[@]}" "${#CHAINS[@]}" "$dirty"
    hr
    echo "  ${BLD}1)${RST} 新手向导（一步步完成组网）"
    echo "  ${BLD}2)${RST} 节点管理（添加/编辑机器，选择是否部署 WireGuard）"
    echo "  ${BLD}3)${RST} 链路管理（选择机器连接通路）"
    echo "  ${BLD}4)${RST} 部署 / 同步到服务器"
    echo "  ${BLD}5)${RST} Surge 配置 / 客户端导出"
    echo "  ${BLD}6)${RST} 实时状态面板（流量 · 握手 · 延迟）"
    echo "  ${BLD}7)${RST} 链路实测 + 故障诊断（连不上时用这个）"
    echo "  ${BLD}8)${RST} 云防火墙放行清单（每台机器要开哪些端口）"
    echo "  ${BLD}9)${RST} 拓扑总览"
    echo "  ${BLD}10)${RST} 普通端口转发（单机 iptables 转发 / DDNS）"
    echo "  ${BLD}11)${RST} BBR 智能调优（内核/BDP 诊断 · 上下行实测优选 · 回滚）"
    echo "  ${BLD}12)${RST} Web 可视化控制面板（浏览器实时流量图 · 拓扑 · 全功能管理）"
    echo "  ${BLD}13)${RST} 工具箱（接入服务 · 无 GitHub 部署 · 卸载 · 更新）"
    echo "  ${BLD}0)${RST} 退出"
    hr
    local m d=1; [ ${#NODES[@]} -gt 0 ] && d=6
    ask m "请选择" "$d"
    case $m in
      1) wizard; pause ;;
      2) menu_nodes ;;
      3) menu_chains ;;
      4) menu_deploy ;;
      5) menu_surge ;;
      6) dashboard 5 ;;
      7) test_all; pause ;;
      8) show_fw_checklist; pause ;;
      9) show_topology; pause ;;
      10) menu_forwards ;;
      11) menu_bbr ;;
      12) menu_web ;;
      13) menu_tools ;;
      0|q) exit 0 ;;
    esac
  done
}

menu_node_only() {
  while :; do
    load_node_env; cls; banner; echo
    echo "  本机是 ${BLD}节点 ${NODE_NAME:-（等待控制端下发配置）}${RST}"
    if [ -f "$AGENT_ENV" ]; then
      local AG_URL=; . "$AGENT_ENV"; local pull; pull=$(cat "$BASE/run/agent.pull" 2>/dev/null)
      echo "  管理方式：被控端（自动从 ${AG_URL} 同步）  最近拉取：${pull%% *} $( [ -n "$pull" ] && fmt_ago "${pull##* }")"
    fi
    hr
    echo "  1) 本机自检（连不上时先运行这个）"
    echo "  2) 查看本机状态"
    echo "  3) 立即从控制端同步（被控端）"
    echo "  4) 重新应用当前配置"
    echo "  5) 诊断信息（wg / iptables / 服务）"
    echo "  6) BBR 智能调优（本机诊断 · 实测优选 · 回滚）"
    echo "  7) 将本机升级为控制端（新建组网）"
    echo "  8) 卸载本机节点"
    echo "  0) 退出"
    local m; ask m "请选择" 1
    case $m in
      1) check_local; pause ;;
      2) status_local | node_status_pretty; pause ;;
      3) if [ -f "$AGENT_ENV" ]; then rm -f "$BASE/run/agent.applied" "$BASE/run/agent.fail"; AGENT_VERBOSE=1 agent_run; else warn "本机不是被控端模式"; fi; pause ;;
      4) apply_local; pause ;;
      5) diag_local; pause ;;
      6) menu_bbr_local ;;
      7) ctl_prepare; menu_main ;;
      8) yesno "确认卸载？" n && { uninstall_local all; exit 0; } ;;
      *) exit 0 ;;
    esac
  done
}

node_status_pretty() {
  local t a b c e f g now=0
  while read -r t a b c e f g; do
    case $t in
      SYS) echo "运行时间 $(fmt_uptime "$a")   负载 $b   内存 ${c}%" ;;
      NOW) now=$a ;;
      IF) echo "接口 $a: $b" ;;
      SVC) echo "服务 $a: $b" ;;
      PT) echo "WG-TCP伪装 $a ($c): $b" ;;
      PEER) echo "  $a 对端 ${b:0:10}… 握手 $(fmt_ago "$c" "$now")  ↓ $(human "$e")  ↑ $(human "$f")  $g" ;;
      FWD) echo "转发 $a  ↑ $(human "$b")  ↓ $(human "$c")" ;;
      FWDON) [ "$a" = 1 ] && echo "内核转发: 已开启" || echo "内核转发: ${RED}未开启${RST}" ;;
      BBR) echo "BBR/网络: CCA=$a  队列=$b  方案=$c  内核=$f" ;;
      PING) echo "下一跳 $a 延迟 $(lat_str "$b")" ;;
    esac
  done
}

first_run() {
  cls; banner; echo
  echo "  欢迎使用！请选择本机的角色："; hr
  echo "  1) ${BLD}控制端${RST}：在本机创建并管理组网（推荐在入口机或任意一台 VPS 上运行）"
  echo "     本机可同时作为节点，其他机器通过 SSH 一键部署"
  echo "  2) ${BLD}仅作为节点${RST}：在控制端添加本机后，执行控制端给出的接入命令即可（无需 SSH）"
  echo "  0) 退出"
  local m; ask m "请选择" 1
  case $m in
    1) ctl_prepare; wizard; pause; menu_main ;;
    2) need_root; self_install
       ok "已安装 $BIN。请在控制端添加本机（SSH 或手动模式），并执行部署。"
       info "控制端「添加节点」选择「无需 SSH」后会给出一条接入命令，在本机执行即可。" ;;
    *) exit 0 ;;
  esac
}

usage() {
  cat <<EOF
WireGuard-Relay v$VERSION — WireGuard + iptables 多机中转组网

用法: wgr [命令]
  (无参数)          打开交互菜单
  status [--once]   实时状态面板
  deploy [节点]     同步配置到全部/指定节点
  surge [--nodes|<链路>] 输出完整 Surge 配置 / 节点片段
  uri [<链路>|--b64]     输出 wireguard:// · ss:// · Snell 导入行（--b64 输出 Base64）
  topo              拓扑总览
  export <节点>     导出手动部署命令 / 被控端接入命令
  test              链路实测 + 故障诊断（控制端）
  ports             云防火墙放行清单（控制端）
  check             本机自检（任意节点）
  join <地址> <密钥> 被控端接入控制端（无需 SSH）
  sync              被控端立即从控制端同步
  bbr [命令]        BBR 智能调优：status | auto [节点] | bench [节点A] [节点B|--public] | profile <节点> <方案> | rollback [节点]
  web [命令]        Web 可视化控制面板：setup | proxy | start | stop | restart | status | passwd | update
  update            更新脚本
  uninstall         卸载本机（含控制端数据）
  version           显示版本
EOF
}

# ============================================================
#  入口
# ============================================================
main() {
  local cmd=${1:-}
  case $cmd in
    _apply)     apply_local ;;
    _rules)     need_root; rules_apply "${2:-}" ;;
    _flush)     need_root; rules_flush ;;
    _status)    status_local ;;
    _diag)      diag_local ;;
    _import)    import_bundle "${2:-}" ;;
    _uninstall) uninstall_local ;;
    _agent)     agent_run ;;
    _srvfw)     srv_fw ;;
    _webfw)     web_fw ;;
    _bbr_info)      bbr_probe_local ;;
    _bbr_apply)     shift; bbr_apply_local "$@" ;;
    _bbr_rollback)  bbr_rollback_local ;;
    _bbr_bench_srv) shift; bbr_bench_srv_local "$@" ;;
    _bbr_bench_cli) shift; bbr_bench_cli_local "$@" ;;
    _bbr_bench_pub) shift; bbr_bench_pub_local "$@" ;;
    join)       agent_join "${2:-}" "${3:-}" ;;
    sync)       need_root; [ -f "$AGENT_ENV" ] || die "本机不是被控端模式"; rm -f "$BASE/run/agent.applied" "$BASE/run/agent.fail"; AGENT_VERBOSE=1 agent_run ;;
    check)      need_root; check_local ;;
    test)       ctl_prepare; test_all ;;
    ports)      ctl_prepare; show_fw_checklist ;;
    version|-v|--version) echo "WireGuard-Relay v$VERSION" ;;
    help|-h|--help) usage ;;
    status)  ctl_prepare; if [ "${2:-}" = --once ]; then dashboard 5 1; else dashboard "${2:-5}"; fi ;;
    deploy)  ctl_prepare; load_all
             _rc=0
             if [ -n "${2:-}" ]; then
               node_exists "$2" || die "节点 $2 不存在"
               deploy_node "$2" || _rc=$?
               sync_dirty_flag
             else
               deploy_all || _rc=$?
               if [ "$_rc" = 0 ]; then rm -f "$CTL/state/dirty"; else sync_dirty_flag; fi
             fi
             load_all; write_outputs
             exit "$_rc" ;;
    _sync_states) ctl_prepare; load_all
             for n in "${NODES[@]}"; do
               printf '%s %s\n' "$n" "$(node_sync_state "$n")"
             done ;;
    surge)   ctl_prepare; load_all
             case ${2:-} in
               "") surge_full ;;
               --nodes|--snippet) surge_snippets_all ;;
               *) chain_exists "$2" || die "链路 $2 不存在"
                  [ -z "${CHAIN_ERR[$2]}" ] || die "链路 $2 无效：${CHAIN_ERR[$2]}"
                  surge_snippet "$2" ;;
             esac ;;
    uri|uris) ctl_prepare; load_all
              case ${2:-} in
                "") all_uris ;;
                --b64|--base64) all_uris_b64 ;;
                *) chain_exists "$2" || die "链路 $2 不存在"
                   [ -z "${CHAIN_ERR[$2]}" ] || die "链路 $2 无效：${CHAIN_ERR[$2]}"
                   if [ "${CV[$2.C_SVC]}" = wgtcp ]; then
                     local _k
                     for _k in $(client_list "$2"); do client_wgconf "$2" "$_k"; echo; client_wgtcp_guide "$2" "$_k"; done
                   else
                     chain_uris "$2"
                   fi ;;
              esac ;;
    topo)    ctl_prepare; show_topology ;;
    export)  ctl_prepare; load_all; node_exists "${2:-}" || die "用法: wgr export <节点>"
             if [ "${NV[$2.N_MODE]}" = agent ]; then server_ensure >/dev/null && join_command "$2"
             else local tmp; tmp=$(mktemp -d); compile_node "$2" "$tmp/b"; manual_command "$tmp/b"; rm -rf "$tmp"; fi ;;
    bbr)
      shift
      if [ ! -d "$CTL/nodes" ]; then
        need_root
        case ${1:-} in
          "") if [ -t 0 ]; then menu_bbr_local; else bbr_apply_local auto; fi ;;
          status) bbr_show_diag_pretty "$(hostname)" "$(bbr_probe_local)" ;;
          auto) bbr_apply_local auto "${2:-60}" "${3:-500}" bbr fq ;;
          profile) bbr_apply_local "${2:-auto}" "${3:-60}" "${4:-500}" "${5:-bbr}" "${6:-}" ;;
          bench) bbr_autotune_local "${2:-6}" "${3:-500}" ;;
          rollback) bbr_rollback_local ;;
          *) die "用法: wgr bbr [status|auto|profile <方案>|bench|rollback]" ;;
        esac
        return
      fi
      ctl_prepare; load_all
      case ${1:-} in
        "")
          if [ -t 0 ]; then menu_bbr
          else local n; for n in "${NODES[@]}"; do bbr_node_apply "$n" auto "" 500 bbr "" --nowait; done; fi ;;
        status)
          if [ -n "${2:-}" ]; then
            node_exists "$2" || die "节点 $2 不存在"
            local raw; raw=$(bbr_node_probe "$2") || die "无法探测节点 $2"
            bbr_show_diag_pretty "$2" "$raw"
          else
            title "全部节点 BBR 状态"; echo; bbr_status_table
          fi ;;
        auto)
          local tgt=${2:-all} rtt=${3:-} bw=${4:-500} n
          if [ "$tgt" = all ]; then
            for n in "${NODES[@]}"; do bbr_node_apply "$n" auto "$rtt" "$bw" bbr "" --nowait; done
          else
            node_exists "$tgt" || die "节点 $tgt 不存在"
            bbr_node_apply "$tgt" auto "$rtt" "$bw" bbr ""
          fi ;;
        profile)
          local tgt=${2:-} prof=${3:-} rtt=${4:-} bw=${5:-500} cca=${6:-bbr} qd=${7:-} n
          [ -n "$tgt" ] && [ -n "$prof" ] || die "用法: wgr bbr profile <节点|all> <auto|balanced|highspeed|cake|fq_codel> [RTT] [带宽]"
          if [ "$tgt" = all ]; then
            for n in "${NODES[@]}"; do bbr_node_apply "$n" "$prof" "$rtt" "$bw" "$cca" "$qd" --nowait; done
          else
            node_exists "$tgt" || die "节点 $tgt 不存在"
            bbr_node_apply "$tgt" "$prof" "$rtt" "$bw" "$cca" "$qd"
          fi ;;
        bench)
          local a=${2:-} b=${3:---public}
          if [ -z "$a" ] || [ "$a" = --public ]; then
            local ln; ln=$(local_node) || die "用法: wgr bbr bench <节点A> [节点B|--public]"
            a=$ln; b=--public
          fi
          node_exists "$a" || die "节点 $a 不存在"
          [ "$b" = --public ] || node_exists "$b" || die "对端节点 $b 不存在"
          bbr_bench_auto "$a" "$b" ;;
        rollback)
          local tgt=${2:-all} n
          if [ "$tgt" = all ]; then
            for n in "${NODES[@]}"; do bbr_node_rollback "$n" --nowait; done
          else
            node_exists "$tgt" || die "节点 $tgt 不存在"
            bbr_node_rollback "$tgt"
          fi ;;
        *) die "用法: wgr bbr [status [节点]|auto [节点]|profile <节点|all> <方案>|bench <节点A> [节点B|--public]|rollback [节点|all]]" ;;
      esac ;;
    web)
      ctl_prepare; load_all
      case ${2:-} in
        "") if [ -t 0 ]; then menu_web; else web_status_show; fi ;;
        setup) web_setup ;;
        proxy) web_load
               if [ -z "$WEB_DOMAIN" ]; then err "尚未配置反向代理域名，请先执行 wgr web setup"; return 1; fi
               case "$WEB_PROXY" in caddy) web_setup_caddy ;; nginx) web_setup_nginx ;; *) web_print_external_guide ;; esac ;;
        start|restart) web_start ;;
        stop) web_stop ;;
        status) web_status_show ;;
        passwd) web_passwd ;;
        update) web_fetch_files && { systemctl is-active -q wgrelay-web 2>/dev/null && systemctl restart wgrelay-web && ok "已更新并重启 Web 控制面板"; } ;;
        *) die "用法: wgr web [setup|proxy|start|stop|restart|status|passwd|update]" ;;
      esac ;;
    serve)   ctl_prepare; load_all; server_setup ;;
    update)  need_root; do_update ;;
    uninstall) uninstall_local all ;;
    "")
      need_root
      if [ -d "$CTL/nodes" ]; then ctl_prepare; menu_main
      elif [ -f "$NODE_DIR/node.env" ] || [ -f "$AGENT_ENV" ]; then self_install >/dev/null 2>&1; menu_node_only
      else first_run; fi ;;
    *) usage; exit 1 ;;
  esac
}

main "$@"
