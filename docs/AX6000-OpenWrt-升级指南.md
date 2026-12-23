# 红米 AX6000：从 ImmortalWrt 升级到官方 OpenWrt 25.12.7（自带 Domain Rate Limit、Tailscale、Wake on LAN、首页温度）

## 一、路由器现状（SSH 只读检查结果）
- 固件：ImmortalWrt 25.12.1 r37978-cd0a06bfd3fd，内核 6.12.94，目标 mediatek/filogic，包管理器是 apk（不是 opkg）。
- 型号/分区：`xiaomi,redmi-router-ax6000-stock`，即 **stock（原厂分区）布局**，不是 ubootmod。mtd7 = ubi_kernel 30 MiB，mtd8 = ubi 80 MiB。
- 空间：overlay 共 59.7 MiB，已用 21.0 MiB。Tailscale、Domain Rate Limit、etherwake 这些是后来装的，都在 overlay 里。
- 管理地址 192.168.6.1/24，WAN 为 DHCP，时区 Australia/Darwin，Wi-Fi 加密 sae-mixed，国家码 AU。

已装的相关软件：
- **Domain Rate Limit**：自维护包 `luci-app-domain-limit` 2.3.1-r1（https://github.com/Jeremy0730/luci-app-domain-limit），从自定义软件源 https://jeremy0730.github.io/luci-app-domain-limit/apk/packages.adb 安装，签名公钥在 /etc/apk/keys/domain-limit.pem。依赖 dnsmasq-full、firewall4、luci-base。配置文件是 /etc/config/domain-limit，里面有 4 条规则；**总开关 global enabled='0'，目前是关闭状态**，迁移后也会保持关闭。
- **Tailscale**：`tailscale` 1.106.4-r1（tailscaled 27.4 MiB）+ `luci-app-tailscale-community`。状态文件 /etc/tailscale/tailscaled.state 在备份范围内。当前状态 Running，主机名 openwrt-ax6000。防火墙里有 tailscale 区域、lan 与 tailscale 之间的双向转发，以及允许 WAN UDP 41641 的规则。另外还有 ImmortalWrt 附带的 /etc/hotplug.d/iface/99-tailscale-gro。
- **Wake on LAN**：`luci-app-wol` + `etherwake`，配置在 /etc/config/luci-wol（目标 MINI-PC）和 /etc/config/etherwake。
- **首页温度**：来自 ImmortalWrt 自带的 `autocore` 包（/sbin/tempinfo），它给 ubus 的 luci 对象加上 getTempInfo 方法；ImmortalWrt 改过的 luci 首页 System 表格会调用它，显示为 `CPU: 48.6°C, WiFi: 49.0°C 55.0°C`。**官方 OpenWrt 没有 autocore，首页也不显示温度**，需要自己补上。
- 其他：luci-app-attendedsysupgrade，它的服务器指向 ImmortalWrt 的镜像站 https://sysupgrade.kyarucloud.moe；tc-full；wpad-openssl。
- 备份内容（sysupgrade -l）包括全部 /etc/config/*、/etc/tailscale/、dropbear 主机密钥、/etc/apk/repositories.d/customfeeds.list 等。

## 二、官方版本与目标
- 截至 2026-12-23，官方最新稳定版是 **OpenWrt 25.12.7**（r33553-be3d18fc70，内核 6.12.122），同样使用 apk。
- 要选的是 **Xiaomi Redmi Router AX6000 (stock layout)**，profile 名 `xiaomi_redmi-router-ax6000-stock`。刷机文件是 `...stock-squashfs-sysupgrade.bin`。**不要选 ubootmod**，也不要用 .itb 文件。
- 官方软件源 25.12.7 里有：tailscale 1.106.4-r2、luci-app-tailscale-community、luci-app-wol、etherwake、dnsmasq-full、wpad-basic-mbedtls、ethtool，以及各中文语言包。
- 官方源里**没有** luci-app-domain-limit，也**没有** autocore 或温度显示包。

## 三、推荐方式：本仓库 ImageBuilder / GitHub Actions
本仓库把自定义文件和 Domain Rate Limit 包直接打进固件，首次开机即可用，无需 Firmware Selector 的 first-boot 脚本。

本地构建：

```bash
./build.sh
# 或指定版本
OPENWRT_VERSION=25.12.7 ./build.sh
```

产物在 `out/`：
- `openwrt-*-custom-*-xiaomi_redmi-router-ax6000-stock-squashfs-sysupgrade.bin`
- `sha256sums.txt`

也可以在 GitHub 仓库页面打开 **Actions → Build OpenWrt Firmware → Run workflow**，勾选发布 Release，构建完成后到 **Releases** 下载。

固件包含（英文 LuCI，不含 `luci-i18n-*-zh-cn`）：
- tailscale、luci-app-tailscale-community
- luci-app-wol、etherwake
- luci-app-domain-limit 2.3.1-r1
- dnsmasq-full、默认 mbedTLS（`wpad-basic-mbedtls` 等）、ethtool
- 温度显示相关文件与 `99-tailscale-gro`（标签为 `Temperature`）
- `uci-defaults` 脚本，会把上述自定义路径写入 `/etc/sysupgrade.conf`，方便后续升级保留

精简项（相对 mediatek/filogic 默认配置）：不含 `luci-app-attendedsysupgrade`；排除 `-ppp -ppp-mod-pppoe -odhcp6c -odhcpd-ipv6only`（并请求 `-luci-proto-ipv6`；因 `luci-light` 硬依赖，该 LuCI 辅助包仍可能被装入）。

空间：rootfs（squashfs）约十几 MiB，ubi 分区有 80 MiB，空间足够。

### 可选：Firmware Selector（仅官方包）
https://firmware-selector.openwrt.org/?version=25.12.7 只能安装官方软件源里的包，**无法直接加入** luci-app-domain-limit。若只用官方包，可搜索 `Redmi Router AX6000`，选 **Xiaomi Redmi Router AX6000 (stock layout)**，在 Installed Packages 末尾追加：

`tailscale luci-app-tailscale-community luci-app-wol etherwake ethtool dnsmasq-full -dnsmasq -ppp -ppp-mod-pppoe -odhcp6c -odhcpd-ipv6only -luci-proto-ipv6`

Domain Rate Limit 与温度显示仍需刷机后手动安装或复制本仓库 `packages/`、`files/` 中的内容。

## 四、刷机步骤
1. **备份**：LuCI → 系统 → 备份/升级 → “生成备份”，下载 backup-*.tar.gz，存到电脑上。另外建议 SSH 执行 `sysupgrade -b /tmp/backup-before-openwrt.tar.gz`，再用 scp 下载，作为第二份备份。
2. 记录当前配置，以便出问题时核对：`uci export network`、`uci export wireless` 等。
3. 电脑用**网线**连接 LAN 口，不要用 Wi-Fi。
4. LuCI → 系统 → 备份/升级 → “刷写固件”，选择 stock sysupgrade.bin。
   - **勾选“保留配置”**（等同于不加 -n 的 sysupgrade）。因为 ImmortalWrt 25.12 和 OpenWrt 25.12 同属一个系列，配置格式兼容，保留后原来的网络、Wi-Fi、DHCP 静态租约、防火墙（包括 tailscale 区域）、Tailscale 登录状态、Domain Rate Limit 规则、WoL 目标都会保留。
   - 如果刷写时提示元数据或兼容性检查，确认文件名里是 `xiaomi_redmi-router-ax6000-stock`，再继续。
5. 等待 3–5 分钟，不要断电。然后访问 https://192.168.6.1 或 http://192.168.6.1 。

为什么不建议刷写时不保留配置再导入整份备份：备份里有 `/etc/config/attendedsysupgrade`（指向 ImmortalWrt 的 sysupgrade.kyarucloud.moe）、`customfeeds.list`、`/etc/config/ubootenv`、`fw_env.config`、`fw_sys.config`，还有 `/etc/uci-defaults/10_disable_services`。直接整份恢复，可能把 ImmortalWrt 专用设置带过来。勾选保留配置时，这些文件也会保留，但它们不影响正常使用，只需要按下面第五步检查 attendedsysupgrade。

## 五、刷完后的检查
- `cat /etc/openwrt_release` 应显示 OpenWrt 25.12.7；`ubus call system board` 里的 board_name 应为 `xiaomi,redmi-router-ax6000-stock`。
- `apk list --installed | grep -E 'tailscale|wol|etherwake|domain-limit'`
- `tailscale status` 应显示 Running，并且不需要重新登录。
- LuCI → 服务 → Domain Rate Limit：规则应该还在。总开关原来就是关闭的，需要时再打开。
- LuCI → 服务 → Wake on LAN。
- 首页 System 表格中，Kernel Version 下方应出现 Temperature 一行，内容类似 `CPU: xx°C, WiFi: xx°C xx°C`。如果不显示，执行 `/etc/init.d/rpcd restart` 后强制刷新浏览器（Ctrl+F5）。
- 本仓库精简固件**不再包含** `luci-app-attendedsysupgrade`。若从 ImmortalWrt 保留了配置，可忽略或删除 `/etc/config/attendedsysupgrade`（旧值若指向 kyarucloud，切勿再用其在线升级）。
- 软件源：`cat /etc/apk/repositories.d/customfeeds.list` 里应该还有 domain-limit 源，这样以后可以升级 Domain Rate Limit。
- 本仓库镜像首次开机后，温度显示等相关路径会由 `99-keep-tempstatus` 写入 `/etc/sysupgrade.conf`，后续 sysupgrade 更易保留。

## 六、手动补装（如有需要）
把 apk 上传到路由器的 /tmp，然后执行：
```
apk add --allow-untrusted /tmp/luci-app-domain-limit-2.3.1-r1.apk
```
或者按软件源页面上的方法添加 domain-limit 源后执行 `apk add luci-app-domain-limit`。
温度显示需要把 `files/` 里的对应文件放到路由器路径（外加可选的 99-tailscale-gro），然后执行 `/etc/init.d/rpcd restart`。

## 七、回退
ImmortalWrt 的备份文件要保留好。如果需要回退，刷回 ImmortalWrt 25.12.1 的 stock 布局 sysupgrade 文件，并保留或恢复备份。
