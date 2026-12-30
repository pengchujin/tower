# 待办与待验证

## 外部审计遗留（2026-12-09）

修复见 HANDOFF「外部审计修复」（`cb7619b`）。

### 待真机验收

- [ ] 局域网订阅：热点、绑定 Wi-Fi、多连接、慢客户端、停止时断开在途连接；外部设备拉取时塔台界面不卡。
- [ ] 一键导入：前后台来回切换、端口被占用时回退、大配置完整传完并正常关闭。
- [ ] 导出的二维码 PNG（4 模块白边）能扫出；设置页内存二维码；分享中切后台不误删文件；`.complete` 文件保护。
- [ ] 刷新几份订阅（真机改为边下边计数），流量和到期时间显示正确。
- [ ] 规则方案完整文本编辑：大文本滚动、行号与代码对齐、光标移动时高亮行号跟随；VoiceOver 读全屏预览；导出页长列表滚动；「目前会走…」出现时机。
- [ ] 编辑自建节点只改名字后保存，节点照常可用。

### 等用户决定

- [x] Loon 非 Reality 的 TLS 节点也从 `tls-name` 改用 `sni`（2026-12-11，见 HANDOFF「mieru、Loon Tailscale、Loon `sni`」）。
- [ ] 在线订阅上限保持 16 MB，还是与本地导入统一为 8 MB（`maximumResponseBytes`）。

### 这轮没做

- [ ] 缺陷（漏分派）：sing-box DNS 策略（`action: resolve` 排在代理规则之前、默认 IPv6 与其他客户端不一致、`http_clients.detour` 可能指向 DIRECT、Reality `utls.fingerprint` 未校验）；Egern 忽略 DNS / IPv6 设置并写无效的 `skip_tls_verify` / `udp_relay`；Loon、QuanX 未写用户的加密 DNS，QuanX 关闭 IPv6 时未写 `no-ipv6`。
- [ ] 文案：一键导入写「请在 3 分钟内切换」，iOS 后台实际约 30 秒（`ExportView.swift`）。
- [ ] 二维码超过 2,331 字节时降低纠错等级；添加面板同时粘贴订阅地址和节点链接时丢掉订阅地址；扫码页回前台无条件重启。
- [ ] 编辑器设了不折行但长行仍会折，折出的每段重复显示行号（改动前就有）。
- [ ] 新导入格式：完整 Surge / Loon `[Proxy]` 全协议、sing-box JSON 节点与规则、QuanX `[server_local]`、SIP008、Base64 包裹的 YAML / INI、YAML 锚点和多行 flow；`containsNodeScheme` 补 `hy://`；`profile-update-interval`。
- [ ] 新导入方式：`tower://` Scheme、「用塔台打开」与从文件导入、相册扫码、iPad / Mac 拖拽；局域网 `Profile-Title` / `ETag`；配置预览搜索与段落跳转；切网后更新局域网地址；Mac App Nap、复制订阅回退到回环、导入失败提示。
- [ ] 新协议字段：pqv、ech、uot、smux、dialer-proxy、packet-encoding、port-hopping-interval，Hysteria 2 带宽导出，naive（mieru 已于 2026-12-11 做；「Clash」App 1.0.22 正式版 2026-12-27 已支持，见「上游更新」12-27 分拣；Stash TF 2026-12-20 也支持，等正式版）。
- [ ] 架构与性能：从 `AppModel` 拆出 `NodeDiagnosticsStore` 和后台 `PersistenceWriter`（写盘仍在主线程）、`probeRule` 移到后台、`ClientPicker` / `ClientFilterView` 滚动 PreferenceKey、`NodeSelection` 索引、内存警告与 `ConfigurationCache` 上限、`NodeLatencyService` 队列与取消、`CloudSyncStore` 协同、`CardSwipeRow` 双份渲染、生成器重复计算、编辑器初始化的全文正则。

## App Store 搜索元数据（2026-11-16）

成稿在 [APP-STORE](APP-STORE.md#搜索字段)。2026-11-16 iOS / Mac 1.0.31 都在等审核，只能改宣传文本：已把 1.0.30 和 1.0.31 两端的简体宣传文本换成新稿，回读一致。用户决定其余字段等审核结束再改。

- [x] 2026-11-18：1.0.31 两端已上架，用 asc 新建 iOS / Mac 的 1.0.32（PREPARE_FOR_SUBMISSION，从 1.0.31 复制资料，不含更新日志），写入三语名称、副标题（app-info）和两端各自的描述、关键词、宣传文本，新建 `zh-Hant`、`en-US`；回读与成稿逐项一致。
- [x] 2026-11-18：绑定构建 79、写入三语更新日志，两端已提交审核。
- [ ] 上架后用 iTunes lookup（`country=us` / `hk` / `tw`）确认商店页已更新。

## Clash 订阅顶层 hosts（2026-11-17）

- [ ] 付费用户反馈：AnyTLS 机场的 Clash 订阅经塔台导出后，Stash / FlClash 全部节点超时。原因是机场在顶层 `hosts:` 里把节点 `server` 的旧入口域名映射到新入口，塔台只读 `proxies:`。已改为解析时按 `hosts`（精确、`+.`、`.`、`*.`，可链式映射，只接受合法域名 / IP，列表取第一项）改写 `server`，原域名补成缺省的 `sni` 和 ws / h2 / http / xhttp 的 Host，并记入 `ProxyNode.hostsSourceServer`，刷新排除的匹配键改用它。机场自定义的 `fake-ip-filter` 不影响节点拨号（mihomo 用 `proxy-server-nameserver` 解析节点），没有带过去。2026-11-17 实测：自造「旧入口 + hosts」订阅（本机 sing-box AnyTLS + VPS Trojan / VLESS WS），mihomo 1.19.31 加载原版去掉 hosts 后 0/4，塔台导出的 FlClash / Verge / Party 完整配置 4/4；Stash iOS 真机家中 Wi-Fi 4/4，5G 下 VPS 节点通（香港节点指向内网，预期不通）。另发现 mihomo 拨节点时只认 hosts 指向 IP 的映射，指向域名时连机场原版也连不上，塔台改写后反而能连。待办：请反馈用户更新后确认；如能拿到脱敏的 `hosts:` 段，核对是否指向 IP。

## 上游更新待处理（2026-11-09）

来自 `Scripts/check_upstream_updates.py` 的对照，流程见 [UPSTREAM_SOURCES](UPSTREAM_SOURCES.md#维护流程)。已修的见 HANDOFF「按上游更新修正导出」。

### 需要先用新内核或真机验证

- [x] **QuanX 没写 `tls-verification=true`，证书完全不校验**（2026-12-08，官方 [sample.conf](https://raw.githubusercontent.com/crossutility/Quantumult-X/master/sample.conf) 更新到 v1.9.0 build 973 时写明）：`tls-verification` 是证书校验总开关，**不写等于 false**，此时 `tls-cert-sha256` / `tls-pubkey-sha256` 也被忽略。`ConfigurationGenerator.appendQuanXTLS` 只在跳过校验时写 `tls-verification=false`，从不写 `true`，所以导到 QuanX 的 TLS 节点（含 Hysteria 2）都不验证书，带证书指纹的节点指纹也不生效。Sub-Store 的 QuanX producer 一直写 `tls-verification=!skip-cert-verify`。修法：非 Reality 且不跳过校验时写 `tls-verification=true`，同步改 `ProxyIDNormalizationTests` 等断言，真机确认自签 + 指纹节点、普通节点都能连。 2026-12-08 已修并真机通过，见 HANDOFF。
- [ ] **QuanX Hysteria 2 已写进官方 sample.conf**（同上）：`port-hopping` 支持「逗号分隔的端口和区间」（例 `443,20000-50000`），另有 `port-hopping-interval`（5–3600，默认 30）、`download-bandwidth`（Mbps）。塔台现在只写单个区间、多段列表只连主端口，注释和 [CLIENT-COMPATIBILITY](CLIENT-COMPATIBILITY.md)「QuanX 的 Hysteria 2」仍写着「sample.conf 还没写」。多段列表在逗号分隔的行里怎么写要先真机试（sample 没给多段示例）。同时 sample 新增 mieru 协议（`mieru=`），2026-12-11 已按它放开（见 HANDOFF「mieru、Loon Tailscale、Loon `sni`」）。

- [x] **INI 系节点名里的 `//` 注释符**（2026-11-18，由 Sub-Store 2.44.16 [2a173b8](https://github.com/sub-store-org/Sub-Store/commit/2a173b8) 发现）：Surge 手册 [profile/format](https://manual.nssurge.com/profile/format.md) 写明 `#`、`;`、`//` 在行首是注释，前面带空格时是行内注释。`confName` 已把 `#`、`;` 换成全角，但没处理 `//`：节点名 `HK // Backup` 会让节点行和策略组成员列表从 ` //` 处被截断。2026-11-18 已修：`confName` 和 Tailscale `policyName` 把 `//` 换成 `／／`，见 HANDOFF。

- [ ] **Hiddify 5.5**（正式）：内核换成 hiddify 的 sing-box 1.15 fork，塔台注释和文档仍按 1.13。用 hiddify-sing-box `check` 复验整份导出，再逐项决定：放开 VLESS XHTTP、Snell、TrustTunnel；规则集下载从已弃用的 `download_detour` 改为 `http_clients`；评估接上 `SingBoxDNSPolicy`。
  - 2026-12-08：hiddify-core 已发 **v6.0.0** 正式 tag（go.mod 指向本地 hiddify-sing-box fork），但 hiddify-app v6.0.0 仍是预发布，等 App 正式版再按 6.0 复验。
- [ ] **Stash iOS 3.6.5**（正式）：Snell v4/v5、Trojan/VMess REALITY、VLESS REALITY + ws/h2、XHTTP、VLESS Encryption、SSH host-key、MASQUE 复测。**Stash Mac 正式版仍是 4.2**，`.clash` 同时覆盖两端，放开前要么等 Mac 4.3，要么加版本偏好。
  - 2026-11-15：Stash iOS 正式版跳到 **5.0.0**（App Store 2026-11-14），新增 VLESS / Trojan 的 gRPC（gun）、VLESS splithttp、XHTTP padding / XMUX、规则 pre-matching 拦截、Tailscale 状态管理；MTProto 是 Stash 本机的 MTProto 代理服务器（给 Telegram 客户端连），不是出站节点，和导出无关。stash.wiki macOS 发布说明仍停在 **4.2.0**，wiki 标注 XHTTP 需 macOS 4.3+，所以 `.clash` 白名单仍不能放开；Mac 4.3 出来或做版本偏好时把 5.0 的这几项一并复测。
  - 2026-11-17 复核分拣：stash.wiki 两份发布说明的哈希变了，但正文仍分别停在 iOS 3.4.0 / macOS 4.2.0，没有新增 Mac 版本。逐项结论：gRPC（gun）塔台已经给 Stash 写 VLESS / Trojan `grpc`，不用改；splithttp 解析时已归一成 `xhttp`，和 XHTTP（wiki 标 iOS 3.6+ / macOS 4.3+）一起等 Mac；`pre-matching` 在 [rule-types](https://stash.wiki/en/rules/rule-types) 标 Beta、**iOS 3.7+ / macOS 4.4+**，目前对 Stash 按 `ignorableOptions` 丢弃（规则照样拦截，只是时机晚），同样等 Mac 4.4 或版本偏好；SOCKS4 是入站 mixed 端口、个人热点、脚本事件 / GeoIP、traceroute、主题都与导出无关。结论：本轮 `.clash` 不改代码。
- [ ] **「Clash」App 策略组图标**（1.0.7+ 正式）：2026-11-09 已按更新说明加入 `PolicyGroupIconSupport.drawsIcons`，组名不再带 Emoji（地区组保留国旗）。**待真机确认**图标确实显示；不显示就撤回。
- [x] **mihomo 系 `dns.ipv6`**：clash.md 写明默认 false；开 IPv6 时应同时写 `dns: ipv6: true`。（已于 `cb7619b` 修复。）
- [ ] **Stash Tailscale Auth Key 可选**（3.4+ 支持 Web 登录）：改动涉及 CLAUDE.md 第 24 条，先确认。
- [ ] **「Clash」App Tailscale 网页登录**（1.0.22 正式版，App Store 2026-12-27，[文档](https://clash.md/zh/guide/config/outbound/tailscale)）：不写 `auth-key` 时，测一次延迟后节点旁会出现「登录」，但**节点必须在某个策略组里**才有按钮（Apple TV 没有按钮）。塔台按 CLAUDE.md 第 24 条不把 Tailscale 放进任何策略组，所以导出后没有按钮，现在「没有 Auth Key」的提示仍然成立。要支持就得给「Clash」单独写一个只含该节点的 `select` 组，属于改第 24 条，先由用户决定。
- [ ] **mihomo `load-balance` 的 `hash-key`**：导入方案还原时透传。

### 等正式版或文档

- [ ] sing-box 1.15 稳定且 sing-box MT 跟进后：把 `ClientTarget.singBoxSupportsMASQUE` 改为 true；TUN 不再写 `stack`；`certificate_sha256` 放开带证书指纹的节点；实测 HTTP 出站默认 HTTP/2 的回退。
- [ ] QuanX 1.10.0 TestFlight（978–980，2026-12-16 至 18，@QuanXNews/465–467）：可以作为设备加入 Tailscale（含 Peer Relay、浏览器登录）。正式版和 sample.conf 写明字段后，按 CLAUDE.md 第 24 条评估。
- [ ] Pharos Pro 1.9.0 TestFlight（165，@Pharos_x_Announcements/313）：新增 `type: smart` 策略组和 `policy-priority`。正式版后评估是否不再把 smart 降级。
- [ ] Surfboard Snell v6：2026-12-19 按手册放开（见 HANDOFF）。待真机连一台 v6 节点；Surfboard TV（tv-1.2.0 只写 Snell v4）是否支持 v6 未确认。
- [ ] Snell v6 `mode`：现在拒绝非默认值。需要时给 `ProxyNode` 建模并写给 Surge（`mode=`），Clash App / Stash 也有 v6 字段。
- [ ] **mihomo 系 Snell v6**（mihomo 1.19.34，2026-11-11，`version: 6` + 可选 `mode: default/unshaped/unsafe-raw`，v6 不能配 `obfs-opts` 的 http/tls）：2026-11-14 用户决定等客户端跟进。1.19.33 及更早遇到 `version: 6` 报 `snell version error`，mihomo 一个节点解析失败整份配置都加载不了，所以只能按客户端逐个放开（`ConfigurationGenerator` 里 mihomo 系的 `(1...5)` 白名单）。11-14 状态：「Clash」App 内核快照 v1.19.34-clash.1 已出、App 是否带上未确认；Verge 2.5.10、FlClash 0.9.3、Clash Party 2.0.4、ClashMac 27.1.8、Clash Mi 1.0.32 都早于 1.19.34。放开时一并拒绝 v6 + obfs。
  - 2026-11-15：FlClash 0.9.4-pre.1 已把内核换成 mihomo 1.19.34（仅预发布，正式版出来再放开 FlClash）。mihomo Alpha 新增 Snell v6 可选 `userkey`（[#3460](https://github.com/MetaCubeX/mihomo/pull/3460)，作为 ClientID 发送，v6 以前拒绝），塔台还没有这个字段；进正式版后评估是否建模，带 `userkey` 的节点在不支持的客户端要跳过计数。
  - 2026-11-18：「Clash」App **1.0.18 正式版**（App Store 2026-11-16）更新说明写明「Core updated to mihomo v1.19.34」，已对 `.clashApple` 放开（白名单 `1...6`；v6 带 HTTP/TLS obfs 或 PSK 不在 12–255 字节时跳过计数，mihomo 1.19.34 `-t` 复验，见 HANDOFF）。其余 mihomo 系客户端仍早于 1.19.34，正式版跟进后逐个加。待真机：Clash 1.0.18 连一台 v6 节点。
  - 2026-11-21：**FlClash 0.9.4 正式版**（发布说明写明 mihomo v1.19.34）和 **Clash Party 2.0.5**（打包脚本拉 mihomo 最新正式版 = 1.19.34，推断）已放开，mihomo 1.19.34 `-t` 复验通过，见 HANDOFF。剩 Verge、ClashMac（27.1.9 未提内核）、Clash Mi（1.0.33 仍是预发布）。待真机：FlClash、Clash Party 各连一台 v6 节点。
  - 2026-12-30：**Clash Verge Rev 2.6.0** 和 **Clash Mi 1.0.35**（内核都是 1.19.35）已放开，见 HANDOFF。只剩 ClashMac。待真机：Verge、Clash Mi 各连一台 v6 节点。
- [ ] **Hysteria 2 `obfs: webrtc`**（2026-12-29 进 mihomo Alpha，[#3704](https://github.com/MetaCubeX/mihomo/pull/3704)）：现在所有写配置的客户端都跳过计数。进 mihomo 正式版后，按客户端内核版本逐个放开。
- [x] Surge 写 Snell v6 时，节点带 `obfs` 仍会写出 `obfs=`（手册：v6 不支持 obfs），应改为跳过并计数。（已于 `cb7619b` 修复。）
- [ ] **Surge iOS 6.1.0 / Mac 6.13.0 的 TLS 参数**（2026-12-05 只有 iOS 6.100.0 TestFlight (4049) 和 Mac 6.13.0 Beta (13010)，[手册](https://manual.nssurge.com/policies/vless.html) 已标版本）：
  - `reality-mldsa65-verify`：对应分享链接 `pqv` / Xray `mldsa65Verify`。塔台目前**完全不解析 `pqv`**，所有客户端都静默丢掉（手册：不写该参数时不校验签名，节点照样能连，所以不是连不上，而是少了一层服务端校验）。正式版后给 `ProxyNode` 建模并写给 Surge；同时评估其他客户端能否表达，不能表达时是丢弃还是跳过计数要先定。Sub-Store 2.44.40 已跟进。
    - 2026-12-06：Stash iOS TestFlight 1382（[@StashFeed/293](https://t.me/StashFeed/293)）也支持了：VLESS、VMess、Trojan 的 Reality 设置可以填验证公钥，VLESS / Trojan 分享链接带 `pqv` 时会导入。YAML 字段名还没公开，等 stash.wiki 写明、正式版上架后，和 Surge 一起建模。
  - `client-fingerprint`（`apple-26` / `chromium-155` / `auto` / `none`，分享链接的 uTLS `fp` 会映射过去）：塔台已解析 `fp`，正式版后按手册的映射写给 Surge。注意默认 `auto` 会改变 Surge 的 ClientHello 和 ALPN，无需塔台处理。
    - 2026-12-16：Surge Mac 6.13.0 正式版（Sparkle 13100，2026-12-14）已上，**Surge Mac 已写**（见 HANDOFF「Surge Mac 6.13 写 `client-fingerprint`」）：`chrome` / `edge` / `360` / `qq` → `chromium-155`，`safari` / `ios` → `apple-26`，其余不写（Surge 默认 `auto`）。Surge iOS 正式版仍是 6.0.x，`surge` 目标等 iOS 6.1.0 上架后再放开（改 `ConfigurationGenerator.writesSurgeClientFingerprint`），待 Surge Mac 6.13 真机验收。
    - 2026-12-19：Surge iOS 6.1.0 已于 2026-12-15 上架，`surge` 目标也写了（见 HANDOFF）。待真机：Surge iOS 6.1 / Mac 6.13 各连一台带 `fp` 的 TLS / REALITY 节点。
  - `ech-config`：塔台没有 ECH 字段，只在 Shadowrocket JSON VMess（`SubscriptionParser.shadowrocketJSONNode`）里拒绝带 `ech` 的节点；VLESS / Trojan 等分享链接里的 `ech` 参数是否被静默丢掉还没核对，先查清再定。正式版后评估对 Surge 放开，手册写明不能和 REALITY 同用。
    - 2026-12-16 核对：**确实被静默丢掉**。`parseURI` 不读分享链接的 `ech` 参数，Clash YAML 的 `ech-opts`、sing-box 的 `tls.ech` 也都没有解析，节点照常导入、导出时不带 ECH（违背 CLAUDE.md 第 12 条的精神）。要做就得给 `ProxyNode` 建 ECH 字段、三种来源格式都解析、每个目标客户端分别决定写出或跳过计数，归到上面「新协议字段」的 ech 一项，不在这次 Surge Mac 改动里做。
  - Tailscale 段新增 `listen-port`、`magic-dns-short-name`：和 CLAUDE.md 第 24 条一起评估，默认不写也不影响现有导出。
  - 2026-12-08：iOS TestFlight 4051 / Mac Beta 13020 又给 TrustTunnel 加了 `client-random-prefix=<hex>[/<mask>]`（不能和 `client-random-auth-key` 同用，分享链接两者都有时保留 auth key）。Sub-Store 2.44.43 已跟进。正式版后和上面几项一起评估。
- [ ] Egern 2.21 的 SRC-IP 规则和 Tailscale 代理：等官方文档公开 YAML 字段；Tailscale 按 CLAUDE.md 第 24 条评估。
- [x] **Egern 2.22.0 新协议 / 传输**（App Store 2026-12-11）：VMess / VLESS 的 XHTTP（`transport.xhttp`，含 REALITY、HTTP/3、`extra.download_settings` 上下行分离）、VMess / VLESS / Trojan 的 HTTPUpgrade（`http_upgrade` / `http_upgrade_tls`）、VLESS `encryption`、Snell v6（含 `mode`）、Hy2 `bandwidth_up` / `bandwidth_down`。塔台现在都跳过。[egernapp.com/docs/configuration/proxies](https://egernapp.com/docs/configuration/proxies) 2026-12-13 还没写这些字段；字段名只见于 Egern 作者提给 Sub-Store 的 [PR #690](https://github.com/sub-store-org/Sub-Store/pull/690)（2.44.44 合入，2.44.51 起默认输出），按维护流程第 3 步要在兼容文档注明来源并真机验收后再放开。 2026-12-13 已放开 XHTTP、HTTPUpgrade、Encryption、Snell v6（见 HANDOFF「Egern 2.22 放开」），2026-12-13 真机通过（UDP、h3、证书指纹未验）；Hy2 带宽塔台不解析，没做。
- [ ] Karing 1.2.26：上 App Store 后测 mihomo 写法的 Tailscale 和 MASQUE 方言。
  - 2026-11-26：App Store 已是 **1.2.26.2934**（2026-11-25 上架，更新说明只写 Bug 修复），可以开始真机测试。
  - 2026-12-28：App Store 已是 **1.2.29.3212**，真机测试直接用这一版。
- [ ] Stash TestFlight：`SRC-PORT`、`REJECT-NO-DROP`、StashLink 中继、Tailscale 对等中继。
  - 2026-11-18：TestFlight（iOS 1369 / macOS 606，@StashFeed/285–286）新增 `REJECT-TINYGIF`。现在给 Stash 写的是 `RoutingBuiltinPolicies.substitute` 换成的 `REJECT`（照样拦截）；正式版上架、stash.wiki 写明后，再在 `supports` 里给 `.clash` 放开。
- [x] **Surge VLESS**（2026-11-20 已按正式版放开：Surge iOS 6.0.1 / Mac 6.12.0 上架，加入 `.surge` 白名单并删掉按构建号分发，见 HANDOFF。iOS 6.0.1 真机已通过（2026-11-20，REALITY / XHTTP / Encryption / HTTPUpgrade，含 sing-box 服务端）；待 Surge Mac 6.12.0 真机。以下为历史记录）（[手册](https://manual.nssurge.com/policies/vless.html)：iOS 6.0.0+ / Mac 6.12.0+；2026-11-12 只有 iOS 6.100.0 TestFlight (4024) 和 Mac 6.12.0 Beta，正式版是 iOS 5.23.0、Mac 6.11.0）：支持 RAW（无/TLS/REALITY）、WS（无/TLS）、gRPC（TLS/REALITY）；Vision 只配 RAW + TLS/REALITY；不支持 XHTTP、HTTPUpgrade、mKCP、VLESS Encryption。正式版发布前不加进 `.surge` 白名单。
  - 按版本分发的依据（2026-11-12 真机抓包）：一键导入时 Surge iOS TestFlight 请求头是 `User-Agent: Surge iOS/4024 SurgeCore/6011000`，另带 `X-Surge-Unlocked-Features`。**SurgeCore 是 6.11.0，低于手册写的 6.12.0，不能用 Core 版本判断 VLESS**，iOS 只能看构建号（≥ 4024）。Mac 的 UA 格式和首个支持 VLESS 的构建号未抓。只有一键导入 / 局域网订阅能这样分发；导出文件仍按保守版。iCloud 同步到旧版设备的风险待评估。
  - 2026-11-13 已实现 iOS 部分：`SurgeClientCapabilities`（构建号 ≥ 4024；@SurgeChangelog 确认 4022 无、4024 起有 VLESS，5.x 构建号都在 4000 以下）。一键导入（`LocalConfigurationServer` 按 UA 换成带 VLESS 的一份）和局域网订阅（`surgeVLESSConfiguration`，每次刷新重新看 UA）生效；可写组合由 `ConfigurationGenerator.surgeAcceptsVLESS` 把关，界面上的计数和跳过原因仍按保守版。**待办**：真机用 TestFlight 4024+ 一键导入，确认 REALITY / Vision / WS / gRPC 节点能连；正式版上架后把 `.vless` 加进 `.surge` 白名单并删掉这套分发。
  - 2026-11-13 Mac 也已放开：Surge Mac 6.12.0 Beta 的请求头是 `User-Agent: Surge Mac/12820 SurgeCore/6012000`（没有 `X-Surge-Unlocked-Features`），按构建号 ≥ 12820 判断（6.11.0 是 12800）。导出页对 Surge / Surge Mac 都不把这些 VLESS 节点算作跳过，改为一条兼容性提示。待办：Mac 真机一键导入 / 局域网订阅连通实测。
  - 2026-11-14 「仅节点」也按 UA 分发：iOS 复制的本机订阅链接（`prepareNodeSubscriptionURL`）和局域网 `content=nodesOnly` 链接，Surge 测试版拉取时得到带 VLESS 的 policy-path 列表；导出页同样记为兼容性提示。
  - 2026-11-14 加上 VLESS Encryption 和 XHTTP（iOS TestFlight 4026、Mac 6.12.0 Beta 12840 起，见 @SurgeTestFlightFeed/455 和 Mac Beta appcast）：`encryption=` 只接受 `mlkem768x25519plus.<native|xorpub|random>.<1rtt|0rtt>[.padding].<key>…`；XHTTP 写 `xhttp=true`、`xhttp-path`、`xhttp-host`、`xhttp-mode`（`auto` 不写），HTTP 版本随 TLS / `alpn` 走；XHTTP 支持无 / TLS / REALITY；有 Encryption 时 Vision 可以不带 TLS，也能配 WS / XHTTP，gRPC 仍不能配 Vision。一份配置要给所有测试版用，Surge 遇到不认识的参数会整份配置都解析失败，所以按构建号分两档（`SurgeClientCapabilities.Tier`）：4024 / 4025 / 12820 拿普通 VLESS（不含 Encryption / XHTTP），4026+ / 12840+ 拿全部；一键导入按档各准备一份，局域网订阅每次按 UA 生成。（同日曾一度把门槛整体提到 4026 / 12840，导致 4024 用户原本能导入的 VLESS 消失，已改回两档。）待办：真机连一台 XHTTP（packet-up / stream-one）和一台 Encryption 节点。
  - 2026-11-15 加上 HTTPUpgrade（[VMess 手册](https://manual.nssurge.com/policies/vmess.html) / [Trojan](https://manual.nssurge.com/policies/trojan.html) / [VLESS](https://manual.nssurge.com/policies/vless.html)：`ws=true, ws-http-upgrade=true`，iOS 6.0.0+ / Mac 6.12.0+；@SurgeTestFlightFeed/456 和 Mac Beta appcast 12860）：VMess、Trojan、VLESS 都能写，VLESS 安全层同 WS（无 / TLS，Vision 要配 Encryption）。第三档 `SurgeClientCapabilities.Tier.httpUpgrade`：Mac ≥ 12860（appcast 确认，12840 没有）；iOS ≥ 4027（2026-11-15 用户 TestFlight 截图确认：6.100.0 Build 4027 的测试内容就是 `ws-http-upgrade`）。2026-11-15 iOS 真机：Surge 测试版一键导入后，连 **Xray** 服务端的 VMess / VLESS HTTPUpgrade + TLS 都通；连 **sing-box**（1.14.0）服务端的 VMess / VLESS / Trojan HTTPUpgrade 全部不通——Surge 的升级请求带 `Sec-WebSocket-Key`，sing-box 的 `transport/v2rayhttpupgrade/server.go` 见到它就回 404（`real websocket request received`，testing 分支至今如此）。塔台写法没问题，这是 Surge 与 sing-box 服务端的兼容问题，可反馈给 Surge。2026-11-17 复测（Surge 回复称已测过 sing-box）：用 Surge iOS 4031 加载手写的对照配置（与手册示例逐字一致，不经塔台），抓到 HTTPUpgrade 请求仍带 `Sec-Websocket-Key` / `Sec-Websocket-Version: 13` 和整套 Chrome 头，sing-box 1.14 VMess / VLESS 依旧 `real websocket request received`，Xray 26.3.27 的 VLESS 通。根源：sing-box 自 2023 年首个 HTTPUpgrade 版本起就拒绝带该头的请求；Xray 客户端从 v26.9.30（XTLS/Xray-core#6835，为过 Cloudflare）起也发这个头，Surge 照 Xray 行为实现。塔台无需改动。待办：Surge Mac 12860+ 真机；是否在导出提示里注明「sing-box 服务端可能连不上」先问用户。
    - 2026-11-18：Surge iOS 6.100.0 (4034，@SurgeChangelog/2491，标注 iOS 6.0 RC1 之后) 和 Mac 6.12.0 Beta (12900，appcast) 都写明「HTTPUpgrade now works with sing-box and mihomo servers」。上面「是否加提示」的问题基本不用再问：正式版会带上这个修复，只剩 4027–4033 / 12860–12899 这几个测试版构建受影响。待办：用 4034+ 真机复测 sing-box 1.14 服务端的 VMess / VLESS / Trojan HTTPUpgrade。同批说明里还有一条：带 UUID、不带 token 的 `tuic` 改判为 v5——塔台给 Surge 一直显式写 `tuic-v5`，不受影响。
- [ ] **Surge TrustTunnel `client-random-auth-key`**（2026-11-20：Surge 正式版已对所有 Surge 导出写入，不再限测试版；TrustTunnel v1.3.1 正式版已出，`tt://` 深链导入仍未做）（[手册](https://manual.nssurge.com/policies/trust-tunnel.html)：iOS 6.0.0+ / Mac 6.12.0+，和 VLESS 同一批测试版）：2026-11-13 已实现。手动添加节点可填（十六进制、偶数位；服务器是 IP 时必须填 SNI），只写给 Surge 测试版（同一套构建号分发），正式版 Surge 的导出页记为兼容性提示；其他客户端都没有这个字段，一律跳过并计数，不能丢掉密钥照写。分享时用 Surge 行（mihomo 片段装不下）。待办：真机连一台设了 `client_random_auth_key` 的 TrustTunnel 1.3.0-beta.2+ 服务器；`tt://` 深链（[DEEP_LINK.md](https://github.com/TrustTunnel/TrustTunnel/blob/master/DEEP_LINK.md)，tag 0x0F 就是这个密钥）的导入还没做。
- 2026-11-13 通读 Surge iOS TestFlight 4024/4025、Mac 6.12.0 Beta (12820) 和 6.11.0 / 6.10.0 / iOS 5.23.0 发布说明，与塔台导出无关、不用做的：`block-quic=adaptive`（塔台不写 `block-quic`）、Tailscale `accept-incoming` 改名 `allow-peer-access`（塔台不写）、`[IP Rewrite]`、`[MITM] server-certificates`、`log-file-size-limit`、`socks5-listen` 认证、HTTP API / MCP / surge-cli、规则集百万条上限取消、`test-url` 支持 HTTPS（塔台默认仍用 http）、策略组编辑器补回 CELLULAR / HYBRID 等（`RoutingBuiltinPolicies.surge` 已含）、编辑器补回 VMess / TUIC v4（语法早就有）。其余是引擎修复。
- [x] Surge 测试版专属节点的导出状态：启用的节点全是 VLESS（或带密钥的 TrustTunnel）时，正式版配置一个节点都没有，导出页曾显示「暂时无法导出」、一键导入按钮是灰的，测试版用户也导不进去（2026-11-14 Mac 用户反馈，订阅全是 VLESS / TLS）。已按用户决定放开：`GeneratedConfiguration.surgeBetaNodeCount` 记录测试版专属节点数，`isSurgeBetaOnly` 时标题改为「仅 Surge 测试版可用」并附说明，一键导入 / 复制订阅可用（按 UA 返回测试版那一份），分享配置文件 / 复制配置文本仍禁用。待真机：Surge Mac 测试版用全 VLESS 订阅一键导入 / 复制订阅。
- [x] Shadowrocket 2.2.94 (3512) 测试版（2026-11-21，@ShadowrocketNews/1680）：VLESS 导出明文分享链接、解析 `encryption` 查询参数，TLS 指纹新增 Chrome155。都在 Shadowrocket 自己的导入 / 分享侧，塔台的 Shadowrocket 导出不用改；正式版上架后复核 `vless://` 带 `encryption=` 的节点在 Shadowrocket 里是否能正常导入。
  - 2026-12-23：2.2.94 正式版已于 2026-12-22 上架（[@ShadowrocketNews/1717](https://t.me/ShadowrocketNews/1717)）。核对发现**塔台导出到 Shadowrocket 时会跳过所有带 VLESS Encryption 的节点**（`ConfigurationGenerator` 的 `vlessEncryption` 白名单没有 `.shadowrocket`），而官方频道写明 2.2.78 起支持（[1292](https://t.me/ShadowrocketNews/1292)）、2.2.81 起解析 Clash YAML 的 `encryption`（[1399](https://t.me/ShadowrocketNews/1399)）、2.2.94 起解析分享链接的 `encryption=`。塔台的完整配置正是 Clash YAML，「仅节点」是分享链接，两条路径都有依据。2026-12-23 已放开（见 HANDOFF），完整配置和「仅节点」真机都通过。
- [ ] **分享链接的 `fm`（Xray finalmask）被静默丢掉**（2026-12-23 核对）：[分享链接标准](https://github.com/XTLS/Xray-core/discussions/716) 4.3.20 用 `fm=` 携带整段 finalmask JSON，`SubscriptionParser` 不读，节点照常导入、导出时不带混淆，服务端要求混淆时连不上（CLAUDE.md 第 12 条）。不能见到 `fm` 就拒绝：只在客户端生效的分片 / 噪声类不带也能连，要先按类型区分。
- [x] **局域网订阅 Surfboard 别名**（2026-11-22 已按手册过滤节点，见 HANDOFF；2.36.0 真机已验证导入和部分连通，见 HANDOFF；还剩：把 Surfboard 加进 `Scripts/upstream_sources.json`、规则 / 策略组部分按 Surfboard 文档核对、Snell v6 / WireGuard 连通。以下为原记录）（2026-11-22，由 Sub-Store 2.44.23 [b90aab7](https://github.com/sub-store-org/Sub-Store/commit/b90aab7)「Surfboard 支持 VLESS」发现）：`LANSubscriptionFormat.surfboard` 整份复用 Surge 生成器。Surfboard Android **mobile-2.36.0** 正式支持 VLESS（[手册](https://getsurfboard.com/docs/profile-format/proxy/external-proxy/vless)：Surge 写法，RAW / WS / HTTPUpgrade / gRPC / XHTTP、REALITY、Encryption 都有），所以 11-20 Surge 放开 VLESS 后 Surfboard 拿到的 VLESS 行与手册一致；但 2.36.0 以前的 Surfboard 不认 VLESS。另外 Surfboard 手册里 VMess / Trojan 没有 `ws-http-upgrade`、Snell 只到 v4（v5 当 v4，v6 未写），也没有 TrustTunnel、`client-random-auth-key` 等 Surge 专属项，复用 Surge 那一份会把这些行原样给 Surfboard。待评估：给 Surfboard 别名单独过滤（按 Surfboard 手册的白名单跳过并计数），并把 Surfboard（[getsurfboard/manual](https://github.com/getsurfboard/manual) 更新日志）加进 `Scripts/upstream_sources.json`。
- [ ] Surge 策略组 `category`（5.23 / Mac 6.10 正式）：会改变面板分组展示，和第 26 条的 `groupOrder` 一起评估，先问用户。
- [ ] 新协议（sudoku、EasyTier、AmneziaWG 等；mieru 已于 2026-12-11 做）：目前解析时跳过，属于新功能。
- 2026-11-18 分拣，确认与导出无关或属于误报、不用做的：QuanX `url-scheme.md` / `sample.conf` 和 sing-box changelog 的哈希变化重抓后与基线一致（GitHub 上两份 QuanX 文件最后一次提交分别是 2022-07 和 2026-04），属于抓取误报；Snell 发布说明页只是侧栏多了一条 FAQ，下载仍是 v6.0.0；Surge 的 profile validation service 是在线服务，按 CLAUDE.md 第 1 条不能拿用户配置去校验；Surge Mac 12900 的 `policy-path` 只读 `[Proxy]`、Tailscale Split DNS、脚本 trailers 都与导出无关。Shadowrocket TF 2.2.94、QuanX TF 1.9.0、Karing 1.2.26.2933（VLESS `extra=null` 兼容只涉及分享链接）、Clash Mi 1.0.33 预发布、hiddify-core 5.9.11、FlClash 0.9.4-pre 只修 bug 或尚未正式发布。Karing TestFlight 页面这次抓取超时。

- 2026-11-21 分拣（除上面的 Snell v6 外都不用改代码）：等正式版的有 QuanX TF 1.9.0 (965+) 支持 Hysteria 2 出站；Surge iOS TF 4041 / Mac 6.13.0 Beta 新增 TLS `client-fingerprint`；Loon TF 3.5.4 Tailscale 入站 / 出口节点；Clash Mi 1.0.33、Hiddify 5.9.15 GitHub 预发布。Sub-Store 2.44.20 给 Surge 加 `client-fingerprint` / `ech-config`、给 Loon 加 Snell v4/v5 和 XHTTP——Loon 正式版仍是 3.5.3，官方文档未写，不跟。TrustTunnel v1.3.1 新增深链 tag `0x0E`（订阅地址）、`0x10`（`tls_profile`），等做 `tt://` 导入时一并处理。Snell 发布说明页仍只是侧栏变化（v6.0.0）。Karing 2934、mihomo Alpha、Hiddify App Store 5.6.0、ClashMac 27.1.9 只修 bug 或界面。

- 2026-11-23 分拣（都不用改代码）：等正式版的有 QuanX TF 1.9.0 build 968 支持 mieru 出站（TCP / TLS / REALITY，@QuanXNews/451）、build 969 支持 Hysteria 2 的 Gecko 混淆（Salamander + 分片，@QuanXNews/452），mieru 归上面「新协议」一项；Clash Mi 1.0.33.1905 GitHub 已转正式，但 App Store 仍是 1.0.32（2026-11-14），更新说明未提内核，Snell v6 继续等商店版并确认 mihomo ≥ 1.19.34；FlClash 0.9.5-pre.1 只是预发布。Sub-Store 2.44.24–2.44.26 给 QuanX 加 mieru / Gecko、解析 Shadowrocket 非标 mieru URI，属第三方实现，等 QuanX 正式版和官方文档。Hiddify 5.9.15（GitHub 正式，App Store 仍是 5.6.0）的 Keep top、Psiphon、WARP、OpenVPN 导入，「Clash」App TF 1.0.19 (222–224) 的内存停止提示和模块内联脚本，都与导出无关。

- 2026-11-24 分拣（都不用改代码）：等正式版的有 Surge Mac 6.13.0 Beta (12920) / iOS TestFlight 的 TLS `client-fingerprint`（`apple-26` / `chromium-155` / `auto` / `none`，与 11-21 那条同一项）、新增 `ech-config`（TLS / QUIC 节点的 ECHConfigList，不能配 REALITY）、`ecn` 也作用于 TCP 节点，正式版仍是 iOS 6.0.1 / Mac 6.12.0；Loon TF 3.5.4 (1018/1019) 的 XHTTP（HTTP/3、XMUX、独立下行）、VLESS Encryption（native / xorpub / random，1-RTT / 0-RTT）、mieru 节点、Vision `xtls-rprx-vision-udp443`、REALITY 默认指纹 Chrome-147，App Store 仍是 3.5.3（2026-10-30），mieru 归上面「新协议」一项。Sub-Store 2.44.27（Loon XHTTP / VLESS Encryption / mieru）、2.44.28（Surge ECN）属第三方实现，不跟。Snell 发布说明页新增「Security Technical Details」说明（无前向保密、无专门防重放），下载仍是 v6.0.0，协议未变。「Clash」App TF 1.0.19 (225–228) 只修界面；Loon TF 的 Tailscale UDP 分片 / 重连属客户端内部；FlClash v0.9.5-rs.1 换实验性 concord 内核并新增 smart 组，只是预发布；Hiddify TestFlight 名额由满变开放。

- 2026-11-26 分拣（只查了客户端和协议，`--only client --only protocol`；都不用改代码）：Karing 1.2.26.2934 上了 App Store，见上面 Karing 一条，GitHub 预发布 1.2.27.3000 是 TUN 重连、utls 依赖和界面。Surge Mac 6.13.0 Beta (12940) 的 `client-fingerprint` / `ech-config` / `ecn` 与 11-24 那条同一项，新增的 Smart Group 改进写明不需要改配置；Surge iOS TF 6.100.0 (4044) 的 Map Local `update-interval` 塔台不导出，也不相关。Shadowrocket TF 2.2.94 (3514) 修崩溃，QuanX TF 1.9.0 (970) 优化 UDP 转发、iPerf3 支持 UDP，「Clash」App macOS TF 1.0.19 (185) 只改界面，FlClash v0.9.5-pre.2 / rs.2 只是预发布、只改界面，v2ray-core v5.57.0 预发布只改依赖；Hiddify 频道发的是 5.9 宣传（v5.9.15 正式版 11-19 已记）。

- 2026-11-27 分拣（全部来源；都不用改代码）：等正式版的有 Surge iOS TF 6.100.0 (4045) / Mac 6.13.0 Beta (12950) 的 WireGuard `private-key-keystore-name`（私钥存钥匙串，不写进配置）和 Tailscale 段 `listen-port`，正式版仍是 iOS 6.0.1 / Mac 6.12.0，Tailscale 一项按 CLAUDE.md 第 24 条评估；Stash TF iOS 1373 新增 `type: smart` 策略组，App Store 仍是 5.0.0（2026-11-14），正式版且 stash.wiki 写明后，导入的 Smart 组可对 `.clash` 保留原生 `smart`（现在降级为延迟优选），同批的 QUIC ECN 开关、MCP 服务、抓包、Tailscale 子网访问都与导出无关；TrustTunnel v1.3.2-rc.1 给服务端订阅 JSON 加 `tls_profile` / `client_random_auth_key`，只是预发布，等做 `tt://` 导入时一并看。Sub-Store 2.44.31 重写 Surge 参数解析 / 导出（拒绝 `port-hopping` 配 `underlying-proxy`、`tos` 超出 0–255），塔台不写 `underlying-proxy`、不写 `tos`，不受影响。sing-box 1.14.5（NaiveProxy 和 Linux 打包）、changelog 页哈希变化即此版；「Clash」内核快照 v1.19.34-clash.3 仍是 mihomo 1.19.34；FlClash v0.9.5 正式版只改界面、未换内核；Shadowrocket TF 2.2.94 (3515)、「Clash」App TF 1.0.19 (231/232) 只修 bug 或界面；Snell 发布说明页仍是 v6.0.0；mihomo Alpha 重新构建、Xray 频道是 PR 评论、Hiddify 频道是宣传。

- 2026-11-29 分拣（全部来源；都不用改代码）：等正式版的有 Loon TF 3.5.4 (1021，@LoonNews/2074) 给 VLESS / VMess / Trojan 加 gRPC（gun / multi、`mux-max-streams`，[文档](https://nsloon.app/docs/Node/#grpc) 已写）、Hy2 Gecko 混淆、mierus:// 导入，App Store 仍是 3.5.3（2026-10-30），正式版上架后在 `canExpressTransport` 的 `.loon` 分支放开 gRPC；Sub-Store 2.44.35 同步给 Loon 加 gRPC（含 Trojan `over-tls=false` 的 h2c），属第三方实现，等正式版。Stash smart 组 [stash.wiki](https://stash.wiki/en/proxy-protocols/smart-group) 标 Beta、**iOS / macOS 5.1+**，App Store 仍是 5.0.0，与 11-27 那条同一项；stash.wiki 两份发布说明哈希变了，正文仍停在 iOS 3.4.0 / macOS 4.2.0。「Clash」App 1.0.19 上架（Profiles 页改版，修 mihomo WebSocket 控制帧内存耗尽漏洞），macOS TF 1.0.20 (187/188) 只修 bug；sing-box 1.14.6 / 1.15.0-alpha.15 只写 fixes；TUIC（Itsusinn）v2.0.0 换 QUIC 后端、协议仍是 v5，客户端 `tls.ech_config_list` 塔台不写；Karing 1.2.27.3001 预发布修 ECH 解析和 TUN；Shadowrocket TF 2.2.94 (3516–3519)、QuanX TF 1.9.0 (971/972) 只修 bug 或性能；mihomo Alpha 重新构建、Xray 频道是 PR 评论、Hiddify / ClashMac 频道是宣传。Hiddify TestFlight 页这次抓取超时。

- 2026-12-02 分拣（全部来源；都不用改代码）：V2Box 10.2.1 正式版（2026-11-30，Xray-core v26.11.9）新增 MASQUE（含 Cloudflare WARP）和 Hy2 Gecko 混淆。塔台给 V2Box 导出的是规范分享链接（`canonicalLink`），Hy2 原样保留来源的 `obfs` 类型，所以 Gecko 节点不用改就能用；MASQUE 在 V2Box 没有公开的分享链接格式，`supportsKind` 的 `.v2box` 继续不收，等官方写明链接格式再说。等正式版的有：Loon for Mac TF 0.5.0 (1022) 新增 Tailscale 节点（浏览器登录或 Auth Key），iOS 版上架后按 CLAUDE.md 第 24 条评估 `TailnetConfigurationWriter` 的 `.loon` 分支（现在是 nil）；Loon iOS TF 3.5.4 (1022) Host Map 域名别名可指定 DNS，塔台不写；Stash TF 新增 Tailscale 按规则分流、macOS 也支持 `type: smart`，App Store 仍是 5.0.0，同 11-27 那条；Surge iOS TF 6.100.0 (4046/4048) / Mac Beta 6.13.0 (12970) 是 Smart Group 3.0、新 Web 面板、TCP 代理 `ecn`、修 DoH3 和 XHTTP over H3，正式版仍是 iOS 6.0.1 / Mac 6.12.0。Anywhere 2.7 上架，说明只写「新功能和修复」，README 没有新 Scheme。Sub-Store 2.44.36 调整 Loon XHTTP 的 `alpn`，2.44.37 只更新依赖；TUIC（Itsusinn）v2.1.0 只改服务端 Quiche 选项和拥塞控制，协议仍是 v5；v2ray-core 5.57.2 是预发布；sing-box 1.14.7（changelog 页哈希变化即此版）/ 1.15.0-alpha.16、sing-box MT 1.14.9 只写 fixes；Karing 1.2.27.3004、Clash Mi 1.0.34.2000 是预发布；Shadowrocket TF 2.2.94 (3520)、QuanX TF 1.9.0 (973)、「Clash」App TF 1.0.20 只修 bug 或界面；stash.wiki 两份发布说明哈希变了，正文仍停在 iOS 3.4.0 / macOS 4.2.0。Xray 频道里的 uTLS 模拟 Chrome 握手多一个字段的披露是内核问题，塔台只写 `client-fingerprint` 名字，不受影响。mihomo Alpha 重新构建；Hiddify / ClashMac / Sub-Store 频道是宣传。Snell 发布说明页这次返回 429，没查到。

- 2026-12-04 分拣（全部来源）：**QuanX 1.9.0 正式版上架**（App Store 2026-12-03，@QuanXNews/458），新增 Hysteria 2 和 mieru 出站，即 11-21 / 11-23 记下的 TF 功能。官方 [sample.conf](https://github.com/crossutility/Quantumult-X/blob/master/sample.conf) 仍没有 `hysteria2=` / `mieru=` 写法（仓库最后一次提交 2026-06-29），只有 Sub-Store 的第三方实现，按维护流程第 3 步要在兼容文档注明并真机验收后，才能在 `supportsKind` 的 `.quanx` 分支放开 Hysteria 2（含 Gecko 混淆）——**已放开**（见 HANDOFF「QuanX 1.9.0 放开 Hysteria 2」），兼容文档已注明，2026-12-04 真机通过（五种节点连通、端口跳跃生效，UDP 未验）；mieru 仍归上面「新协议」一项。等正式版的有：Surge Mac Beta 6.13.0 (13000) 的 Smart Group 3.0 测速纳入首 MB 传输速度，同 12-02 那条；Loon iOS TF 3.5.4 (1023) 新节点编辑界面、Host Map 一对多映射，Loon for Mac TF 0.5.0 (1023) 重做 Wi-Fi 共享，都与导出无关。Surge 频道的 iOS 27.3 Beta 1 Network Extension 意外停止是系统问题；Shadowrocket TF 2.2.94 (3523) 修 KCP 和策略组失败、「Clash」App TF 1.0.20 (238/239) 改界面和加密代理性能、sing-box MT 1.14.10 只写 fixes；Sub-Store 2.44.38/2.44.39 是 Loon XHTTP `alpn` 调整，属第三方实现；Tailscale v1.106.3 是客户端和服务端版本，塔台只写配置段，不受影响。Hiddify / ClashMac / Sub-Store 频道其余是宣传。

- 2026-12-11 分拣（全部来源）：**Loon 3.5.4 正式版上架**（App Store 2026-12-10，@LoonNews/2084；美区 lookup 当天仍返回 3.5.3，港 / 日 / 新 / 英区已是 3.5.4）。**gRPC 已放开**（见 HANDOFF「Loon 3.5.4 放开 gRPC」），2026-12-11 真机通过：VMess TLS、VLESS REALITY、Trojan TLS、VLESS TLS（sing-box 服务端）、带 authority 的 VLESS、VMess h2c 六个节点都测速通过，Vision gRPC 按预期跳过；未单独验证 authority 被服务端看到、UDP。Trojan h2c 不支持：塔台的 Trojan 一律是 TLS，`security=none` 的 `trojan://` 改为导入时拒绝并计入跳过（见 HANDOFF「明文 Trojan 链接改为拒绝」）。Snell v4/v5、Hy2 Gecko、VLESS XHTTP、VLESS Encryption 已放开（见 HANDOFF「Loon 3.5.4 放开 Snell、Gecko、XHTTP、Encryption」），2026-12-11 真机通过（Snell v5 无混淆；同日第二轮真机补测 Snell v4 + HTTP 混淆、XHTTP / gRPC 上的 Encryption + Vision、mieru TCP 都通过，mieru UDP 节点在 Loon 按预期跳过，gRPC UDP 仍未验）；Tailscale 和 mieru 已做（见 HANDOFF「mieru、Loon Tailscale、Loon `sni`」），Tailscale 待真机确认每次导入写 Auth Key 会不会多注册设备；gRPC 的 `grpc-mode=multi` / `grpc-mux-max-streams` 塔台没有建模，按默认 gun 写。回环功能集体下线（苹果下架风险）：QuanX 1.9.1 删 `reflected_routes`、Loon 删 IP Rewrite、「Clash」App 下个版本删 `tun.loopback-address`、sing-box 1.14.9 App Store 版拒绝 `tun.loopback_address`、sing-box 本体从 App Store 下架，塔台都不写这些字段，不受影响。Anywhere 在美 / 港 / 日 / 新 / 英区 lookup 都无结果，疑似下架，待确认后改来源清单并决定 `anywhere` 目标去留；sing-box MT 各区时有时无。等正式版的有：Surge iOS TF 6.100.0 (4053) WireGuard / Tailscale 段 `peer-passthrough-ports`、(4056) Smart Group 把 Google 系域名当同一站点；Surge Mac Beta 6.13.0 (13050) 同 12-02 那条。Shadowrocket TF 2.2.94 (3533–3536) 只修 DNS / KCP；Clash Mi 1.0.34.2003、TUIC（Itsusinn）v2.2.0、Sub-Store 2.44.49、Karing / FlClash / sing-box 1.15 alpha 预发布、mihomo Alpha 都与导出无关；sing-box changelog 页哈希变化即 1.14.9。

- 2026-12-13 分拣（全部来源）：**Egern 2.22.0 正式版**（App Store 2026-12-11）更新说明写明「Snell v4/v5 nodes with TLS obfs are now refused」，塔台原来会照写 `obfs: tls`——**已改为跳过并计数**（与 Surge 同规则，v4/v5 服务端只有 HTTP 混淆，原本也连不上），新增 `QuanXNewsRegressionTests.testEgernSkipsSnellV4V5WithTLSObfs`；其余新协议记到上面「Egern 2.22.0」一项。Egern 2.22 的 `xtls-rprx-vision-udp443` flow 现在能连，塔台按原值写，不用改。**Stash 5.1.0 正式版**（App Store 2026-12-11）：stash.wiki 已写 `REJECT-NO-DROP` / `REJECT-TINYGIF`，但标注 iOS / Mac 5.1 beta，`.clash` 同一份文件也给 Mac 用，继续换成 `REJECT`（照样拦截）；`proxy-server-nameserver-policy`、Smart 策略组、QUIC ECN 开关、Tailscale 对等中继 / 后量子与导出无关或塔台不写。mihomo v1.19.35 正式版：Snell v6 可选 `userkey`、XHTTP HTTP/2 接收窗口、GOST relay WebSocket，塔台不建模，其余是 bug 修复；「Clash」App TF 1.0.21 (249) 换上 1.19.35，正式版前不动。Surge iOS TF 4058 / 4059、Mac Beta 13080 是 Smart Group 和 Tailscale 上报版本；Shadowrocket TF 3537 修 XHTTP http3；Pharos Pro 1.9.0 TF 新增 SSID 规则（等正式版）；Karing 1.2.27.3013 只改界面；sing-box 1.15.0-beta.1（IKEv2、MASQUE）、Clash Verge 2.6.0-rc、FlClash 0.9.6 预发布、Tailscale v1.106.5、TUIC v2.2.0 都不用改。Anywhere 仍查不到（同 12-11）。

- 2026-12-16 分拣（全部来源）：**Surge Mac 6.13.0 正式版**（Sparkle 13100，2026-12-14）：`client-fingerprint` 已写给 Surge Mac（见上面 Surge TLS 参数一项），`ech-config` 先要解决 ECH 被静默丢掉的问题；Smart Group 3.0 不需要改配置。**Anywhere 3.0 重新上架**（App Store 2026-12-14），12-11 / 12-13 记的「疑似下架」不成立，来源清单和 `anywhere` 目标保留不动。等正式版的有：Loon TF 3.5.5 (1029) 节点出站网口（`interface` / `allow-other-interface`，Sub-Store 2.44.52 已跟进，属第三方实现）和 Tailscale 混合握手；Stash TF 的 SVG 图标、Reality ML-DSA-65 验签（同上面 `pqv` 一项）；QuanX TF 1.10.0 (977)、「Clash」TF 1.0.21 (251/252) / 1.0.22 (254)、Pharos Pro 1.9.0 TF、Surge iOS TF 4053–4059，都与导出无关。Shadowrocket TF 2.2.94 (3537–3543) 只修 XHTTP / HTTP/2 / 模块；Clash Verge Rev 2.6.0（mihomo 1.19.35）、FlClash 0.9.6、Karing 1.2.28.3100 / 1.2.29 预发布、Clash Mi 1.0.34、hiddify-core 6.1.0（App 仍未出正式版，上面 Hiddify 一项继续等）、Hysteria app/v2.14.1、TUIC v2.3.1、Tailscale v1.106.6、sing-box 1.14.9 / 1.15.0-beta.1、mihomo Alpha 都不用改。
- 2026-12-21 分拣（只查了客户端和协议，`--only client --only protocol`；都不用改代码）：等正式版的有 Stash TF（[@StashFeed/297](https://t.me/StashFeed/297)、298）新增 NaiveProxy 节点（HTTP/2，开 QUIC 走 HTTP/3、UDP over TCP，可导入 HTTPS / QUIC 分享链接）和订阅授权令牌，App Store 仍是 5.1.0（2026-12-11），naive 归上面「新协议字段」一项，等正式版和 stash.wiki 写明字段；Loon TF 3.5.5 (1032) 的 MCP 服务、QuanX TF 1.10.0 (981) 的 Tailscale 日志都与导出无关；Hiddify v6.1.1 是 GitHub 预发布，上面 Hiddify 一项继续等。FlClash 0.9.7（界面、Tailscale 入站端口、修 ws REALITY / trojan over ws / ECH 连接）、Clash Party 2.0.6（MCP、TUN 提权、订阅导入修复）、sing-box MT 1.14.13（只写 fixes）、TUIC（Itsusinn）v2.5.0（拥塞控制，协议仍是 v5）都不用改。stash.wiki 两份发布说明哈希变了，正文仍停在 iOS 3.4.0，属误报。Shadowrocket TF 2.2.94 (3550–3559) 只做性能和 bug 修复，「Clash」App TF 1.0.22 (260/261, macOS 214, tvOS 87/88) 只改界面、Tailscale 和规则集加载；ClashMac / Xray / Hiddify 频道是宣传或闲聊。
- 2026-12-23 分拣（只查了客户端和协议，`--only client --only protocol`）：**Shadowrocket 2.2.94 正式版**（2026-12-22）见上面 Shadowrocket 一项，全局「强制指纹」和 Chrome 155 是 App 自己的设置，不用写。**Stash 5.1.1 正式版**（App Store 2026-12-21）只降内存、修选路和崩溃，不含 NaiveProxy，naive 继续等；stash.wiki 两份发布说明哈希又变，正文仍停在 iOS 3.4.0 / macOS 4.2.0，属误报。**Xray-core v26.12.22**（发布页没有更新说明，按提交记录看）：出站移除嵌套的 `vnext` / `servers` 写法，塔台不读写 Xray JSON，不受影响；mux 改名、XMC / XDRIVE / XDNS、finalmask 新增 TURN 塔台都不建模，顺带查出上面的 `fm` 一项。等正式版的有 Pharos Pro 1.9.0 (170) TF 的「NativeProxy Outbound」（原文如此，疑为 NaiveProxy）、Loon TF 3.5.5 (1033) 的 Tailscale HTTPS 证书和 WireGuard 入站透传端口、QuanX TF 1.10.0 (982/983) 的 MCP 服务，后两个都与导出无关。「Clash」App TF 1.0.22 (263–266) 只改策略组编辑和图标；Karing 1.2.29.3209、Clash Mi 1.0.35.3001 预发布只修界面和路径；Hiddify v6.2.1 仍是预发布（App Store 5.9.15），上面 Hiddify 一项继续等。
- 2026-12-25 分拣（全部来源）：查出并修了**服务器写 IP、只有 SNI 没写 Host 的 VMess / Trojan ws 和三种协议的 HTTPUpgrade 节点**（见 HANDOFF，线索来自 Egern TF 2.23.0 (807) 的更新说明）。**mihomo v1.19.36 正式版**：修的两处分享链接解析（带 `=` 填充的旧式 `ss://`、Trojan ws 的 `host`）塔台本来就能读；新增 `type: naive` 出站和 sudoku v2，属于「新协议」。naive 现在有两份字段文档：mihomo [config.yaml](https://github.com/MetaCubeX/mihomo/blob/v1.19.36/docs/config.yaml)（`protocol: https/http/quic`、`udp-over-tcp`、`sni`）和 [stash.wiki](https://stash.wiki/en/proxy-protocols/proxy-types)（`quic: true`、`congestion-controller`，标 Beta、iOS / macOS 5.2+），两边 QUIC 写法不同；等 Stash 5.2 正式版和各 mihomo 系客户端换上 1.19.36 再放开，旧内核遇到不认识的 `type` 整份配置都加载不了。**Loon 3.5.5 正式版**（App Store 2026-12-24）：MCP、规则引擎、Tailnet Lock、节点出站网口，塔台不写，不用改。**Surge iOS 6.1.1**（App Store 2026-12-24）/ **Mac 6.13.1**（13110）只修 bug；脚本这次查到的 iOS 版本仍是 6.1.0，是商店接口缓存，下次会再列出来。Karing 1.2.29.3212、Clash Mi 1.0.35.3002（GitHub 正式，App Store 仍是 1.2.28 / 1.0.34）、sing-box 1.14.11、Sub-Store 2.45.0 都只修 bug。等正式版的有：sing-box 1.15.0-beta.5 弃用 WireGuard peer 的 `allowed_ips`（1.17 移除，[迁移说明](https://sing-box.sagernet.org/migration/#migrate-wireguard-allowed-ips)），和上面 sing-box 1.15 一项一起做；Egern TF 2.23.0 (807)、QuanX TF 1.10.0 (984–986)、「Clash」TF 1.0.22、Pharos Pro 1.9.0 (172–176)、Shadowrocket TF 2.2.95 与导出无关。hiddify-core v6.2.1 已是正式 tag，但 hiddify-app v6.2.1 仍是预发布（App Store 5.9.15），上面 Hiddify 一项继续等；Hiddify TestFlight 名额由满变开放。
- 2026-12-27 分拣（全部来源）：查出并修了**端口跳跃范围越界会让整份配置加载不了**（见 HANDOFF，线索来自「Clash」TF 1.0.23 (273) 的更新说明和 mihomo 1.19.36 的 #3567）；规则里的越界端口塔台原本就会跳过。**「Clash」App 1.0.22 正式版**（App Store 2026-12-27）：支持 NaiveProxy，[文档](https://clash.md/zh/guide/config/outbound/naive)写明字段和 mihomo 1.19.36 一样（`protocol: https/quic`、`udp-over-tcp`、`extra-headers`），`skip-cert-verify` 不起作用，`fingerprint` / `reality-opts` / 客户端证书 / `protocol: http` 会让节点连不上；另认 mihomo 没有的 `congestion-controller`。要做 naive 时可以先只对 `.clashApple` 放开，其他 mihomo 系仍等换上 1.19.36，Stash 等 5.2。Tailscale 网页登录见上面一项。**Surge iOS 6.1.1**（App Store 2026-12-24）只修 bug。Sub-Store 2.46.1 修 Surge 输出空的 `server-cert-fingerprint-sha256`，塔台空指纹本来就不写。都与导出无关的有：Shadowrocket TF 2.2.95 (3570–3576)、QuanX TF 1.10.0 (987) 的 MCP、Pharos Pro 1.9.0 (176) TF、mihomo Alpha（只有修复和依赖更新）、ClashMac 频道的 m-ui。「Clash」TF 1.0.23 等正式版：内核换成 1.19.36，Tailscale 可写 `idle-session-timeout`；sudoku 塔台不建模。Hiddify v6.2.2.b1 仍是预发布（正式版 5.9.15），TestFlight 名额又满，上面 Hiddify 一项继续等。
- 2026-12-28 分拣（全部来源）：查出并修了**指纹名大小写不对或不认识时，REALITY 节点在 mihomo 系客户端里连不上**（见 HANDOFF，线索来自 Karing 1.2.29 和 Hiddify 预发布的修复）。待真机：用 `fp=Chrome` 或 `fp=HelloChrome_133` 的 REALITY 节点在任一 mihomo 系客户端连一次。**Karing 1.2.29.3212 正式版**（App Store 2026-12-27）：更新说明里的「字段校验更严格」指 Karing 自己旧版生成的配置，不涉及塔台导出的 Clash YAML；`karing://install-config` 新增的参数（`download-mode`、`update-interval` 等）都是可选的，不用加。Karing TestFlight 名额开放。Hiddify v6.2.2.b2 以 `draft` 标签发布，仍是预发布（正式版 5.9.15），上面 Hiddify 一项继续等。Hiddify 频道新消息没有文字，Sub-Store 频道是转发和广告，都不相关。
- 2026-12-30 分拣（全部来源）：查出并修了**Hysteria 2 混淆类型不认识或大小写不对会让整份配置加载不了**，并给 Verge、Clash Mi 放开 Snell v6（见 HANDOFF）。**Stash 5.1.2 正式版**（App Store 2026-12-28）只修 bug 和性能，不含 NaiveProxy；TF（iOS 1393 / macOS 627）的 MASQUE P-384、MCP 令牌、StashLink 等正式版，naive 继续等 5.2。**Clash Mi 1.0.35.3002**（App Store 2026-12-28）除内核外没有影响导出的变化。sing-box 1.14.12、sing-box MT 1.14.15 只修 bug；1.15.0-beta.7 的 NetBird 和 `ip_match_ptr` 塔台不写。mihomo Alpha 另有新协议 Tsubasa（Sub-Store 2.46.2 已跟进），归「新协议」，解析时跳过；YAML 里没加引号的小数密码的修复（#3682）不涉及塔台，字符串都带引号。「Clash」TF 1.0.23 (226, macOS) 换上 1.19.36、支持 NaiveProxy，等正式版。Hiddify v6.2.2.b3 仍是预发布（正式版 5.9.15），上面 Hiddify 一项继续等。都与导出无关的有：Shadowrocket TF 2.2.95 (3577 / 3580)、QuanX TF 1.10.0 (988–990)、Xray 两个提交、Loon / ClashMac / Sub-Store 频道的闲聊和广告。Karing TestFlight 名额又满。
- [x] **VMess JSON 链接写 `tls: "reality"` 时按明文导入**（2026-12-25 已修，见 HANDOFF）。待真机：VMess + REALITY 节点在 Shadowrocket、Hiddify「仅节点」各连一次；V2Box 能不能读 `vmess://uuid@…?security=reality&pbk=` 未确认，现在跳过计数。
- [x] **服务器写域名（优选域名）、只有 SNI 没写 Host 的 ws / HTTPUpgrade 节点**（2026-12-25）：用户决定只给分享链接来的节点按 Xray 的规则补 Host，Clash 订阅等其他来源不补，已做，见 HANDOFF。待真机连一个这样的节点。

### 只需写进兼容文档

- [ ] Clash Verge / FlClash 的 TUN 以客户端设置为准；Verge / Clash Party 的「DNS 覆写保护」会先弹确认，可能挡掉塔台写的 DNS 段。
- [ ] Clash App 在 Mac 上也注册了 `flclash://`，同时装两个 App 时给 FlClash 的一键导入可能打开 Clash。
- [ ] Surge：Snell v6 最低版本（iOS 5.20.0 / Mac 6.7.0，协议仍为 beta）、HTTP/2 CONNECT `udp-relay`、`server-cert-verify-name`。
- [ ] ClashMac 的 Sparkle 源地址：从安装包 `Info.plist` 读 `SUFeedURL` 后补进清单。

## 导入配置自带的策略组图标（2026-11-25，用户决定暂不做）

- [ ] TestFlight 群反馈（ESCAPISM）：自己维护的 Surge 配置里写了图标集，导出后图标不认。现状：导出只读塔台按 Emoji 算出的 `tower-icon`（`ConfigurationGenerator.policyGroupIcon`），来源里的 Surge `icon-url`、Loon / QuanX `img-url`、Clash / Stash / Egern `icon` 都不会写出去；纯英文大写组名认不出 Emoji，就没有图标。
- 方案（约半天）：导入时把三种字段统一存成一个参数（如 `tower-source-icon`），只收 HTTPS，QuanX 的 `xxx.system` 只在导出 QuanX 时保留；导出时来源图标优先，没有再走 Emoji 识别，字段名沿用各客户端现有写法。名字的 Emoji 处理不变；Surge 地区组用户自己写了 `icon-url` 就照写；QuanX 大图不替换。塔台不下载图片，只写地址，不碰隐私约束。做时同步把「来源图标 > Emoji 推断」写进 CLAUDE.md 第 6 条，测试覆盖全部写图标的客户端、非 HTTPS 丢弃、内置方案不变。
- 以后再议：详情页让用户手动指定图标。

## 策略组图标（2026-10-19，未发布）

- [x] 2026-10-19 国旗提交 `425b0a7` 已推送，清单已绑定，jsDelivr 回读 187 面一致。
- [ ] App 代码与清单（本地未提交）。
- [ ] 真机看图标：Surge iOS 策略组卡片、Surge Mac、Stash、Clash Verge、QuanX、Loon、Egern；确认 Loon 策略组的 `img-url`、Surge iOS 的 `icon-url` 实际生效。
- [ ] FlClash、Clash Party、ClashMac、Clash Mi 是否显示 `icon`；确认显示的加进 `PolicyGroupIconSupport.drawsIcons`。（名为 Clash 的 App 已按更新说明加入，见「上游更新待处理」。）
- [ ] 导入一份无 Emoji 的方案，确认自动补全的结果和菜单开关。

## 规则集扩展（2026-10-18，未发布）

- [x] 2026-10-18 产物提交 `9da4e71` 已推送，清单已绑定并通过 `--verify-published`（207 个）。
- [ ] App 代码与清单的第二个提交（等用户同意再提交 / 推送）。
- [x] 2026-10-18 真机：Loon、Quantumult X、Egern 下载并命中塔台发布的列表；QuanX「自定义策略」顺序正常；规则分流模式下 telegram.org、广告域名、baidu.com、列表外域名分别命中电报信息、全球拦截、全球直连、漏网之鱼，占位策略 `proxy` 已被 `force-policy` 替换。（首次测试全部显示 `proxy`，原因是 QuanX 处在「全部代理」模式；运行模式要长按右下角按钮切换。）
- [x] 2026-10-18 真机：Surge iOS 的 `[Ruleset]` 和 Stash 的 `type: inline` 规则集加载并命中（「我的规则集」新建无链接规则集测试）。
- [ ] mihomo 系客户端里 `type: inline` provider 的实际加载与命中（mihomo 1.19.31 `-t` 已通过）。
- [ ] Hiddify 4.0 真机引用 SRS；sing-box MT 的 DNS 规则引用纯域名 SRS 后，国内外域名的解析服务器与改前一致（本机 sing-box 1.14.2 已能加载全部 61 个规则集）。
- [x] 2026-10-18 本机实测规则集下载路径：mihomo（按规则）、sing-box MT（`http_client`）、Hiddify（`download_detour`）都经代理；mihomo 的 `proxy:` 已撤回。
- [ ] 评估把 `tower-geoip-cn`（内置 IP 库展开的约 1.16 万段）也发布成 SRS，需先核对 IP 库许可证。

- [x] 2026-10-01 GitHub 提交前全量复核：正式 Xcode 27.1，1,315 项 XCTest（6 跳过、零失败）及 106 项 Swift Testing 通过；原有实机观感待验证项继续保留。

## 首页添加及分享面板的共用布局（2026-10-01，未发布）

- [x] 补测不同滚动位置的订阅分享、展开节点分享、自有节点分享；记录上一轮仅添加面板验收不足。
- [x] 共用侧滑层采用单行原生容器，保留左右侧滑、删除确认、尺寸测量及可视区预热，不改业务数据。
- [x] 同一真机隔离样本、各 3 次：订阅分享松手 73 → 51 ms，自有节点分享 110 → 61 ms，展开节点分享 49 → 44 ms；不是整段动画时长或无掉帧证明。临时测量代码已移除。
- [x] 真机底部回弹、本地节点删除/菜单、订阅双向侧滑通过，截图核对通过。
- [x] 系统分享预览头部下拉真机复查通过（17.900 s）。
- [x] 添加面板带键盘下拉最终真机复查通过（62.689 s）；测试兼容第三方键盘焦点，并处理系统粘贴授权提示；此前失败录屏保留。
- [x] 全量 1,315 项 XCTest（6 跳过）有 1 项临时端口冲突失败，该项单独复测通过；106 项 Swift Testing 通过。保留首次失败证据。
- [x] 正式 Xcode 27.1 覆盖安装 1.0.22（60）并正常启动，保留数据，未发布。
- [ ] 用户实际数据下复测添加、订阅及节点分享的下拉收回观感。

## 首页添加面板下拉收回卡顿（2026-10-01，未发布）

- [x] 用户 345 ms 卡顿日志定位到下拉松手后的 sheet / 首页原生列表集中布局；保留卡片高度，仅挂载可视区及上下各一屏的侧滑 `List`，保留原生双向删除和原有底部回弹结构。
- [x] 同一真机隔离 1,000 节点样本对照：松手事件平均 362 ms → 55 ms（各 3 次，约降低 85%）；带键盘下拉用例通过。不是整段动画耗时或零掉帧证明。临时探针已移除。
- [x] 最终源码：1,315 项 XCTest（6 跳过、零失败）及 106 项 Swift Testing 通过。模拟器 11 项中 10 项通过，包含草稿、剪贴板、底部回弹、双向删除和规则页；相关截图已核对。
- [x] 手动添加键盘测试两次在过早检查 `isHittable` 处失败，随后实际点击及收起断言成功；改为等待按钮可点击后复跑通过（19.230 s）。最终移除探针后的带键盘下拉复查通过（85.038 s）。
- [x] 正式 Xcode 27.1 覆盖安装 1.0.22（60）及启动成功，保留数据；未发布。
- [ ] 用户实际数据复测：首页右上角添加 → 下拉收回，核对观感和开发者卡顿检测。

## 用户选定的两处界面调整（2026-09-30，未发布）

- [x] 10-01 文案收短后的 65 项相关测试通过，本地化 1,114 条 PASS；1.0.22（60）已覆盖安装并启动，保留数据。
- [x] 设置只调整订阅提醒、节点配置、连接的分组；菜单标题按 10-01 要求改回「编辑」，动作缩短为「隐藏 Emoji」/「显示 Emoji」，仍随状态变化。其余已回退的设计改动不恢复。
- [x] 全量 1,315 项 XCTest（6 跳过、0 失败）与 106 项 Swift Testing 通过；3 项相关 UI 回归、Mac 构建及双向 Emoji 菜单实测通过；本地化 1,113 条 PASS。
- [x] 通过正式工具链覆盖安装 1.0.22（60），保留数据；首次脚本启动失败后单独启动已确认成功。

## 规则统计在启动同步后再次闪动（2026-09-30）

- [x] 用户确认开启 iCloud，并反馈数字先显示、1–2 秒后再次闪动。上一轮首屏测试不足，不能认为问题关闭。
- [x] 旧实现复现：同步应用同规则快照会清空已显示的统计；两项模型回归、一项进入后延迟同步 UI 回归先失败。
- [x] 修改快照应用时的规则缓存失效条件：规则未变不清空、不重算；真规则变更保留旧显示直到新摘要准备完毕，同时导出立即使用最新规则。
- [x] 隔离修复副本：Mac Catalyst 1,315 项 XCTest（37 跳过、零失败）及 106 项 Swift Testing 通过；iOS 26.5 三项 UI 回归通过，包含延迟同步期间连续 6 秒检查条数与组数存在。系统日志确认同步完成，测试截图核对通过。录屏未可靠覆盖规则界面，不计为逐帧验收。
- [x] 正式 Xcode 27.1 覆盖安装 iPhone 1.0.22（60）并启动成功；保留数据，未发布。
- [ ] 用户真实 iCloud 数据实机复测。模拟器使用本地云端替身，不能替代手机实际同步后的观感。

## 规则标签首次进入性能（2026-09-30）

- [x] 将首次卡片所需的规则解析、定制合并和计数移到后台；取消和 revision 校验防止过期结果写回；未添加自定义规则时跳过预览所不需要的全文读取。
- [x] 移除首轮整页加载指示并稳定卡片布局；用户后续复测仍发现统计行闪动。上一轮几何断言未覆盖「— → 数字」和策略组数量更正，不能据此宣称首次进入无闪烁。
- [x] 新增回归已在旧实现复现首次可见仍带占位数字；改为根页面后台预热、统计就绪后进入规则，合并重复准备任务，并在改选其他标签时取消待进入操作。
- [x] 本轮隔离副本回归：旧实现首次真实统计断言先失败；修正后 iOS 26.5 两项 UI 测试通过（首次显示已有真实条数、无占位，返回与编辑正常），截图核对 3,529 条、11 组。Mac Catalyst 全量 1,313 项 XCTest（37 项平台/环境跳过、零失败）和 106 项 Swift Testing 通过，覆盖待进入取消和一次共享准备。
- [x] 本轮统计首帧修复副本已用正式 Xcode 27.1 和安装脚本覆盖安装 iPhone 1.0.22（60）；安装与启动均成功，保留数据，未发布。
- [x] 上一轮布局修复的隔离副本全量通过：1,311 项 XCTest（7 跳过、零失败）、106 项 Swift Testing 和 2 项 UI 回归（包括顶部统计横向位置稳定）。最新独立修复包已覆盖安装并启动 iPhone。隔离了同期进行中的设计改动与共享模拟器重装干扰；结果不代表变化中的完整工作区。
- [x] 十万条规则模拟器用例：同步卡片数据路径由约 130.69 ms 降至准备完成后的 0.10–0.16 ms，验证准备期间主线程可响应。不是手机整页耗时或帧率证据。
- [x] TowerTests：1,311 项 XCTest（6 跳过、零失败）及 106 项 Swift Testing 通过；取消、过期结果、规则优先级、分组计数均有覆盖。冷启动进入规则、切走再返回及打开编辑，与编辑中移除目录条目的 2 项 UI 回归通过；截图核对通过。
- [x] 正式 Xcode 27.1 构建，覆盖安装 iPhone 1.0.22（60）并成功启动，保留用户数据；未发布。
- [ ] 用户真实数据实机复测最新防闪烁包：划掉 App → 重开 → 立即点击底部「规则」，重复两三次，观察首次进入是否闪烁及已开启的卡顿检测。仍有长卡顿时采集对应的主线程堆栈继续定位，不以模拟器耗时代替实机结论。

## Mac mini M2 实测记录（2026-09-29，进行中）

环境：Mac mini M2，macOS 26.3.1(a)，塔台 1.0.21 (59) Debug Catalyst；本轮使用与当前工作区一致的源码构建。通过屏幕共享实际操作；配置文件检查、导入、启动和实际连接分别记录。

| 项目 | 实际结果 | 尚待验证 |
| --- | --- | --- |
| 测试订阅导入 | UI 成功添加，25 个节点；原始 26 条 URI 中的 `naive+https` 未进入节点列表。其余为 VLESS 9、VMess 5、SS 4、Hysteria2 4、Trojan 3。 | Naive 输入的产品支持边界；各客户端连接结果。 |
| ACL4SSR 全分组 → SFM 1.14.2 | 塔台一键导出成功唤起 SFM，确认导入后产生 968,630 字节完整 JSON；23 个兼容节点、2 个跳过。奈飞 selector 首项为「🚀 节点选择」，两个出站保留 uTLS。 | 系统网络扩展已获用户确认并启用；启动、内存、DNS、规则命中与连接未验收。Mac SFM 结果不等同于 iOS sing-box MT。 |
| 远程 DNS 设置（M2 UI） | 旧方案预填 `8.8.8.8` / `1.1.1.1`；删空后保存出现「请至少保留一个远程 DNS 服务器」；保存 `8.8.8.8` 后重新一键导入 SFM，实际 `config_2.json` 的 `remote` 为 HTTPS `8.8.8.8:443`、detour 为「🚀 手动切换」。三项通过。 | 实际 DNS 请求与分流仍需启动客户端验证。 |
| FlClash 0.8.98 手动文件导入 | 完整 YAML 在配置页添加成功并加载：25 节点、29 组、10,410 条规则；实际配置保留 `#🚀 手动切换&ecs=…` 及 `direct-nameserver`。UI 延迟测试全部节点有成功延迟（约 71–158 ms），44 XHTTP 为 127 ms、53 Encryption 为 74 ms；「奈飞视频」默认选中「🚀 节点选择」。 | SSH 经应用实际监听端口请求：gstatic 204、国内/国外站 200；连接页证实 `8.8.8.8:443` 经手动组、国内站 `GeoIP(cn)` → DIRECT、国外站经漏网之鱼 → 节点选择。测试后已停止代理。仅一键导入仍误唤起其他 Clash。 |
| Clash Mi 1.0.30 (1605) / 官方 Tailscale | 塔台生成的完整 YAML 手动文件导入成功；扩展启用后 UI 显示已连接，实际核心为 mihomo 1.19.31。经应用的 loopback 代理访问 M4，Tailscale IP 与 MagicDNS 均首次成功返回预期正文及 HTTP 200（约 2.865 s / 35 ms）；应用实际核心 delay API 的 HTTPS 测试 25/25 成功，包括 44 XHTTP 和 53 Encryption。 | 本轮 TUN 关闭，仅验证应用实际代理服务；家里子网与重启身份复用仍待验证。首次授权后曾出现启动超时，重新连接后成功。 |
| Clash Mi / ACL4SSR 标准保护 | UI 导入并连接完整配置，实际加载 25 节点、10,410 条规则；「奈飞视频」默认选「🚀 节点选择」。关闭客户端 DNS 覆写并重连后，实际配置保留塔台的 ECS DoH 与 direct-nameserver；日志证实 8.8.8.8:443 经手动组，国内站命中 GeoIP → 全球直连 → DIRECT（200），国外站走漏网之鱼 → 节点选择（200），gstatic 返回 204。扩展 RSS 单次快照 70,256 KiB。 | TUN 关闭，经应用实际 loopback 代理验收；严格保护与系统接管另测。客户端默认开启 DNS 覆写，直接导入会替换塔台 DNS，必须区分。 |
| 客户端准备 | 新装官方 Clash Mi 1.0.30 (1605)、FlClash 0.8.98、Hiddify 4.1.1、SFM 1.14.2，下载包 SHA-256 与官方发布资产一致。 | 安装完成不代表兼容性通过，继续逐项实测。 |

### 独立内核实测（不能替代客户端 UI / 网络扩展验收）

在 M2 上运行；保留塔台导出的节点、DNS 和完整 ACL4SSR 规则，仅把入口改为 `127.0.0.1` 的独立 mixed 端口，隔离控制端口及缓存，不开启系统代理或 TUN。每个节点通过内核 delay API 实际请求 HTTPS `generate_204`，不是只测 TCP 端口；结束后测试进程均退出。

| 内核 / 输入 | 结果 | 限制或发现 |
| --- | --- | --- |
| sing-box 1.14.2 / SFM 实际收到的 JSON | 两份完整 JSON 均 `check` 退出 0；含 11,605 条国内 CIDR 的配置成功启动；23/23 个可导出节点请求成功。含 uTLS 的 VLESS Reality + gRPC、Trojan Reality 分别为 303 / 166 ms。 | 44 XHTTP、53 VLESS Encryption 不在本目标可导出节点内；不能将 CLI 结果写成 SFM 网络扩展、iOS MT 或其他客户端通过。 |
| sing-box 标准 DNS / 8.8.8.8 | 日志证实 DNS 的 `8.8.8.8:443` 经测试节点发出；`www.volcengine.com` 解析得到国内地址、命中 `tower-geoip-cn` 并由 `DIRECT` 连接，HTTP 200；`example.com` 走代理、HTTP 200；gstatic 返回 204。 | 单次运行 RSS 72,256 KiB（约 70.6 MiB）；不是峰值或长期内存泄漏测试。 |
| Mihomo Party 1.5.12 自带 mihomo 1.18.10 / 本轮生成的完整 YAML | `#🚀 手动切换&ecs=114.114.114.0/24&ecs-override=true` 被接受；完整配置校验及启动通过；23/25 节点成功。 | 44 VLESS Reality XHTTP、53 VLESS Encryption 返回 delay API 503。初次 GeoIP 数据下载超时；提供本地 Country.mmdb 后校验通过，需与配置语法失败区分。 |
| 同一 YAML / mihomo 1.19.31 | 25/25 节点成功，包括上述 44 和 53；国内测试站 200、gstatic 204、国外测试站 200。 | 单独运行新内核作为版本对照，没有据此宣称已升级或验收 Mihomo Party UI。 |
| mihomo 标准保护 | 输出无 `fallback`、有 `direct-nameserver`，最终 GEOIP 不带 `no-resolve`；1.18.10 日志证实 8.8.8.8 经节点请求、国内站命中 `GeoIP(cn)` → `DIRECT`、国外站命中兜底代理。节点域名及国内直连的 DNS 解析成功。 | FlClash 与 Clash Mi 实际加载、标准保护分流已通过；严格保护模式仍待继续。 |
| mihomo 1.19.31 严格保护 | M2 塔台 UI 切换严格保护并分享得到完整 FlClash 目标 YAML：25 节点、10,410 条规则，无 `fallback` / `direct-nameserver`。隔离 CLI 运行后 25/25 节点 HTTPS 请求成功；国内站 200、国外站 200、gstatic 204。日志证实 8.8.8.8:443 经手动组，国内站 GeoIP(cn) → DIRECT、国外站兜底代理。RSS 单次快照 53,888 KiB。 | CLI 测试关闭 TUN，结束后进程已退出；Clash Mi UI 已显示此文件「添加成功」，但受远程点击被识别为长按影响，尚未完成选用与连接，不算 Clash Mi 严格保护通过。 |
| 本轮私密订阅生成回归 | `LocalCompatibilityCorpusTests` 在 iPhone 17 / iOS 26.1 模拟器通过（1 项、0 失败），生成各目标客户端的节点及完整配置。 | 只作为当前源码生成证据，不替代客户端兼容性测试。 |

### 实测发现与继续条件

- **FlClash 一键导出误唤起**：M2 已安装 FlClash 0.8.98 和 Clash 1.0.12；在塔台选 FlClash 并点击一键导出，实际出现 Clash 的添加配置确认框。首次启动完成后再次复测仍误唤起 Clash，两次均取消；需继续核对 macOS URL Scheme 路由，不能标为 FlClash 一键导入通过。
- **FlClash 首次启动**：先前出现免责声明；12:28 恢复屏幕操作后弹窗已消失，可进入仪表盘及配置页。
- **SFM 网络扩展**：导入已完成，用户确认后，SFM 与 Clash Mi 网络扩展均为 `activated enabled`；这只证明扩展已启用，尚不代表 TUN / 系统流量验收通过。
- **屏幕控制恢复**：11:53 后曾因本机锁定中断；12:28 已恢复操作。中断期间补做 SSH 独立内核测试，继续 Hiddify DNS、Clash Mi / FlClash / Loon / Egern / Shadowrocket / QuanX 的剩余 UI、规则命中及往返测试。
- **样本与设备边界**：本次订阅没有 AnyTLS，不能覆盖 Anywhere 的 AnyTLS 逐原因提示；没有反馈者原始 VMess 复制片段，不能关闭该项。官方 Tailscale Key 已由用户提供，M4 已在线并启动私有测试服务，M2 验证进行中；子网审批、受控 iCloud 第二设备、iPhone Instruments / 真机触摸 / VoiceOver 另需相应环境。既有明确暂缓事项不据本轮核心测速结果解除。

本轮私密输入、客户端配置与详细本地证据保存在被 Git 忽略的 `.artifacts/todo-m2-20260929/`；不在本文记录订阅地址、节点凭据或设备标识。

## 首页底部回弹（2026-09-30，用户真机复测通过）

- **真机验收**：最终版本覆盖安装后，用户复测反馈「可以了」，本次首页底部回弹不自然的问题关闭；该确认不代表更大节点规模的启动与内存性能已完成量测。
- **用户录屏补充**：第一轮优化后仍有异常；60 fps 录屏中，回弹中段约停住 0.12 秒，随后一次跳过约 26 pt。CPU 降低和最终落点正确均不能据此认定回弹流畅。
- **本轮调整**：首页外层改为普通 `VStack`，让卡片布局在滚动与回弹期间保持存在，避免外层懒加载反复创建/回收包含原生 `List` 的卡片；订阅展开后的节点列表继续懒加载。保持系统回弹参数、双向侧滑删除、长按菜单、展开、勾选及间距。
- **已撤回的对照**：尝试 iOS 27 的容器侧滑接口，回弹测试通过，但自有节点和订阅横滑后未出现删除按钮；两种接口写法均未通过，已完整撤回，不能把缺少删除交互的结果作为性能验收。
- **最终基础验证**：iOS 27 模拟器的底部回弹、自有节点删除、订阅双向删除 3 项 UI 测试全部通过（覆盖长按、展开、取消和确认）；MotionDesign / RepositoryConsistency 58 项通过。录屏抽帧未再观察到用户视频中的中途停顿再跳位；落点断言只能保证最终位置，不能替代真机动画验收。
- **性能取舍**：外层普通栈会提前准备更多卡片；第一轮对照的自动化 CPU 比懒加载更高，因此本轮不宣称整体性能或启动速度提升，优先验证回弹连续性。更多自有节点规模下的启动与内存成本仍需单独量测。
- **安装**：正式版 Xcode 27.1 构建的最终 1.0.22（60）已重新覆盖安装并启动实体 iPhone，保留原有数据，没有升级版本或发布；测试用 iOS 27 模拟器已清理。
- **验证边界**：真机 UI runner 此前在建立连接前退出（code 74），没有执行手势；本轮不重复尝试相同阻塞。真机自然度以用户手动复测确认为依据，与模拟器录屏、自动化测试及安装结果分别记录。证据仅保留在被忽略的 `.artifacts/home-bottom-bounce/`。

以下为 **9 月 30 日第一轮对照**，已被用户录屏证明不足以解决问题：

- 自有节点曾改为首页外层 `LazyVStack` 的逐行子项。iOS 26.5 模拟器中，新增的底部回弹落点用例和自有节点删除回归通过，MotionDesign / RepositoryConsistency 58 项通过。
- 同一自动化流程三轮均值：CPU 指令 30.407M → 16.333M kI，CPU 时间 3.246 → 2.120 秒。包含 XCTest 手势和辅助功能查询开销，不能表示单次回弹延迟或真机帧率。普通 `VStack` 对照的流程 CPU 更高；后续以用户实际运动轨迹为依据重新验证这一取舍，不能将该降幅用于最终方案。
- 第一轮 1.0.22（60）曾覆盖安装并启动实体 iPhone，保留数据；用户随后录屏反馈回弹仍不自然。

以下为 **9 月 29 日历史记录**，其中的对照没有覆盖本轮改动：

- 用户反馈：滑到首页底部时回弹「有点卡顿，不流畅」。已把「订阅」「自有节点」两个内层 `LazyVStack` 改回 `VStack`，用户说仍然不流畅。
- **主要嫌疑**：自有节点卡片的 `CardSwipeDeletion`。每张卡片渲染两遍（隐藏的测量副本加一份原生 `List`），而内层改成 `VStack` 后，滑到底部附近时这些 `List` 会一次性全部创建。
- **真机对照**：iPhone，1000 节点测试数据，其中 40 个自有节点；先滚到自有节点区，再上下滑，各 5 轮。
  - 带滑动删除：每轮 CPU 指令 25.0M kI，CPU 时间 6.47 秒。
  - 不带：13.1M kI（少 48%），5.14 秒。
  - 两者帧率都约 83.7 fps，XCTHitchMetric 都记为 0 次卡顿。
  - 这组测的是卡片已创建好之后的滚动，没有覆盖「第一次滑到底、卡片一次性创建」那一刻。按用户要求中断，没有测完。
- **下一步**：从顶部冷启动、一路滑到底再回弹，对比带和不带滑动删除（测试写法见本次记录，未提交）。如果确认是它，可选方案：
  - 首页卡片去掉滑动删除，删除保留在长按菜单和管理页。
  - 自有节点区改用一个共享的 `List`。

## GitHub Issues 状态（2026-11-11 核对）

2026-11-11 已回复并关闭：#51（Anywhere 一键导入改发 AJSON，真机通过，未发布）、#49、#50、#22（1.0.31 修复）、#45（1.0.30 上线）、#48（已有内置 Tailscale 写法，`[Proxy]` 不随方案保存）、#11（不计划支持 iOS 16）。更早关闭的见 git 历史。

**部分完成**
- [#31](https://github.com/pengchujin/tower/issues/31) Self-Configuration 的地区组匹配不到节点：它是导入方案，地区组按节点名正则匹配。节点详情里的「手动地区」只影响界面和内置预设的 IP 库分组，不影响名字正则。报告者想要的「重命名覆写 / 手动归类」还没做。
- [#13](https://github.com/pengchujin/tower/issues/13) 代理链：策略组已有「中继（relay）」类型；节点级前置代理（mihomo `dialer-proxy`、Surge `underlying-proxy`）还没有。

**未做（功能建议）**
- [#52](https://github.com/pengchujin/tower/issues/52) 「添加网站」增加 GEOIP、IP-ASN、SRC-IP-CIDR、PROTOCOL、AND/OR/NOT：要按 `RoutingRuleCapabilities` 逐客户端处理。
- [#53](https://github.com/pengchujin/tower/issues/53) DNS 保护模式说明，导出预览显示解析链路及对代理策略组的依赖。
- [#54](https://github.com/pengchujin/tower/issues/54) 规则方案菜单直接导出 INI 文件 / 系统分享。
- [#55](https://github.com/pengchujin/tower/issues/55) 支持 Pharos Pro：**2026-12-04 已从 stash 恢复并改为一键导入（`pharos://install-config?url=`，2026-12-04 真机导入成功）**；还要真机看策略组图标和 SSH / MASQUE / TrustTunnel / Hysteria 1 连通，见 HANDOFF。以下为 11-18 记录。2026-11-18 调研：导入 Clash.Meta YAML；官网已失效，能力只能看 TF 频道 [@Pharos_x_Announcements](https://t.me/s/Pharos_x_Announcements)。真机 App Store 版 1.8.7（`com.pharospro.kuaizhu`）没有注册 `pharos` / `pharospro` / `kuaizhu` 等任何自有 Scheme（LaunchServices 115），`pharos://install-module` 是 1.8.8 TF 才加的，也没有整份配置的导入路由，所以只能文件分享。已写好的实现（`ClientTarget.pharos`、局域网格式、图标、测试、文档）存在本机 `git stash`「wip: Pharos Pro target (issue #55)…」，用 `git stash list` 找到后 `git stash apply` 恢复。1.8.8 上架后：重测 Scheme（`clash` / `clashmeta` 等没测完）、分享面板、策略组图标、SSH / MASQUE / TrustTunnel / Hysteria 1 连通。
- [#35](https://github.com/pengchujin/tower/issues/35) 测速后自动剔除或隐藏超时节点：需要设计连续失败阈值、刷新后沿用、一键恢复。
- [#16](https://github.com/pengchujin/tower/issues/16) Base Profile / 原样保留模式：很大的功能，需要单独设计。

## DNS：待真机验证与后续（2026-09-29）

- **Hiddify**：按 hiddify-core `main` 分支源码（`v2/config/builder.go` 的 `BuildConfig` / `setOutbounds` / `setRoutingOptions`，`dns.go` 的 `setDns`）：
  - Hiddify 只保留导入配置里的单个节点，`selector` / `urltest` 策略组、route 规则和 DNS 都会被它自己的设置替换。即使开了 `enable-full-config`，后面也照样整段覆盖。
  - 分流由它的「地区」选项决定，比如选中国就用 geosite-cn / geoip-cn 直连；DNS 用它的「远程 DNS / 直连 DNS」。
  - 也就是说，塔台给 Hiddify 生成的策略组、ACL4SSR 规则和 DNS 都不生效，给它套 `SingBoxDNSPolicy` 没有意义。
  - **待决定**：先在 M2 上导入一次，确认 4.1.1 确实如此。确认后，Hiddify 目标改为只导出节点，并在导出页提示在 Hiddify 里把「地区」设为中国。

## Codex 审查修复：待真机验证（2026-09-29）

- **Loon**：确认 `AND,((DOMAIN-SUFFIX,x),(NOT,((DOMAIN,x)))),REJECT` 能导入，而且只拦子域名、不拦 x 本身。
- **Clash Mi**：用一份每个组都带 DIRECT 的方案，确认隐藏的「DNS 自动选择」组不在界面上显示，DNS 经它走代理。

## 规则优先级（issue #40 后续，2026-09-29）

- **真机**：
  - 在拖动过策略组的手机上升级，应当看到一次「规则匹配顺序已恢复…」提示。
  - 导出后，`openai.com` 应当先命中「💬 Ai平台」。
- 「让某个网站走某个组」已由 issue #45 的「我添加的规则」解决（永远最先匹配）。不做拖动改优先级：列表要和客户端面板顺序一致，见 CLAUDE.md 第 26 条。

## 策略组详情与补充规则（issue #45，2026-10-14）：待真机验证

- 规则定制列表、规则首页「查看策略组」、导出到 Stash 后的策略组面板，三处顺序一致；拖动后三处一起变，规则匹配顺序不变。
- 策略组详情里直接改名称、策略类型、候选顺序，返回后再进入仍是新值，导出生效。
- 规则列表查看页按类型筛选、搜索正常。
- 在「💬 Ai平台」添加新网站后导出，该域名排在所有规则最前，客户端里确实走 Ai平台；刷新方案、iCloud 同步后仍在。
- Mac 版：拖动、详情页滚动和返回正常。

## 节点与策略组：待真机验证（2026-09-29）

- **Anywhere**：导出页「已跳过」列表里，每个 AnyTLS 节点现在会显示具体原因。如果原因是「跳过证书校验」，说明订阅本身要求不校验证书，Anywhere 做不到；如果是某个指纹，把名字告诉开发者。
- **ACL4SSR 全分组（订阅里没有奈飞节点时）**：「🎥 奈飞视频」的默认选项应当是「🚀 节点选择」，不再是直连。
- **sing-box MT**：带 `client-fingerprint` 的节点能正常连接（现在会写 uTLS）。
- **QuanX**：VLESS HTTP 伪装节点能导入、能连接。
- **Egern**：VLESS Reality + gRPC 节点能导入、能连接。这是按文档新放开的组合，之前没有做过真机验证。
- **Loon**：带指纹的 Reality 节点（`tls-profile`）能正常连接。

## 规则导入：待真机验证（2026-09-28）

真实配置测试发现的问题已全部修复，见 [RULE_EXPORT_AUDIT](RULE_EXPORT_AUDIT.md#导入这一侧真实配置测试2026-09-28-晚)。需要在手机上确认：

- **666OS / qichiyuhub 这类 MRS 配置**：导入后导出到 Clash Mi（mihomo 内核），配置能加载，规则集能下载并生效；导出到其他客户端时，兼容性提示里是按规则集列出的「无法读取 MRS 规则集」，不再是几千条乱码。
- **带 `clash-classic:` 的第三方 `.ini`**：能导入，blackmatrix7 规则集的规则都在。
- **Surge 配置导出到其他客户端**：兼容性提示第一条是「N 条拦截规则…已跳过」，配置能正常导入。
- **带 `encrypted-dns-server = h3://…` 的 Surge 配置**：导出到 Clash Mi 能加载（`#h3=true`），导出到 sing-box MT 时 DNS 可用。

## 分流规则导出：待真机验证（2026-09-28）

审计发现的问题都已修复，见 [RULE_EXPORT_AUDIT](RULE_EXPORT_AUDIT.md) 和 [HANDOFF](HANDOFF.md#未发布分流规则导出审计修复2026-09-28)。下面这些只能在真机或客户端里确认：

- **Loon**
  - 导入 ACL4SSR 全分组的完整配置，确认 8 个地区组不再报错、能正常测速。
  - 用一份带屏蔽 QUIC 规则的 Surge 配置，确认 `AND,((PROTOCOL,UDP),(DEST-PORT,443)),REJECT` 生效。
  - 确认 `REJECT-IMG` 可用。
  - 打开远程规则集后，ACL4SSR 会全部内联：看配置能否正常加载，以及加载速度。
- **Shadowrocket**
  - 确认 YAML 导入能识别写在策略名后面的 `pre-matching` / `extended-matching`、`REJECT-NO-DROP` / `REJECT-TINYGIF`、`AND,((PROTOCOL,UDP),(DST-PORT,443)),…`。
  - 远程模式的 `rule-providers` 写法仍然没有验收过。
- **QuanX**
  - 确认 `REJECT-TINYGIF` 换成 `REJECT` 后能正常导入。第一版写成了 `reject-img`，QuanX 报「未知策略或节点」，已修正。
  - 确认保留 `filter_remote` 时，远程列表的域名规则能命中（此时不再写 `host-keyword, .` 兜底）。
- **Egern**
  - 确认 `ip_cidr6`、`asn`、`domain_wildcard`、`user_agent`，以及 `and` / `not` 嵌套写法能被接受并命中。
- **sing-box MT / Hiddify**
  - ACL4SSR 全分组的配置现在约 0.9 MB，其中 `GEOIP,CN` 展开成约 1.16 万条 CIDR。确认导入、启动和内存都正常，国内 IP 能直连。Hiddify 的内核版本可能比官方 1.14 旧。
- **iCloud 第二台设备**
  - 方案同步过来、规则列表还没下载时，导出应提示「部分规则还没下载完成 · 刷新规则」并阻止导出；点「刷新规则」后应能正常导出。
- **可能要按实测放宽的**：Loon / Shadowrocket 的 `PROCESS-NAME`、`DOMAIN-WILDCARD`（Loon）、`SRC-IP`、`SUBNET`，以及 Stash 的 `SRC-PORT` / `IN-PORT`。这些现在都按文档跳过并提示；如果客户端实测接受，再加回白名单。

## Shadowrocket 批量复制的 VMess WebSocket Host 异常（2026-09-24 邮件反馈）

- 旧式 VMess URI 里 `obfsParam` 为 JSON 时原样落入 Host 的分支已于 2026-09-25 修复（`LegacyVMessTests`）。
- 仍待：拿到反馈者脱敏后的原始复制片段，确认是不是同一个原因，并做一次 Shadowrocket 真机往返。不要收集真实订阅链接或节点凭据。
- 反馈者另表示有多项规则调整建议，但邮件没有具体规则与预期结果；待取得脱敏示例后逐项记录。

## Tailscale：剩余验收

- 已实现，见 [HANDOFF](HANDOFF.md#未发布tailscale-内网2026-09-28)。
  - 自建 Headscale：Surge、Stash 3.4、Clash Mi、sing-box MT 实测通过。
  - 官方 Tailscale 账户：Surge（交互登录）和 Stash（Auth Key）实测通过。
- 本轮补充（2026-09-29）：官方 sing-box 1.14.2 在 M2 上加载塔台生成的完整 Tailscale 配置，仅以 loopback mixed 入口替换 TUN；通过 Tailscale IP / MagicDNS 分别读到 M4 私有服务的预期内容，均 HTTP 200（首次请求约 609 / 88 ms）。RSS 单次快照 77,008 KiB，结束后独立内核已退出。此结果属于 CLI，不替代 SFM / iOS MT 图形客户端验收。
- 待验收：
  - Clash Mi 官方账户的设备 IP / MagicDNS 访问已于本轮通过（见上表）；重启身份复用和子网访问仍待验收。
  - sing-box MT 图形客户端官方账户验收仍待完成；本轮 CLI 结果不能替代。
  - 官方账户下访问家里子网尚未单独验证。子网路由需要在管理后台批准。
- 未做：
  - 出口节点（`exit-node`）。
  - Shadowrocket 的格式：Clash YAML 和 Surge 写法都没有向控制服务器注册，官方也没有公开字段，不要猜。
  - Hiddify、Karing 等：等它们正式发布 Tailscale 出站后再评估。
- Stash 以后如果能在客户端里登录（OAuth 上线），可以改成和 Surge 一样：不写 Key，改走交互登录。改之前要先实测确认：
  - 能登录。
  - 重复导入仍然是同一台设备。
- **不做**：
  - 塔台代用户登录 Tailscale、自动获取或生成 Auth Key。2026-09-28 已评估，原因见 [TAILSCALE](TAILSCALE.md#为什么塔台不能自动获取-auth-key)。塔台不代用户生成 Key，也不修改用户账户。
  - 不要把 Auth Key 写给 Surge。Surge 按 Key 的哈希保存身份，写了就会多注册一台设备，也不要为了「只用一次」在导出后删除 Key。

研究入口：[Surge](https://manual.nssurge.com/policies/tailscale.html)、[Stash](https://stash.wiki/en/proxy-protocols/proxy-types#tailscale)、[Mihomo](https://wiki.metacubex.one/en/config/proxies/tailscale/)、[sing-box](https://sing-box.sagernet.org/configuration/endpoint/tailscale/)、[Auth Key 安全](https://tailscale.com/docs/features/access-control/auth-keys/how-to/secure-auth-keys)、[OAuth apps](https://tailscale.com/docs/features/oauth-apps)。

## Stash 3.4：兼容性暂缓

2026-09-06 用户确认目前使用 3.4，并反馈当前最新可用版本仍是 3.4；要求先写文档、等待后续版本。维持现有跳过策略，暂不继续修改实现。

- 待用户恢复此项工作或取得新版本后，先核对实际版本和官方能力。Snell v4/v5、Trojan Reality、VLESS XHTTP 的文档门槛为 iOS 3.6+，不能按文档提前假定已可使用。
- 核实 AnyTLS / SOCKS5 / HTTP Reality 是否被 Stash 接受。旧导出确实丢失 Reality 参数，但这不证明客户端不支持；确认支持后补齐参数，逐节点完成导入、握手及实际请求验证。
- 独立核对原生 SS-over-TLS；不要以已支持 SS 的 WebSocket TLS 插件推断支持原生 TLS。
- 恢复支持时覆盖版本差异和所有导出入口，保留明确的跳过提示；不改写源节点，不将 Reality 静默变成普通 TLS。
- 当前跳过节点清单、已通过客户端反馈及测试/安装记录见 [HANDOFF](HANDOFF.md#stash-34暂缓扩展等待后续版本2026-09-06)。

## Loon 剩余节点待定位（暂缓）

- 2026-09-06 用户要求先记文档、转查 Surge，暂停继续试改 Loon。07、08、01、02 已修好，见 HANDOFF。
- Loon 3.5.0：09、10、11、13 仍失败。13 日志为 QUIC 握手超时且 UDP 收包数为 0，需进一步区分网络/服务端/客户端原因；09 需原始 Reality 参数，不能从其他节点复制公钥。
- 区分漏字段、客户端协议能力和服务端/网络故障。不要仅凭测速失败判定“不支持”并跳过；仅有协议名也不表示完整 TLS / Reality 组合可用。

## Surge 原生 SS TLS 与版本差异（暂记）

- 11 原生 SS TLS 源语义被旧导出丢失；补 `tls=true` / `sni` 后手机仍失败，暂不继续猜字段或替换成 simple-obfs / ShadowTLS。
- 核对明确支持该组合的官方说明或获得运行时握手证据后再决定补齐或跳过。电脑当前是 Mac 6.4.4 (10661)，不能用其检查结果推断更新版本或 iOS 5.21.1 的能力。
- 用户提供的后续版本日志包含 ALPN、ECN、TLS 和 QUIC 修复，没有明确的 SS 原生 TLS 新增声明。若后续在新版电脑验证，先确认版本，隔离测试配置，不影响用户当前代理。
- 13/14 换网络后已恢复；仍需区分网络问题与 ECN 设置的独立影响，不因之前失败过滤 Hysteria2 / TUIC。

## 等待样本或客户端验证

- VMess 名称回退：等用户提供脱敏样本后再改；核对原始返回体、UA 差异及 ps / remarks，不先覆盖服务商原名。
- Surge TLS 失败：需要脱敏错误和对应节点；检查原始 TLS 字段及客户端支持，不以全局关闭证书校验“修复”。
- 订阅 UA 回退 / 兼容格式：确认返回的节点数量和协议没有丢失；配额补请求只读响应头，不能替换原订阅节点正文。
- 同 URL 重复导入：按客户端分别确认覆盖/新增/内部刷新行为。原始订阅嵌入不代表塔台规则和自有节点也会自动更新。
- 代理集合：官方稳定版客户端逐一实测远端格式、策略组动态成员、UA 和下载失败行为；sing-box 社区 provider 示例只能作为研究线索。
- Shadowrocket 的 Salamander 参数、局域网多网卡/路由器场景保留客户端实测，不据生成成功宣称连通。

## 后续评估

- YAML 导出文件命名（2026-09-14 用户建议，待实现）：采用 `塔台-订阅备注-YYYYMMDD-HHmm.yaml`，例如 `塔台-美国节点-20260914-1418.yaml`，便于区分订阅、导出时间及备份恢复；对订阅备注中的文件名非法字符自动做安全处理。实施前明确多订阅合并导出、备注为空及同一分钟重复导出的命名规则，并验证保存与分享后的实际文件名。
- iOS 16 兼容尚未开始，当前最低仍是 iOS 17；需要单独确认收益和替代交互，不降低现有功能质量。
- 真机 Instruments：2026-09-27 已录制三轮并修复（iCloud 合并移出主线程、离屏渲染、规则缓存不再每次保存清空，见 HANDOFF）。还差规则缓存修复之后的一次对比录制，最好用 Release 构建。
- [开发清单](DEVELOPMENT.md)中的真机触摸、VoiceOver、权限和分享回归不能由单元测试替代。
