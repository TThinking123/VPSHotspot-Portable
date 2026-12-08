VPS 热点便携初始化包
作者：TThinking123 | 开源地址：https://github.com/TThinking123/VPSHotspot-Portable
声明：本工具完全免费开源，仅供个人非商业使用，严禁倒卖或收费打包（详见 LICENSE）。如果你是付费购买的本工具，请立即要求退款。

适用：Windows 10 2004+ / Windows 11 x64、可用的 Wi-Fi Direct 网卡、管理员权限、OpenSSH 客户端。
服务器自动配置：Ubuntu 22.04+ / Debian 12+，root 或免密 sudo，有公网 UDP 连通性和可用的 IPv4 出口。
不能承诺“换任何电脑直接解压就已联网”。新电脑必须先初始化自己的隧道、安装驱动并完成真实手机验收。

怎么用：
1. 解压到固定目录，保留 app 文件夹。
2. 双击 EditConfig.cmd，用记事本填写 Settings.txt；保存后双击 Settings.cmd，授权点“是”，核对配置并回车应用。SSH 密码/私钥口令只在 ssh 窗口输入，不写入本包或日志。
3. 配置完成后，退出其他 VPN/TUN，双击 Start.cmd 开启。首次运行 Start.cmd 也会先进入设置。
4. 手机连接设置中的 Wi-Fi（默认 VPS-Home-IP / ChangeMe2026），DNS 选自动。首次更新 DNS 时建议忽略旧网络再连接。
5. 再次双击 Start.cmd，或右键本版托盘图标关闭；Win+A 不代表这个独立广播的状态。无自动开热点的任务。

换 IP 或 SSH：
先关闭热点，再双击 Settings.cmd。默认读取 Settings.txt；没有 TXT 时兼容 Settings.json。可将自定义 TXT/JSON 拖到 Settings.cmd 上导入，核对后保存到本包的标准配置文件。
SSHHost/SSHPort/SSHUser：登录服务器使用，SSHHost 可为本机 OpenSSH 的连接名。
SSHKeyFile：本机现有 SSH 私钥文件路径；留空表示由 ssh 询问密码。不复制或保存 SSH 私钥内容。
SSHUseSudo：非 root 且已有免密 sudo 时设 true；不支持把 sudo 密码写入脚本。
EndpointIPv4/EndpointPort：WireGuard 公网对端地址和 UDP 端口。
ServerListenPort：VPS 上实际的 UDP 监听端口；有端口映射时可与 EndpointPort 不同。
ExpectedIPv4：手机应显示的公网出口，必须与服务器实测默认出口一致。单独应用层代理产品或其他出口路由方式不由本向导自动处理。
Ssid/WifiPassword：Wi-Fi 名称和密码。


文本配置与纠错：
- Settings.txt 每行写“字段=值”，# 或 ; 开头为整行注释；保存为 UTF-8。无需 JSON 的逗号或反斜杠转义。
- 默认 SSHPort=22、SSHUser=root、SSHUseSudo=false；EndpointPort=443、ServerListenPort=443；Wi-Fi 为 VPS-Home-IP / ChangeMe2026。
- 普通同一地址的 VPS，可只填写 SSHHost=服务器IPv4。对端/出口留空时会建议使用该 IPv4，并在应用前明确展示；不同地址必须分别填写。
- 改 SSHHost 不会覆盖已经明确填写的对端/出口；三者一起变更时分别修改，或清空后两项再让向导建议。服务端实测出口不符合预期时会停止。
- 输入错误不会锁定配置：E 可按编号修改一项，R 从文件重读，O 用记事本编辑，Q 退出；以后仍可再打开。修改字段时回车保留、! 清空。
- 连接或安装失败后，可 R 重试、E 改配置再重试、O 编辑 TXT。有效配置会保存，避免全部重填；错误字段修正前不会开始新安装/连接。
- Settings.txt 优先于 Settings.json；核对通过后两者同步。不要同时编辑两份，推荐只改 TXT。
- 可以写中文别名：SSH地址、SSH端口、SSH用户名、SSH私钥路径、对端IP、公网UDP端口、监听UDP端口、出口IP、热点名称、热点密码。IP/服务器IP 也代表 SSHHost；不要与 SSHHost 重复填写。
- 不允许 SSHPassword 等密码字段，也不要把私钥文件拖入设置入口；密码和口令由 ssh 在本机另行询问。

密钥和复用：
压缩包不含 SSH 密码、SSH 私钥、WireGuard 私钥或原电脑配置。
每台新电脑在 C:\ProgramData\VpsHotspotPortable 生成独立 client.key；VpsHotspotPortable.conf 也含私钥，仅管理员/SYSTEM 可访问。
VPS 私钥仅在 VPS 本机生成/保留，不通过 SSH 输出。现有同工具管理的 wg-hs0 会复用；新客户端分配空闲的 10.203.77.x/32，不复用别人的客户端密钥。
当前你的原配置 C:\ProgramData\VpsHotspot 与本包的配置目录独立；不要同时运行两套热点。
不能把已初始化电脑的 ProgramData 目录复制给别人。只分享本次提供的干净 ZIP。

服务器改动范围：
安装 WireGuard tools / dnsmasq-base / iptables，启用 IPv4 转发，增加专用 UDP、DNS、转发与 NAT 规则，建立专用服务。
不清空现有防火墙、不重启整机、不增加 SSH 登录密钥。若发现不属于本工具管理的 wg-hs0 或地址/端口冲突，会停止并提示。
既有工具管理的配置会先在 VPS 本机备份。修改配置可能已在 VPS 新增客户端，即使后续本机安装失败也不会自动删除它，以免误删其他客户端；可按新客户端公钥单独撤销。

验证与限制：
原电脑的广播、共享、出口和开关已实际检查过；本包中的新初始化向导未在第二台电脑或新 VPS 完整实测。
本包已做 PowerShell/shell 语法、C# 编译、DHCP DNS 协议改写、独立客户端地址分配/复用和敏感文件排除检查。
首次务必关闭手机移动数据/VPN并测 https://api.ipify.org，应为 ExpectedIPv4；再测 DNS、IPv6、WebRTC及两种断线保护。没有这些手机结果不算验收完成。
自动 DNS 下发仍需真实手机确认。其他设备、网卡、系统策略、服务商安全组或 UDP 阻断可能导致启动失败，失败时应保持热点关闭。
电脑不能依靠同一台待连接手机的个人热点作为上游。使用能直连 WireGuard UDP 对端的独立网络。

撤销：
Uninstall.cmd 停止本版通道并撤销本机专用路由/WFP/DNS阻断，保留软件和密钥便于恢复；不删除 VPS 服务或客户端。完整撤销 VPS 需要管理员另行按客户端公钥及本工具规则操作。
不要在运行中移动解压目录。修改后的 Settings.json 含你填入的地址、用户名、密钥路径和 Wi-Fi 密码；再次分享目录前应恢复示例配置，或直接分享原 ZIP。

组件：WireGuard 官方 x64 MSI、微软 Wi-Fi Direct API、WinDivert 官方签名驱动。许可证在 app/installers 与 app/dns 中。

热点私有地址当前支持 Windows 默认 192.168.137.0/24；自定义 ICS 地址不由本向导自动迁移。

服务安装时序修复：新建 WireGuard 服务时，等待它实际完成启动，再设为手动并停止；StartPending/StopPending 状态不重复发停止控制，1061/1062 暂态错误会在限时内重查；权限错误直接提示。原服务停止、错误后的收尾也使用同一逻辑。已做服务状态模拟测试，并已在原机实际停止便携版服务；没有重复执行 VPS 配置。新版完整首次安装仍未在第二台电脑验证。
