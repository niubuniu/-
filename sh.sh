#!/bin/sh
# shellcheck shell=bash
# onekey suoha - Full Protocol Edition (合并版)
# (14协议全栈 + 全链路0-RTT + ECH + 1080P/4K内核调优 + 官方Sing-box主力 + 单Argo双路径
#  + Reality[Vision/gRPC] + AnyTLS + HY2 + TUIC + Naive + Snell双栈 + SS-IPv6
#  + Juicity + Brook + Mieru + Sudoku + 独立IP/NAT 双模式)
# 合并说明:
#   交互层沿用 sh.sh: 主菜单 / 卸载 / 节点查看 / 隧道模式 / 监听端口 / IP 选择 / 节点前缀
#   部署层移植 suoha.sh: 固定端口段 + 随机订阅路径 + 5优选域名 + 端口持久化 + 更严格的进程清理与 IP 探测
#                      + NAT VPS 模式 (仅 Argo + IPv6 节点, 自定义订阅端口)
# 兼容性: Debian / Ubuntu / Alpine Linux (bash 缺失时自动安装)

export PATH=$PATH:/usr/local/bin:/usr/bin:/bin:/usr/local/sbin:/usr/sbin:/sbin

ACTION="${1:-}"

# 服务器类型: 1=独立IP VPS (自动分配直连端口) / 2=NAT VPS (无公网入站, 仅 Argo + IPv6 节点)
VPS_MODE="1"
NAT_SUB_PORT=""

# 版本标记，便于确认服务器上运行的是最新合并版
# 格式: YYYYMMDD + 4 位当日序号 (如 202612160001)，后续依次递增 202612160002 / 0003 ...
SCRIPT_VERSION="202612280004"

# ---- 兼容层: 确保在 bash 下运行 (Alpine 默认只有 busybox sh) ----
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

# 必须 root 运行：脚本会写入 /opt、/etc、/var/www 并管理系统服务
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

# 按任意键返回（回车、空格、字母均可；非交互环境遇到 EOF 立即返回，不会卡住）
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

# 服务器类型选择: 独立IP VPS 自动开端口; NAT VPS 无法开放入站端口，只保留 Argo + IPv6 节点
function select_vps_mode() {
    clear
    echo -e "${CYAN}==================================================================${NC}"
    echo -e "${GREEN}   一键全协议梭哈部署 - 请选择服务器类型${NC}"
    echo -e "${CYAN}==================================================================${NC}"
    echo -e "  1. ${GREEN}独立IP VPS${NC} (有公网入站端口，自动分配直连端口段)"
    echo -e "  2. ${GREEN}NAT VPS${NC}    (无公网入站端口，仅保留 Argo + IPv6 节点，手动填写可用端口用于订阅)"
    echo -e "${CYAN}==================================================================${NC}"
    read -p "请输入选项 [1-2，默认 1]: " mode_choice || { echo ""; return; }
    mode_choice=${mode_choice:-1}

    if [ "$mode_choice" == "2" ]; then
        VPS_MODE="2"
        local default_nat_port=""
        if [ -f "/etc/suoha_sub_port" ]; then
            default_nat_port=$(tr -d '\n\r ' < /etc/suoha_sub_port)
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
# 精简发行版 (如 Alpine) 上部分 GNU 工具来自单独包，需要额外装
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

# 针对 1080P / 4K 高码率视频流媒体与 0-RTT TCP Fast Open 进行内核级网络优化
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
        cat > /etc/sysctl.d/99-suoha-4k.conf <<EOF
# === OneKey Suoha 1080P / 4K Video Streaming & 0-RTT Optimization ===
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
        sysctl -p /etc/sysctl.d/99-suoha-4k.conf >/dev/null 2>&1 || sysctl --system >/dev/null 2>&1
    fi
}

install_deps() {
    local deps=("unzip" "curl" "python3" "openssl" "tar" "jq" "bash")
    # GNU 版 coreutils/base64 在 Alpine 上默认是 busybox 版，行为差异大，需要装 coreutils
    if [ "$OS_NAME" == "Alpine" ]; then
        deps+=("coreutils")
    fi
    local need_update=0
    for dep in "${deps[@]}"; do
        if [ -z "$(type -P "$dep")" ]; then
            need_update=1
            break
        fi
    done
    # Alpine 上即使存在 busybox 的 base64 -w 也不支持，所以额外强制刷新 coreutils
    if [ "$OS_NAME" == "Alpine" ]; then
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
        # Alpine: busybox 自带同名命令但功能不全, 显式装 coreutils + openssl + iproute2(ip/ss) + iptables
        if [ "$OS_NAME" == "Alpine" ]; then
            show_progress 11 "正在安装 Alpine 兼容组件: coreutils openssl bash iproute2 iptables..."
            apk add --no-cache coreutils openssl bash iproute2 iptables >/dev/null 2>&1
        fi
    fi
    show_progress 12 "系统基础依赖检查完成"
}

function get_server_ip() {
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

# ---- base64 兼容 helpers: busybox (Alpine) 不支持 -w 0 ----
# 读取 stdin 到临时文件，再按情况选择编码/解码实现 (兼容 busybox / GNU coreutils / LibreSSL)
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

# 持久化直连端口段：21000-24900，与订阅端口段 (25000-34999) 彻底隔离永不冲突
function get_or_create_base_port() {
    local port_file="/etc/suoha_base_port"
    local port=""
    if [ -f "$port_file" ]; then
        port=$(tr -d '\n\r ' < "$port_file")
    fi
    local need_new=0
    if [[ -z "$port" || ! "$port" =~ ^[0-9]+$ || "$port" -lt 21000 || "$port" -gt 24900 ]]; then
        need_new=1
    fi

    # NAT 模式下订阅端口也被 HTTP 订阅服务占用，直连端口段需避开它
    local nat_port=0
    if [ "$VPS_MODE" == "2" ] && [[ "${NAT_SUB_PORT:-}" =~ ^[0-9]{1,6}$ ]]; then
        nat_port=$((10#$NAT_SUB_PORT))
    fi
    local tries=0
    local conflict=0
    while [ $tries -lt 60 ]; do
        if [ $need_new -eq 1 ]; then
            port=$((RANDOM%3900+21000))
        fi
        conflict=0
        if [ $nat_port -ge 1 ] && [ "$nat_port" -ge "$port" ] && [ "$nat_port" -le $((port+11)) ]; then
            conflict=1
        fi
        if [ $conflict -eq 0 ]; then
            break
        fi
        need_new=1
        tries=$((tries+1))
    done
    if [ $need_new -eq 1 ]; then
        echo "$port" > "$port_file"
    fi
    echo "$port"
}

function get_or_create_sub_port() {
    # NAT VPS 模式: 直接使用用户指定的可用端口 (无法自动开放，也不持久化为默认端口段)
    if [ "$VPS_MODE" == "2" ] && [[ "$NAT_SUB_PORT" =~ ^[0-9]+$ ]]; then
        open_firewall_port "$NAT_SUB_PORT"
        echo "$NAT_SUB_PORT"
        return
    fi

    local port_file="/etc/suoha_sub_port"
    local port=""
    if [ -f "$port_file" ]; then
        port=$(cat "$port_file" | tr -d '\n\r ')
    fi
    if [[ -z "$port" || ! "$port" =~ ^[0-9]+$ || "$port" -lt 1024 || "$port" -gt 65535 ]]; then
        port=$((RANDOM%10000+25000))
        echo "$port" > "$port_file"
    fi
    open_firewall_port "$port"
    echo "$port"
}

# 随机订阅访问路径，避免直接暴露订阅目录
function get_or_create_sub_token() {
    local token_file="/etc/suoha_sub_token"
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

# 按命令行关键字精确清理 python3 进程 (Alpine/busybox 无 pkill -f 时的兜底)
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

    safe_kill_pidfile "/opt/suoha_quick/sub_http.pid"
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
        echo $! > /opt/suoha_quick/sub_http.pid
    fi
}

# 使用随机 token 子目录发布订阅，并写入空白 index.html 防止目录遍历暴露路径
function sync_to_static_web() {
    local src_dir="$1"
    local token="$2"
    local static_root="/var/www/suoha_sub"
    local static_dir="${static_root}/${token}"
    rm -rf "$static_root" >/dev/null 2>&1
    mkdir -p "$static_dir" >/dev/null 2>&1
    touch "${static_root}/index.html" "${static_dir}/index.html" 2>/dev/null
    [ -f "${src_dir}/nodes.txt" ] && cp -f "${src_dir}/nodes.txt" "${static_dir}/nodes.txt" 2>/dev/null
    [ -f "${src_dir}/sub.txt" ] && cp -f "${src_dir}/sub.txt" "${static_dir}/sub.txt" 2>/dev/null
    [ -f "${src_dir}/clash.yaml" ] && cp -f "${src_dir}/clash.yaml" "${static_dir}/clash.yaml" 2>/dev/null
    [ -f "${src_dir}/surge.conf" ] && cp -f "${src_dir}/surge.conf" "${static_dir}/surge.conf" 2>/dev/null
}

# 参数: keep_cf=1 时仅停止进程、保留 cloudflared 的配置与 systemd 服务 (供「重启服务」复用)
function stop_all_services() {
    local keep_cf="${1:-0}"

    if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
        systemctl stop mita >/dev/null 2>&1 || true
        systemctl stop cloudflared >/dev/null 2>&1 || true
        if [ "$keep_cf" != "1" ]; then
            systemctl disable cloudflared >/dev/null 2>&1 || true
        fi
    fi
    # 彻底移除旧 cloudflared 服务与配置，避免残留 Token/端口影响下一次安装
    if [ "$keep_cf" != "1" ]; then
        if [ -x /opt/suoha_quick/cloudflared-linux ]; then
            /opt/suoha_quick/cloudflared-linux service uninstall >/dev/null 2>&1 || true
        fi
        rm -f /etc/systemd/system/cloudflared.service /etc/systemd/system/cloudflared-linux.service >/dev/null 2>&1
        rm -f /etc/init.d/cloudflared /etc/init.d/cloudflared-linux >/dev/null 2>&1
        rm -f /usr/local/bin/cloudflared /usr/bin/cloudflared >/dev/null 2>&1
        rm -rf /etc/cloudflared >/dev/null 2>&1
    fi

    safe_kill_pidfile "/opt/suoha_quick/singbox.pid"
    safe_kill_pidfile "/opt/suoha_quick/cf_main.pid"
    safe_kill_pidfile "/opt/suoha_quick/cf_vl.pid"
    safe_kill_pidfile "/opt/suoha_quick/cf_tr.pid"
    safe_kill_pidfile "/opt/suoha_quick/argo_router.pid"
    safe_kill_pidfile "/opt/suoha_quick/snell.pid"
    safe_kill_pidfile "/opt/suoha_quick/snell_v6.pid"
    safe_kill_pidfile "/opt/suoha_quick/juicity.pid"
    safe_kill_pidfile "/opt/suoha_quick/brook.pid"
    safe_kill_pidfile "/opt/suoha_quick/mita.pid"
    safe_kill_pidfile "/opt/suoha_quick/sudoku.pid"
    safe_kill_pidfile "/opt/suoha_quick/sub_http.pid"

    if command -v pkill >/dev/null 2>&1; then
        pkill -9 -f "/opt/suoha_quick/" >/dev/null 2>&1 || true
    fi
    # Alpine/busybox 环境下 pkill -f 可能不可用，按命令行关键字兜底
    safe_kill_python_proc "argo_router.py"
    safe_kill_python_proc "/var/www/suoha_sub"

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
    if [ -f "/etc/suoha_sub_port" ]; then
        local old_port
        old_port=$(tr -d ' \n\r' < /etc/suoha_sub_port)
        if [[ "$old_port" =~ ^[0-9]+$ ]] && command -v fuser >/dev/null 2>&1; then
            fuser -k "${old_port}/tcp" >/dev/null 2>&1
        fi
    fi
    sleep 0.5

    show_progress 90 "正在删除配置文件、内核调优与证书目录..."
    rm -rf /opt/suoha /opt/suoha_quick /etc/suoha_base_port /etc/suoha_sub_port /etc/suoha_sub_token \
        /var/www/suoha_sub /usr/bin/suoha /etc/sysctl.d/99-suoha-4k.conf /etc/mita /var/run/mita /var/cache/mita \
        /etc/cloudflared
    rm -f /etc/systemd/system/cloudflared.service /etc/systemd/system/cloudflared-linux.service /usr/local/bin/cloudflared
    if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
        systemctl daemon-reload >/dev/null 2>&1
    fi
    sysctl --system >/dev/null 2>&1
    show_progress 100 "卸载清理完成！"
    echo -e "\n所有梭哈全协议服务、内核网络调优及订阅文件已彻底清理完成。"
}

function show_nodes_info() {
    clear
    if [ -f "/opt/suoha_quick/v2ray.txt" ]; then
        cat /opt/suoha_quick/v2ray.txt
    else
        echo -e "${RED}未找到节点配置文件，请先执行安装！${NC}"
    fi
    echo -e "\n${CYAN}==================================================================${NC}"
    pause_any_key
}

# ==================== 共享辅助 / 管理功能函数 ====================
# ==================== 协议管理 / 状态辅助函数 ====================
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

# 从 restart.env 回读已部署状态到全局变量 (供端口修改 / 凭证轮换 / 协议管理使用)
function load_installed_state() {
    local envf="/opt/suoha_quick/restart.env"
    local dir="/opt/suoha_quick"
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

    # NAT 模式下有效订阅端口以 NAT_SUB_PORT 为准，兼容旧版 env 字段不一致/缺失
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

    # 兼容旧版 restart.env：回读缺失字段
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
    [ -z "$node_tag" ] && node_tag="Suoha_Node"
    [ -z "$node_tag_source" ] && node_tag_source="自动获取机房归属"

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
    if [ -z "$ips" ]; then
        if [ -z "$server_ip" ] && [ -n "$server_ipv6" ]; then ips="6"; else ips="4"; fi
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

# 刷新各进程运行状态字符串 (用于重新生成 v2ray.txt)
function collect_runtime_status() {
    local dir="/opt/suoha_quick"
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

# ==================== 配置生成 (安装与修改操作共用) ====================
function render_singbox_config() {
    cat > /opt/suoha_quick/singbox.json <<EOF
{
  "log": {
    "level": "error",
    "timestamp": true
  },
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
        "certificate_path": "/opt/suoha_quick/cert/bing.crt",
        "key_path": "/opt/suoha_quick/cert/bing.key"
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
        "certificate_path": "/opt/suoha_quick/cert/bing.crt",
        "key_path": "/opt/suoha_quick/cert/bing.key"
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
        "certificate_path": "/opt/suoha_quick/cert/bing.crt",
        "key_path": "/opt/suoha_quick/cert/bing.key"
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
        "certificate_path": "/opt/suoha_quick/cert/bing.crt",
        "key_path": "/opt/suoha_quick/cert/bing.key"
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

    # 校验配置；若当前 Sing-box 内核不支持 naive 入站，则自动剔除该入站以保证其余协议正常启动
    naive_supported=1
    if ! /opt/suoha_quick/sing-box check -c /opt/suoha_quick/singbox.json >/dev/null 2>&1; then
        if command -v jq >/dev/null 2>&1; then
            jq 'del(.inbounds[] | select(.type == "naive"))' /opt/suoha_quick/singbox.json > /opt/suoha_quick/singbox.tmp.json 2>/dev/null
            if [ -s /opt/suoha_quick/singbox.tmp.json ] && /opt/suoha_quick/sing-box check -c /opt/suoha_quick/singbox.tmp.json >/dev/null 2>&1; then
                mv -f /opt/suoha_quick/singbox.tmp.json /opt/suoha_quick/singbox.json
                naive_supported=0
            else
                rm -f /opt/suoha_quick/singbox.tmp.json
            fi
        fi
    fi

    # 协议管理：从 singbox.json 中剔除已停用的协议入站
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
                    jq --arg t "$p_tag" 'del(.inbounds[] | select(.tag == $t))' /opt/suoha_quick/singbox.json > /opt/suoha_quick/singbox.tmp.json 2>/dev/null
                    if [ -s /opt/suoha_quick/singbox.tmp.json ]; then
                        mv -f /opt/suoha_quick/singbox.tmp.json /opt/suoha_quick/singbox.json
                    else
                        rm -f /opt/suoha_quick/singbox.tmp.json
                    fi
                fi
            fi
        done
    fi
}

function render_argo_router_config() {
    cat > /opt/suoha_quick/argo_router.py <<EOF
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
    local dir="/opt/suoha_quick"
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
  "certificate": "/opt/suoha_quick/cert/bing.crt",
  "private_key": "/opt/suoha_quick/cert/bing.key",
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

# ==================== 架构识别与内核下载 (安装与更新内核共用) ====================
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

# 校验下载文件是否为有效 ELF 可执行文件 (兼容 busybox/coreutils)
function is_elf_binary() {
    local f="$1"
    [ -s "$f" ] || return 1
    local magic=""
    magic=$(head -c 4 "$f" 2>/dev/null | od -An -tx1 2>/dev/null | tr -d ' \n\r')
    [ "$magic" == "7f454c46" ]
}

# ==================== GitHub 下载与公用代理回退 ====================
# 公用 GitHub 加速前缀（直连失败时按顺序尝试，仅用于 GitHub 资源）
GITHUB_PROXY_PREFIXES=(
    "https://gh-proxy.com/"
    "https://gh-proxy.org/"
    "https://edgeone.gh-proxy.org/"
    "https://ghproxy.net/"
    "https://hk.gh-proxy.org/"
    "https://ghproxy.stevenzxs.cn/"
    "https://gh.dpik.top/"
)

# 判断文件是否为代理返回的 HTML 错误页
function is_html_error_page() {
    local f="$1"
    [ -s "$f" ] || return 0
    LC_ALL=C grep -aqiE '^[[:space:]]*(<!doctype[[:space:]]+html|<html)' "$f" 2>/dev/null
}

# 判断文件是否为 Debian .deb (ar 归档魔数 !<arch>\n)
function is_deb_file() {
    local f="$1"
    [ -s "$f" ] || return 1
    local magic=""
    magic=$(head -c 8 "$f" 2>/dev/null | od -An -tx1 2>/dev/null | tr -d ' \n\r')
    [ "$magic" == "213c617263683e0a" ]
}

# 校验下载结果，防止将错误页/损坏文件当作有效资源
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

# 下载 GitHub 资源：直连优先，失败后依次尝试公用 GitHub 代理
# 用法: github_download_with_fallback <url> <dest> [nonempty|elf|tar_gz|zip|deb|json] [连接超时秒] [总超时秒, 0=不限]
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

    local tmp_dl="${dest}.part.$$"
    local candidate=""
    local host=""
    local idx=0
    local total=${#candidates[@]}
    for candidate in "${candidates[@]}"; do
        idx=$((idx+1))
        rm -f "$tmp_dl"
        if [ $idx -gt 1 ]; then
            host="${candidate#*://}"
            host="${host%%/*}"
            echo -e "\n${YELLOW}直连失败，切换公用 GitHub 代理 (${idx}/${total}): ${host} ...${NC}" >&2
        fi
        if [ "$max_time" -gt 0 ]; then
            if curl -fsSL --connect-timeout "$connect_timeout" --max-time "$max_time" "$candidate" -o "$tmp_dl" 2>/dev/null \
                && validate_downloaded_file "$tmp_dl" "$mode"; then
                mv -f "$tmp_dl" "$dest" 2>/dev/null || { rm -f "$tmp_dl"; return 1; }
                return 0
            fi
        else
            if curl -fsSL --connect-timeout "$connect_timeout" --speed-time 45 --speed-limit 512 "$candidate" -o "$tmp_dl" 2>/dev/null \
                && validate_downloaded_file "$tmp_dl" "$mode"; then
                mv -f "$tmp_dl" "$dest" 2>/dev/null || { rm -f "$tmp_dl"; return 1; }
                return 0
            fi
        fi
        rm -f "$tmp_dl"
    done
    rm -f "$tmp_dl"
    return 1
}

# 获取 GitHub API / 文本内容（自动走直连 + 公用代理回退）
function github_fetch_text() {
    local url="$1"
    local timeout="${2:-25}"
    local tmp_file=""
    tmp_file=$(mktemp 2>/dev/null) || tmp_file="/tmp/suoha_gh_text.$$.$RANDOM"
    if github_download_with_fallback "$url" "$tmp_file" json 8 "$timeout"; then
        cat "$tmp_file"
        rm -f "$tmp_file"
        return 0
    fi
    rm -f "$tmp_file"
    return 1
}

# 原子替换内核二进制：先暂存到 .new，校验通过后 mv 覆盖运行中的旧文件 (避免 ETXTBSY)
# 替换前保留旧版 ${dst}.bak，必要可手动回退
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
    local tmp_dir="/opt/suoha_quick/.tmp_dl_singbox"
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
                if install_binary_atomic "$bin_path" /opt/suoha_quick/sing-box; then
                    rm -rf "$tmp_dir"
                    return 0
                fi
            fi
        fi
    fi
    rm -rf "$tmp_dir"
    return 1
}

function download_cloudflared() {
    show_progress 24 "正在下载 Cloudflare Argo 隧道组件..."
    local tmp_bin="/opt/suoha_quick/.cloudflared.new"
    rm -f "$tmp_bin"
    local cf_url="https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-${arch_cf}"
    if github_download_with_fallback "$cf_url" "$tmp_bin" elf \
        && [ -s "$tmp_bin" ]; then
        chmod +x "$tmp_bin" 2>/dev/null
        if "$tmp_bin" --version >/dev/null 2>&1; then
            if install_binary_atomic "$tmp_bin" /opt/suoha_quick/cloudflared-linux; then
                rm -f "$tmp_bin"
                return 0
            fi
        fi
    fi
    rm -f "$tmp_bin"
    return 1
}

function download_snell() {
    show_progress 30 "正在下载官方 Snell v4.1.1 双栈服务端..."
    local tmp_dir="/opt/suoha_quick/.tmp_dl_snell"
    rm -rf "$tmp_dir"
    mkdir -p "$tmp_dir"
    if curl -fsSL --connect-timeout 15 "https://dl.nssurge.com/snell/snell-server-v4.1.1-${arch_snell}.zip" -o "$tmp_dir/snell.zip" \
        && [ -s "$tmp_dir/snell.zip" ] \
        && unzip -t "$tmp_dir/snell.zip" >/dev/null 2>&1 \
        && unzip -oq "$tmp_dir/snell.zip" -d "$tmp_dir/x" >/dev/null 2>&1; then
        local bin_path=""
        bin_path=$(find "$tmp_dir/x" -type f -name "snell-server" 2>/dev/null | head -n 1)
        if [ -n "$bin_path" ] && is_elf_binary "$bin_path"; then
            if install_binary_atomic "$bin_path" /opt/suoha_quick/snell-server; then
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
    local tmp_dir="/opt/suoha_quick/.tmp_dl_juicity"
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
            if install_binary_atomic "$bin_path" /opt/suoha_quick/juicity-server; then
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
    local tmp_bin="/opt/suoha_quick/.brook.new"
    rm -f "$tmp_bin"
    local brook_url="https://github.com/txthinking/brook/releases/latest/download/brook_${arch_brook}"
    if github_download_with_fallback "$brook_url" "$tmp_bin" elf \
        && is_elf_binary "$tmp_bin"; then
        if install_binary_atomic "$tmp_bin" /opt/suoha_quick/brook; then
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

    local tmp_dir="/opt/suoha_quick/.tmp_dl_mita"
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
                if install_binary_atomic "$mbin" /opt/suoha_quick/mita; then
                    _bin="/opt/suoha_quick/mita"
                fi
            fi
        fi
    fi

    # 兜底：若 tar.gz 不可用，再尝试 .deb 包 (Debian/Ubuntu)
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
                            if [ "$_bin" != "/opt/suoha_quick/mita" ]; then
                                rm -f /opt/suoha_quick/mita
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
                        if install_binary_atomic "$mbin" /opt/suoha_quick/mita; then
                            _bin="/opt/suoha_quick/mita"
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
    local tmp_dir="/opt/suoha_quick/.tmp_dl_sudoku"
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
                if install_binary_atomic "$sbin" /opt/suoha_quick/sudoku; then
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
                if install_binary_atomic "$sbin" /opt/suoha_quick/sudoku; then
                    ok=1
                fi
            fi
        fi
    else
        if github_download_with_fallback "$sudoku_url" "$tmp_dir/sudoku" elf \
            && is_elf_binary "$tmp_dir/sudoku"; then
            if install_binary_atomic "$tmp_dir/sudoku" /opt/suoha_quick/sudoku; then
                ok=1
            fi
        fi
    fi
    rm -rf "$tmp_dir"
    [ "$ok" == "1" ]
}

function render_nodes_and_outputs() {
    local dir="/opt/suoha_quick"
    local opt_domains=("cf.090227.xyz" "cloudflare.182682.xyz" "saas.sin.fan" "cf.877774.xyz" "skk.moe")
    local opt_labels=("优选cf.090227" "优选182682" "优选saas.sin.fan" "优选877774" "优选skk.moe")
    local use_opt_domain=0
    if [ "$ip_choice" == "4" ]; then
        use_opt_domain=1
    fi

    # 直连节点地址 (按用户选择优先，缺失时自动回退)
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

    # ip_choice=3 表示双栈：同时生成 IPv4 与 IPv6 两套直连节点
    if [ "$VPS_MODE" == "2" ]; then
        # NAT VPS: 只允许 IPv6 直连；没有公网 IPv6 就不生成直连节点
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
    # ============ 8. 生成全协议节点链接与 Clash / Mihomo 配置文件 ============
    show_progress 95 "正在生成全协议 0-RTT URI 链接与 Clash/Mihomo 聚合配置 (Argo 节点 ECH)..."
    > /opt/suoha_quick/nodes.txt
    > /opt/suoha_quick/surge.conf

    cat > /opt/suoha_quick/clash.yaml <<EOF
port: 7890
socks-port: 7891
allow-lan: false
mode: rule
log-level: info
ipv6: true
proxies:
EOF

    local proxy_names=()

    # Argo 主机与 SNI 由用户选择：
    # 直连域名 -> 使用自建域名作为 Host/SNI，流量直接走 Cloudflare 官方边缘
    # 优选域名 -> 使用优选 IP 作为 Host/SNI，避开被污染的直连域名解析
    local argo_host="$argo_domain"
    local argo_sni="$argo_domain"
    if [ $use_opt_domain -eq 1 ]; then
        argo_host="${opt_domains[0]}"
        argo_sni="${opt_domains[0]}"
    fi

    local argo_domains=("$argo_host" "${opt_domains[@]}")
    local argo_labels=("默认Argo" "${opt_labels[@]}")

    # (A) VLESS Argo 节点组 (Clash 启用 ECH)
    if ! is_protocol_disabled argo_vless && [ -n "$argo_host" ]; then
    for idx in "${!argo_domains[@]}"; do
        local d="${argo_domains[$idx]}"
        local l="${argo_labels[$idx]}"
        local pname="${node_tag}-VLESS-${l}-443"
        echo "vless://${uuid}@${d}:443?encryption=none&security=tls&sni=${argo_sni}&type=ws&host=${argo_host}&path=%2F${urlpath_vless}%3Fed%3D2048#${pname}" >> /opt/suoha_quick/nodes.txt
        proxy_names+=("$pname")
        cat >> /opt/suoha_quick/clash.yaml <<EOF
  - name: "${pname}"
    type: vless
    server: ${d}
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

    # (B) Trojan Argo 节点组 (Clash 启用 ECH)
    if ! is_protocol_disabled argo_trojan && [ -n "$argo_host" ]; then
    for idx in "${!argo_domains[@]}"; do
        local d="${argo_domains[$idx]}"
        local l="${argo_labels[$idx]}"
        local pname="${node_tag}-Trojan-${l}-443"
        echo "trojan://${uuid}@${d}:443?security=tls&sni=${argo_sni}&type=ws&host=${argo_host}&path=%2F${urlpath_trojan}%3Fed%3D2048#${pname}" >> /opt/suoha_quick/nodes.txt
        proxy_names+=("$pname")
        cat >> /opt/suoha_quick/clash.yaml <<EOF
  - name: "${pname}"
    type: trojan
    server: ${d}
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
        # 构建直连地址列表: 双栈时同时包含 IPv4 与 IPv6，其余情况只有一套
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

            # (C1) VLESS Reality Vision 直连节点
            if ! is_protocol_disabled reality; then
            local pname_rel="${node_tag}-VLESS-Reality-Vision${suffix}"
            echo "vless://${uuid}@${dh}:${port_reality}?encryption=none&flow=xtls-rprx-vision&security=reality&sni=www.bing.com&fp=chrome&pbk=${reality_pub}&sid=${reality_sid}&type=tcp&headerType=none&tfo=1#${pname_rel}" >> /opt/suoha_quick/nodes.txt
            proxy_names+=("$pname_rel")
            cat >> /opt/suoha_quick/clash.yaml <<EOF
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

            # (C2) VLESS Reality gRPC 直连节点
            if ! is_protocol_disabled reality_grpc; then
            local pname_rel_grpc="${node_tag}-VLESS-Reality-gRPC${suffix}"
            echo "vless://${uuid}@${dh}:${port_rel_grpc}?encryption=none&security=reality&sni=www.bing.com&fp=chrome&pbk=${reality_pub}&sid=${reality_sid}&type=grpc&serviceName=${grpc_service}&mode=gun&tfo=1#${pname_rel_grpc}" >> /opt/suoha_quick/nodes.txt
            proxy_names+=("$pname_rel_grpc")
            cat >> /opt/suoha_quick/clash.yaml <<EOF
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

            # (D) AnyTLS 直连节点
            if ! is_protocol_disabled anytls; then
            local pname_any="${node_tag}-AnyTLS-Bing${suffix}"
            # 必须带 security=tls：v2rayN 仅在 StreamSecurity=tls 时才为出站生成 tls 配置块，
            # 否则 sing-box 出站无 TLS 段，握手必失败（软路由 clash 配置独立写 tls: true 故不受影响）
            echo "anytls://${password_all}@${dh}:${port_anytls}?security=tls&sni=www.bing.com&insecure=1&tfo=1#${pname_any}" >> /opt/suoha_quick/nodes.txt
            proxy_names+=("$pname_any")
            cat >> /opt/suoha_quick/clash.yaml <<EOF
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

            # (E) Hysteria2 直连节点
            if ! is_protocol_disabled hy2; then
            local pname_hy2="${node_tag}-Hysteria2-Bing${suffix}"
            # 必须带 security=tls（同上，v2rayN 据此生成出站 tls 块）
            echo "hysteria2://${password_all}@${dh}:${port_hy2}?security=tls&sni=www.bing.com&insecure=1#${pname_hy2}" >> /opt/suoha_quick/nodes.txt
            proxy_names+=("$pname_hy2")
            cat >> /opt/suoha_quick/clash.yaml <<EOF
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

            # (F) TUIC v5 直连节点
            if ! is_protocol_disabled tuic; then
            local pname_tuic="${node_tag}-TUICv5-Bing${suffix}"
            # 必须带 security=tls（同上，v2rayN 据此生成出站 tls 块）
            echo "tuic://${uuid}:${password_all}@${dh}:${port_tuic}?security=tls&congestion_control=bbr&alpn=h3&sni=www.bing.com&udp_relay_mode=native&reduce_rtt=1&allow_insecure=1#${pname_tuic}" >> /opt/suoha_quick/nodes.txt
            proxy_names+=("$pname_tuic")
            cat >> /opt/suoha_quick/clash.yaml <<EOF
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

            # (I) NaiveProxy 直连节点 (由 Sing-box 原生提供)
            if [ "$naive_supported" -eq 1 ] && ! is_protocol_disabled naive; then
                local pname_naive="${node_tag}-Naive-Bing${suffix}"
                # NaiveProxy URI: naive+https://user:pass@host:port?padding=true&security=tls&sni=...&insecure=1#name
                # padding 必须为 true/false（原 padding=1 非标准）；security=tls 是 v2rayN
                # FillOutboundTls 生成 tls 块的开关，缺了就会测速 -1
                local uri_naive="naive+https://${naive_user}:${password_all}@${dh}:${port_naive}?padding=true&security=tls&sni=www.bing.com&insecure=1#${pname_naive}"
                echo "$uri_naive" >> /opt/suoha_quick/nodes.txt
                extra_nodes_display+="[NaiveProxy${suffix}] ${uri_naive}\n"
            fi

            # (J) Juicity 直连节点
            if [ "$juicity_ok" -eq 1 ] && ! is_protocol_disabled juicity; then
                local pname_juicity="${node_tag}-Juicity-Bing${suffix}"
                local uri_juicity="juicity://${uuid}:${password_all}@${dh}:${port_juicity}?congestion_control=bbr&sni=www.bing.com&allow_insecure=1#${pname_juicity}"
                echo "$uri_juicity" >> /opt/suoha_quick/nodes.txt
                extra_nodes_display+="[Juicity${suffix}]    ${uri_juicity}\n"
            fi

            # (K) Brook 直连节点
            if [ "$brook_ok" -eq 1 ] && ! is_protocol_disabled brook; then
                local pname_brook="${node_tag}-Brook${suffix}"
                local uri_brook="brook://server?server=${dh}:${port_brook}&password=${password_all}&name=${pname_brook}"
                echo "$uri_brook" >> /opt/suoha_quick/nodes.txt
                extra_nodes_display+="[Brook${suffix}]      ${uri_brook}\n"
            fi

            # (L) Mieru 直连节点 (同步写入 Clash/Mihomo YAML，使用最稳的 HANDSHAKE_STANDARD 模式)
            if [ "$mieru_ok" -eq 1 ] && ! is_protocol_disabled mieru; then
                local pname_mieru="${node_tag}-Mieru${suffix}"
                proxy_names+=("$pname_mieru")
                cat >> /opt/suoha_quick/clash.yaml <<EOF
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

            # (M) Sudoku 直连节点 (同步写入 Clash/Mihomo YAML 原生支持)
            if [ "$sudoku_ok" -eq 1 ] && ! is_protocol_disabled sudoku; then
                local pname_sudoku="${node_tag}-Sudoku${suffix}"
                proxy_names+=("$pname_sudoku")
                cat >> /opt/suoha_quick/clash.yaml <<EOF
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

    # (G) 原生 Shadowsocks IPv6 直连节点
    if [ -n "$server_ipv6" ] && ! is_protocol_disabled ss; then
        local ss_user_info="${ss_method}:${ss_password}"
        local ss_base64=""
        ss_base64=$(echo -n "$ss_user_info" | b64_encode_noline)
        local pname_ss6="${node_tag}-SS-IPv6"
        echo "ss://${ss_base64}@[${server_ipv6}]:${port_ss_v6}?tfo=1#${pname_ss6}" >> /opt/suoha_quick/nodes.txt
        proxy_names+=("$pname_ss6")
        cat >> /opt/suoha_quick/clash.yaml <<EOF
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

    # (H) Snell 双栈节点 (NAT 模式跳过 IPv4，仅保留 IPv6)
    local snell_display_lines=""
    if [ "$snell_installed" -eq 1 ] && ! is_protocol_disabled snell; then
        if [ "$VPS_MODE" != "2" ] && [ -n "$server_ip" ]; then
            local pname_snell_v4="${node_tag}-Snell-IPv4"
            proxy_names+=("$pname_snell_v4")
            cat >> /opt/suoha_quick/clash.yaml <<EOF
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
            echo "$surge_v4" >> /opt/suoha_quick/surge.conf
            snell_display_lines+="${surge_v4}\n"
        fi

        if [ -n "$server_ipv6" ]; then
            local pname_snell_v6="${node_tag}-Snell-IPv6"
            proxy_names+=("$pname_snell_v6")
            cat >> /opt/suoha_quick/clash.yaml <<EOF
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
            echo "$surge_v6" >> /opt/suoha_quick/surge.conf
            snell_display_lines+="${surge_v6}\n"
        fi
    fi

    cat >> /opt/suoha_quick/clash.yaml <<EOF
proxy-groups:
  - name: PROXY
    type: select
    proxies:
EOF

    for pname in "${proxy_names[@]}"; do
        echo "      - \"${pname}\"" >> /opt/suoha_quick/clash.yaml
    done

    cat >> /opt/suoha_quick/clash.yaml <<EOF
rules:
  - MATCH,PROXY
EOF

    # ============ 9. Base64 订阅与本地 HTTP 订阅服务 (随机 token 路径) ============
    show_progress 98 "正在编码 Base64 订阅并拉起本地 HTTP 订阅服务..."
    b64_encode_noline < /opt/suoha_quick/nodes.txt > /opt/suoha_quick/sub.txt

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

    # 双栈时额外提供 IPv6 订阅 host 链接
    local sub_host_v6=""
    local sub_v6_note=""
    if [ "$ip_choice" == "3" ] && [ -n "$server_ipv6" ]; then
        sub_host_v6="[${server_ipv6}]"
        sub_v6_note="- IPv6 订阅入口: http://${sub_host_v6}:${sub_port}/${sub_token}/sub.txt"
    fi

    sync_to_static_web "/opt/suoha_quick" "$sub_token"
    start_sub_server "/var/www/suoha_sub" "$sub_port"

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

    cat > /opt/suoha_quick/v2ray.txt <<EOF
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
[Argo 本地入口端口]: ${port_argo_entry} (/opt/suoha_quick/argo_router.py 按路径分流)

[节点前缀]: ${node_tag} (${node_tag_source})
[IP 选择]: $([ "$ip_choice" == "2" ] && echo "IPv6 优先" || { [ "$ip_choice" == "3" ] && echo "双栈 IPv4+IPv6" || { [ "$ip_choice" == "4" ] && echo "优选域名" || echo "IPv4 优先"; }; }) | 直连地址: $([ "$ip_choice" == "3" ] && echo "${server_ip} + ${server_ipv6}" || echo "${direct_host:-无}")
[Argo Host/SNI]: ${argo_host} / ${argo_sni}

[URI 通用节点链接 (Argo / Reality / AnyTLS / HY2 / TUIC / Naive / Juicity / Brook / SS-IPv6)]
$(cat /opt/suoha_quick/nodes.txt)

[新增协议参数明细 (Naive / Juicity / Brook / Mieru / Sudoku)]
$(echo -e "${extra_nodes_display:-${no_direct_msg}}")
[Snell 双栈专属配置 (Surge / Clash Verge / Mihomo)]
$(echo -e "${snell_display_lines:-${no_snell_msg}}")
======================== 端口与证书说明 ========================
- 固定直连端口段: ${port_reality} - ${port_sudoku} (已永久保存至 /etc/suoha_base_port，重复运行不换端口)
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

快捷查看节点: bash $(readlink -f "$0" 2>/dev/null || echo "$0") nodes
快捷卸载命令: bash $(readlink -f "$0" 2>/dev/null || echo "$0") uninstall
=====================================================================
EOF

    # 保存重启服务所需的全部参数，供主菜单「重启服务」及管理功能复用
    write_restart_env
}

# ==================== 安装环境检查与重启参数持久化 ====================
function require_installed() {
    if [ ! -f /opt/suoha_quick/restart.env ]; then
        echo -e "${RED}未检测到已安装环境（缺少 /opt/suoha_quick/restart.env），请先执行「1. 安装/重装」。${NC}"
        pause_any_key
        return 1
    fi
    return 0
}

function write_restart_env() {
    local dir="/opt/suoha_quick"
    local _sub_port="${sub_port:-}"
    if [ -z "$_sub_port" ] && [ -f /etc/suoha_sub_port ]; then
        _sub_port=$(tr -d ' \r\n' < /etc/suoha_sub_port 2>/dev/null)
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
NODE_TAG=${node_tag:-Suoha_Node}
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

# 固定隧道：同步 /etc/cloudflared/config.yml 中 ingress 入口端口
function update_cloudflared_ingress_port() {
    if [ "${tunnel_mode:-}" == "2" ] && [ -f /etc/cloudflared/config.yml ] && [ -n "${port_argo_entry:-}" ]; then
        sed -i -E "s#(service:[[:space:]]*http://(localhost|127\.0\.0\.1|\[::1\]):)[0-9]+#\1${port_argo_entry}#" /etc/cloudflared/config.yml 2>/dev/null || true
    fi
}

# 配置/凭证/协议变更后的统一应用流程：重写配置 -> 重启 -> 刷新状态 -> 重生成节点与订阅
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

# ==================== 端口辅助 ====================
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

# 检查端口是否已被其他配置项占用；若冲突则输出占用项标签并返回 0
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

# ==================== 4. 更换全部代理端口 ====================
function feature_change_all_ports() {
    clear
    echo -e "${CYAN}==================================================================${NC}"
    echo -e "${GREEN}   更换全部代理端口（直连端口段 + Argo 本地入口组）${NC}"
    echo -e "${CYAN}==================================================================${NC}"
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

    # 1) 直连端口段: 21000-24888, 保证 base+11 <= 24899；仅避开现有订阅端口，不改动订阅端口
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
    echo "$new_base" > /etc/suoha_base_port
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

    # 2) Argo 本地入口组: 10000-19999，避开 NAT 订阅端口 / 直连端口段 / 订阅端口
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

    # 3) 放行新端口防火墙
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

# ==================== 5. 修改单个协议端口 ====================
function feature_change_single_port() {
    clear
    echo -e "${CYAN}==================================================================${NC}"
    echo -e "${GREEN}   修改单个协议端口${NC}"
    echo -e "${CYAN}==================================================================${NC}"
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

# ==================== 6. 更换 UUID / 密码 / 订阅路径端口 ====================
# 生成随机 UUID（优先内核接口，失败回退 openssl）
function rotate_gen_uuid() {
    local v=""
    v=$(cat /proc/sys/kernel/random/uuid 2>/dev/null | tr -d ' \r\n')
    if [ -z "$v" ]; then
        v=$(openssl rand -hex 16 | sed -E 's/^(.{8})(.{4})(.{4})(.{4})(.{12})$/\1-\2-\3-\4-\5/')
    fi
    echo "$v"
}

# 生成 8 位十六进制短标识（用于派生路径/用户名）
function rotate_gen_short_id() {
    local v=""
    v=$(openssl rand -hex 4 2>/dev/null | tr -d ' \r\n')
    if [ -z "$v" ]; then
        v=$(cat /proc/sys/kernel/random/uuid 2>/dev/null | awk -F- '{print $1}')
    fi
    echo "$v"
}

# 生成 Snell PSK（24 位字母数字）
function rotate_gen_snell_psk() {
    local v=""
    v=$(openssl rand -base64 24 2>/dev/null | tr -dc 'a-zA-Z0-9' | head -c 24)
    if [ -z "$v" ]; then
        v=$(openssl rand -hex 12)
    fi
    echo "$v"
}

# 生成订阅随机安全路径 token（16 位十六进制）
function rotate_gen_sub_token() {
    local v=""
    v=$(openssl rand -hex 8 2>/dev/null | tr -d ' \r\n')
    if [ -z "$v" ]; then
        v=$(cat /proc/sys/kernel/random/uuid 2>/dev/null | tr -d '- \r\n' | cut -c1-16)
    fi
    echo "$v"
}

# 选择新的订阅端口，成功时写入全局变量 ROTATE_NEW_SUB_PORT
# choice_kind: 7=全部更换（独立IP自动随机）/ 9=单独更换端口（允许手动输入或回车随机）
# 返回 0=成功 / 1=用户取消 / 2=随机生成失败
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

    if [ "$choice_kind" == "9" ]; then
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
    local dir="/opt/suoha_quick"
    local choice="" confirm=""
    while true; do
        clear
        echo -e "${CYAN}==================================================================${NC}"
        echo -e "${GREEN}   更换 UUID / 密码 / 订阅路径端口${NC}"
        echo -e "${CYAN}==================================================================${NC}"
        load_installed_state || { echo -e "${RED}读取已安装配置失败。${NC}"; pause_any_key; return; }

        echo -e "当前订阅端口: ${GREEN}${sub_port}${NC} | 当前随机安全路径: ${GREEN}/${sub_token}${NC}"
        echo -e "请选择要单独更换的凭证（也可一次全部更换）："
        echo -e "  1. ${GREEN}UUID${NC}（VLESS / Trojan / TUIC / Juicity / Argo）"
        echo -e "  2. ${GREEN}通用密码${NC}（AnyTLS / Hysteria2 / TUIC / Naive / Juicity / Brook / Mieru / Sudoku）"
        echo -e "  3. ${GREEN}Shadowsocks IPv6 密码${NC}"
        echo -e "  4. ${GREEN}Snell PSK${NC}"
        echo -e "  5. ${GREEN}Reality X25519 密钥对与 ShortID${NC}"
        echo -e "  6. ${GREEN}派生路径 / 用户名${NC}（Argo WS 路径、gRPC serviceName、Naive 用户名、Mieru 用户名）"
        echo -e "  7. ${YELLOW}更换全部凭证${NC}（同时轮换以上 1-6 及 8-9 全部，含订阅端口与随机安全路径）"
        echo -e "  8. ${GREEN}订阅随机安全路径${NC}（订阅 URL 的 /<token> 路径）"
        echo -e "  9. ${GREEN}本机订阅端口${NC}（${sub_port}）"
        echo -e "  0. ${YELLOW}返回主菜单${NC}"
        echo -e "${CYAN}==================================================================${NC}"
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
            7) action_label="全部（凭证 / 订阅路径 / 订阅端口）"; action_detail="UUID、通用密码、SS 密码、Snell PSK、Reality 密钥与 ShortID、派生路径 / 用户名、订阅随机安全路径、本机订阅端口" ;;
            8) action_label="订阅随机安全路径"; action_detail="订阅 URL 路径 /<token>（旧订阅链接立即失效）" ;;
            9) action_label="本机订阅端口"; action_detail="订阅 HTTP 服务端口（旧订阅链接中的端口将失效）" ;;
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
        if [ "$choice" == "7" ] || [ "$choice" == "9" ]; then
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

        # 先生成并校验所有新值，失败时不写入任何配置
        if [ "$choice" == "1" ] || [ "$choice" == "7" ]; then
            new_uuid=$(rotate_gen_uuid)
            if [ -z "$new_uuid" ]; then
                echo -e "${RED}生成 UUID 失败，未做任何修改。${NC}"
                pause_any_key
                continue
            fi
        fi

        if [ "$choice" == "5" ] || [ "$choice" == "7" ]; then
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

        if [ "$choice" == "8" ] || [ "$choice" == "7" ]; then
            new_sub_token=$(rotate_gen_sub_token)
            if [ -z "$new_sub_token" ] || [ "$new_sub_token" == "$sub_token" ]; then
                echo -e "${RED}生成新的订阅随机路径失败，未做任何修改。${NC}"
                pause_any_key
                continue
            fi
        fi

        # 写入内存变量与持久化文件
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

        if [ "$choice" == "2" ] || [ "$choice" == "7" ]; then
            password_all=$(openssl rand -hex 12)
            changed_password=1
        fi

        if [ "$choice" == "3" ] || [ "$choice" == "7" ]; then
            ss_password=$(openssl rand -hex 12)
            ss_method="aes-128-gcm"
            changed_ss=1
        fi

        if [ "$choice" == "4" ] || [ "$choice" == "7" ]; then
            snell_psk=$(rotate_gen_snell_psk)
            changed_snell=1
        fi

        if [ "$choice" == "6" ] || [ "$choice" == "7" ]; then
            if [ "$choice" == "7" ] && [ -n "$new_uuid" ]; then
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
            echo "$sub_token" > /etc/suoha_sub_token
            changed_sub_token=1
        fi

        if [ -n "$new_sub_port" ]; then
            if [ "$VPS_MODE" == "2" ]; then
                NAT_SUB_PORT="$new_sub_port"
            else
                echo "$new_sub_port" > /etc/suoha_sub_port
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

# ==================== 10. BBR 加速 ====================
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
    echo -e "持久化文件: /etc/sysctl.d/99-suoha-4k.conf"
    pause_any_key
}

function feature_bbr_disable() {
    modprobe tcp_cubic >/dev/null 2>&1 || true
    sysctl -w net.core.default_qdisc=fq_codel >/dev/null 2>&1 || true
    sysctl -w net.ipv4.tcp_congestion_control=cubic >/dev/null 2>&1 || true

    local sysctl_file="/etc/sysctl.d/99-suoha-4k.conf"
    if [ -f "$sysctl_file" ]; then
        sed -i -E 's/^(net\.core\.default_qdisc[[:space:]]*=[[:space:]]*).*/\1fq_codel/; s/^(net\.ipv4\.tcp_congestion_control[[:space:]]*=[[:space:]]*).*/\1cubic/' "$sysctl_file" 2>/dev/null || true
    else
        mkdir -p /etc/sysctl.d 2>/dev/null
        cat > "$sysctl_file" <<EOF
# BBR disabled by suoha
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
    local sysctl_file="/etc/sysctl.d/99-suoha-4k.conf"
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
        echo -e "${CYAN}==================================================================${NC}"
        echo -e "${GREEN}   BBR 加速（开启 / 关闭 / 查看）${NC}"
        echo -e "${CYAN}==================================================================${NC}"
        echo -e "  1. ${GREEN}开启 BBR + 4K 网络调优${NC}"
        echo -e "  2. ${GREEN}关闭 BBR（切换为 cubic + fq_codel）${NC}"
        echo -e "  3. ${GREEN}查看当前 BBR / 网络状态${NC}"
        echo -e "  0. ${YELLOW}返回主菜单${NC}"
        echo -e "${CYAN}==================================================================${NC}"
        local bc=""
        read -p "请输入选项 [0-3]: " bc || { echo ""; return; }
        case "$bc" in
            1) feature_bbr_enable ;;
            2) feature_bbr_disable ;;
            3)
                clear
                echo -e "${CYAN}==================================================================${NC}"
                echo -e "${GREEN}   BBR / 网络状态查看${NC}"
                echo -e "${CYAN}==================================================================${NC}"
                feature_bbr_status
                pause_any_key
                ;;
            0|"") return ;;
            *) echo -e "${RED}无效选项，请重新输入！${NC}"; sleep 1 ;;
        esac
    done
}

# ==================== 7. 更新内核 ====================
function feature_update_kernels() {
    clear
    echo -e "${CYAN}==================================================================${NC}"
    echo -e "${GREEN}   更新内核 / 服务端组件${NC}"
    echo -e "${CYAN}==================================================================${NC}"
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

    local base_dir="/opt/suoha_quick"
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
        echo -e "${RED}没有成功更新任何内核（已尝试直连及公用 GitHub 代理，可能是代理均不可用或下载校验失败）。${NC}"
        if [ -n "$fail_list" ]; then
            echo -e "${YELLOW}失败项:${fail_list}${NC}"
        fi
        pause_any_key
        return
    fi

    chmod +x "$base_dir/sing-box" "$base_dir/cloudflared-linux" "$base_dir/snell-server" "$base_dir/juicity-server" "$base_dir/brook" "$base_dir/mita" "$base_dir/sudoku" 2>/dev/null || true
    # 刷新可用性标记（支持补装缺失组件后恢复对应协议）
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

# ==================== 9. 查看运行日志 ====================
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
    local dir="/opt/suoha_quick"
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
    local dir="/opt/suoha_quick"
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
    local dir="/opt/suoha_quick"
    local f
    local any=0
    for f in singbox.log cloudflared.log argo_main.log snell.log juicity.log brook.log mita.log mita_apply.log mita_start.log sudoku.log; do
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
    local dir="/opt/suoha_quick"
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

    # Mieru (mita)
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

    # cloudflared (固定隧道 systemd / 临时或 nohup)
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
        if [ -f "/var/www/suoha_sub/${sub_token}/sub.txt" ]; then
            echo -e "  ${GREEN}[存在]${NC} /var/www/suoha_sub/${sub_token}/sub.txt"
        else
            echo -e "  ${RED}[缺失]${NC} /var/www/suoha_sub/${sub_token}/sub.txt"
        fi
    fi
}

function feature_view_logs() {
    while true; do
        clear
        echo -e "${CYAN}==================================================================${NC}"
        echo -e "${GREEN}   查看运行日志与服务状态${NC}"
        echo -e "${CYAN}==================================================================${NC}"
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
        echo -e "${CYAN}==================================================================${NC}"
        local lc=""
        read -p "请输入选项 [0-9]: " lc || { echo ""; return; }
        case "$lc" in
            1)
                clear
                echo -e "${CYAN}==================================================================${NC}"
                echo -e "${GREEN}   全部日志汇总${NC}"
                echo -e "${CYAN}==================================================================${NC}"
                show_all_logs_summary
                pause_any_key
                ;;
            2)
                clear
                echo -e "${CYAN}==================================================================${NC}"
                echo -e "${GREEN}   Sing-box 日志${NC}"
                echo -e "${CYAN}==================================================================${NC}"
                print_log_tail "/opt/suoha_quick/singbox.log" 100
                pause_any_key
                ;;
            3)
                clear
                echo -e "${CYAN}==================================================================${NC}"
                echo -e "${GREEN}   Cloudflared / Argo 日志${NC}"
                echo -e "${CYAN}==================================================================${NC}"
                show_cloudflared_logs
                pause_any_key
                ;;
            4)
                clear
                echo -e "${CYAN}==================================================================${NC}"
                echo -e "${GREEN}   Snell 日志${NC}"
                echo -e "${CYAN}==================================================================${NC}"
                print_log_tail "/opt/suoha_quick/snell.log" 80
                pause_any_key
                ;;
            5)
                clear
                echo -e "${CYAN}==================================================================${NC}"
                echo -e "${GREEN}   Juicity 日志${NC}"
                echo -e "${CYAN}==================================================================${NC}"
                print_log_tail "/opt/suoha_quick/juicity.log" 80
                pause_any_key
                ;;
            6)
                clear
                echo -e "${CYAN}==================================================================${NC}"
                echo -e "${GREEN}   Brook 日志${NC}"
                echo -e "${CYAN}==================================================================${NC}"
                print_log_tail "/opt/suoha_quick/brook.log" 80
                pause_any_key
                ;;
            7)
                clear
                echo -e "${CYAN}==================================================================${NC}"
                echo -e "${GREEN}   Mieru (mita) 日志${NC}"
                echo -e "${CYAN}==================================================================${NC}"
                show_mita_logs
                pause_any_key
                ;;
            8)
                clear
                echo -e "${CYAN}==================================================================${NC}"
                echo -e "${GREEN}   Sudoku 日志${NC}"
                echo -e "${CYAN}==================================================================${NC}"
                print_log_tail "/opt/suoha_quick/sudoku.log" 80
                pause_any_key
                ;;
            9)
                clear
                echo -e "${CYAN}==================================================================${NC}"
                echo -e "${GREEN}   服务与端口运行状态${NC}"
                echo -e "${CYAN}==================================================================${NC}"
                show_configured_service_status
                pause_any_key
                ;;
            0|"") return ;;
            *) echo -e "${RED}无效选项，请重新输入！${NC}"; sleep 1 ;;
        esac
    done
}

# ==================== 8. 协议管理（删除 / 恢复某个协议） ====================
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
    echo -e "${CYAN}==================================================================${NC}"
    echo -e "${GREEN}   协议管理（删除 / 恢复某个协议）${NC}"
    echo -e "${CYAN}==================================================================${NC}"
    if ! require_installed; then return; fi
    load_installed_state || { echo -e "${RED}读取已安装配置失败。${NC}"; pause_any_key; return; }

    local ids=(argo_vless argo_trojan reality reality_grpc anytls naive hy2 tuic ss snell juicity brook mieru sudoku)
    while true; do
        clear
        echo -e "${CYAN}==================================================================${NC}"
        echo -e "${GREEN}   协议管理（删除 / 恢复某个协议）${NC}"
        echo -e "${CYAN}==================================================================${NC}"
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
        echo -e "${CYAN}==================================================================${NC}"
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
    echo -e "${CYAN}==================================================================${NC}"
    echo -e "${GREEN}   一键全协议梭哈部署启动中 (14协议全栈 + 0-RTT + ECH + 4K内核调优)${NC}"
    echo -e "${GREEN}   Sing-box主力 + 单Argo双路径 + Snell双栈 + SS-IPv6${NC}"
    echo -e "${CYAN}==================================================================${NC}\n"

    # ============ 0. 交互参数收集 (全部输入完成后再清理旧服务) ============
    # 先确定服务器类型 (独立IP / NAT)：NAT 模式只开放订阅端口，直连节点仅走 IPv6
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
            # 还原 base64url -> base64 后解码校验是否包含 t / s 字段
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

    read -p "请输入 Argo 本地监听端口 (默认: 8880): " input_argo_port || { echo ""; return; }
    local port_argo_entry=${input_argo_port:-8880}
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

    echo ""
    show_progress 1 "初始化运行环境并彻底清空旧进程与历史文件..."
    stop_all_services
    optimize_network_4k
    install_deps

    # 清理旧部署目录；若仍有残留（如权限异常），尝试重置目录权限后再清
    rm -rf /opt/suoha /opt/suoha_quick /var/www/suoha_sub /etc/cloudflared >/dev/null 2>&1
    if [ -d /opt/suoha_quick ] || [ -d /var/www/suoha_sub ]; then
        chown -R root:root /opt/suoha_quick /var/www/suoha_sub /etc/cloudflared >/dev/null 2>&1
        chmod -R u+rwX /opt/suoha_quick /var/www/suoha_sub /etc/cloudflared >/dev/null 2>&1
        rm -rf /opt/suoha /opt/suoha_quick /var/www/suoha_sub /etc/cloudflared >/dev/null 2>&1
    fi
    if [ -d /opt/suoha_quick ]; then
        echo -e "${RED}旧目录 /opt/suoha_quick 无法清理（可能被进程占用或底层权限异常），已中止。${NC}"
        pause_any_key
        return
    fi
    mkdir -p /opt/suoha_quick/cert >/dev/null 2>&1
    if [ ! -d /opt/suoha_quick/cert ]; then
        echo -e "${RED}无法创建 /opt/suoha_quick/cert，请确认以 root 运行且磁盘正常。${NC}"
        pause_any_key
        return
    fi
    cd /opt/suoha_quick || exit 1

    # ============ 1. 架构识别与核心下载 ============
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
    if [ -z "$mita_bin" ] && [ -x /opt/suoha_quick/mita ]; then
        mita_bin="/opt/suoha_quick/mita"
    fi
    download_sudoku || true

    chmod +x /opt/suoha_quick/sing-box /opt/suoha_quick/cloudflared-linux 2>/dev/null
    [ -f /opt/suoha_quick/snell-server ] && chmod +x /opt/suoha_quick/snell-server
    [ -f /opt/suoha_quick/juicity-server ] && chmod +x /opt/suoha_quick/juicity-server
    [ -f /opt/suoha_quick/brook ] && chmod +x /opt/suoha_quick/brook
    [ -f /opt/suoha_quick/mita ] && chmod +x /opt/suoha_quick/mita
    [ -f /opt/suoha_quick/sudoku ] && chmod +x /opt/suoha_quick/sudoku

    if [ ! -x /opt/suoha_quick/sing-box ] || [ ! -x /opt/suoha_quick/cloudflared-linux ]; then
        echo -e "\n${RED}核心文件下载失败，请检查服务器网络连接（已尝试直连及公用 GitHub 代理）！${NC}"
        pause_any_key
        return
    fi

    # ============ 2. 探测服务器公网 IPv4 与 IPv6 ============
    show_progress 49 "正在探测服务器双栈公网 IP..."
    local server_ip
    server_ip=$(get_server_ip)
    local server_ipv6
    server_ipv6=$(get_server_ipv6)

    # ============ 3. 生成自签名 www.bing.com 证书与 Reality 密钥 ============
    show_progress 52 "正在自签 www.bing.com TLS 证书与 Reality X25519 密钥..."
    # 用独立 openssl 配置文件生成证书，兼容 GNU OpenSSL 与 Alpine 的 LibreSSL (不支持 -addext)
    cat > /opt/suoha_quick/cert/openssl.cnf <<EOF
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
    openssl ecparam -genkey -name prime256v1 -out /opt/suoha_quick/cert/bing.key >/dev/null 2>&1
    openssl req -new -x509 -days 3650 -key /opt/suoha_quick/cert/bing.key \
        -out /opt/suoha_quick/cert/bing.crt \
        -config /opt/suoha_quick/cert/openssl.cnf >/dev/null 2>&1
    # 若上面失败（个别环境 config 解析问题），退回 -addext 方式 (GNU OpenSSL)
    if [ ! -s /opt/suoha_quick/cert/bing.crt ]; then
        openssl req -new -x509 -days 3650 -key /opt/suoha_quick/cert/bing.key \
            -out /opt/suoha_quick/cert/bing.crt \
            -subj "/C=US/ST=Washington/L=Redmond/O=Microsoft Corporation/CN=www.bing.com" \
            -addext "subjectAltName=DNS:www.bing.com,DNS:bing.com" >/dev/null 2>&1
    fi

    local reality_keys
    reality_keys=$(/opt/suoha_quick/sing-box generate reality-keypair)
    local reality_priv
    reality_priv=$(echo "$reality_keys" | awk '/PrivateKey:/ {print $2}')
    local reality_pub
    reality_pub=$(echo "$reality_keys" | awk '/PublicKey:/ {print $2}')
    local reality_sid
    reality_sid=$(openssl rand -hex 8)

    # ============ 4. 分配持久化直连端口段与凭证 ============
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

    # ============ 5. 生成官方 Sing-box 主力全协议配置文件 ============
    show_progress 58 "正在写入官方 Sing-box 全协议配置 (含 Naive 与全链路 0-RTT)..."
    local naive_supported=1
    DISABLED_PROTOCOLS=""
    render_singbox_config

    show_progress 64 "正在启动 Sing-box、Snell、Juicity、Brook、Mieru、Sudoku 守护进程..."
    nohup /opt/suoha_quick/sing-box run -c /opt/suoha_quick/singbox.json >/opt/suoha_quick/singbox.log 2>&1 &
    local sb_pid=$!
    echo $sb_pid > /opt/suoha_quick/singbox.pid

    # 轻量本地 WebSocket 路径分流守护进程 (支持带 ?ed=2048 的 0-RTT WebSocket 请求路径匹配)
    render_argo_router_config
    nohup python3 /opt/suoha_quick/argo_router.py >/dev/null 2>&1 &
    echo $! > /opt/suoha_quick/argo_router.pid

    render_aux_protocol_configs

    # ---- 启动 Snell 双栈监听 ----
    local snell_installed=0
    local snell_status="未安装"

    if [ -x /opt/suoha_quick/snell-server ]; then
        nohup /opt/suoha_quick/snell-server -c /opt/suoha_quick/snell.conf >/opt/suoha_quick/snell.log 2>&1 &
        local snell_pid=$!
        echo $snell_pid > /opt/suoha_quick/snell.pid
        sleep 0.4
        if ! kill -0 "$snell_pid" 2>/dev/null; then
            sed -i "s|::0|0.0.0.0|g" /opt/suoha_quick/snell.conf
            nohup /opt/suoha_quick/snell-server -c /opt/suoha_quick/snell.conf >/opt/suoha_quick/snell.log 2>&1 &
            snell_pid=$!
            echo $snell_pid > /opt/suoha_quick/snell.pid
            sleep 0.4
        fi
        if kill -0 "$snell_pid" 2>/dev/null; then
            snell_installed=1
            local listen_info
            listen_info=$(ss -tlpn 2>/dev/null | grep "pid=${snell_pid}" | awk '{print $4}' | tr '\n' ' ')
            snell_status="运行正常 (PID:${snell_pid} | 监听:${listen_info:-::0:${port_snell}})"
        fi
    fi

    # ---- 启动 Juicity 服务端 ----
    local juicity_ok=0
    local juicity_status="未安装"
    if [ -x /opt/suoha_quick/juicity-server ]; then
        nohup /opt/suoha_quick/juicity-server run -c /opt/suoha_quick/juicity.json >/opt/suoha_quick/juicity.log 2>&1 &
        local juicity_pid=$!
        echo $juicity_pid > /opt/suoha_quick/juicity.pid
        sleep 0.4
        if kill -0 "$juicity_pid" 2>/dev/null; then
            juicity_ok=1
            juicity_status="运行正常 (PID:${juicity_pid} | 端口:${port_juicity})"
        else
            juicity_status="启动失败: $(cat /opt/suoha_quick/juicity.log 2>/dev/null | tr '\n' ' ')"
        fi
    fi

    # ---- 启动 Brook 服务端 ----
    local brook_ok=0
    local brook_status="未安装"
    if [ -x /opt/suoha_quick/brook ]; then
        nohup /opt/suoha_quick/brook server -l ":${port_brook}" -p "${password_all}" >/opt/suoha_quick/brook.log 2>&1 &
        local brook_pid=$!
        echo $brook_pid > /opt/suoha_quick/brook.pid
        sleep 0.4
        if kill -0 "$brook_pid" 2>/dev/null; then
            brook_ok=1
            brook_status="运行正常 (PID:${brook_pid} | 端口:${port_brook})"
        else
            brook_status="启动失败: $(cat /opt/suoha_quick/brook.log 2>/dev/null | tr '\n' ' ')"
        fi
    fi

    # ---- 启动 Mieru (mita) 服务端 (优先走官方 systemd 服务) ----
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
            nohup "$mita_bin" run >/opt/suoha_quick/mita.log 2>&1 &
            echo $! > /opt/suoha_quick/mita.pid
        fi

        local m_wait=0
        while [ ! -S /var/run/mita/mita.sock ] && [ $m_wait -lt 10 ]; do
            sleep 0.5
            m_wait=$((m_wait+1))
        done

        if [ -S /var/run/mita/mita.sock ]; then
            "$mita_bin" stop >/dev/null 2>&1 || true
            "$mita_bin" replace config /opt/suoha_quick/mieru.json >/opt/suoha_quick/mita_apply.log 2>&1 || "$mita_bin" apply config /opt/suoha_quick/mieru.json >/opt/suoha_quick/mita_apply.log 2>&1
            "$mita_bin" start >/opt/suoha_quick/mita_start.log 2>&1
            sleep 0.8
            if ss -tlpn 2>/dev/null | grep -q ":${port_mieru}"; then
                mieru_ok=1
                mieru_status="运行正常 (端口:${port_mieru} | 协议:TCP)"
            else
                mieru_status="端口未监听: $(cat /opt/suoha_quick/mita_start.log /opt/suoha_quick/mita_apply.log 2>/dev/null | tr '\n' ' ')"
            fi
        else
            mieru_status="守护进程未就绪: $(cat /opt/suoha_quick/mita.log 2>/dev/null | tr '\n' ' ')"
        fi
    fi

    # ---- 启动 Sudoku 服务端 ----
    local sudoku_ok=0
    local sudoku_status="未安装"
    if [ -x /opt/suoha_quick/sudoku ]; then
        nohup /opt/suoha_quick/sudoku -c /opt/suoha_quick/sudoku.json >/opt/suoha_quick/sudoku.log 2>&1 &
        local sudoku_pid=$!
        echo $sudoku_pid > /opt/suoha_quick/sudoku.pid
        sleep 0.4
        if kill -0 "$sudoku_pid" 2>/dev/null; then
            sudoku_ok=1
            sudoku_status="运行正常 (PID:${sudoku_pid} | 端口:${port_sudoku})"
        else
            sudoku_status="启动失败: $(cat /opt/suoha_quick/sudoku.log 2>/dev/null | tr '\n' ' ')"
        fi
    fi

    local sb_status="运行正常 (PID:${sb_pid})"
    if ! kill -0 "$sb_pid" 2>/dev/null; then
        sb_status="异常: $(cat /opt/suoha_quick/singbox.log 2>/dev/null | tr '\n' ' ')"
    fi

    local naive_status="已启用 (端口:${port_naive})"
    if [ $naive_supported -eq 0 ]; then
        naive_status="当前 Sing-box 内核不支持 naive 入站，已自动跳过"
    fi

    # ============ 6. 拉起单个 Cloudflare Argo 隧道 (双协议共用同一 Argo 域名) ============
    local ips=4
    if [ -z "$server_ip" ] && [ -n "$server_ipv6" ]; then
        ips=6
    fi

    local opt_domains=("cf.090227.xyz" "cloudflare.182682.xyz" "saas.sin.fan" "cf.877774.xyz" "skk.moe")
    local opt_labels=("优选cf.090227" "优选182682" "优选saas.sin.fan" "优选877774" "优选skk.moe")

    local argo_domain=""
    local tunnel_ok=0
    if [ "$tunnel_mode" == "2" ]; then
        show_progress 68 "正在解析 Argo Token 并生成 cloudflared 配置 (绑定域名: ${custom_argo_domain})..."

        # 完整 Tunnel Token 形如 eyJh... 为 base64url 编码的 JSON:
        #   {"a":"<account-tag>","t":"<tunnel-id>","s":"<base64 secret>"}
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

        # 兼容旧式方式：直接传入 tunnel 的 JSON 文件路径
        local cred_source=""
        if [ -z "$tunnel_uuid" ] && [ -f "$argo_token" ]; then
            tunnel_uuid=$(grep -oE '"TunnelID"[[:space:]]*:[[:space:]]*"[^"]+"' "$argo_token" | cut -d'"' -f4)
            secret_b64json="$argo_token"
        fi

        if [ -n "$tunnel_uuid" ] && [ -n "$tunnel_secret" ]; then
            # token 里的 s 字段是 base64 编码的凭据 JSON，优先直接解出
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

            local cf_log="/opt/suoha_quick/cloudflared.log"
            : > "$cf_log"

            # 判断 systemd 是否真正可用（容器环境可能没有 systemctl 或 PID 1 不是 systemd）
            local has_systemd=0
            if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
                has_systemd=1
            fi

            if [ $has_systemd -eq 1 ]; then
                # 不再依赖 `service install` 的 unit 生成行为：自行写入确定性的 systemd unit
                mkdir -p /etc/systemd/system >/dev/null 2>&1
                /opt/suoha_quick/cloudflared-linux service uninstall >/dev/null 2>&1 || true
                cat > /etc/systemd/system/cloudflared.service <<EOF
[Unit]
Description=Cloudflare Tunnel
After=network-online.target
Wants=network-online.target

[Service]
TimeoutStartSec=0
Type=simple
ExecStart=/opt/suoha_quick/cloudflared-linux --edge-ip-version ${ips} --config ${cf_dir}/config.yml tunnel run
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
                # 无 systemd 兜底：nohup 后台直跑，日志单独落盘，便于校验
                if command -v pkill >/dev/null 2>&1; then
                    pkill -9 -f "cloudflared-linux.*tunnel run" >/dev/null 2>&1 || true
                fi
                nohup /opt/suoha_quick/cloudflared-linux --edge-ip-version "$ips" --config "${cf_dir}/config.yml" tunnel run > "$cf_log" 2>&1 &
                echo $! > /opt/suoha_quick/cf_main.pid
            fi

            # 校验 cloudflared 是否真正连上边缘（systemd 看 journal，无 systemd 看日志文件）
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
                        if ! kill -0 "$(cat /opt/suoha_quick/cf_main.pid 2>/dev/null)" 2>/dev/null; then
                            nohup /opt/suoha_quick/cloudflared-linux --edge-ip-version "$ips" --config "${cf_dir}/config.yml" tunnel run > "$cf_log" 2>&1 &
                            echo $! > /opt/suoha_quick/cf_main.pid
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
        /opt/suoha_quick/cloudflared-linux tunnel --url "http://127.0.0.1:${port_argo_entry}" --no-autoupdate --edge-ip-version "$ips" --protocol http2 > /opt/suoha_quick/argo_main.log 2>&1 &
        echo $! > /opt/suoha_quick/cf_main.pid

        local wait_sec=0
        while true; do
            wait_sec=$((wait_sec+1))
            argo_domain=$(grep -oE "https://[a-zA-Z0-9.-]+\.trycloudflare\.com" /opt/suoha_quick/argo_main.log 2>/dev/null | head -n 1 | awk -F// '{print $2}')

            if [ -n "$argo_domain" ]; then
                rm -f /opt/suoha_quick/argo_main.log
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
                safe_kill_pidfile "/opt/suoha_quick/cf_main.pid"
                rm -f /opt/suoha_quick/argo_main.log
                show_progress 75 "Argo 获取超时，正在自动切换 QUIC 重连建立隧道..."
                /opt/suoha_quick/cloudflared-linux tunnel --url "http://127.0.0.1:${port_argo_entry}" --no-autoupdate --edge-ip-version "$ips" --protocol quic > /opt/suoha_quick/argo_main.log 2>&1 &
                echo $! > /opt/suoha_quick/cf_main.pid
                sleep 2
            else
                sleep 1
            fi
        done
    fi

    # ============ 7. 交互选择 IP 类型与节点前缀 ============
    echo -e "\n\n${CYAN}==================================================================${NC}"
    if [ "$VPS_MODE" == "2" ]; then
        # NAT VPS 无公网 IPv4 入站，直连节点强制走 IPv6 (无 IPv6 时只保留 Argo 节点)
        ip_choice=2
        echo -e "${YELLOW}NAT VPS 模式：直连节点将只使用 IPv6 (${server_ipv6:-未检测到})，TCP/UDP 直连协议不占用 IPv4 端口${NC}"
    else
        echo -e "${YELLOW}请选择客户端节点和订阅链接中使用的服务器 IP 类型：${NC}"
        echo -e "  1. ${GREEN}IPv4 优先${NC} (${server_ip:-未检测到})"
        echo -e "  2. ${GREEN}IPv6 优先${NC} (${server_ipv6:-未检测到})"
        if [ -n "$server_ip" ] && [ -n "$server_ipv6" ]; then
            echo -e "  3. ${GREEN}双栈 v4+v6${NC} (同时生成 IPv4 与 IPv6 两套直连节点: ${server_ip} + ${server_ipv6})"
            echo -e "  4. ${GREEN}优选域名${NC} (自建域名在本地可能被污染时使用，Argo 节点 Host/SNI 改走 ${opt_domains[0]})"
            read -p "请输入选项 [1-4，默认 1]: " ip_choice || { echo ""; return; }
            ip_choice=${ip_choice:-1}
            case "$ip_choice" in
                1|2|3|4) ;;
                *) echo -e "${RED}无效选项，按 IPv4 优先继续。${NC}"; ip_choice=1 ;;
            esac
        else
            echo -e "  3. ${GREEN}优选域名${NC} (自建域名在本地可能被污染时使用，Argo 节点 Host/SNI 改走 ${opt_domains[0]})"
            read -p "请输入选项 [1-3，默认 1]: " ip_choice || { echo ""; return; }
            ip_choice=${ip_choice:-1}
            case "$ip_choice" in
                1|2|3) ;;
                *) echo -e "${RED}无效选项，按 IPv4 优先继续。${NC}"; ip_choice=1 ;;
            esac
            # 无双栈时，把选择 3 归一化为优选域名
            if [ "$ip_choice" == "3" ]; then
                ip_choice=4
            fi
        fi
    fi
    # 内部约定: 1=IPv4优先, 2=IPv6优先, 3=双栈, 4=优选域名
    local use_opt_domain=0
    if [ "$ip_choice" == "4" ]; then
        use_opt_domain=1
    fi

    echo -e "\n${YELLOW}=== 自定义节点命名 ===${NC}"
    echo -e "${GREEN}留空则自动使用机房归属 (ISP-City-CC) 作为节点前缀${NC}"
    read -p "请输入自定义节点名称前缀 (留空 = 自动获取): " custom_tag || { echo ""; return; }

    local node_tag=""
    local node_tag_source=""
    if [ -n "$custom_tag" ]; then
        node_tag=$(echo "$custom_tag" | sed -e 's/ /%20/g' -e 's/,/%2C/g')
        node_tag_source="手动输入"
    else
        local isp
        isp=$(curl -${ips} -s --connect-timeout 3 https://speed.cloudflare.com/meta 2>/dev/null | awk -F\" '{print $26"-"$18"-"$30}' | sed -e 's/ /_/g')
        node_tag=$(echo "$isp" | sed -e 's/_/%20/g' -e 's/,/%2C/g')
        if [[ -z "$node_tag" || "$node_tag" == "--" || "$node_tag" == "-" ]]; then
            node_tag="Suoha_Node"
            node_tag_source="自动获取失败，使用默认前缀"
        else
            node_tag_source="自动获取机房归属"
        fi
    fi

    # ============ 8. 生成全协议节点链接、订阅文件与重启参数 ============
    render_nodes_and_outputs

    show_progress 100 "全部协议部署完成！"
    sleep 0.6
    show_nodes_info
}

# 重启已安装的全部代理服务：先停旧进程，再按 /opt/suoha_quick/restart.env 记录的参数拉起
# 参数: quiet=1 时供管理功能内部调用 (不切屏、不等待按键)
function restart_all_services() {
    local quiet="${1:-0}"
    if [ "$quiet" != "1" ]; then
        clear
        echo -e "${CYAN}==================================================================${NC}"
        echo -e "${GREEN}   重启全部代理服务${NC}"
        echo -e "${CYAN}==================================================================${NC}"
    fi

    if [ ! -f /opt/suoha_quick/restart.env ]; then
        echo -e "${RED}未找到 /opt/suoha_quick/restart.env，请先执行一次「1. 安装/重装」。${NC}"
        if [ "$quiet" != "1" ]; then
            pause_any_key
        fi
        return 1
    fi

    # 读取记录（只取白名单变量，避免任意代码执行）
    local VPS_MODE NAT_SUB_PORT
    local TUNNEL_MODE CUSTOM_ARGO_DOMAIN ARGO_DOMAIN IP_CHOICE IPS
    local PORT_ARGO_ENTRY PORT_ARGO_VL PORT_ARGO_TR PORT_REALITY PORT_ANYTLS PORT_HY2 PORT_TUIC
    local PORT_SNELL PORT_SS_V6 PORT_REL_GRPC PORT_NAIVE PORT_JUICITY PORT_BROOK PORT_MIERU PORT_SUDOKU
    local SUB_PORT SUB_TOKEN PASSWORD_ALL UUID MIERU_USER
    local NAIVE_SUPPORTED SNELL_INSTALLED JUICITY_OK BROOK_OK MIERU_OK SUDOKU_OK
    local DISABLED_PROTOCOLS
    DISABLED_PROTOCOLS=""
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
            JUICITY_OK) JUICITY_OK="$v" ;;
            BROOK_OK) BROOK_OK="$v" ;;
            MIERU_OK) MIERU_OK="$v" ;;
            SUDOKU_OK) SUDOKU_OK="$v" ;;
            DISABLED_PROTOCOLS) DISABLED_PROTOCOLS="$v" ;;
        esac
    done < /opt/suoha_quick/restart.env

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

    local dir="/opt/suoha_quick"
    local failed=0
    local started=0

    # ---- Sing-box 主力 ----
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

    # ---- Argo 路径分流器 ----
    if [ $argo_enabled -eq 1 ] && [ -x "$(command -v python3)" ] && [ -f "$dir/argo_router.py" ]; then
        show_progress 45 "正在重启 Argo 路径分流器..."
        nohup python3 "$dir/argo_router.py" >/dev/null 2>&1 &
        echo $! > "$dir/argo_router.pid"
        sleep 0.3
        started=$((started+1))
    fi

    # ---- cloudflared 隧道 ----
    if [ $argo_enabled -eq 1 ] && [ -x "$dir/cloudflared-linux" ]; then
        show_progress 55 "正在重启 Cloudflare Argo 隧道..."
        if [ "$TUNNEL_MODE" == "2" ]; then
            local has_systemd=0
            if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
                has_systemd=1
            fi
            if [ $has_systemd -eq 1 ] && [ -f /etc/systemd/system/cloudflared.service ]; then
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
            /opt/suoha_quick/cloudflared-linux tunnel --url "http://127.0.0.1:${PORT_ARGO_ENTRY}" --no-autoupdate --edge-ip-version "$IPS" --protocol http2 > /opt/suoha_quick/argo_main.log 2>&1 &
            echo $! > /opt/suoha_quick/cf_main.pid
            sleep 2
        fi
        started=$((started+1))
    fi

    # ---- Snell 双栈 ----
    if ! is_protocol_disabled snell && [ -x "$dir/snell-server" ] && [ -f "$dir/snell.conf" ]; then
        show_progress 65 "正在重启 Snell 双栈进程..."
        nohup "$dir/snell-server" -c "$dir/snell.conf" >"$dir/snell.log" 2>&1 &
        local snell_pid=$!
        echo $snell_pid > "$dir/snell.pid"
        sleep 0.4
        if ! kill -0 "$snell_pid" 2>/dev/null; then
            # 兼容仅 IPv4 环境，改监听 0.0.0.0 再试一次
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

    # ---- Juicity ----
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

    # ---- Brook ----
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

    # ---- Mieru (mita) ----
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
    # 仅当使用系统包安装的 mita (非 /opt 独立二进制) 时才走 systemd unit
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

    # ---- Sudoku ----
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

    # ---- 订阅 HTTP 服务 ----
    if [ -n "$SUB_PORT" ] && [ -d /var/www/suoha_sub ]; then
        show_progress 95 "正在重启订阅 HTTP 服务..."
        start_sub_server "/var/www/suoha_sub" "$SUB_PORT"
        started=$((started+1))
    fi

    show_progress 100 "重启完成！已启动 ${started} 个服务，失败 ${failed} 个。"
    echo ""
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

function main_menu() {
    while true; do
        clear
        echo -e "${CYAN}==================================================================${NC}"
        echo -e "${GREEN}   一键全协议梭哈部署管理脚本 (14协议 + Sing-box + Argo)${NC}"
        echo -e "${CYAN}   脚本版本: ${SCRIPT_VERSION}${NC}"
        echo -e "${CYAN}==================================================================${NC}"
        echo -e "  1. ${GREEN}安装/重装${NC}"
        echo -e "  2. ${GREEN}查看节点及订阅${NC}"
        echo -e "  3. ${GREEN}重启全部代理服务${NC}"
        echo -e "  4. ${GREEN}更换全部代理端口${NC}"
        echo -e "  5. ${GREEN}修改单个协议端口${NC}"
        echo -e "  6. ${GREEN}更换UUID/密码/订阅路径端口${NC}"
        echo -e "  7. ${GREEN}更新内核${NC}"
        echo -e "  8. ${GREEN}协议管理(删除/恢复某个协议)${NC}"
        echo -e "  9. ${GREEN}查看运行日志${NC}"
        echo -e " 10. ${GREEN}BBR加速(开启/关闭/查看)${NC}"
        echo -e " 11. ${RED}完全卸载${NC}"
        echo -e "  0. ${YELLOW}退出脚本${NC}"
        echo -e "${CYAN}==================================================================${NC}"
        read -p "请输入选项 [0-11]: " menu_choice || { echo ""; exit 0; }
        case "$menu_choice" in
            1) quicktunnel_all_in_one ;;
            2) show_nodes_info ;;
            3) restart_all_services ;;
            4) feature_change_all_ports ;;
            5) feature_change_single_port ;;
            6) feature_rotate_credentials ;;
            7) feature_update_kernels ;;
            8) feature_protocol_management ;;
            9) feature_view_logs ;;
            10) feature_bbr_menu ;;
            11)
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
