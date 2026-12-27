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
SCRIPT_VERSION="202612230002"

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
            if [[ "$input_port" =~ ^[0-9]+$ ]] && [ "$input_port" -ge 1 ] && [ "$input_port" -le 65535 ]; then
                NAT_SUB_PORT="$input_port"
                echo -e "${GREEN}已选择 NAT VPS 模式（仅保留 Argo + IPv6 节点），订阅端口设为: ${NAT_SUB_PORT}${NC}\n"
                sleep 0.5
                break
            fi
            echo -e "${RED}端口无效！请输入 1 到 65535 之间的数字端口。${NC}"
        done
    else
        VPS_MODE="1"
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
    if [[ -z "$port" || ! "$port" =~ ^[0-9]+$ || "$port" -lt 21000 || "$port" -gt 24900 ]]; then
        port=$((RANDOM%3900+21000))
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
    if [[ -z "$port" || ! "$port" =~ ^[0-9]+$ || "$port" -lt 25000 ]]; then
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
    if ! [[ "$port_argo_entry" =~ ^[0-9]+$ ]] || [ "$port_argo_entry" -lt 1 ] || [ "$port_argo_entry" -gt 65000 ]; then
        echo -e "${RED}端口输入错误，将自动使用默认端口 8880${NC}"
        port_argo_entry=8880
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
    local arch_sb=""
    local arch_cf=""
    local arch_snell=""
    local arch_juicity=""
    local arch_brook=""
    local arch_mita=""
    local arch_sudoku=""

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
            echo -e "\n${RED}当前架构 $(uname -m) 暂不支持！${NC}"
            pause_any_key
            return
            ;;
    esac

    show_progress 14 "正在获取官方 Sing-box 稳定版核心..."
    local sb_version
    sb_version=$(curl -s https://api.github.com/repos/SagerNet/sing-box/releases/latest | grep '"tag_name":' | sed -E 's/.*"v([^"]+)".*/\1/')
    if [ -z "$sb_version" ]; then
        sb_version="1.12.12"
    fi

    show_progress 18 "正在下载官方 Sing-box v${sb_version} 主力核心 (含 Naive)..."
    curl -sL "https://github.com/SagerNet/sing-box/releases/download/v${sb_version}/sing-box-${sb_version}-${arch_sb}.tar.gz" -o sb.tar.gz
    tar -xzf sb.tar.gz >/dev/null 2>&1
    mv "sing-box-${sb_version}-${arch_sb}/sing-box" /opt/suoha_quick/sing-box 2>/dev/null
    rm -rf "sing-box-${sb_version}-${arch_sb}" sb.tar.gz

    show_progress 24 "正在下载 Cloudflare Argo 隧道组件..."
    curl -sL "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-${arch_cf}" -o /opt/suoha_quick/cloudflared-linux

    show_progress 30 "正在下载官方 Snell v4.1.1 双栈服务端..."
    curl -sL "https://dl.nssurge.com/snell/snell-server-v4.1.1-${arch_snell}.zip" -o snell.zip
    if [ -s snell.zip ] && unzip -t snell.zip >/dev/null 2>&1; then
        unzip -oq snell.zip -d /opt/suoha_quick/ >/dev/null 2>&1
    fi
    rm -f snell.zip

    show_progress 35 "正在下载 Juicity 服务端..."
    curl -sL "https://github.com/juicity/juicity/releases/latest/download/juicity-${arch_juicity}.zip" -o juicity.zip
    if [ -s juicity.zip ] && unzip -t juicity.zip >/dev/null 2>&1; then
        mkdir -p /opt/suoha_quick/tmp_juicity
        unzip -oq juicity.zip -d /opt/suoha_quick/tmp_juicity >/dev/null 2>&1
        local jbin
        jbin=$(find /opt/suoha_quick/tmp_juicity -type f -name "juicity-server" | head -n 1)
        [ -n "$jbin" ] && mv "$jbin" /opt/suoha_quick/juicity-server
        rm -rf /opt/suoha_quick/tmp_juicity
    fi
    rm -f juicity.zip

    show_progress 40 "正在下载 Brook 服务端..."
    curl -sL "https://github.com/txthinking/brook/releases/latest/download/brook_${arch_brook}" -o /opt/suoha_quick/brook

    show_progress 44 "正在下载并安装 Mieru (mita) 官方服务端..."
    local mita_bin=""
    local mita_systemd=0
    local mieru_arch=""
    case "$(uname -m)" in
        x86_64 | x64 | amd64 ) mieru_arch="amd64" ;;
        i386 | i686 ) mieru_arch="386" ;;
        armv8 | arm64 | aarch64 ) mieru_arch="arm64" ;;
        armv7l ) mieru_arch="armv7" ;;
    esac
    local mita_tar_url=""
    mita_tar_url=$(curl -s "https://api.github.com/repos/enfein/mieru/releases/latest" \
        | grep -oE "https://github\.com/enfein/mieru/releases/download/[^\"]*mieru_[^\"]*_linux_${mieru_arch}\.tar\.gz" \
        | tr -d '"' | head -n 1)
    if [ -n "$mita_tar_url" ]; then
        mkdir -p /opt/suoha_quick/tmp_mita
        curl -sL "$mita_tar_url" -o /opt/suoha_quick/tmp_mita/mieru.tar.gz
        if [ -s /opt/suoha_quick/tmp_mita/mieru.tar.gz ] && tar -xzf /opt/suoha_quick/tmp_mita/mieru.tar.gz -C /opt/suoha_quick/tmp_mita >/dev/null 2>&1; then
            local mbin
            mbin=$(find /opt/suoha_quick/tmp_mita -type f -name "mita" 2>/dev/null | head -n 1)
            if [ -n "$mbin" ]; then
                mv -f "$mbin" /opt/suoha_quick/mita
                chmod +x /opt/suoha_quick/mita
                mita_bin="/opt/suoha_quick/mita"
            fi
        fi
        rm -rf /opt/suoha_quick/tmp_mita
    fi

    # 兜底：若 tar.gz 不可用，再尝试 .deb 包 (Debian/Ubuntu)
    if [ -z "$mita_bin" ]; then
        local mita_deb_url
        mita_deb_url=$(curl -s "https://api.github.com/repos/enfein/mieru/releases/latest" \
            | grep -oE "https://github\.com/enfein/mieru/releases/download/[^\"]*mita_[^\"]*_${arch_mita}\.deb\"" \
            | tr -d '"' | head -n 1)
        if [ -n "$mita_deb_url" ]; then
            mkdir -p /opt/suoha_quick/tmp_mita
            curl -sL "$mita_deb_url" -o /opt/suoha_quick/tmp_mita/mita.deb
            if [ -s /opt/suoha_quick/tmp_mita/mita.deb ]; then
                if command -v dpkg >/dev/null 2>&1 && command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
                    dpkg -i /opt/suoha_quick/tmp_mita/mita.deb >/dev/null 2>&1 || true
                    if command -v mita >/dev/null 2>&1; then
                        mita_bin=$(command -v mita)
                        mita_systemd=1
                    fi
                fi
                if [ -z "$mita_bin" ]; then
                    if command -v dpkg-deb >/dev/null 2>&1; then
                        dpkg-deb -x /opt/suoha_quick/tmp_mita/mita.deb /opt/suoha_quick/tmp_mita/extract >/dev/null 2>&1
                    elif command -v ar >/dev/null 2>&1; then
                        (cd /opt/suoha_quick/tmp_mita && ar x mita.deb && mkdir -p extract && tar -xf data.tar.* -C extract) >/dev/null 2>&1
                    fi
                    local mbin
                    mbin=$(find /opt/suoha_quick/tmp_mita/extract -type f -name "mita" 2>/dev/null | head -n 1)
                    if [ -n "$mbin" ]; then
                        mv -f "$mbin" /opt/suoha_quick/mita
                        chmod +x /opt/suoha_quick/mita
                        mita_bin="/opt/suoha_quick/mita"
                    fi
                fi
            fi
            rm -rf /opt/suoha_quick/tmp_mita
        fi
    fi

    show_progress 47 "正在下载 Sudoku 服务端..."
    local sudoku_url
    sudoku_url=$(curl -s "https://api.github.com/repos/SUDOKU-ASCII/sudoku/releases/latest" | grep -oE "https://github\.com/SUDOKU-ASCII/sudoku/releases/download/[^\"]*${arch_sudoku}[^\"]*" | head -n 1)
    if [ -n "$sudoku_url" ]; then
        if [[ "$sudoku_url" == *.tar.gz ]]; then
            curl -sL "$sudoku_url" -o sudoku.tar.gz
            if [ -s sudoku.tar.gz ] && tar -tzf sudoku.tar.gz >/dev/null 2>&1; then
                mkdir -p /opt/suoha_quick/tmp_sudoku
                tar -xzf sudoku.tar.gz -C /opt/suoha_quick/tmp_sudoku >/dev/null 2>&1
                local sbin
                sbin=$(find /opt/suoha_quick/tmp_sudoku -type f -name "*sudoku*" | head -n 1)
                [ -n "$sbin" ] && mv "$sbin" /opt/suoha_quick/sudoku
                rm -rf /opt/suoha_quick/tmp_sudoku
            fi
            rm -f sudoku.tar.gz
        elif [[ "$sudoku_url" == *.zip ]]; then
            curl -sL "$sudoku_url" -o sudoku.zip
            if [ -s sudoku.zip ] && unzip -t sudoku.zip >/dev/null 2>&1; then
                mkdir -p /opt/suoha_quick/tmp_sudoku
                unzip -oq sudoku.zip -d /opt/suoha_quick/tmp_sudoku >/dev/null 2>&1
                local sbin
                sbin=$(find /opt/suoha_quick/tmp_sudoku -type f -name "*sudoku*" | head -n 1)
                [ -n "$sbin" ] && mv "$sbin" /opt/suoha_quick/sudoku
                rm -rf /opt/suoha_quick/tmp_sudoku
            fi
            rm -f sudoku.zip
        else
            curl -sL "$sudoku_url" -o /opt/suoha_quick/sudoku
        fi
    fi

    chmod +x /opt/suoha_quick/sing-box /opt/suoha_quick/cloudflared-linux 2>/dev/null
    [ -f /opt/suoha_quick/snell-server ] && chmod +x /opt/suoha_quick/snell-server
    [ -f /opt/suoha_quick/juicity-server ] && chmod +x /opt/suoha_quick/juicity-server
    [ -f /opt/suoha_quick/brook ] && chmod +x /opt/suoha_quick/brook
    [ -f /opt/suoha_quick/sudoku ] && chmod +x /opt/suoha_quick/sudoku

    if [ ! -x /opt/suoha_quick/sing-box ] || [ ! -x /opt/suoha_quick/cloudflared-linux ]; then
        echo -e "\n${RED}核心文件下载失败，请检查服务器网络连接（GitHub 访问是否正常）！${NC}"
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
    local naive_supported=1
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

    show_progress 64 "正在启动 Sing-box、Snell、Juicity、Brook、Mieru、Sudoku 守护进程..."
    nohup /opt/suoha_quick/sing-box run -c /opt/suoha_quick/singbox.json >/opt/suoha_quick/singbox.log 2>&1 &
    local sb_pid=$!
    echo $sb_pid > /opt/suoha_quick/singbox.pid

    # 轻量本地 WebSocket 路径分流守护进程 (支持带 ?ed=2048 的 0-RTT WebSocket 请求路径匹配)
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
    nohup python3 /opt/suoha_quick/argo_router.py >/dev/null 2>&1 &
    echo $! > /opt/suoha_quick/argo_router.pid

    # ---- 启动 Snell 双栈监听 ----
    local snell_installed=0
    local snell_status="未安装"

    if [ -x /opt/suoha_quick/snell-server ]; then
        cat > /opt/suoha_quick/snell.conf <<EOF
[snell-server]
listen = ::0:${port_snell}
psk = ${snell_psk}
ipv6 = true
obfs = off
EOF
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
        cat > /opt/suoha_quick/juicity.json <<EOF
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
        cat > /opt/suoha_quick/mieru.json <<EOF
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
        if [ $mita_systemd -eq 1 ] && command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
            systemctl daemon-reload >/dev/null 2>&1 || true
            systemctl enable --now mita >/dev/null 2>&1 || systemctl restart mita >/dev/null 2>&1 || true
        else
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
        cat > /opt/suoha_quick/sudoku.json <<EOF
{
  "mode": "server",
  "local_port": ${port_sudoku},
  "key": "${password_all}",
  "aead": "aes-128-gcm",
  "padding_min": 10,
  "padding_max": 30
}
EOF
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

    # (B) Trojan Argo 节点组 (Clash 启用 ECH)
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

            # (C2) VLESS Reality gRPC 直连节点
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

            # (D) AnyTLS 直连节点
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

            # (E) Hysteria2 直连节点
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

            # (F) TUIC v5 直连节点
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

            # (I) NaiveProxy 直连节点 (由 Sing-box 原生提供)
            if [ $naive_supported -eq 1 ]; then
                local pname_naive="${node_tag}-Naive-Bing${suffix}"
                # NaiveProxy URI: naive+https://user:pass@host:port?padding=true&security=tls&sni=...&insecure=1#name
                # padding 必须为 true/false（原 padding=1 非标准）；security=tls 是 v2rayN
                # FillOutboundTls 生成 tls 块的开关，缺了就会测速 -1
                local uri_naive="naive+https://${naive_user}:${password_all}@${dh}:${port_naive}?padding=true&security=tls&sni=www.bing.com&insecure=1#${pname_naive}"
                echo "$uri_naive" >> /opt/suoha_quick/nodes.txt
                extra_nodes_display+="[NaiveProxy${suffix}] ${uri_naive}\n"
            fi

            # (J) Juicity 直连节点
            if [ $juicity_ok -eq 1 ]; then
                local pname_juicity="${node_tag}-Juicity-Bing${suffix}"
                local uri_juicity="juicity://${uuid}:${password_all}@${dh}:${port_juicity}?congestion_control=bbr&sni=www.bing.com&allow_insecure=1#${pname_juicity}"
                echo "$uri_juicity" >> /opt/suoha_quick/nodes.txt
                extra_nodes_display+="[Juicity${suffix}]    ${uri_juicity}\n"
            fi

            # (K) Brook 直连节点
            if [ $brook_ok -eq 1 ]; then
                local pname_brook="${node_tag}-Brook${suffix}"
                local uri_brook="brook://server?server=${dh}:${port_brook}&password=${password_all}&name=${pname_brook}"
                echo "$uri_brook" >> /opt/suoha_quick/nodes.txt
                extra_nodes_display+="[Brook${suffix}]      ${uri_brook}\n"
            fi

            # (L) Mieru 直连节点 (同步写入 Clash/Mihomo YAML，使用最稳的 HANDSHAKE_STANDARD 模式)
            if [ $mieru_ok -eq 1 ]; then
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
            if [ $sudoku_ok -eq 1 ]; then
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
    if [ -n "$server_ipv6" ]; then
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
    if [ $snell_installed -eq 1 ]; then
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

    local sub_port
    sub_port=$(get_or_create_sub_port)
    local sub_token
    sub_token=$(get_or_create_sub_token)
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

    # 保存重启服务所需的全部参数，供主菜单「重启服务」直接复用
    cat > /opt/suoha_quick/restart.env <<EOF
# auto-generated by $SCRIPT_VERSION, used by restart_all_services()
VPS_MODE=${VPS_MODE}
NAT_SUB_PORT=${NAT_SUB_PORT}
TUNNEL_MODE=${tunnel_mode}
CUSTOM_ARGO_DOMAIN=${custom_argo_domain}
ARGO_DOMAIN=${argo_domain}
IP_CHOICE=${ip_choice}
IPS=${ips}
PORT_ARGO_ENTRY=${port_argo_entry}
PORT_ARGO_VL=${port_argo_vl}
PORT_ARGO_TR=${port_argo_tr}
PORT_REALITY=${port_reality}
PORT_ANYTLS=${port_anytls}
PORT_HY2=${port_hy2}
PORT_TUIC=${port_tuic}
PORT_SNELL=${port_snell}
PORT_SS_V6=${port_ss_v6}
PORT_REL_GRPC=${port_rel_grpc}
PORT_NAIVE=${port_naive}
PORT_JUICITY=${port_juicity}
PORT_BROOK=${port_brook}
PORT_MIERU=${port_mieru}
PORT_SUDOKU=${port_sudoku}
SUB_PORT=${sub_port}
SUB_TOKEN=${sub_token}
PASSWORD_ALL=${password_all}
UUID=${uuid}
MIERU_USER=${mieru_user}
NAIVE_SUPPORTED=${naive_supported}
SNELL_INSTALLED=${snell_installed}
JUICITY_OK=${juicity_ok}
BROOK_OK=${brook_ok}
MIERU_OK=${mieru_ok}
SUDOKU_OK=${sudoku_ok}
EOF

    show_progress 100 "全部协议部署完成！"
    sleep 0.6
    show_nodes_info
}

# 重启已安装的全部代理服务：先停旧进程，再按 /opt/suoha_quick/restart.env 记录的参数拉起
function restart_all_services() {
    clear
    echo -e "${CYAN}==================================================================${NC}"
    echo -e "${GREEN}   重启全部代理服务${NC}"
    echo -e "${CYAN}==================================================================${NC}"

    if [ ! -f /opt/suoha_quick/restart.env ]; then
        echo -e "${RED}未找到 /opt/suoha_quick/restart.env，请先执行一次全新安装。${NC}"
        pause_any_key
        return
    fi

    # 读取记录（只取白名单变量，避免任意代码执行）
    local VPS_MODE NAT_SUB_PORT
    local TUNNEL_MODE CUSTOM_ARGO_DOMAIN ARGO_DOMAIN IP_CHOICE IPS
    local PORT_ARGO_ENTRY PORT_ARGO_VL PORT_ARGO_TR PORT_REALITY PORT_ANYTLS PORT_HY2 PORT_TUIC
    local PORT_SNELL PORT_SS_V6 PORT_REL_GRPC PORT_NAIVE PORT_JUICITY PORT_BROOK PORT_MIERU PORT_SUDOKU
    local SUB_PORT SUB_TOKEN PASSWORD_ALL UUID MIERU_USER
    local NAIVE_SUPPORTED SNELL_INSTALLED JUICITY_OK BROOK_OK MIERU_OK SUDOKU_OK
    while IFS='=' read -r k v; do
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
        esac
    done < /opt/suoha_quick/restart.env

    show_progress 20 "正在停止旧的代理进程..."
    stop_all_services 1

    local dir="/opt/suoha_quick"
    local failed=0
    local started=0

    # ---- Sing-box 主力 ----
    if [ -x "$dir/sing-box" ] && [ -f "$dir/singbox.json" ]; then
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
    if [ -x "$(command -v python3)" ] && [ -f "$dir/argo_router.py" ]; then
        show_progress 45 "正在重启 Argo 路径分流器..."
        nohup python3 "$dir/argo_router.py" >/dev/null 2>&1 &
        echo $! > "$dir/argo_router.pid"
        sleep 0.3
        started=$((started+1))
    fi

    # ---- cloudflared 隧道 ----
    if [ -x "$dir/cloudflared-linux" ]; then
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
    if [ -x "$dir/snell-server" ] && [ -f "$dir/snell.conf" ]; then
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
    if [ -x "$dir/juicity-server" ] && [ -f "$dir/juicity.json" ]; then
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
    if [ -x "$dir/brook" ] && [ -n "$PORT_BROOK" ] && [ -n "$PASSWORD_ALL" ]; then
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
    if [ -n "$mita_bin" ] && [ -f "$dir/mieru.json" ]; then
        show_progress 84 "正在重启 Mieru (mita) 进程..."
        if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ] && systemctl list-unit-files 2>/dev/null | grep -q '^mita\.service'; then
            systemctl daemon-reload >/dev/null 2>&1 || true
            systemctl restart mita >/dev/null 2>&1 || true
        else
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
    if [ -x "$dir/sudoku" ] && [ -f "$dir/sudoku.json" ]; then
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
    if [ $failed -gt 0 ]; then
        echo -e "${RED}有 ${failed} 个服务启动失败，可用「2. 查看节点信息」或查看对应 .log 文件排查。${NC}"
    fi
    echo -e "查看节点信息请输入 2。"
    pause_any_key
}

function main_menu() {
    while true; do
        clear
        echo -e "${CYAN}==================================================================${NC}"
        echo -e "${GREEN}   一键全协议梭哈部署管理脚本 (14协议 + Sing-box + Argo)${NC}"
        echo -e "${CYAN}   脚本版本: ${SCRIPT_VERSION}${NC}"
        echo -e "${CYAN}==================================================================${NC}"
        echo -e "  1. ${GREEN}全新安装 / 重新部署${NC}"
        echo -e "  2. ${GREEN}查看节点信息及订阅地址${NC}"
        echo -e "  3. ${GREEN}重启全部代理服务${NC}"
        echo -e "  4. ${RED}完全卸载清理服务${NC}"
        echo -e "  0. ${YELLOW}退出脚本${NC}"
        echo -e "${CYAN}==================================================================${NC}"
        read -p "请输入选项 [0-4]: " menu_choice
        case "$menu_choice" in
            1) quicktunnel_all_in_one ;;
            2) show_nodes_info ;;
            3) restart_all_services ;;
            4)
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
