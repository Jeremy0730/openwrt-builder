# OpenWrt Firmware Builder

Generic **OpenWrt ImageBuilder** project for any official target/profile. Build via GitHub Actions or the local `build.sh` script, with selectable features, an optional LuCI web UI, and two clean ways to pull third-party `.apk` packages.

Default preset (overridable): **OpenWrt 25.12.7** / `mediatek/filogic` / `xiaomi_redmi-router-ax6000-stock`.

## Optional features (enabled by default)

| Feature | Actions input / env | Notes |
|---------|---------------------|-------|
| LuCI web UI | `include_luci` / `INCLUDE_LUCI` | Includes `luci`. Set `false` for a headless pure-SSH image (also excludes `uhttpd` / port 80). |
| Tailscale | `include_tailscale` / `INCLUDE_TAILSCALE` | `tailscale` + `ethtool` + WAN GRO hotplug; adds `luci-app-tailscale-community` when LuCI is on |
| Wake on LAN | `include_wol` / `INCLUDE_WOL` | `etherwake` + `ethtool`; adds `luci-app-wol` when LuCI is on |
| Domain Rate Limit | `include_domain_limit` / `INCLUDE_DOMAIN_LIMIT` | Downloads [`Jeremy0730/luci-app-domain-limit`](https://github.com/Jeremy0730/luci-app-domain-limit) from GitHub Releases (`domain-limit` always; `luci-app-domain-limit` only with LuCI) and enables `dnsmasq-full` |
| LuCI temperature | `include_temp_status` / `INCLUDE_TEMP_STATUS` | Custom rpcd / LuCI status page temperature row (requires LuCI) |
| Custom apk feeds | `custom_feeds` / `CUSTOM_FEEDS` | Extra OpenWrt 25.12 apk feed URLs (`packages.adb` or feed base URL; space/comma-separated) |
| GitHub Releases | `github_releases` / `GITHUB_RELEASES` | Download `.apk` assets from GitHub Releases into ImageBuilder `packages/` (`owner/repo`, `owner/repo@tag`, or URL) |
| Extra packages | `extra_packages` / `EXTRA_PACKAGES` | Extra packages to install or remove (space-separated, e.g. `htop curl`) |

Slim base defaults: keep OpenWrt’s **mbedTLS** stack (no OpenSSL swaps), omit `luci-app-attendedsysupgrade`, and exclude `-ppp -ppp-mod-pppoe -odhcp6c -odhcpd-ipv6only`.

English LuCI only (no `luci-i18n-*-zh-cn` language packs).

Custom overlay files live in `files/` (staged by feature flags). Optional local `.apk` drop-ins can go in `packages/`. When temperature display is enabled, `99-keep-tempstatus` writes the custom paths that actually exist into `/etc/sysupgrade.conf`.

## Third-party packages

ImageBuilder only installs packages listed in `PACKAGES` / `EXTRA_PACKAGES`. Adding a feed or downloading Release assets makes packages *available* — you must still name them in `extra_packages` / `EXTRA_PACKAGES` (Domain Rate Limit is wired automatically when `include_domain_limit` is on).

### Custom apk feeds (`CUSTOM_FEEDS`)

Accepts one or more feed URLs (space- or comma-separated). Each entry may be a direct `packages.adb` URL or a feed base URL (the script probes `/apk/packages.adb` and `/packages.adb`). Discoverable feed signing keys (for example `…/keys/*.pem`) are installed into ImageBuilder’s `keys/` so signed external feeds work with OpenWrt 25.12 signature checks.

```bash
CUSTOM_FEEDS="https://jeremy0730.github.io/luci-app-domain-limit/" \
INCLUDE_DOMAIN_LIMIT=false \
EXTRA_PACKAGES="domain-limit luci-app-domain-limit" \
./build.sh
```

Equivalent direct index URL:

```bash
CUSTOM_FEEDS="https://jeremy0730.github.io/luci-app-domain-limit/apk/packages.adb"
```

### GitHub Releases (`GITHUB_RELEASES`)

Accepts `owner/repo` (latest release), `owner/repo@v2.4.0` (specific tag), or a GitHub URL. The script queries the Releases API (uses `GITHUB_TOKEN` / `GH_TOKEN` when set), keeps `.apk` assets that match the ImageBuilder `ARCH_PACKAGES` or are arch-independent (`noarch` / `all`), and places them in `$IB/packages/`. It fails with a clear error if the release has no matching `.apk` assets.

```bash
GITHUB_RELEASES="Jeremy0730/luci-app-domain-limit@v2.4.0" \
INCLUDE_DOMAIN_LIMIT=false \
EXTRA_PACKAGES="domain-limit luci-app-domain-limit" \
./build.sh
```

With `INCLUDE_DOMAIN_LIMIT=true` (default), `Jeremy0730/luci-app-domain-limit` is fetched automatically (override with `DOMAIN_LIMIT_RELEASE`).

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
INCLUDE_LUCI=true \
INCLUDE_TAILSCALE=true \
INCLUDE_WOL=true \
INCLUDE_DOMAIN_LIMIT=true \
INCLUDE_TEMP_STATUS=true \
CUSTOM_FEEDS="" \
GITHUB_RELEASES="" \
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
- Domain Rate Limit apk feed: https://jeremy0730.github.io/luci-app-domain-limit/
- OpenWrt downloads: https://downloads.openwrt.org/
- Firmware Selector: https://firmware-selector.openwrt.org/
