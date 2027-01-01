## 一键运行命令

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/niubuniu/allinone-proxy/refs/heads/main/allinone.sh)
```

安装完成后自动创建快速启动命令 `aio`：直接运行 `aio` 打开主菜单，`aio nodes` 查看节点，`aio uninstall` 完全卸载。

---

## 主菜单与管理功能

主菜单采用现代化分组卡片布局：顶部显示脚本标题与当前版本号，并实时显示安装状态（已安装 / 未安装）和开机自启状态（systemd / OpenRC / cron / rc.local / 未配置）；功能项按「部署与连接」「端口与配置」「运维与更新」分区展示，保留原有 `1–14` 与 `0` 的编号和顺序不变。

| 菜单 | 功能 | 说明 |
| --- | --- | --- |
| `1` | 安装/重装 | 选择独立 IP / NAT 模式、Argo 临时/固定隧道、本地入口端口、IP 类型与节点前缀（节点前缀留空时自动使用本机主机名 `hostname`），自动下载并启动全部组件；安装前会检查 VPS 已有服务占用的 TCP/UDP 端口并自动避让，避免冲突；安装完成后自动创建快速启动命令 `aio`（软链到当前脚本，在线运行时安装到 `/usr/local/bin/allinone` 并软链 `/usr/local/bin/aio`） |
| `2` | 查看节点及订阅 | 输出 `/opt/allinone_quick/v2ray.txt`（含节点状态、通用链接、订阅地址与排障提示） |
| `3` | 重启全部代理服务 | 按 `/opt/allinone_quick/restart.env` 白名单参数重新拉起全部已启用服务，并同步刷新开机自启配置 |
| `4` | 更换全部代理端口 | 重新分配直连端口段与 Argo 本地入口组，自动避开现有订阅端口并放行防火墙（订阅端口与随机路径请在菜单 `6` 更换） |
| `5` | 修改单个协议端口 | 支持 12 个协议 + Argo 入口组，自动校验范围与端口冲突（订阅服务端口请在菜单 `6` 更换） |
| `6` | 更换UUID/密码/订阅路径端口 | 二级菜单可按序号单独或全部轮换：UUID、通用密码、Shadowsocks IPv6 密码、Snell PSK、Reality 密钥/ShortID、派生路径/用户名、订阅随机安全路径（`7`）、本机订阅端口（`8`），`9` 为全部轮换 |
| `7` | 更新内核 | 全部或单独更新 sing-box / cloudflared / Snell / Juicity / Brook / Mita / Sudoku，临时下载校验、保留 `.bak` 后原子替换并重启；GitHub 资源直连失败时自动切换公用 GitHub 代理重试，失败会显示 curl 退出码、HTTP 状态与原因，大文件中途断开可自动断点续传 |
| `8` | 协议管理(删除/恢复某个协议) | 停用 / 恢复指定协议，自动同步 sing-box 入站、独立服务、节点链接、订阅与重启项；状态持久化到 `DISABLED_PROTOCOLS` |
| `9` | 修改节点前缀 | 自定义节点名称前缀或输入 `auto` 使用本机主机名（`hostname`，获取失败回退 `Allinone_Node`）；保存到 `restart.env` 并重新生成 `nodes.txt`、`clash.yaml`、`surge.conf`、`v2ray.txt` 与静态订阅，不重启代理服务，修改后重新导入订阅即可 |
| `10` | 自定义优选域名及IP | 查看、添加、修改或删除单个优选域名 / 优选 IP（IPv4/IPv6），支持恢复默认列表；配置持久化到 `/opt/allinone_quick/opt_targets.conf`，每项生成 Argo VLESS/Trojan 优选节点各 1 个，修改后自动重新生成节点列表、`v2ray.txt` 与静态订阅，不重启代理服务 |
| `11` | 查看运行日志 | 查看各服务日志（含 `autostart.log` 汇总）、服务进程与端口监听状态、订阅文件状态、开机自启状态 |
| `12` | BBR加速(开启/关闭/查看) | 开启（BBR + fq + 4K 调优）、关闭（切回 `cubic + fq_codel` 并更新持久化文件）、查看当前 sysctl 状态 |
| `13` | 更新脚本 | 从 `https://raw.githubusercontent.com/niubuniu/allinone-proxy/refs/heads/main/allinone.sh` 获取最新脚本（直连失败自动切换 9 个公用 GitHub 代理），校验 shebang、`bash -n` 语法与 12 位版本号；显示新旧版本差异提示（远程版本更低或相同时需确认覆盖），备份旧脚本为 `.bak` 后原子替换并重新载入新版本主菜单；主菜单会自动检测 GitHub 版本，远程版本更高时菜单 `13` 在同一行显示“可更新版本YYYYMMDDXXXX”提示（文字绿色，中间分隔符 `·` 红色） |
| `14` | 完全卸载 | 停止全部进程并清理 `/opt/allinone_quick`、订阅目录、端口记录、调优文件、cloudflared 配置、开机自启入口、`/usr/local/bin/aio` 等 |
| `0` | 退出脚本 | 退出交互菜单（不停止已运行服务） |

> **说明**：
> * 所有管理操作在应用配置后统一执行「渲染配置 → 写入 `restart.env` → 重启服务 → 刷新状态 → 重生成节点与订阅」。
> * 安装前端口预检：先识别并排除本脚本自身旧部署进程，再检查 `ss`（缺失时回退 `/proc/net`）中其他服务占用的 TCP/UDP 监听端口；NAT 订阅端口与 Argo 本地入口组冲突时会拒绝并提示更换，直连端口段（12 个连续端口）与订阅端口会自动避开已占用端口，预检失败会在停止旧服务前中止。
> * 安装与更新内核时，从 GitHub 下载的 release 二进制及 API 查询均优先直连；直连失败会自动依次尝试多个公用 GitHub 代理，并校验文件类型/完整性（ELF、tar.gz、zip、deb、JSON），HTML 错误页仅匹配文件开头（去除 BOM 与前导空白后），避免误判内嵌 HTML 的大型二进制。`cloudflared` 在 GitHub 直连与全部代理失败后，还会依次尝试 Cloudflare 官方软件源（`pkg.cloudflare.com` `.deb`，SHA256 校验并提取静态 ELF）和 SourceForge 镜像；失败时输出具体原因。
> * **纯 IPv6 / 隧道 IPv4 主机加速**：脚本会识别默认 IPv4 路由是否走 `wg*`、`tun*`、`warp*` 等隧道网卡；无原生 IPv4 的纯 IPv6 VPS（含通过 WARP 等提供 IPv4 出站的情况）不会把隧道 IPv4 当作节点 IPv4，并自动将 `cloudflared` 的 `--edge-ip-version` 设为 `6`。同时 Sing-box 配置会写入 `dns.servers=[{"type":"local","tag":"local"}]` 与 `route.default_domain_resolver={server:"local",strategy:"prefer_ipv6"}`，让双栈域名优先走原生 IPv6，避免掉入慢速隧道 IPv4；双栈主机在 IPv6 优先模式（`IP_CHOICE=2`）下同样启用该解析策略。已有安装在菜单 `3` 重启时会自动修正旧的 `IPS=4`（同步写回 `restart.env` 与 `cloudflared.service`）并给现有 `singbox.json` 补上该解析策略（需要 `jq`）。
> * 固定隧道修改 Argo 本地入口端口后，如 Cloudflare 控制台 Public Hostname 显式填写了回源端口，请同步为新端口。
> * 临时隧道（Quick Tunnel）执行「重启服务」后会重新分配 `trycloudflare.com` 域名，原节点域名不会自动刷新；如 Argo 节点不通，请重新执行菜单 `1`「安装/重装」。
> * **开机自启**：安装完成后自动写入 `/opt/allinone_quick/boot_start.sh`（读取 `/opt/allinone_quick/restart.env` 与 `DISABLED_PROTOCOLS`，按当前启用状态拉起 Sing-box、Argo 分流器、cloudflared 隧道、Snell、Juicity、Brook、Mieru、Sudoku 与订阅 HTTP 服务，并记录日志到 `/opt/allinone_quick/autostart.log`）。优先注册 systemd 服务 `allinone-proxy.service`；无 systemd 时依次使用 OpenRC（`/etc/init.d/allinone-proxy`）、cron `@reboot` 或 `/etc/rc.local`。菜单 `3`、`4`、`5`、`6`、`7`、`8` 应用变更后会自动刷新自启配置；协议管理停用 Mieru 或同时停用两个 Argo 协议时，会同步停用对应的 `mita.service`/`cloudflared.service` 自启。菜单 `11` 的「服务与端口运行状态」会显示开机自启状态；菜单 `9` 修改节点前缀与菜单 `10` 自定义优选域名及IP 都会同步刷新节点与订阅文件并保留自启配置；菜单 `14` 卸载时会清理全部自启入口、启动脚本与快速启动命令 `aio`。临时隧道重启 VPS 后同样会分配新域名，需重新安装刷新节点。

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
| **VLESS-Argo** | WebSocket + 443 TLS (默认域名 + 自定义优选域名/IP + ECH) | 宿主机 IP 被阻断时的应急兜底与 CDN 加速 |
| **Trojan-Argo** | WebSocket + 443 TLS (默认域名 + 自定义优选域名/IP + ECH) | 复用同一条 Argo 隧道，提供双协议冗余备份 |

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
> * `<随机token>` 可在 `/opt/allinone_quick/v2ray.txt`（主菜单 `2`）中直接查看，完整订阅地址已自动输出，直接复制即可。
> * **AnyTLS**、**NaiveProxy**、**Hysteria2**、**TUIC v5** 与 **Juicity** 节点使用脚本自动签发的 `www.bing.com` 自签名证书，生成的链接与 YAML 配置中已默认附加跳过证书验证参数（`insecure=1` / `allow_insecure=1` / `skip-cert-verify: true`），客户端直接导入即可使用。
> * Argo 节点默认的 `443` 端口可根据实际网络环境手动替换为 Cloudflare 支持的其他 TLS 端口（`2053`、`2083`、`2087`、`2096`、`8443`）。
> * 若使用带有外部防火墙/安全组的云服务商（如 AWS、Oracle Cloud、阿里云、腾讯云、GCP），请在控制台安全组放行对应随机端口（或全放行入站 TCP/UDP 流量）；Argo 隧道节点不受入站端口限制。
> * 双栈模式（IP 选择 `3`）会额外输出 IPv6 订阅入口；NAT 模式仅输出 IPv6 直连节点与 Argo 节点。

### 本地持久化文件结构

* **持久订阅目录**：`/var/www/allinone_sub/<随机token>/`
  * `nodes.txt`：当前所有可用节点的明文 URI 连接串
  * `sub.txt`：Base64 编码的通用客户端订阅源
  * `clash.yaml`：适用于 Clash Verge Rev / Mihomo 的完整策略组配置文件（已启用 `ipv6: true`，Argo 节点启用 ECH）
  * `surge.conf`：适用于 Surge 的 Snell v4 双栈节点配置片段
  * `index.html`：空白防目录遍历文件
* **自启与运行状态文件**：`/opt/allinone_quick/boot_start.sh`（开机启动脚本）、`/opt/allinone_quick/autostart.mode`（当前自启方式：`systemd` / `openrc` / `cron` / `rc-local`）、`/opt/allinone_quick/autostart.log`（开机自启启动记录）；systemd 模式下对应 `/etc/systemd/system/allinone-proxy.service`。
* **自定义优选目标**：`/opt/allinone_quick/opt_targets.conf`，每行格式 `类型|地址|显示名`（`domain` 为优选域名，`ip` 为优选 IPv4/IPv6）；首次安装/渲染自动写入默认 5 个优选域名，可经主菜单 `10` 添加、修改、删除单项或恢复默认。

### 源码维护与版本快照

* **修改前快照**：每次修改 `proxy\allinone.sh` 前，先将修改前的脚本原样复制为 `proxy\allinone_YYYYMMDD_HHMMSS.sh`，便于随时回滚。
* **修改后快照**：每次修改完成后生成与当前 `allinone.sh` 字节完全一致的新快照，并记录 SHA256。
* **版本号**：`SCRIPT_VERSION` 采用 12 位 `YYYYMMDD` + 4 位序号，主菜单顶部显示当前版本号；菜单 `13` 更新脚本时按该版本号比较新旧版本。
* **提交与发布前校验**：使用 ShellCheck（目标 0 error）与 `bash -n` 检查语法，并确认脚本保持 LF 换行、无 BOM。


## 免责声明

本脚本仅供技术研究、网络运维测试及协议学习使用。使用者请严格遵守当地法律法规，切勿用于任何违反法律或危害网络安全的行为。
