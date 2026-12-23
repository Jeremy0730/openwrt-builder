# 红米 AX6000 OpenWrt 固件构建器

面向 **Xiaomi Redmi Router AX6000（stock 原厂分区布局）** 的 OpenWrt ImageBuilder 工程，可用 GitHub Actions 或本地脚本一键生成带常用插件的 sysupgrade 固件。

默认目标版本：**OpenWrt 25.12.7**（mediatek/filogic）。

## 固件包含功能

| 功能 | 说明 |
|------|------|
| Tailscale | `tailscale` + `luci-app-tailscale-community`，附带 WAN 口 GRO 热插拔脚本 |
| Wake on LAN | `luci-app-wol` + `etherwake` |
| Domain Rate Limit | 本地打包的 `luci-app-domain-limit` 2.3.1-r1 |
| LuCI homepage temperature | Custom rpcd / LuCI page; status shows CPU / WiFi temperature (`Temperature`) |
| Other | `dnsmasq-full`, `wpad-openssl`, `ethtool`, `luci-app-attendedsysupgrade` |

固件为 **英文 LuCI**（不包含 `luci-i18n-*-zh-cn` 语言包）。

自定义文件位于 `files/`，本地 apk 位于 `packages/`。首次开机时 `files/etc/uci-defaults/99-keep-tempstatus` 会把温度显示与相关脚本路径写入 `/etc/sysupgrade.conf`，便于后续升级保留。

> 请使用文件名含 `xiaomi_redmi-router-ax6000-stock` 的 **stock** sysupgrade 镜像，不要刷 ubootmod / `.itb`。

## 用 GitHub Actions 构建并下载

1. 打开仓库 **Actions** 页面，选择 **Build OpenWrt Firmware**。
2. 点击 **Run workflow**，可填写：
   - `openwrt_version`：OpenWrt 版本，默认 `25.12.7`
   - `publish_release`：是否发布到 GitHub Releases，默认开启
3. 等待构建完成：
   - **Artifacts** 中可下载 `*stock-squashfs-sysupgrade.bin` 与 `sha256sums.txt`
   - 若开启发布，到 **Releases** 下载对应 tag（形如 `v25.12.7-r<run_number>`）

## 本地构建

环境：Linux 或 Windows WSL（Ubuntu）。需要 `wget`、`zstd`、`make`、`python3`、`rsync`、`build-essential` 等 ImageBuilder 依赖。

```bash
chmod +x build.sh
./build.sh
```

可选环境变量：

```bash
OPENWRT_VERSION=25.12.7 EXTRA_IMAGE_NAME=custom ./build.sh
```

成功后产物在 `out/`：

- `openwrt-*-custom-*-xiaomi_redmi-router-ax6000-stock-squashfs-sysupgrade.bin`
- `sha256sums.txt`

## 目录结构

```
.
├── build.sh                 # ImageBuilder 构建脚本
├── files/                   # 写入固件的自定义文件
├── packages/                # 本地 Domain Rate Limit apk
├── docs/                    # 升级与迁移说明
└── .github/workflows/       # GitHub Actions 工作流
```

更完整的 ImmortalWrt → 官方 OpenWrt 迁移步骤见：[docs/AX6000-OpenWrt-升级指南.md](docs/AX6000-OpenWrt-升级指南.md)。

## 相关链接

- Domain Rate Limit：https://github.com/Jeremy0730/luci-app-domain-limit
- OpenWrt 下载：https://downloads.openwrt.org/
- Firmware Selector：https://firmware-selector.openwrt.org/
