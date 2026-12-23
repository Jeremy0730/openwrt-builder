# 红米 AX6000：从 ImmortalWrt 升级到官方 OpenWrt 25.12.7

本仓库是通用的 **OpenWrt Firmware Builder**。下面以默认预设（`mediatek/filogic` / `xiaomi_redmi-router-ax6000-stock`）说明如何从 ImmortalWrt 迁到官方 OpenWrt。默认构建与官方包集合一致；Tailscale、Wake on LAN、Domain Rate Limit、首页温度等通过 `EXTRA_PACKAGES` / `GITHUB_RELEASES` / `CUSTOM_FEEDS` / `INCLUDE_TEMP_STATUS` 按需加入。

## 一、路由器现状（SSH 只读检查结果）
- 固件：ImmortalWrt 25.12.1 r37978-cd0a06bfd3fd，内核 6.12.94，目标 mediatek/filogic，包管理器是 apk（不是 opkg）。
- 型号/分区：`xiaomi,redmi-router-ax6000-stock`，即 **stock（原厂分区）布局**，不是 ubootmod。mtd7 = ubi_kernel 30 MiB，mtd8 = ubi 80 MiB。
- 空间：overlay 共 59.7 MiB，已用 21.0 MiB。Tailscale、Domain Rate Limit、etherwake 这些是后来装的，都在 overlay 里。
- 管理地址 192.168.6.1/24，WAN 为 DHCP，时区 Australia/Darwin，Wi-Fi 加密 sae-mixed，国家码 AU。

已装的相关软件：
- **Domain Rate Limit**：现已拆成 `domain-limit`（无界面核心）与 `luci-app-domain-limit`（LuCI 界面），见 https://github.com/Jeremy0730/luci-app-domain-limit 。通过通用的 `GITHUB_RELEASES` / `CUSTOM_FEEDS` + `EXTRA_PACKAGES` 导入。依赖 `dnsmasq-full`、`firewall4`；界面包另依赖 `luci-base`。配置文件是 `/etc/config/domain-limit`。
- **Tailscale**：`tailscale` +（可选）`luci-app-tailscale-community`；当 `EXTRA_PACKAGES` 含 `tailscale` 时会自动打入 `/etc/hotplug.d/iface/99-tailscale-gro`。
- **Wake on LAN**：`etherwake` +（可选）`luci-app-wol`。
- **首页温度**：官方 OpenWrt 没有 ImmortalWrt 的 `autocore`，需要本仓库 `files/` 里的 LuCI 覆盖（`INCLUDE_TEMP_STATUS=true`，且镜像内需有 LuCI）。

## 二、官方版本与目标
- 官方稳定版示例：**OpenWrt 25.12.7**（同样使用 apk）。
- profile：`xiaomi_redmi-router-ax6000-stock`。刷机文件匹配 `*sysupgrade*`，文件名含 `xiaomi_redmi-router-ax6000-stock`。**不要选 ubootmod**，也不要用 `.itb`。
- 官方源里有 tailscale、luci-app-tailscale-community、luci-app-wol、etherwake、dnsmasq-full、ethtool 等；**没有** domain-limit / luci-app-domain-limit，也没有 autocore 温度显示。

## 三、推荐方式：本仓库 ImageBuilder / GitHub Actions

本地构建（默认就是 AX6000 stock，包集合与官方一致）：

```bash
./build.sh
# 指定版本
OPENWRT_VERSION=25.12.7 ./build.sh
# 精简 + Domain Rate Limit（含 LuCI 界面）
GITHUB_RELEASES="Jeremy0730/luci-app-domain-limit" \
EXTRA_PACKAGES="-ppp -ppp-mod-pppoe -odhcp6c -odhcpd-ipv6only domain-limit luci-app-domain-limit dnsmasq-full -dnsmasq" \
./build.sh
# 纯 SSH、无 80 端口网页后台
EXTRA_PACKAGES="-luci -luci-light -luci-ssl -uhttpd -uhttpd-mod-ubus" ./build.sh
```

或在 GitHub **Actions → Build OpenWrt Firmware → Run workflow** 中填写 `target` / `profile`，并用 `github_releases` / `custom_feeds` + `extra_packages` 导入第三方包；可选打开 `include_temp_status`。产物在 **Artifacts** / **Releases**。

产物在 `out/`：匹配到的 `*sysupgrade*` 镜像、`sha256sums.txt`、`build-info.txt`。

### 可选：Firmware Selector（仅官方包）
https://firmware-selector.openwrt.org/?version=25.12.7 只能安装官方软件源里的包，**无法直接加入** domain-limit。若只用官方包，可搜索 `Redmi Router AX6000`，选 **Xiaomi Redmi Router AX6000 (stock layout)**。

## 四、刷机步骤
1. **备份**：LuCI → 系统 → 备份/升级 → “生成备份”，或 SSH：`sysupgrade -b /tmp/backup-before-openwrt.tar.gz`。
2. 记录当前配置：`uci export network`、`uci export wireless` 等。
3. 电脑用**网线**连接 LAN 口，不要用 Wi-Fi。
4. LuCI → 系统 → 备份/升级 → “刷写固件”，选择 stock sysupgrade.bin，**勾选“保留配置”**。确认文件名含 `xiaomi_redmi-router-ax6000-stock`。
5. 等待 3–5 分钟。有 LuCI 时访问路由器 Web；纯 SSH 版用 SSH / `uci` 管理。

## 五、刷完后的检查
- `cat /etc/openwrt_release`；`ubus call system board` 中 board_name 应为 `xiaomi,redmi-router-ax6000-stock`。
- `apk list --installed | grep -E 'tailscale|wol|etherwake|domain-limit'`
- `tailscale status`；`uci show domain-limit`；有 LuCI 时可在服务菜单里检查 Domain Rate Limit / Wake on LAN。
- 若启用了温度显示：首页 System 表格应出现 Temperature 一行；否则执行 `/etc/init.d/rpcd restart` 后强制刷新浏览器。

## 六、手动补装（如有需要）
把 apk 上传到路由器的 `/tmp`，然后：

```sh
apk add --allow-untrusted /tmp/domain-limit-*.apk
# 需要网页界面时再装：
apk add --allow-untrusted /tmp/luci-app-domain-limit-*.apk
```

或按 Domain Rate Limit 仓库 README 添加软件源后 `apk add domain-limit` / `apk add luci-app-domain-limit`。

## 七、回退
保留好 ImmortalWrt 备份。需要时刷回 ImmortalWrt 的 stock sysupgrade，并保留或恢复备份。
