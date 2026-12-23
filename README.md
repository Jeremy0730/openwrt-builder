# 红米 AX6000 OpenWrt 固件构建器

面向 **Xiaomi Redmi Router AX6000（stock 原厂分区布局）** 的 OpenWrt ImageBuilder 工程，可用 GitHub Actions 或本地脚本一键生成带常用插件的 sysupgrade 固件。

默认目标版本：**OpenWrt 25.12.7**（mediatek/filogic）。

## 可选功能（默认全部开启）

| 功能 | Actions 输入 / 环境变量 | 说明 |
|------|-------------------------|------|
| Tailscale | `include_tailscale` / `INCLUDE_TAILSCALE` | `tailscale` + `luci-app-tailscale-community`，附带 WAN 口 GRO 热插拔脚本 |
| Wake on LAN | `include_wol` / `INCLUDE_WOL` | `luci-app-wol` + `etherwake` + `ethtool` |
| Domain Rate Limit | `include_domain_limit` / `INCLUDE_DOMAIN_LIMIT` | 本地 `luci-app-domain-limit` 2.3.1-r1，并启用 `dnsmasq-full` |
| LuCI homepage temperature | `include_temp_status` / `INCLUDE_TEMP_STATUS` | 自定义 rpcd / LuCI 页面，状态页显示 CPU / WiFi 温度（`Temperature`） |
| Extra packages | `extra_packages` / `EXTRA_PACKAGES` | 额外安装或移除的包（空格分隔，例如 `htop curl -ppp`） |

始终包含：`luci`（沿用 OpenWrt 25.12 默认 mbedTLS：`wpad-basic-mbedtls`、`libustream-mbedtls`、`apk-mbedtls`）。

默认从 mediatek/filogic 配置中排除：`-ppp`、`-ppp-mod-pppoe`、`-odhcp6c`、`-odhcpd-ipv6only`（本机不使用 PPPoE / IPv6）。另请求 `-luci-proto-ipv6`；因 `luci-light` 硬依赖，ImageBuilder/apk 仍会装入该 LuCI 协议辅助包，真正去掉的是 odhcp IPv6 用户态。

固件为 **英文 LuCI**（不包含 `luci-i18n-*-zh-cn` 语言包）。不包含 `luci-app-attendedsysupgrade`。

自定义文件位于 `files/`（按勾选功能选择性打入固件），本地 apk 位于 `packages/`。开启温度显示时，`99-keep-tempstatus` 会把**实际存在**的自定义路径写入 `/etc/sysupgrade.conf`。

> 请使用文件名含 `xiaomi_redmi-router-ax6000-stock` 的 **stock** sysupgrade 镜像，不要刷 ubootmod / `.itb`。

## 用 GitHub Actions 构建并下载

1. 打开仓库 **Actions** 页面，选择 **Build OpenWrt Firmware**。
2. 点击 **Run workflow**，可填写：
   - `openwrt_version`：OpenWrt 版本，默认 `25.12.7`
   - `include_tailscale` / `include_wol` / `include_domain_limit` / `include_temp_status`：功能开关，默认全部开启
   - `extra_packages`：额外包列表（可选）
   - `publish_release`：是否发布到 GitHub Releases，默认开启
3. 等待构建完成：
   - **Artifacts** 中可下载 `*stock-squashfs-sysupgrade.bin`、`sha256sums.txt`、`build-info.txt`
   - 若开启发布，到 **Releases** 下载对应 tag（形如 `v25.12.7-r<run_number>`）；Release notes 含启用的功能与最终 `PACKAGES` 列表

## 本地构建

环境：Linux 或 Windows WSL（Ubuntu）。需要 `wget`、`zstd`、`make`、`python3`、`rsync`、`build-essential` 等 ImageBuilder 依赖。

```bash
chmod +x build.sh
./build.sh
```

可选环境变量：

```bash
OPENWRT_VERSION=25.12.7 \
EXTRA_IMAGE_NAME=custom \
INCLUDE_TAILSCALE=true \
INCLUDE_WOL=true \
INCLUDE_DOMAIN_LIMIT=true \
INCLUDE_TEMP_STATUS=true \
EXTRA_PACKAGES="htop curl" \
./build.sh
```

关闭某一功能时设为 `false`，例如：

```bash
INCLUDE_DOMAIN_LIMIT=false INCLUDE_WOL=false ./build.sh
```

成功后产物在 `out/`：

- `openwrt-*-custom-*-xiaomi_redmi-router-ax6000-stock-squashfs-sysupgrade.bin`
- `sha256sums.txt`
- `build-info.txt`（启用功能与最终包列表）

## 目录结构

```
.
├── build.sh                 # ImageBuilder 构建脚本
├── files/                   # 写入固件的自定义文件（按功能选择性打包）
├── packages/                # 本地 Domain Rate Limit apk
├── docs/                    # 升级与迁移说明
└── .github/workflows/       # GitHub Actions 工作流
```

更完整的 ImmortalWrt → 官方 OpenWrt 迁移步骤见：[docs/AX6000-OpenWrt-升级指南.md](docs/AX6000-OpenWrt-升级指南.md)。

## 相关链接

- Domain Rate Limit：https://github.com/Jeremy0730/luci-app-domain-limit
- OpenWrt 下载：https://downloads.openwrt.org/
- Firmware Selector：https://firmware-selector.openwrt.org/
