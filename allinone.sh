#!/bin/sh
# shellcheck shell=bash
export PATH=$PATH:/usr/local/bin:/usr/bin:/bin:/usr/local/sbin:/usr/sbin:/sbin
ACTION="${1:-}"
VPS_MODE="1"
NAT_SUB_PORT=""
SCRIPT_VERSION="202701020001"
SCRIPT_UPDATE_URL="https://raw.githubusercontent.com/niubuniu/allinone-proxy/refs/heads/main/allinone.sh"
if [ -z "$BASH_VERSION" ]; then
if command -v bash >/dev/null 2>&1; then
exec bash "$0" "$@"
fi
if command -v apk >/dev/null 2>&1; then
apk add --no-cache bash >/dev/null 2>&1
elif command -v apt-get >/dev/null 2>&1; then
apt-get update >/dev/null 2>&1 && apt-get install -y bash >/dev/null 2>&1
fi
if command -v bash >/dev/null 2>&1; then
exec bash "$0" "$@"
fi
echo -e "\033[0;31m错误：未找到 bash，无法运行本脚本。\033[0m"
exit 1
fi
if [ "$(id -u)" -ne 0 ]; then
echo -e "\033[0;31m错误：必须以 root 权限运行本脚本。\033[0m"
echo -e "\033[1;33m请使用: sudo bash $0 $ACTION\033[0m"
if command -v sudo >/dev/null 2>&1; then
echo -e "\033[0;36m正在尝试通过 sudo 重新执行...\033[0m"
exec sudo bash "$0" "$@"
fi
exit 1
fi
GREEN='\033[0;32m'
CYAN='\033[0;36m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
BOLD='\033[1m'
DIM='\033[38;5;238m'
WHITE='\033[1;37m'
NC='\033[0m'
function show_progress() {
local pct=$1
local msg="$2"
local width=32
local filled=$((pct * width / 100))
local empty=$((width - filled))
local bar_filled=""
local bar_empty=""
if [ $filled -gt 0 ]; then
bar_filled=$(printf "%${filled}s" | tr ' ' '=')
fi
if [ $empty -gt 0 ]; then
bar_empty=$(printf "%${empty}s" | tr ' ' '.')
fi
printf "\r\033[K${CYAN}[${GREEN}${bar_filled}${NC}${bar_empty}${CYAN}] ${YELLOW}%3d%%${NC} - %s" "$pct" "$msg"
}
function pause_any_key() {
local msg="${1:-按任意键返回主菜单...}"
local _pause_key=""
echo ""
if [ -t 0 ]; then
read -n 1 -s -r -p "$msg" _pause_key
else
read -r _pause_key 2>/dev/null || true
fi
echo ""
}
function ui_rule() {
local color="${1:-$CYAN}"
local width="${2:-64}"
local left="${3:-}"
local right="${4:-}"
local inner=$((width - ${#left} - ${#right}))
if [ "$inner" -lt 1 ]; then
inner=1
fi
local line=""
printf -v line '%*s' "$inner" ''
line="${line// /─}"
echo -e "  ${color}${left}${line}${right}${NC}"
}
function ui_section() {
local title="$1"
echo -e "  ${CYAN}${BOLD}▸ ${title}${NC}"
}
function ui_title() {
local title="$1"
echo -e "  ${CYAN}${BOLD}◆${NC}  ${WHITE}${BOLD}${title}${NC}"
}
function ui_item() {
local num="$1"
local label="$2"
local desc="${3:-}"
local style="${4:-$GREEN}"
local num_pad=""
printf -v num_pad '%2s' "$num"
if [ -n "$desc" ]; then
echo -e "   ${CYAN}${BOLD}${num_pad}${NC}  ${style}${label}${NC}  ${DIM}· ${desc}${NC}"
else
echo -e "   ${CYAN}${BOLD}${num_pad}${NC}  ${style}${label}${NC}"
fi
}
function select_vps_mode() {
clear
ui_rule "$CYAN" 64
ui_title "代理全协议梭哈部署 - 请选择服务器类型"
ui_rule "$CYAN" 64
echo -e "  1. ${GREEN}独立IP VPS${NC} (有公网入站端口，自动分配直连端口段)"
echo -e "  2. ${GREEN}NAT VPS${NC}    (无公网入站端口，仅保留 Argo + IPv6 节点，手动填写可用端口用于订阅)"
ui_rule "$CYAN" 64
read -p "请输入选项 [1-2，默认 1]: " mode_choice || { echo ""; return; }
mode_choice=${mode_choice:-1}
if [ "$mode_choice" == "2" ]; then
VPS_MODE="2"
local default_nat_port=""
if [ -f "/etc/allinone_sub_port" ]; then
default_nat_port=$(tr -d '\n\r ' < /etc/allinone_sub_port)
fi
local input_port=""
while true; do
if [ -n "$default_nat_port" ]; then
read -p "请输入 NAT VPS 可用端口（用于订阅链接获取）[默认: ${default_nat_port}]: " input_port || { echo ""; return; }
input_port=${input_port:-$default_nat_port}
else
read -p "请输入 NAT VPS 可用端口（用于订阅链接获取, 1-65535）: " input_port || { echo ""; return; }
fi
if [[ "$input_port" =~ ^[0-9]{1,6}$ ]]; then
input_port=$((10#$input_port))
else
input_port=0
fi
if [ "$input_port" -ge 1 ] && [ "$input_port" -le 65535 ]; then
if is_occupied_other_port "$input_port"; then
local occ_detail=""
occ_detail=$(port_occupied_by_other "$input_port" || true)
echo -e "${RED}端口 ${input_port} 已被其他服务占用${occ_detail:+: ${occ_detail}}，请更换 NAT 订阅端口。${NC}"
continue
fi
NAT_SUB_PORT="$input_port"
echo -e "${GREEN}已选择 NAT VPS 模式（仅保留 Argo + IPv6 节点），订阅端口设为: ${NAT_SUB_PORT}${NC}\n"
sleep 0.5
break
fi
echo -e "${RED}端口无效！请输入 1 到 65535 之间的数字端口。${NC}"
done
else
VPS_MODE="1"
NAT_SUB_PORT=""
echo -e "${GREEN}已选择 独立IP VPS 模式，将按原有逻辑自动分配端口...${NC}\n"
sleep 0.5
fi
}
linux_os=("Debian" "Ubuntu" "CentOS" "Fedora" "Alpine")
linux_update=("apt update" "apt update" "yum -y update" "yum -y update" "apk update")
linux_install=("apt -y install" "apt -y install" "yum -y install" "yum -y install" "apk add --no-cache")
linux_extra=("" "" "" "" "bash coreutils")
n=0
OS_NAME=$(grep -i PRETTY_NAME /etc/os-release 2>/dev/null | cut -d \" -f2 | awk '{print $1}')
for i in "${linux_os[@]}"; do
if [ "$i" == "$OS_NAME" ]; then
break
else
n=$((n+1))
fi
done
if [ $n -eq 5 ]; then
n=0
fi
function optimize_network_4k() {
show_progress 2 "正在执行 TCP/UDP 1080P/4K 流媒体、BBR 与 TCP Fast Open (0-RTT) 内核优化..."
modprobe tcp_bbr >/dev/null 2>&1
ulimit -n 1048576 >/dev/null 2>&1
local total_mem_mb
total_mem_mb=$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo 2>/dev/null)
local max_buf=33554432
local def_buf=1048576
if [[ -n "$total_mem_mb" && "$total_mem_mb" -lt 512 ]]; then
max_buf=8388608
def_buf=262144
fi
if [ -w /etc ] && [ -w /proc/sys ]; then
mkdir -p /etc/sysctl.d >/dev/null 2>&1
cat > /etc/sysctl.d/99-allinone-4k.conf <<EOF
# === OneKey Allinone 1080P / 4K Video Streaming & 0-RTT Optimization ===
# 1. BBR 拥塞控制与 FQ 队列调度
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr

# 2. 开启 TCP Fast Open (0-RTT 服务端与客户端双向支持)
net.ipv4.tcp_fastopen = 3

# 3. TCP / UDP 读写缓冲区窗口扩容 (适配 1080P / 4K 60fps 高码率视频流)
net.core.rmem_default = ${def_buf}
net.core.wmem_default = ${def_buf}
net.core.rmem_max = ${max_buf}
net.core.wmem_max = ${max_buf}
net.ipv4.tcp_rmem = 4096 87380 ${max_buf}
net.ipv4.tcp_wmem = 4096 65536 ${max_buf}

# 4. UDP / QUIC (Hysteria2 / TUIC v5 / Juicity) 突发高码率队列防丢包
net.ipv4.udp_rmem_min = 16384
net.ipv4.udp_wmem_min = 16384
net.core.netdev_max_backlog = 16384
net.core.somaxconn = 8192
net.ipv4.tcp_max_syn_backlog = 8192

# 5. 视频暂停恢复防降速 (保持安全默认握手机制，不抢占监听端口段)
net.ipv4.tcp_slow_start_after_idle = 0
EOF
sysctl -p /etc/sysctl.d/99-allinone-4k.conf >/dev/null 2>&1 || sysctl --system >/dev/null 2>&1
fi
}
install_deps() {
local deps=("unzip" "curl" "python3" "openssl" "tar" "jq" "bash")
if [ "$OS_NAME" == "Alpine" ]; then
deps+=("coreutils")
fi
local need_update=0
local need_ca=0
if [ ! -s /etc/ssl/certs/ca-certificates.crt ] && [ ! -s /etc/pki/tls/certs/ca-bundle.crt ]; then
need_ca=1
fi
for dep in "${deps[@]}"; do
if [ -z "$(type -P "$dep")" ]; then
need_update=1
break
fi
done
if [ "$OS_NAME" == "Alpine" ]; then
need_update=1
fi
if [ $need_ca -eq 1 ]; then
need_update=1
fi
if [ $need_update -eq 1 ]; then
show_progress 5 "正在更新系统软件源..."
${linux_update[$n]} >/dev/null 2>&1
local total_deps=${#deps[@]}
local idx=0
for dep in "${deps[@]}"; do
idx=$((idx+1))
local step_pct=$((5 + idx * 7 / total_deps))
if [ -z "$(type -P "$dep")" ]; then
show_progress $step_pct "正在安装依赖组件: ${dep}..."
${linux_install[$n]} "$dep" >/dev/null 2>&1
fi
done
if [ $need_ca -eq 1 ]; then
show_progress 10 "正在安装系统 CA 证书..."
${linux_install[$n]} ca-certificates >/dev/null 2>&1
if command -v update-ca-certificates >/dev/null 2>&1; then
update-ca-certificates >/dev/null 2>&1 || true
fi
fi
if [ "$OS_NAME" == "Alpine" ]; then
show_progress 11 "正在安装 Alpine 兼容组件: coreutils openssl bash iproute2 iptables..."
apk add --no-cache coreutils openssl bash iproute2 iptables ca-certificates >/dev/null 2>&1
update-ca-certificates >/dev/null 2>&1 || true
fi
fi
show_progress 12 "系统基础依赖检查完成"
}
function is_tunnel_iface() {
local dev="$1"
case "$dev" in
wg*|tun*|tap*|utun*|ppp*|tailscale*|zt*|warp*|CloudflareWARP*|cloudflare*|nordlynx*|mihomo*|clash*|sing-box*|singbox*|xray*|v2ray*|proxy*|docker*|br-*|veth*|virbr*|dummy*)
return 0 ;;
esac
if command -v ip >/dev/null 2>&1; then
local link_info=""
link_info=$(ip -d link show dev "$dev" 2>/dev/null | head -n 2)
if printf '%s\n' "$link_info" | grep -qiE 'wireguard|tun[^a-z]|tap[^a-z]|ppp|gre|sit|ipip|vxlan'; then
return 0
fi
fi
return 1
}
function has_native_ipv4() {
local dev=""
if command -v ip >/dev/null 2>&1; then
dev=$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}')
if [ -z "$dev" ]; then
dev=$(ip -4 route show table all 2>/dev/null | awk '$1=="default"{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}')
fi
fi
if [ -z "$dev" ] && [ -r /proc/net/route ]; then
dev=$(awk 'NR>1 && $2=="00000000" {print $1; exit}' /proc/net/route 2>/dev/null)
fi
[ -n "$dev" ] || return 1
if is_tunnel_iface "$dev"; then
return 1
fi
return 0
}
function has_ipv6_route() {
if ! command -v ip >/dev/null 2>&1; then
return 0
fi
local dev=""
dev=$(ip -6 route get 2606:4700:4700::1111 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}')
if [ -z "$dev" ]; then
dev=$(ip -6 route show table all 2>/dev/null | awk '$1=="default"{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}')
fi
[ -n "$dev" ]
}
function get_cloudflared_edge_version() {
local v4="${1:-}"
local v6="${2:-}"
if ! has_native_ipv4; then
if [ -n "$v6" ] || has_ipv6_route; then
echo "6"
return 0
fi
fi
if [ -z "$v4" ] && [ -n "$v6" ]; then
echo "6"
return 0
fi
echo "4"
}
function should_prefer_ipv6_outbound() {
local v6="${1:-}"
local choice="${2:-}"
if ! has_ipv6_route; then
return 1
fi
if ! has_native_ipv4; then
return 0
fi
if [ -n "$v6" ] && [ "$choice" == "2" ]; then
return 0
fi
return 1
}
function ensure_singbox_ipv6_preference() {
local v6="${1:-}"
local choice="${2:-}"
local cfg="/opt/allinone_quick/singbox.json"
[ -f "$cfg" ] || return 0
if ! should_prefer_ipv6_outbound "$v6" "$choice"; then
return 0
fi
if command -v jq >/dev/null 2>&1; then
if jq -e '.dns.servers[]? | select(.type == "local")' "$cfg" >/dev/null 2>&1 && jq -e '.route.default_domain_resolver.strategy == "prefer_ipv6"' "$cfg" >/dev/null 2>&1; then
return 0
fi
jq '.dns = {"servers":[{"type":"local","tag":"local"}],"final":"local"} | .route = ((.route // {}) + {"default_domain_resolver":{"server":"local","strategy":"prefer_ipv6"}})' "$cfg" > "$cfg.ipv6tmp" 2>/dev/null || { rm -f "$cfg.ipv6tmp"; return 0; }
if [ -s "$cfg.ipv6tmp" ] && /opt/allinone_quick/sing-box check -c "$cfg.ipv6tmp" >/dev/null 2>&1; then
mv -f "$cfg.ipv6tmp" "$cfg"
else
rm -f "$cfg.ipv6tmp"
fi
fi
return 0
}
function get_server_ip() {
if ! has_native_ipv4; then
return 0
fi
local ip=""
ip=$(ip route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src") {print $(i+1); exit}}')
if [[ ! "$ip" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ || "$ip" =~ ^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[0-1])\.|127\.) ]]; then
ip=$(curl -s4 --connect-timeout 3 https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null | awk -F= '/ip/{print $2}' | tr -d '\n\r ')
fi
if [[ ! "$ip" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
ip=$(curl -s4 --connect-timeout 3 https://ipv4.icanhazip.com 2>/dev/null | tr -d '\n\r ')
fi
if [[ ! "$ip" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
ip=$(curl -s4 --connect-timeout 3 https://api.ip.sb/ip 2>/dev/null | tr -d '\n\r ')
fi
if [[ "$ip" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
echo "$ip"
fi
}
function get_server_ipv6() {
local ip6=""
ip6=$(curl -s6 --connect-timeout 3 https://api64.ipify.org 2>/dev/null | tr -d '\n\r ')
if [ -z "$ip6" ]; then
ip6=$(curl -s6 --connect-timeout 3 https://ipv6.icanhazip.com 2>/dev/null | tr -d '\n\r ')
fi
if [ -z "$ip6" ]; then
ip6=$(ip -6 addr show scope global 2>/dev/null | grep inet6 | awk '{print $2}' | cut -d/ -f1 | head -n 1 | tr -d '\n\r ')
fi
echo "$ip6"
}
function open_firewall_port() {
local port="$1"
if command -v ufw >/dev/null 2>&1; then
if ufw status 2>/dev/null | grep -q "Status: active"; then
ufw allow "${port}/tcp" >/dev/null 2>&1
ufw allow "${port}/udp" >/dev/null 2>&1
fi
fi
if command -v firewall-cmd >/dev/null 2>&1; then
if systemctl is-active --quiet firewalld 2>/dev/null; then
firewall-cmd --zone=public --add-port="${port}/tcp" >/dev/null 2>&1
firewall-cmd --zone=public --add-port="${port}/udp" >/dev/null 2>&1
fi
fi
if command -v iptables >/dev/null 2>&1; then
iptables -C INPUT -p tcp --dport "${port}" -j ACCEPT 2>/dev/null || iptables -I INPUT -p tcp --dport "${port}" -j ACCEPT >/dev/null 2>&1
iptables -C INPUT -p udp --dport "${port}" -j ACCEPT 2>/dev/null || iptables -I INPUT -p udp --dport "${port}" -j ACCEPT >/dev/null 2>&1
fi
if command -v ip6tables >/dev/null 2>&1; then
ip6tables -C INPUT -p tcp --dport "${port}" -j ACCEPT 2>/dev/null || ip6tables -I INPUT -p tcp --dport "${port}" -j ACCEPT >/dev/null 2>&1
ip6tables -C INPUT -p udp --dport "${port}" -j ACCEPT 2>/dev/null || ip6tables -I INPUT -p udp --dport "${port}" -j ACCEPT >/dev/null 2>&1
fi
}
function b64_encode_noline() {
local tmpf
tmpf=$(mktemp)
cat > "$tmpf"
if base64 -w 0 < "$tmpf" 2>/dev/null; then
:
else
base64 < "$tmpf" | tr -d '\n'
fi
rm -f "$tmpf"
}
function b64_decode() {
local tmpf
tmpf=$(mktemp)
cat > "$tmpf"
if base64 -d < "$tmpf" 2>/dev/null; then
:
elif base64 --decode < "$tmpf" 2>/dev/null; then
:
else
openssl base64 -d -A < "$tmpf" 2>/dev/null
fi
rm -f "$tmpf"
}
OCCUPIED_OTHER_PORTS=" "
PREFLIGHT_OWN_PIDS=" "
function collect_allinone_owned_pids() {
local list=" "
local pf pid p cmd
for pf in /opt/allinone_quick/*.pid; do
[ -f "$pf" ] || continue
pid=$(tr -d ' \r\n' < "$pf" 2>/dev/null)
if [[ "$pid" =~ ^[0-9]+$ ]]; then
list="${list}${pid} "
fi
done
for p in /proc/[0-9]*; do
[ -d "$p" ] || continue
pid="${p#/proc/}"
[ "$pid" == "$$" ] && continue
[ "$pid" == "$PPID" ] && continue
[ -r "${p}/cmdline" ] || continue
cmd=$(tr '\0' ' ' < "${p}/cmdline" 2>/dev/null)
case "$cmd" in
*"/opt/allinone_quick/"*|*"/var/www/allinone_sub"*|*"argo_router.py"*)
list="${list}${pid} "
;;
esac
done
PREFLIGHT_OWN_PIDS="$list"
}
function is_allinone_owned_pid() {
local pid="$1"
[ -z "$pid" ] && return 1
case " ${PREFLIGHT_OWN_PIDS:-} " in
*" ${pid} "*) return 0 ;;
esac
if [ -r "/proc/${pid}/cmdline" ]; then
local cmd=""
cmd=$(tr '\0' ' ' < "/proc/${pid}/cmdline" 2>/dev/null)
case "$cmd" in
*"/opt/allinone_quick/"*|*"/var/www/allinone_sub"*|*"argo_router.py"*) return 0 ;;
esac
fi
if [ -r "/opt/allinone_quick/mieru.json" ]; then
local comm=""
comm=$(cat "/proc/${pid}/comm" 2>/dev/null)
[ "$comm" == "mita" ] && return 0
fi
return 1
}
function is_occupied_other_port() {
case " ${OCCUPIED_OTHER_PORTS:-} " in
*" $1 "*) return 0 ;;
esac
return 1
}
function collect_occupied_other_ports() {
local ports=" "
local ss_out="" line netid state recvq sendq local_addr peer_addr rest p pid
collect_allinone_owned_pids
if command -v ss >/dev/null 2>&1; then
ss_out=$(ss -H -tulpn 2>/dev/null)
fi
if [ -n "$ss_out" ]; then
while IFS= read -r line; do
[ -z "$line" ] && continue
netid=""; state=""; recvq=""; sendq=""; local_addr=""; peer_addr=""; rest=""
read -r netid state recvq sendq local_addr peer_addr rest <<< "$line"
p="${local_addr##*:}"
[[ "$p" =~ ^[0-9]+$ ]] || continue
pid=$(printf '%s' "$rest" | sed -n 's/.*pid=\([0-9][0-9]*\).*/\1/p' | head -n 1)
if [ -n "$pid" ] && is_allinone_owned_pid "$pid"; then
continue
fi
case "$ports" in
*" ${p} "*) ;;
*) ports="${ports}${p} " ;;
esac
done <<< "$ss_out"
else
local f proto sl local_address rem_address st lport rport
local -a proc_files=(/proc/net/tcp /proc/net/tcp6 /proc/net/udp /proc/net/udp6)
for f in "${proc_files[@]}"; do
[ -r "$f" ] || continue
proto="${f##*/}"
while read -r sl local_address rem_address st rest; do
[ "$sl" == "sl" ] && continue
[ -n "$local_address" ] || continue
lport="${local_address##*:}"
rport="${rem_address##*:}"
if [ "$proto" == "tcp" ] || [ "$proto" == "tcp6" ]; then
[ "${st^^}" == "0A" ] || continue
else
[ "$rport" == "0000" ] || continue
fi
[[ "$lport" =~ ^[0-9A-Fa-f]+$ ]] || continue
p=$((16#$lport))
if [ "$p" -ge 1 ] && [ "$p" -le 65535 ]; then
case "$ports" in
*" ${p} "*) ;;
*) ports="${ports}${p} " ;;
esac
fi
done < "$f"
done
fi
OCCUPIED_OTHER_PORTS="$ports"
}
function port_occupied_by_other() {
local port="$1"
local ss_out="" line netid state recvq sendq local_addr peer_addr rest p pid name
if command -v ss >/dev/null 2>&1; then
ss_out=$(ss -H -tulpn 2>/dev/null)
fi
if [ -n "$ss_out" ]; then
while IFS= read -r line; do
[ -z "$line" ] && continue
netid=""; state=""; recvq=""; sendq=""; local_addr=""; peer_addr=""; rest=""
read -r netid state recvq sendq local_addr peer_addr rest <<< "$line"
p="${local_addr##*:}"
[ "$p" == "$port" ] || continue
pid=$(printf '%s' "$rest" | sed -n 's/.*pid=\([0-9][0-9]*\).*/\1/p' | head -n 1)
name=$(printf '%s' "$rest" | sed -n 's/.*users:((\"\([^,\"]*\)\".*/\1/p' | head -n 1)
if [ -n "$pid" ] && is_allinone_owned_pid "$pid"; then
continue
fi
if [ -n "$name" ] && [ -n "$pid" ]; then
echo "${name}(PID ${pid})"
elif [ -n "$name" ]; then
echo "${name}"
elif [ -n "$pid" ]; then
echo "PID ${pid}"
else
echo "未知进程"
fi
return 0
done <<< "$ss_out"
fi
if is_occupied_other_port "$port"; then
echo "已被占用（/proc/net 检测，未识别到进程）"
return 0
fi
return 1
}
function base_port_segment_has_conflict() {
local base="$1"
local nat_port="$2"
local sub_reserved="$3"
local argo_port="$4"
local k cand
for k in 0 1 2 3 4 5 6 7 8 9 10 11; do
cand=$((base+k))
if [ "$nat_port" -ge 1 ] && [ "$cand" -eq "$nat_port" ]; then return 0; fi
if [ "$sub_reserved" -ge 1 ] && [ "$cand" -eq "$sub_reserved" ]; then return 0; fi
if [ "$argo_port" -ge 1 ] && [ "$cand" -ge "$argo_port" ] && [ "$cand" -le $((argo_port+2)) ]; then return 0; fi
if is_occupied_other_port "$cand"; then return 0; fi
done
return 1
}
function suggest_free_argo_entry() {
local tries=0 p k cp conflict
while [ $tries -lt 60 ]; do
p=$((RANDOM%10000+10000))
conflict=0
for k in 0 1 2; do
cp=$((p+k))
if [[ "${NAT_SUB_PORT:-}" =~ ^[0-9]+$ ]] && [ "$cp" -eq "$NAT_SUB_PORT" ]; then conflict=1; break; fi
if is_occupied_other_port "$cp"; then conflict=1; break; fi
done
if [ $conflict -eq 0 ]; then
echo "$p"
return 0
fi
tries=$((tries+1))
done
return 1
}
function get_or_create_base_port() {
local port_file="/etc/allinone_base_port"
local port=""
if [ -f "$port_file" ]; then
port=$(tr -d '\n\r ' < "$port_file" 2>/dev/null)
fi
local need_new=0
if [[ -z "$port" || ! "$port" =~ ^[0-9]+$ || "$port" -lt 21000 || "$port" -gt 24900 ]]; then
need_new=1
fi
local nat_port=0
if [ "$VPS_MODE" == "2" ] && [[ "${NAT_SUB_PORT:-}" =~ ^[0-9]{1,6}$ ]]; then
nat_port=$((10#$NAT_SUB_PORT))
fi
local sub_reserved=0
if [ -f /etc/allinone_sub_port ]; then
sub_reserved=$(tr -d ' \n\r' < /etc/allinone_sub_port 2>/dev/null)
[[ "$sub_reserved" =~ ^[0-9]+$ ]] || sub_reserved=0
fi
local argo_port=0
if [[ "${port_argo_entry:-}" =~ ^[0-9]{1,6}$ ]]; then
argo_port=$((10#$port_argo_entry))
fi
local tries=0 conflict=0 b
while [ $tries -lt 80 ]; do
if [ $need_new -eq 1 ] || [[ -z "$port" || ! "$port" =~ ^[0-9]+$ || "$port" -lt 21000 || "$port" -gt 24900 ]]; then
port=$((RANDOM%3889+21000))
fi
if ! base_port_segment_has_conflict "$port" "$nat_port" "$sub_reserved" "$argo_port"; then
conflict=0
break
fi
conflict=1
need_new=1
tries=$((tries+1))
done
if [ $conflict -ne 0 ]; then
for ((b=21000; b<=24888; b++)); do
if ! base_port_segment_has_conflict "$b" "$nat_port" "$sub_reserved" "$argo_port"; then
port=$b
conflict=0
need_new=1
break
fi
done
fi
if [ $conflict -ne 0 ]; then
echo -e "${RED}未找到可用的直连端口段（需要 12 个连续空闲端口），请先释放 21000-24900 范围内的端口。${NC}" >&2
return 1
fi
if [ $need_new -eq 1 ]; then
echo "$port" > "$port_file"
fi
echo "$port"
}
function get_or_create_sub_port() {
if [ "$VPS_MODE" == "2" ] && [[ "$NAT_SUB_PORT" =~ ^[0-9]+$ ]]; then
if is_occupied_other_port "$NAT_SUB_PORT"; then
echo -e "${RED}NAT 订阅端口 ${NAT_SUB_PORT} 已被其他服务占用，请更换端口。${NC}" >&2
return 1
fi
open_firewall_port "$NAT_SUB_PORT"
echo "$NAT_SUB_PORT"
return
fi
local port_file="/etc/allinone_sub_port"
local port=""
if [ -f "$port_file" ]; then
port=$(tr -d '\n\r ' < "$port_file" 2>/dev/null)
fi
local need_new=0
if [[ -z "$port" || ! "$port" =~ ^[0-9]+$ || "$port" -lt 1024 || "$port" -gt 65535 ]]; then
need_new=1
fi
local nat_port=0
if [ "$VPS_MODE" == "2" ] && [[ "${NAT_SUB_PORT:-}" =~ ^[0-9]{1,6}$ ]]; then
nat_port=$((10#$NAT_SUB_PORT))
fi
local base_reserved=0
if [ -f /etc/allinone_base_port ]; then
base_reserved=$(tr -d ' \n\r' < /etc/allinone_base_port 2>/dev/null)
[[ "$base_reserved" =~ ^[0-9]+$ ]] || base_reserved=0
fi
local argo_port=0
if [[ "${port_argo_entry:-}" =~ ^[0-9]{1,6}$ ]]; then
argo_port=$((10#$port_argo_entry))
fi
local tries=0 conflict=0 s
while [ $tries -lt 80 ]; do
if [ $need_new -eq 1 ] || [[ -z "$port" || ! "$port" =~ ^[0-9]+$ || "$port" -lt 1024 || "$port" -gt 65535 ]]; then
port=$((RANDOM%10000+25000))
fi
conflict=0
if [ "$nat_port" -ge 1 ] && [ "$port" -eq "$nat_port" ]; then conflict=1; fi
if [ "$argo_port" -ge 1 ] && [ "$port" -ge "$argo_port" ] && [ "$port" -le $((argo_port+2)) ]; then conflict=1; fi
if [ "$base_reserved" -ge 1 ] && [ "$port" -ge "$base_reserved" ] && [ "$port" -le $((base_reserved+11)) ]; then conflict=1; fi
if is_occupied_other_port "$port"; then conflict=1; fi
if [ $conflict -eq 0 ]; then
break
fi
need_new=1
tries=$((tries+1))
done
if [ $conflict -ne 0 ]; then
for ((s=25000; s<=34999; s++)); do
conflict=0
if [ "$nat_port" -ge 1 ] && [ "$s" -eq "$nat_port" ]; then conflict=1; fi
if [ "$argo_port" -ge 1 ] && [ "$s" -ge "$argo_port" ] && [ "$s" -le $((argo_port+2)) ]; then conflict=1; fi
if [ "$base_reserved" -ge 1 ] && [ "$s" -ge "$base_reserved" ] && [ "$s" -le $((base_reserved+11)) ]; then conflict=1; fi
if is_occupied_other_port "$s"; then conflict=1; fi
if [ $conflict -eq 0 ]; then
port=$s
need_new=1
break
fi
done
fi
if [ $conflict -ne 0 ]; then
echo -e "${RED}未找到可用的订阅端口，请先释放 25000-34999 范围内的端口。${NC}" >&2
return 1
fi
if [ $need_new -eq 1 ]; then
echo "$port" > "$port_file"
fi
open_firewall_port "$port"
echo "$port"
}
function get_or_create_sub_token() {
local token_file="/etc/allinone_sub_token"
local token=""
if [ -f "$token_file" ]; then
token=$(tr -dc 'a-zA-Z0-9' < "$token_file")
fi
if [ -z "$token" ]; then
token=$(openssl rand -hex 8)
echo "$token" > "$token_file"
fi
echo "$token"
}
function safe_kill_pidfile() {
local pid_file="$1"
if [ -f "$pid_file" ]; then
local target_pid
target_pid=$(tr -d ' \n\r' < "$pid_file")
if [[ "$target_pid" =~ ^[0-9]+$ ]] && [ "$target_pid" != "$$" ] && [ "$target_pid" != "$PPID" ]; then
kill -9 "$target_pid" >/dev/null 2>&1
fi
rm -f "$pid_file"
fi
}
function safe_kill_python_proc() {
local keyword="$1"
local pid
for pid in $(pidof python3 2>/dev/null); do
if [ "$pid" != "$$" ] && [ "$pid" != "$PPID" ]; then
if tr '\0' ' ' < "/proc/${pid}/cmdline" 2>/dev/null | grep -qF "$keyword"; then
kill -9 "$pid" >/dev/null 2>&1
fi
fi
done
}
function start_sub_server() {
local web_dir="$1"
local port="$2"
safe_kill_pidfile "/opt/allinone_quick/sub_http.pid"
if command -v fuser >/dev/null 2>&1; then
fuser -k "${port}/tcp" >/dev/null 2>&1
fi
safe_kill_python_proc "http.server ${port}"
if command -v pkill >/dev/null 2>&1; then
pkill -9 -f "http.server ${port}" >/dev/null 2>&1
fi
sleep 0.5
if [ -x "$(command -v python3)" ]; then
nohup python3 -m http.server "$port" --bind :: --directory "$web_dir" >/dev/null 2>&1 &
echo $! > /opt/allinone_quick/sub_http.pid
fi
}
function sync_to_static_web() {
local src_dir="$1"
local token="$2"
local static_root="/var/www/allinone_sub"
local static_dir="${static_root}/${token}"
rm -rf "$static_root" >/dev/null 2>&1
mkdir -p "$static_dir" >/dev/null 2>&1
touch "${static_root}/index.html" "${static_dir}/index.html" 2>/dev/null
[ -f "${src_dir}/nodes.txt" ] && cp -f "${src_dir}/nodes.txt" "${static_dir}/nodes.txt" 2>/dev/null
[ -f "${src_dir}/sub.txt" ] && cp -f "${src_dir}/sub.txt" "${static_dir}/sub.txt" 2>/dev/null
[ -f "${src_dir}/clash.yaml" ] && cp -f "${src_dir}/clash.yaml" "${static_dir}/clash.yaml" 2>/dev/null
[ -f "${src_dir}/surge.conf" ] && cp -f "${src_dir}/surge.conf" "${static_dir}/surge.conf" 2>/dev/null
}
function stop_all_services() {
local keep_cf="${1:-0}"
if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
systemctl stop mita >/dev/null 2>&1 || true
systemctl stop cloudflared >/dev/null 2>&1 || true
if [ "$keep_cf" != "1" ]; then
systemctl disable cloudflared >/dev/null 2>&1 || true
fi
fi
if [ "$keep_cf" != "1" ]; then
remove_boot_autostart 1
if [ -x /opt/allinone_quick/cloudflared-linux ]; then
/opt/allinone_quick/cloudflared-linux service uninstall >/dev/null 2>&1 || true
fi
rm -f /etc/systemd/system/cloudflared.service /etc/systemd/system/cloudflared-linux.service >/dev/null 2>&1
rm -f /etc/init.d/cloudflared /etc/init.d/cloudflared-linux >/dev/null 2>&1
rm -f /usr/local/bin/cloudflared /usr/bin/cloudflared >/dev/null 2>&1
rm -rf /etc/cloudflared >/dev/null 2>&1
fi
safe_kill_pidfile "/opt/allinone_quick/singbox.pid"
safe_kill_pidfile "/opt/allinone_quick/cf_main.pid"
safe_kill_pidfile "/opt/allinone_quick/cf_vl.pid"
safe_kill_pidfile "/opt/allinone_quick/cf_tr.pid"
safe_kill_pidfile "/opt/allinone_quick/argo_router.pid"
safe_kill_pidfile "/opt/allinone_quick/snell.pid"
safe_kill_pidfile "/opt/allinone_quick/snell_v6.pid"
safe_kill_pidfile "/opt/allinone_quick/juicity.pid"
safe_kill_pidfile "/opt/allinone_quick/brook.pid"
safe_kill_pidfile "/opt/allinone_quick/mita.pid"
safe_kill_pidfile "/opt/allinone_quick/sudoku.pid"
safe_kill_pidfile "/opt/allinone_quick/sub_http.pid"
if command -v pkill >/dev/null 2>&1; then
pkill -9 -f "/opt/allinone_quick/" >/dev/null 2>&1 || true
fi
safe_kill_python_proc "argo_router.py"
safe_kill_python_proc "/var/www/allinone_sub"
if command -v killall >/dev/null 2>&1; then
killall -9 sing-box cloudflared-linux snell-server snell-server-v6 juicity-server brook mita sudoku >/dev/null 2>&1
else
for bin_name in sing-box cloudflared-linux snell-server snell-server-v6 juicity-server brook mita sudoku; do
for pid in $(pidof "$bin_name" 2>/dev/null); do
if [ "$pid" != "$$" ] && [ "$pid" != "$PPID" ]; then
kill -9 "$pid" >/dev/null 2>&1
fi
done
done
fi
sleep 1
}
function uninstall_all() {
show_progress 20 "正在停止运行中的全协议代理进程..."
stop_all_services
if command -v dpkg >/dev/null 2>&1 && dpkg -s mita >/dev/null 2>&1; then
dpkg -r mita >/dev/null 2>&1 || true
fi
sleep 0.5
show_progress 60 "正在清理 HTTP 订阅守护进程..."
if [ -f "/etc/allinone_sub_port" ]; then
local old_port
old_port=$(tr -d ' \n\r' < /etc/allinone_sub_port)
if [[ "$old_port" =~ ^[0-9]+$ ]] && command -v fuser >/dev/null 2>&1; then
fuser -k "${old_port}/tcp" >/dev/null 2>&1
fi
fi
sleep 0.5
show_progress 90 "正在删除配置文件、内核调优与证书目录..."
rm -rf /opt/allinone /opt/allinone_quick /etc/allinone_base_port /etc/allinone_sub_port /etc/allinone_sub_token \
        /var/www/allinone_sub /usr/bin/allinone /usr/local/bin/allinone /usr/local/bin/aio /etc/sysctl.d/99-allinone-4k.conf /etc/mita /var/run/mita /var/cache/mita \
        /etc/cloudflared
rm -f /etc/systemd/system/cloudflared.service /etc/systemd/system/cloudflared-linux.service /etc/systemd/system/allinone-proxy.service /etc/init.d/allinone-proxy /usr/local/bin/cloudflared
if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
systemctl daemon-reload >/dev/null 2>&1
fi
sysctl --system >/dev/null 2>&1
show_progress 100 "卸载清理完成！"
echo -e "\n所有梭哈全协议服务、内核网络调优及订阅文件已彻底清理完成。"
}
function show_nodes_info() {
clear
if [ -f "/opt/allinone_quick/v2ray.txt" ]; then
cat /opt/allinone_quick/v2ray.txt
else
echo -e "${RED}未找到节点配置文件，请先执行安装！${NC}"
fi
echo ""
ui_rule "$CYAN" 64
pause_any_key
}
function is_protocol_disabled() {
local pid="$1"
case ",${DISABLED_PROTOCOLS:-}," in
*",${pid},"*) return 0 ;;
esac
return 1
}
function protocol_display_name() {
case "$1" in
argo_vless) echo "Argo VLESS (WS)" ;;
argo_trojan) echo "Argo Trojan (WS)" ;;
reality) echo "VLESS Reality Vision" ;;
reality_grpc) echo "VLESS Reality gRPC" ;;
anytls) echo "AnyTLS" ;;
naive) echo "NaiveProxy" ;;
hy2) echo "Hysteria2" ;;
tuic) echo "TUIC v5" ;;
ss) echo "Shadowsocks IPv6" ;;
snell) echo "Snell 双栈" ;;
juicity) echo "Juicity" ;;
brook) echo "Brook" ;;
mieru) echo "Mieru" ;;
sudoku) echo "Sudoku" ;;
*) echo "$1" ;;
esac
}
function protocol_installed() {
local pid="$1"
case "$pid" in
argo_vless|argo_trojan|reality|reality_grpc|anytls|hy2|tuic|ss) return 0 ;;
naive) [ "${naive_supported:-1}" == "1" ] && return 0 || return 1 ;;
snell) [ "${snell_installed:-0}" == "1" ] && return 0 || return 1 ;;
juicity) [ "${juicity_ok:-0}" == "1" ] && return 0 || return 1 ;;
brook) [ "${brook_ok:-0}" == "1" ] && return 0 || return 1 ;;
mieru) [ "${mieru_ok:-0}" == "1" ] && return 0 || return 1 ;;
sudoku) [ "${sudoku_ok:-0}" == "1" ] && return 0 || return 1 ;;
esac
return 1
}
function load_installed_state() {
local envf="/opt/allinone_quick/restart.env"
local dir="/opt/allinone_quick"
if [ ! -f "$envf" ]; then
return 1
fi
VPS_MODE="1"
NAT_SUB_PORT=""
tunnel_mode="2"
custom_argo_domain=""
argo_domain=""
ip_choice="1"
ips="4"
port_argo_entry=""
port_argo_vl=""
port_argo_tr=""
port_reality=""
port_anytls=""
port_hy2=""
port_tuic=""
port_snell=""
port_ss_v6=""
port_rel_grpc=""
port_naive=""
port_juicity=""
port_brook=""
port_mieru=""
port_sudoku=""
sub_port=""
sub_token=""
password_all=""
uuid=""
mieru_user=""
naive_supported=""
snell_installed=""
juicity_ok=""
brook_ok=""
mieru_ok=""
sudoku_ok=""
node_tag=""
node_tag_source=""
server_ip=""
server_ipv6=""
reality_priv=""
reality_pub=""
reality_sid=""
naive_user=""
ss_method=""
ss_password=""
snell_psk=""
urlpath_vless=""
urlpath_trojan=""
grpc_service=""
DISABLED_PROTOCOLS=""
mita_bin=""
mita_systemd=0
local k v
while IFS='=' read -r k v; do
v="${v%$'\r'}"
case "$k" in
VPS_MODE) VPS_MODE="$v" ;;
NAT_SUB_PORT) NAT_SUB_PORT="$v" ;;
TUNNEL_MODE) tunnel_mode="$v" ;;
CUSTOM_ARGO_DOMAIN) custom_argo_domain="$v" ;;
ARGO_DOMAIN) argo_domain="$v" ;;
IP_CHOICE) ip_choice="$v" ;;
IPS) ips="$v" ;;
PORT_ARGO_ENTRY) port_argo_entry="$v" ;;
PORT_ARGO_VL) port_argo_vl="$v" ;;
PORT_ARGO_TR) port_argo_tr="$v" ;;
PORT_REALITY) port_reality="$v" ;;
PORT_ANYTLS) port_anytls="$v" ;;
PORT_HY2) port_hy2="$v" ;;
PORT_TUIC) port_tuic="$v" ;;
PORT_SNELL) port_snell="$v" ;;
PORT_SS_V6) port_ss_v6="$v" ;;
PORT_REL_GRPC) port_rel_grpc="$v" ;;
PORT_NAIVE) port_naive="$v" ;;
PORT_JUICITY) port_juicity="$v" ;;
PORT_BROOK) port_brook="$v" ;;
PORT_MIERU) port_mieru="$v" ;;
PORT_SUDOKU) port_sudoku="$v" ;;
SUB_PORT) sub_port="$v" ;;
SUB_TOKEN) sub_token="$v" ;;
PASSWORD_ALL) password_all="$v" ;;
UUID) uuid="$v" ;;
MIERU_USER) mieru_user="$v" ;;
NAIVE_SUPPORTED) naive_supported="$v" ;;
SNELL_INSTALLED) snell_installed="$v" ;;
JUICITY_OK) juicity_ok="$v" ;;
BROOK_OK) brook_ok="$v" ;;
MIERU_OK) mieru_ok="$v" ;;
SUDOKU_OK) sudoku_ok="$v" ;;
NODE_TAG) node_tag="$v" ;;
NODE_TAG_SOURCE) node_tag_source="$v" ;;
SERVER_IP) server_ip="$v" ;;
SERVER_IPV6) server_ipv6="$v" ;;
REALITY_PRIV) reality_priv="$v" ;;
REALITY_PUB) reality_pub="$v" ;;
REALITY_SID) reality_sid="$v" ;;
NAIVE_USER) naive_user="$v" ;;
SS_METHOD) ss_method="$v" ;;
SS_PASSWORD) ss_password="$v" ;;
SNELL_PSK) snell_psk="$v" ;;
URLPATH_VLESS) urlpath_vless="$v" ;;
URLPATH_TROJAN) urlpath_trojan="$v" ;;
GRPC_SERVICE) grpc_service="$v" ;;
DISABLED_PROTOCOLS) DISABLED_PROTOCOLS="$v" ;;
esac
done < "$envf"
if [ "$VPS_MODE" == "2" ]; then
if [[ "$NAT_SUB_PORT" =~ ^[0-9]{1,6}$ ]]; then
local _nat_port=$((10#$NAT_SUB_PORT))
if [ "$_nat_port" -ge 1 ] && [ "$_nat_port" -le 65535 ]; then
NAT_SUB_PORT="$_nat_port"
sub_port="$NAT_SUB_PORT"
fi
elif [[ "$sub_port" =~ ^[0-9]{1,6}$ ]]; then
local _sub_port_num=$((10#$sub_port))
if [ "$_sub_port_num" -ge 1 ] && [ "$_sub_port_num" -le 65535 ]; then
NAT_SUB_PORT="$_sub_port_num"
sub_port="$NAT_SUB_PORT"
fi
fi
fi
local short_id=""
if [ -n "$uuid" ]; then
short_id=$(echo "$uuid" | awk -F- '{print $1}')
fi
if command -v jq >/dev/null 2>&1 && [ -f "$dir/singbox.json" ]; then
[ -z "$reality_priv" ] && reality_priv=$(jq -r '.inbounds[] | select(.tag=="vless-reality-in") | .tls.reality.private_key // empty' "$dir/singbox.json" 2>/dev/null | head -n 1)
[ -z "$reality_sid" ] && reality_sid=$(jq -r '.inbounds[] | select(.tag=="vless-reality-in") | .tls.reality.short_id[0] // empty' "$dir/singbox.json" 2>/dev/null | head -n 1)
[ -z "$urlpath_vless" ] && urlpath_vless=$(jq -r '.inbounds[] | select(.tag=="argo-vless-in") | .transport.path // empty' "$dir/singbox.json" 2>/dev/null | head -n 1 | sed 's#^/##')
[ -z "$urlpath_trojan" ] && urlpath_trojan=$(jq -r '.inbounds[] | select(.tag=="argo-trojan-in") | .transport.path // empty' "$dir/singbox.json" 2>/dev/null | head -n 1 | sed 's#^/##')
[ -z "$grpc_service" ] && grpc_service=$(jq -r '.inbounds[] | select(.tag=="vless-reality-grpc-in") | .transport.service_name // empty' "$dir/singbox.json" 2>/dev/null | head -n 1)
[ -z "$naive_user" ] && naive_user=$(jq -r '.inbounds[] | select(.tag=="naive-in") | .users[0].username // empty' "$dir/singbox.json" 2>/dev/null | head -n 1)
[ -z "$ss_password" ] && ss_password=$(jq -r '.inbounds[] | select(.tag=="ss-ipv6-in") | .password // empty' "$dir/singbox.json" 2>/dev/null | head -n 1)
[ -z "$ss_method" ] && ss_method=$(jq -r '.inbounds[] | select(.tag=="ss-ipv6-in") | .method // empty' "$dir/singbox.json" 2>/dev/null | head -n 1)
fi
if [ -z "$reality_pub" ] && [ -f "$dir/nodes.txt" ]; then
reality_pub=$(grep -oE 'pbk=[^&]+' "$dir/nodes.txt" 2>/dev/null | head -n 1 | cut -d= -f2)
fi
if [ -z "$reality_sid" ] && [ -f "$dir/nodes.txt" ]; then
reality_sid=$(grep -oE 'sid=[^&]+' "$dir/nodes.txt" 2>/dev/null | head -n 1 | cut -d= -f2)
fi
if [ -z "$reality_priv" ] || [ -z "$reality_pub" ] || [ -z "$reality_sid" ]; then
if [ -x "$dir/sing-box" ]; then
local rk=""
rk=$("$dir/sing-box" generate reality-keypair 2>/dev/null)
local new_priv=""
local new_pub=""
new_priv=$(echo "$rk" | awk '/PrivateKey:/ {print $2}')
new_pub=$(echo "$rk" | awk '/PublicKey:/ {print $2}')
if [ -n "$new_priv" ] && [ -n "$new_pub" ]; then
reality_priv="$new_priv"
reality_pub="$new_pub"
[ -z "$reality_sid" ] && reality_sid=$(openssl rand -hex 8)
fi
fi
fi
[ -z "$urlpath_vless" ] && [ -n "$short_id" ] && urlpath_vless="vl-${short_id}"
[ -z "$urlpath_trojan" ] && [ -n "$short_id" ] && urlpath_trojan="tr-${short_id}"
[ -z "$grpc_service" ] && [ -n "$short_id" ] && grpc_service="gr-${short_id}"
[ -z "$naive_user" ] && [ -n "$short_id" ] && naive_user="user_${short_id}"
[ -z "$mieru_user" ] && [ -n "$short_id" ] && mieru_user="mieru_${short_id}"
[ -z "$ss_method" ] && ss_method="aes-128-gcm"
if [ -z "$snell_psk" ] && [ -f "$dir/snell.conf" ]; then
snell_psk=$(awk -F'=' '/^[[:space:]]*psk[[:space:]]*=/{print $2; exit}' "$dir/snell.conf" 2>/dev/null | tr -d ' \r\n')
fi
if [ -z "$snell_psk" ]; then
snell_psk=$(openssl rand -base64 24 | tr -dc 'a-zA-Z0-9' | head -c 24)
fi
if [ -z "$node_tag" ] && [ -f "$dir/v2ray.txt" ]; then
local tag_line=""
tag_line=$(grep '^\[节点前缀\]:' "$dir/v2ray.txt" 2>/dev/null | head -n 1)
if [ -n "$tag_line" ]; then
node_tag=$(echo "$tag_line" | sed -E 's/^\[节点前缀\]:[[:space:]]*//; s/[[:space:]]*\(.*$//')
if [ -z "$node_tag_source" ]; then
node_tag_source=$(echo "$tag_line" | sed -nE 's/.*\(([^()]*)\)[[:space:]]*$/\1/p')
fi
fi
fi
if [ -z "$node_tag" ] && [ -f "$dir/nodes.txt" ]; then
local first_uri=""
first_uri=$(head -n 1 "$dir/nodes.txt" 2>/dev/null)
if [ -n "$first_uri" ]; then
local frag="${first_uri#*#}"
frag="${frag%%-VLESS-*}"
frag="${frag%%-Trojan-*}"
node_tag="$frag"
fi
fi
[ -z "$node_tag" ] && node_tag=$(get_default_node_tag)
[ -z "$node_tag_source" ] && node_tag_source="本机主机名"
if [ -z "$server_ip" ] && [ -f "$dir/nodes.txt" ]; then
server_ip=$(grep -oE '@[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+:' "$dir/nodes.txt" 2>/dev/null | head -n 1 | sed -E 's/^@//; s/:$//')
fi
if [ -z "$server_ipv6" ] && [ -f "$dir/nodes.txt" ]; then
server_ipv6=$(grep -oE '@\[[0-9A-Fa-f:]+\]:' "$dir/nodes.txt" 2>/dev/null | head -n 1 | sed -E 's/^@\[//; s/\]:$//')
fi
if [ -z "$server_ip" ]; then
server_ip=$(get_server_ip 2>/dev/null)
fi
if [ -z "$server_ipv6" ]; then
server_ipv6=$(get_server_ipv6 2>/dev/null)
fi
local detected_ips=""
detected_ips=$(get_cloudflared_edge_version "$server_ip" "$server_ipv6")
if [ -z "$ips" ]; then
ips="${detected_ips:-4}"
elif [ "$ips" == "4" ] && [ "$detected_ips" == "6" ]; then
ips="6"
fi
if [ "$tunnel_mode" == "2" ] && [ -z "$argo_domain" ] && [ -n "$custom_argo_domain" ]; then
argo_domain="$custom_argo_domain"
fi
if [ -z "$sub_token" ]; then
sub_token=$(get_or_create_sub_token)
fi
if [ -z "$naive_supported" ]; then naive_supported=1; fi
if [ -z "$snell_installed" ]; then [ -x "$dir/snell-server" ] && snell_installed=1 || snell_installed=0; fi
if [ -z "$juicity_ok" ]; then [ -x "$dir/juicity-server" ] && juicity_ok=1 || juicity_ok=0; fi
if [ -z "$brook_ok" ]; then [ -x "$dir/brook" ] && brook_ok=1 || brook_ok=0; fi
if [ -z "$mieru_ok" ]; then [ -x "$dir/mita" ] && mieru_ok=1 || mieru_ok=0; fi
if [ -z "$sudoku_ok" ]; then [ -x "$dir/sudoku" ] && sudoku_ok=1 || sudoku_ok=0; fi
return 0
}
function collect_runtime_status() {
local dir="/opt/allinone_quick"
local pid=""
sb_status="未运行"
if [ -f "$dir/singbox.pid" ]; then
pid=$(tr -d ' \n\r' < "$dir/singbox.pid" 2>/dev/null)
if [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null; then sb_status="运行正常 (PID:${pid})"; fi
fi
if [ "$sb_status" == "未运行" ] && command -v pidof >/dev/null 2>&1; then
pid=$(pidof sing-box 2>/dev/null | awk '{print $1}')
if [ -n "$pid" ]; then sb_status="运行正常 (PID:${pid})"; fi
fi
if is_protocol_disabled naive; then
naive_status="已停用 (协议管理)"
elif [ "$naive_supported" == "1" ]; then
naive_status="已启用 (端口:${port_naive})"
else
naive_status="当前 Sing-box 内核不支持 naive 入站，已自动跳过"
fi
snell_status="未安装"
if is_protocol_disabled snell; then
snell_status="已停用 (协议管理)"
elif [ "$snell_installed" == "1" ]; then
snell_status="未运行 (端口:${port_snell})"
if [ -f "$dir/snell.pid" ]; then
pid=$(tr -d ' \n\r' < "$dir/snell.pid" 2>/dev/null)
if [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null; then
snell_status="运行正常 (PID:${pid} | 端口:${port_snell})"
fi
fi
fi
juicity_status="未安装"
if is_protocol_disabled juicity; then
juicity_status="已停用 (协议管理)"
elif [ "$juicity_ok" == "1" ]; then
juicity_status="未运行 (端口:${port_juicity})"
if [ -f "$dir/juicity.pid" ]; then
pid=$(tr -d ' \n\r' < "$dir/juicity.pid" 2>/dev/null)
if [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null; then
juicity_status="运行正常 (PID:${pid} | 端口:${port_juicity})"
fi
fi
fi
brook_status="未安装"
if is_protocol_disabled brook; then
brook_status="已停用 (协议管理)"
elif [ "$brook_ok" == "1" ]; then
brook_status="未运行 (端口:${port_brook})"
if [ -f "$dir/brook.pid" ]; then
pid=$(tr -d ' \n\r' < "$dir/brook.pid" 2>/dev/null)
if [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null; then
brook_status="运行正常 (PID:${pid} | 端口:${port_brook})"
fi
fi
fi
mieru_status="未安装"
if is_protocol_disabled mieru; then
mieru_status="已停用 (协议管理)"
elif [ "$mieru_ok" == "1" ]; then
mieru_status="未运行 (端口:${port_mieru})"
if command -v ss >/dev/null 2>&1 && ss -tlpn 2>/dev/null | grep -qE ":${port_mieru}([^0-9]|$)"; then
mieru_status="运行正常 (端口:${port_mieru} | 协议:TCP)"
fi
fi
sudoku_status="未安装"
if is_protocol_disabled sudoku; then
sudoku_status="已停用 (协议管理)"
elif [ "$sudoku_ok" == "1" ]; then
sudoku_status="未运行 (端口:${port_sudoku})"
if [ -f "$dir/sudoku.pid" ]; then
pid=$(tr -d ' \n\r' < "$dir/sudoku.pid" 2>/dev/null)
if [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null; then
sudoku_status="运行正常 (PID:${pid} | 端口:${port_sudoku})"
fi
fi
fi
}
function render_singbox_config() {
local sb_prefer_ipv6=0
if should_prefer_ipv6_outbound "${server_ipv6:-}" "${ip_choice:-}"; then
sb_prefer_ipv6=1
fi
local sb_dns_route=""
if [ "$sb_prefer_ipv6" -eq 1 ]; then
sb_dns_route='
  "dns": {
    "servers": [
      {
        "type": "local",
        "tag": "local"
      }
    ],
    "final": "local"
  },
  "route": {
    "default_domain_resolver": {
      "server": "local",
      "strategy": "prefer_ipv6"
    }
  },'
fi
cat > /opt/allinone_quick/singbox.json <<EOF
{
  "log": {
    "level": "error",
    "timestamp": true
  },${sb_dns_route}
  "inbounds": [
    {
      "type": "vless",
      "tag": "argo-vless-in",
      "listen": "127.0.0.1",
      "listen_port": ${port_argo_vl},
      "users": [
        {
          "uuid": "${uuid}"
        }
      ],
      "transport": {
        "type": "ws",
        "path": "/${urlpath_vless}",
        "max_early_data": 2048,
        "early_data_header_name": "Sec-WebSocket-Protocol"
      }
    },
    {
      "type": "trojan",
      "tag": "argo-trojan-in",
      "listen": "127.0.0.1",
      "listen_port": ${port_argo_tr},
      "users": [
        {
          "password": "${uuid}"
        }
      ],
      "transport": {
        "type": "ws",
        "path": "/${urlpath_trojan}",
        "max_early_data": 2048,
        "early_data_header_name": "Sec-WebSocket-Protocol"
      }
    },
    {
      "type": "vless",
      "tag": "vless-reality-in",
      "listen": "::",
      "listen_port": ${port_reality},
      "tcp_fast_open": true,
      "users": [
        {
          "uuid": "${uuid}",
          "flow": "xtls-rprx-vision"
        }
      ],
      "tls": {
        "enabled": true,
        "server_name": "www.bing.com",
        "reality": {
          "enabled": true,
          "handshake": {
            "server": "www.bing.com",
            "server_port": 443
          },
          "private_key": "${reality_priv}",
          "short_id": [
            "${reality_sid}"
          ]
        }
      }
    },
    {
      "type": "vless",
      "tag": "vless-reality-grpc-in",
      "listen": "::",
      "listen_port": ${port_rel_grpc},
      "tcp_fast_open": true,
      "users": [
        {
          "uuid": "${uuid}"
        }
      ],
      "transport": {
        "type": "grpc",
        "service_name": "${grpc_service}"
      },
      "tls": {
        "enabled": true,
        "server_name": "www.bing.com",
        "reality": {
          "enabled": true,
          "handshake": {
            "server": "www.bing.com",
            "server_port": 443
          },
          "private_key": "${reality_priv}",
          "short_id": [
            "${reality_sid}"
          ]
        }
      }
    },
    {
      "type": "anytls",
      "tag": "anytls-in",
      "listen": "::",
      "listen_port": ${port_anytls},
      "tcp_fast_open": true,
      "users": [
        {
          "password": "${password_all}"
        }
      ],
      "padding_scheme": [
        "stop=8",
        "0=30-30",
        "1=100-400",
        "2=400-500,c,500-1000,c,500-1000,c,500-1000,c,500-1000",
        "3=9-9,500-1000",
        "4=500-1000",
        "5=500-1000",
        "6=500-1000",
        "7=500-1000"
      ],
      "tls": {
        "enabled": true,
        "server_name": "www.bing.com",
        "certificate_path": "/opt/allinone_quick/cert/bing.crt",
        "key_path": "/opt/allinone_quick/cert/bing.key"
      }
    },
    {
      "type": "naive",
      "tag": "naive-in",
      "listen": "::",
      "listen_port": ${port_naive},
      "tcp_fast_open": true,
      "users": [
        {
          "username": "${naive_user}",
          "password": "${password_all}"
        }
      ],
      "tls": {
        "enabled": true,
        "server_name": "www.bing.com",
        "certificate_path": "/opt/allinone_quick/cert/bing.crt",
        "key_path": "/opt/allinone_quick/cert/bing.key"
      }
    },
    {
      "type": "hysteria2",
      "tag": "hy2-in",
      "listen": "::",
      "listen_port": ${port_hy2},
      "users": [
        {
          "password": "${password_all}"
        }
      ],
      "tls": {
        "enabled": true,
        "alpn": [
          "h3"
        ],
        "certificate_path": "/opt/allinone_quick/cert/bing.crt",
        "key_path": "/opt/allinone_quick/cert/bing.key"
      }
    },
    {
      "type": "tuic",
      "tag": "tuic-in",
      "listen": "::",
      "listen_port": ${port_tuic},
      "users": [
        {
          "uuid": "${uuid}",
          "password": "${password_all}"
        }
      ],
      "congestion_control": "bbr",
      "zero_rtt_handshake": true,
      "tls": {
        "enabled": true,
        "alpn": [
          "h3"
        ],
        "certificate_path": "/opt/allinone_quick/cert/bing.crt",
        "key_path": "/opt/allinone_quick/cert/bing.key"
      }
    },
    {
      "type": "shadowsocks",
      "tag": "ss-ipv6-in",
      "listen": "::",
      "listen_port": ${port_ss_v6},
      "tcp_fast_open": true,
      "method": "${ss_method}",
      "password": "${ss_password}"
    }
  ],
  "outbounds": [
    {
      "type": "direct",
      "tag": "direct"
    }
  ]
}
EOF
naive_supported=1
if ! /opt/allinone_quick/sing-box check -c /opt/allinone_quick/singbox.json >/dev/null 2>&1; then
if command -v jq >/dev/null 2>&1; then
jq 'del(.inbounds[] | select(.type == "naive"))' /opt/allinone_quick/singbox.json > /opt/allinone_quick/singbox.tmp.json 2>/dev/null
if [ -s /opt/allinone_quick/singbox.tmp.json ] && /opt/allinone_quick/sing-box check -c /opt/allinone_quick/singbox.tmp.json >/dev/null 2>&1; then
mv -f /opt/allinone_quick/singbox.tmp.json /opt/allinone_quick/singbox.json
naive_supported=0
else
rm -f /opt/allinone_quick/singbox.tmp.json
if [ "$sb_prefer_ipv6" -eq 1 ]; then
jq 'del(.dns, .route)' /opt/allinone_quick/singbox.json > /opt/allinone_quick/singbox.tmp.json 2>/dev/null
if [ -s /opt/allinone_quick/singbox.tmp.json ] && /opt/allinone_quick/sing-box check -c /opt/allinone_quick/singbox.tmp.json >/dev/null 2>&1; then
mv -f /opt/allinone_quick/singbox.tmp.json /opt/allinone_quick/singbox.json
sb_prefer_ipv6=0
else
rm -f /opt/allinone_quick/singbox.tmp.json
jq 'del(.dns, .route) | del(.inbounds[] | select(.type == "naive"))' /opt/allinone_quick/singbox.json > /opt/allinone_quick/singbox.tmp.json 2>/dev/null
if [ -s /opt/allinone_quick/singbox.tmp.json ] && /opt/allinone_quick/sing-box check -c /opt/allinone_quick/singbox.tmp.json >/dev/null 2>&1; then
mv -f /opt/allinone_quick/singbox.tmp.json /opt/allinone_quick/singbox.json
sb_prefer_ipv6=0
naive_supported=0
else
rm -f /opt/allinone_quick/singbox.tmp.json
fi
fi
fi
fi
fi
fi
if command -v jq >/dev/null 2>&1; then
local p_id=""
local p_tag=""
for p_id in argo_vless argo_trojan reality reality_grpc anytls naive hy2 tuic ss; do
if is_protocol_disabled "$p_id"; then
p_tag=""
case "$p_id" in
argo_vless) p_tag="argo-vless-in" ;;
argo_trojan) p_tag="argo-trojan-in" ;;
reality) p_tag="vless-reality-in" ;;
reality_grpc) p_tag="vless-reality-grpc-in" ;;
anytls) p_tag="anytls-in" ;;
naive) p_tag="naive-in" ;;
hy2) p_tag="hy2-in" ;;
tuic) p_tag="tuic-in" ;;
ss) p_tag="ss-ipv6-in" ;;
esac
if [ -n "$p_tag" ]; then
jq --arg t "$p_tag" 'del(.inbounds[] | select(.tag == $t))' /opt/allinone_quick/singbox.json > /opt/allinone_quick/singbox.tmp.json 2>/dev/null
if [ -s /opt/allinone_quick/singbox.tmp.json ]; then
mv -f /opt/allinone_quick/singbox.tmp.json /opt/allinone_quick/singbox.json
else
rm -f /opt/allinone_quick/singbox.tmp.json
fi
fi
fi
done
fi
}
function render_argo_router_config() {
cat > /opt/allinone_quick/argo_router.py <<EOF
import asyncio

async def relay(reader, writer):
    try:
        while True:
            chunk = await reader.read(32768)
            if not chunk:
                break
            writer.write(chunk)
            await writer.drain()
    except Exception:
        pass
    finally:
        try:
            writer.close()
        except Exception:
            pass

async def handle_client(client_reader, client_writer):
    try:
        head = await asyncio.wait_for(client_reader.readuntil(b"\r\n\r\n"), timeout=10.0)
        first_line = head.split(b"\r\n", 1)[0]
        target_port = ${port_argo_vl}
        if b"/${urlpath_trojan}" in first_line:
            target_port = ${port_argo_tr}
        upstream_reader, upstream_writer = await asyncio.open_connection("127.0.0.1", target_port)
        upstream_writer.write(head)
        await upstream_writer.drain()
        await asyncio.gather(
            relay(client_reader, upstream_writer),
            relay(upstream_reader, client_writer)
        )
    except Exception:
        try:
            client_writer.close()
        except Exception:
            pass

async def main():
    server = await asyncio.start_server(handle_client, "127.0.0.1", ${port_argo_entry})
    async with server:
        await server.serve_forever()

if __name__ == "__main__":
    asyncio.run(main())
EOF
}
function render_aux_protocol_configs() {
local dir="/opt/allinone_quick"
if [ -x "$dir/snell-server" ] && ! is_protocol_disabled snell; then
cat > "$dir/snell.conf" <<EOF
[snell-server]
listen = ::0:${port_snell}
psk = ${snell_psk}
ipv6 = true
obfs = off
EOF
fi
if [ -x "$dir/juicity-server" ] && ! is_protocol_disabled juicity; then
cat > "$dir/juicity.json" <<EOF
{
  "listen": ":${port_juicity}",
  "users": {
    "${uuid}": "${password_all}"
  },
  "certificate": "/opt/allinone_quick/cert/bing.crt",
  "private_key": "/opt/allinone_quick/cert/bing.key",
  "congestion_control": "bbr",
  "log_level": "error"
}
EOF
fi
local mita_ok_bin="${mita_bin:-}"
if [ -z "$mita_ok_bin" ]; then
if [ -x "$dir/mita" ]; then
mita_ok_bin="$dir/mita"
elif command -v mita >/dev/null 2>&1; then
mita_ok_bin=$(command -v mita)
fi
fi
if [ -n "$mita_ok_bin" ] && [ -x "$mita_ok_bin" ] && ! is_protocol_disabled mieru; then
cat > "$dir/mieru.json" <<EOF
{
  "portBindings": [
    {
      "port": ${port_mieru},
      "protocol": "TCP"
    }
  ],
  "users": [
    {
      "name": "${mieru_user}",
      "password": "${password_all}"
    }
  ],
  "loggingLevel": "ERROR",
  "mtu": 1400
}
EOF
fi
if [ -x "$dir/sudoku" ] && ! is_protocol_disabled sudoku; then
cat > "$dir/sudoku.json" <<EOF
{
  "mode": "server",
  "local_port": ${port_sudoku},
  "key": "${password_all}",
  "aead": "aes-128-gcm",
  "padding_min": 10,
  "padding_max": 30
}
EOF
fi
}
function detect_arch() {
arch_sb=""
arch_cf=""
arch_snell=""
arch_juicity=""
arch_brook=""
arch_mita=""
arch_sudoku=""
case "$(uname -m)" in
x86_64 | x64 | amd64 )
arch_sb="linux-amd64"
arch_cf="linux-amd64"
arch_snell="linux-amd64"
arch_juicity="linux-x86_64"
arch_brook="linux_amd64"
arch_mita="amd64"
arch_sudoku="linux-amd64"
;;
i386 | i686 )
arch_sb="linux-386"
arch_cf="linux-386"
arch_snell="linux-i386"
arch_juicity="linux-x86_32"
arch_brook="linux_386"
arch_mita="386"
arch_sudoku="linux-386"
;;
armv8 | arm64 | aarch64 )
arch_sb="linux-arm64"
arch_cf="linux-arm64"
arch_snell="linux-aarch64"
arch_juicity="linux-arm64"
arch_brook="linux_arm64"
arch_mita="arm64"
arch_sudoku="linux-arm64"
;;
armv7l )
arch_sb="linux-armv7"
arch_cf="linux-arm"
arch_snell="linux-armv7l"
arch_juicity="linux-armv7"
arch_brook="linux_arm7"
arch_mita="arm"
arch_sudoku="linux-armv7"
;;
* )
return 1
;;
esac
return 0
}
function is_elf_binary() {
local f="$1"
[ -s "$f" ] || return 1
local magic=""
magic=$(head -c 4 "$f" 2>/dev/null | od -An -tx1 2>/dev/null | tr -d ' \n\r')
[ "$magic" == "7f454c46" ]
}
GITHUB_PROXY_PREFIXES=(
"https://gh-proxy.com/"
"https://gh-proxy.org/"
"https://edgeone.gh-proxy.org/"
"https://ghproxy.net/"
"https://hk.gh-proxy.org/"
"https://ghproxy.stevenzxs.cn/"
"https://gh.dpik.top/"
"https://ghproxy.lvedong.eu.org/"
"https://accel.cloudflare.nyc.mn/"
)
function is_html_error_page() {
local f="$1"
[ -s "$f" ] || return 0
head -c 512 "$f" 2>/dev/null | LC_ALL=C sed '1s/^\xEF\xBB\xBF//' | LC_ALL=C tr '\r\n' '  ' | LC_ALL=C grep -aqiE '^[[:space:]]*(<!doctype[[:space:]]+html|<html([[:space:]>]|$))' 2>/dev/null
}
function is_deb_file() {
local f="$1"
[ -s "$f" ] || return 1
local magic=""
magic=$(head -c 8 "$f" 2>/dev/null | od -An -tx1 2>/dev/null | tr -d ' \n\r')
[ "$magic" == "213c617263683e0a" ]
}
function validate_downloaded_file() {
local f="$1"
local mode="${2:-nonempty}"
[ -s "$f" ] || return 1
if is_html_error_page "$f"; then
return 1
fi
case "$mode" in
nonempty) return 0 ;;
elf) is_elf_binary "$f" ;;
tar_gz) tar -tzf "$f" >/dev/null 2>&1 ;;
zip) unzip -t "$f" >/dev/null 2>&1 ;;
deb) is_deb_file "$f" ;;
json) LC_ALL=C grep -aqm1 -E '^[[:space:]]*[{\[]' "$f" 2>/dev/null ;;
*) return 0 ;;
esac
}
function download_file_resume_retry() {
local url="$1"
local dest="$2"
local mode="${3:-nonempty}"
local connect_timeout="${4:-8}"
local max_time="${5:-0}"
local label="${6:-$url}"
local attempt=1
local max_attempts=1
local tmp_dl="${dest}.part.$$"
local err_file="${dest}.curl.err.$$"
local rc=0 meta="" http_code="?" downloaded=0 file_size=0 use_resume=0
local err_msg="" reason=""
while [ $attempt -le $max_attempts ]; do
use_resume=0
if [ $attempt -gt 1 ] && [ -s "$tmp_dl" ] && ! is_html_error_page "$tmp_dl"; then
use_resume=1
else
rm -f "$tmp_dl"
fi
if [ $attempt -gt 1 ]; then
if [ $use_resume -eq 1 ]; then
echo -e "${YELLOW}  [重试] ${label} (${attempt}/${max_attempts})，断点续传已下载部分...${NC}" >&2
else
echo -e "${YELLOW}  [重试] ${label} (${attempt}/${max_attempts})...${NC}" >&2
fi
fi
: > "$err_file" 2>/dev/null || err_file="/dev/null"
local -a curl_args=(-fsSL --connect-timeout "$connect_timeout" -o "$tmp_dl" -w '%{http_code}|%{size_download}')
if [ "$max_time" -gt 0 ]; then
curl_args+=(--max-time "$max_time")
else
curl_args+=(--speed-time 45 --speed-limit 512)
fi
if [ $use_resume -eq 1 ]; then
curl_args+=(-C -)
fi
meta=$(curl "${curl_args[@]}" "$url" 2>"$err_file")
rc=$?
http_code="?"
downloaded=0
if [ -n "$meta" ]; then
http_code="${meta%%|*}"
downloaded="${meta#*|}"
if [ "$downloaded" == "$meta" ]; then
downloaded=0
fi
fi
file_size=0
if [ -f "$tmp_dl" ]; then
file_size=$(wc -c < "$tmp_dl" 2>/dev/null | tr -d ' \r\n')
[ -n "$file_size" ] || file_size=0
fi
if [ $rc -eq 0 ]; then
if validate_downloaded_file "$tmp_dl" "$mode"; then
if mv -f "$tmp_dl" "$dest" 2>/dev/null; then
rm -f "$err_file"
return 0
fi
echo -e "${RED}  [失败] ${label}: 无法写入目标文件 ${dest}${NC}" >&2
rm -f "$err_file" "$tmp_dl"
return 1
fi
if is_html_error_page "$tmp_dl"; then
reason="返回了 HTML 错误页，不是有效下载文件"
else
case "$mode" in
elf) reason="文件不是有效 ELF 可执行文件" ;;
tar_gz) reason="文件不是有效的 tar.gz 压缩包" ;;
zip) reason="文件不是有效的 zip 压缩包" ;;
deb) reason="文件不是有效的 .deb 安装包" ;;
json) reason="文件不是有效的 JSON 文本" ;;
*) reason="文件未通过校验" ;;
esac
fi
echo -e "${RED}  [失败] ${label} (${attempt}/${max_attempts}): HTTP ${http_code}，已下载 ${file_size} 字节，但${reason}${NC}" >&2
rm -f "$tmp_dl"
else
err_msg=""
if [ -s "$err_file" ]; then
err_msg=$(tr '\r\n' '  ' < "$err_file" 2>/dev/null | tr -s ' ' 2>/dev/null | cut -c1-240)
fi
echo -e "${RED}  [失败] ${label} (${attempt}/${max_attempts}): curl 退出码 ${rc}，HTTP ${http_code}，本次接收 ${downloaded} 字节，文件大小 ${file_size} 字节${err_msg:+，原因: ${err_msg}}${NC}" >&2
if [ $attempt -lt 2 ] && [ "$file_size" -gt 0 ] && ! is_html_error_page "$tmp_dl"; then
case "$mode" in
elf|tar_gz|zip|deb) max_attempts=2 ;;
esac
fi
if [ -f "$tmp_dl" ] && { [ ! -s "$tmp_dl" ] || is_html_error_page "$tmp_dl"; }; then
rm -f "$tmp_dl"
fi
fi
attempt=$((attempt+1))
done
rm -f "$err_file" "$tmp_dl"
return 1
}
function github_download_with_fallback() {
local url="$1"
local dest="$2"
local mode="${3:-nonempty}"
local connect_timeout="${4:-8}"
local max_time="${5:-0}"
local -a candidates=("$url")
local use_proxy=0
case "$url" in
https://github.com/*|https://api.github.com/*|https://raw.githubusercontent.com/*)
use_proxy=1
;;
esac
if [ $use_proxy -eq 1 ] && [ ${#GITHUB_PROXY_PREFIXES[@]} -gt 0 ]; then
local prefix
for prefix in "${GITHUB_PROXY_PREFIXES[@]}"; do
candidates+=("${prefix}${url}")
done
fi
local candidate=""
local host=""
local label=""
local idx=0
local total=${#candidates[@]}
for candidate in "${candidates[@]}"; do
idx=$((idx+1))
host="${candidate#*://}"
host="${host%%/*}"
if [ $idx -eq 1 ]; then
label="直连 ${host}"
else
label="代理 ${idx}/${total} ${host}"
echo -e "\n${YELLOW}直连或上一个源失败，切换公用 GitHub 代理 (${idx}/${total}): ${host} ...${NC}" >&2
fi
if download_file_resume_retry "$candidate" "$dest" "$mode" "$connect_timeout" "$max_time" "$label"; then
return 0
fi
done
return 1
}
function github_fetch_text() {
local url="$1"
local timeout="${2:-25}"
local tmp_file=""
tmp_file=$(mktemp 2>/dev/null) || tmp_file="/tmp/allinone_gh_text.$$.$RANDOM"
if github_download_with_fallback "$url" "$tmp_file" json 8 "$timeout"; then
cat "$tmp_file"
rm -f "$tmp_file"
return 0
fi
rm -f "$tmp_file"
return 1
}
function install_binary_atomic() {
local src="$1"
local dst="$2"
[ -s "$src" ] || return 1
chmod +x "$src" 2>/dev/null || true
if [ -f "$dst" ]; then
cp -f "$dst" "${dst}.bak" 2>/dev/null || true
fi
cp -f "$src" "${dst}.new" 2>/dev/null || return 1
chmod +x "${dst}.new" 2>/dev/null || true
mv -f "${dst}.new" "$dst" 2>/dev/null || { rm -f "${dst}.new"; return 1; }
return 0
}
function download_singbox() {
show_progress 14 "正在获取官方 Sing-box 稳定版核心..."
local sb_version=""
local sb_api=""
sb_api=$(github_fetch_text "https://api.github.com/repos/SagerNet/sing-box/releases/latest" 25 || true)
if [ -n "$sb_api" ]; then
sb_version=$(printf '%s\n' "$sb_api" | sed -nE 's/.*"tag_name"[[:space:]]*:[[:space:]]*"v?([^"]+)".*/\1/p' | head -n 1)
fi
if [ -z "$sb_version" ]; then
sb_version="1.12.12"
fi
show_progress 18 "正在下载官方 Sing-box v${sb_version} 主力核心 (含 Naive)..."
local tmp_dir="/opt/allinone_quick/.tmp_dl_singbox"
rm -rf "$tmp_dir"
mkdir -p "$tmp_dir"
local sb_url="https://github.com/SagerNet/sing-box/releases/download/v${sb_version}/sing-box-${sb_version}-${arch_sb}.tar.gz"
if github_download_with_fallback "$sb_url" "$tmp_dir/sb.tar.gz" tar_gz \
        && [ -s "$tmp_dir/sb.tar.gz" ] \
        && tar -xzf "$tmp_dir/sb.tar.gz" -C "$tmp_dir" >/dev/null 2>&1; then
local bin_path=""
bin_path=$(find "$tmp_dir" -type f -name "sing-box" 2>/dev/null | head -n 1)
if [ -n "$bin_path" ] && [ -s "$bin_path" ]; then
chmod +x "$bin_path" 2>/dev/null
if "$bin_path" version >/dev/null 2>&1; then
if install_binary_atomic "$bin_path" /opt/allinone_quick/sing-box; then
rm -rf "$tmp_dir"
return 0
fi
fi
fi
fi
rm -rf "$tmp_dir"
return 1
}
function extract_cloudflared_from_deb() {
local deb="$1"
local out="$2"
if ! command -v python3 >/dev/null 2>&1; then
echo -e "${RED}  [失败] 缺少 python3，无法解包 Cloudflare 官方 .deb${NC}" >&2
return 1
fi
python3 - "$deb" "$out" <<'PY'
import io
import sys
import tarfile

deb_path, out_path = sys.argv[1], sys.argv[2]
with open(deb_path, 'rb') as f:
    data = f.read()
if not data.startswith(b'!<arch>\n'):
    sys.exit('不是有效的 .deb (ar) 包')
pos = 8
payload = None
while pos + 60 <= len(data):
    hdr = data[pos:pos + 60]
    name = hdr[:16].decode('ascii', 'ignore').strip().rstrip('/')
    size_field = hdr[48:58].decode('ascii', 'ignore').strip()
    if not size_field:
        break
    try:
        size = int(size_field)
    except ValueError:
        break
    pos += 60
    if name.startswith('data.tar'):
        payload = data[pos:pos + size]
        break
    pos += size + (size & 1)
if payload is None:
    sys.exit('deb 包内未找到 data.tar')
found = False
with tarfile.open(fileobj=io.BytesIO(payload), mode='r:*') as tf:
    for member in tf.getmembers():
        if member.isfile() and (member.name == 'usr/bin/cloudflared' or member.name.endswith('/cloudflared')):
            src = tf.extractfile(member)
            if src is not None:
                with open(out_path, 'wb') as out:
                    while True:
                        chunk = src.read(1024 * 1024)
                        if not chunk:
                            break
                        out.write(chunk)
                found = True
                break
if not found:
    sys.exit('deb 包内未找到 cloudflared 二进制')
PY
}
function download_cloudflared_from_cloudflare_pkg() {
local dest="$1"
local deb_arch=""
case "$arch_cf" in
linux-amd64) deb_arch="amd64" ;;
linux-386) deb_arch="386" ;;
linux-arm64) deb_arch="arm64" ;;
linux-arm) deb_arch="armhf" ;;
*)
echo -e "${RED}  [失败] 未知架构 ${arch_cf}，无法使用 Cloudflare 官方软件源${NC}" >&2
return 1
;;
esac
echo -e "\n${YELLOW}GitHub 源均失败，切换 Cloudflare 官方软件源 (pkg.cloudflare.com) ...${NC}" >&2
local index_url="https://pkg.cloudflare.com/cloudflared/dists/any/main/binary-${deb_arch}/Packages"
local index_err=""
index_err=$(mktemp 2>/dev/null) || index_err="/tmp/allinone_cf_idx_err.$$"
local index_text=""
index_text=$(curl -fsSL --connect-timeout 8 --max-time 30 "$index_url" 2>"$index_err")
local rc=$?
if [ $rc -ne 0 ] || [ -z "$index_text" ]; then
local err_msg=""
err_msg=$(tr '\r\n' '  ' < "$index_err" 2>/dev/null | tr -s ' ' 2>/dev/null | cut -c1-240)
echo -e "${RED}  [失败] Cloudflare 官方包索引: curl 退出码 ${rc}${err_msg:+，原因: ${err_msg}}${NC}" >&2
rm -f "$index_err"
return 1
fi
rm -f "$index_err"
local rel_file=""
local want_sha=""
rel_file=$(printf '%s\n' "$index_text" | sed -n 's/^Filename:[[:space:]]*//p' | head -n 1 | tr -d '\r')
want_sha=$(printf '%s\n' "$index_text" | sed -n 's/^SHA256:[[:space:]]*//p' | head -n 1 | tr -d '\r')
if [ -z "$rel_file" ]; then
echo -e "${RED}  [失败] Cloudflare 官方包索引未找到 Filename 字段${NC}" >&2
return 1
fi
local deb_url="https://pkg.cloudflare.com/cloudflared/${rel_file}"
local tmp_deb="/opt/allinone_quick/.cloudflared.deb"
rm -f "$tmp_deb"
if ! download_file_resume_retry "$deb_url" "$tmp_deb" deb 8 180 "Cloudflare 官方源 ${rel_file##*/}"; then
rm -f "$tmp_deb"
return 1
fi
if [ -n "$want_sha" ] && command -v sha256sum >/dev/null 2>&1; then
local got_sha=""
got_sha=$(sha256sum "$tmp_deb" 2>/dev/null | awk '{print $1}')
if [ "$got_sha" != "$want_sha" ]; then
echo -e "${RED}  [失败] Cloudflare 官方源 .deb SHA256 校验不一致 (期望 ${want_sha:0:12}...，实际 ${got_sha:0:12}...)${NC}" >&2
rm -f "$tmp_deb"
return 1
fi
fi
rm -f "$dest"
if ! extract_cloudflared_from_deb "$tmp_deb" "$dest"; then
echo -e "${RED}  [失败] 无法从 Cloudflare 官方 .deb 提取 cloudflared${NC}" >&2
rm -f "$tmp_deb" "$dest"
return 1
fi
rm -f "$tmp_deb"
chmod +x "$dest" 2>/dev/null || true
if "$dest" --version >/dev/null 2>&1; then
return 0
fi
echo -e "${RED}  [失败] 从 Cloudflare 官方 .deb 提取的 cloudflared 无法运行${NC}" >&2
rm -f "$dest"
return 1
}
function download_cloudflared_from_sourceforge() {
local dest="$1"
echo -e "\n${YELLOW}继续切换 SourceForge 镜像 (cloudflare-tunnel.mirror) ...${NC}" >&2
local sf_err=""
sf_err=$(mktemp 2>/dev/null) || sf_err="/tmp/allinone_sf_err.$$"
local sf_meta=""
sf_meta=$(curl -fsSL --connect-timeout 8 --max-time 20 "https://sourceforge.net/projects/cloudflare-tunnel.mirror/best_release.json" 2>"$sf_err")
local rc=$?
if [ $rc -ne 0 ] || [ -z "$sf_meta" ]; then
local err_msg=""
err_msg=$(tr '\r\n' '  ' < "$sf_err" 2>/dev/null | tr -s ' ' 2>/dev/null | cut -c1-240)
echo -e "${RED}  [失败] SourceForge 版本信息: curl 退出码 ${rc}${err_msg:+，原因: ${err_msg}}${NC}" >&2
rm -f "$sf_err"
return 1
fi
rm -f "$sf_err"
local sf_ver=""
sf_ver=$(printf '%s' "$sf_meta" | grep -oE '/[0-9][0-9][0-9][0-9]\.[0-9]+\.[0-9]+/' | head -n 1 | tr -d '/\r\n')
if [ -z "$sf_ver" ]; then
echo -e "${RED}  [失败] 无法从 SourceForge 接口解析最新版本号${NC}" >&2
return 1
fi
local sf_url="https://sourceforge.net/projects/cloudflare-tunnel.mirror/files/${sf_ver}/cloudflared-${arch_cf}/download"
rm -f "$dest"
if ! download_file_resume_retry "$sf_url" "$dest" elf 8 0 "SourceForge ${sf_ver} ${arch_cf}"; then
rm -f "$dest"
return 1
fi
chmod +x "$dest" 2>/dev/null || true
if "$dest" --version >/dev/null 2>&1; then
return 0
fi
echo -e "${RED}  [失败] SourceForge 下载的 cloudflared 无法运行（可能文件被截断）${NC}" >&2
rm -f "$dest"
return 1
}
function download_cloudflared() {
show_progress 24 "正在下载 Cloudflare Argo 隧道组件..."
local tmp_bin="/opt/allinone_quick/.cloudflared.new"
rm -f "$tmp_bin"
local installed=0
local cf_url="https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-${arch_cf}"
if github_download_with_fallback "$cf_url" "$tmp_bin" elf \
        && [ -s "$tmp_bin" ]; then
chmod +x "$tmp_bin" 2>/dev/null
if "$tmp_bin" --version >/dev/null 2>&1; then
installed=1
else
echo -e "\n${RED}  [失败] GitHub 下载的 cloudflared 无法运行（可能文件被截断），改用备用源${NC}" >&2
rm -f "$tmp_bin"
fi
else
rm -f "$tmp_bin"
fi
if [ $installed -ne 1 ]; then
if download_cloudflared_from_cloudflare_pkg "$tmp_bin"; then
installed=1
fi
fi
if [ $installed -ne 1 ]; then
if download_cloudflared_from_sourceforge "$tmp_bin"; then
installed=1
fi
fi
if [ $installed -eq 1 ] && [ -s "$tmp_bin" ]; then
chmod +x "$tmp_bin" 2>/dev/null
if install_binary_atomic "$tmp_bin" /opt/allinone_quick/cloudflared-linux; then
rm -f "$tmp_bin"
return 0
fi
echo -e "${RED}  [失败] 无法替换 /opt/allinone_quick/cloudflared-linux${NC}" >&2
fi
rm -f "$tmp_bin"
echo -e "\n${RED}Cloudflare Argo 隧道组件下载失败：GitHub、Cloudflare 官方源与 SourceForge 镜像均不可用或校验未通过。${NC}" >&2
return 1
}
function download_snell() {
show_progress 30 "正在下载官方 Snell v4.1.1 双栈服务端..."
local tmp_dir="/opt/allinone_quick/.tmp_dl_snell"
rm -rf "$tmp_dir"
mkdir -p "$tmp_dir"
if curl -fsSL --connect-timeout 15 "https://dl.nssurge.com/snell/snell-server-v4.1.1-${arch_snell}.zip" -o "$tmp_dir/snell.zip" \
        && [ -s "$tmp_dir/snell.zip" ] \
        && unzip -t "$tmp_dir/snell.zip" >/dev/null 2>&1 \
        && unzip -oq "$tmp_dir/snell.zip" -d "$tmp_dir/x" >/dev/null 2>&1; then
local bin_path=""
bin_path=$(find "$tmp_dir/x" -type f -name "snell-server" 2>/dev/null | head -n 1)
if [ -n "$bin_path" ] && is_elf_binary "$bin_path"; then
if install_binary_atomic "$bin_path" /opt/allinone_quick/snell-server; then
rm -rf "$tmp_dir"
return 0
fi
fi
fi
rm -rf "$tmp_dir"
return 1
}
function download_juicity() {
show_progress 35 "正在下载 Juicity 服务端..."
local tmp_dir="/opt/allinone_quick/.tmp_dl_juicity"
rm -rf "$tmp_dir"
mkdir -p "$tmp_dir"
local juicity_url="https://github.com/juicity/juicity/releases/latest/download/juicity-${arch_juicity}.zip"
if github_download_with_fallback "$juicity_url" "$tmp_dir/juicity.zip" zip \
        && [ -s "$tmp_dir/juicity.zip" ] \
        && unzip -t "$tmp_dir/juicity.zip" >/dev/null 2>&1 \
        && unzip -oq "$tmp_dir/juicity.zip" -d "$tmp_dir/x" >/dev/null 2>&1; then
local bin_path=""
bin_path=$(find "$tmp_dir/x" -type f -name "juicity-server" 2>/dev/null | head -n 1)
if [ -n "$bin_path" ] && is_elf_binary "$bin_path"; then
if install_binary_atomic "$bin_path" /opt/allinone_quick/juicity-server; then
rm -rf "$tmp_dir"
return 0
fi
fi
fi
rm -rf "$tmp_dir"
return 1
}
function download_brook() {
show_progress 40 "正在下载 Brook 服务端..."
local tmp_bin="/opt/allinone_quick/.brook.new"
rm -f "$tmp_bin"
local brook_url="https://github.com/txthinking/brook/releases/latest/download/brook_${arch_brook}"
if github_download_with_fallback "$brook_url" "$tmp_bin" elf \
        && is_elf_binary "$tmp_bin"; then
if install_binary_atomic "$tmp_bin" /opt/allinone_quick/brook; then
rm -f "$tmp_bin"
return 0
fi
fi
rm -f "$tmp_bin"
return 1
}
function download_mita() {
show_progress 44 "正在下载并安装 Mieru (mita) 官方服务端..."
local mieru_arch=""
case "$(uname -m)" in
x86_64 | x64 | amd64 ) mieru_arch="amd64" ;;
i386 | i686 ) mieru_arch="386" ;;
armv8 | arm64 | aarch64 ) mieru_arch="arm64" ;;
armv7l ) mieru_arch="armv7" ;;
esac
local tmp_dir="/opt/allinone_quick/.tmp_dl_mita"
rm -rf "$tmp_dir"
mkdir -p "$tmp_dir"
local _bin=""
local _systemd=0
local mita_api=""
mita_api=$(github_fetch_text "https://api.github.com/repos/enfein/mieru/releases/latest" 25 || true)
local mita_tar_url=""
if [ -n "$mita_api" ]; then
mita_tar_url=$(printf '%s\n' "$mita_api" \
            | grep -oE "https://github\.com/enfein/mieru/releases/download/[^\"]*mieru_[^\"]*_linux_${mieru_arch}\.tar\.gz" \
            | tr -d '"' | head -n 1)
fi
if [ -n "$mita_tar_url" ]; then
if github_download_with_fallback "$mita_tar_url" "$tmp_dir/mieru.tar.gz" tar_gz \
            && [ -s "$tmp_dir/mieru.tar.gz" ] \
            && tar -xzf "$tmp_dir/mieru.tar.gz" -C "$tmp_dir" >/dev/null 2>&1; then
local mbin=""
mbin=$(find "$tmp_dir" -type f -name "mita" 2>/dev/null | head -n 1)
if [ -n "$mbin" ] && is_elf_binary "$mbin"; then
if install_binary_atomic "$mbin" /opt/allinone_quick/mita; then
_bin="/opt/allinone_quick/mita"
fi
fi
fi
fi
if [ -z "$_bin" ]; then
local mita_deb_url=""
if [ -n "$mita_api" ]; then
mita_deb_url=$(printf '%s\n' "$mita_api" \
                | grep -oE "https://github\.com/enfein/mieru/releases/download/[^\"]*mita_[^\"]*_${arch_mita}\.deb\"" \
                | tr -d '"' | head -n 1)
fi
if [ -n "$mita_deb_url" ]; then
if github_download_with_fallback "$mita_deb_url" "$tmp_dir/mita.deb" deb \
                && [ -s "$tmp_dir/mita.deb" ]; then
if command -v dpkg >/dev/null 2>&1 && command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
if dpkg -i "$tmp_dir/mita.deb" >/dev/null 2>&1; then
if command -v mita >/dev/null 2>&1; then
_bin=$(command -v mita)
_systemd=1
if [ "$_bin" != "/opt/allinone_quick/mita" ]; then
rm -f /opt/allinone_quick/mita
fi
fi
fi
fi
if [ -z "$_bin" ]; then
if command -v dpkg-deb >/dev/null 2>&1; then
dpkg-deb -x "$tmp_dir/mita.deb" "$tmp_dir/extract" >/dev/null 2>&1
elif command -v ar >/dev/null 2>&1; then
(cd "$tmp_dir" && ar x mita.deb && mkdir -p extract && tar -xf data.tar.* -C extract) >/dev/null 2>&1
fi
local mbin=""
mbin=$(find "$tmp_dir/extract" -type f -name "mita" 2>/dev/null | head -n 1)
if [ -n "$mbin" ] && is_elf_binary "$mbin"; then
if install_binary_atomic "$mbin" /opt/allinone_quick/mita; then
_bin="/opt/allinone_quick/mita"
fi
fi
fi
fi
fi
fi
rm -rf "$tmp_dir"
if [ -n "$_bin" ]; then
mita_bin="$_bin"
mita_systemd=$_systemd
return 0
fi
return 1
}
function download_sudoku() {
show_progress 47 "正在下载 Sudoku 服务端..."
local sudoku_api=""
sudoku_api=$(github_fetch_text "https://api.github.com/repos/SUDOKU-ASCII/sudoku/releases/latest" 25 || true)
local sudoku_url=""
if [ -n "$sudoku_api" ]; then
sudoku_url=$(printf '%s\n' "$sudoku_api" | grep -oE "https://github\.com/SUDOKU-ASCII/sudoku/releases/download/[^\"]*${arch_sudoku}[^\"]*" | head -n 1)
fi
if [ -z "$sudoku_url" ]; then
return 1
fi
local tmp_dir="/opt/allinone_quick/.tmp_dl_sudoku"
rm -rf "$tmp_dir"
mkdir -p "$tmp_dir"
local ok=0
if [[ "$sudoku_url" == *.tar.gz ]]; then
mkdir -p "$tmp_dir/x"
if github_download_with_fallback "$sudoku_url" "$tmp_dir/sudoku.tar.gz" tar_gz \
            && [ -s "$tmp_dir/sudoku.tar.gz" ] \
            && tar -xzf "$tmp_dir/sudoku.tar.gz" -C "$tmp_dir/x" >/dev/null 2>&1; then
local sbin=""
sbin=$(find "$tmp_dir/x" -type f -name "*sudoku*" 2>/dev/null | head -n 1)
if [ -n "$sbin" ] && is_elf_binary "$sbin"; then
if install_binary_atomic "$sbin" /opt/allinone_quick/sudoku; then
ok=1
fi
fi
fi
elif [[ "$sudoku_url" == *.zip ]]; then
mkdir -p "$tmp_dir/x"
if github_download_with_fallback "$sudoku_url" "$tmp_dir/sudoku.zip" zip \
            && [ -s "$tmp_dir/sudoku.zip" ] \
            && unzip -oq "$tmp_dir/sudoku.zip" -d "$tmp_dir/x" >/dev/null 2>&1; then
local sbin=""
sbin=$(find "$tmp_dir/x" -type f -name "*sudoku*" 2>/dev/null | head -n 1)
if [ -n "$sbin" ] && is_elf_binary "$sbin"; then
if install_binary_atomic "$sbin" /opt/allinone_quick/sudoku; then
ok=1
fi
fi
fi
else
if github_download_with_fallback "$sudoku_url" "$tmp_dir/sudoku" elf \
            && is_elf_binary "$tmp_dir/sudoku"; then
if install_binary_atomic "$tmp_dir/sudoku" /opt/allinone_quick/sudoku; then
ok=1
fi
fi
fi
rm -rf "$tmp_dir"
[ "$ok" == "1" ]
}
function get_default_node_tag() {
local hn=""
if command -v hostname >/dev/null 2>&1; then
hn=$(hostname 2>/dev/null || true)
fi
if [ -z "$hn" ] && [ -n "${HOSTNAME:-}" ]; then
hn="$HOSTNAME"
fi
if [ -z "$hn" ] && [ -r /etc/hostname ]; then
hn=$(head -n 1 /etc/hostname 2>/dev/null || true)
fi
hn=$(printf '%s' "$hn" | tr -d '\r\n' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
if [ -z "$hn" ]; then
hn="Allinone_Node"
fi
printf '%s' "$hn" | sed -e 's/ /%20/g' -e 's/,/%2C/g'
}
function get_hostname_display() {
get_default_node_tag | sed -e 's/%20/ /g' -e 's/%2C/,/g'
}
function ensure_opt_targets_file() {
local f="/opt/allinone_quick/opt_targets.conf"
if [ ! -f "$f" ]; then
mkdir -p /opt/allinone_quick 2>/dev/null || true
cat > "$f" <<'EOF'
domain|cf.090227.xyz|优选cf.090227
domain|cloudflare.182682.xyz|优选182682
domain|saas.sin.fan|优选saas.sin.fan
domain|cf.877774.xyz|优选877774
domain|skk.moe|优选skk.moe
EOF
fi
}
function get_opt_preview_host() {
local f="/opt/allinone_quick/opt_targets.conf"
local first=""
if [ -f "$f" ]; then
first=$(awk -F'|' '$1=="domain" && $2!="" {print $2; exit}' "$f" 2>/dev/null)
if [ -z "$first" ]; then
first=$(awk -F'|' '$2!="" {print $2; exit}' "$f" 2>/dev/null)
fi
if [ -z "$first" ]; then
echo "默认 Argo 域名"
return 0
fi
echo "$first"
return 0
fi
echo "cf.090227.xyz"
}
function is_valid_opt_domain() {
local dom="$1"
[ -z "$dom" ] && return 1
case "$dom" in
*'|'*|*'/'*|*' '*) return 1 ;;
esac
[[ "$dom" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]] || return 1
case "$dom" in
*..*) return 1 ;;
esac
return 0
}
function is_valid_ip_addr() {
local ip="$1"
[ -z "$ip" ] && return 1
case "$ip" in
*'|'*|*' '*) return 1 ;;
esac
if command -v python3 >/dev/null 2>&1; then
python3 -c 'import ipaddress,sys; ipaddress.ip_address(sys.argv[1])' "$ip" >/dev/null 2>&1 && return 0
return 1
fi
[[ "$ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
local IFS='.' o
for o in $ip; do
[ "$((10#$o))" -le 255 ] || return 1
done
return 0
}
function normalize_opt_label() {
local raw="$1"
printf '%s' "$raw" | tr -d '|\r\n' | sed -e 's/[[:space:]]/_/g'
}
function render_nodes_and_outputs() {
local dir="/opt/allinone_quick"
ensure_opt_targets_file
local targets_file="/opt/allinone_quick/opt_targets.conf"
local -a opt_domains=()
local -a opt_labels=()
local -a opt_ips=()
local -a opt_ip_labels=()
local _opt_type="" _opt_val="" _opt_label=""
while IFS='|' read -r _opt_type _opt_val _opt_label; do
case "$_opt_type" in
domain)
[ -z "$_opt_val" ] && continue
opt_domains+=("$_opt_val")
opt_labels+=("${_opt_label:-优选$_opt_val}")
;;
ip)
[ -z "$_opt_val" ] && continue
opt_ips+=("$_opt_val")
opt_ip_labels+=("${_opt_label:-优选IP-$_opt_val}")
;;
esac
done < "$targets_file"
local use_opt_domain=0
if [ "$ip_choice" == "4" ]; then
use_opt_domain=1
fi
local direct_host=""
local direct_yaml_host=""
local direct_v4_host=""
local direct_v6_host=""
local direct_v4_yaml=""
local direct_v6_yaml=""
if [ -n "$server_ip" ]; then
direct_v4_host="$server_ip"
direct_v4_yaml="$server_ip"
fi
if [ -n "$server_ipv6" ]; then
direct_v6_host="[${server_ipv6}]"
direct_v6_yaml="${server_ipv6}"
fi
if [ "$VPS_MODE" == "2" ]; then
if [ -n "$direct_v6_host" ]; then
direct_host="$direct_v6_host"
direct_yaml_host="$direct_v6_yaml"
fi
elif [ "$ip_choice" == "3" ] && [ -n "$direct_v4_host" ] && [ -n "$direct_v6_host" ]; then
direct_host="$direct_v4_host"
direct_yaml_host="$direct_v4_yaml"
elif [ "$ip_choice" == "2" ] && [ -n "$server_ipv6" ]; then
direct_host="[${server_ipv6}]"
direct_yaml_host="${server_ipv6}"
elif [ -n "$server_ip" ]; then
direct_host="$server_ip"
direct_yaml_host="$server_ip"
elif [ -n "$server_ipv6" ]; then
direct_host="[${server_ipv6}]"
direct_yaml_host="${server_ipv6}"
fi
show_progress 95 "正在生成全协议 0-RTT URI 链接与 Clash/Mihomo 聚合配置 (Argo 节点 ECH)..."
> /opt/allinone_quick/nodes.txt
> /opt/allinone_quick/surge.conf
cat > /opt/allinone_quick/clash.yaml <<EOF
port: 7890
socks-port: 7891
allow-lan: false
mode: rule
log-level: info
ipv6: true
proxies:
EOF
local proxy_names=()
local argo_host="$argo_domain"
local argo_sni="$argo_domain"
if [ $use_opt_domain -eq 1 ]; then
if [ ${#opt_domains[@]} -gt 0 ]; then
argo_host="${opt_domains[0]}"
argo_sni="${opt_domains[0]}"
else
use_opt_domain=0
fi
fi
local -a argo_domains=("$argo_host")
local -a argo_labels=("默认Argo")
local _oi=0
for _oi in "${!opt_domains[@]}"; do
argo_domains+=("${opt_domains[$_oi]}")
argo_labels+=("${opt_labels[$_oi]}")
done
for _oi in "${!opt_ips[@]}"; do
argo_domains+=("${opt_ips[$_oi]}")
argo_labels+=("${opt_ip_labels[$_oi]}")
done
if ! is_protocol_disabled argo_vless && [ -n "$argo_host" ]; then
for idx in "${!argo_domains[@]}"; do
local d="${argo_domains[$idx]}"
local l="${argo_labels[$idx]}"
local d_uri="$d"
if [[ "$d" == *:* && "$d" != \[* ]]; then
d_uri="[$d]"
fi
local pname="${node_tag}-VLESS-${l}-443"
echo "vless://${uuid}@${d_uri}:443?encryption=none&security=tls&sni=${argo_sni}&type=ws&host=${argo_host}&path=%2F${urlpath_vless}%3Fed%3D2048#${pname}" >> /opt/allinone_quick/nodes.txt
proxy_names+=("$pname")
cat >> /opt/allinone_quick/clash.yaml <<EOF
  - name: "${pname}"
    type: vless
    server: "${d}"
    port: 443
    uuid: ${uuid}
    cipher: auto
    tls: true
    udp: true
    tfo: true
    servername: ${argo_sni}
    ech-opts:
      enable: true
      query-server-name: cloudflare-ech.com
    network: ws
    ws-opts:
      path: /${urlpath_vless}
      max-early-data: 2048
      early-data-header-name: Sec-WebSocket-Protocol
      headers:
        Host: ${argo_host}
EOF
done
fi
if ! is_protocol_disabled argo_trojan && [ -n "$argo_host" ]; then
for idx in "${!argo_domains[@]}"; do
local d="${argo_domains[$idx]}"
local l="${argo_labels[$idx]}"
local d_uri="$d"
if [[ "$d" == *:* && "$d" != \[* ]]; then
d_uri="[$d]"
fi
local pname="${node_tag}-Trojan-${l}-443"
echo "trojan://${uuid}@${d_uri}:443?security=tls&sni=${argo_sni}&type=ws&host=${argo_host}&path=%2F${urlpath_trojan}%3Fed%3D2048#${pname}" >> /opt/allinone_quick/nodes.txt
proxy_names+=("$pname")
cat >> /opt/allinone_quick/clash.yaml <<EOF
  - name: "${pname}"
    type: trojan
    server: "${d}"
    port: 443
    password: ${uuid}
    udp: true
    tfo: true
    sni: ${argo_sni}
    ech-opts:
      enable: true
      query-server-name: cloudflare-ech.com
    network: ws
    ws-opts:
      path: /${urlpath_trojan}
      max-early-data: 2048
      early-data-header-name: Sec-WebSocket-Protocol
      headers:
        Host: ${argo_host}
EOF
done
fi
local extra_nodes_display=""
if [ -n "$direct_host" ]; then
local -a direct_targets=()
local -a direct_yaml_targets=()
local -a direct_labels=()
if [ "$ip_choice" == "3" ] && [ -n "$direct_v4_host" ] && [ -n "$direct_v6_host" ]; then
direct_targets=("$direct_v4_host" "$direct_v6_host")
direct_yaml_targets=("$direct_v4_yaml" "$direct_v6_yaml")
direct_labels=("IPv4" "IPv6")
else
direct_targets=("$direct_host")
direct_yaml_targets=("$direct_yaml_host")
direct_labels=("")
fi
local di
for di in "${!direct_targets[@]}"; do
local dh="${direct_targets[$di]}"
local dyh="${direct_yaml_targets[$di]}"
local dl="${direct_labels[$di]}"
local suffix=""
if [ -n "$dl" ]; then
suffix="-${dl}"
fi
if ! is_protocol_disabled reality; then
local pname_rel="${node_tag}-VLESS-Reality-Vision${suffix}"
echo "vless://${uuid}@${dh}:${port_reality}?encryption=none&flow=xtls-rprx-vision&security=reality&sni=www.bing.com&fp=chrome&pbk=${reality_pub}&sid=${reality_sid}&type=tcp&headerType=none&tfo=1#${pname_rel}" >> /opt/allinone_quick/nodes.txt
proxy_names+=("$pname_rel")
cat >> /opt/allinone_quick/clash.yaml <<EOF
  - name: "${pname_rel}"
    type: vless
    server: ${dyh}
    port: ${port_reality}
    uuid: ${uuid}
    network: tcp
    tls: true
    udp: true
    tfo: true
    flow: xtls-rprx-vision
    servername: www.bing.com
    reality-opts:
      public-key: ${reality_pub}
      short-id: "${reality_sid}"
    client-fingerprint: chrome
EOF
fi
if ! is_protocol_disabled reality_grpc; then
local pname_rel_grpc="${node_tag}-VLESS-Reality-gRPC${suffix}"
echo "vless://${uuid}@${dh}:${port_rel_grpc}?encryption=none&security=reality&sni=www.bing.com&fp=chrome&pbk=${reality_pub}&sid=${reality_sid}&type=grpc&serviceName=${grpc_service}&mode=gun&tfo=1#${pname_rel_grpc}" >> /opt/allinone_quick/nodes.txt
proxy_names+=("$pname_rel_grpc")
cat >> /opt/allinone_quick/clash.yaml <<EOF
  - name: "${pname_rel_grpc}"
    type: vless
    server: ${dyh}
    port: ${port_rel_grpc}
    uuid: ${uuid}
    network: grpc
    tls: true
    udp: true
    tfo: true
    servername: www.bing.com
    grpc-opts:
      grpc-service-name: ${grpc_service}
    reality-opts:
      public-key: ${reality_pub}
      short-id: "${reality_sid}"
    client-fingerprint: chrome
EOF
fi
if ! is_protocol_disabled anytls; then
local pname_any="${node_tag}-AnyTLS-Bing${suffix}"
echo "anytls://${password_all}@${dh}:${port_anytls}?security=tls&sni=www.bing.com&insecure=1&tfo=1#${pname_any}" >> /opt/allinone_quick/nodes.txt
proxy_names+=("$pname_any")
cat >> /opt/allinone_quick/clash.yaml <<EOF
  - name: "${pname_any}"
    type: anytls
    server: ${dyh}
    port: ${port_anytls}
    password: "${password_all}"
    client-fingerprint: chrome
    udp: true
    tfo: true
    sni: www.bing.com
    skip-cert-verify: true
EOF
fi
if ! is_protocol_disabled hy2; then
local pname_hy2="${node_tag}-Hysteria2-Bing${suffix}"
echo "hysteria2://${password_all}@${dh}:${port_hy2}?security=tls&sni=www.bing.com&insecure=1#${pname_hy2}" >> /opt/allinone_quick/nodes.txt
proxy_names+=("$pname_hy2")
cat >> /opt/allinone_quick/clash.yaml <<EOF
  - name: "${pname_hy2}"
    type: hysteria2
    server: ${dyh}
    port: ${port_hy2}
    password: "${password_all}"
    sni: www.bing.com
    skip-cert-verify: true
    alpn:
      - h3
EOF
fi
if ! is_protocol_disabled tuic; then
local pname_tuic="${node_tag}-TUICv5-Bing${suffix}"
echo "tuic://${uuid}:${password_all}@${dh}:${port_tuic}?security=tls&congestion_control=bbr&alpn=h3&sni=www.bing.com&udp_relay_mode=native&reduce_rtt=1&allow_insecure=1#${pname_tuic}" >> /opt/allinone_quick/nodes.txt
proxy_names+=("$pname_tuic")
cat >> /opt/allinone_quick/clash.yaml <<EOF
  - name: "${pname_tuic}"
    type: tuic
    server: ${dyh}
    port: ${port_tuic}
    uuid: ${uuid}
    password: "${password_all}"
    alpn:
      - h3
    disable-sni: false
    reduce-rtt: true
    udp-relay-mode: native
    congestion-controller: bbr
    sni: www.bing.com
    skip-cert-verify: true
EOF
fi
if [ "$naive_supported" -eq 1 ] && ! is_protocol_disabled naive; then
local pname_naive="${node_tag}-Naive-Bing${suffix}"
local uri_naive="naive+https://${naive_user}:${password_all}@${dh}:${port_naive}?padding=true&security=tls&sni=www.bing.com&insecure=1#${pname_naive}"
echo "$uri_naive" >> /opt/allinone_quick/nodes.txt
extra_nodes_display+="[NaiveProxy${suffix}] ${uri_naive}\n"
fi
if [ "$juicity_ok" -eq 1 ] && ! is_protocol_disabled juicity; then
local pname_juicity="${node_tag}-Juicity-Bing${suffix}"
local uri_juicity="juicity://${uuid}:${password_all}@${dh}:${port_juicity}?congestion_control=bbr&sni=www.bing.com&allow_insecure=1#${pname_juicity}"
echo "$uri_juicity" >> /opt/allinone_quick/nodes.txt
extra_nodes_display+="[Juicity${suffix}]    ${uri_juicity}\n"
fi
if [ "$brook_ok" -eq 1 ] && ! is_protocol_disabled brook; then
local pname_brook="${node_tag}-Brook${suffix}"
local uri_brook="brook://server?server=${dh}:${port_brook}&password=${password_all}&name=${pname_brook}"
echo "$uri_brook" >> /opt/allinone_quick/nodes.txt
extra_nodes_display+="[Brook${suffix}]      ${uri_brook}\n"
fi
if [ "$mieru_ok" -eq 1 ] && ! is_protocol_disabled mieru; then
local pname_mieru="${node_tag}-Mieru${suffix}"
proxy_names+=("$pname_mieru")
cat >> /opt/allinone_quick/clash.yaml <<EOF
  - name: "${pname_mieru}"
    type: mieru
    server: ${dyh}
    port: ${port_mieru}
    transport: TCP
    username: "${mieru_user}"
    password: "${password_all}"
    multiplexing: MULTIPLEXING_LOW
    handshake-mode: HANDSHAKE_STANDARD
EOF
extra_nodes_display+="[Mieru${suffix}]      server=${dyh} | port=${port_mieru} | user=${mieru_user} | pass=${password_all} | transport=TCP\n"
fi
if [ "$sudoku_ok" -eq 1 ] && ! is_protocol_disabled sudoku; then
local pname_sudoku="${node_tag}-Sudoku${suffix}"
proxy_names+=("$pname_sudoku")
cat >> /opt/allinone_quick/clash.yaml <<EOF
  - name: "${pname_sudoku}"
    type: sudoku
    server: ${dyh}
    port: ${port_sudoku}
    key: "${password_all}"
    aead-method: aes-128-gcm
    padding-min: 10
    padding-max: 30
EOF
extra_nodes_display+="[Sudoku${suffix}]     server=${dyh} | port=${port_sudoku} | key=${password_all} | aead=aes-128-gcm\n"
fi
done
fi
if [ -n "$server_ipv6" ] && ! is_protocol_disabled ss; then
local ss_user_info="${ss_method}:${ss_password}"
local ss_base64=""
ss_base64=$(echo -n "$ss_user_info" | b64_encode_noline)
local pname_ss6="${node_tag}-SS-IPv6"
echo "ss://${ss_base64}@[${server_ipv6}]:${port_ss_v6}?tfo=1#${pname_ss6}" >> /opt/allinone_quick/nodes.txt
proxy_names+=("$pname_ss6")
cat >> /opt/allinone_quick/clash.yaml <<EOF
  - name: "${pname_ss6}"
    type: ss
    server: "${server_ipv6}"
    port: ${port_ss_v6}
    cipher: ${ss_method}
    password: "${ss_password}"
    udp: true
    tfo: true
EOF
fi
local snell_display_lines=""
if [ "$snell_installed" -eq 1 ] && ! is_protocol_disabled snell; then
if [ "$VPS_MODE" != "2" ] && [ -n "$server_ip" ]; then
local pname_snell_v4="${node_tag}-Snell-IPv4"
proxy_names+=("$pname_snell_v4")
cat >> /opt/allinone_quick/clash.yaml <<EOF
  - name: "${pname_snell_v4}"
    type: snell
    server: ${server_ip}
    port: ${port_snell}
    psk: "${snell_psk}"
    version: 4
    udp: true
    tfo: true
EOF
local surge_v4="${pname_snell_v4} = snell, ${server_ip}, ${port_snell}, psk=${snell_psk}, version=4, reuse=true, tfo=true"
echo "$surge_v4" >> /opt/allinone_quick/surge.conf
snell_display_lines+="${surge_v4}\n"
fi
if [ -n "$server_ipv6" ]; then
local pname_snell_v6="${node_tag}-Snell-IPv6"
proxy_names+=("$pname_snell_v6")
cat >> /opt/allinone_quick/clash.yaml <<EOF
  - name: "${pname_snell_v6}"
    type: snell
    ip-version: ipv6
    server: "${server_ipv6}"
    port: ${port_snell}
    psk: "${snell_psk}"
    version: 4
    udp: true
    tfo: true
EOF
local surge_v6="${pname_snell_v6} = snell, ${server_ipv6}, ${port_snell}, psk=${snell_psk}, version=4, reuse=true, tfo=true"
echo "$surge_v6" >> /opt/allinone_quick/surge.conf
snell_display_lines+="${surge_v6}\n"
fi
fi
cat >> /opt/allinone_quick/clash.yaml <<EOF
proxy-groups:
  - name: PROXY
    type: select
    proxies:
EOF
for pname in "${proxy_names[@]}"; do
echo "      - \"${pname}\"" >> /opt/allinone_quick/clash.yaml
done
cat >> /opt/allinone_quick/clash.yaml <<EOF
rules:
  - MATCH,PROXY
EOF
show_progress 98 "正在编码 Base64 订阅并拉起本地 HTTP 订阅服务..."
b64_encode_noline < /opt/allinone_quick/nodes.txt > /opt/allinone_quick/sub.txt
local sub_port
sub_port=$(get_or_create_sub_port)
local sub_token
sub_token=$(get_or_create_sub_token)
local sub_host=""
if [ "$ip_choice" == "2" ] && [ -n "$server_ipv6" ]; then
sub_host="[${server_ipv6}]"
elif [ -n "$server_ip" ]; then
sub_host="$server_ip"
elif [ -n "$server_ipv6" ]; then
sub_host="[${server_ipv6}]"
else
sub_host="$argo_domain"
fi
local sub_host_v6=""
local sub_v6_note=""
if [ "$ip_choice" == "3" ] && [ -n "$server_ipv6" ]; then
sub_host_v6="[${server_ipv6}]"
sub_v6_note="- IPv6 订阅入口: http://${sub_host_v6}:${sub_port}/${sub_token}/sub.txt"
fi
sync_to_static_web "/opt/allinone_quick" "$sub_token"
start_sub_server "/var/www/allinone_sub" "$sub_port"
local sub_online_url="http://${sub_host}:${sub_port}/${sub_token}/sub.txt"
local clash_online_url="http://${sub_host}:${sub_port}/${sub_token}/clash.yaml"
local cc_active
cc_active=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo "default")
local qdisc_active
qdisc_active=$(sysctl -n net.core.default_qdisc 2>/dev/null || echo "default")
local tfo_active
tfo_active=$(sysctl -n net.ipv4.tcp_fastopen 2>/dev/null || echo "0")
local rmem_mb
rmem_mb=$(awk '{printf "%.0f", $1/1048576}' /proc/sys/net/core/rmem_max 2>/dev/null || echo "32")
local direct_hint=""
if [ -z "$direct_host" ]; then
if [ "$VPS_MODE" == "2" ]; then
direct_hint="- NAT 模式下未检测到可用公网 IPv6：本次仅生成 Argo (VLESS / Trojan) 节点，直连协议已全部跳过"
else
direct_hint="- 未检测到可用公网 IP：本次仅生成 Argo (VLESS / Trojan) 节点，直连协议已全部跳过"
fi
fi
local vps_mode_label="独立IP VPS"
local no_direct_msg="未检测到可用公网 IP，跳过直连协议生成"
local no_snell_msg="未检测到可用公网 IP，跳过 Snell 生成"
if [ "$VPS_MODE" == "2" ]; then
vps_mode_label="NAT VPS (仅保留 Argo + IPv6 节点 | 自定义订阅端口: ${sub_port})"
no_direct_msg="NAT 模式下未检测到可用公网 IPv6，已跳过直连协议生成（仅保留 Argo 节点）"
no_snell_msg="NAT 模式下未检测到可用公网 IPv6，已跳过 Snell 生成"
fi
cat > /opt/allinone_quick/v2ray.txt <<EOF
======================= 一键全协议梭哈节点列表 ========================
[v2ray.txt 生成脚本版本]: ${SCRIPT_VERSION}
[运行模式]: ${vps_mode_label}
[核心运行状态]:
  ├─ 1080P/4K 内核网络调优 : 拥塞控制=${cc_active} | 队列=${qdisc_active} | 缓冲上限=${rmem_mb}MB | TFO=${tfo_active}
  ├─ 官方 Sing-box 主力进程 : ${sb_status} (含 Naive / WS EarlyData 2048 / TUIC 0-RTT)
  ├─ NaiveProxy 入站状态    : ${naive_status}
  ├─ Snell 双栈守护进程     : ${snell_status}
  ├─ Juicity 守护进程       : ${juicity_status}
  ├─ Brook 守护进程         : ${brook_status}
  ├─ Mieru (mita) 守护进程  : ${mieru_status}
  └─ Sudoku 守护进程        : ${sudoku_status}

[隧道模式]: $([ "$tunnel_mode" == "2" ] && echo "固定隧道 (${custom_argo_domain})" || echo "临时隧道")
[单 Argo 共用域名]: ${argo_domain}
  ├─ VLESS  WebSocket 路径: /${urlpath_vless}?ed=2048 (0-RTT | Clash ECH 已启用)
  └─ Trojan WebSocket 路径: /${urlpath_trojan}?ed=2048 (0-RTT | Clash ECH 已启用)
[Argo 本地入口端口]: ${port_argo_entry} (/opt/allinone_quick/argo_router.py 按路径分流)

[节点前缀]: ${node_tag} (${node_tag_source})
[IP 选择]: $([ "$ip_choice" == "2" ] && echo "IPv6 优先" || { [ "$ip_choice" == "3" ] && echo "双栈 IPv4+IPv6" || { [ "$ip_choice" == "4" ] && echo "优选域名" || echo "IPv4 优先"; }; }) | 直连地址: $([ "$ip_choice" == "3" ] && echo "${server_ip} + ${server_ipv6}" || echo "${direct_host:-无}")
[Argo Host/SNI]: ${argo_host} / ${argo_sni}

[URI 通用节点链接 (Argo / Reality / AnyTLS / HY2 / TUIC / Naive / Juicity / Brook / SS-IPv6)]
$(cat /opt/allinone_quick/nodes.txt)

[新增协议参数明细 (Naive / Juicity / Brook / Mieru / Sudoku)]
$(echo -e "${extra_nodes_display:-${no_direct_msg}}")
[Snell 双栈专属配置 (Surge / Clash Verge / Mihomo)]
$(echo -e "${snell_display_lines:-${no_snell_msg}}")
======================== 端口与证书说明 ========================
- 固定直连端口段: ${port_reality} - ${port_sudoku} (已永久保存至 /etc/allinone_base_port，重复运行不换端口)
- 订阅服务端口: ${sub_port} | 随机安全路径: /${sub_token} (已永久保存，重新梭哈无需重新导入)
- 全链路 0-RTT 已启用: WS EarlyData=2048 / TUIC 0-RTT Handshake / TCP Fast Open (TFO)
- Argo 节点 443 端口可按需替换为 CF 其它 TLS 端口: 2053, 2083, 2087, 2096, 8443
- Clash Argo 节点已启用 ECH (query-server-name: cloudflare-ech.com)，需 Mihomo 内核支持 DoH 使用
- AnyTLS / Hysteria2 / TUIC / Naive / Juicity 均已自动签发 www.bing.com 证书 (客户端需开启跳过证书验证)
- VLESS Reality 共用参数 -> 伪装域名: www.bing.com | PublicKey: ${reality_pub} | ShortID: ${reality_sid}
  ├─ Reality Vision 端口: ${port_reality}
  └─ Reality gRPC   端口: ${port_rel_grpc} (ServiceName: ${grpc_service})
${direct_hint}

[443 节点排障提示]
- 若自建域名 443 节点全部不通：先确认 Cloudflare 控制台该 Hostname 的 Service 为 http://localhost:${port_argo_entry}，且 SSL/TLS 模式为 Full
- 本机可执行 curl -6 -k -I https://${argo_sni}/ 验证边缘连通；若超时多为本地域名污染/封锁，重新部署并选择「4. 优选域名」即可
- 云服务器安全组需放行 TCP ${port_argo_entry} 与 ${port_argo_vl}、${port_argo_tr} (仅本地回环使用，若走容器请放行)

======================== 客户端订阅及导入链接 ========================
本机订阅端口: ${sub_port} | 随机安全路径: /${sub_token}

1. 通用在线订阅链接 (v2rayN / NekoBox / Shadowrocket / Karing):
${sub_online_url}

2. v2rayN / NekoBox 一键导入链接:
sub://${sub_online_url}

3. Clash Verge Rev / Mihomo 一键导入配置:
clash://install-config?url=${clash_online_url}

4. Clash / Mihomo 在线 YAML 直链:
${clash_online_url}
${sub_v6_note}

快捷启动命令: aio
快捷查看节点: aio nodes
快捷卸载命令: aio uninstall
=====================================================================
EOF
write_restart_env
}
function require_installed() {
if [ ! -f /opt/allinone_quick/restart.env ]; then
echo -e "${RED}未检测到已安装环境（缺少 /opt/allinone_quick/restart.env），请先执行「1. 安装/重装」。${NC}"
pause_any_key
return 1
fi
return 0
}
function write_restart_env() {
local dir="/opt/allinone_quick"
local _sub_port="${sub_port:-}"
if [ -z "$_sub_port" ] && [ -f /etc/allinone_sub_port ]; then
_sub_port=$(tr -d ' \r\n' < /etc/allinone_sub_port 2>/dev/null)
fi
cat > "$dir/restart.env" <<EOF
# auto-generated by $SCRIPT_VERSION, used by restart_all_services()
VPS_MODE=${VPS_MODE:-1}
NAT_SUB_PORT=${NAT_SUB_PORT:-}
TUNNEL_MODE=${tunnel_mode:-2}
CUSTOM_ARGO_DOMAIN=${custom_argo_domain:-}
ARGO_DOMAIN=${argo_domain:-}
IP_CHOICE=${ip_choice:-1}
IPS=${ips:-4}
PORT_ARGO_ENTRY=${port_argo_entry:-}
PORT_ARGO_VL=${port_argo_vl:-}
PORT_ARGO_TR=${port_argo_tr:-}
PORT_REALITY=${port_reality:-}
PORT_ANYTLS=${port_anytls:-}
PORT_HY2=${port_hy2:-}
PORT_TUIC=${port_tuic:-}
PORT_SNELL=${port_snell:-}
PORT_SS_V6=${port_ss_v6:-}
PORT_REL_GRPC=${port_rel_grpc:-}
PORT_NAIVE=${port_naive:-}
PORT_JUICITY=${port_juicity:-}
PORT_BROOK=${port_brook:-}
PORT_MIERU=${port_mieru:-}
PORT_SUDOKU=${port_sudoku:-}
SUB_PORT=${_sub_port}
SUB_TOKEN=${sub_token:-}
PASSWORD_ALL=${password_all:-}
UUID=${uuid:-}
MIERU_USER=${mieru_user:-}
NAIVE_SUPPORTED=${naive_supported:-1}
SNELL_INSTALLED=${snell_installed:-0}
JUICITY_OK=${juicity_ok:-0}
BROOK_OK=${brook_ok:-0}
MIERU_OK=${mieru_ok:-0}
SUDOKU_OK=${sudoku_ok:-0}
NODE_TAG=${node_tag:-Allinone_Node}
NODE_TAG_SOURCE=${node_tag_source:-}
SERVER_IP=${server_ip:-}
SERVER_IPV6=${server_ipv6:-}
REALITY_PRIV=${reality_priv:-}
REALITY_PUB=${reality_pub:-}
REALITY_SID=${reality_sid:-}
NAIVE_USER=${naive_user:-}
SS_METHOD=${ss_method:-aes-128-gcm}
SS_PASSWORD=${ss_password:-}
SNELL_PSK=${snell_psk:-}
URLPATH_VLESS=${urlpath_vless:-}
URLPATH_TROJAN=${urlpath_trojan:-}
GRPC_SERVICE=${grpc_service:-}
DISABLED_PROTOCOLS=${DISABLED_PROTOCOLS:-}
EOF
chmod 600 "$dir/restart.env" 2>/dev/null || true
}
function update_cloudflared_ingress_port() {
if [ "${tunnel_mode:-}" == "2" ] && [ -f /etc/cloudflared/config.yml ] && [ -n "${port_argo_entry:-}" ]; then
sed -i -E "s#(service:[[:space:]]*http://(localhost|127\.0\.0\.1|\[::1\]):)[0-9]+#\1${port_argo_entry}#" /etc/cloudflared/config.yml 2>/dev/null || true
fi
}
function apply_changes_and_restart() {
update_cloudflared_ingress_port
render_singbox_config
render_argo_router_config
render_aux_protocol_configs
write_restart_env
restart_all_services 1
collect_runtime_status
render_nodes_and_outputs
echo ""
}
function remove_boot_systemd_unit() {
if command -v systemctl >/dev/null 2>&1; then
systemctl disable allinone-proxy.service >/dev/null 2>&1 || true
fi
rm -f /etc/systemd/system/allinone-proxy.service /etc/systemd/system/multi-user.target.wants/allinone-proxy.service >/dev/null 2>&1
if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
systemctl daemon-reload >/dev/null 2>&1 || true
fi
}
function remove_boot_openrc_hook() {
if command -v rc-update >/dev/null 2>&1; then
rc-update del allinone-proxy default >/dev/null 2>&1 || true
fi
rm -f /etc/init.d/allinone-proxy >/dev/null 2>&1
}
function remove_boot_cron_hook() {
if command -v crontab >/dev/null 2>&1; then
local ct=""
ct=$(crontab -l 2>/dev/null || true)
if [ -n "$ct" ] && printf '%s\n' "$ct" | grep -qE 'allinone_quick/boot_start\.sh|# allinone-proxy-autostart'; then
printf '%s\n' "$ct" | grep -vF 'allinone_quick/boot_start.sh' | grep -vF '# allinone-proxy-autostart' | crontab - >/dev/null 2>&1 || true
fi
fi
}
function remove_boot_rclocal_hook() {
if [ -f /etc/rc.local ] && grep -qE 'allinone_quick/boot_start\.sh|# allinone-proxy-autostart' /etc/rc.local 2>/dev/null; then
local tmp=""
tmp=$(mktemp 2>/dev/null) || tmp="/etc/rc.local.allinone.$$"
grep -vE 'allinone_quick/boot_start\.sh|# allinone-proxy-autostart' /etc/rc.local > "$tmp" 2>/dev/null || true
cat "$tmp" > /etc/rc.local 2>/dev/null || true
rm -f "$tmp"
fi
}
function remove_boot_autostart() {
local stop_now="${1:-0}"
if [ "$stop_now" == "1" ] && command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
systemctl disable --now allinone-proxy.service >/dev/null 2>&1 || true
fi
remove_boot_systemd_unit
remove_boot_openrc_hook
remove_boot_cron_hook
remove_boot_rclocal_hook
rm -f /opt/allinone_quick/autostart.mode 2>/dev/null || true
}
function setup_boot_autostart() {
local dir="/opt/allinone_quick"
[ -d "$dir" ] || return 1
local boot_tmp="$dir/.boot_start.sh.$$"
cat > "$boot_tmp" <<'BOOT_EOF'
#!/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
dir="/opt/allinone_quick"
envf="$dir/restart.env"
log="$dir/autostart.log"
[ -f "$envf" ] || exit 0
if [ -f "$log" ] && [ "$(wc -c < "$log" 2>/dev/null || echo 0)" -gt 262144 ]; then
tail -n 500 "$log" > "$log.tmp" 2>/dev/null && mv -f "$log.tmp" "$log"
fi
exec >>"$log" 2>&1
echo "=== allinone-proxy autostart $(date '+%Y-%m-%d %H:%M:%S') ==="
cd "$dir" 2>/dev/null || true
TUNNEL_MODE="2"
IPS="4"
PORT_ARGO_ENTRY=""
SUB_PORT=""
PASSWORD_ALL=""
PORT_BROOK=""
DISABLED_PROTOCOLS=""
while IFS='=' read -r k v; do
v="${v%$'\r'}"
case "$k" in
TUNNEL_MODE) TUNNEL_MODE="$v" ;;
IPS) IPS="$v" ;;
PORT_ARGO_ENTRY) PORT_ARGO_ENTRY="$v" ;;
SUB_PORT) SUB_PORT="$v" ;;
PASSWORD_ALL) PASSWORD_ALL="$v" ;;
PORT_BROOK) PORT_BROOK="$v" ;;
DISABLED_PROTOCOLS) DISABLED_PROTOCOLS="$v" ;;
esac
done < "$envf"
function is_disabled() {
case ",${DISABLED_PROTOCOLS}," in
*",$1,"*) return 0 ;;
esac
return 1
}
sb_enabled=0
for _p in argo_vless argo_trojan reality reality_grpc anytls naive hy2 tuic ss; do
if ! is_disabled "$_p"; then
sb_enabled=1
break
fi
done
argo_enabled=1
if is_disabled argo_vless && is_disabled argo_trojan; then
argo_enabled=0
fi
if [ "$sb_enabled" -eq 1 ] && [ -x "$dir/sing-box" ] && [ -f "$dir/singbox.json" ]; then
nohup "$dir/sing-box" run -c "$dir/singbox.json" </dev/null >"$dir/singbox.log" 2>&1 &
echo $! > "$dir/singbox.pid"
echo "[start] sing-box pid=$!"
else
echo "[skip] sing-box"
fi
if [ "$argo_enabled" -eq 1 ] && command -v python3 >/dev/null 2>&1 && [ -f "$dir/argo_router.py" ]; then
nohup python3 "$dir/argo_router.py" </dev/null >/dev/null 2>&1 &
echo $! > "$dir/argo_router.pid"
echo "[start] argo_router pid=$!"
else
echo "[skip] argo_router"
fi
if [ "$argo_enabled" -eq 1 ] && [ -x "$dir/cloudflared-linux" ]; then
if [ "${TUNNEL_MODE:-2}" == "2" ]; then
if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ] && [ -f /etc/systemd/system/cloudflared.service ]; then
systemctl enable cloudflared >/dev/null 2>&1 || true
systemctl start cloudflared >/dev/null 2>&1 || true
echo "[start] cloudflared.service"
elif [ -f /etc/cloudflared/config.yml ]; then
: > "$dir/cloudflared.log"
nohup "$dir/cloudflared-linux" --edge-ip-version "${IPS:-4}" --config /etc/cloudflared/config.yml tunnel run </dev/null >"$dir/cloudflared.log" 2>&1 &
echo $! > "$dir/cf_main.pid"
echo "[start] cloudflared fixed pid=$!"
else
echo "[skip] cloudflared config missing"
fi
else
nohup "$dir/cloudflared-linux" tunnel --url "http://127.0.0.1:${PORT_ARGO_ENTRY:-8880}" --no-autoupdate --edge-ip-version "${IPS:-4}" --protocol http2 </dev/null >"$dir/argo_main.log" 2>&1 &
echo $! > "$dir/cf_main.pid"
echo "[start] cloudflared quick pid=$!"
fi
else
echo "[skip] cloudflared"
fi
if ! is_disabled snell && [ -x "$dir/snell-server" ] && [ -f "$dir/snell.conf" ]; then
nohup "$dir/snell-server" -c "$dir/snell.conf" </dev/null >"$dir/snell.log" 2>&1 &
snell_pid=$!
echo "$snell_pid" > "$dir/snell.pid"
sleep 0.4
if ! kill -0 "$snell_pid" 2>/dev/null; then
sed -i "s|::0|0.0.0.0|g" "$dir/snell.conf" 2>/dev/null
nohup "$dir/snell-server" -c "$dir/snell.conf" </dev/null >"$dir/snell.log" 2>&1 &
snell_pid=$!
echo "$snell_pid" > "$dir/snell.pid"
fi
echo "[start] snell pid=$snell_pid"
fi
if ! is_disabled juicity && [ -x "$dir/juicity-server" ] && [ -f "$dir/juicity.json" ]; then
nohup "$dir/juicity-server" run -c "$dir/juicity.json" </dev/null >"$dir/juicity.log" 2>&1 &
echo $! > "$dir/juicity.pid"
echo "[start] juicity pid=$!"
fi
if ! is_disabled brook && [ -x "$dir/brook" ] && [ -n "$PORT_BROOK" ] && [ -n "$PASSWORD_ALL" ]; then
nohup "$dir/brook" server -l ":${PORT_BROOK}" -p "${PASSWORD_ALL}" </dev/null >"$dir/brook.log" 2>&1 &
echo $! > "$dir/brook.pid"
echo "[start] brook pid=$!"
fi
if ! is_disabled mieru && [ -f "$dir/mieru.json" ]; then
mita_bin=""
if [ -x "$dir/mita" ]; then
mita_bin="$dir/mita"
elif command -v mita >/dev/null 2>&1; then
mita_bin=$(command -v mita)
fi
mita_unit=0
mita_use_systemd=0
if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ] && systemctl list-unit-files 2>/dev/null | grep -q '^mita\.service'; then
mita_unit=1
fi
if [ "$mita_unit" -eq 1 ] && [ -n "$mita_bin" ] && [ "$mita_bin" != "$dir/mita" ]; then
mita_use_systemd=1
fi
if [ -n "$mita_bin" ]; then
if [ "$mita_use_systemd" -eq 1 ]; then
systemctl daemon-reload >/dev/null 2>&1 || true
systemctl enable mita >/dev/null 2>&1 || true
systemctl restart mita >/dev/null 2>&1 || true
echo "[start] mita.service"
else
if [ "$mita_unit" -eq 1 ]; then
systemctl disable mita >/dev/null 2>&1 || true
fi
mkdir -p /var/run/mita /etc/mita /var/cache/mita
nohup "$mita_bin" run </dev/null >"$dir/mita.log" 2>&1 &
echo $! > "$dir/mita.pid"
m_wait=0
while [ ! -S /var/run/mita/mita.sock ] && [ "$m_wait" -lt 10 ]; do
sleep 0.5
m_wait=$((m_wait+1))
done
if [ -S /var/run/mita/mita.sock ]; then
"$mita_bin" stop >/dev/null 2>&1 || true
"$mita_bin" replace config "$dir/mieru.json" >"$dir/mita_apply.log" 2>&1 || "$mita_bin" apply config "$dir/mieru.json" >"$dir/mita_apply.log" 2>&1
"$mita_bin" start >"$dir/mita_start.log" 2>&1
echo "[start] mita"
else
echo "[warn] mita socket not ready"
fi
fi
fi
fi
if ! is_disabled sudoku && [ -x "$dir/sudoku" ] && [ -f "$dir/sudoku.json" ]; then
nohup "$dir/sudoku" -c "$dir/sudoku.json" </dev/null >"$dir/sudoku.log" 2>&1 &
echo $! > "$dir/sudoku.pid"
echo "[start] sudoku pid=$!"
fi
if [ -n "$SUB_PORT" ] && [ -d /var/www/allinone_sub ] && command -v python3 >/dev/null 2>&1; then
nohup python3 -m http.server "$SUB_PORT" --bind :: --directory /var/www/allinone_sub </dev/null >/dev/null 2>&1 &
echo $! > "$dir/sub_http.pid"
echo "[start] sub_http pid=$! port=$SUB_PORT"
fi
echo "=== done ==="
exit 0
BOOT_EOF
if ! bash -n "$boot_tmp" 2>/dev/null; then
rm -f "$boot_tmp"
echo -e "${RED}开机自启启动脚本语法校验失败。${NC}"
return 1
fi
chmod 700 "$boot_tmp" 2>/dev/null || true
mv -f "$boot_tmp" "$dir/boot_start.sh" 2>/dev/null || { rm -f "$boot_tmp"; return 1; }
local mode="none"
if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
remove_boot_openrc_hook
remove_boot_cron_hook
remove_boot_rclocal_hook
mkdir -p /etc/systemd/system >/dev/null 2>&1
local unit_tmp="/etc/systemd/system/.allinone-proxy.service.$$"
cat > "$unit_tmp" <<'UNIT_EOF'
[Unit]
Description=Allinone Quick Proxy Services Autostart
Wants=network-online.target
After=network-online.target network.target
ConditionPathExists=/opt/allinone_quick/boot_start.sh

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/bash /opt/allinone_quick/boot_start.sh
TimeoutStartSec=0
User=root

[Install]
WantedBy=multi-user.target
UNIT_EOF
mv -f "$unit_tmp" /etc/systemd/system/allinone-proxy.service 2>/dev/null || rm -f "$unit_tmp"
systemctl daemon-reload >/dev/null 2>&1 || true
if systemctl enable allinone-proxy.service >/dev/null 2>&1; then
mode="systemd"
else
rm -f /etc/systemd/system/allinone-proxy.service 2>/dev/null || true
fi
elif command -v rc-update >/dev/null 2>&1 && [ -d /etc/init.d ] && { command -v openrc-run >/dev/null 2>&1 || [ -x /sbin/openrc-run ] || [ -x /usr/sbin/openrc-run ]; }; then
remove_boot_systemd_unit
remove_boot_cron_hook
remove_boot_rclocal_hook
cat > /etc/init.d/allinone-proxy <<'OPENRC_EOF'
#!/sbin/openrc-run
description="Allinone Quick Proxy Services Autostart"
depend() {
need net
after firewall
}
start() {
ebegin "Starting Allinone proxy services"
/bin/bash /opt/allinone_quick/boot_start.sh
eend $?
}
stop() {
ebegin "Stopping Allinone proxy services"
pkill -f '/opt/allinone_quick/' >/dev/null 2>&1 || true
pkill -f 'http.server .*--directory /var/www/allinone_sub' >/dev/null 2>&1 || true
eend 0
}
OPENRC_EOF
chmod +x /etc/init.d/allinone-proxy 2>/dev/null || true
if rc-update add allinone-proxy default >/dev/null 2>&1; then
mode="openrc"
fi
elif command -v crontab >/dev/null 2>&1; then
remove_boot_systemd_unit
remove_boot_openrc_hook
remove_boot_rclocal_hook
local cron_tmp=""
cron_tmp=$(mktemp 2>/dev/null) || cron_tmp="/tmp/allinone_cron.$$"
{
crontab -l 2>/dev/null | grep -vF 'allinone_quick/boot_start.sh' | grep -vF '# allinone-proxy-autostart'
echo '# allinone-proxy-autostart'
echo '@reboot /bin/bash /opt/allinone_quick/boot_start.sh >/dev/null 2>&1'
} > "$cron_tmp"
if crontab "$cron_tmp" >/dev/null 2>&1; then
mode="cron"
fi
rm -f "$cron_tmp"
else
remove_boot_systemd_unit
remove_boot_openrc_hook
remove_boot_cron_hook
if [ -f /etc/rc.local ]; then
if ! grep -qF 'allinone_quick/boot_start.sh' /etc/rc.local 2>/dev/null; then
local rc_tmp=""
rc_tmp=$(mktemp 2>/dev/null) || rc_tmp="/etc/rc.local.allinone.$$"
awk '/^[[:space:]]*exit[[:space:]]+0[[:space:]]*$/ && !done { print "/bin/bash /opt/allinone_quick/boot_start.sh >/dev/null 2>&1 &"; done=1 } { print } END { if (!done) print "/bin/bash /opt/allinone_quick/boot_start.sh >/dev/null 2>&1 &" }' /etc/rc.local > "$rc_tmp"
cat "$rc_tmp" > /etc/rc.local
rm -f "$rc_tmp"
fi
else
cat > /etc/rc.local <<'RCLOCAL_EOF'
#!/bin/sh -e
# allinone-proxy-autostart
/bin/bash /opt/allinone_quick/boot_start.sh >/dev/null 2>&1 &
exit 0
RCLOCAL_EOF
fi
chmod +x /etc/rc.local 2>/dev/null || true
if grep -qF 'allinone_quick/boot_start.sh' /etc/rc.local 2>/dev/null; then
mode="rc-local"
fi
fi
if [ "$mode" == "none" ]; then
rm -f "$dir/autostart.mode" 2>/dev/null || true
echo -e "${RED}开机自启配置失败：未找到可用的 systemd / OpenRC / cron / rc.local 入口。${NC}"
return 1
fi
echo "$mode" > "$dir/autostart.mode"
local env_disabled=""
if [ -f "$dir/restart.env" ]; then
env_disabled=$(sed -n 's/^DISABLED_PROTOCOLS=//p' "$dir/restart.env" 2>/dev/null | head -n 1 | tr -d '\r')
fi
local argo_disabled=0
local mieru_disabled=0
if printf ',%s,' "$env_disabled" | grep -q ',argo_vless,' && printf ',%s,' "$env_disabled" | grep -q ',argo_trojan,'; then
argo_disabled=1
fi
if printf ',%s,' "$env_disabled" | grep -q ',mieru,'; then
mieru_disabled=1
fi
if [ "$mode" == "systemd" ] && command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
if [ -f /etc/systemd/system/cloudflared.service ]; then
if [ "$argo_disabled" -eq 1 ]; then
systemctl disable --now cloudflared >/dev/null 2>&1 || true
else
systemctl enable cloudflared >/dev/null 2>&1 || true
fi
fi
if systemctl list-unit-files 2>/dev/null | grep -q '^mita\.service'; then
if [ "$mieru_disabled" -eq 1 ] || [ -x "$dir/mita" ]; then
systemctl disable --now mita >/dev/null 2>&1 || true
elif command -v mita >/dev/null 2>&1; then
systemctl enable mita >/dev/null 2>&1 || true
fi
fi
fi
case "$mode" in
systemd) echo -e "${GREEN}开机自启已启用: systemd (allinone-proxy.service)${NC}" ;;
openrc) echo -e "${GREEN}开机自启已启用: OpenRC (/etc/init.d/allinone-proxy)${NC}" ;;
cron) echo -e "${GREEN}开机自启已启用: cron @reboot${NC}" ;;
rc-local) echo -e "${GREEN}开机自启已启用: /etc/rc.local${NC}" ;;
esac
return 0
}
function port_label_cn() {
case "$1" in
argo_entry) echo "Argo 本地入口" ;;
argo_vl) echo "Argo VLESS 本地端口" ;;
argo_tr) echo "Argo Trojan 本地端口" ;;
reality) echo "VLESS Reality Vision" ;;
reality_grpc) echo "VLESS Reality gRPC" ;;
anytls) echo "AnyTLS" ;;
naive) echo "NaiveProxy" ;;
hy2) echo "Hysteria2" ;;
tuic) echo "TUIC v5" ;;
snell) echo "Snell 双栈" ;;
ss) echo "Shadowsocks IPv6" ;;
juicity) echo "Juicity" ;;
brook) echo "Brook" ;;
mieru) echo "Mieru" ;;
sudoku) echo "Sudoku" ;;
sub) echo "订阅服务" ;;
*) echo "$1" ;;
esac
}
function port_conflict_check() {
local skip="$1"
local newp="$2"
local entries=(
"argo_entry=${port_argo_entry}"
"argo_vl=${port_argo_vl}"
"argo_tr=${port_argo_tr}"
"reality=${port_reality}"
"reality_grpc=${port_rel_grpc}"
"anytls=${port_anytls}"
"naive=${port_naive}"
"hy2=${port_hy2}"
"tuic=${port_tuic}"
"snell=${port_snell}"
"ss=${port_ss_v6}"
"juicity=${port_juicity}"
"brook=${port_brook}"
"mieru=${port_mieru}"
"sudoku=${port_sudoku}"
"sub=${sub_port}"
)
local entry label p
for entry in "${entries[@]}"; do
label="${entry%%=*}"
p="${entry#*=}"
[ -z "$p" ] && continue
case ",${skip}," in
*",${label},"*) continue ;;
esac
if [ "$p" == "$newp" ]; then
echo "$label"
return 0
fi
done
return 1
}
function feature_custom_opt_targets() {
local targets_file="/opt/allinone_quick/opt_targets.conf"
while true; do
clear
ui_rule "$CYAN" 64
ui_title "自定义优选域名及IP"
ui_rule "$CYAN" 64
if ! require_installed; then return; fi
ensure_opt_targets_file
local -a entry_lines=()
local raw_line=""
while IFS= read -r raw_line; do
[ -n "$raw_line" ] && entry_lines+=("$raw_line")
done < "$targets_file"
echo -e "当前优选目标（每项生成 Argo VLESS/Trojan 优选节点各 1 个）:"
if [ ${#entry_lines[@]} -eq 0 ]; then
echo -e "  ${YELLOW}（列表为空，仅生成默认 Argo 节点）${NC}"
else
local show_idx=0
local show_line="" show_type="" show_rest="" show_val="" show_label="" type_cn=""
for show_line in "${entry_lines[@]}"; do
show_idx=$((show_idx+1))
show_type="${show_line%%|*}"
show_rest="${show_line#*|}"
show_val="${show_rest%%|*}"
show_label="${show_rest#*|}"
[ "$show_label" == "$show_rest" ] && show_label=""
if [ "$show_type" == "ip" ]; then type_cn="IP  "; else type_cn="域名"; fi
echo -e "  $(printf '%2d' "$show_idx"). [${type_cn}] ${GREEN}${show_val}${NC}  ${DIM}显示名: ${show_label}${NC}"
done
fi
ui_rule "$CYAN" 64
echo -e "  ${GREEN}a${NC}. 添加优选域名"
echo -e "  ${GREEN}b${NC}. 添加优选IP"
echo -e "  ${GREEN}m${NC}. 修改某一项（按编号）"
echo -e "  ${GREEN}d${NC}. 删除某一项（按编号）"
echo -e "  ${GREEN}r${NC}. 恢复默认列表"
echo -e "  ${YELLOW}0${NC}. 返回主菜单"
ui_rule "$CYAN" 64
local act=""
read -r -p "请输入选项 [0/a/b/m/d/r]: " act || { echo ""; return; }
local changed=0
case "$act" in
0|"") return ;;
a|b)
local add_type="domain"
local add_prompt="请输入优选域名（仅主机名，输入 0 取消）: "
local add_suggest_prefix="优选"
if [ "$act" == "b" ]; then
add_type="ip"
add_prompt="请输入优选 IP（IPv4/IPv6，输入 0 取消）: "
add_suggest_prefix="优选IP-"
fi
local add_val="" add_label=""
read -r -p "$add_prompt" add_val || { echo ""; continue; }
add_val=$(printf '%s' "$add_val" | tr -d '\r\n' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
if [ -z "$add_val" ] || [ "$add_val" == "0" ]; then
echo -e "已取消。"
sleep 0.4
continue
fi
if [ "$add_type" == "ip" ]; then
if ! is_valid_ip_addr "$add_val"; then
echo -e "${RED}IP 格式无效。${NC}"
pause_any_key
continue
fi
else
if ! is_valid_opt_domain "$add_val"; then
echo -e "${RED}域名格式无效（仅填写主机名，不要包含协议/路径/空格）。${NC}"
pause_any_key
continue
fi
fi
if awk -F'|' -v v="$add_val" '$2==v{found=1} END{exit !found}' "$targets_file" 2>/dev/null; then
echo -e "${YELLOW}该地址已在列表中，无需重复添加。${NC}"
pause_any_key
continue
fi
local add_suggested="${add_suggest_prefix}${add_val}"
read -r -p "显示名称（留空自动生成: ${add_suggested}）: " add_label || add_label=""
add_label=$(normalize_opt_label "$add_label")
[ -z "$add_label" ] && add_label="$add_suggested"
printf '%s|%s|%s\n' "$add_type" "$add_val" "$add_label" >> "$targets_file"
echo -e "${GREEN}已添加: [${add_type}] ${add_val} (${add_label})${NC}"
changed=1
;;
m)
if [ ${#entry_lines[@]} -eq 0 ]; then
echo -e "${YELLOW}列表为空，无可修改项。${NC}"
pause_any_key
continue
fi
local m_idx=""
read -r -p "请输入要修改的编号 [1-${#entry_lines[@]}]（输入 0 取消）: " m_idx || { echo ""; continue; }
m_idx=$(printf '%s' "$m_idx" | tr -d ' \r\n')
if [ -z "$m_idx" ] || [ "$m_idx" == "0" ]; then
echo -e "已取消。"
sleep 0.4
continue
fi
if ! [[ "$m_idx" =~ ^[0-9]+$ ]] || [ "$m_idx" -lt 1 ] || [ "$m_idx" -gt ${#entry_lines[@]} ]; then
echo -e "${RED}无效编号。${NC}"
pause_any_key
continue
fi
local m_line="${entry_lines[$((m_idx-1))]}"
local m_type="${m_line%%|*}"
local m_rest="${m_line#*|}"
local m_val="${m_rest%%|*}"
local m_label="${m_rest#*|}"
[ "$m_label" == "$m_rest" ] && m_label=""
local m_old_val="$m_val"
local m_new_val="" m_new_label=""
read -r -p "当前为 [${m_type}] ${m_val}，输入新的值（留空保持不变，输入 0 取消）: " m_new_val || { echo ""; continue; }
m_new_val=$(printf '%s' "$m_new_val" | tr -d '\r\n' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
if [ "$m_new_val" == "0" ]; then
echo -e "已取消。"
sleep 0.4
continue
fi
if [ -n "$m_new_val" ]; then
if [ "$m_type" == "ip" ]; then
if ! is_valid_ip_addr "$m_new_val"; then
echo -e "${RED}IP 格式无效。${NC}"
pause_any_key
continue
fi
else
if ! is_valid_opt_domain "$m_new_val"; then
echo -e "${RED}域名格式无效（仅填写主机名，不要包含协议/路径/空格）。${NC}"
pause_any_key
continue
fi
fi
if [ "$m_new_val" != "$m_val" ] && awk -F'|' -v v="$m_new_val" '$2==v{found=1} END{exit !found}' "$targets_file" 2>/dev/null; then
echo -e "${YELLOW}该地址已在列表中，无法重复修改。${NC}"
pause_any_key
continue
fi
m_val="$m_new_val"
fi
read -r -p "当前显示名为 ${m_label}，输入新的显示名（留空保持不变）: " m_new_label || m_new_label=""
m_new_label=$(normalize_opt_label "$m_new_label")
if [ -n "$m_new_label" ]; then
m_label="$m_new_label"
elif [ -n "$m_new_val" ]; then
local m_old_default="" m_new_default=""
if [ "$m_type" == "ip" ]; then
m_old_default="优选IP-${m_old_val}"
m_new_default="优选IP-${m_val}"
else
m_old_default="优选${m_old_val}"
m_new_default="优选${m_val}"
fi
if [ "$m_label" == "$m_old_default" ]; then
m_label="$m_new_default"
fi
fi
local m_new_line="${m_type}|${m_val}|${m_label}"
local tmp_file="/tmp/allinone_opt.$$"
if awk -v n="$m_idx" -v repl="$m_new_line" 'NF{count++; if(count==n){print repl; next}} {print}' "$targets_file" > "$tmp_file" 2>/dev/null; then
mv -f "$tmp_file" "$targets_file" 2>/dev/null || true
fi
rm -f "$tmp_file"
echo -e "${GREEN}已修改第 ${m_idx} 项为: [${m_type}] ${m_val} (${m_label})${NC}"
changed=1
;;
d)
if [ ${#entry_lines[@]} -eq 0 ]; then
echo -e "${YELLOW}列表为空，无可删除项。${NC}"
pause_any_key
continue
fi
local d_idx=""
read -r -p "请输入要删除的编号 [1-${#entry_lines[@]}]（输入 0 取消）: " d_idx || { echo ""; continue; }
d_idx=$(printf '%s' "$d_idx" | tr -d ' \r\n')
if [ -z "$d_idx" ] || [ "$d_idx" == "0" ]; then
echo -e "已取消。"
sleep 0.4
continue
fi
if ! [[ "$d_idx" =~ ^[0-9]+$ ]] || [ "$d_idx" -lt 1 ] || [ "$d_idx" -gt ${#entry_lines[@]} ]; then
echo -e "${RED}无效编号。${NC}"
pause_any_key
continue
fi
local d_line="${entry_lines[$((d_idx-1))]}"
local d_type="${d_line%%|*}"
local d_rest="${d_line#*|}"
local d_val="${d_rest%%|*}"
local tmp_file="/tmp/allinone_opt.$$"
if awk -v n="$d_idx" 'NF{count++; if(count==n){next}} {print}' "$targets_file" > "$tmp_file" 2>/dev/null; then
mv -f "$tmp_file" "$targets_file" 2>/dev/null || true
fi
rm -f "$tmp_file"
echo -e "${GREEN}已删除第 ${d_idx} 项: [${d_type}] ${d_val}${NC}"
changed=1
;;
r)
cat > "$targets_file" <<'EOF'
domain|cf.090227.xyz|优选cf.090227
domain|cloudflare.182682.xyz|优选182682
domain|saas.sin.fan|优选saas.sin.fan
domain|cf.877774.xyz|优选877774
domain|skk.moe|优选skk.moe
EOF
echo -e "${GREEN}已恢复默认优选域名列表（优选 IP 已清空）。${NC}"
changed=1
;;
*)
echo -e "${RED}无效选项，请重新输入！${NC}"
sleep 1
continue
;;
esac
if [ "$changed" -eq 1 ]; then
load_installed_state >/dev/null 2>&1 || true
collect_runtime_status
render_nodes_and_outputs
echo -e "${GREEN}节点列表、v2ray.txt 与订阅文件已重新生成（未重启代理服务）。${NC}"
pause_any_key
fi
done
}
function feature_change_node_tag() {
clear
ui_rule "$CYAN" 64
ui_title "修改节点前缀"
ui_rule "$CYAN" 64
if ! require_installed; then return; fi
load_installed_state || { echo -e "${RED}读取已安装配置失败。${NC}"; pause_any_key; return; }
local cur_display=""
cur_display=$(printf '%s' "$node_tag" | sed -e 's/%20/ /g' -e 's/%2C/,/g')
local default_host_display=""
default_host_display=$(get_hostname_display)
echo -e "当前节点前缀 : ${GREEN}${cur_display}${NC} (${node_tag_source:-未知})"
echo -e "${YELLOW}仅影响节点名称与订阅中的节点显示，不会重启代理服务；修改后需要重新导入订阅（主菜单 2 查看最新链接）。${NC}"
echo -e "${GREEN}输入 auto 可使用本机主机名 (${default_host_display}) 作为前缀${NC}"
local new_tag_input=""
read -r -p "请输入新的节点前缀（输入 auto 使用本机主机名，留空/0 取消）: " new_tag_input || { echo ""; return; }
new_tag_input=$(printf '%s' "$new_tag_input" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
if [ -z "$new_tag_input" ] || [ "$new_tag_input" == "0" ]; then
echo -e "已取消。"
sleep 0.5
return
fi
case "$new_tag_input" in
*'#'*|*'?'*|*'&'*|*'/'*|*'%'*|*'"'*|*"'"*|*$'\t'*)
echo -e "${RED}前缀不能包含 # ? & / % 引号或制表符，请重新修改。${NC}"
pause_any_key
return
;;
esac
local new_tag_lower=""
new_tag_lower=$(printf '%s' "$new_tag_input" | tr 'A-Z' 'a-z')
if [ "$new_tag_lower" == "auto" ]; then
node_tag=$(get_default_node_tag)
node_tag_source="本机主机名"
else
node_tag=$(printf '%s' "$new_tag_input" | sed -e 's/ /%20/g' -e 's/,/%2C/g')
node_tag_source="手动输入"
fi
collect_runtime_status
render_nodes_and_outputs
local show_tag=""
show_tag=$(printf '%s' "$node_tag" | sed -e 's/%20/ /g' -e 's/%2C/,/g')
echo ""
echo -e "${GREEN}节点前缀已更新为: ${BOLD}${show_tag}${NC}${GREEN} (${node_tag_source})${NC}"
echo -e "${GREEN}节点列表与订阅文件已重新生成，未重启代理服务；请导入最新订阅或查看主菜单 2。${NC}"
pause_any_key
}
function feature_change_all_ports() {
clear
ui_rule "$CYAN" 64
ui_title "更换全部代理端口（直连端口段 + Argo 本地入口组）"
ui_rule "$CYAN" 64
if ! require_installed; then return; fi
load_installed_state || { echo -e "${RED}读取已安装配置失败。${NC}"; pause_any_key; return; }
echo -e "当前直连端口段 : ${port_reality} - ${port_sudoku}"
echo -e "当前 Argo 入口 : ${port_argo_entry} (VLESS ${port_argo_vl} / Trojan ${port_argo_tr})"
echo -e "${YELLOW}更换后旧节点将全部失效，客户端需要重新导入订阅。${NC}"
echo -e "订阅端口与随机安全路径保持不变（如需更换请使用主菜单 6）。"
local confirm=""
read -p "确认更换全部代理端口? 输入 y 确认，其他任意键取消: " confirm || { echo ""; return; }
case "$confirm" in
y|Y|yes|YES) ;;
*) echo -e "已取消。"; sleep 0.6; return ;;
esac
local old_base="$port_reality"
local old_entry="$port_argo_entry"
local new_base=0
local b_try=0
local k conflict cand_base
while [ $b_try -lt 80 ]; do
new_base=$((RANDOM%3889+21000))
conflict=0
for k in 0 1 2 3 4 5 6 7 8 9 10 11; do
cand_base=$((new_base+k))
if [[ "${NAT_SUB_PORT:-}" =~ ^[0-9]+$ ]] && [ "$cand_base" -eq "$NAT_SUB_PORT" ]; then
conflict=1
break
fi
if [[ "${sub_port:-}" =~ ^[0-9]+$ ]] && [ "$cand_base" -eq "$sub_port" ]; then
conflict=1
break
fi
done
[ $conflict -eq 0 ] && break
b_try=$((b_try+1))
done
echo "$new_base" > /etc/allinone_base_port
port_reality=$new_base
port_anytls=$((new_base+1))
port_hy2=$((new_base+2))
port_tuic=$((new_base+3))
port_snell=$((new_base+4))
port_ss_v6=$((new_base+5))
port_rel_grpc=$((new_base+6))
port_naive=$((new_base+7))
port_juicity=$((new_base+8))
port_brook=$((new_base+9))
port_mieru=$((new_base+10))
port_sudoku=$((new_base+11))
local new_entry=0
local e_try=0
while [ $e_try -lt 80 ]; do
new_entry=$((RANDOM%10000+10000))
conflict=0
for k in 0 1 2; do
local cand=$((new_entry+k))
if [ -n "${NAT_SUB_PORT:-}" ] && [ "$cand" -eq "$NAT_SUB_PORT" ]; then conflict=1; fi
if [ "$cand" -eq "$sub_port" ]; then conflict=1; fi
done
if [ "$VPS_MODE" == "2" ] && [ -n "${NAT_SUB_PORT:-}" ]; then
if [ "$new_entry" -le "$NAT_SUB_PORT" ] && [ "$NAT_SUB_PORT" -le $((new_entry+2)) ]; then conflict=1; fi
fi
[ $conflict -eq 0 ] && break
e_try=$((e_try+1))
done
port_argo_entry=$new_entry
port_argo_vl=$((new_entry+1))
port_argo_tr=$((new_entry+2))
local fp
for fp in "$port_reality" "$port_anytls" "$port_hy2" "$port_tuic" "$port_snell" "$port_ss_v6" "$port_rel_grpc" "$port_naive" "$port_juicity" "$port_brook" "$port_mieru" "$port_sudoku"; do
open_firewall_port "$fp"
done
echo -e "\n${YELLOW}正在应用新端口并重启全部服务...${NC}"
apply_changes_and_restart
echo -e "${GREEN}全部端口更换完成！${NC}"
echo -e "  直连端口段 : ${old_base} - $((old_base+11))  ->  ${port_reality} - ${port_sudoku}"
echo -e "  Argo 入口  : ${old_entry} -> ${port_argo_entry} (VLESS ${port_argo_vl} / Trojan ${port_argo_tr})"
echo -e "  订阅端口   : ${sub_port}（保持不变，如需更换请使用主菜单 6）"
echo -e "${YELLOW}客户端旧配置已失效，请重新导入新的订阅链接（主菜单 2 查看节点及订阅）。${NC}"
if [ "$old_entry" != "$port_argo_entry" ]; then
echo -e "${YELLOW}提示：Argo 本地入口端口已变化。如 Cloudflare 控制台 Public Hostname 指向旧端口，请同步改为 ${port_argo_entry}。${NC}"
fi
pause_any_key
}
function feature_change_single_port() {
clear
ui_rule "$CYAN" 64
ui_title "修改单个协议端口"
ui_rule "$CYAN" 64
if ! require_installed; then return; fi
load_installed_state || { echo -e "${RED}读取已安装配置失败。${NC}"; pause_any_key; return; }
echo -e "可选端口列表:"
echo -e "   1. VLESS Reality Vision   ${GREEN}${port_reality}${NC}"
echo -e "   2. VLESS Reality gRPC     ${GREEN}${port_rel_grpc}${NC}"
echo -e "   3. AnyTLS                 ${GREEN}${port_anytls}${NC}"
echo -e "   4. NaiveProxy             ${GREEN}${port_naive}${NC}"
echo -e "   5. Hysteria2              ${GREEN}${port_hy2}${NC}"
echo -e "   6. TUIC v5                ${GREEN}${port_tuic}${NC}"
echo -e "   7. Shadowsocks IPv6       ${GREEN}${port_ss_v6}${NC}"
echo -e "   8. Snell 双栈             ${GREEN}${port_snell}${NC}"
echo -e "   9. Juicity                ${GREEN}${port_juicity}${NC}"
echo -e "  10. Brook                  ${GREEN}${port_brook}${NC}"
echo -e "  11. Mieru                  ${GREEN}${port_mieru}${NC}"
echo -e "  12. Sudoku                 ${GREEN}${port_sudoku}${NC}"
echo -e "  13. Argo 本地入口组        ${GREEN}${port_argo_entry}${NC} (VLESS ${port_argo_vl} / Trojan ${port_argo_tr})"
echo -e "   0. 返回主菜单"
local choice=""
read -p "请选择要修改端口的协议 [0-13]: " choice || { echo ""; return; }
local target="" skip=""
case "$choice" in
1) target="reality"; skip="reality" ;;
2) target="reality_grpc"; skip="reality_grpc" ;;
3) target="anytls"; skip="anytls" ;;
4) target="naive"; skip="naive" ;;
5) target="hy2"; skip="hy2" ;;
6) target="tuic"; skip="tuic" ;;
7) target="ss"; skip="ss" ;;
8) target="snell"; skip="snell" ;;
9) target="juicity"; skip="juicity" ;;
10) target="brook"; skip="brook" ;;
11) target="mieru"; skip="mieru" ;;
12) target="sudoku"; skip="sudoku" ;;
13) target="argo_entry"; skip="argo_entry,argo_vl,argo_tr" ;;
0|"") return ;;
*) echo -e "${RED}无效选项。${NC}"; pause_any_key; return ;;
esac
local cur_port=""
case "$target" in
reality) cur_port="$port_reality" ;;
reality_grpc) cur_port="$port_rel_grpc" ;;
anytls) cur_port="$port_anytls" ;;
naive) cur_port="$port_naive" ;;
hy2) cur_port="$port_hy2" ;;
tuic) cur_port="$port_tuic" ;;
ss) cur_port="$port_ss_v6" ;;
snell) cur_port="$port_snell" ;;
juicity) cur_port="$port_juicity" ;;
brook) cur_port="$port_brook" ;;
mieru) cur_port="$port_mieru" ;;
sudoku) cur_port="$port_sudoku" ;;
argo_entry) cur_port="$port_argo_entry" ;;
esac
local newp=""
local conflict=""
while true; do
read -p "请输入 $(port_label_cn "$target") 的新端口 (1024-65535，留空取消): " newp || { echo ""; return; }
if [ -z "$newp" ]; then
echo -e "已取消。"
sleep 0.5
return
fi
if ! [[ "$newp" =~ ^[0-9]{1,6}$ ]]; then
echo -e "${RED}端口无效，请输入 1024-65535 之间的数字。${NC}"
continue
fi
newp=$((10#$newp))
if [ "$newp" -lt 1024 ] || [ "$newp" -gt 65535 ]; then
echo -e "${RED}端口无效，请输入 1024-65535 之间的数字。${NC}"
continue
fi
if [ "$target" == "argo_entry" ]; then
if [ "$newp" -gt 65533 ]; then
echo -e "${RED}Argo 入口端口需同时占用 +1 与 +2，最大不能超过 65533。${NC}"
continue
fi
conflict=""
local off cand c lbl
for off in 0 1 2; do
cand=$((newp+off))
c=$(port_conflict_check "$skip" "$cand" || true)
if [ -n "$c" ]; then
lbl=$(port_label_cn "$c")
echo -e "${RED}端口 ${cand} 已被「${lbl}」占用，请换一个。${NC}"
conflict="1"
break
fi
done
[ -n "$conflict" ] && continue
else
conflict=$(port_conflict_check "$skip" "$newp" || true)
if [ -n "$conflict" ]; then
echo -e "${RED}端口 ${newp} 已被「$(port_label_cn "$conflict")」占用，请换一个。${NC}"
continue
fi
fi
if [ "$newp" == "$cur_port" ]; then
echo -e "${YELLOW}新端口与当前端口相同，无需修改。${NC}"
continue
fi
break
done
case "$target" in
reality) port_reality="$newp"; open_firewall_port "$newp" ;;
reality_grpc) port_rel_grpc="$newp"; open_firewall_port "$newp" ;;
anytls) port_anytls="$newp"; open_firewall_port "$newp" ;;
naive) port_naive="$newp"; open_firewall_port "$newp" ;;
hy2) port_hy2="$newp"; open_firewall_port "$newp" ;;
tuic) port_tuic="$newp"; open_firewall_port "$newp" ;;
ss) port_ss_v6="$newp"; open_firewall_port "$newp" ;;
snell) port_snell="$newp"; open_firewall_port "$newp" ;;
juicity) port_juicity="$newp"; open_firewall_port "$newp" ;;
brook) port_brook="$newp"; open_firewall_port "$newp" ;;
mieru) port_mieru="$newp"; open_firewall_port "$newp" ;;
sudoku) port_sudoku="$newp"; open_firewall_port "$newp" ;;
argo_entry)
port_argo_entry="$newp"
port_argo_vl=$((newp+1))
port_argo_tr=$((newp+2))
;;
esac
echo -e "\n${YELLOW}正在应用新端口并重启全部服务...${NC}"
apply_changes_and_restart
if [ "$target" == "argo_entry" ]; then
echo -e "${GREEN}Argo 本地入口端口已修改: ${cur_port} -> ${newp} (VLESS ${port_argo_vl} / Trojan ${port_argo_tr})${NC}"
echo -e "${YELLOW}提示：如 Cloudflare 控制台 Public Hostname 指向旧端口，请同步改为 ${newp}。${NC}"
else
echo -e "${GREEN}$(port_label_cn "$target") 端口已修改: ${cur_port} -> ${newp}${NC}"
fi
echo -e "${YELLOW}节点与订阅内容已自动更新，请重新导入订阅以使用新端口。${NC}"
pause_any_key
}
function rotate_gen_uuid() {
local v=""
v=$(cat /proc/sys/kernel/random/uuid 2>/dev/null | tr -d ' \r\n')
if [ -z "$v" ]; then
v=$(openssl rand -hex 16 | sed -E 's/^(.{8})(.{4})(.{4})(.{4})(.{12})$/\1-\2-\3-\4-\5/')
fi
echo "$v"
}
function rotate_gen_short_id() {
local v=""
v=$(openssl rand -hex 4 2>/dev/null | tr -d ' \r\n')
if [ -z "$v" ]; then
v=$(cat /proc/sys/kernel/random/uuid 2>/dev/null | awk -F- '{print $1}')
fi
echo "$v"
}
function rotate_gen_snell_psk() {
local v=""
v=$(openssl rand -base64 24 2>/dev/null | tr -dc 'a-zA-Z0-9' | head -c 24)
if [ -z "$v" ]; then
v=$(openssl rand -hex 12)
fi
echo "$v"
}
function rotate_gen_sub_token() {
local v=""
v=$(openssl rand -hex 8 2>/dev/null | tr -d ' \r\n')
if [ -z "$v" ]; then
v=$(cat /proc/sys/kernel/random/uuid 2>/dev/null | tr -d '- \r\n' | cut -c1-16)
fi
echo "$v"
}
function rotate_select_new_sub_port() {
local choice_kind="$1"
local vps_mode="$2"
local cur_port="$3"
ROTATE_NEW_SUB_PORT=""
local input_nat="" input_port="" conflict="" cand="" s_try=0
if [ "$vps_mode" == "2" ]; then
while true; do
read -p "请输入新的 NAT 订阅端口 (1024-65535，直接回车取消): " input_nat || { echo ""; return 1; }
if [ -z "$input_nat" ]; then
return 1
fi
if [[ "$input_nat" =~ ^[0-9]{1,6}$ ]]; then
input_nat=$((10#$input_nat))
if [ "$input_nat" -ge 1024 ] && [ "$input_nat" -le 65535 ]; then
if [ "$input_nat" == "$cur_port" ]; then
echo -e "${YELLOW}新端口与当前订阅端口相同，请换一个。${NC}"
continue
fi
conflict=$(port_conflict_check "sub" "$input_nat" || true)
if [ -n "$conflict" ]; then
echo -e "${RED}端口 ${input_nat} 已被 $(port_label_cn "$conflict") 占用，请换一个。${NC}"
continue
fi
ROTATE_NEW_SUB_PORT="$input_nat"
return 0
fi
fi
echo -e "${RED}端口无效，请输入 1024-65535 之间的数字。${NC}"
done
fi
if [ "$choice_kind" == "8" ]; then
read -p "请输入新的订阅端口 (1024-65535，直接回车自动随机): " input_port || { echo ""; return 1; }
while [ -n "$input_port" ]; do
if [[ "$input_port" =~ ^[0-9]{1,6}$ ]]; then
input_port=$((10#$input_port))
if [ "$input_port" -ge 1024 ] && [ "$input_port" -le 65535 ]; then
if [ "$input_port" == "$cur_port" ]; then
echo -e "${YELLOW}新端口与当前订阅端口相同，请换一个。${NC}"
else
conflict=$(port_conflict_check "sub" "$input_port" || true)
if [ -n "$conflict" ]; then
echo -e "${RED}端口 ${input_port} 已被 $(port_label_cn "$conflict") 占用，请换一个。${NC}"
else
ROTATE_NEW_SUB_PORT="$input_port"
return 0
fi
fi
else
echo -e "${RED}端口无效，请输入 1024-65535 之间的数字。${NC}"
fi
else
echo -e "${RED}端口无效，请输入 1024-65535 之间的数字。${NC}"
fi
read -p "请重新输入订阅端口 (直接回车自动随机): " input_port || { echo ""; return 1; }
done
fi
while [ $s_try -lt 80 ]; do
cand=$((RANDOM%10000+25000))
if [ "$cand" != "$cur_port" ]; then
conflict=$(port_conflict_check "sub" "$cand" || true)
if [ -z "$conflict" ]; then
ROTATE_NEW_SUB_PORT="$cand"
return 0
fi
fi
s_try=$((s_try+1))
done
return 2
}
function feature_rotate_credentials() {
if ! require_installed; then return; fi
local dir="/opt/allinone_quick"
local choice="" confirm=""
while true; do
clear
ui_rule "$CYAN" 64
ui_title "更换 UUID / 密码 / 订阅路径端口"
ui_rule "$CYAN" 64
load_installed_state || { echo -e "${RED}读取已安装配置失败。${NC}"; pause_any_key; return; }
echo -e "当前订阅端口: ${GREEN}${sub_port}${NC} | 当前随机安全路径: ${GREEN}/${sub_token}${NC}"
echo -e "请选择要单独更换的凭证（也可一次全部更换）："
echo -e "  1. ${GREEN}UUID${NC}（VLESS / Trojan / TUIC / Juicity / Argo）"
echo -e "  2. ${GREEN}通用密码${NC}（AnyTLS / Hysteria2 / TUIC / Naive / Juicity / Brook / Mieru / Sudoku）"
echo -e "  3. ${GREEN}Shadowsocks IPv6 密码${NC}"
echo -e "  4. ${GREEN}Snell PSK${NC}"
echo -e "  5. ${GREEN}Reality X25519 密钥对与 ShortID${NC}"
echo -e "  6. ${GREEN}派生路径 / 用户名${NC}（Argo WS 路径、gRPC serviceName、Naive 用户名、Mieru 用户名）"
echo -e "  7. ${GREEN}订阅随机安全路径${NC}（订阅 URL 的 /<token> 路径）"
echo -e "  8. ${GREEN}本机订阅端口${NC}（${sub_port}）"
echo -e "  9. ${YELLOW}更换全部凭证${NC}（同时轮换以上 1-8 全部，含订阅端口与随机安全路径）"
echo -e "  0. ${YELLOW}返回主菜单${NC}"
ui_rule "$CYAN" 64
read -p "请输入选项 [0-9]: " choice || { echo ""; return; }
case "$choice" in
0|"") return ;;
1|2|3|4|5|6|7|8|9) ;;
*) echo -e "${RED}无效选项，请重新输入。${NC}"; sleep 1; continue ;;
esac
local action_label="" action_detail=""
case "$choice" in
1) action_label="UUID"; action_detail="VLESS / Trojan / TUIC / Juicity / Argo" ;;
2) action_label="通用密码"; action_detail="AnyTLS / Hysteria2 / TUIC / Naive / Juicity / Brook / Mieru / Sudoku" ;;
3) action_label="Shadowsocks IPv6 密码"; action_detail="Shadowsocks IPv6" ;;
4) action_label="Snell PSK"; action_detail="Snell 双栈" ;;
5) action_label="Reality X25519 密钥对与 ShortID"; action_detail="VLESS Reality Vision / gRPC" ;;
6) action_label="派生路径 / 用户名"; action_detail="Argo WS 路径、gRPC serviceName、Naive 用户名、Mieru 用户名" ;;
7) action_label="订阅随机安全路径"; action_detail="订阅 URL 路径 /<token>（旧订阅链接立即失效）" ;;
8) action_label="本机订阅端口"; action_detail="订阅 HTTP 服务端口（旧订阅链接中的端口将失效）" ;;
9) action_label="全部（凭证 / 订阅路径 / 订阅端口）"; action_detail="UUID、通用密码、SS 密码、Snell PSK、Reality 密钥与 ShortID、派生路径 / 用户名、订阅随机安全路径、本机订阅端口" ;;
esac
echo ""
echo -e "即将更换：${GREEN}${action_label}${NC}"
echo -e "涉及范围：${action_detail}"
echo -e "${YELLOW}更换后相关客户端必须重新导入新订阅/节点。${NC}"
read -p "确认更换? 输入 y 确认，其他任意键取消: " confirm || { echo ""; return; }
case "$confirm" in
y|Y|yes|YES) ;;
*) echo -e "已取消。"; sleep 0.6; continue ;;
esac
local new_sub_port=""
if [ "$choice" == "8" ] || [ "$choice" == "9" ]; then
local sub_rc=0
rotate_select_new_sub_port "$choice" "$VPS_MODE" "$sub_port" || sub_rc=$?
if [ $sub_rc -eq 1 ]; then
echo -e "已取消。"
sleep 0.6
continue
fi
if [ $sub_rc -ne 0 ] || [ -z "$ROTATE_NEW_SUB_PORT" ]; then
echo -e "${RED}生成新的订阅端口失败，未做任何修改。${NC}"
pause_any_key
continue
fi
new_sub_port="$ROTATE_NEW_SUB_PORT"
fi
local new_uuid="" new_short_id="" new_priv="" new_pub="" new_keys="" new_sub_token=""
local changed_uuid=0 changed_password=0 changed_ss=0 changed_snell=0 changed_reality=0 changed_paths=0 changed_sub_token=0 changed_sub_port=0
if [ "$choice" == "1" ] || [ "$choice" == "9" ]; then
new_uuid=$(rotate_gen_uuid)
if [ -z "$new_uuid" ]; then
echo -e "${RED}生成 UUID 失败，未做任何修改。${NC}"
pause_any_key
continue
fi
fi
if [ "$choice" == "5" ] || [ "$choice" == "9" ]; then
if [ ! -x "$dir/sing-box" ]; then
echo -e "${RED}未找到 Sing-box 内核，无法生成 Reality 密钥，未做任何修改。${NC}"
pause_any_key
continue
fi
new_keys=$("$dir/sing-box" generate reality-keypair 2>/dev/null)
new_priv=$(echo "$new_keys" | awk '/PrivateKey:/ {print $2}')
new_pub=$(echo "$new_keys" | awk '/PublicKey:/ {print $2}')
if [ -z "$new_priv" ] || [ -z "$new_pub" ]; then
echo -e "${RED}生成 Reality 密钥失败，未做任何修改。${NC}"
pause_any_key
continue
fi
fi
if [ "$choice" == "7" ] || [ "$choice" == "9" ]; then
new_sub_token=$(rotate_gen_sub_token)
if [ -z "$new_sub_token" ] || [ "$new_sub_token" == "$sub_token" ]; then
echo -e "${RED}生成新的订阅随机路径失败，未做任何修改。${NC}"
pause_any_key
continue
fi
fi
if [ -n "$new_uuid" ]; then
uuid="$new_uuid"
changed_uuid=1
fi
if [ -n "$new_priv" ] && [ -n "$new_pub" ]; then
reality_priv="$new_priv"
reality_pub="$new_pub"
reality_sid=$(openssl rand -hex 8)
changed_reality=1
fi
if [ "$choice" == "2" ] || [ "$choice" == "9" ]; then
password_all=$(openssl rand -hex 12)
changed_password=1
fi
if [ "$choice" == "3" ] || [ "$choice" == "9" ]; then
ss_password=$(openssl rand -hex 12)
ss_method="aes-128-gcm"
changed_ss=1
fi
if [ "$choice" == "4" ] || [ "$choice" == "9" ]; then
snell_psk=$(rotate_gen_snell_psk)
changed_snell=1
fi
if [ "$choice" == "6" ] || [ "$choice" == "9" ]; then
if [ "$choice" == "9" ] && [ -n "$new_uuid" ]; then
new_short_id=$(echo "$new_uuid" | awk -F- '{print $1}')
fi
if [ -z "$new_short_id" ]; then
new_short_id=$(rotate_gen_short_id)
fi
urlpath_vless="vl-${new_short_id}"
urlpath_trojan="tr-${new_short_id}"
grpc_service="gr-${new_short_id}"
naive_user="user_${new_short_id}"
mieru_user="mieru_${new_short_id}"
changed_paths=1
fi
if [ -n "$new_sub_token" ]; then
sub_token="$new_sub_token"
echo "$sub_token" > /etc/allinone_sub_token
changed_sub_token=1
fi
if [ -n "$new_sub_port" ]; then
if [ "$VPS_MODE" == "2" ]; then
NAT_SUB_PORT="$new_sub_port"
else
echo "$new_sub_port" > /etc/allinone_sub_port
NAT_SUB_PORT=""
fi
sub_port="$new_sub_port"
open_firewall_port "$new_sub_port"
changed_sub_port=1
fi
echo -e "\n${YELLOW}正在写入新凭证、重启服务并重建节点文件...${NC}"
apply_changes_and_restart
echo -e "${GREEN}凭证更换完成：${action_label}${NC}"
if [ $changed_uuid -eq 1 ]; then
echo -e "  新 UUID        : ${uuid}"
fi
if [ $changed_password -eq 1 ]; then
echo -e "  新通用密码     : ${password_all}"
fi
if [ $changed_ss -eq 1 ]; then
echo -e "  新 SS 密码     : ${ss_password}"
fi
if [ $changed_snell -eq 1 ]; then
echo -e "  新 Snell PSK   : ${snell_psk}"
fi
if [ $changed_reality -eq 1 ]; then
echo -e "  新 Reality 公钥: ${reality_pub}"
echo -e "  ShortID        : ${reality_sid}"
fi
if [ $changed_paths -eq 1 ]; then
echo -e "  Argo WS 路径   : /${urlpath_vless} (VLESS) | /${urlpath_trojan} (Trojan)"
echo -e "  gRPC service   : ${grpc_service}"
echo -e "  Naive 用户名   : ${naive_user}"
echo -e "  Mieru 用户名   : ${mieru_user}"
fi
if [ $changed_sub_port -eq 1 ]; then
echo -e "  新订阅端口     : ${sub_port}"
fi
if [ $changed_sub_token -eq 1 ]; then
echo -e "  新随机安全路径 : /${sub_token}"
fi
echo -e "  新订阅与节点文件已生成，请重新导入订阅（主菜单 2 查看最新链接）。"
pause_any_key
done
}
function ensure_aio_shortcut() {
local aio_path="/usr/local/bin/aio"
local install_path="/usr/local/bin/allinone"
local src="${BASH_SOURCE[0]}"
local real=""
if [ -n "$src" ] && [[ "$src" != /dev/fd/* && "$src" != /proc/* ]] && [ -f "$src" ]; then
real=$(readlink -f "$src" 2>/dev/null || true)
[ -z "$real" ] && real="$src"
if [ "$real" == "$aio_path" ]; then
return 0
fi
mkdir -p /usr/local/bin 2>/dev/null || true
chmod +x "$real" 2>/dev/null || true
if ln -sf "$real" "$aio_path" 2>/dev/null; then
return 0
fi
return 1
fi
if [ -x "$install_path" ]; then
mkdir -p /usr/local/bin 2>/dev/null || true
if ln -sf "$install_path" "$aio_path" 2>/dev/null; then
return 0
fi
fi
local tmp_file=""
tmp_file=$(mktemp 2>/dev/null) || tmp_file="/tmp/allinone_aio.$$.sh"
if github_download_with_fallback "$SCRIPT_UPDATE_URL" "$tmp_file" nonempty 10 60; then
if head -n 1 "$tmp_file" 2>/dev/null | grep -q '^#!' && bash -n "$tmp_file" 2>/dev/null; then
mkdir -p /usr/local/bin 2>/dev/null || true
if cp -f "$tmp_file" "${install_path}.new.$$" 2>/dev/null && chmod +x "${install_path}.new.$$" 2>/dev/null && mv -f "${install_path}.new.$$" "$install_path" 2>/dev/null; then
rm -f "$tmp_file"
ln -sf "$install_path" "$aio_path" 2>/dev/null || true
return 0
fi
rm -f "${install_path}.new.$$"
fi
fi
rm -f "$tmp_file"
return 1
}
function get_script_update_target() {
local src="${BASH_SOURCE[0]}"
if [ -n "$src" ] && [[ "$src" != /dev/fd/* && "$src" != /proc/* ]] && [ -f "$src" ]; then
local real=""
real=$(readlink -f "$src" 2>/dev/null || true)
if [ -n "$real" ] && [ -f "$real" ]; then
echo "$real"
return 0
fi
echo "$src"
return 0
fi
echo "/usr/local/bin/allinone"
return 0
}
function feature_update_script() {
clear
ui_rule "$CYAN" 64
ui_title "更新脚本"
ui_rule "$CYAN" 64
echo -e "当前版本: ${SCRIPT_VERSION}"
echo -e "更新源  : ${SCRIPT_UPDATE_URL}"
show_progress 15 "正在获取最新脚本..."
local tmp_file=""
tmp_file=$(mktemp 2>/dev/null) || tmp_file="/tmp/allinone_update.$$.sh"
if ! github_download_with_fallback "$SCRIPT_UPDATE_URL" "$tmp_file" nonempty 10 60; then
rm -f "$tmp_file"
echo -e "\n${RED}下载最新脚本失败：GitHub 直连与全部公用代理均不可用。${NC}"
pause_any_key
return 1
fi
if ! head -n 1 "$tmp_file" 2>/dev/null | grep -q '^#!'; then
echo -e "\n${RED}下载内容不是有效的 Shell 脚本（缺少 shebang），已取消更新。${NC}"
rm -f "$tmp_file"
pause_any_key
return 1
fi
if ! bash -n "$tmp_file" 2>/dev/null; then
echo -e "\n${RED}下载的新脚本未通过 bash -n 语法校验，已取消更新。${NC}"
rm -f "$tmp_file"
pause_any_key
return 1
fi
local remote_version=""
remote_version=$(sed -nE 's/^SCRIPT_VERSION="([0-9]{12})"$/\1/p' "$tmp_file" | head -n 1)
if [ -z "$remote_version" ]; then
echo -e "\n${RED}下载的新脚本缺少合法的 SCRIPT_VERSION，已取消更新。${NC}"
rm -f "$tmp_file"
pause_any_key
return 1
fi
echo -e "远端版本: ${remote_version}"
local do_update=0
if [ "$remote_version" == "$SCRIPT_VERSION" ]; then
echo -e "${YELLOW}远端版本与当前版本一致。${NC}"
read -r -p "是否仍要覆盖更新？[y/N]: " do_update || do_update=""
case "$do_update" in y|Y) do_update=1 ;; *) do_update=0 ;; esac
elif (( 10#$remote_version < 10#$SCRIPT_VERSION )); then
echo -e "${YELLOW}远端版本低于当前版本（可能新版尚未推送到 GitHub）。${NC}"
read -r -p "是否强制覆盖为远端版本？[y/N]: " do_update || do_update=""
case "$do_update" in y|Y) do_update=1 ;; *) do_update=0 ;; esac
else
do_update=1
fi
if [ "$do_update" != "1" ]; then
echo -e "${YELLOW}已取消更新脚本。${NC}"
rm -f "$tmp_file"
pause_any_key
return 0
fi
local target=""
target=$(get_script_update_target)
local target_dir="${target%/*}"
if [ -n "$target_dir" ] && [ ! -d "$target_dir" ]; then
mkdir -p "$target_dir" 2>/dev/null || true
fi
if [ ! -d "$target_dir" ]; then
echo -e "${RED}无法创建脚本目标目录: ${target_dir}${NC}"
rm -f "$tmp_file"
pause_any_key
return 1
fi
local had_old=0
if [ -f "$target" ]; then
had_old=1
cp -f "$target" "${target}.bak" 2>/dev/null || true
fi
local new_path="${target}.new.$$"
if ! cp -f "$tmp_file" "$new_path" 2>/dev/null; then
echo -e "${RED}无法写入新脚本: ${new_path}${NC}"
rm -f "$tmp_file" "$new_path"
pause_any_key
return 1
fi
if ! bash -n "$new_path" 2>/dev/null; then
echo -e "${RED}目标副本校验失败，已取消替换。${NC}"
rm -f "$tmp_file" "$new_path"
pause_any_key
return 1
fi
chmod +x "$new_path" 2>/dev/null || true
if ! mv -f "$new_path" "$target" 2>/dev/null; then
echo -e "${RED}替换脚本失败: ${target}${NC}"
rm -f "$tmp_file" "$new_path"
pause_any_key
return 1
fi
rm -f "$tmp_file"
if [ "$target" == "/usr/local/bin/allinone" ] || [ "$target" == "/usr/local/bin/aio" ]; then
echo -e "${GREEN}脚本已更新并保存到 ${target}（后续可直接运行 aio）${NC}"
else
echo -e "${GREEN}脚本已更新: ${target}${NC}"
fi
ensure_aio_shortcut >/dev/null 2>&1 || true
if [ "$had_old" -eq 1 ]; then
echo -e "${CYAN}旧版本备份: ${target}.bak${NC}"
fi
echo -e "${CYAN}正在重新载入新版本主菜单...${NC}"
sleep 1
exec bash "$target"
}
function feature_bbr_enable() {
optimize_network_4k
echo ""
local cc=""
local qd=""
cc=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo "unknown")
qd=$(sysctl -n net.core.default_qdisc 2>/dev/null || echo "unknown")
if [ "$cc" == "bbr" ]; then
echo -e "${GREEN}BBR 已开启：拥塞控制=${cc} | 队列=${qd}${NC}"
else
echo -e "${YELLOW}调优配置已写入，但当前生效值为 拥塞控制=${cc} | 队列=${qd}（内核可能不支持 BBR，可稍后重试或检查模块）${NC}"
fi
echo -e "持久化文件: /etc/sysctl.d/99-allinone-4k.conf"
pause_any_key
}
function feature_bbr_disable() {
modprobe tcp_cubic >/dev/null 2>&1 || true
sysctl -w net.core.default_qdisc=fq_codel >/dev/null 2>&1 || true
sysctl -w net.ipv4.tcp_congestion_control=cubic >/dev/null 2>&1 || true
local sysctl_file="/etc/sysctl.d/99-allinone-4k.conf"
if [ -f "$sysctl_file" ]; then
sed -i -E 's/^(net\.core\.default_qdisc[[:space:]]*=[[:space:]]*).*/\1fq_codel/; s/^(net\.ipv4\.tcp_congestion_control[[:space:]]*=[[:space:]]*).*/\1cubic/' "$sysctl_file" 2>/dev/null || true
else
mkdir -p /etc/sysctl.d 2>/dev/null
cat > "$sysctl_file" <<EOF
# BBR disabled by allinone
net.core.default_qdisc = fq_codel
net.ipv4.tcp_congestion_control = cubic
EOF
fi
sysctl -p "$sysctl_file" >/dev/null 2>&1 || true
local cc=""
local qd=""
cc=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo "unknown")
qd=$(sysctl -n net.core.default_qdisc 2>/dev/null || echo "unknown")
echo -e "${GREEN}已关闭 BBR：拥塞控制=${cc} | 队列=${qd}${NC}"
echo -e "已同步更新持久化文件: ${sysctl_file}"
pause_any_key
}
function feature_bbr_status() {
local cc="" qd="" avail="" tfo="" rmem="" wmem="" tcp_r="" tcp_w=""
cc=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo "unknown")
qd=$(sysctl -n net.core.default_qdisc 2>/dev/null || echo "unknown")
avail=$(sysctl -n net.ipv4.tcp_available_congestion_control 2>/dev/null || echo "unknown")
tfo=$(sysctl -n net.ipv4.tcp_fastopen 2>/dev/null || echo "unknown")
rmem=$(sysctl -n net.core.rmem_max 2>/dev/null || echo "0")
wmem=$(sysctl -n net.core.wmem_max 2>/dev/null || echo "0")
tcp_r=$(sysctl -n net.ipv4.tcp_rmem 2>/dev/null || echo "unknown")
tcp_w=$(sysctl -n net.ipv4.tcp_wmem 2>/dev/null || echo "unknown")
echo -e "${CYAN}---- 当前内核网络参数 ----${NC}"
echo -e "拥塞控制算法 : ${GREEN}${cc}${NC}"
echo -e "默认队列规则 : ${GREEN}${qd}${NC}"
echo -e "内核可用算法 : ${avail}"
echo -e "TCP Fast Open: ${tfo}"
echo -e "rmem_max     : ${rmem} bytes"
echo -e "wmem_max     : ${wmem} bytes"
echo -e "tcp_rmem     : ${tcp_r}"
echo -e "tcp_wmem     : ${tcp_w}"
if [ "$cc" == "bbr" ]; then
echo -e "BBR 状态     : ${GREEN}已开启${NC}"
else
echo -e "BBR 状态     : ${YELLOW}未开启（当前为 ${cc}）${NC}"
fi
if command -v lsmod >/dev/null 2>&1 && lsmod 2>/dev/null | grep -q '^tcp_bbr'; then
echo -e "tcp_bbr 模块 : 已加载"
else
echo -e "tcp_bbr 模块 : 未检测到已加载（可能已内置或未加载）"
fi
local sysctl_file="/etc/sysctl.d/99-allinone-4k.conf"
if [ -f "$sysctl_file" ]; then
echo -e "\n${CYAN}---- 持久化文件 ${sysctl_file} ----${NC}"
grep -E '^(net\.(core\.default_qdisc|ipv4\.tcp_congestion_control|ipv4\.tcp_fastopen|core\.rmem_max|core\.wmem_max))' "$sysctl_file" 2>/dev/null || true
else
echo -e "\n${YELLOW}未找到持久化调优文件 ${sysctl_file}${NC}"
fi
}
function feature_bbr_menu() {
while true; do
clear
ui_rule "$CYAN" 64
ui_title "BBR 加速（开启 / 关闭 / 查看）"
ui_rule "$CYAN" 64
echo -e "  1. ${GREEN}开启 BBR + 4K 网络调优${NC}"
echo -e "  2. ${GREEN}关闭 BBR（切换为 cubic + fq_codel）${NC}"
echo -e "  3. ${GREEN}查看当前 BBR / 网络状态${NC}"
echo -e "  0. ${YELLOW}返回主菜单${NC}"
ui_rule "$CYAN" 64
local bc=""
read -p "请输入选项 [0-3]: " bc || { echo ""; return; }
case "$bc" in
1) feature_bbr_enable ;;
2) feature_bbr_disable ;;
3)
clear
ui_rule "$CYAN" 64
ui_title "BBR / 网络状态查看"
ui_rule "$CYAN" 64
feature_bbr_status
pause_any_key
;;
0|"") return ;;
*) echo -e "${RED}无效选项，请重新输入！${NC}"; sleep 1 ;;
esac
done
}
function feature_update_kernels() {
clear
ui_rule "$CYAN" 64
ui_title "更新内核 / 服务端组件"
ui_rule "$CYAN" 64
if ! require_installed; then return; fi
local choice=""
echo -e "  1. ${GREEN}更新全部内核${NC} (sing-box / cloudflared / Snell / Juicity / Brook / Mita / Sudoku)"
echo -e "  2. 仅更新 Sing-box"
echo -e "  3. 仅更新 Cloudflared"
echo -e "  4. 仅更新 Snell"
echo -e "  5. 仅更新 Juicity"
echo -e "  6. 仅更新 Brook"
echo -e "  7. 仅更新 Mieru (mita)"
echo -e "  8. 仅更新 Sudoku"
echo -e "  0. ${YELLOW}返回主菜单${NC}"
read -p "请输入选项 [0-8]: " choice || { echo ""; return; }
local target=""
case "$choice" in
1) target="all" ;;
2) target="singbox" ;;
3) target="cloudflared" ;;
4) target="snell" ;;
5) target="juicity" ;;
6) target="brook" ;;
7) target="mita" ;;
8) target="sudoku" ;;
0|"") return ;;
*) echo -e "${RED}无效选项。${NC}"; pause_any_key; return ;;
esac
load_installed_state || { echo -e "${RED}读取已安装配置失败。${NC}"; pause_any_key; return; }
local arch_sb="" arch_cf="" arch_snell="" arch_juicity="" arch_brook="" arch_mita="" arch_sudoku=""
if ! detect_arch; then
echo -e "${RED}当前架构 $(uname -m) 暂不支持！${NC}"
pause_any_key
return
fi
local base_dir="/opt/allinone_quick"
local ok_list=""
local fail_list=""
local do_sb=0 do_cf=0 do_snell=0 do_juicity=0 do_brook=0 do_mita=0 do_sudoku=0
case "$target" in
all) do_sb=1; do_cf=1; do_snell=1; do_juicity=1; do_brook=1; do_mita=1; do_sudoku=1 ;;
singbox) do_sb=1 ;;
cloudflared) do_cf=1 ;;
snell) do_snell=1 ;;
juicity) do_juicity=1 ;;
brook) do_brook=1 ;;
mita) do_mita=1 ;;
sudoku) do_sudoku=1 ;;
esac
echo ""
if [ $do_sb -eq 1 ]; then
if download_singbox; then ok_list="${ok_list} sing-box"; else fail_list="${fail_list} sing-box"; fi
fi
if [ $do_cf -eq 1 ]; then
if download_cloudflared; then ok_list="${ok_list} cloudflared"; else fail_list="${fail_list} cloudflared"; fi
fi
if [ $do_snell -eq 1 ]; then
if download_snell; then ok_list="${ok_list} Snell"; else fail_list="${fail_list} Snell"; fi
fi
if [ $do_juicity -eq 1 ]; then
if download_juicity; then ok_list="${ok_list} Juicity"; else fail_list="${fail_list} Juicity"; fi
fi
if [ $do_brook -eq 1 ]; then
if download_brook; then ok_list="${ok_list} Brook"; else fail_list="${fail_list} Brook"; fi
fi
if [ $do_mita -eq 1 ]; then
mita_bin=""
mita_systemd=0
if download_mita; then ok_list="${ok_list} Mieru(mita)"; else fail_list="${fail_list} Mieru(mita)"; fi
fi
if [ $do_sudoku -eq 1 ]; then
if download_sudoku; then ok_list="${ok_list} Sudoku"; else fail_list="${fail_list} Sudoku"; fi
fi
echo ""
if [ -z "$ok_list" ]; then
echo -e "${RED}没有成功更新任何内核（已尝试直连及公用 GitHub 代理，cloudflared 还会尝试官方备用源；请查看上方失败原因）。${NC}"
if [ -n "$fail_list" ]; then
echo -e "${YELLOW}失败项:${fail_list}${NC}"
fi
pause_any_key
return
fi
chmod +x "$base_dir/sing-box" "$base_dir/cloudflared-linux" "$base_dir/snell-server" "$base_dir/juicity-server" "$base_dir/brook" "$base_dir/mita" "$base_dir/sudoku" 2>/dev/null || true
if [ -x "$base_dir/snell-server" ]; then snell_installed=1; else snell_installed=0; fi
if [ -x "$base_dir/juicity-server" ]; then juicity_ok=1; else juicity_ok=0; fi
if [ -x "$base_dir/brook" ]; then brook_ok=1; else brook_ok=0; fi
if [ -x "$base_dir/mita" ] || command -v mita >/dev/null 2>&1; then mieru_ok=1; else mieru_ok=0; fi
if [ -x "$base_dir/sudoku" ]; then sudoku_ok=1; else sudoku_ok=0; fi
echo -e "${GREEN}已成功更新:${ok_list}${NC}"
if [ -n "$fail_list" ]; then
echo -e "${YELLOW}更新失败（已保留旧版）:${fail_list}${NC}"
fi
echo -e "旧版二进制已备份为同名 .bak 文件（位于 ${base_dir}/）。"
echo -e "\n${YELLOW}正在校验配置并重启全部服务...${NC}"
apply_changes_and_restart
echo -e "${GREEN}内核更新流程完成！${NC}"
pause_any_key
}
function print_log_tail() {
local file="$1"
local lines="${2:-60}"
if [ -s "$file" ]; then
echo -e "${CYAN}----- ${file} (最后 ${lines} 行) -----${NC}"
tail -n "$lines" "$file" 2>/dev/null || true
else
echo -e "${YELLOW}(日志文件不存在或为空: ${file})${NC}"
fi
}
function show_cloudflared_logs() {
local dir="/opt/allinone_quick"
if [ -f "$dir/cloudflared.log" ] && [ -s "$dir/cloudflared.log" ]; then
print_log_tail "$dir/cloudflared.log" 80
fi
if [ -f "$dir/argo_main.log" ] && [ -s "$dir/argo_main.log" ]; then
print_log_tail "$dir/argo_main.log" 80
fi
if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
if systemctl list-unit-files 2>/dev/null | grep -q '^cloudflared\.service'; then
echo -e "${CYAN}----- journalctl -u cloudflared (最后 80 行) -----${NC}"
journalctl -u cloudflared -n 80 --no-pager -o cat 2>/dev/null || true
fi
fi
if [ ! -s "$dir/cloudflared.log" ] && [ ! -s "$dir/argo_main.log" ] && ! { command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; }; then
echo -e "${YELLOW}当前未找到 Cloudflared/Argo 日志文件（临时隧道日志可能已被清理）。${NC}"
fi
}
function show_mita_logs() {
local dir="/opt/allinone_quick"
if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
if systemctl list-unit-files 2>/dev/null | grep -q '^mita\.service'; then
echo -e "${CYAN}----- journalctl -u mita (最后 60 行) -----${NC}"
journalctl -u mita -n 60 --no-pager -o cat 2>/dev/null || true
fi
fi
print_log_tail "$dir/mita.log" 60
print_log_tail "$dir/mita_apply.log" 30
print_log_tail "$dir/mita_start.log" 30
}
function show_all_logs_summary() {
local dir="/opt/allinone_quick"
local f
local any=0
for f in singbox.log cloudflared.log argo_main.log snell.log juicity.log brook.log mita.log mita_apply.log mita_start.log sudoku.log autostart.log; do
if [ -s "$dir/$f" ]; then
any=1
echo -e "${CYAN}----- ${dir}/${f} (最后 20 行) -----${NC}"
tail -n 20 "$dir/$f" 2>/dev/null || true
echo ""
fi
done
if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
if systemctl list-unit-files 2>/dev/null | grep -q '^cloudflared\.service'; then
any=1
echo -e "${CYAN}----- journalctl -u cloudflared (最后 20 行) -----${NC}"
journalctl -u cloudflared -n 20 --no-pager -o cat 2>/dev/null || true
echo ""
fi
fi
if [ $any -eq 0 ]; then
echo -e "${YELLOW}未找到任何 .log 日志文件或日志均为空。${NC}"
fi
}
function show_configured_service_status() {
local dir="/opt/allinone_quick"
if [ -f "$dir/restart.env" ]; then
load_installed_state >/dev/null 2>&1 || true
fi
echo -e "${CYAN}---- 进程状态（PID 文件）----${NC}"
local entry label pidfile pid
for entry in \
        "Sing-box:$dir/singbox.pid" \
        "Argo 路径分流器:$dir/argo_router.pid" \
        "Snell:$dir/snell.pid" \
        "Juicity:$dir/juicity.pid" \
        "Brook:$dir/brook.pid" \
        "Sudoku:$dir/sudoku.pid" \
        "订阅 HTTP 服务:$dir/sub_http.pid"; do
label="${entry%%:*}"
pidfile="${entry#*:}"
if [ -f "$pidfile" ]; then
pid=$(tr -d ' \r\n' < "$pidfile" 2>/dev/null)
if [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null; then
echo -e "  ${GREEN}[运行中]${NC} ${label} (PID: ${pid})"
else
echo -e "  ${RED}[未运行]${NC} ${label} (PID 文件残留: ${pid:-空})"
fi
else
echo -e "  ${YELLOW}[未启动]${NC} ${label}"
fi
done
if [ -S /var/run/mita/mita.sock ]; then
echo -e "  ${GREEN}[运行中]${NC} Mieru (mita) (服务 socket 就绪)"
elif [ -f "$dir/mita.pid" ]; then
pid=$(tr -d ' \r\n' < "$dir/mita.pid" 2>/dev/null)
if [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null; then
echo -e "  ${GREEN}[运行中]${NC} Mieru (mita) (PID: ${pid})"
else
echo -e "  ${RED}[未运行]${NC} Mieru (mita)"
fi
else
echo -e "  ${YELLOW}[未启动]${NC} Mieru (mita)"
fi
if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ] && systemctl list-unit-files 2>/dev/null | grep -q '^cloudflared\.service'; then
if systemctl is-active --quiet cloudflared 2>/dev/null; then
echo -e "  ${GREEN}[运行中]${NC} Cloudflared (systemd: cloudflared)"
else
echo -e "  ${RED}[未运行]${NC} Cloudflared (systemd: cloudflared)"
fi
elif [ -f "$dir/cf_main.pid" ]; then
pid=$(tr -d ' \r\n' < "$dir/cf_main.pid" 2>/dev/null)
if [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null; then
echo -e "  ${GREEN}[运行中]${NC} Cloudflared (PID: ${pid})"
else
echo -e "  ${RED}[未运行]${NC} Cloudflared"
fi
else
echo -e "  ${YELLOW}[未启动]${NC} Cloudflared"
fi
echo -e "\n${CYAN}---- 已配置端口监听状态 ----${NC}"
if [ -n "${sub_port:-}" ] || [ -n "${port_reality:-}" ]; then
if command -v ss >/dev/null 2>&1; then
local items=(
"${port_argo_entry}:Argo本地入口"
"${port_argo_vl}:Argo-VLESS"
"${port_argo_tr}:Argo-Trojan"
"${port_reality}:Reality Vision"
"${port_rel_grpc}:Reality gRPC"
"${port_anytls}:AnyTLS"
"${port_naive}:Naive"
"${port_hy2}:Hysteria2"
"${port_tuic}:TUIC"
"${port_ss_v6}:SS-IPv6"
"${port_snell}:Snell"
"${port_juicity}:Juicity"
"${port_brook}:Brook"
"${port_mieru}:Mieru"
"${port_sudoku}:Sudoku"
"${sub_port}:订阅HTTP"
)
local it p lbl
for it in "${items[@]}"; do
p="${it%%:*}"
lbl="${it#*:}"
[ -z "$p" ] && continue
if ss -tulpn 2>/dev/null | grep -qE "[:.]${p}([[:space:]]|$)"; then
echo -e "  ${GREEN}[监听中]${NC} ${lbl} (端口 ${p})"
else
echo -e "  ${RED}[未监听]${NC} ${lbl} (端口 ${p})"
fi
done
else
echo -e "  ${YELLOW}未找到 ss 命令，无法检测监听端口。${NC}"
fi
else
echo -e "  ${YELLOW}未读取到端口配置（请确认已安装）。${NC}"
fi
if [ -n "${sub_port:-}" ] && [ -n "${sub_token:-}" ]; then
echo -e "\n${CYAN}---- 订阅文件状态 ----${NC}"
if [ -f "/var/www/allinone_sub/${sub_token}/sub.txt" ]; then
echo -e "  ${GREEN}[存在]${NC} /var/www/allinone_sub/${sub_token}/sub.txt"
else
echo -e "  ${RED}[缺失]${NC} /var/www/allinone_sub/${sub_token}/sub.txt"
fi
fi
echo -e "\n${CYAN}---- 开机自启状态 ----${NC}"
local auto_mode=""
if [ -f "$dir/autostart.mode" ]; then
auto_mode=$(tr -d ' \r\n' < "$dir/autostart.mode" 2>/dev/null)
fi
case "$auto_mode" in
systemd)
if command -v systemctl >/dev/null 2>&1 && systemctl is-enabled --quiet allinone-proxy.service 2>/dev/null; then
echo -e "  ${GREEN}[已启用]${NC} systemd: allinone-proxy.service"
else
echo -e "  ${RED}[未启用]${NC} systemd: allinone-proxy.service"
fi
;;
openrc)
if [ -f /etc/init.d/allinone-proxy ] && command -v rc-update >/dev/null 2>&1 && rc-update show default 2>/dev/null | grep -q 'allinone-proxy'; then
echo -e "  ${GREEN}[已启用]${NC} OpenRC: /etc/init.d/allinone-proxy"
else
echo -e "  ${RED}[未启用]${NC} OpenRC: /etc/init.d/allinone-proxy"
fi
;;
cron)
if command -v crontab >/dev/null 2>&1 && crontab -l 2>/dev/null | grep -qF '/opt/allinone_quick/boot_start.sh'; then
echo -e "  ${GREEN}[已启用]${NC} cron @reboot: /opt/allinone_quick/boot_start.sh"
else
echo -e "  ${RED}[未启用]${NC} cron @reboot"
fi
;;
rc-local)
if [ -x /etc/rc.local ] && grep -qF '/opt/allinone_quick/boot_start.sh' /etc/rc.local 2>/dev/null; then
echo -e "  ${GREEN}[已启用]${NC} /etc/rc.local"
else
echo -e "  ${RED}[未启用]${NC} /etc/rc.local"
fi
;;
*)
echo -e "  ${YELLOW}[未配置]${NC} 可执行菜单 3 重启服务或重新安装以注册开机自启"
;;
esac
}
function feature_view_logs() {
while true; do
clear
ui_rule "$CYAN" 64
ui_title "查看运行日志与服务状态"
ui_rule "$CYAN" 64
echo -e "  1. 全部日志汇总 (最后 20 行)"
echo -e "  2. Sing-box 日志"
echo -e "  3. Cloudflared / Argo 日志"
echo -e "  4. Snell 日志"
echo -e "  5. Juicity 日志"
echo -e "  6. Brook 日志"
echo -e "  7. Mieru (mita) 日志"
echo -e "  8. Sudoku 日志"
echo -e "  9. 服务与端口运行状态"
echo -e "  0. ${YELLOW}返回主菜单${NC}"
ui_rule "$CYAN" 64
local lc=""
read -p "请输入选项 [0-9]: " lc || { echo ""; return; }
case "$lc" in
1)
clear
ui_rule "$CYAN" 64
ui_title "全部日志汇总"
ui_rule "$CYAN" 64
show_all_logs_summary
pause_any_key
;;
2)
clear
ui_rule "$CYAN" 64
ui_title "Sing-box 日志"
ui_rule "$CYAN" 64
print_log_tail "/opt/allinone_quick/singbox.log" 100
pause_any_key
;;
3)
clear
ui_rule "$CYAN" 64
ui_title "Cloudflared / Argo 日志"
ui_rule "$CYAN" 64
show_cloudflared_logs
pause_any_key
;;
4)
clear
ui_rule "$CYAN" 64
ui_title "Snell 日志"
ui_rule "$CYAN" 64
print_log_tail "/opt/allinone_quick/snell.log" 80
pause_any_key
;;
5)
clear
ui_rule "$CYAN" 64
ui_title "Juicity 日志"
ui_rule "$CYAN" 64
print_log_tail "/opt/allinone_quick/juicity.log" 80
pause_any_key
;;
6)
clear
ui_rule "$CYAN" 64
ui_title "Brook 日志"
ui_rule "$CYAN" 64
print_log_tail "/opt/allinone_quick/brook.log" 80
pause_any_key
;;
7)
clear
ui_rule "$CYAN" 64
ui_title "Mieru (mita) 日志"
ui_rule "$CYAN" 64
show_mita_logs
pause_any_key
;;
8)
clear
ui_rule "$CYAN" 64
ui_title "Sudoku 日志"
ui_rule "$CYAN" 64
print_log_tail "/opt/allinone_quick/sudoku.log" 80
pause_any_key
;;
9)
clear
ui_rule "$CYAN" 64
ui_title "服务与端口运行状态"
ui_rule "$CYAN" 64
show_configured_service_status
pause_any_key
;;
0|"") return ;;
*) echo -e "${RED}无效选项，请重新输入！${NC}"; sleep 1 ;;
esac
done
}
function disabled_protocol_add() {
local list="${1:-}"
local id="$2"
if [ -z "$list" ]; then
echo "$id"
return
fi
case ",${list}," in
*",${id},"*) echo "$list" ;;
*) echo "${list},${id}" ;;
esac
}
function disabled_protocol_remove() {
local list="${1:-}"
local id="$2"
local out=""
local item
local IFS=','
for item in $list; do
[ -z "$item" ] && continue
[ "$item" == "$id" ] && continue
if [ -z "$out" ]; then
out="$item"
else
out="${out},${item}"
fi
done
echo "$out"
}
function protocol_unavailable_reason() {
case "$1" in
naive) echo "当前 Sing-box 内核不支持 Naive 入站，请先用菜单 7「更新内核」更新 Sing-box" ;;
snell) echo "未检测到 snell-server，请先用菜单 7「更新内核」补装 Snell" ;;
juicity) echo "未检测到 juicity-server，请先用菜单 7「更新内核」补装 Juicity" ;;
brook) echo "未检测到 brook，请先用菜单 7「更新内核」补装 Brook" ;;
mieru) echo "未检测到 mita，请先用菜单 7「更新内核」补装 Mieru" ;;
sudoku) echo "未检测到 sudoku，请先用菜单 7「更新内核」补装 Sudoku" ;;
*) echo "当前环境未安装或不可用" ;;
esac
}
function protocol_port_summary() {
local pid="$1"
case "$pid" in
argo_vless) echo "本地端口 ${port_argo_vl} (入口 ${port_argo_entry})" ;;
argo_trojan) echo "本地端口 ${port_argo_tr} (入口 ${port_argo_entry})" ;;
reality) echo "端口 ${port_reality}" ;;
reality_grpc) echo "端口 ${port_rel_grpc}" ;;
anytls) echo "端口 ${port_anytls}" ;;
naive) echo "端口 ${port_naive}" ;;
hy2) echo "端口 ${port_hy2}" ;;
tuic) echo "端口 ${port_tuic}" ;;
ss) echo "端口 ${port_ss_v6}" ;;
snell) echo "端口 ${port_snell}" ;;
juicity) echo "端口 ${port_juicity}" ;;
brook) echo "端口 ${port_brook}" ;;
mieru) echo "端口 ${port_mieru}" ;;
sudoku) echo "端口 ${port_sudoku}" ;;
esac
}
function feature_protocol_management() {
clear
ui_rule "$CYAN" 64
ui_title "协议管理（删除 / 恢复某个协议）"
ui_rule "$CYAN" 64
if ! require_installed; then return; fi
load_installed_state || { echo -e "${RED}读取已安装配置失败。${NC}"; pause_any_key; return; }
local ids=(argo_vless argo_trojan reality reality_grpc anytls naive hy2 tuic ss snell juicity brook mieru sudoku)
while true; do
clear
ui_rule "$CYAN" 64
ui_title "协议管理（删除 / 恢复某个协议）"
ui_rule "$CYAN" 64
load_installed_state || { echo -e "${RED}读取已安装配置失败。${NC}"; pause_any_key; return; }
echo -e "已停用协议: ${YELLOW}${DISABLED_PROTOCOLS:-无}${NC}"
echo -e "选择已启用协议 = 删除(停用)，选择已停用协议 = 恢复(启用)"
echo -e "${CYAN}------------------------------------------------------------------${NC}"
local i=0
local pid name status extra reason
for pid in "${ids[@]}"; do
i=$((i+1))
name=$(protocol_display_name "$pid")
extra=$(protocol_port_summary "$pid")
if is_protocol_disabled "$pid"; then
status="${YELLOW}[已停用]${NC}"
elif protocol_installed "$pid"; then
status="${GREEN}[已启用]${NC}"
else
status="${RED}[不可用]${NC}"
fi
echo -e "  $(printf '%2d' "$i"). ${name}  ${status}  ${extra}"
done
echo -e "   0. ${YELLOW}返回主菜单${NC}"
ui_rule "$CYAN" 64
local choice=""
read -p "请输入协议编号进行 删除/恢复 [0-14]: " choice || { echo ""; return; }
if [ -z "$choice" ] || [ "$choice" == "0" ]; then
return
fi
if ! [[ "$choice" =~ ^[0-9]+$ ]] || [ "$choice" -lt 1 ] || [ "$choice" -gt ${#ids[@]} ]; then
echo -e "${RED}无效选项，请重新输入！${NC}"
sleep 1
continue
fi
pid="${ids[$((choice-1))]}"
name=$(protocol_display_name "$pid")
if is_protocol_disabled "$pid"; then
if ! protocol_installed "$pid"; then
reason=$(protocol_unavailable_reason "$pid")
echo -e "${RED}无法恢复 ${name}：${reason}${NC}"
pause_any_key
continue
fi
echo -e "${YELLOW}正在恢复协议: ${name} ...${NC}"
DISABLED_PROTOCOLS=$(disabled_protocol_remove "$DISABLED_PROTOCOLS" "$pid")
apply_changes_and_restart
echo -e "${GREEN}协议 ${name} 已恢复并重新加入节点与订阅。${NC}"
pause_any_key
else
if ! protocol_installed "$pid"; then
reason=$(protocol_unavailable_reason "$pid")
echo -e "${RED}${name} 当前不可用，无需删除：${reason}${NC}"
pause_any_key
continue
fi
echo -e "${YELLOW}正在删除(停用)协议: ${name} ...${NC}"
DISABLED_PROTOCOLS=$(disabled_protocol_add "$DISABLED_PROTOCOLS" "$pid")
apply_changes_and_restart
echo -e "${GREEN}协议 ${name} 已停用，对应进程/入站已移除，节点与订阅已更新。${NC}"
echo -e "可随时在本菜单选择该协议编号恢复。"
pause_any_key
fi
done
}
function quicktunnel_all_in_one() {
clear
ui_rule "$CYAN" 64
ui_title "一键全协议梭哈部署启动中 (14协议全栈 + 0-RTT + ECH + 4K内核调优)"
echo -e "  ${DIM}Sing-box主力 + 单Argo双路径 + Snell双栈 + SS-IPv6${NC}"
ui_rule "$CYAN" 64
echo ""
local server_ip=""
local server_ipv6=""
local ips=4
local opt_preview_host=""
collect_occupied_other_ports
select_vps_mode
echo -e "${YELLOW}请选择 Argo 隧道模式：${NC}"
echo -e "  1. ${GREEN}临时隧道 (Quick Tunnel)${NC}"
echo -e "  2. ${GREEN}固定隧道 (Custom Domain / Token)${NC}"
read -p "请输入选项 [1-2，默认 2]: " tunnel_mode || { echo ""; return; }
tunnel_mode=${tunnel_mode:-2}
case "$tunnel_mode" in
1|2) ;;
*) echo -e "${RED}无效的隧道模式，返回主菜单。${NC}"; sleep 1; return ;;
esac
local argo_token=""
local custom_argo_domain=""
if [ "$tunnel_mode" == "2" ]; then
read -p "请输入你的固定访问域名: " custom_argo_domain || { echo ""; return; }
local tn_ok=0
while [ $tn_ok -lt 3 ]; do
read -r -p "请输入你的 Argo Tunnel Token (完整 eyJh... 形式): " argo_token || { echo ""; return; }
argo_token=$(echo "$argo_token" | tr -d '\r\n ')
if [ -f "$argo_token" ] && grep -q '"TunnelID"' "$argo_token" 2>/dev/null; then
tn_ok=1
break
fi
local tn_raw="$argo_token"
local tn_pad=""
tn_pad=$(echo -n "$tn_raw" | sed -e 's/-/+/g' -e 's/_/\//g')
case $(( ${#tn_pad} % 4 )) in
2) tn_pad="${tn_pad}==" ;;
3) tn_pad="${tn_pad}=" ;;
esac
local tn_json=""
tn_json=$(echo -n "$tn_pad" | b64_decode)
if echo "$tn_json" | grep -q '"t"' && echo "$tn_json" | grep -q '"s"'; then
tn_ok=1
break
fi
tn_ok=$((tn_ok+1))
echo -e "${RED}Token 无法解析为隧道凭据（缺少 t/s 字段），请重新粘贴完整的 eyJh... Token${NC}"
done
if [ $tn_ok -eq 0 ]; then
echo -e "${RED}Token 无效，已返回主菜单。${NC}"
sleep 1
return
fi
if [ -z "$argo_token" ] || [ -z "$custom_argo_domain" ]; then
echo -e "${RED}Token 或域名不能为空，已返回主菜单。${NC}"
sleep 1
return
fi
fi
local port_argo_entry=""
local argo_prompt_done=0
while [ $argo_prompt_done -eq 0 ]; do
local input_argo_port=""
read -p "请输入 Argo 本地监听端口 (默认: 8880): " input_argo_port || { echo ""; return; }
port_argo_entry=${input_argo_port:-8880}
if [[ "$port_argo_entry" =~ ^[0-9]{1,6}$ ]]; then
port_argo_entry=$((10#$port_argo_entry))
else
port_argo_entry=0
fi
if [ "$port_argo_entry" -lt 1 ] || [ "$port_argo_entry" -gt 65000 ]; then
echo -e "${RED}端口输入错误，将自动使用默认端口 8880${NC}"
port_argo_entry=8880
fi
if [ "$VPS_MODE" == "2" ] && [[ "${NAT_SUB_PORT:-}" =~ ^[0-9]+$ ]]; then
local argo_try="$port_argo_entry"
local argo_shift=0
while [ $argo_shift -lt 100 ]; do
if [ "$NAT_SUB_PORT" -ge "$argo_try" ] && [ "$NAT_SUB_PORT" -le $((argo_try+2)) ]; then
argo_try=$((argo_try+3))
if [ $argo_try -gt 65000 ]; then
argo_try=8880
fi
argo_shift=$((argo_shift+1))
else
break
fi
done
if [ "$argo_try" != "$port_argo_entry" ]; then
echo -e "${YELLOW}NAT 订阅端口 ${NAT_SUB_PORT} 与 Argo 本地入口组冲突，已自动改用端口 ${argo_try} (VLESS $((argo_try+1)) / Trojan $((argo_try+2)))${NC}"
port_argo_entry="$argo_try"
fi
fi
local argo_conflict_msg=""
local cp occ_detail
for cp in "$port_argo_entry" $((port_argo_entry+1)) $((port_argo_entry+2)); do
if is_occupied_other_port "$cp"; then
occ_detail=$(port_occupied_by_other "$cp" || true)
argo_conflict_msg="${argo_conflict_msg}  ${cp} -> ${occ_detail:-其他服务占用};"
fi
done
if [ -n "$argo_conflict_msg" ]; then
local argo_hint=""
argo_hint=$(suggest_free_argo_entry || true)
echo -e "${RED}Argo 本地入口组端口已被其他服务占用:${NC}${argo_conflict_msg}"
if [ -n "$argo_hint" ]; then
echo -e "${YELLOW}为避免影响服务器上原有服务，请更换端口（可改用空闲端口: ${GREEN}${argo_hint}${NC}${YELLOW}）。${NC}"
else
echo -e "${YELLOW}为避免影响服务器上原有服务，请更换 Argo 本地监听端口。${NC}"
fi
continue
fi
argo_prompt_done=1
done
echo ""
echo -e "${YELLOW}正在探测服务器双栈公网 IP...${NC}"
server_ip=$(get_server_ip)
server_ipv6=$(get_server_ipv6)
ips=$(get_cloudflared_edge_version "$server_ip" "$server_ipv6")
opt_preview_host=$(get_opt_preview_host)
if [ "$VPS_MODE" == "2" ]; then
ip_choice=2
echo -e "${YELLOW}NAT VPS 模式：直连节点将只使用 IPv6 (${server_ipv6:-未检测到})，TCP/UDP 直连协议不占用 IPv4 端口${NC}"
else
echo -e "${YELLOW}请选择客户端节点和订阅链接中使用的服务器 IP 类型：${NC}"
echo -e "  1. ${GREEN}IPv4 优先${NC} (${server_ip:-未检测到})"
echo -e "  2. ${GREEN}IPv6 优先${NC} (${server_ipv6:-未检测到})"
if [ -n "$server_ip" ] && [ -n "$server_ipv6" ]; then
echo -e "  3. ${GREEN}双栈 v4+v6${NC} (同时生成 IPv4 与 IPv6 两套直连节点: ${server_ip} + ${server_ipv6})"
echo -e "  4. ${GREEN}优选域名${NC} (自建域名在本地可能被污染时使用，Argo 节点 Host/SNI 改走 ${opt_preview_host})"
read -p "请输入选项 [1-4，默认 2]: " ip_choice || { echo ""; return; }
ip_choice=${ip_choice:-2}
case "$ip_choice" in
1|2|3|4) ;;
*) echo -e "${RED}无效选项，按 IPv6 优先继续。${NC}"; ip_choice=2 ;;
esac
else
echo -e "  3. ${GREEN}优选域名${NC} (自建域名在本地可能被污染时使用，Argo 节点 Host/SNI 改走 ${opt_preview_host})"
read -p "请输入选项 [1-3，默认 2]: " ip_choice || { echo ""; return; }
ip_choice=${ip_choice:-2}
case "$ip_choice" in
1|2|3) ;;
*) echo -e "${RED}无效选项，按 IPv6 优先继续。${NC}"; ip_choice=2 ;;
esac
if [ "$ip_choice" == "3" ]; then
ip_choice=4
fi
fi
fi
echo -e "\n${YELLOW}=== 自定义节点命名 ===${NC}"
local default_host_display=""
default_host_display=$(get_hostname_display)
echo -e "${GREEN}留空则自动使用本机主机名 (${default_host_display}) 作为节点前缀${NC}"
read -p "请输入自定义节点名称前缀 (留空 = 使用本机主机名): " custom_tag || { echo ""; return; }
collect_occupied_other_ports
show_progress 1 "正在检查端口占用并预分配安装端口..."
local preflight_base=""
local preflight_sub=""
if ! preflight_base=$(get_or_create_base_port) || [ -z "$preflight_base" ]; then
echo -e "\n${RED}安装前端口检查失败：无法分配可用的直连端口段，已中止安装，未改动现有服务。${NC}"
pause_any_key
return
fi
if ! preflight_sub=$(get_or_create_sub_port) || [ -z "$preflight_sub" ]; then
echo -e "\n${RED}安装前端口检查失败：无法分配可用的订阅端口，已中止安装，未改动现有服务。${NC}"
pause_any_key
return
fi
echo ""
echo -e "${GREEN}端口预检通过（已避开 VPS 上其他服务占用的端口）：${NC}"
echo -e "  Argo 本地入口组: ${port_argo_entry} (VLESS $((port_argo_entry+1)) / Trojan $((port_argo_entry+2)))"
echo -e "  直连端口段: ${preflight_base} - $((preflight_base+11))"
echo -e "  订阅服务端口: ${preflight_sub}"
echo ""
show_progress 1 "初始化运行环境并彻底清空旧进程与历史文件..."
stop_all_services
optimize_network_4k
install_deps
rm -rf /opt/allinone /opt/allinone_quick /var/www/allinone_sub /etc/cloudflared >/dev/null 2>&1
if [ -d /opt/allinone_quick ] || [ -d /var/www/allinone_sub ]; then
chown -R root:root /opt/allinone_quick /var/www/allinone_sub /etc/cloudflared >/dev/null 2>&1
chmod -R u+rwX /opt/allinone_quick /var/www/allinone_sub /etc/cloudflared >/dev/null 2>&1
rm -rf /opt/allinone /opt/allinone_quick /var/www/allinone_sub /etc/cloudflared >/dev/null 2>&1
fi
if [ -d /opt/allinone_quick ]; then
echo -e "${RED}旧目录 /opt/allinone_quick 无法清理（可能被进程占用或底层权限异常），已中止。${NC}"
pause_any_key
return
fi
mkdir -p /opt/allinone_quick/cert >/dev/null 2>&1
if [ ! -d /opt/allinone_quick/cert ]; then
echo -e "${RED}无法创建 /opt/allinone_quick/cert，请确认以 root 运行且磁盘正常。${NC}"
pause_any_key
return
fi
cd /opt/allinone_quick || exit 1
local arch_sb="" arch_cf="" arch_snell="" arch_juicity="" arch_brook="" arch_mita="" arch_sudoku=""
if ! detect_arch; then
echo -e "\n${RED}当前架构 $(uname -m) 暂不支持！${NC}"
pause_any_key
return
fi
local mita_bin=""
local mita_systemd=0
download_singbox || true
download_cloudflared || true
download_snell || true
download_juicity || true
download_brook || true
download_mita || true
if [ -z "$mita_bin" ] && [ -x /opt/allinone_quick/mita ]; then
mita_bin="/opt/allinone_quick/mita"
fi
download_sudoku || true
chmod +x /opt/allinone_quick/sing-box /opt/allinone_quick/cloudflared-linux 2>/dev/null
[ -f /opt/allinone_quick/snell-server ] && chmod +x /opt/allinone_quick/snell-server
[ -f /opt/allinone_quick/juicity-server ] && chmod +x /opt/allinone_quick/juicity-server
[ -f /opt/allinone_quick/brook ] && chmod +x /opt/allinone_quick/brook
[ -f /opt/allinone_quick/mita ] && chmod +x /opt/allinone_quick/mita
[ -f /opt/allinone_quick/sudoku ] && chmod +x /opt/allinone_quick/sudoku
if [ ! -x /opt/allinone_quick/sing-box ] || [ ! -x /opt/allinone_quick/cloudflared-linux ]; then
echo -e "\n${RED}核心文件下载失败，请检查服务器网络连接并查看上方失败原因（cloudflared 已额外尝试 Cloudflare 官方源与 SourceForge 镜像）！${NC}"
pause_any_key
return
fi
show_progress 49 "正在探测服务器双栈公网 IP..."
server_ip=$(get_server_ip)
server_ipv6=$(get_server_ipv6)
ips=$(get_cloudflared_edge_version "$server_ip" "$server_ipv6")
show_progress 52 "正在自签 www.bing.com TLS 证书与 Reality X25519 密钥..."
cat > /opt/allinone_quick/cert/openssl.cnf <<EOF
[req]
distinguished_name = dn
x509_extensions = v3_req
prompt = no

[dn]
C = US
ST = Washington
L = Redmond
O = Microsoft Corporation
CN = www.bing.com

[v3_req]
subjectAltName = @alt_names

[alt_names]
DNS.1 = www.bing.com
DNS.2 = bing.com
EOF
openssl ecparam -genkey -name prime256v1 -out /opt/allinone_quick/cert/bing.key >/dev/null 2>&1
openssl req -new -x509 -days 3650 -key /opt/allinone_quick/cert/bing.key \
        -out /opt/allinone_quick/cert/bing.crt \
        -config /opt/allinone_quick/cert/openssl.cnf >/dev/null 2>&1
if [ ! -s /opt/allinone_quick/cert/bing.crt ]; then
openssl req -new -x509 -days 3650 -key /opt/allinone_quick/cert/bing.key \
            -out /opt/allinone_quick/cert/bing.crt \
            -subj "/C=US/ST=Washington/L=Redmond/O=Microsoft Corporation/CN=www.bing.com" \
            -addext "subjectAltName=DNS:www.bing.com,DNS:bing.com" >/dev/null 2>&1
fi
local reality_keys
reality_keys=$(/opt/allinone_quick/sing-box generate reality-keypair)
local reality_priv
reality_priv=$(echo "$reality_keys" | awk '/PrivateKey:/ {print $2}')
local reality_pub
reality_pub=$(echo "$reality_keys" | awk '/PublicKey:/ {print $2}')
local reality_sid
reality_sid=$(openssl rand -hex 8)
local uuid
uuid=$(cat /proc/sys/kernel/random/uuid)
local short_id
short_id=$(echo "$uuid" | awk -F- '{print $1}')
local urlpath_vless="vl-${short_id}"
local urlpath_trojan="tr-${short_id}"
local grpc_service="gr-${short_id}"
local password_all
password_all=$(openssl rand -hex 12)
local naive_user="user_${short_id}"
local mieru_user="mieru_${short_id}"
local ss_method="aes-128-gcm"
local ss_password
ss_password=$(openssl rand -hex 12)
local snell_psk
snell_psk=$(openssl rand -base64 24 | tr -dc 'a-zA-Z0-9' | head -c 24)
local port_argo_vl=$((port_argo_entry+1))
local port_argo_tr=$((port_argo_entry+2))
local port_reality
port_reality=$(get_or_create_base_port)
local port_anytls=$((port_reality+1))
local port_hy2=$((port_reality+2))
local port_tuic=$((port_reality+3))
local port_snell=$((port_reality+4))
local port_ss_v6=$((port_reality+5))
local port_rel_grpc=$((port_reality+6))
local port_naive=$((port_reality+7))
local port_juicity=$((port_reality+8))
local port_brook=$((port_reality+9))
local port_mieru=$((port_reality+10))
local port_sudoku=$((port_reality+11))
open_firewall_port "$port_reality"
open_firewall_port "$port_rel_grpc"
open_firewall_port "$port_anytls"
open_firewall_port "$port_hy2"
open_firewall_port "$port_tuic"
open_firewall_port "$port_snell"
open_firewall_port "$port_ss_v6"
open_firewall_port "$port_naive"
open_firewall_port "$port_juicity"
open_firewall_port "$port_brook"
open_firewall_port "$port_mieru"
open_firewall_port "$port_sudoku"
show_progress 58 "正在写入官方 Sing-box 全协议配置 (含 Naive 与全链路 0-RTT)..."
local naive_supported=1
DISABLED_PROTOCOLS=""
render_singbox_config
show_progress 64 "正在启动 Sing-box、Snell、Juicity、Brook、Mieru、Sudoku 守护进程..."
nohup /opt/allinone_quick/sing-box run -c /opt/allinone_quick/singbox.json >/opt/allinone_quick/singbox.log 2>&1 &
local sb_pid=$!
echo $sb_pid > /opt/allinone_quick/singbox.pid
render_argo_router_config
nohup python3 /opt/allinone_quick/argo_router.py >/dev/null 2>&1 &
echo $! > /opt/allinone_quick/argo_router.pid
render_aux_protocol_configs
local snell_installed=0
local snell_status="未安装"
if [ -x /opt/allinone_quick/snell-server ]; then
nohup /opt/allinone_quick/snell-server -c /opt/allinone_quick/snell.conf >/opt/allinone_quick/snell.log 2>&1 &
local snell_pid=$!
echo $snell_pid > /opt/allinone_quick/snell.pid
sleep 0.4
if ! kill -0 "$snell_pid" 2>/dev/null; then
sed -i "s|::0|0.0.0.0|g" /opt/allinone_quick/snell.conf
nohup /opt/allinone_quick/snell-server -c /opt/allinone_quick/snell.conf >/opt/allinone_quick/snell.log 2>&1 &
snell_pid=$!
echo $snell_pid > /opt/allinone_quick/snell.pid
sleep 0.4
fi
if kill -0 "$snell_pid" 2>/dev/null; then
snell_installed=1
local listen_info
listen_info=$(ss -tlpn 2>/dev/null | grep "pid=${snell_pid}" | awk '{print $4}' | tr '\n' ' ')
snell_status="运行正常 (PID:${snell_pid} | 监听:${listen_info:-::0:${port_snell}})"
fi
fi
local juicity_ok=0
local juicity_status="未安装"
if [ -x /opt/allinone_quick/juicity-server ]; then
nohup /opt/allinone_quick/juicity-server run -c /opt/allinone_quick/juicity.json >/opt/allinone_quick/juicity.log 2>&1 &
local juicity_pid=$!
echo $juicity_pid > /opt/allinone_quick/juicity.pid
sleep 0.4
if kill -0 "$juicity_pid" 2>/dev/null; then
juicity_ok=1
juicity_status="运行正常 (PID:${juicity_pid} | 端口:${port_juicity})"
else
juicity_status="启动失败: $(cat /opt/allinone_quick/juicity.log 2>/dev/null | tr '\n' ' ')"
fi
fi
local brook_ok=0
local brook_status="未安装"
if [ -x /opt/allinone_quick/brook ]; then
nohup /opt/allinone_quick/brook server -l ":${port_brook}" -p "${password_all}" >/opt/allinone_quick/brook.log 2>&1 &
local brook_pid=$!
echo $brook_pid > /opt/allinone_quick/brook.pid
sleep 0.4
if kill -0 "$brook_pid" 2>/dev/null; then
brook_ok=1
brook_status="运行正常 (PID:${brook_pid} | 端口:${port_brook})"
else
brook_status="启动失败: $(cat /opt/allinone_quick/brook.log 2>/dev/null | tr '\n' ' ')"
fi
fi
local mieru_ok=0
local mieru_status="未安装"
if [ -n "$mita_bin" ] && [ -x "$mita_bin" ]; then
if [ $mita_systemd -eq 1 ] && command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
systemctl daemon-reload >/dev/null 2>&1 || true
systemctl enable --now mita >/dev/null 2>&1 || systemctl restart mita >/dev/null 2>&1 || true
else
if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
systemctl disable mita >/dev/null 2>&1 || true
fi
mkdir -p /var/run/mita /etc/mita /var/cache/mita
nohup "$mita_bin" run >/opt/allinone_quick/mita.log 2>&1 &
echo $! > /opt/allinone_quick/mita.pid
fi
local m_wait=0
while [ ! -S /var/run/mita/mita.sock ] && [ $m_wait -lt 10 ]; do
sleep 0.5
m_wait=$((m_wait+1))
done
if [ -S /var/run/mita/mita.sock ]; then
"$mita_bin" stop >/dev/null 2>&1 || true
"$mita_bin" replace config /opt/allinone_quick/mieru.json >/opt/allinone_quick/mita_apply.log 2>&1 || "$mita_bin" apply config /opt/allinone_quick/mieru.json >/opt/allinone_quick/mita_apply.log 2>&1
"$mita_bin" start >/opt/allinone_quick/mita_start.log 2>&1
sleep 0.8
if ss -tlpn 2>/dev/null | grep -q ":${port_mieru}"; then
mieru_ok=1
mieru_status="运行正常 (端口:${port_mieru} | 协议:TCP)"
else
mieru_status="端口未监听: $(cat /opt/allinone_quick/mita_start.log /opt/allinone_quick/mita_apply.log 2>/dev/null | tr '\n' ' ')"
fi
else
mieru_status="守护进程未就绪: $(cat /opt/allinone_quick/mita.log 2>/dev/null | tr '\n' ' ')"
fi
fi
local sudoku_ok=0
local sudoku_status="未安装"
if [ -x /opt/allinone_quick/sudoku ]; then
nohup /opt/allinone_quick/sudoku -c /opt/allinone_quick/sudoku.json >/opt/allinone_quick/sudoku.log 2>&1 &
local sudoku_pid=$!
echo $sudoku_pid > /opt/allinone_quick/sudoku.pid
sleep 0.4
if kill -0 "$sudoku_pid" 2>/dev/null; then
sudoku_ok=1
sudoku_status="运行正常 (PID:${sudoku_pid} | 端口:${port_sudoku})"
else
sudoku_status="启动失败: $(cat /opt/allinone_quick/sudoku.log 2>/dev/null | tr '\n' ' ')"
fi
fi
local sb_status="运行正常 (PID:${sb_pid})"
if ! kill -0 "$sb_pid" 2>/dev/null; then
sb_status="异常: $(cat /opt/allinone_quick/singbox.log 2>/dev/null | tr '\n' ' ')"
fi
local naive_status="已启用 (端口:${port_naive})"
if [ $naive_supported -eq 0 ]; then
naive_status="当前 Sing-box 内核不支持 naive 入站，已自动跳过"
fi
ips=$(get_cloudflared_edge_version "$server_ip" "$server_ipv6")
local argo_domain=""
local tunnel_ok=0
if [ "$tunnel_mode" == "2" ]; then
show_progress 68 "正在解析 Argo Token 并生成 cloudflared 配置 (绑定域名: ${custom_argo_domain})..."
local token_norm=""
token_norm=$(echo -n "$argo_token" | tr -d '\r\n ' | sed -e 's/-/+/g' -e 's/_/\//g')
case $(( ${#token_norm} % 4 )) in
2) token_norm="${token_norm}==" ;;
3) token_norm="${token_norm}=" ;;
esac
local token_payload=""
token_payload=$(echo -n "$token_norm" | b64_decode)
local tunnel_uuid=""
local tunnel_secret=""
local tunnel_account=""
local secret_b64json=""
if [ -n "$token_payload" ]; then
tunnel_account=$(echo "$token_payload" | grep -oE '"a"[[:space:]]*:[[:space:]]*"[^"]*"' | cut -d'"' -f4)
tunnel_uuid=$(echo "$token_payload" | grep -oE '"t"[[:space:]]*:[[:space:]]*"[^"]*"' | cut -d'"' -f4)
tunnel_secret=$(echo "$token_payload" | grep -oE '"s"[[:space:]]*:[[:space:]]*"[^"]*"' | cut -d'"' -f4)
fi
local cred_source=""
if [ -z "$tunnel_uuid" ] && [ -f "$argo_token" ]; then
tunnel_uuid=$(grep -oE '"TunnelID"[[:space:]]*:[[:space:]]*"[^"]+"' "$argo_token" | cut -d'"' -f4)
secret_b64json="$argo_token"
fi
if [ -n "$tunnel_uuid" ] && [ -n "$tunnel_secret" ]; then
local secret_decoded=""
local s_norm=""
s_norm=$(echo -n "$tunnel_secret" | sed -e 's/-/+/g' -e 's/_/\//g')
case $(( ${#s_norm} % 4 )) in
2) s_norm="${s_norm}==" ;;
3) s_norm="${s_norm}=" ;;
esac
secret_decoded=$(echo -n "$s_norm" | b64_decode)
if echo "$secret_decoded" | grep -q '"TunnelSecret"'; then
secret_b64json="$secret_decoded"
fi
fi
if [ -n "$tunnel_uuid" ] && { [ -n "$secret_b64json" ] || [ -n "$tunnel_secret" ]; }; then
local cf_dir="/etc/cloudflared"
mkdir -p "${cf_dir}/credentials" >/dev/null 2>&1
local cred_file="${cf_dir}/credentials/${tunnel_uuid}.json"
if [ -n "$secret_b64json" ]; then
printf '%s' "$secret_b64json" > "$cred_file"
else
echo '{"AccountTag":"'"${tunnel_account}"'","TunnelSecret":"'"${tunnel_secret}"'","TunnelID":"'"${tunnel_uuid}"'"}' > "$cred_file"
fi
chmod 600 "$cred_file"
cat > "${cf_dir}/config.yml" <<EOF
tunnel: ${tunnel_uuid}
credentials-file: ${cred_file}
no-autoupdate: true
ingress:
  - hostname: ${custom_argo_domain}
    service: http://localhost:${port_argo_entry}
  - service: http_status:404
EOF
show_progress 70 "正在安装 cloudflared 系统服务..."
argo_domain="$custom_argo_domain"
local cf_log="/opt/allinone_quick/cloudflared.log"
: > "$cf_log"
local has_systemd=0
if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
has_systemd=1
fi
if [ $has_systemd -eq 1 ]; then
mkdir -p /etc/systemd/system >/dev/null 2>&1
/opt/allinone_quick/cloudflared-linux service uninstall >/dev/null 2>&1 || true
cat > /etc/systemd/system/cloudflared.service <<EOF
[Unit]
Description=Cloudflare Tunnel
After=network-online.target
Wants=network-online.target

[Service]
TimeoutStartSec=0
Type=simple
ExecStart=/opt/allinone_quick/cloudflared-linux --edge-ip-version ${ips} --config ${cf_dir}/config.yml tunnel run
Restart=always
RestartSec=5s
User=root

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload >/dev/null 2>&1
systemctl enable cloudflared >/dev/null 2>&1
systemctl restart cloudflared >/dev/null 2>&1
else
if command -v pkill >/dev/null 2>&1; then
pkill -9 -f "cloudflared-linux.*tunnel run" >/dev/null 2>&1 || true
fi
nohup /opt/allinone_quick/cloudflared-linux --edge-ip-version "$ips" --config "${cf_dir}/config.yml" tunnel run > "$cf_log" 2>&1 &
echo $! > /opt/allinone_quick/cf_main.pid
fi
local cf_since=""
cf_since=$(date '+%Y-%m-%d %H:%M:%S')
local cf_wait=0
while [ $cf_wait -lt 25 ]; do
cf_wait=$((cf_wait+1))
show_progress $((70 + cf_wait)) "等待 cloudflared 隧道连接边缘 [${cf_wait}s]..."
if [ $has_systemd -eq 1 ]; then
if journalctl -u cloudflared --since "$cf_since" --no-pager -o cat 2>/dev/null | grep -qiE "Registered tunnel connection|Connection.*registered"; then
tunnel_ok=1
break
fi
else
if grep -qiE "Registered tunnel connection|Connection.*registered" "$cf_log" 2>/dev/null; then
tunnel_ok=1
break
fi
fi
if [ $cf_wait -eq 15 ] && [ $tunnel_ok -eq 0 ]; then
if [ $has_systemd -eq 1 ]; then
systemctl is-active --quiet cloudflared 2>/dev/null || systemctl start cloudflared >/dev/null 2>&1
else
if ! kill -0 "$(cat /opt/allinone_quick/cf_main.pid 2>/dev/null)" 2>/dev/null; then
nohup /opt/allinone_quick/cloudflared-linux --edge-ip-version "$ips" --config "${cf_dir}/config.yml" tunnel run > "$cf_log" 2>&1 &
echo $! > /opt/allinone_quick/cf_main.pid
fi
fi
fi
sleep 1
done
if [ $tunnel_ok -eq 1 ]; then
show_progress 92 "固定 Argo 隧道已连接: ${argo_domain}"
else
echo -e "\n${RED}固定 Argo 隧道未能确认连接。${NC}"
echo -e "${YELLOW}--- systemd 可用性 ---${NC}"
echo "has_systemd=${has_systemd}  (command systemctl: $(command -v systemctl 2>/dev/null || echo 无); /run/systemd/system 存在: $([ -d /run/systemd/system ] && echo 是 || echo 否))"
if [ $has_systemd -eq 1 ]; then
echo -e "${YELLOW}--- cloudflared 最近日志 (journalctl -u cloudflared -n 30) ---${NC}"
journalctl -u cloudflared -n 30 --no-pager -o cat 2>/dev/null
echo -e "${YELLOW}--- 服务状态 (systemctl status cloudflared) ---${NC}"
systemctl status cloudflared --no-pager 2>/dev/null | head -n 20
else
echo -e "${YELLOW}--- cloudflared 日志 ($cf_log) ---${NC}"
tail -n 30 "$cf_log" 2>/dev/null
fi
echo -e "${YELLOW}--- /etc/cloudflared/config.yml ---${NC}"
cat "${cf_dir}/config.yml" 2>/dev/null
echo -e "${YELLOW}--- 凭据文件 ---${NC}"
ls -l "${cf_dir}/credentials/" 2>/dev/null
echo -e "${YELLOW}请把以上信息发回排查。隧道不通时 443 节点不可用，但直连协议不受影响。${NC}"
fi
else
echo -e "\n${RED}Token 解析失败：请粘贴完整的 eyJh... Token（或 tunnel 的 JSON 凭据文件路径）。${NC}"
echo -e "${YELLOW}固定隧道已跳过，本次仅生成直连协议节点。${NC}"
fi
else
show_progress 70 "正在申请 Argo 隧道 (VLESS /${urlpath_vless} + Trojan /${urlpath_trojan})..."
/opt/allinone_quick/cloudflared-linux tunnel --url "http://127.0.0.1:${port_argo_entry}" --no-autoupdate --edge-ip-version "$ips" --protocol http2 > /opt/allinone_quick/argo_main.log 2>&1 &
echo $! > /opt/allinone_quick/cf_main.pid
local wait_sec=0
while true; do
wait_sec=$((wait_sec+1))
argo_domain=$(grep -oE "https://[a-zA-Z0-9.-]+\.trycloudflare\.com" /opt/allinone_quick/argo_main.log 2>/dev/null | head -n 1 | awk -F// '{print $2}')
if [ -n "$argo_domain" ]; then
rm -f /opt/allinone_quick/argo_main.log
show_progress 92 "Argo 单域名双路径隧道分配成功: ${argo_domain}"
break
fi
local dynamic_pct=$((70 + wait_sec))
if [ $dynamic_pct -gt 91 ]; then
dynamic_pct=91
fi
show_progress $dynamic_pct "等待 Argo 分配双协议共用域名 [${wait_sec}s]..."
if [ $wait_sec -ge 25 ]; then
wait_sec=0
safe_kill_pidfile "/opt/allinone_quick/cf_main.pid"
rm -f /opt/allinone_quick/argo_main.log
show_progress 75 "Argo 获取超时，正在自动切换 QUIC 重连建立隧道..."
/opt/allinone_quick/cloudflared-linux tunnel --url "http://127.0.0.1:${port_argo_entry}" --no-autoupdate --edge-ip-version "$ips" --protocol quic > /opt/allinone_quick/argo_main.log 2>&1 &
echo $! > /opt/allinone_quick/cf_main.pid
sleep 2
else
sleep 1
fi
done
fi
echo ""
echo ""
ui_rule "$CYAN" 64
local node_tag=""
local node_tag_source=""
if [ -n "$custom_tag" ]; then
node_tag=$(echo "$custom_tag" | sed -e 's/ /%20/g' -e 's/,/%2C/g')
node_tag_source="手动输入"
else
node_tag=$(get_default_node_tag)
node_tag_source="本机主机名"
fi
if ! ensure_aio_shortcut; then
echo -e "${YELLOW}提示：未能自动创建快速启动命令 aio（不影响代理服务），可稍后执行菜单 13 更新脚本重试。${NC}"
fi
render_nodes_and_outputs
setup_boot_autostart || true
show_progress 100 "全部协议部署完成！"
echo ""
sleep 0.6
show_nodes_info
}
function restart_all_services() {
local quiet="${1:-0}"
if [ "$quiet" != "1" ]; then
clear
ui_rule "$CYAN" 64
ui_title "重启全部代理服务"
ui_rule "$CYAN" 64
fi
if [ ! -f /opt/allinone_quick/restart.env ]; then
echo -e "${RED}未找到 /opt/allinone_quick/restart.env，请先执行一次「1. 安装/重装」。${NC}"
if [ "$quiet" != "1" ]; then
pause_any_key
fi
return 1
fi
local VPS_MODE NAT_SUB_PORT
local TUNNEL_MODE CUSTOM_ARGO_DOMAIN ARGO_DOMAIN IP_CHOICE IPS SERVER_IPV6
local PORT_ARGO_ENTRY PORT_ARGO_VL PORT_ARGO_TR PORT_REALITY PORT_ANYTLS PORT_HY2 PORT_TUIC
local PORT_SNELL PORT_SS_V6 PORT_REL_GRPC PORT_NAIVE PORT_JUICITY PORT_BROOK PORT_MIERU PORT_SUDOKU
local SUB_PORT SUB_TOKEN PASSWORD_ALL UUID MIERU_USER
local NAIVE_SUPPORTED SNELL_INSTALLED JUICITY_OK BROOK_OK MIERU_OK SUDOKU_OK
local DISABLED_PROTOCOLS
DISABLED_PROTOCOLS=""
SERVER_IPV6=""
while IFS='=' read -r k v; do
v="${v%$'\r'}"
case "$k" in
VPS_MODE) VPS_MODE="$v" ;;
NAT_SUB_PORT) NAT_SUB_PORT="$v" ;;
TUNNEL_MODE) TUNNEL_MODE="$v" ;;
CUSTOM_ARGO_DOMAIN) CUSTOM_ARGO_DOMAIN="$v" ;;
ARGO_DOMAIN) ARGO_DOMAIN="$v" ;;
IP_CHOICE) IP_CHOICE="$v" ;;
IPS) IPS="$v" ;;
PORT_ARGO_ENTRY) PORT_ARGO_ENTRY="$v" ;;
PORT_ARGO_VL) PORT_ARGO_VL="$v" ;;
PORT_ARGO_TR) PORT_ARGO_TR="$v" ;;
PORT_REALITY) PORT_REALITY="$v" ;;
PORT_ANYTLS) PORT_ANYTLS="$v" ;;
PORT_HY2) PORT_HY2="$v" ;;
PORT_TUIC) PORT_TUIC="$v" ;;
PORT_SNELL) PORT_SNELL="$v" ;;
PORT_SS_V6) PORT_SS_V6="$v" ;;
PORT_REL_GRPC) PORT_REL_GRPC="$v" ;;
PORT_NAIVE) PORT_NAIVE="$v" ;;
PORT_JUICITY) PORT_JUICITY="$v" ;;
PORT_BROOK) PORT_BROOK="$v" ;;
PORT_MIERU) PORT_MIERU="$v" ;;
PORT_SUDOKU) PORT_SUDOKU="$v" ;;
SUB_PORT) SUB_PORT="$v" ;;
SUB_TOKEN) SUB_TOKEN="$v" ;;
PASSWORD_ALL) PASSWORD_ALL="$v" ;;
UUID) UUID="$v" ;;
MIERU_USER) MIERU_USER="$v" ;;
NAIVE_SUPPORTED) NAIVE_SUPPORTED="$v" ;;
SNELL_INSTALLED) SNELL_INSTALLED="$v" ;;
SERVER_IPV6) SERVER_IPV6="$v" ;;
JUICITY_OK) JUICITY_OK="$v" ;;
BROOK_OK) BROOK_OK="$v" ;;
MIERU_OK) MIERU_OK="$v" ;;
SUDOKU_OK) SUDOKU_OK="$v" ;;
DISABLED_PROTOCOLS) DISABLED_PROTOCOLS="$v" ;;
esac
done < /opt/allinone_quick/restart.env
IPS="${IPS:-4}"
local auto_ips=""
auto_ips=$(get_cloudflared_edge_version "" "")
if [ "$auto_ips" == "6" ] && [ "$IPS" != "6" ]; then
IPS="6"
if [ -f /opt/allinone_quick/restart.env ]; then
if grep -q '^IPS=' /opt/allinone_quick/restart.env 2>/dev/null; then
sed -i 's/^IPS=.*/IPS=6/' /opt/allinone_quick/restart.env 2>/dev/null || true
else
printf '\nIPS=6\n' >> /opt/allinone_quick/restart.env 2>/dev/null || true
fi
fi
fi
ensure_singbox_ipv6_preference "${SERVER_IPV6:-}" "${IP_CHOICE:-}"
local sb_enabled=0
local _p
for _p in argo_vless argo_trojan reality reality_grpc anytls naive hy2 tuic ss; do
if ! is_protocol_disabled "$_p"; then
sb_enabled=1
break
fi
done
local argo_enabled=1
if is_protocol_disabled argo_vless && is_protocol_disabled argo_trojan; then
argo_enabled=0
fi
show_progress 20 "正在停止旧的代理进程..."
stop_all_services 1
local dir="/opt/allinone_quick"
local failed=0
local started=0
if [ $sb_enabled -eq 1 ] && [ -x "$dir/sing-box" ] && [ -f "$dir/singbox.json" ]; then
show_progress 35 "正在重启 Sing-box 主力进程..."
nohup "$dir/sing-box" run -c "$dir/singbox.json" >"$dir/singbox.log" 2>&1 &
local sb_pid=$!
echo $sb_pid > "$dir/singbox.pid"
sleep 0.4
if kill -0 "$sb_pid" 2>/dev/null; then
started=$((started+1))
else
failed=$((failed+1))
echo -e "${RED}Sing-box 启动失败: $(tail -n 3 "$dir/singbox.log" 2>/dev/null | tr '\n' ' ')${NC}"
fi
fi
if [ $argo_enabled -eq 1 ] && [ -x "$(command -v python3)" ] && [ -f "$dir/argo_router.py" ]; then
show_progress 45 "正在重启 Argo 路径分流器..."
nohup python3 "$dir/argo_router.py" >/dev/null 2>&1 &
echo $! > "$dir/argo_router.pid"
sleep 0.3
started=$((started+1))
fi
if [ $argo_enabled -eq 1 ] && [ -x "$dir/cloudflared-linux" ]; then
show_progress 55 "正在重启 Cloudflare Argo 隧道..."
if [ "$TUNNEL_MODE" == "2" ]; then
local has_systemd=0
if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
has_systemd=1
fi
if [ $has_systemd -eq 1 ] && [ -f /etc/systemd/system/cloudflared.service ]; then
if grep -qE -e '--edge-ip-version [46]' /etc/systemd/system/cloudflared.service 2>/dev/null && ! grep -qE -e "--edge-ip-version ${IPS}([^0-9]|$)" /etc/systemd/system/cloudflared.service 2>/dev/null; then
sed -i -E "s/--edge-ip-version [46]/--edge-ip-version ${IPS}/g" /etc/systemd/system/cloudflared.service 2>/dev/null || true
fi
systemctl daemon-reload >/dev/null 2>&1
systemctl restart cloudflared >/dev/null 2>&1
elif [ -f /etc/cloudflared/config.yml ]; then
local cf_log="$dir/cloudflared.log"
: > "$cf_log"
nohup "$dir/cloudflared-linux" --edge-ip-version "$IPS" --config /etc/cloudflared/config.yml tunnel run > "$cf_log" 2>&1 &
echo $! > "$dir/cf_main.pid"
else
failed=$((failed+1))
echo -e "${RED}固定隧道缺少 /etc/cloudflared/config.yml，无法重启。${NC}"
fi
else
/opt/allinone_quick/cloudflared-linux tunnel --url "http://127.0.0.1:${PORT_ARGO_ENTRY}" --no-autoupdate --edge-ip-version "$IPS" --protocol http2 > /opt/allinone_quick/argo_main.log 2>&1 &
echo $! > /opt/allinone_quick/cf_main.pid
sleep 2
fi
started=$((started+1))
fi
if ! is_protocol_disabled snell && [ -x "$dir/snell-server" ] && [ -f "$dir/snell.conf" ]; then
show_progress 65 "正在重启 Snell 双栈进程..."
nohup "$dir/snell-server" -c "$dir/snell.conf" >"$dir/snell.log" 2>&1 &
local snell_pid=$!
echo $snell_pid > "$dir/snell.pid"
sleep 0.4
if ! kill -0 "$snell_pid" 2>/dev/null; then
sed -i "s|::0|0.0.0.0|g" "$dir/snell.conf" 2>/dev/null
nohup "$dir/snell-server" -c "$dir/snell.conf" >"$dir/snell.log" 2>&1 &
snell_pid=$!
echo $snell_pid > "$dir/snell.pid"
sleep 0.4
fi
if kill -0 "$snell_pid" 2>/dev/null; then
started=$((started+1))
else
failed=$((failed+1))
echo -e "${RED}Snell 启动失败: $(tail -n 3 "$dir/snell.log" 2>/dev/null | tr '\n' ' ')${NC}"
fi
fi
if ! is_protocol_disabled juicity && [ -x "$dir/juicity-server" ] && [ -f "$dir/juicity.json" ]; then
show_progress 72 "正在重启 Juicity 进程..."
nohup "$dir/juicity-server" run -c "$dir/juicity.json" >"$dir/juicity.log" 2>&1 &
local juicity_pid=$!
echo $juicity_pid > "$dir/juicity.pid"
sleep 0.4
if kill -0 "$juicity_pid" 2>/dev/null; then
started=$((started+1))
else
failed=$((failed+1))
echo -e "${RED}Juicity 启动失败: $(tail -n 3 "$dir/juicity.log" 2>/dev/null | tr '\n' ' ')${NC}"
fi
fi
if ! is_protocol_disabled brook && [ -x "$dir/brook" ] && [ -n "$PORT_BROOK" ] && [ -n "$PASSWORD_ALL" ]; then
show_progress 78 "正在重启 Brook 进程..."
nohup "$dir/brook" server -l ":${PORT_BROOK}" -p "${PASSWORD_ALL}" >"$dir/brook.log" 2>&1 &
local brook_pid=$!
echo $brook_pid > "$dir/brook.pid"
sleep 0.4
if kill -0 "$brook_pid" 2>/dev/null; then
started=$((started+1))
else
failed=$((failed+1))
echo -e "${RED}Brook 启动失败: $(tail -n 3 "$dir/brook.log" 2>/dev/null | tr '\n' ' ')${NC}"
fi
fi
local mita_bin=""
if [ -x "$dir/mita" ]; then
mita_bin="$dir/mita"
elif command -v mita >/dev/null 2>&1; then
mita_bin=$(command -v mita)
fi
local mita_unit=0
local mita_use_systemd=0
if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ] && systemctl list-unit-files 2>/dev/null | grep -q '^mita\.service'; then
mita_unit=1
fi
if [ $mita_unit -eq 1 ] && [ -n "$mita_bin" ] && [ "$mita_bin" != "$dir/mita" ]; then
mita_use_systemd=1
fi
if ! is_protocol_disabled mieru && [ -n "$mita_bin" ] && [ -f "$dir/mieru.json" ]; then
show_progress 84 "正在重启 Mieru (mita) 进程..."
if [ $mita_use_systemd -eq 1 ]; then
systemctl daemon-reload >/dev/null 2>&1 || true
systemctl restart mita >/dev/null 2>&1 || true
else
if [ $mita_unit -eq 1 ]; then
systemctl disable mita >/dev/null 2>&1 || true
fi
mkdir -p /var/run/mita /etc/mita /var/cache/mita
nohup "$mita_bin" run >"$dir/mita.log" 2>&1 &
echo $! > "$dir/mita.pid"
fi
local m_wait=0
while [ ! -S /var/run/mita/mita.sock ] && [ $m_wait -lt 10 ]; do
sleep 0.5
m_wait=$((m_wait+1))
done
if [ -S /var/run/mita/mita.sock ]; then
"$mita_bin" stop >/dev/null 2>&1 || true
"$mita_bin" replace config "$dir/mieru.json" >"$dir/mita_apply.log" 2>&1 || "$mita_bin" apply config "$dir/mieru.json" >"$dir/mita_apply.log" 2>&1
"$mita_bin" start >"$dir/mita_start.log" 2>&1
sleep 0.8
if ss -tlpn 2>/dev/null | grep -q ":${PORT_MIERU}"; then
started=$((started+1))
else
failed=$((failed+1))
echo -e "${RED}Mieru 端口未监听: $(tail -n 3 "$dir/mita_start.log" "$dir/mita_apply.log" 2>/dev/null | tr '\n' ' ')${NC}"
fi
else
failed=$((failed+1))
echo -e "${RED}Mieru 守护进程未就绪: $(tail -n 3 "$dir/mita.log" 2>/dev/null | tr '\n' ' ')${NC}"
fi
fi
if ! is_protocol_disabled sudoku && [ -x "$dir/sudoku" ] && [ -f "$dir/sudoku.json" ]; then
show_progress 90 "正在重启 Sudoku 进程..."
nohup "$dir/sudoku" -c "$dir/sudoku.json" >"$dir/sudoku.log" 2>&1 &
local sudoku_pid=$!
echo $sudoku_pid > "$dir/sudoku.pid"
sleep 0.4
if kill -0 "$sudoku_pid" 2>/dev/null; then
started=$((started+1))
else
failed=$((failed+1))
echo -e "${RED}Sudoku 启动失败: $(tail -n 3 "$dir/sudoku.log" 2>/dev/null | tr '\n' ' ')${NC}"
fi
fi
if [ -n "$SUB_PORT" ] && [ -d /var/www/allinone_sub ]; then
show_progress 95 "正在重启订阅 HTTP 服务..."
start_sub_server "/var/www/allinone_sub" "$SUB_PORT"
started=$((started+1))
fi
show_progress 100 "重启完成！已启动 ${started} 个服务，失败 ${failed} 个。"
echo ""
if ! setup_boot_autostart; then
echo -e "${RED}提示: 开机自启配置失败，重启后代理服务可能不会自动启动。${NC}"
fi
echo -e "${GREEN}服务已按 restart.env 记录重新拉起。${NC}"
if [ "$TUNNEL_MODE" == "1" ]; then
echo -e "${YELLOW}提示: 临时隧道(Quick Tunnel)重启后会分配新的 trycloudflare 域名，节点文件中的旧域名不会自动刷新；如 Argo 节点不通请重新执行「1. 安装/重装」。${NC}"
fi
if [ $failed -gt 0 ]; then
echo -e "${RED}有 ${failed} 个服务启动失败，可用「2. 查看节点及订阅」或「9. 查看运行日志」排查。${NC}"
fi
if [ "$quiet" != "1" ]; then
echo -e "查看节点及订阅请输入 2。"
pause_any_key
fi
}
function get_remote_script_version() {
local cache_file="/tmp/allinone_remote_version.cache"
local now="" ts="" cached=""
now=$(date +%s 2>/dev/null || true)
if [ -f "$cache_file" ] && [ -n "$now" ]; then
read -r ts cached < "$cache_file" 2>/dev/null || true
if [[ "$ts" =~ ^[0-9]+$ ]]; then
if [[ "$cached" =~ ^[0-9]{12}$ ]] && [ $((now - ts)) -ge 0 ] && [ $((now - ts)) -lt 300 ]; then
echo "$cached"
return 0
fi
if [ "$cached" == "0" ] && [ $((now - ts)) -ge 0 ] && [ $((now - ts)) -lt 120 ]; then
return 1
fi
fi
fi
local tmpf=""
tmpf=$(mktemp 2>/dev/null) || tmpf="/tmp/allinone_remote_ver.$$"
local ver=""
if command -v curl >/dev/null 2>&1; then
if curl -fsSL --connect-timeout 1 --max-time 2 -o "$tmpf" "$SCRIPT_UPDATE_URL" 2>/dev/null; then
ver=$(sed -nE 's/^SCRIPT_VERSION="([0-9]{12})"$/\1/p' "$tmpf" 2>/dev/null | head -n 1)
fi
if [ -z "$ver" ]; then
local prefix tries=0
for prefix in "${GITHUB_PROXY_PREFIXES[@]}"; do
tries=$((tries+1))
if [ "$tries" -gt 3 ]; then
break
fi
if curl -fsSL --connect-timeout 1 --max-time 2 -o "$tmpf" "${prefix}${SCRIPT_UPDATE_URL}" 2>/dev/null; then
ver=$(sed -nE 's/^SCRIPT_VERSION="([0-9]{12})"$/\1/p' "$tmpf" 2>/dev/null | head -n 1)
[ -n "$ver" ] && break
fi
done
fi
fi
rm -f "$tmpf" 2>/dev/null
if [ -n "$now" ] && [ -d /tmp ]; then
if [ -n "$ver" ]; then
printf '%s %s\n' "$now" "$ver" > "$cache_file" 2>/dev/null || true
else
printf '%s 0\n' "$now" > "$cache_file" 2>/dev/null || true
fi
fi
if [ -n "$ver" ]; then
echo "$ver"
return 0
fi
return 1
}
function main_menu() {
local auto_mode="" auto_text="" auto_clr="$YELLOW"
local installed_text="" installed_clr="$YELLOW"
local remote_script_version="" has_script_update=0
remote_script_version=$(get_remote_script_version 2>/dev/null || true)
if [[ "$remote_script_version" =~ ^[0-9]{12}$ ]] && (( 10#$remote_script_version > 10#$SCRIPT_VERSION )); then
has_script_update=1
fi
while true; do
clear
auto_mode=""
auto_text="未配置"
auto_clr="$YELLOW"
if [ -f "/opt/allinone_quick/autostart.mode" ]; then
auto_mode=$(tr -d ' \r\n' < "/opt/allinone_quick/autostart.mode" 2>/dev/null)
case "$auto_mode" in
systemd) auto_text="systemd 已启用"; auto_clr="$GREEN" ;;
openrc) auto_text="OpenRC 已启用"; auto_clr="$GREEN" ;;
cron) auto_text="cron 已启用"; auto_clr="$GREEN" ;;
rc-local) auto_text="rc.local 已启用"; auto_clr="$GREEN" ;;
*) auto_text="未配置"; auto_clr="$YELLOW" ;;
esac
fi
installed_text="未安装"
installed_clr="$YELLOW"
if [ -f "/opt/allinone_quick/restart.env" ]; then
installed_text="已安装"
installed_clr="$GREEN"
fi
echo ""
ui_rule "$CYAN" 64 "╭" "╮"
echo -e "  ${CYAN}│${NC}                    ${CYAN}${BOLD}代理全协议部署管理脚本${NC}                    ${CYAN}│${NC}"
ui_rule "$CYAN" 64 "╰" "╯"
echo -e "   ${DIM}当前版本${NC} ${YELLOW}${SCRIPT_VERSION}${NC}    ${DIM}状态${NC} ${installed_clr}● ${installed_text}${NC}    ${DIM}开机自启${NC} ${auto_clr}● ${auto_text}${NC}"
echo ""
ui_rule "$CYAN" 64
ui_section "部署与连接"
ui_item "1" "安装/重装" "初始化或重装全部协议组件"
ui_item "2" "查看节点及订阅" "查看节点链接、订阅地址与状态"
ui_item "3" "重启全部代理服务" "按当前配置重新拉起全部服务"
echo ""
ui_section "端口与配置"
ui_item "4" "更换全部代理端口" "重新分配直连端口段"
ui_item "5" "修改单个协议端口" "单独调整指定协议端口"
ui_item "6" "更换UUID/密码/订阅路径端口" "轮换凭据、路径与订阅设置"
ui_item "7" "更新内核" "更新各协议服务端程序"
ui_item "8" "协议管理(删除/恢复某个协议)" "按需停用或恢复单个协议"
ui_item "9" "修改节点前缀" "自定义或使用本机主机名作为节点前缀"
ui_item "10" "自定义优选域名及IP" "添加/修改/删除优选域名与优选IP"
echo ""
ui_section "运维与更新"
ui_item "11" "查看运行日志" "日志、进程、端口与自启状态"
ui_item "12" "BBR加速(开启/关闭/查看)" "TCP 拥塞控制与内核调优"
if [ "$has_script_update" -eq 1 ]; then
echo -e "   ${CYAN}${BOLD}13${NC}  ${GREEN}更新脚本${NC}  ${RED}·${NC} ${GREEN}可更新版本${remote_script_version}${NC}"
else
ui_item "13" "更新脚本" "从 GitHub 同步最新版本"
fi
ui_item "14" "完全卸载" "停止并清理全部组件与自启"
echo ""
ui_rule "$CYAN" 64
ui_item "0" "退出脚本" "保持后台服务继续运行" "$YELLOW"
ui_rule "$CYAN" 64
echo ""
echo -ne "  ${CYAN}${BOLD}➜${NC} 请输入选项 [0-14]: "
read -r menu_choice || { echo ""; exit 0; }
case "$menu_choice" in
1) quicktunnel_all_in_one ;;
2) show_nodes_info ;;
3) restart_all_services ;;
4) feature_change_all_ports ;;
5) feature_change_single_port ;;
6) feature_rotate_credentials ;;
7) feature_update_kernels ;;
8) feature_protocol_management ;;
9) feature_change_node_tag ;;
10) feature_custom_opt_targets ;;
11) feature_view_logs ;;
12) feature_bbr_menu ;;
13) feature_update_script ;;
14)
uninstall_all
pause_any_key
;;
0) exit 0 ;;
*) echo -e "${RED}无效选项，请重新输入！${NC}"; sleep 1 ;;
esac
done
}
if [ "$ACTION" == "uninstall" ]; then
uninstall_all
elif [ "$ACTION" == "nodes" ]; then
show_nodes_info
else
main_menu
fi
