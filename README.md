# New-Suoha: 全协议一键梭哈部署脚本 (14协议全栈 + 全链路0-RTT + 4K内核调优 + Sing-box主力 + 单Argo双路径 + Snell双栈 + SS-IPv6)

轻量、极速、开箱即用的全协议代理一键部署与管理脚本（当前脚本版本 `202612270001`）。每次运行前自动清理旧进程与历史残留，前置应用 **1080P / 4K 高码率视频流媒体 TCP & UDP 与全链路 0-RTT 内核级网络调优**，基于 **官方原版 Sing-box 核心** 与 **Cloudflare Argo 隧道（临时隧道 / 固定 Token 隧道）**，结合轻量级异步路径分发器、**Snell v4** 官方双栈服务端及 **Juicity / Brook / Mieru / Sudoku** 独立守护引擎，可在独立 IP 或 NAT VPS 上部署 **14 种主流直连与 CDN 隧道协议**。内置**永久固定订阅端口 + 随机安全路径**托管服务，重新梭哈后客户端无需重新导入，直接刷新订阅即可无缝切换；同时提供更换端口、轮换凭证、BBR 加速、内核更新、日志查看与协议停用/恢复等可视化管理功能。

---

## 致谢与致敬 (Acknowledgments)

本项目基于开源社区优秀成果深度重构与升级，在此特别鸣谢：

- **原版梭哈脚本**：感谢 [jwfst5088/suoha.sh](https://github.com/jwfst5088/suoha.sh) 开拓性的灵感启发与基础实现，经典梭哈模式为轻量化 Argo 部署奠定了极简实用的体验基础。
- **Cloudflare 优选节点提供方**：感谢社区与站长们无私维护并分享的高质量 Cloudflare 优选 CDN 域名（如 `cf.090227.xyz`、`cloudflare.182682.xyz` 等），极大改善了国内到 Cloudflare 边缘网络的延迟与连接质量。
- **底层核心与协议项目**：感谢 [SagerNet/sing-box](https://github.com/SagerNet/sing-box)、[cloudflare/cloudflared](https://github.com/cloudflare/cloudflared)、[Surge Snell](https://kb.nssurge.com/surge-knowledge-base/release-notes/snell)、[juicity/juicity](https://github.com/juicity/juicity)、[txthinking/brook](https://github.com/txthinking/brook)、[enfein/mieru](https://github.com/enfein/mieru) 与 [SUDOKU-ASCII/sudoku](https://github.com/SUDOKU-ASCII/sudoku) 提供的底层核心技术支持。

---

## 核心特性

- **全链路 0-RTT 极速握手加速（VPS 服务端 + 通用订阅 + Clash 订阅全覆盖）**：
  - **WebSocket 0-RTT (`EarlyData 2048`)**：Sing-box 服务端启用 `max_early_data: 2048` 与 `Sec-WebSocket-Protocol` 头部承载；通用 URI 订阅链接自动附加 `?ed=2048`，`clash.yaml` 自动写入 `max-early-data: 2048`，首包即传输有效载荷；
  - **QUIC 0-RTT (`TUIC v5`)**：服务端开启 `zero_rtt_handshake: true`，通用链接自动附加 `reduce_rtt=1`，`clash.yaml` 同步开启 `reduce-rtt: true`；
  - **TCP Fast Open (`TFO 0-RTT`)**：Linux 内核写入 `net.ipv4.tcp_fastopen = 3` 双向开启服务端与客户端支持，Sing-box 入站开启 `tcp_fast_open: true`，通用直连链接附加 `tfo=1`，`clash.yaml` 与 Surge 配置全量开启 `tfo: true`。

- **前置 1080P / 4K 视频流媒体 TCP & UDP 内核级调优**：
  - 部署前自动写入 `/etc/sysctl.d/99-suoha-4k.conf` 并即时生效（卸载时自动清理）；
  - 强制开启 **BBR 拥塞控制 + FQ 公平队列调度**，显著提升跨洋高延迟链路的大码率吞吐与抗丢包能力；
  - **内存自适应读写缓冲窗口**：自动识别 VPS 物理内存（小于 `512MB` 机型启用 `8MB` 安全缓冲防 OOM，大于等于 `512MB` 机型启用 `32MB` 大窗口缓冲），充分喂饱 4K 60fps 视频流的高 BDP 窗口；
  - 针对 **UDP / QUIC**（Hysteria2 / TUIC v5 / Juicity）增大收发队列与 `netdev_max_backlog` 防止突发丢包，关闭 `tcp_slow_start_after_idle` 避免视频暂停恢复播放时降速。

- **交互式管理菜单（主菜单 1–11 + 0 退出）**：
  - `1` 安装/重装、`2` 查看节点及订阅、`3` 重启全部代理服务、`4` 更换全部代理端口（直连端口段 + Argo 本地入口组 + 订阅端口）；
  - `5` 修改单个协议端口（14 项可选，含冲突校验）、`6` 更换UUID与密码（UUID、通用密码、SS 密码、Snell PSK、Reality 密钥与派生路径）；
  - `7` 更新内核（全部或单独更新 sing-box / cloudflared / Snell / Juicity / Brook / Mita / Sudoku，自动备份 `.bak` 并重启）、`8` 协议管理（停用 / 恢复任意协议，自动同步 sing-box 入站、独立进程、节点链接与订阅内容）；
  - `9` 查看运行日志与服务/端口状态、`10` 完全卸载清理服务、`11` BBR 加速（开启 / 关闭 / 查看）；
  - 所有管理操作自动兼容旧版 `restart.env`（缺失字段从 `singbox.json` / `nodes.txt` / `snell.conf` 回读兜底）并持久化到 `/opt/suoha_quick/restart.env`。

- **独立 IP / NAT VPS 双模式**：
  - **独立 IP VPS**：自动探测公网 IPv4 / IPv6，支持 IPv4 优先、IPv6 优先、双栈两套直连节点与优选域名四种选择（双栈选项仅在同时检测到 IPv4 / IPv6 时显示）；
  - **NAT VPS**：仅保留 Argo + IPv6 节点（无公网 IPv6 时仅生成 Argo 节点），订阅端口手动指定且不写回默认端口段，直连端口段与 Argo 入口组会自动避开该端口。

- **多架构与多系统适配**：原生支持 `x86_64`、`arm64`、`armv7l`、`i386` 架构；全面适配 Debian、Ubuntu、CentOS、Fedora 及 Alpine Linux。Alpine 下 `sh` 启动会自动切换/安装 `bash` 并补充 GNU coreutils；无 systemd（OpenRC 等）环境自动使用 `nohup` 后台兜底运行，固定 Argo 隧道同样支持自写 systemd unit 与 nohup 两种方式。

- **自动清理与自动部署（按提示完成少量选择）**：脚本执行时自动清理旧代理进程与缓存文件、自动探测公网 IPv4 / IPv6 双栈环境、自动签发 `www.bing.com` 自签名 TLS 证书与 Reality X25519 密钥对、自动下载并启动全部组件，并自动放行系统防火墙 (`ufw` / `firewalld` / `iptables` / `ip6tables`)；安装时仅需按提示选择 VPS 模式、Argo 隧道模式、本地监听端口、IP 类型与节点前缀（入口端口默认 `8880`，其余选项可直接回车使用默认值）。

- **单 Argo 隧道双路径复用（临时隧道 + 固定 Token 隧道）**：通过内置的轻量级 Python `asyncio` 本地分流守护进程，仅用一条 Argo 隧道即可按路径同时分发 **VLESS-WS** (`/vl-xxx?ed=2048`) 与 **Trojan-WS** (`/tr-xxx?ed=2048`) 双协议；临时隧道内置 HTTP/2 与 QUIC 超时自动切换重连机制；固定隧道通过解码 Token 生成 credentials JSON + `/etc/cloudflared/config.yml` + 自写 systemd unit（无 systemd 时 nohup），可在安装时自定义本地监听端口（默认 `8880`）。节点按 `默认 Argo 域名 + 5 个优选域名`（`cf.090227.xyz`、`cloudflare.182682.xyz`、`saas.sin.fan`、`cf.877774.xyz`、`skk.moe`）矩阵生成 443 TLS 节点，Clash YAML 中 Argo 节点自动启用 ECH（`query-server-name: cloudflare-ech.com`）。

- **14 协议全栈直连矩阵并发**：在单一官方 Sing-box 进程内原生并发监听主力抗封锁协议，并同步拉起 Snell v4、Juicity、Brook、Mieru、Sudoku 独立服务端：
  - **VLESS-Reality-Vision** (`xtls-rprx-vision` + `www.bing.com` 伪装 + `TFO`，主力首选)
  - **VLESS-Reality-gRPC** (`gun` 多路复用 + `www.bing.com` 伪装 + `TFO`)
  - **AnyTLS** (动态 Padding 策略 + 自签 `www.bing.com` + `TFO`)
  - **NaiveProxy** (Sing-box 原生入站 + 自签 `www.bing.com` + `TFO`，输出 `naive+https://` 通用链接)
  - **Hysteria2** (QUIC + `h3` ALPN + 自签 `www.bing.com`)
  - **TUIC v5** (QUIC + BBR + `0-RTT Handshake` + Native UDP Relay)
  - **Snell v4 双栈** (原生 `::0` 双栈监听，独立输出 IPv4 与 IPv6 节点配置，含 `ip-version: ipv6` 与 `tfo: true`)
  - **Shadowsocks IPv6** (`aes-128-gcm` + `TFO`，自动探测 IPv6 输出原生直连节点)
  - **Mieru (mita)** (优先下载官方静态 `tar.gz` 独立运行，Alpine / 无 systemd 环境可用；Debian / Ubuntu + systemd 下自动回退官方 `.deb` 与 `systemd` 服务；原生写入 `clash.yaml`，采用 `TCP` + `MULTIPLEXING_LOW` + `HANDSHAKE_STANDARD`)
  - **Sudoku** (AEAD `aes-128-gcm` + 动态 Padding，原生写入 `clash.yaml` 适配 Mihomo 内核)
  - **Juicity** (QUIC + BBR + 自签 `www.bing.com`，输出 `juicity://` 通用链接)
  - **Brook** (轻量级单文件服务端，输出 `brook://` 通用链接)
  - *(注：XHTTP 入站节点已暂时屏蔽，待官方 Sing-box 稳定版原生完善后同步开放)*

- **永久固定订阅端口（免重复导入）**：
  - 首次运行自动分配并持久化记录直连端口段（`/etc/suoha_base_port`）；独立 IP 模式下订阅端口记录于 `/etc/suoha_sub_port`，NAT 模式下由安装时手动指定并写入 `restart.env` 的 `NAT_SUB_PORT`（不写回系统端口文件）；
  - 随机安全访问路径保存于 `/etc/suoha_sub_token`，静态订阅文件集中托管于 `/var/www/suoha_sub/<随机token>/`（含 index.html 防目录遍历）；
  - 重新执行脚本刷新节点、修改配置或重启服务后，**客户端无需重新导入链接，直接点击“更新订阅”即可自动刷新最新节点**；更换订阅端口或轮换凭证时会自动重生成节点与订阅并提示重新导入。

---

## 一键运行命令

登录 VPS 终端（支持 root 用户），执行以下命令即可启动交互菜单：

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/a6216abcd/newsuoha.sh/refs/heads/main/suoha.sh)"

```

如果系统未预装 `curl`，可使用 `wget` 代替：

```bash
bash -c "$(wget -qO- https://raw.githubusercontent.com/a6216abcd/newsuoha.sh/refs/heads/main/suoha.sh)"

```

本合并版脚本（`sh.sh`）上传到服务器后可直接运行（Alpine 等仅自带 `sh` 的系统会自动检测并切换到 `bash`，缺失时自动安装）：

```bash
chmod +x /home/frog/sh.sh
sh /home/frog/sh.sh
```

也支持快捷参数：

```bash
bash /home/frog/sh.sh nodes      # 直接查看节点信息
bash /home/frog/sh.sh uninstall  # 一键完全卸载（等同于菜单 10）
```

---

部署完成后，所有内核调优状态、节点链接、Snell 配置及客户端订阅信息均保存在 `/opt/suoha_quick/v2ray.txt`，随时可通过主菜单 `2` 或以下命令再次查看：

```bash
cat /opt/suoha_quick/v2ray.txt

```

---

## 主菜单与管理功能

| 菜单 | 功能 | 说明 |
| --- | --- | --- |
| `1` | 安装/重装 | 选择独立 IP / NAT 模式、Argo 临时/固定隧道、本地入口端口、IP 类型与节点前缀，自动下载并启动全部组件 |
| `2` | 查看节点及订阅 | 输出 `/opt/suoha_quick/v2ray.txt`（含节点状态、通用链接、订阅地址与排障提示） |
| `3` | 重启全部代理服务 | 按 `/opt/suoha_quick/restart.env` 白名单参数重新拉起全部已启用服务 |
| `4` | 更换全部代理端口 | 重新分配直连端口段、Argo 本地入口组与订阅端口，自动避开 NAT 订阅端口并放行防火墙 |
| `5` | 修改单个协议端口 | 支持 12 个协议 + Argo 入口组 + 订阅服务端口，自动校验范围与端口冲突 |
| `6` | 更换UUID与密码 | 同时轮换 UUID、通用密码、SS 密码、Snell PSK、Reality 密钥/ShortID 及派生路径/用户名 |
| `7` | 更新内核 | 全部或单独更新 sing-box / cloudflared / Snell / Juicity / Brook / Mita / Sudoku，临时下载校验、保留 `.bak` 后原子替换并重启 |
| `8` | 协议管理 | 停用 / 恢复指定协议，自动同步 sing-box 入站、独立服务、节点链接、订阅与重启项；状态持久化到 `DISABLED_PROTOCOLS` |
| `9` | 查看运行日志 | 查看各服务日志、日志汇总、服务进程与端口监听状态、订阅文件状态 |
| `10` | 完全卸载清理服务 | 停止全部进程并清理 `/opt/suoha_quick`、订阅目录、端口记录、调优文件、cloudflared 配置等 |
| `11` | BBR 加速 | 开启（BBR + fq + 4K 调优）、关闭（切回 `cubic + fq_codel` 并更新持久化文件）、查看当前 sysctl 状态 |
| `0` | 退出脚本 | 退出交互菜单（不停止已运行服务） |

> **说明**：
> * 所有管理操作在应用配置后统一执行「渲染配置 → 写入 `restart.env` → 重启服务 → 刷新状态 → 重生成节点与订阅」。
> * 固定隧道修改 Argo 本地入口端口后，如 Cloudflare 控制台 Public Hostname 显式填写了回源端口，请同步为新端口。
> * 临时隧道（Quick Tunnel）执行「重启服务」后会重新分配 `trycloudflare.com` 域名，原节点域名不会自动刷新；如 Argo 节点不通，请重新执行菜单 `1`「安装/重装」。

---

## 支持协议一览

| 协议类型 | 传输层 / 伪装特性 | 适用场景 |
| --- | --- | --- |
| **VLESS-Reality-Vision** | TCP + `xtls-rprx-vision` + Reality (`www.bing.com`) | 晚高峰主力直连、4K 秒开、高抗封锁 |
| **VLESS-Reality-gRPC** | gRPC (`gun`) + Reality (`www.bing.com`) | 适配需要多路复用或特定网络环境的客户端 |
| **AnyTLS** | TLS (`www.bing.com` 自签) + 动态 Padding 策略 | 新一代抗特征检测协议，适配 Mihomo / Sing-box |
| **NaiveProxy** | Sing-box 原生入站 + TLS (`www.bing.com` 自签) + HTTP/2 Padding | 输出 `naive+https://` 链接，适配 Sing-box / v2rayN 系客户端 |
| **Hysteria2** | QUIC + `h3` + TLS (`www.bing.com` 自签) | 高丢包、跨洲际长距离物理链路 4K 提速 |
| **TUIC v5** | QUIC + BBR + Native UDP Relay + `0-RTT Handshake` | 低延迟 UDP 转发、游戏与实时音视频 |
| **Snell v4 双栈** | 原生 Snell v4 (`ipv6 = true`，独立输出 v4/v6 节点) | Surge、Clash Verge Rev、Mihomo 专属协议 |
| **Shadowsocks IPv6** | `aes-128-gcm` (监听 `::`，IPv6 节点输出 + TFO) | 轻量级原生加密、纯 IPv6 线路直连备用 |
| **Juicity** | QUIC + BBR + TLS (`www.bing.com` 自签) | 输出 `juicity://` 链接，独立守护进程提供备用直连 |
| **Brook** | 轻量级单文件服务端 | 输出 `brook://` 链接，极简协议直连备用 |
| **Mieru (mita)** | TCP + `MULTIPLEXING_LOW` + `HANDSHAKE_STANDARD` | 写入 `clash.yaml`，独立守护进程，抗主动探测 |
| **Sudoku** | `aes-128-gcm` + 动态 Padding (`padding-min/max`) | 写入 `clash.yaml`（Mihomo 内核），独立守护进程 |
| **VLESS-Argo** | WebSocket + 443 TLS (默认域名 + 5 优选域名 + ECH) | 宿主机 IP 被阻断时的应急兜底与 CDN 加速 |
| **Trojan-Argo** | WebSocket + 443 TLS (默认域名 + 5 优选域名 + ECH) | 复用同一条 Argo 隧道，提供双协议冗余备份 |

---

## 节点与订阅导入说明

| 导入目标 | 说明 | 示例格式 / 路径 |
| --- | --- | --- |
| **通用订阅 (v2rayN / NekoBox / Shadowrocket / Karing)** | 复制输出的通用订阅 URL 直接粘贴添加订阅 | `http://<VPS_IP>:<固定端口>/<随机token>/sub.txt` |
| **应用协议快速导入** | 复制并导入 `sub://` 深度链接快速调起客户端 | `sub://http://<VPS_IP>:<固定端口>/<随机token>/sub.txt` |
| **Clash Verge Rev / Mihomo 一键配置** | 在浏览器中打开或导入配置链接直接拉取策略组 | `clash://install-config?url=http://<VPS_IP>:<固定端口>/<随机token>/clash.yaml` |
| **Clash / Mihomo 原始配置文件直链** | 浏览器直接下载或作为远程配置链接输入 | `http://<VPS_IP>:<固定端口>/<随机token>/clash.yaml` |
| **Snell 双栈专属配置** | 终端直接输出标准 Surge 节点格式，同步写入 `clash.yaml` | `节点名 = snell, <IP>, <端口>, psk=..., version=4, reuse=true, tfo=true` |
| **单节点手动导入** | 支持独立复制导入各类通用 URI 链接 | `vless://...`、`trojan://...`、`anytls://...`、`hysteria2://...`、`tuic://...`、`naive+https://...`、`juicity://...`、`brook://...`、`ss://...` |

> **提示**：
> * `<随机token>` 可在 `/opt/suoha_quick/v2ray.txt`（主菜单 `2`）中直接查看，完整订阅地址已自动输出，直接复制即可。
> * **AnyTLS**、**NaiveProxy**、**Hysteria2**、**TUIC v5** 与 **Juicity** 节点使用脚本自动签发的 `www.bing.com` 自签名证书，生成的链接与 YAML 配置中已默认附加跳过证书验证参数（`insecure=1` / `allow_insecure=1` / `skip-cert-verify: true`），客户端直接导入即可使用。
> * Argo 节点默认的 `443` 端口可根据实际网络环境手动替换为 Cloudflare 支持的其他 TLS 端口（`2053`、`2083`、`2087`、`2096`、`8443`）。
> * 若使用带有外部防火墙/安全组的云服务商（如 AWS、Oracle Cloud、阿里云、腾讯云、GCP），请在控制台安全组放行对应随机端口（或全放行入站 TCP/UDP 流量）；Argo 隧道节点不受入站端口限制。
> * 双栈模式（IP 选择 `3`）会额外输出 IPv6 订阅入口；NAT 模式仅输出 IPv6 直连节点与 Argo 节点。

### 本地持久化文件结构

* **持久订阅目录**：`/var/www/suoha_sub/<随机token>/`
  * `nodes.txt`：当前所有可用节点的明文 URI 连接串
  * `sub.txt`：Base64 编码的通用客户端订阅源
  * `clash.yaml`：适用于 Clash Verge Rev / Mihomo 的完整策略组配置文件（已启用 `ipv6: true`，Argo 节点启用 ECH）
  * `surge.conf`：适用于 Surge 的 Snell v4 双栈节点配置片段
  * `index.html`：空白防目录遍历文件

* **内核网络调优配置**：`/etc/sysctl.d/99-suoha-4k.conf`
* **直连端口段记录**：`/etc/suoha_base_port`
* **订阅端口记录**：`/etc/suoha_sub_port`（NAT 模式下以 `restart.env` 的 `NAT_SUB_PORT` 为准，不写回）
* **订阅随机路径记录**：`/etc/suoha_sub_token`
* **固定隧道配置**：`/etc/cloudflared/config.yml` 与 `/etc/cloudflared/credentials/<tunnel-id>.json`（仅固定 Token 隧道模式）
* **运行主目录**：`/opt/suoha_quick/`
  * `sing-box` & `singbox.json`：官方 Sing-box 主力二进制文件与全协议配置文件
  * `cloudflared-linux`：Cloudflare Argo 隧道组件
  * `argo_router.py`：本地轻量级异步 WebSocket 路径分流守护脚本
  * `snell-server` & `snell.conf`：官方 Snell v4 双栈服务端与配置文件
  * `juicity-server` & `juicity.json`：Juicity 服务端与配置
  * `brook`、`mita` & `mieru.json`、`sudoku` & `sudoku.json`：Brook / Mieru / Sudoku 独立服务端与配置
  * `cert/bing.crt` & `cert/bing.key`：自动签发的 `www.bing.com` TLS 证书与私钥
  * `v2ray.txt`：完整的节点信息、参数说明与客户端导入链接汇总
  * `restart.env`：重启与管理功能共用的持久化参数（`chmod 600`，包含端口、凭证、派生路径、节点前缀与 `DISABLED_PROTOCOLS` 等）
  * `*.log`、`*.pid`：各服务运行日志与 PID 记录（主菜单 `9` 可查看）
  * `*.bak`：更新内核时保留的旧版二进制备份

---

## 免责声明

本脚本仅供技术研究、网络运维测试及协议学习使用。使用者请严格遵守当地法律法规，切勿用于任何违反法律或危害网络安全的行为。
