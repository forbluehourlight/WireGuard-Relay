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
VERSION="1.0.0"
REPO="forbluehourlight/WireGuard-Relay"
RAW_URL="${WGR_RAW_URL:-https://raw.githubusercontent.com/${REPO}/main/wgr.sh}"
GH_PROXY="${WGR_GH_PROXY:-}"          # 可选: GitHub 加速前缀, 例如 https://ghfast.top/
BASE=/etc/wgrelay
CTL=$BASE/ctl                         # 控制端: 拓扑数据库
NODE_DIR=$BASE/node                   # 节点端: 已下发的配置包
BIN=/usr/local/bin/wgr
BB_NET=10.66.0                        # 机器间 WireGuard 骨干网 10.66.0.0/24
CL_NET=10.77                          # 客户端网段 10.77.<落地ID>.0/24
SS_FALLBACK_VER=v1.25.0
MARK="# managed-by: wgrelay"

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
pkg_install() {
  detect_pm
  local p list=()
  for p in "$@"; do list+=("$(pkg_name "$p")"); done
  [ ${#list[@]} -eq 0 ] && return 0
  info "安装依赖: ${list[*]}"
  case $PM in
    apt)
      export DEBIAN_FRONTEND=noninteractive
      if [ $APT_UPDATED = 0 ]; then apt-get update -qq >/dev/null 2>&1; APT_UPDATED=1; fi
      apt-get install -y -qq --no-install-recommends "${list[@]}" >/dev/null 2>&1 || apt-get install -y --no-install-recommends "${list[@]}" ;;
    dnf) dnf install -y -q "${list[@]}" >/dev/null 2>&1 || { dnf install -y -q epel-release >/dev/null 2>&1; dnf install -y "${list[@]}"; } ;;
    yum) yum install -y -q "${list[@]}" >/dev/null 2>&1 || { yum install -y -q epel-release >/dev/null 2>&1; yum install -y "${list[@]}"; } ;;
    pacman) pacman -Sy --noconfirm --needed "${list[@]}" ;;
    zypper) zypper -n install "${list[@]}" ;;
    apk) apk add --no-cache "${list[@]}" ;;
    *) warn "未识别的包管理器，请手动安装: ${list[*]}"; return 1 ;;
  esac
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
  cat > /etc/sysctl.d/98-wgrelay.conf <<'EOF'
# managed-by: wgrelay
net.ipv4.ip_forward = 1
net.ipv4.conf.all.rp_filter = 2
net.ipv4.conf.default.rp_filter = 2
EOF
  sysctl -q -p /etc/sysctl.d/98-wgrelay.conf >/dev/null 2>&1 || sysctl -w net.ipv4.ip_forward=1 >/dev/null 2>&1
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

ss_install_bin() {
  [ -x /usr/local/bin/ssserver ] && return 0
  need_cmds xz:xz tar:tar curl:curl || return 1
  local arch target ver tmp
  arch=$(uname -m)
  case $arch in
    x86_64|amd64) target=x86_64-unknown-linux-musl ;;
    aarch64|arm64) target=aarch64-unknown-linux-musl ;;
    armv7l|armv7) target=armv7-unknown-linux-musleabihf ;;
    i?86) target=i686-unknown-linux-musl ;;
    *) err "不支持的架构: $arch"; return 1 ;;
  esac
  ver=$(curl -fsSL --max-time 10 https://api.github.com/repos/shadowsocks/shadowsocks-rust/releases/latest 2>/dev/null \
        | grep -m1 '"tag_name"' | cut -d'"' -f4)
  [ -z "$ver" ] && ver=$SS_FALLBACK_VER
  info "下载 shadowsocks-rust $ver ($target)"
  tmp=$(mktemp -d)
  if curl -fsSL --retry 2 --connect-timeout 15 -o "$tmp/ss.tar.xz" \
      "${GH_PROXY}https://github.com/shadowsocks/shadowsocks-rust/releases/download/${ver}/shadowsocks-${ver}.${target}.tar.xz" \
     && tar -xJf "$tmp/ss.tar.xz" -C "$tmp" && [ -f "$tmp/ssserver" ]; then
    install -m 755 "$tmp/ssserver" /usr/local/bin/ssserver; rm -rf "$tmp"
    ok "ssserver 安装完成"
  else
    rm -rf "$tmp"
    err "shadowsocks-rust 下载失败。国内机器可设置加速前缀后重试: export WGR_GH_PROXY=https://ghfast.top/"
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
  NODE_NAME=; NODE_ID=; BB_IP=; WG_PORT=; EXIT_WG_PORT=; CL_SUBNET=; SS_PORT=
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
    wg_endpoint_refresh
    if cmp -s "$tmp" "$BASE/run/resolved" && hooks_ok; then rm -f "$tmp"; return 0; fi
    echo "wgrelay: 检测到解析变化或规则丢失，重新应用"
  fi
  mv -f "$tmp" "$BASE/run/resolved"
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

  # TCP MSS 钳制，避免隧道内大包黑洞
  ipt -t mangle -A WGR_MSS -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu
  # 放行本机监听端口（插在防火墙规则之前）
  if [ -n "$WG_PORT" ]; then
    ipt -A WGR_IN -p udp --dport "$WG_PORT" -m comment --comment "wgr-in:backbone" -j ACCEPT
    ipt -A WGR_IN -i wgr0 -j ACCEPT
  fi
  [ -n "$EXIT_WG_PORT" ] && ipt -A WGR_IN -p udp --dport "$EXIT_WG_PORT" -m comment --comment "wgr-in:exit-wg" -j ACCEPT
  if [ -n "$SS_PORT" ]; then
    ipt -A WGR_IN -p tcp --dport "$SS_PORT" -m comment --comment "wgr-in:exit-ss" -j ACCEPT
    ipt -A WGR_IN -p udp --dport "$SS_PORT" -m comment --comment "wgr-in:exit-ss" -j ACCEPT
  fi
  # 落地: WireGuard 客户端出网 NAT
  if [ -n "$CL_SUBNET" ]; then
    ipt -t nat -A WGR_POST -s "$CL_SUBNET" ! -o wgc0 -m comment --comment "wgr-exit:nat" -j MASQUERADE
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
  [ "$mode" = --quiet ] || ok "iptables 规则已应用（$n 条转发）"
}

firewall_hint() {
  load_node_env
  if has firewall-cmd && systemctl is-active -q firewalld 2>/dev/null; then
    warn "检测到 firewalld 正在运行，可能拦截转发流量；如遇不通可执行: systemctl disable --now firewalld"
  fi
  local ports=()
  [ -n "$WG_PORT" ] && ports+=("UDP $WG_PORT(WG骨干)")
  [ -n "$EXIT_WG_PORT" ] && ports+=("UDP $EXIT_WG_PORT(WG落地)")
  [ -n "$SS_PORT" ] && ports+=("TCP+UDP $SS_PORT(SS落地)")
  local proto lp th tp tag
  while read -r proto lp th tp tag; do
    [ -z "$proto" ] && continue
    case $proto in both) ports+=("TCP+UDP $lp") ;; *) ports+=("${proto^^} $lp") ;; esac
  done < "$NODE_DIR/forwards"
  [ ${#ports[@]} -gt 0 ] && info "若云厂商有安全组/防火墙，请放行入站: ${ports[*]}"
}

apply_local() {
  need_root
  has systemctl || die "需要使用 systemd 的 Linux 发行版（Debian/Ubuntu/CentOS/Rocky/Alma 等）"
  [ -f "$NODE_DIR/node.env" ] || die "未找到节点配置 $NODE_DIR/node.env"
  load_node_env
  title "应用节点配置：$NODE_NAME ($(hostname))"
  need_cmds iptables:iptables ip:iproute ping:ping curl:curl || return 1
  local rc=0
  if [ -f "$NODE_DIR/wgr0.conf" ] || [ -f "$NODE_DIR/wgc0.conf" ]; then ensure_wg || return 1; fi
  sysctl_setup
  wg_sync_iface wgr0 || rc=1
  wg_sync_iface wgc0 || rc=1
  ss_sync || rc=1
  units_install
  rules_apply || rc=1
  systemctl is-active -q wgrelay.service || systemctl start wgrelay.service >/dev/null 2>&1
  firewall_hint
  if [ $rc = 0 ]; then ok "节点 ${BLD}$NODE_NAME${RST} 部署完成"; else warn "节点 $NODE_NAME 有步骤失败，请检查上方输出"; fi
  return $rc
}

uninstall_local() { # uninstall_local [all]
  need_root
  rules_flush
  systemctl disable --now wgrelay.service wgrelay-check.timer wgr-ss.service >/dev/null 2>&1
  local ifc
  for ifc in wgr0 wgc0; do
    if [ -f "/etc/wireguard/$ifc.conf" ] && grep -q "$MARK" "/etc/wireguard/$ifc.conf"; then
      systemctl disable --now "wg-quick@$ifc" >/dev/null 2>&1
      rm -f "/etc/wireguard/$ifc.conf"
    fi
  done
  rm -f /etc/systemd/system/wgrelay.service /etc/systemd/system/wgrelay-check.service \
        /etc/systemd/system/wgrelay-check.timer /etc/systemd/system/wgr-ss.service /etc/sysctl.d/98-wgrelay.conf
  systemctl daemon-reload 2>/dev/null
  rm -rf "$NODE_DIR" "$BASE/run" "$BASE/ss.json"
  if [ "${1:-}" = all ]; then
    rm -rf "$BASE" /usr/local/bin/ssserver "$BIN"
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

# ---------- 状态采集（机器可读，供控制端解析） ----------
status_local() {
  load_node_env
  echo "OK $(hostname 2>/dev/null || echo -) $VERSION"
  local mem
  mem=$(awk '/^MemTotal/{t=$2} /^MemAvailable/{a=$2} END{if(t>0)printf "%d",(t-a)*100/t; else print 0}' /proc/meminfo 2>/dev/null)
  echo "SYS $(cut -d. -f1 /proc/uptime) $(cut -d' ' -f1 /proc/loadavg) ${mem:-0}"
  echo "NOW $(date +%s)"
  local ifc
  for ifc in wgr0 wgc0; do
    if ip link show "$ifc" >/dev/null 2>&1; then
      echo "IF $ifc up"
      wg show "$ifc" dump 2>/dev/null | tail -n +2 | awk -v i="$ifc" '{print "PEER", i, $1, $5, $6, $7, $3}'
    elif [ -f "$NODE_DIR/$ifc.conf" ]; then
      echo "IF $ifc down"
    fi
  done
  if [ -f "$NODE_DIR/ss.json" ]; then
    if systemctl is-active -q wgr-ss 2>/dev/null; then echo "SVC ss up"; else echo "SVC ss down"; fi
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
  for u in wgrelay.service wgrelay-check.timer wg-quick@wgr0 wg-quick@wgc0 wgr-ss; do
    printf '  %-22s %s\n' "$u" "$(systemctl is-active "$u" 2>/dev/null)"
  done
  echo; echo "${BLD}# 内核转发${RST} ip_forward=$(sysctl -n net.ipv4.ip_forward 2>/dev/null)  拥塞控制=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null)"
}

BBR_CMD='modprobe tcp_bbr >/dev/null 2>&1; printf "net.core.default_qdisc=fq\nnet.ipv4.tcp_congestion_control=bbr\n" > /etc/sysctl.d/99-wgrelay-bbr.conf; sysctl -q -p /etc/sysctl.d/99-wgrelay-bbr.conf >/dev/null 2>&1; echo "拥塞控制: $(sysctl -n net.ipv4.tcp_congestion_control)"'

self_install() {
  [ "$(readlink -f "$0" 2>/dev/null)" = "$BIN" ] && return 0
  mkdir -p "$(dirname "$BIN")"
  if [ -f "$0" ] && grep -q "WireGuard-Relay" "$0" 2>/dev/null; then
    cp -f "$0" "$BIN.new"
  elif ! curl -fsSL --connect-timeout 15 "${GH_PROXY}${RAW_URL}" -o "$BIN.new"; then
    rm -f "$BIN.new"; warn "无法安装脚本到 $BIN（下载失败）"; return 1
  fi
  chmod 755 "$BIN.new" && mv -f "$BIN.new" "$BIN"
}

# ============================================================
#  控制端：拓扑数据模型
# ============================================================
NODE_KEYS="N_NAME N_ID N_MODE N_SSH_HOST N_SSH_PORT N_SSH_USER N_PUB N_WG N_WG_PORT N_WG_PRIV N_WG_PUB N_MTU N_EXIT_WG N_EXIT_WG_PORT N_EXIT_WG_PRIV N_EXIT_WG_PUB N_EXIT_SS N_SS_PORT N_SS_METHOD N_SS_KEY"
CHAIN_KEYS="C_NAME C_LABEL C_NODES C_HOPS C_PORT C_SVC C_ENTRY_ADDR C_MTU C_DNS"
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
    | awk '$0=="surge"{print; next} {a[++n]=$0} END{for(i=1;i<=n;i++) print a[i]}'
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

hop_ok() { # hop_ok A B wg|direct -> 0=可行
  local a=$1 b=$2 t=$3
  case $t in
    direct) [ -n "${NV[$b.N_PUB]}" ] ;;
    wg) [ "${NV[$a.N_WG]}" = 1 ] && [ "${NV[$b.N_WG]}" = 1 ] && { [ -n "${NV[$a.N_PUB]}" ] || [ -n "${NV[$b.N_PUB]}" ]; } ;;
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
    wg) [ "${NV[${ns[k]}.N_EXIT_WG]}" = 1 ] || { echo "落地 ${ns[k]} 未开启 WireGuard 落地服务"; return; } ;;
    ss) [ "${NV[${ns[k]}.N_EXIT_SS]}" = 1 ] || { echo "落地 ${ns[k]} 未开启 SS2022 落地服务"; return; } ;;
  esac
  for ((j = 0; j < k; j++)); do
    hop_ok "${ns[j]}" "${ns[j+1]}" "${hs[j]}" || { echo "${ns[j]} → ${ns[j+1]} 无法使用 $(hop_label "${hs[j]}")"; return; }
  done
}

hop_label() { [ "$1" = wg ] && echo "WireGuard 隧道" || echo "iptables 直转"; }
svc_label() { [ "$1" = wg ] && echo "WireGuard" || echo "SS2022"; }
svc_port()  { [ "$2" = wg ] && echo "${NV[$1.N_EXIT_WG_PORT]}" || echo "${NV[$1.N_SS_PORT]}"; }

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
    [ "${NV[$n.N_EXIT_WG]}" = 1 ] && echo "${NV[$n.N_EXIT_WG_PORT]}"
    [ "${NV[$n.N_EXIT_SS]}" = 1 ] && echo "${NV[$n.N_SS_PORT]}"
  done
  for c in "${CHAINS[@]}"; do echo "${CV[$c.C_PORT]}"; done
  for f in "$CTL"/forwards/*.list; do [ -e "$f" ] && awk '{print $2}' "$f"; done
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
  for ((i = 2; i <= 254; i++)); do [[ $used == *" $i "* ]] || { echo "$CL_NET.${NV[$exit.N_ID]}.$i"; return; }; done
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
  declare -A peers=()
  for c in "${CHAINS[@]}"; do
    [ -n "${CHAIN_ERR[$c]}" ] && continue
    read -ra ns <<<"${CV[$c.C_NODES]}"; read -ra hs <<<"${CV[$c.C_HOPS]}"
    for ((j = 0; j < ${#hs[@]}; j++)); do
      [ "${hs[j]}" = wg ] || continue
      a=${ns[j]}; b=${ns[j+1]}
      [ "$a" = "$X" ] && peers[$b]=1
      [ "$b" = "$X" ] && peers[$a]=1
    done
  done
  {
    echo "NODE_NAME='$X'"; echo "NODE_ID='$id'"; echo "BB_IP='$BB_NET.$id'"
    [ ${#peers[@]} -gt 0 ] && echo "WG_PORT='${NV[$X.N_WG_PORT]}'"
    [ "${NV[$X.N_EXIT_WG]}" = 1 ] && { echo "EXIT_WG_PORT='${NV[$X.N_EXIT_WG_PORT]}'"; echo "CL_SUBNET='$CL_NET.$id.0/24'"; }
    [ "${NV[$X.N_EXIT_SS]}" = 1 ] && echo "SS_PORT='${NV[$X.N_SS_PORT]}'"
  } > "$out/node.env"

  # 骨干 WireGuard（wgr0）
  if [ ${#peers[@]} -gt 0 ]; then
    {
      echo "[Interface]"
      echo "$MARK  node=$X"
      echo "Address = $BB_NET.$id/24"
      echo "ListenPort = ${NV[$X.N_WG_PORT]}"
      echo "PrivateKey = ${NV[$X.N_WG_PRIV]}"
      echo "MTU = ${NV[$X.N_MTU]:-1420}"
      for p in $(printf '%s\n' "${!peers[@]}" | sort); do
        echo
        echo "[Peer]"
        echo "# node: $p"
        echo "PublicKey = ${NV[$p.N_WG_PUB]}"
        echo "PresharedKey = $(link_psk "$X" "$p")"
        echo "AllowedIPs = $BB_NET.${NV[$p.N_ID]}/32"
        if [ -n "${NV[$p.N_PUB]}" ]; then
          echo "Endpoint = ${NV[$p.N_PUB]}:${NV[$p.N_WG_PORT]}"
          echo "PersistentKeepalive = 25"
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
      if [ "${hs[j]}" = wg ]; then th=$(bb_ip "$b"); else th=${NV[$b.N_PUB]}; fi
      if [ $((j + 1)) -eq $k ]; then tp=$(svc_port "$b" "${CV[$c.C_SVC]}"); else tp=${CV[$c.C_PORT]}; fi
      [ "${CV[$c.C_SVC]}" = wg ] && proto=udp || proto=both
      echo "$proto ${CV[$c.C_PORT]} $th $tp chain:$c" >> "$out/forwards"
    done
  done
  if [ -f "$CTL/forwards/$X.list" ]; then
    awk 'NF>=5{print $1, $2, $3, $4, "fwd:"$5}' "$CTL/forwards/$X.list" >> "$out/forwards"
  fi

  # 落地：WireGuard 客户端接入（wgc0）
  if [ "${NV[$X.N_EXIT_WG]}" = 1 ]; then
    {
      echo "[Interface]"
      echo "$MARK  node=$X exit"
      echo "Address = $CL_NET.$id.1/24"
      echo "ListenPort = ${NV[$X.N_EXIT_WG_PORT]}"
      echo "PrivateKey = ${NV[$X.N_EXIT_WG_PRIV]}"
      echo "MTU = 1280"
      for c in "${CHAINS[@]}"; do
        [ -n "${CHAIN_ERR[$c]}" ] && continue
        [ "${CV[$c.C_SVC]}" = wg ] || continue
        read -ra ns <<<"${CV[$c.C_NODES]}"
        [ "${ns[${#ns[@]}-1]}" = "$X" ] || continue
        for k in $(client_list "$c"); do
          client_load "$c" "$k"
          echo; echo "[Peer]"; echo "# client: $c/$k"
          echo "PublicKey = $K_PUB"; echo "PresharedKey = $K_PSK"; echo "AllowedIPs = $K_IP/32"
        done
      done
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

# ============================================================
#  控制端：SSH / 远程执行
# ============================================================
SSH_OPTS=(-o BatchMode=yes -o ConnectTimeout=6 -o StrictHostKeyChecking=accept-new -o ServerAliveInterval=15
          -o ServerAliveCountMax=3 -o LogLevel=ERROR -o "ControlPath=/tmp/.wgr-ssh-%C")

rsh() { # rsh 节点 命令（stdin 透传）；自动复用 SSH 连接以加快状态面板刷新
  local n=$1; shift
  local h=${NV[$n.N_SSH_HOST]} p=${NV[$n.N_SSH_PORT]:-22} u=${NV[$n.N_SSH_USER]:-root} cmd="$*"
  [ -z "$h" ] && return 255
  [ "$u" != root ] && cmd="sudo -n bash -c $(printf '%q' "$cmd")"
  if ! ssh "${SSH_OPTS[@]}" -p "$p" -O check "$u@$h" >/dev/null 2>&1; then
    ssh "${SSH_OPTS[@]}" -o ControlMaster=yes -o ControlPersist=180 -fN -p "$p" "$u@$h" </dev/null >/dev/null 2>&1 || return 255
  fi
  ssh "${SSH_OPTS[@]}" -o ControlMaster=no -p "$p" "$u@$h" "$cmd"
}
ssh_test() { rsh "$1" true </dev/null >/dev/null 2>&1; }

ssh_setup_key() { # ssh_setup_key 节点
  local n=$1 h=${NV[$1.N_SSH_HOST]} p=${NV[$1.N_SSH_PORT]:-22} u=${NV[$1.N_SSH_USER]:-root}
  need_cmds ssh:ssh ssh-keygen:ssh || return 1
  mkdir -p ~/.ssh && chmod 700 ~/.ssh
  [ -f ~/.ssh/id_ed25519 ] || ssh-keygen -t ed25519 -N "" -f ~/.ssh/id_ed25519 -q -C "wgrelay@$(hostname)"
  info "即将把本机公钥写入 $u@$h:$p，请按提示输入该服务器的 SSH 密码（仅此一次）"
  if has ssh-copy-id; then
    ssh-copy-id -i ~/.ssh/id_ed25519.pub -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 -p "$p" "$u@$h" </dev/tty
  else
    ssh -o StrictHostKeyChecking=accept-new -p "$p" "$u@$h" \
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
manual_command() { # manual_command 配置包目录
  local b64; b64=$(tar -C "$1" -czf - . | base64 | tr -d '\n')
  printf 'curl -fsSL %s -o %s && chmod +x %s && %s _import %s\n' "${GH_PROXY}${RAW_URL}" "$BIN" "$BIN" "$BIN" "$b64"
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
      info "推送脚本与配置..."
      if rsh "$n" "mkdir -p /usr/local/bin && cat > $BIN.new && chmod 755 $BIN.new && mv -f $BIN.new $BIN" < "$BIN" \
         && tar -C "$tmp/b" -czf - . | rsh "$n" "rm -rf $NODE_DIR.new && mkdir -p $NODE_DIR.new && tar -xzf - -C $NODE_DIR.new && rm -rf $NODE_DIR && mv $NODE_DIR.new $NODE_DIR && chmod 700 $NODE_DIR"; then
        rsh "$n" "$BIN _apply" </dev/null || rc=1
      else
        err "推送到 $n 失败"; rc=1
      fi
      ;;
    manual)
      warn "$n 是手动节点：请 SSH 登录该机器，以 root 粘贴执行下面整行命令："
      echo; printf '%s\n' "${GRN}$(manual_command "$tmp/b")${RST}"; echo
      info "该命令包含私钥，请勿泄露。若机器无法访问 GitHub，可在控制端先 export WGR_GH_PROXY=加速前缀 再导出。"
      ;;
  esac
  rm -rf "$tmp"
  if [ $rc = 0 ]; then mkdir -p "$CTL/state"; echo "$h" > "$CTL/state/$n.hash"; fi
  return $rc
}

deploy_all() {
  load_all
  [ ${#NODES[@]} -eq 0 ] && { warn "还没有节点"; return 1; }
  local c bad=0
  for c in "${CHAINS[@]}"; do
    [ -n "${CHAIN_ERR[$c]}" ] && { warn "链路 $c 配置无效，将跳过：${CHAIN_ERR[$c]}"; bad=1; }
  done
  local n ok_n=() fail_n=()
  for n in "${NODES[@]}"; do
    if deploy_node "$n"; then ok_n+=("$n"); else fail_n+=("$n"); fi
  done
  echo; hr
  [ ${#ok_n[@]} -gt 0 ] && ok "成功: ${ok_n[*]}"
  [ ${#fail_n[@]} -gt 0 ] && err "失败: ${fail_n[*]}"
  write_outputs
  [ ${#fail_n[@]} -eq 0 ] && rm -f "$CTL/state/dirty"
  [ ${#fail_n[@]} -eq 0 ]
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
proxy_name() { # proxy_name 链路 [客户端]
  local c=$1 k=${2:-} l=${CV[$1.C_LABEL]:-$1} n
  l=${l//,/ }; l=${l//=/ }
  # 第一个客户端（surge）沿用链路名，后加的客户端追加后缀，已有 Surge 配置不受影响
  [ -n "$k" ] && [ "$k" != surge ] && l="$l-$k"
  echo "$l"
}

surge_proxies() { # [Proxy] 行
  local c=$1 exit k
  exit=$(last_of "${CV[$c.C_NODES]}")
  if [ "${CV[$c.C_SVC]}" = wg ]; then
    for k in $(client_list "$c"); do echo "$(proxy_name "$c" "$k") = wireguard, section-name = wgr-$c-$k"; done
  else
    echo "$(proxy_name "$c") = ss, $(chain_host "$c"), $(chain_port "$c"), encrypt-method=${NV[$exit.N_SS_METHOD]}, password=${NV[$exit.N_SS_KEY]}, udp-relay=true"
  fi
}
surge_sections() { # [WireGuard xxx] 段
  local c=$1 exit k
  [ "${CV[$c.C_SVC]}" = wg ] || return 0
  exit=$(last_of "${CV[$c.C_NODES]}")
  for k in $(client_list "$c"); do
    client_load "$c" "$k"
    cat <<EOF
[WireGuard wgr-$c-$k]
private-key = $K_PRIV
self-ip = $K_IP
dns-server = ${CV[$c.C_DNS]:-1.1.1.1, 8.8.8.8}
mtu = ${CV[$c.C_MTU]:-1280}
peer = (public-key = ${NV[$exit.N_EXIT_WG_PUB]}, allowed-ips = "0.0.0.0/0", endpoint = $(chain_host "$c"):$(chain_port "$c"), keepalive = 25, preshared-key = $K_PSK)

EOF
  done
}
surge_snippet() { # 单条链路
  local c=$1
  echo "[Proxy]"; surge_proxies "$c"; echo
  surge_sections "$c"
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

client_wgconf() { # 标准 WireGuard 客户端配置
  local c=$1 k=$2 exit; exit=$(last_of "${CV[$c.C_NODES]}")
  client_load "$c" "$k"
  cat <<EOF
[Interface]
PrivateKey = $K_PRIV
Address = $K_IP/32
DNS = ${CV[$c.C_DNS]:-1.1.1.1, 8.8.8.8}
MTU = ${CV[$c.C_MTU]:-1280}

[Peer]
PublicKey = ${NV[$exit.N_EXIT_WG_PUB]}
PresharedKey = $K_PSK
AllowedIPs = 0.0.0.0/0
Endpoint = $(chain_host "$c"):$(chain_port "$c")
PersistentKeepalive = 25
EOF
}
ss_uri() {
  local c=$1 exit pw; exit=$(last_of "${CV[$c.C_NODES]}")
  pw=$(printf '%s' "${NV[$exit.N_SS_KEY]}" | sed 's/+/%2B/g; s#/#%2F#g; s/=/%3D/g')
  echo "ss://${NV[$exit.N_SS_METHOD]}:${pw}@$(chain_host "$c"):$(chain_port "$c")#$(proxy_name "$c" | sed 's/ /%20/g')"
}

write_outputs() {
  mkdir -p "$CTL/output"; chmod 700 "$CTL/output"
  surge_full > "$CTL/output/surge.conf"
  local c k
  for c in "${CHAINS[@]}"; do
    [ -n "${CHAIN_ERR[$c]}" ] && continue
    [ "${CV[$c.C_SVC]}" = wg ] || continue
    for k in $(client_list "$c"); do client_wgconf "$c" "$k" > "$CTL/output/$c-$k.conf"; done
  done
  chmod 600 "$CTL/output"/* 2>/dev/null
}

# ============================================================
#  控制端：展示（节点表 / 拓扑图）
# ============================================================
mode_label() { case $1 in local) echo "本机" ;; ssh) echo "SSH" ;; *) echo "手动" ;; esac; }

print_nodes() {
  if [ ${#NODES[@]} -eq 0 ]; then echo "  ${DIM}（暂无节点）${RST}"; return; fi
  printf '  %s%s%s%s%s%s%s\n' "$BLD" "$(pad ID 4)" "$(pad 名称 12)" "$(pad 管理 7)" "$(pad 公网入口 22)" "$(pad WireGuard 13)" "落地服务$RST"
  local n wg ex pub
  for n in "${NODES[@]}"; do
    pub=${NV[$n.N_PUB]:-${DIM}无公网入口${RST}}
    [ "${NV[$n.N_WG]}" = 1 ] && wg="${GRN}✓${RST} :${NV[$n.N_WG_PORT]}" || wg="${DIM}✗ 不部署${RST}"
    ex=""
    [ "${NV[$n.N_EXIT_WG]}" = 1 ] && ex+="WG:${NV[$n.N_EXIT_WG_PORT]} "
    [ "${NV[$n.N_EXIT_SS]}" = 1 ] && ex+="SS:${NV[$n.N_SS_PORT]}"
    printf '  %s%s%s%s%s%s\n' "$(pad "${NV[$n.N_ID]}" 4)" "$(pad "$n" 12)" "$(pad "$(mode_label "${NV[$n.N_MODE]}")" 7)" \
      "$(pad "$pub" 22)" "$(pad "$wg" 13)" "${ex:-${DIM}-${RST}}"
  done
}

chain_path_plain() { # 链路示意图（静态）
  local c=$1 ns hs j s
  read -ra ns <<<"${CV[$c.C_NODES]}"; read -ra hs <<<"${CV[$c.C_HOPS]}"
  s="${DIM}Surge${RST} ─► ${BLD}${ns[0]}${RST}"
  for ((j = 0; j < ${#hs[@]}; j++)); do
    if [ "${hs[j]}" = wg ]; then s+=" ${GRN}══WG══►${RST} "; else s+=" ${CYN}──直转──►${RST} "; fi
    s+="${BLD}${ns[j+1]}${RST}"
  done
  s+=" ⇒ 🌐"
  echo "$s"
}

print_chains() {
  if [ ${#CHAINS[@]} -eq 0 ]; then echo "  ${DIM}（暂无链路）${RST}"; return; fi
  local c i=1
  for c in "${CHAINS[@]}"; do
    printf '  %s %s  %s[%s]%s  客户端连接 %s\n' "${BLD}$i)${RST}" "${BLD}$(proxy_name "$c")${RST}" "$MAG" "$(svc_label "${CV[$c.C_SVC]}")" "$RST" "$(chain_host "$c"):$(chain_port "$c")"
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
  echo "${DIM}图例：══WG══► WireGuard 加密隧道（可穿透无公网入口机器）  ──直转──► iptables 直接转发（零额外开销）${RST}"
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

ask_exit() { # 设置 N_EXIT_*
  echo "  是否作为${BLD}落地机${RST}（流量最终从这台机器出去）？"
  echo "   1) 否，仅做入口/中转"
  echo "   2) WireGuard 落地（Surge 原生 WireGuard，UDP）"
  echo "   3) Shadowsocks 2022 落地（TCP+UDP，跨境公网更稳）"
  echo "   4) 两者都提供"
  local m d=1
  [ "${N_EXIT_WG:-0}" = 1 ] && d=2; [ "${N_EXIT_SS:-0}" = 1 ] && d=3
  [ "${N_EXIT_WG:-0}" = 1 ] && [ "${N_EXIT_SS:-0}" = 1 ] && d=4
  ask m "请选择" "$d"
  local wgp=""; [ "${N_WG:-0}" = 1 ] && wgp=${N_WG_PORT}
  case $m in 2|4) N_EXIT_WG=1 ;; *) N_EXIT_WG=0 ;; esac
  case $m in 3|4) N_EXIT_SS=1 ;; *) N_EXIT_SS=0 ;; esac
  if [ "$N_EXIT_WG" = 1 ]; then
    ask_port N_EXIT_WG_PORT "WireGuard 落地监听 UDP 端口" "${N_EXIT_WG_PORT:-51821}" "${N_SSH_PORT:-22}" $wgp
    if [ -z "$N_EXIT_WG_PRIV" ]; then N_EXIT_WG_PRIV=$(wg genkey); N_EXIT_WG_PUB=$(printf '%s' "$N_EXIT_WG_PRIV" | wg pubkey); fi
  fi
  if [ "$N_EXIT_SS" = 1 ]; then
    ask_port N_SS_PORT "Shadowsocks 2022 监听端口" "${N_SS_PORT:-$(rand_port)}" "${N_SSH_PORT:-22}" $wgp ${N_EXIT_WG_PORT:+$N_EXIT_WG_PORT}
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
}

ask_wg() {
  local d=y; [ "${N_WG:-1}" = 0 ] && d=n
  if [ -z "$N_PUB" ]; then
    info "该机器没有公网入口，必须通过 WireGuard 主动连出去与其他机器组网，已自动开启 WireGuard"
    N_WG=1
  elif yesno "在该机器部署 WireGuard？（用于机器之间建立加密隧道；选否则只能使用 iptables 直转）" "$d"; then
    N_WG=1
  else
    N_WG=0
  fi
  if [ "$N_WG" = 1 ]; then
    ask_port N_WG_PORT "WireGuard 骨干隧道监听 UDP 端口" "${N_WG_PORT:-51820}" "${N_SSH_PORT:-22}"
    if [ -z "$N_WG_PRIV" ]; then N_WG_PRIV=$(wg genkey); N_WG_PUB=$(printf '%s' "$N_WG_PRIV" | wg pubkey); fi
    N_MTU=${N_MTU:-1420}
  fi
}

ask_ssh() {
  local a
  ask N_SSH_HOST "SSH 地址（IP/域名）" "$N_SSH_HOST"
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
  echo "   2) 远程机器，通过 SSH 一键管理（推荐）"
  echo "   3) 远程机器，控制端无法 SSH 连接 —— 生成命令到该机手动粘贴"
  d=2; [ $has_local = 0 ] && [ ${#NODES[@]} -eq 0 ] && d=1
  ask m "请选择" "$d"
  [ "$m" = 1 ] && [ $has_local = 1 ] && m=2
  local detected=""
  case $m in
    1) N_MODE=local; N_SSH_PORT=$(ss -tlnp 2>/dev/null | awk '/sshd/{split($4,a,":"); print a[length(a)]; exit}')
       info "正在检测本机公网 IPv4..."; detected=$(detect_pub_local) ;;
    3) N_MODE=manual ;;
    *) N_MODE=ssh; ask_ssh
       NV[$N_NAME.N_SSH_HOST]=$N_SSH_HOST; NV[$N_NAME.N_SSH_PORT]=$N_SSH_PORT; NV[$N_NAME.N_SSH_USER]=$N_SSH_USER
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
  ask_wg
  ask_exit
  node_save; mark_dirty
  load_all
  ok "已添加节点 ${BLD}$N_NAME${RST}"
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
  echo "   1) SSH 连接信息   2) 公网入站地址   3) WireGuard 开关/端口   4) 落地服务   5) 骨干隧道 MTU（当前 ${N_MTU:-1420}）"
  local m; ask m "要修改哪一项" 2
  case $m in
    1) [ "$N_MODE" = local ] && { warn "本机节点无需 SSH"; return; }
       echo "   1) SSH 管理  2) 手动粘贴"; local mm; ask mm "管理方式" "$([ "$N_MODE" = manual ] && echo 2 || echo 1)"
       if [ "$mm" = 2 ]; then N_MODE=manual; else N_MODE=ssh; ask_ssh; fi ;;
    2) ask_pub "$N_PUB"; [ -z "$N_PUB" ] && [ "$N_WG" != 1 ] && { info "无公网入口的机器需开启 WireGuard"; ask_wg; } ;;
    3) ask_wg ;;
    4) ask_exit ;;
    5) local a; ask a "MTU" "${N_MTU:-1420}"; [[ $a =~ ^[0-9]+$ ]] && [ "$a" -ge 1280 ] && [ "$a" -le 1500 ] && N_MTU=$a ;;
    *) return ;;
  esac
  node_save; mark_dirty
  ok "已保存，请到「部署 / 同步」使改动生效"
  report_invalid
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
    if [ "${NV[$n.N_MODE]}" = local ]; then ( uninstall_local ); else node_exec "$n" "$BIN _uninstall" </dev/null; fi
  fi
  for c in "${used[@]}"; do rm -rf "$CTL/chains/$c.env" "$CTL/clients/$c"; done
  rm -f "$CTL/nodes/$n.env" "$CTL/state/$n.hash" "$CTL/forwards/$n.list" "$CTL"/links/"$n"__*.psk "$CTL"/links/*__"$n".psk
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
      ssh) if ssh_test "$n"; then ok "$(pad "$n" 12) SSH 正常 (${NV[$n.N_SSH_USER]}@${NV[$n.N_SSH_HOST]}:${NV[$n.N_SSH_PORT]})"
           else err "$(pad "$n" 12) SSH 失败 (${NV[$n.N_SSH_USER]}@${NV[$n.N_SSH_HOST]}:${NV[$n.N_SSH_PORT]})"; fi ;;
    esac
  done
}

menu_nodes() {
  while :; do
    load_all; cls; title "节点管理"; echo; print_nodes; echo
    echo "  1) 添加节点        2) 编辑节点        3) 删除节点"
    echo "  4) 配置 SSH 免密   5) 测试全部连接    0) 返回"
    local m; ask m "请选择" 0
    case $m in
      1) node_add; pause ;; 2) node_edit; pause ;; 3) node_delete; pause ;;
      4) node_ssh_menu; pause ;; 5) node_test_all; pause ;; *) return ;;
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
  local svc=""
  if [ "${NV[$exit.N_EXIT_WG]}" = 1 ] && [ "${NV[$exit.N_EXIT_SS]}" = 1 ]; then
    echo "  落地 $exit 同时提供两种服务：1) WireGuard  2) Shadowsocks 2022"
    local m; ask m "该链路使用" 1; [ "$m" = 2 ] && svc=ss || svc=wg
  elif [ "${NV[$exit.N_EXIT_WG]}" = 1 ]; then svc=wg
  elif [ "${NV[$exit.N_EXIT_SS]}" = 1 ]; then svc=ss
  else err "最后一个节点 $exit 未开启落地服务。请先在「节点管理 → 编辑节点 → 落地服务」开启"; return 1; fi
  # 每一跳的传输方式
  local hs=() j a b okw okd m
  for ((j = 0; j < k; j++)); do
    a=${ns[j]}; b=${ns[j+1]}
    hop_ok "$a" "$b" wg && okw=1 || okw=0
    hop_ok "$a" "$b" direct && okd=1 || okd=0
    if [ $okw = 1 ] && [ $okd = 1 ]; then
      echo "  第 $((j + 1)) 跳 ${BLD}$a → $b${RST}："
      echo "     1) WireGuard 隧道（加密 + 抗 NAT，推荐跨境/公网段）"
      echo "     2) iptables 直接转发（无额外开销，适合 IX/专线内网段）"
      ask m "选择" 1; [ "$m" = 2 ] && hs+=(direct) || hs+=(wg)
    elif [ $okw = 1 ]; then
      info "第 $((j + 1)) 跳 $a → $b：$b 无公网入口，自动使用 WireGuard 隧道（由 $b 主动连接 $a）"; hs+=(wg)
    elif [ $okd = 1 ]; then
      info "第 $((j + 1)) 跳 $a → $b：未同时启用 WireGuard，自动使用 iptables 直转"; hs+=(direct)
    else
      err "第 $((j + 1)) 跳 $a → $b 无法连通：$b 没有公网入口，且两端未同时启用 WireGuard（或两端都没有公网入口）"
      return 1
    fi
  done
  # 名称/端口
  kv_clear $CHAIN_KEYS
  local name; name=$(IFS=-; echo "${ns[*]}"); name=${name:0:24}
  local base=$name i=2; while chain_exists "$name"; do name="$base-$i"; i=$((i + 1)); done
  C_NAME=$name; C_NODES="${ns[*]}"; C_HOPS="${hs[*]}"; C_SVC=$svc
  if [ $k -gt 0 ]; then
    local pexcl=()
    for n in "${ns[@]}"; do pexcl+=("${NV[$n.N_SSH_PORT]:-22}"); [ "${NV[$n.N_WG]}" = 1 ] && pexcl+=("${NV[$n.N_WG_PORT]}")
      [ "${NV[$n.N_EXIT_WG]}" = 1 ] && pexcl+=("${NV[$n.N_EXIT_WG_PORT]}"); [ "${NV[$n.N_EXIT_SS]}" = 1 ] && pexcl+=("${NV[$n.N_SS_PORT]}"); done
    local dp; dp=$(free_port 30001)
    ask_port C_PORT "入口监听端口（Surge 连接 $entry 的端口，中转机也使用此端口）" "$dp" "${pexcl[@]}"
  fi
  ask C_LABEL "在 Surge 中显示的节点名（可中文/emoji）" "$name"
  C_LABEL=${C_LABEL//\'/}
  if [ "$svc" = wg ]; then C_DNS="1.1.1.1, 8.8.8.8"; C_MTU=1280; fi
  # 预览
  CV[$C_NAME.C_NODES]=$C_NODES; CV[$C_NAME.C_HOPS]=$C_HOPS; CV[$C_NAME.C_SVC]=$C_SVC; CV[$C_NAME.C_PORT]=$C_PORT; CV[$C_NAME.C_LABEL]=$C_LABEL
  echo; echo "  预览：$(chain_path_plain "$C_NAME")"
  echo "  落地服务：$(svc_label "$svc")   Surge 连接地址：${NV[$entry.N_PUB]}:$(chain_port "$C_NAME")"
  yesno "确认创建？" y || return 1
  chain_save
  local newc=$C_NAME
  CHAINS+=("$newc")
  [ "$svc" = wg ] && client_create "$newc" surge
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
  [ "$C_SVC" = wg ] && echo "   3) 客户端 DNS（当前 $C_DNS）     4) 客户端 MTU（当前 $C_MTU）"
  local m a; ask m "修改哪一项" 1
  case $m in
    1) ask C_LABEL "显示名称" "${C_LABEL:-$C_NAME}"; C_LABEL=${C_LABEL//\'/} ;;
    2) ask a "连接地址（留空恢复为入口公网地址）" "$C_ENTRY_ADDR"; C_ENTRY_ADDR=$a ;;
    3) ask C_DNS "DNS" "$C_DNS" ;;
    4) ask a "MTU" "$C_MTU"; [[ $a =~ ^[0-9]+$ ]] && C_MTU=$a ;;
    *) return ;;
  esac
  chain_save; ok "已保存（仅影响客户端配置，无需重新部署）"
}

chain_client_add() {
  load_all; title "为链路添加 WireGuard 客户端"
  echo "  ${DIM}同一份 WireGuard 配置不能在多台设备同时使用，iPhone、Mac 请各建一个客户端。${RST}"
  chain_pick "选择链路" || return
  [ "${CV[$PICKED.C_SVC]}" = wg ] || { warn "SS2022 链路无需单独客户端，多设备可共用同一配置"; return; }
  echo "  现有客户端：$(client_list "$PICKED" | tr '\n' ' ')"
  local k; ask k "新客户端名称（如 iphone、mac）"
  valid_name "$k" || { err "名称无效"; return; }
  [ -f "$CTL/clients/$PICKED/$k.env" ] && { err "已存在"; return; }
  client_create "$PICKED" "$k" && { mark_dirty; ok "已添加客户端 $k，需同步落地机后生效"; }
}

chain_client_del() {
  load_all; title "删除 WireGuard 客户端"
  chain_pick "选择链路" || return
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
    echo "  1) 新建链路      2) 删除链路      3) 修改名称/地址/DNS"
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
  [ "${NV[$n.N_EXIT_WG]}" = 1 ] && excl+=("${NV[$n.N_EXIT_WG_PORT]}")
  [ "${NV[$n.N_EXIT_SS]}" = 1 ] && excl+=("${NV[$n.N_SS_PORT]}")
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
    local n st
    for n in "${NODES[@]}"; do
      st=$(node_sync_state "$n")
      case $st in
        synced)  [ "${NV[$n.N_MODE]}" = manual ] && st="${GRN}● 已导出命令${RST} ${DIM}(请确认已在该机执行)${RST}" || st="${GRN}● 已同步${RST}" ;;
        pending) st="${YLW}● 有改动待同步${RST}" ;;
        *)       st="${RED}● 从未部署${RST}" ;;
      esac
      printf '  %s%s%s%s\n' "$(pad "${NV[$n.N_ID]}" 4)" "$(pad "$n" 12)" "$(pad "$(mode_label "${NV[$n.N_MODE]}")" 7)" "$st"
    done
    [ ${#NODES[@]} -eq 0 ] && echo "  ${DIM}（暂无节点）${RST}"
    echo
    echo "  1) 一键同步全部节点（推荐）"
    echo "  2) 只同步某一台节点"
    echo "  3) 导出某节点的手动部署命令（用于控制端无法 SSH 的机器）"
    echo "  0) 返回"
    local m; ask m "请选择" 1
    case $m in
      1) if deploy_all; then rm -f "$CTL/state/dirty"; write_outputs; echo; ok "全部完成！到「Surge 配置」查看客户端配置"; fi; pause ;;
      2) node_pick "选择节点" && deploy_node "$PICKED"; write_outputs; pause ;;
      3) node_pick "选择节点" && {
           local tmp; tmp=$(mktemp -d); compile_node "$PICKED" "$tmp/b"
           echo; echo "在 ${BLD}$PICKED${RST} 上以 root 执行："; echo; echo "${GRN}$(manual_command "$tmp/b")${RST}"; echo
           mkdir -p "$CTL/state"; bundle_hash "$tmp/b" > "$CTL/state/$PICKED.hash"; rm -rf "$tmp"; }
         pause ;;
      *) return ;;
    esac
  done
}

menu_surge() {
  while :; do
    load_all; cls; title "Surge 配置 / 客户端导出"; echo; print_chains; echo
    echo "  1) 显示完整 Surge 配置文件（可直接导入）"
    echo "  2) 显示某条链路的配置片段"
    echo "  3) 导出标准 WireGuard 配置 + 二维码（其他客户端用）"
    echo "  4) 显示 SS2022 分享链接 ss://"
    echo "  0) 返回"
    local m; ask m "请选择" 1
    case $m in
      1) write_outputs; cls; cat "$CTL/output/surge.conf"; hr
         ok "已保存到 $CTL/output/surge.conf"
         info "导入方法：复制上方内容 → Surge「配置」→「新建空配置」/ 编辑文本 → 粘贴保存；或只复制 [Proxy] 与 [WireGuard ...] 段到你现有的配置中"
         pause ;;
      2) chain_pick "选择链路" && { echo; surge_snippet "$PICKED"; hr; }; pause ;;
      3) chain_pick "选择链路" && {
           if [ "${CV[$PICKED.C_SVC]}" != wg ]; then warn "该链路是 SS2022"; else
             local k; for k in $(client_list "$PICKED"); do
               echo; echo "${BLD}# 客户端 $k${RST}"; client_wgconf "$PICKED" "$k"
               if has qrencode || pkg_install qrencode >/dev/null 2>&1; then client_wgconf "$PICKED" "$k" | qrencode -t ansiutf8; fi
             done
           fi; }
         pause ;;
      4) chain_pick "选择链路" && { [ "${CV[$PICKED.C_SVC]}" = ss ] && { echo; ss_uri "$PICKED"; echo; } || warn "该链路不是 SS2022"; }; pause ;;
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
        RULES)  S[$n.rules]=$a ;;
        PEER)   S[$n.peer.$a.$b]="$c $e $f $g" ;;
        FWD)    S[$n.fwd.$a]="$b $c" ;;
        PING)   S[$n.ping.$a]=$b ;;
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
      [ -n "${S[$n.if.wgc0]}" ] && { [ "${S[$n.if.wgc0]}" = up ] && comp+="${GRN}落地WG✓${RST} " || comp+="${RED}落地WG✗${RST} "; }
      [ -n "${S[$n.svc.ss]}" ] && { [ "${S[$n.svc.ss]}" = up ] && comp+="${GRN}SS✓${RST} " || comp+="${RED}SS✗${RST} "; }
      [ "${S[$n.rules]}" = ok ] && comp+="${GRN}转发✓${RST} "
      [ "${S[$n.rules]}" = missing ] && comp+="${RED}转发规则丢失${RST} "
      [ "${S[$n.ver]}" != "$VERSION" ] && comp+="${YLW}(脚本 v${S[$n.ver]}，建议同步)${RST}"
      printf '  %s%s%s%s%s%s\n' "$(pad "$n" 12)" "$(pad "$st" 10)" "$(pad "${S[$n.load]}" 7)" "$(pad "${S[$n.mem]}%" 6)" \
        "$(pad "$(fmt_uptime "${S[$n.up]}")" 10)" "${comp:-${DIM}未部署${RST}}"
    elif [ -n "${S[$n.manual]}" ]; then
      printf '  %s%s%s\n' "$(pad "$n" 12)" "$(pad "${YLW}● 手动${RST}" 10)" "${DIM}手动节点无法远程采集，以下由相邻节点视角判断${RST}"
    else
      printf '  %s%s%s\n' "$(pad "$n" 12)" "$(pad "${RED}● 离线${RST}" 10)" "${DIM}SSH 无法连接或未部署${RST}"
    fi
  done

  # ---- 骨干隧道 ----
  local c ns hs j a b k pairs=() p seen=" "
  for c in "${CHAINS[@]}"; do
    [ -n "${CHAIN_ERR[$c]}" ] && continue
    read -ra ns <<<"${CV[$c.C_NODES]}"; read -ra hs <<<"${CV[$c.C_HOPS]}"
    for ((j = 0; j < ${#hs[@]}; j++)); do
      [ "${hs[j]}" = wg ] || continue
      p="${ns[j]} ${ns[j+1]}"
      [[ $seen == *" ${ns[j]}~${ns[j+1]} "* || $seen == *" ${ns[j+1]}~${ns[j]} "* ]] && continue
      seen+="${ns[j]}~${ns[j+1]} "; pairs+=("$p")
    done
  done
  if [ ${#pairs[@]} -gt 0 ]; then
    echo; echo "${BLD}▌WireGuard 骨干隧道${RST}"
    local obs other info hsv rx tx ep stt lat
    for p in "${pairs[@]}"; do
      read -r a b <<<"$p"
      obs=""; other=""
      if [ -n "${S[$a.ok]}" ]; then obs=$a; other=$b; elif [ -n "${S[$b.ok]}" ]; then obs=$b; other=$a; fi
      lat=${S[$a.ping.$(bb_ip "$b")]:-${S[$b.ping.$(bb_ip "$a")]}}
      if [ -z "$obs" ]; then
        printf '  %s %s\n' "$(pad "$a ⇄ $b" 20)" "${DIM}两端都无法采集${RST}"; continue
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
      printf '  %s%s %s  ↑ %s  ↓ %s  延迟 %s\n' "$(pad "$a ⇄ $b" 20)" "$(pad "$stt" 11)" \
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
    printf '  %s  %s[%s]%s  %s%s:%s%s\n' "${BLD}$(proxy_name "$c")${RST}" "$MAG" "$(svc_label "${CV[$c.C_SVC]}")" "$RST" "$DIM" "$(chain_host "$c")" "$(chain_port "$c")" "$RST"
    if [ -n "${CHAIN_ERR[$c]}" ]; then echo "     ${RED}⚠ 链路无效：${CHAIN_ERR[$c]}${RST}"; continue; fi
    local line="     ${DIM}Surge${RST} ─► ${BLD}$entry${RST}"
    for ((j = 0; j < k; j++)); do
      a=${ns[j]}; b=${ns[j+1]}
      if [ "${hs[j]}" = wg ]; then
        tgt=$(bb_ip "$b")
        read -r hsv2 _ <<<"${S[$a.peer.wgr0.${NV[$b.N_WG_PUB]}]:-${S[$b.peer.wgr0.${NV[$a.N_WG_PUB]}]:-0}}"
        if [ "$(hs_state "${hsv2:-0}" "$now")" = dead ]; then seg="${RED}══WG ✗══►${RST}"
        else seg="${GRN}══WG${RST} $(lat_str "${S[$a.ping.$tgt]}") ${GRN}══►${RST}"; fi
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
    elif [ "${CV[$c.C_SVC]}" = wg ] && [ -n "${S[$exit.ok]}" ]; then
      up=0; dn=0
      for cl in $(client_list "$c"); do
        client_load "$c" "$cl"; read -r _ rx tx _ <<<"${S[$exit.peer.wgc0.$K_PUB]:-0 0 0 -}"
        up=$((up + ${rx:-0})); dn=$((dn + ${tx:-0}))
      done
    fi
    if [ -n "$up" ]; then
      speed_of "chain:$c" "$up" "$dn"
      printf '     累计 %s  %s    实时 %s\n' "${GRN}↑ $(human "$up")${RST}" "${CYN}↓ $(human "$dn")${RST}" "$_SPEED"
    else
      echo "     ${DIM}流量：入口节点 $entry 未采集到数据${RST}"
    fi
    # 客户端
    if [ "${CV[$c.C_SVC]}" = wg ]; then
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
    else
      [ -n "${S[$exit.svc.ss]}" ] && echo "     落地 SS2022：$([ "${S[$exit.svc.ss]}" = up ] && echo "${GRN}运行中${RST}" || echo "${RED}未运行${RST}")"
    fi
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
#  工具箱
# ============================================================
menu_tools() {
  while :; do
    load_all; cls; title "工具箱"
    echo "  1) 为全部节点开启 BBR 拥塞控制"
    echo "  2) 查看某节点诊断信息（wg show / iptables / 服务状态）"
    echo "  3) 从某台服务器卸载已部署的组件（保留控制端记录）"
    echo "  4) 备份控制端数据（迁移控制端用）"
    echo "  5) 更新脚本到最新版"
    echo "  6) 彻底卸载本机（含控制端数据）"
    echo "  0) 返回"
    local m n; ask m "请选择" 0
    case $m in
      1) for n in "${NODES[@]}"; do
           printf '%s ' "${BLD}$n:${RST}"
           if [ "${NV[$n.N_MODE]}" = local ]; then bash -c "$BBR_CMD"; elif [ "${NV[$n.N_MODE]}" = ssh ]; then rsh "$n" "$BBR_CMD" </dev/null || err "失败"
           else echo; info "手动节点请执行: $BBR_CMD"; fi
         done; pause ;;
      2) node_pick "选择节点" && { if [ "${NV[$PICKED.N_MODE]}" = local ]; then diag_local; else node_exec "$PICKED" "$BIN _diag" </dev/null; fi; }; pause ;;
      3) node_pick "选择节点" && yesno "确认卸载 $PICKED 上的 WireGuard/转发/落地服务？" n && {
           if [ "${NV[$PICKED.N_MODE]}" = local ]; then ( uninstall_local ); else node_exec "$PICKED" "$BIN _uninstall" </dev/null; fi
           rm -f "$CTL/state/$PICKED.hash"; }; pause ;;
      4) local fbk="/root/wgrelay-backup-$(date +%Y%m%d-%H%M%S).tar.gz"
         tar -C "$BASE" -czf "$fbk" ctl && chmod 600 "$fbk" && ok "已备份到 $fbk（含私钥，请妥善保管）"
         info "在新控制端恢复：mkdir -p $BASE && tar -C $BASE -xzf 备份文件，然后运行 wgr"; pause ;;
      5) do_update; pause ;;
      6) yesno "确认彻底卸载本机 WireGuard-Relay（包括控制端拓扑数据）？" n && { uninstall_local all; exit 0; }; pause ;;
      *) return ;;
    esac
  done
}

do_update() {
  local tmp; tmp=$(mktemp)
  if curl -fsSL --connect-timeout 15 "${GH_PROXY}${RAW_URL}" -o "$tmp" && grep -q "WireGuard-Relay" "$tmp"; then
    local nv; nv=$(sed -n 's/^VERSION="\(.*\)"/\1/p' "$tmp" | head -1)
    chmod 755 "$tmp"; mv -f "$tmp" "$BIN"
    ok "已更新到 v$nv。远程节点会在下次「同步」时自动更新脚本"
  else
    rm -f "$tmp"; err "下载失败（可设置 WGR_GH_PROXY 加速前缀后重试）"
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
   • ${BLD}落地机${RST}：流量最终出口（海外 VPS），提供 WireGuard 或 Shadowsocks 2022 服务

  ${BLD}每一跳可以选${RST}
   ${GRN}══WG══►${RST} WireGuard 隧道：加密、抗 NAT，可连无公网入口的机器
   ${CYN}──直转──►${RST} iptables 直转：零开销，适合 IX/专线内网

  ${DIM}例：Surge → 国内入口 ══WG══► IX 机 ──直转──► 日本落地 ⇒ 互联网${RST}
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
      rm -f "$CTL/state/dirty"; write_outputs
      echo; ok "${BLD}部署完成！${RST}"
      echo; echo "${BLD}你的 Surge 配置片段：${RST}"; hr
      load_all; local c
      for c in "${CHAINS[@]}"; do [ -z "${CHAIN_ERR[$c]}" ] && surge_snippet "$c"; done
      hr
      info "完整 Surge 配置文件：$CTL/output/surge.conf（主菜单 5 可随时查看）"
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
  need_cmds wg:wireguard-tools ssh:ssh curl:curl tar:tar base64:coreutils md5sum:coreutils || die "依赖安装失败"
  self_install >/dev/null 2>&1
  mkdir -p "$CTL"/{nodes,chains,clients,forwards,links,state,output}; chmod 700 "$CTL"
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
    echo "  ${BLD}7)${RST} 拓扑总览"
    echo "  ${BLD}8)${RST} 普通端口转发（单机 iptables 转发 / DDNS）"
    echo "  ${BLD}9)${RST} 工具箱（BBR · 诊断 · 卸载 · 备份 · 更新）"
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
      7) show_topology; pause ;;
      8) menu_forwards ;;
      9) menu_tools ;;
      0|q) exit 0 ;;
    esac
  done
}

menu_node_only() {
  while :; do
    load_node_env; cls; banner; echo
    echo "  本机是 ${BLD}节点 $NODE_NAME${RST}（由控制端管理）"; hr
    echo "  1) 查看本机状态"
    echo "  2) 重新应用配置"
    echo "  3) 诊断信息"
    echo "  4) 将本机升级为控制端（新建组网）"
    echo "  5) 卸载本机节点"
    echo "  0) 退出"
    local m; ask m "请选择" 1
    case $m in
      1) status_local | node_status_pretty; pause ;;
      2) apply_local; pause ;;
      3) diag_local; pause ;;
      4) ctl_prepare; menu_main ;;
      5) yesno "确认卸载？" n && { uninstall_local all; exit 0; } ;;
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
      PEER) echo "  $a 对端 ${b:0:10}… 握手 $(fmt_ago "$c" "$now")  ↓ $(human "$e")  ↑ $(human "$f")  $g" ;;
      FWD) echo "转发 $a  ↑ $(human "$b")  ↓ $(human "$c")" ;;
      PING) echo "下一跳 $a 延迟 $(lat_str "$b")" ;;
    esac
  done
}

first_run() {
  cls; banner; echo
  echo "  欢迎使用！请选择本机的角色："; hr
  echo "  1) ${BLD}控制端${RST}：在本机创建并管理组网（推荐在入口机或任意一台 VPS 上运行）"
  echo "     本机可同时作为节点，其他机器通过 SSH 一键部署"
  echo "  2) ${BLD}仅作为节点${RST}：等待控制端通过 SSH 推送，或粘贴控制端导出的命令"
  echo "  0) 退出"
  local m; ask m "请选择" 1
  case $m in
    1) ctl_prepare; wizard; pause; menu_main ;;
    2) need_root; self_install
       ok "已安装 $BIN。请在控制端添加本机（SSH 或手动模式），并执行部署。"
       info "如控制端选择了手动模式，把控制端导出的整行命令粘贴到这里执行即可。" ;;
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
  surge             输出完整 Surge 配置
  topo              拓扑总览
  export <节点>     导出手动部署命令
  bbr               为全部节点开启 BBR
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
    version|-v|--version) echo "WireGuard-Relay v$VERSION" ;;
    help|-h|--help) usage ;;
    status)  ctl_prepare; if [ "${2:-}" = --once ]; then dashboard 5 1; else dashboard "${2:-5}"; fi ;;
    deploy)  ctl_prepare; load_all
             if [ -n "${2:-}" ]; then node_exists "$2" || die "节点 $2 不存在"; deploy_node "$2"
             else deploy_all && rm -f "$CTL/state/dirty"; fi
             load_all; write_outputs ;;
    surge)   ctl_prepare; load_all; surge_full ;;
    topo)    ctl_prepare; show_topology ;;
    export)  ctl_prepare; load_all; node_exists "${2:-}" || die "用法: wgr export <节点>"
             local tmp; tmp=$(mktemp -d); compile_node "$2" "$tmp/b"; manual_command "$tmp/b"; rm -rf "$tmp" ;;
    bbr)     ctl_prepare; load_all; local n
             for n in "${NODES[@]}"; do printf '%s ' "$n:"; node_exec "$n" "$BBR_CMD" </dev/null; done ;;
    update)  need_root; do_update ;;
    uninstall) uninstall_local all ;;
    "")
      need_root
      if [ -d "$CTL/nodes" ]; then ctl_prepare; menu_main
      elif [ -f "$NODE_DIR/node.env" ]; then self_install >/dev/null 2>&1; menu_node_only
      else first_run; fi ;;
    *) usage; exit 1 ;;
  esac
}

main "$@"
