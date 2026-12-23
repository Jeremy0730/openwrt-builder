#!/bin/bash
# OpenWrt ImageBuilder wrapper for Xiaomi Redmi Router AX6000 (stock layout).
# Run on Linux or WSL Ubuntu.
#
# Layout expected next to this script:
#   files/      — custom rootfs overlay (selectively staged by feature flags)
#   packages/   — local apk packages (Domain Rate Limit, etc.)
#
# Feature flags (default true for local builds):
#   INCLUDE_TAILSCALE, INCLUDE_WOL, INCLUDE_DOMAIN_LIMIT, INCLUDE_TEMP_STATUS
# Extra packages (optional, space-separated):
#   EXTRA_PACKAGES   e.g. "htop curl -ppp"
set -euo pipefail

cd "$(dirname "$0")"

OPENWRT_VERSION="${OPENWRT_VERSION:-25.12.7}"
EXTRA_IMAGE_NAME="${EXTRA_IMAGE_NAME:-custom}"
OUT_DIR="${OUT_DIR:-out}"

INCLUDE_TAILSCALE="${INCLUDE_TAILSCALE:-true}"
INCLUDE_WOL="${INCLUDE_WOL:-true}"
INCLUDE_DOMAIN_LIMIT="${INCLUDE_DOMAIN_LIMIT:-true}"
INCLUDE_TEMP_STATUS="${INCLUDE_TEMP_STATUS:-true}"
EXTRA_PACKAGES="${EXTRA_PACKAGES:-}"

IB="openwrt-imagebuilder-${OPENWRT_VERSION}-mediatek-filogic.Linux-x86_64"
IB_URL="https://downloads.openwrt.org/releases/${OPENWRT_VERSION}/targets/mediatek/filogic/${IB}.tar.zst"

PKG_APP="packages/luci-app-domain-limit-2.3.1-r1.apk"

is_true() {
  case "${1:-}" in
    true|TRUE|True|1|yes|YES) return 0 ;;
    *) return 1 ;;
  esac
}

if [ ! -d files ]; then
  echo "Missing files/ overlay directory" >&2
  exit 1
fi

if is_true "$INCLUDE_DOMAIN_LIMIT" && [ ! -f "$PKG_APP" ]; then
  echo "Missing $PKG_APP (required when INCLUDE_DOMAIN_LIMIT=true)" >&2
  exit 1
fi

# Base packages always included.
# Keep OpenWrt 25.12 default mbedTLS stack (wpad-basic-mbedtls, libustream-mbedtls, apk-mbedtls).
# Drop PPPoE and IPv6 DHCP userspace from the mediatek/filogic default profile.
# -luci-proto-ipv6 is requested for consistency, but luci-light hard-depends on it so
# apk still installs that tiny LuCI helper; odhcp6c/odhcpd-ipv6only are what actually go away.
PACKAGES="luci -ppp -ppp-mod-pppoe -odhcp6c -odhcpd-ipv6only -luci-proto-ipv6"

if is_true "$INCLUDE_TAILSCALE"; then
  PACKAGES="$PACKAGES tailscale luci-app-tailscale-community"
fi

if is_true "$INCLUDE_WOL"; then
  PACKAGES="$PACKAGES luci-app-wol etherwake ethtool"
elif is_true "$INCLUDE_TAILSCALE"; then
  # GRO hotplug script needs ethtool even when WoL is disabled.
  PACKAGES="$PACKAGES ethtool"
fi

if is_true "$INCLUDE_DOMAIN_LIMIT"; then
  PACKAGES="$PACKAGES luci-app-domain-limit dnsmasq-full -dnsmasq"
fi

if [ -n "${EXTRA_PACKAGES// }" ]; then
  PACKAGES="$PACKAGES $EXTRA_PACKAGES"
fi

# Collapse whitespace for logging / make.
PACKAGES=$(echo "$PACKAGES" | tr -s '[:space:]' ' ' | sed 's/^ //;s/ $//')

echo "=== Build configuration ==="
echo "OPENWRT_VERSION=$OPENWRT_VERSION"
echo "EXTRA_IMAGE_NAME=$EXTRA_IMAGE_NAME"
echo "INCLUDE_TAILSCALE=$INCLUDE_TAILSCALE"
echo "INCLUDE_WOL=$INCLUDE_WOL"
echo "INCLUDE_DOMAIN_LIMIT=$INCLUDE_DOMAIN_LIMIT"
echo "INCLUDE_TEMP_STATUS=$INCLUDE_TEMP_STATUS"
echo "EXTRA_PACKAGES=${EXTRA_PACKAGES:-<none>}"
echo "PACKAGES=$PACKAGES"
echo "==========================="

if [ ! -d "$IB" ]; then
  echo "Downloading ImageBuilder ${OPENWRT_VERSION}..."
  wget -q --show-progress "$IB_URL"
  tar --zstd -xf "${IB}.tar.zst"
fi

# Keep ImageBuilder local package dir consistent across rebuilds.
rm -f "$IB/packages"/luci-app-domain-limit*.apk
if is_true "$INCLUDE_DOMAIN_LIMIT"; then
  cp "$PKG_APP" "$IB/packages/"
fi
rm -f "$IB/packages/packages.adb"

# Stage only selected overlay files so disabled features are omitted.
STAGING=$(mktemp -d)
trap 'rm -rf "$STAGING"' EXIT

stage_file() {
  local src="$1"
  local dest="$STAGING/${src#files/}"
  if [ ! -e "$src" ]; then
    echo "Missing overlay file: $src" >&2
    exit 1
  fi
  mkdir -p "$(dirname "$dest")"
  cp -a "$src" "$dest"
}

if is_true "$INCLUDE_TAILSCALE"; then
  stage_file files/etc/hotplug.d/iface/99-tailscale-gro
fi

if is_true "$INCLUDE_TEMP_STATUS"; then
  stage_file files/usr/share/rpcd/acl.d/luci-tempstatus.json
  stage_file files/usr/share/rpcd/ucode/luci.tempstatus
  stage_file files/www/luci-static/resources/view/status/include/10_system.js
  stage_file files/etc/uci-defaults/99-keep-tempstatus
fi

echo "Staged FILES overlay:"
if find "$STAGING" -type f | grep -q .; then
  find "$STAGING" -type f | sed "s|^$STAGING/|  /|" | sort
else
  echo "  <empty>"
fi

cd "$IB"
make image PROFILE="xiaomi_redmi-router-ax6000-stock" \
  PACKAGES="$PACKAGES" \
  FILES="$STAGING" \
  EXTRA_IMAGE_NAME="${EXTRA_IMAGE_NAME}"

cd ..
mkdir -p "$OUT_DIR"

FIRMWARE=$(ls -1 "${IB}/bin/targets/mediatek/filogic/"*"${EXTRA_IMAGE_NAME}"*stock-squashfs-sysupgrade.bin | head -n 1)
if [ -z "$FIRMWARE" ] || [ ! -f "$FIRMWARE" ]; then
  echo "Built sysupgrade.bin not found" >&2
  exit 1
fi

cp -f "$FIRMWARE" "$OUT_DIR/"
BASENAME=$(basename "$FIRMWARE")
(
  cd "$OUT_DIR"
  sha256sum "$BASENAME" > sha256sums.txt
)

{
  echo "OpenWrt ${OPENWRT_VERSION} — Xiaomi Redmi Router AX6000 (stock layout)"
  echo
  echo "Enabled features:"
  echo "- INCLUDE_TAILSCALE=${INCLUDE_TAILSCALE}"
  echo "- INCLUDE_WOL=${INCLUDE_WOL}"
  echo "- INCLUDE_DOMAIN_LIMIT=${INCLUDE_DOMAIN_LIMIT}"
  echo "- INCLUDE_TEMP_STATUS=${INCLUDE_TEMP_STATUS}"
  echo "- EXTRA_PACKAGES=${EXTRA_PACKAGES:-<none>}"
  echo
  echo "PACKAGES:"
  echo "$PACKAGES"
  echo
  echo "SHA256:"
  cat "${OUT_DIR}/sha256sums.txt"
} > "${OUT_DIR}/build-info.txt"

echo
echo "Firmware ready:"
ls -la "${OUT_DIR}/${BASENAME}"
cat "${OUT_DIR}/sha256sums.txt"
echo
cat "${OUT_DIR}/build-info.txt"
