#!/bin/bash
# OpenWrt ImageBuilder wrapper for Xiaomi Redmi Router AX6000 (stock layout).
# Run on Linux or WSL Ubuntu.
#
# Layout expected next to this script:
#   files/      — custom rootfs overlay
#   packages/   — local apk packages (Domain Rate Limit, etc.)
set -euo pipefail

cd "$(dirname "$0")"

OPENWRT_VERSION="${OPENWRT_VERSION:-25.12.7}"
EXTRA_IMAGE_NAME="${EXTRA_IMAGE_NAME:-custom}"
OUT_DIR="${OUT_DIR:-out}"

IB="openwrt-imagebuilder-${OPENWRT_VERSION}-mediatek-filogic.Linux-x86_64"
IB_URL="https://downloads.openwrt.org/releases/${OPENWRT_VERSION}/targets/mediatek/filogic/${IB}.tar.zst"

PKG_APP="packages/luci-app-domain-limit-2.3.1-r1.apk"
PKG_I18N="packages/luci-i18n-domain-limit-zh-cn-26.345.04524~e8ed774.apk"

if [ ! -f "$PKG_APP" ] || [ ! -f "$PKG_I18N" ]; then
  echo "Missing local packages under packages/" >&2
  exit 1
fi

if [ ! -d files ]; then
  echo "Missing files/ overlay directory" >&2
  exit 1
fi

if [ ! -d "$IB" ]; then
  echo "Downloading ImageBuilder ${OPENWRT_VERSION}..."
  wget -q --show-progress "$IB_URL"
  tar --zstd -xf "${IB}.tar.zst"
fi

cp "$PKG_APP" "$IB/packages/"
cp "$PKG_I18N" "$IB/packages/"
rm -f "$IB/packages/packages.adb"

cd "$IB"
make image PROFILE="xiaomi_redmi-router-ax6000-stock" \
  PACKAGES="luci luci-i18n-base-zh-cn luci-app-attendedsysupgrade tailscale luci-app-tailscale-community luci-i18n-tailscale-community-zh-cn luci-app-wol luci-i18n-wol-zh-cn etherwake ethtool luci-app-domain-limit luci-i18n-domain-limit-zh-cn dnsmasq-full -dnsmasq wpad-openssl -wpad-basic-mbedtls libustream-openssl -libustream-mbedtls apk-openssl -apk-mbedtls" \
  FILES="../files" \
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

echo
echo "Firmware ready:"
ls -la "${OUT_DIR}/${BASENAME}"
cat "${OUT_DIR}/sha256sums.txt"
