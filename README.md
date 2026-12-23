# OpenWrt Firmware Builder

Generic **OpenWrt ImageBuilder** project for any official target/profile. Build via GitHub Actions or the local `build.sh` script, with selectable features, an optional LuCI web UI, and support for pulling custom package repos from GitHub before the image is assembled.

Default preset (overridable): **OpenWrt 25.12.7** / `mediatek/filogic` / `xiaomi_redmi-router-ax6000-stock`.

## Optional features (enabled by default)

| Feature | Actions input / env | Notes |
|---------|---------------------|-------|
| LuCI web UI | `include_luci` / `INCLUDE_LUCI` | Includes `luci`. Set `false` for a headless pure-SSH image (also excludes `uhttpd` / port 80). |
| Tailscale | `include_tailscale` / `INCLUDE_TAILSCALE` | `tailscale` + `ethtool` + WAN GRO hotplug; adds `luci-app-tailscale-community` when LuCI is on |
| Wake on LAN | `include_wol` / `INCLUDE_WOL` | `etherwake` + `ethtool`; adds `luci-app-wol` when LuCI is on |
| Domain Rate Limit | `include_domain_limit` / `INCLUDE_DOMAIN_LIMIT` | Fetches & builds [`Jeremy0730/luci-app-domain-limit`](https://github.com/Jeremy0730/luci-app-domain-limit) (`domain-limit` core always; `luci-app-domain-limit` only with LuCI) and enables `dnsmasq-full` |
| LuCI temperature | `include_temp_status` / `INCLUDE_TEMP_STATUS` | Custom rpcd / LuCI status page temperature row (requires LuCI) |
| Custom repos | `custom_repos` / `CUSTOM_REPOS` | Extra GitHub package repos to fetch/build before ImageBuilder (`owner/repo`, `owner/repo@ref`, or URL; space/comma-separated) |
| Extra packages | `extra_packages` / `EXTRA_PACKAGES` | Extra packages to install or remove (space-separated, e.g. `htop curl`) |

Slim base defaults: keep OpenWrt’s **mbedTLS** stack (no OpenSSL swaps), omit `luci-app-attendedsysupgrade`, and exclude `-ppp -ppp-mod-pppoe -odhcp6c -odhcpd-ipv6only`.

English LuCI only (no `luci-i18n-*-zh-cn` language packs).

Custom overlay files live in `files/` (staged by feature flags). Optional local `.apk` drop-ins can go in `packages/`. When temperature display is enabled, `99-keep-tempstatus` writes the custom paths that actually exist into `/etc/sysupgrade.conf`.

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
   - `include_luci` and the other feature toggles
   - `domain_limit_repo` / `domain_limit_ref` (optional overrides)
   - `custom_repos` / `extra_packages` (optional)
   - `publish_release` (default on)
3. When finished:
   - **Artifacts** contain matched firmware images, `sha256sums.txt`, and `build-info.txt`
   - If publishing is enabled, download from **Releases** (`v<version>-r<run_number>`)

## Local build

Environment: Linux or Windows WSL (Ubuntu). Needs `wget`, `zstd`, `make`, `python3`, `git`, `rsync`, `build-essential`, and other ImageBuilder dependencies.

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
INCLUDE_LUCI=true \
INCLUDE_TAILSCALE=true \
INCLUDE_WOL=true \
INCLUDE_DOMAIN_LIMIT=true \
INCLUDE_TEMP_STATUS=true \
DOMAIN_LIMIT_REPO=Jeremy0730/luci-app-domain-limit \
DOMAIN_LIMIT_REF=main \
CUSTOM_REPOS="" \
EXTRA_PACKAGES="htop curl" \
./build.sh
```

Headless pure-SSH example:

```bash
INCLUDE_LUCI=false INCLUDE_TEMP_STATUS=false ./build.sh
```

Outputs land in `out/`:

- Matched `*sysupgrade*` images (and `*-combined*.img.gz` for `x86/64` when present)
- `sha256sums.txt`
- `build-info.txt` (features, package list, image sizes)

## Directory layout

```
.
├── build.sh                 # ImageBuilder wrapper
├── files/                   # Optional rootfs overlay (feature-gated)
├── packages/                # Optional local .apk drop-ins
├── docs/                    # Device-specific notes / migration guides
└── .github/workflows/       # GitHub Actions workflow
```

Redmi AX6000 ImmortalWrt → official OpenWrt notes: [docs/AX6000-OpenWrt-升级指南.md](docs/AX6000-OpenWrt-升级指南.md).

## Related links

- Domain Rate Limit: https://github.com/Jeremy0730/luci-app-domain-limit
- OpenWrt downloads: https://downloads.openwrt.org/
- Firmware Selector: https://firmware-selector.openwrt.org/
