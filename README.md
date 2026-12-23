# OpenWrt Firmware Builder

Generic **OpenWrt ImageBuilder** project for any official target/profile. Build via GitHub Actions or the local `build.sh` script.

Default preset (overridable): **OpenWrt 25.12.7** / `mediatek/filogic` / `xiaomi_redmi-router-ax6000-stock`.

With default inputs the image matches the **official OpenWrt package set** for the selected `TARGET` / `PROFILE` — nothing is added or removed. Customize exclusively via `extra_packages`, `custom_feeds`, and `github_releases`.

## Build inputs

| Input / env | Default | Notes |
|-------------|---------|-------|
| `openwrt_version` / `OPENWRT_VERSION` | `25.12.7` | OpenWrt release |
| `target` / `TARGET` | `mediatek/filogic` | ImageBuilder target |
| `profile` / `PROFILE` | `xiaomi_redmi-router-ax6000-stock` | Device profile |
| `include_temp_status` / `INCLUDE_TEMP_STATUS` | `false` | Optional LuCI homepage temperature overlay (requires LuCI) |
| `custom_feeds` / `CUSTOM_FEEDS` | *(empty)* | Extra apk feed URLs (`packages.adb` or feed base URL) |
| `github_releases` / `GITHUB_RELEASES` | *(empty)* | Download `.apk` assets from GitHub Releases (`owner/repo`, `owner/repo@tag`, or URL) |
| `extra_packages` / `EXTRA_PACKAGES` | *(empty)* | Packages to install or remove (space-separated) |

When `EXTRA_PACKAGES` includes the exact token `tailscale`, the WAN GRO hotplug overlay `files/etc/hotplug.d/iface/99-tailscale-gro` is staged automatically.

Optional local `.apk` drop-ins can go in `packages/`. When temperature display is enabled, `99-keep-tempstatus` writes the custom paths that actually exist into `/etc/sysupgrade.conf`.

## Recommended `extra_packages`

Copy-pasteable snippets for common customizations. Combine freely.

### Slimming down (only when you are sure you do not need them)

```bash
# No PPPoE
EXTRA_PACKAGES="-ppp -ppp-mod-pppoe"

# No IPv6 helpers (OpenWrt 25.12)
EXTRA_PACKAGES="-odhcp6c -odhcpd-ipv6only"

# No LuCI / headless pure-SSH (no web UI / port 80)
EXTRA_PACKAGES="-luci -luci-light -luci-ssl -uhttpd -uhttpd-mod-ubus"

# Combined slim example
EXTRA_PACKAGES="-ppp -ppp-mod-pppoe -odhcp6c -odhcpd-ipv6only"
```

### Useful additions

```bash
# Tailscale (GRO hotplug is staged automatically when "tailscale" is listed)
EXTRA_PACKAGES="tailscale ethtool"
# With LuCI app:
EXTRA_PACKAGES="tailscale ethtool luci-app-tailscale-community"

# Wake on LAN
EXTRA_PACKAGES="etherwake ethtool"
# With LuCI app:
EXTRA_PACKAGES="etherwake ethtool luci-app-wol"

# Domain Rate Limit from GitHub Releases (+ LuCI app)
GITHUB_RELEASES="Jeremy0730/luci-app-domain-limit" \
EXTRA_PACKAGES="domain-limit luci-app-domain-limit dnsmasq-full -dnsmasq" \
./build.sh

# Domain Rate Limit headless (core only)
GITHUB_RELEASES="Jeremy0730/luci-app-domain-limit" \
EXTRA_PACKAGES="domain-limit dnsmasq-full -dnsmasq" \
./build.sh

# Domain Rate Limit from the apk feed instead of Releases
CUSTOM_FEEDS="https://jeremy0730.github.io/luci-app-domain-limit/" \
EXTRA_PACKAGES="domain-limit luci-app-domain-limit dnsmasq-full -dnsmasq" \
./build.sh

# LuCI homepage temperature display (requires LuCI in the image)
INCLUDE_TEMP_STATUS=true ./build.sh
```

### Example: slim + Domain Rate Limit + Tailscale

```bash
GITHUB_RELEASES="Jeremy0730/luci-app-domain-limit" \
EXTRA_PACKAGES="-ppp -ppp-mod-pppoe -odhcp6c -odhcpd-ipv6only domain-limit luci-app-domain-limit dnsmasq-full -dnsmasq tailscale ethtool luci-app-tailscale-community" \
./build.sh
```

## Third-party packages

ImageBuilder only installs packages listed via `EXTRA_PACKAGES` (on top of the official defaults). Adding a feed or downloading Release assets makes packages *available* — you must still name them (and dependencies such as `dnsmasq-full -dnsmasq`) in `extra_packages` / `EXTRA_PACKAGES`.

### Custom apk feeds (`CUSTOM_FEEDS`)

Accepts one or more feed URLs (space- or comma-separated). Each entry may be a direct `packages.adb` URL or a feed base URL (the script probes `/apk/packages.adb` and `/packages.adb`). Discoverable feed signing keys (for example `…/keys/*.pem`) are installed into ImageBuilder’s `keys/` so signed external feeds work with OpenWrt 25.12 signature checks.

### GitHub Releases (`GITHUB_RELEASES`)

Accepts `owner/repo` (latest release), `owner/repo@v2.4.0` (specific tag), or a GitHub URL. The script queries the Releases API (uses `GITHUB_TOKEN` / `GH_TOKEN` when set), keeps `.apk` assets that match the ImageBuilder `ARCH_PACKAGES` or are arch-independent (`noarch` / `all`), and places them in `$IB/packages/`. It fails with a clear error if the release has no matching `.apk` assets.

## Multi-device examples

| Device | `TARGET` | `PROFILE` |
|--------|----------|-----------|
| Xiaomi Redmi AX6000 (stock) | `mediatek/filogic` | `xiaomi_redmi-router-ax6000-stock` |
| x86_64 | `x86/64` | `generic` |
| Qualcomm IPQ807x | `qualcommax/ipq807x` | *(device profile name)* |
| MediaTek MT7621 | `ramips/mt7621` | *(device profile name)* |

Use the [Firmware Selector](https://firmware-selector.openwrt.org/) to look up the exact profile name for your board. Prefer `*sysupgrade*` images for routers; x86 builds may also produce `*-combined*.img.gz`.

## Build with GitHub Actions

1. Open **Actions** → **Build OpenWrt Firmware**.
2. Click **Run workflow** and set:
   - `openwrt_version` (default `25.12.7`)
   - `target` / `profile` (defaults = Redmi AX6000 stock)
   - `include_temp_status` (default off)
   - `custom_feeds` / `github_releases` / `extra_packages` (optional)
   - `publish_release` (default on)
3. When finished:
   - **Artifacts** contain matched firmware images, `sha256sums.txt`, and `build-info.txt`
   - If publishing is enabled, download from **Releases** (`v<version>-r<run_number>`)

## Local build

Environment: Linux or Windows WSL (Ubuntu). Needs `wget`, `curl`, `zstd`, `make`, `python3`, `rsync`, `build-essential`, and other ImageBuilder dependencies.

```bash
chmod +x build.sh
./build.sh
```

Optional environment variables:

```bash
OPENWRT_VERSION=25.12.7 \
TARGET=mediatek/filogic \
PROFILE=xiaomi_redmi-router-ax6000-stock \
EXTRA_IMAGE_NAME=custom \
INCLUDE_TEMP_STATUS=false \
CUSTOM_FEEDS="" \
GITHUB_RELEASES="" \
EXTRA_PACKAGES="" \
./build.sh
```

Outputs land in `out/`:

- Matched `*sysupgrade*` images (and `*-combined*.img.gz` for `x86/64` when present)
- `sha256sums.txt`
- `build-info.txt` (options, package list, image sizes)

## Directory layout

```
.
├── build.sh                 # ImageBuilder wrapper
├── files/                   # Optional rootfs overlay (temp-status / Tailscale GRO)
├── packages/                # Optional local .apk drop-ins
├── docs/                    # Device-specific notes / migration guides
└── .github/workflows/       # GitHub Actions workflow
```

Redmi AX6000 ImmortalWrt → official OpenWrt notes: [docs/AX6000-OpenWrt-升级指南.md](docs/AX6000-OpenWrt-升级指南.md).

## Related links

- Domain Rate Limit: https://github.com/Jeremy0730/luci-app-domain-limit
- Domain Rate Limit apk feed: https://jeremy0730.github.io/luci-app-domain-limit/
- OpenWrt downloads: https://downloads.openwrt.org/
- Firmware Selector: https://firmware-selector.openwrt.org/
