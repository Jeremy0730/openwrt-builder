#!/bin/bash
# Generic OpenWrt ImageBuilder wrapper for any official target/profile.
# Run on Linux or WSL Ubuntu.
#
# Layout expected next to this script:
#   files/      — custom rootfs overlay (selectively staged by feature flags)
#   packages/   — optional local drop-in .apk packages
#
# Device selection (defaults = Xiaomi Redmi AX6000 stock):
#   TARGET           e.g. mediatek/filogic, x86/64, qualcommax/ipq807x
#   PROFILE          e.g. xiaomi_redmi-router-ax6000-stock, generic
#
# Feature flags (default true for local builds):
#   INCLUDE_LUCI, INCLUDE_TAILSCALE, INCLUDE_WOL, INCLUDE_DOMAIN_LIMIT,
#   INCLUDE_TEMP_STATUS
# Extra packages (optional, space-separated):
#   EXTRA_PACKAGES   e.g. "htop curl -ppp"
#
# Third-party package sources (space/comma-separated):
#   CUSTOM_FEEDS     External OpenWrt 25.12 apk feed URLs
#                    (packages.adb URL or feed base URL)
#   GITHUB_RELEASES  GitHub repos whose Release .apk assets are downloaded
#                    into ImageBuilder packages/: owner/repo, owner/repo@tag,
#                    or a GitHub URL
#
# Domain Rate Limit (INCLUDE_DOMAIN_LIMIT=true) defaults to downloading
# Jeremy0730/luci-app-domain-limit from GitHub Releases (override with
# DOMAIN_LIMIT_RELEASE, e.g. Jeremy0730/luci-app-domain-limit@v2.4.0).
set -euo pipefail

cd "$(dirname "$0")"
ROOT="$PWD"

OPENWRT_VERSION="${OPENWRT_VERSION:-25.12.7}"
TARGET="${TARGET:-mediatek/filogic}"
PROFILE="${PROFILE:-xiaomi_redmi-router-ax6000-stock}"
EXTRA_IMAGE_NAME="${EXTRA_IMAGE_NAME:-custom}"
OUT_DIR="${OUT_DIR:-out}"

INCLUDE_LUCI="${INCLUDE_LUCI:-true}"
INCLUDE_TAILSCALE="${INCLUDE_TAILSCALE:-true}"
INCLUDE_WOL="${INCLUDE_WOL:-true}"
INCLUDE_DOMAIN_LIMIT="${INCLUDE_DOMAIN_LIMIT:-true}"
INCLUDE_TEMP_STATUS="${INCLUDE_TEMP_STATUS:-true}"
EXTRA_PACKAGES="${EXTRA_PACKAGES:-}"
CUSTOM_FEEDS="${CUSTOM_FEEDS:-}"
GITHUB_RELEASES="${GITHUB_RELEASES:-}"
DOMAIN_LIMIT_RELEASE="${DOMAIN_LIMIT_RELEASE:-Jeremy0730/luci-app-domain-limit}"

# mediatek/filogic -> mediatek-filogic
TARGET_SLUG="${TARGET//\//-}"
IB="openwrt-imagebuilder-${OPENWRT_VERSION}-${TARGET_SLUG}.Linux-x86_64"
IB_URL="https://downloads.openwrt.org/releases/${OPENWRT_VERSION}/targets/${TARGET}/${IB}.tar.zst"
IB_TARGET_DIR="bin/targets/${TARGET}"

is_true() {
  case "${1:-}" in
    true|TRUE|True|1|yes|YES) return 0 ;;
    *) return 1 ;;
  esac
}

die() {
  echo "$*" >&2
  exit 1
}

normalize_list() {
  # Convert commas to spaces and collapse whitespace.
  echo "$1" | tr ',' ' ' | tr -s '[:space:]' ' ' | sed 's/^ //;s/ $//'
}

http_get() {
  # Usage: http_get URL [output_file]
  # Uses GITHUB_TOKEN / GH_TOKEN when talking to GitHub.
  local url="$1"
  local out="${2:-}"
  local -a args=(-fsSL)
  local token="${GITHUB_TOKEN:-${GH_TOKEN:-}}"

  case "$url" in
    https://api.github.com/*)
      if [ -n "$token" ]; then
        args+=(-H "Authorization: Bearer ${token}")
      fi
      args+=(-H "Accept: application/vnd.github+json")
      args+=(-H "X-GitHub-Api-Version: 2022-11-28")
      ;;
    https://github.com/*|https://objects.githubusercontent.com/*)
      if [ -n "$token" ]; then
        args+=(-H "Authorization: Bearer ${token}")
      fi
      ;;
  esac

  if [ -n "$out" ]; then
    curl "${args[@]}" -o "$out" "$url"
  else
    curl "${args[@]}" "$url"
  fi
}

http_code() {
  local url="$1"
  curl -fsSL -o /dev/null -w '%{http_code}' -I "$url" 2>/dev/null || echo "000"
}

# --- ImageBuilder helpers ----------------------------------------------------

ensure_imagebuilder() {
  if [ ! -d "$IB" ]; then
    echo "Downloading ImageBuilder ${OPENWRT_VERSION} (${TARGET})..."
    wget -q --show-progress "$IB_URL"
    tar --zstd -xf "${IB}.tar.zst"
  fi
  mkdir -p "$IB/packages" "$IB/keys"
}

read_arch_packages() {
  # Prefer ImageBuilder .config; fall back to make -p if needed.
  local arch=""
  if [ -f "$IB/.config" ]; then
    arch=$(sed -n 's/^CONFIG_TARGET_ARCH_PACKAGES="\(.*\)"/\1/p' "$IB/.config" | head -n1)
  fi
  if [ -z "$arch" ] && [ -f "$IB/rules.mk" ]; then
    arch=$(make -s -C "$IB" -f- <<'EOF' 2>/dev/null || true
include rules.mk
all:
	@echo $(ARCH_PACKAGES)
EOF
)
  fi
  if [ -z "$arch" ]; then
    echo "Warning: could not determine ARCH_PACKAGES; GitHub Release arch filtering will be permissive" >&2
  fi
  printf '%s\n' "$arch"
}

# --- Custom apk feeds --------------------------------------------------------

# Resolve a user-supplied feed URL to a packages.adb URL.
# Sets: _FEED_ADB_URL _FEED_BASE_URL
resolve_feed_url() {
  local raw="${1%/}"
  local candidate adb base

  case "$raw" in
    http://*|https://*) ;;
    *)
      die "Invalid custom feed (need http(s) URL): $1"
      ;;
  esac

  if [[ "$raw" == *.adb ]]; then
    adb="$raw"
    base="${raw%/*}"
  else
    # Prefer .../apk/packages.adb (domain-limit style), then .../packages.adb
    for candidate in \
      "${raw}/apk/packages.adb" \
      "${raw}/packages.adb" \
      "${raw}/apk/packages/packages.adb"
    do
      if [ "$(http_code "$candidate")" = "200" ]; then
        adb="$candidate"
        break
      fi
    done
    if [ -z "${adb:-}" ]; then
      # Last resort: assume caller passed a feed root that serves packages.adb
      adb="${raw}/packages.adb"
    fi
    base="${adb%/*}"
  fi

  _FEED_ADB_URL="$adb"
  _FEED_BASE_URL="$base"
}

# Best-effort: fetch signing keys so CONFIG_SIGNATURE_CHECK builds can use the feed.
install_feed_keys() {
  local adb_url="$1"
  local base="${adb_url%/*}"          # .../apk
  local root="${base%/*}"             # site root (parent of apk/)
  local keydir candidate keyfile name
  local -a key_roots=("$root/keys" "$base/keys" "$root" "$base")

  for keydir in "${key_roots[@]}"; do
    for name in domain-limit.pem public.pem key.pem; do
      candidate="${keydir}/${name}"
      if [ "$(http_code "$candidate")" = "200" ]; then
        keyfile="$IB/keys/$(basename "$candidate")"
        echo "Installing feed key: $candidate"
        http_get "$candidate" "$keyfile"
      fi
    done
  done
}

add_custom_feeds() {
  local list adb
  list=$(normalize_list "$1")
  [ -n "$list" ] || return 0

  # Keep a pristine copy so rebuilds do not accumulate duplicate lines.
  if [ ! -f "$IB/repositories.orig" ]; then
    cp -f "$IB/repositories" "$IB/repositories.orig"
  else
    cp -f "$IB/repositories.orig" "$IB/repositories"
  fi

  echo "Adding custom apk feeds:"
  for feed in $list; do
    resolve_feed_url "$feed"
    adb="$_FEED_ADB_URL"
    if grep -qxF "$adb" "$IB/repositories"; then
      echo "  = $adb (already present)"
    else
      echo "$adb" >> "$IB/repositories"
      echo "  + $adb"
    fi
    install_feed_keys "$adb"
  done
}

# --- GitHub Releases .apk downloads ------------------------------------------

# Parse owner/repo, owner/repo@tag, or GitHub URL into owner/repo + optional tag.
# Sets: _GH_OWNER _GH_REPO _GH_TAG (tag empty => latest)
parse_github_release_spec() {
  local spec="$1"
  local url tag owner_repo

  tag=""
  case "$spec" in
    *@*)
      url="${spec%@*}"
      tag="${spec##*@}"
      ;;
    *)
      url="$spec"
      ;;
  esac

  case "$url" in
    https://github.com/*|http://github.com/*)
      owner_repo="${url#*github.com/}"
      owner_repo="${owner_repo%.git}"
      owner_repo="${owner_repo%/}"
      # Trim optional /releases/... suffix
      owner_repo="${owner_repo%%/releases*}"
      owner_repo="${owner_repo%%/archive*}"
      owner_repo="${owner_repo%%/tree*}"
      owner_repo="${owner_repo%%/blob*}"
      ;;
    */*)
      owner_repo="$url"
      ;;
    *)
      die "Unrecognized GitHub release spec: $spec (expected owner/repo, owner/repo@tag, or GitHub URL)"
      ;;
  esac

  _GH_OWNER="${owner_repo%%/*}"
  _GH_REPO="${owner_repo#*/}"
  _GH_REPO="${_GH_REPO%%/*}"
  _GH_TAG="$tag"

  if [ -z "$_GH_OWNER" ] || [ -z "$_GH_REPO" ] || [[ "$_GH_REPO" == */* ]]; then
    die "Could not parse owner/repo from: $spec"
  fi
}

download_github_release_apks() {
  local spec="$1"
  local arch="$2"
  local api_url json tag_label
  local downloaded=0

  parse_github_release_spec "$spec"

  if [ -n "$_GH_TAG" ]; then
    api_url="https://api.github.com/repos/${_GH_OWNER}/${_GH_REPO}/releases/tags/${_GH_TAG}"
    tag_label="$_GH_TAG"
  else
    api_url="https://api.github.com/repos/${_GH_OWNER}/${_GH_REPO}/releases/latest"
    tag_label="latest"
  fi

  echo "Fetching GitHub Release ${_GH_OWNER}/${_GH_REPO}@${tag_label}..."
  json=$(http_get "$api_url") || die "Failed to query GitHub Releases API for ${_GH_OWNER}/${_GH_REPO}@${tag_label}"

  # Download matching .apk assets via Python for reliable JSON handling.
  downloaded=$(ARCH_FILTER="$arch" DEST_DIR="$IB/packages" SPEC="$spec" python3 - "$json" <<'PY'
import json, os, sys, urllib.request

data = json.loads(sys.argv[1])
arch = os.environ.get("ARCH_FILTER", "").strip()
dest = os.environ["DEST_DIR"]
spec = os.environ.get("SPEC", "")
token = os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN") or ""

assets = data.get("assets") or []
apk_assets = [a for a in assets if str(a.get("name", "")).endswith(".apk")]
if not apk_assets:
    print(f"Error: release for {spec} has no .apk assets", file=sys.stderr)
    if assets:
        names = ", ".join(a.get("name", "?") for a in assets)
        print(f"  Available assets: {names}", file=sys.stderr)
    else:
        print("  Release has zero assets.", file=sys.stderr)
    sys.exit(2)

FOREIGN = [
    "aarch64_cortex-a53", "aarch64_cortex-a72", "aarch64_generic",
    "arm_cortex-a7", "arm_cortex-a9", "arm_cortex-a15",
    "mips_24kc", "mipsel_24kc", "x86_64", "i386_pentium4", "riscv64_generic",
]

def matches(name: str) -> bool:
    lower = name.lower()
    if "noarch" in lower or "_all." in lower or "-all." in lower or lower.endswith("all.apk"):
        return True
    if arch and arch.lower() in lower:
        return True
    for other in FOREIGN:
        if arch and other == arch:
            continue
        if other.lower() in lower:
            return False
    # Filenames without an arch marker are accepted (typical for noarch apks).
    return True

chosen = [a for a in apk_assets if matches(a["name"])]
if not chosen:
    names = ", ".join(a["name"] for a in apk_assets)
    print(
        f"Error: release for {spec} has .apk assets, but none match "
        f"ARCH_PACKAGES={arch or '<unknown>'} (or noarch/all).",
        file=sys.stderr,
    )
    print(f"  .apk assets: {names}", file=sys.stderr)
    sys.exit(2)

def fetch(url: str, path: str):
    req = urllib.request.Request(url)
    req.add_header("Accept", "application/octet-stream")
    if token and ("github.com" in url or "githubusercontent.com" in url):
        req.add_header("Authorization", f"Bearer {token}")
    with urllib.request.urlopen(req) as resp, open(path, "wb") as fh:
        fh.write(resp.read())

count = 0
for asset in chosen:
    name = asset["name"]
    url = asset["browser_download_url"]
    path = os.path.join(dest, name)
    print(f"  + {name}", file=sys.stderr)
    fetch(url, path)
    count += 1

print(count)
PY
) || die "GitHub Release download failed for $spec"

  downloaded=$(echo "$downloaded" | tr -d '[:space:]')
  if [ -z "$downloaded" ] || [ "$downloaded" -lt 1 ]; then
    die "No .apk assets downloaded from $spec"
  fi
  echo "  downloaded ${downloaded} .apk asset(s)"
}

fetch_github_releases() {
  local list arch
  list=$(normalize_list "$1")
  [ -n "$list" ] || return 0
  arch=$(read_arch_packages)
  echo "ARCH_PACKAGES=${arch:-<unknown>}"
  for spec in $list; do
    download_github_release_apks "$spec" "$arch"
  done
}

# --- Main --------------------------------------------------------------------

if [ ! -d files ]; then
  die "Missing files/ overlay directory"
fi

# Package selection: slim base — keep OpenWrt mbedTLS, omit attended sysupgrade,
# drop unused IPv6/PPP helpers.
PACKAGES="-ppp -ppp-mod-pppoe -odhcp6c -odhcpd-ipv6only"

if is_true "$INCLUDE_LUCI"; then
  PACKAGES="$PACKAGES luci"
else
  # Headless pure-SSH: no web UI / port 80.
  PACKAGES="$PACKAGES -luci -luci-light -luci-ssl -uhttpd -uhttpd-mod-ubus"
  INCLUDE_TEMP_STATUS=false
fi

NEED_ETHTOOL=false

if is_true "$INCLUDE_TAILSCALE"; then
  PACKAGES="$PACKAGES tailscale"
  NEED_ETHTOOL=true
  if is_true "$INCLUDE_LUCI"; then
    PACKAGES="$PACKAGES luci-app-tailscale-community"
  fi
fi

if is_true "$INCLUDE_WOL"; then
  PACKAGES="$PACKAGES etherwake"
  NEED_ETHTOOL=true
  if is_true "$INCLUDE_LUCI"; then
    PACKAGES="$PACKAGES luci-app-wol"
  fi
fi

if is_true "$NEED_ETHTOOL"; then
  PACKAGES="$PACKAGES ethtool"
fi

if is_true "$INCLUDE_DOMAIN_LIMIT"; then
  PACKAGES="$PACKAGES domain-limit dnsmasq-full -dnsmasq"
  if is_true "$INCLUDE_LUCI"; then
    PACKAGES="$PACKAGES luci-app-domain-limit"
  fi
fi

if [ -n "${EXTRA_PACKAGES// }" ]; then
  PACKAGES="$PACKAGES $EXTRA_PACKAGES"
fi

PACKAGES=$(echo "$PACKAGES" | tr -s '[:space:]' ' ' | sed 's/^ //;s/ $//')

# When Domain Rate Limit is enabled, ensure its GitHub Release is fetched
# unless the caller already listed the same repo in GITHUB_RELEASES.
RELEASE_LIST=$(normalize_list "$GITHUB_RELEASES")
if is_true "$INCLUDE_DOMAIN_LIMIT"; then
  DL_SPEC=$(normalize_list "$DOMAIN_LIMIT_RELEASE")
  [ -n "$DL_SPEC" ] || die "DOMAIN_LIMIT_RELEASE is empty"
  DL_FIRST="${DL_SPEC%% *}"
  parse_github_release_spec "$DL_FIRST"
  DL_WANT="${_GH_OWNER}/${_GH_REPO}"
  already=false
  if [ -n "$RELEASE_LIST" ]; then
    for spec in $RELEASE_LIST; do
      parse_github_release_spec "$spec"
      if [ "${_GH_OWNER}/${_GH_REPO}" = "$DL_WANT" ]; then
        already=true
        break
      fi
    done
  fi
  if ! $already; then
    RELEASE_LIST=$(normalize_list "${RELEASE_LIST} ${DL_FIRST}")
  fi
fi

echo "=== Build configuration ==="
echo "OPENWRT_VERSION=$OPENWRT_VERSION"
echo "TARGET=$TARGET"
echo "PROFILE=$PROFILE"
echo "EXTRA_IMAGE_NAME=$EXTRA_IMAGE_NAME"
echo "INCLUDE_LUCI=$INCLUDE_LUCI"
echo "INCLUDE_TAILSCALE=$INCLUDE_TAILSCALE"
echo "INCLUDE_WOL=$INCLUDE_WOL"
echo "INCLUDE_DOMAIN_LIMIT=$INCLUDE_DOMAIN_LIMIT"
echo "INCLUDE_TEMP_STATUS=$INCLUDE_TEMP_STATUS"
echo "EXTRA_PACKAGES=${EXTRA_PACKAGES:-<none>}"
echo "CUSTOM_FEEDS=${CUSTOM_FEEDS:-<none>}"
echo "GITHUB_RELEASES=${RELEASE_LIST:-<none>}"
if is_true "$INCLUDE_DOMAIN_LIMIT"; then
  echo "DOMAIN_LIMIT_RELEASE=$DOMAIN_LIMIT_RELEASE"
fi
echo "PACKAGES=$PACKAGES"
echo "IB_URL=$IB_URL"
echo "==========================="

ensure_imagebuilder

# Refresh local package dir each rebuild (keep ImageBuilder's own base apks).
# Only remove previously downloaded/custom drop-ins we manage by clearing all
# non-README *.apk then restoring ImageBuilder defaults is risky — instead wipe
# only extras that are not the IB-shipped base-files/kernel/libc set by removing
# everything and letting IB's original tarball contents remain if present.
# Practical approach: delete all *.apk we may have added; IB ships a few that
# get restored from the pristine tree only on fresh extract. On rebuilds those
# remain unless we delete them — so delete only packages that match third-party
# names after copying local drop-ins last.

# Start from a clean third-party slate: remove every .apk except the ones that
# ImageBuilder ships next to README.md (base-files, kernel, libc).
if [ -f "$IB/packages/README.md" ] || [ -d "$IB/packages" ]; then
  for apk in "$IB/packages"/*.apk; do
    [ -f "$apk" ] || continue
    base=$(basename "$apk")
    case "$base" in
      base-files-*.apk|kernel-*.apk|libc-*.apk) continue ;;
      *) rm -f "$apk" ;;
    esac
  done
fi
rm -f "$IB/packages/packages.adb"

# Optional user drop-in .apk files from packages/.
if [ -d packages ]; then
  for apk in packages/*.apk; do
    [ -f "$apk" ] || continue
    cp -f "$apk" "$IB/packages/"
    echo "Local package: $(basename "$apk")"
  done
fi

# Custom feeds (append packages.adb URLs + install keys when discoverable).
FEED_LIST=$(normalize_list "$CUSTOM_FEEDS")
if [ -n "$FEED_LIST" ]; then
  add_custom_feeds "$FEED_LIST"
elif [ -f "$IB/repositories.orig" ]; then
  # Restore pristine repositories if a previous run added feeds.
  cp -f "$IB/repositories.orig" "$IB/repositories"
fi

# GitHub Releases .apk downloads (includes Domain Rate Limit when enabled).
if [ -n "$RELEASE_LIST" ]; then
  fetch_github_releases "$RELEASE_LIST"
fi

if is_true "$INCLUDE_DOMAIN_LIMIT"; then
  # Default path downloads Release assets into $IB/packages/. Custom feeds can
  # also satisfy these package names without a local file.
  if ! ls "$IB/packages"/domain-limit-*.apk >/dev/null 2>&1; then
    if [ -z "$FEED_LIST" ]; then
      die "domain-limit-*.apk missing after GitHub Releases fetch (required when INCLUDE_DOMAIN_LIMIT=true). Check DOMAIN_LIMIT_RELEASE=$DOMAIN_LIMIT_RELEASE"
    else
      echo "Note: domain-limit-*.apk not in local packages/; relying on CUSTOM_FEEDS to provide it."
    fi
  fi
  if is_true "$INCLUDE_LUCI" && ! ls "$IB/packages"/luci-app-domain-limit-*.apk >/dev/null 2>&1; then
    if [ -z "$FEED_LIST" ]; then
      die "luci-app-domain-limit-*.apk missing after GitHub Releases fetch (required when INCLUDE_LUCI=true and INCLUDE_DOMAIN_LIMIT=true)"
    else
      echo "Note: luci-app-domain-limit-*.apk not in local packages/; relying on CUSTOM_FEEDS to provide it."
    fi
  fi
fi

# --- Overlay staging ---------------------------------------------------------

STAGING=$(mktemp -d)
trap 'rm -rf "$STAGING"' EXIT

stage_file() {
  local src="$1"
  local dest="$STAGING/${src#files/}"
  if [ ! -e "$src" ]; then
    die "Missing overlay file: $src"
  fi
  mkdir -p "$(dirname "$dest")"
  cp -a "$src" "$dest"
}

if is_true "$INCLUDE_TAILSCALE"; then
  stage_file files/etc/hotplug.d/iface/99-tailscale-gro
fi

if is_true "$INCLUDE_TEMP_STATUS" && is_true "$INCLUDE_LUCI"; then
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

echo "Local ImageBuilder packages:"
if ls "$IB/packages"/*.apk >/dev/null 2>&1; then
  ls -1 "$IB/packages"/*.apk | sed 's|.*/|  |'
else
  echo "  <none>"
fi

# --- Build -------------------------------------------------------------------

cd "$IB"
make image PROFILE="${PROFILE}" \
  PACKAGES="$PACKAGES" \
  FILES="$STAGING" \
  EXTRA_IMAGE_NAME="${EXTRA_IMAGE_NAME}"

cd "$ROOT"
mkdir -p "$OUT_DIR"
find "$OUT_DIR" -mindepth 1 -maxdepth 1 -exec rm -rf {} +

SRC_DIR="${IB}/${IB_TARGET_DIR}"
if [ ! -d "$SRC_DIR" ]; then
  die "ImageBuilder output directory not found: $SRC_DIR"
fi

collect_images() {
  local pattern="$1"
  find "$SRC_DIR" -maxdepth 1 -type f -name "$pattern" ! -name '*.sha256' ! -name '*.sig' 2>/dev/null | sort
}

mapfile -t IMAGES < <(collect_images "*${EXTRA_IMAGE_NAME}*${PROFILE}*sysupgrade*")
if [ "${#IMAGES[@]}" -eq 0 ]; then
  mapfile -t IMAGES < <(collect_images "*${PROFILE}*sysupgrade*")
fi
if [ "${#IMAGES[@]}" -eq 0 ]; then
  mapfile -t IMAGES < <(collect_images "*sysupgrade*")
fi

if [ "$TARGET" = "x86/64" ] || [ "$TARGET_SLUG" = "x86-64" ]; then
  mapfile -t COMBINED < <(collect_images "*${EXTRA_IMAGE_NAME}*${PROFILE}*-combined*.img.gz")
  if [ "${#COMBINED[@]}" -eq 0 ]; then
    mapfile -t COMBINED < <(collect_images "*${PROFILE}*-combined*.img.gz")
  fi
  if [ "${#COMBINED[@]}" -eq 0 ]; then
    mapfile -t COMBINED < <(collect_images "*-combined*.img.gz")
  fi
  if [ "${#COMBINED[@]}" -gt 0 ]; then
    IMAGES+=("${COMBINED[@]}")
  fi
fi

if [ "${#IMAGES[@]}" -eq 0 ]; then
  echo "Built firmware images not found under $SRC_DIR" >&2
  echo "Directory contents:" >&2
  ls -la "$SRC_DIR" >&2 || true
  exit 1
fi

declare -A SEEN=()
UNIQUE_IMAGES=()
for img in "${IMAGES[@]}"; do
  [ -n "${SEEN[$img]:-}" ] && continue
  SEEN[$img]=1
  UNIQUE_IMAGES+=("$img")
done
IMAGES=("${UNIQUE_IMAGES[@]}")

for img in "${IMAGES[@]}"; do
  cp -f "$img" "$OUT_DIR/"
done

(
  cd "$OUT_DIR"
  sha256sum -- * > sha256sums.txt
)

{
  echo "OpenWrt ${OPENWRT_VERSION} — ${TARGET} / ${PROFILE}"
  echo
  echo "Enabled features:"
  echo "- INCLUDE_LUCI=${INCLUDE_LUCI}"
  echo "- INCLUDE_TAILSCALE=${INCLUDE_TAILSCALE}"
  echo "- INCLUDE_WOL=${INCLUDE_WOL}"
  echo "- INCLUDE_DOMAIN_LIMIT=${INCLUDE_DOMAIN_LIMIT}"
  echo "- INCLUDE_TEMP_STATUS=${INCLUDE_TEMP_STATUS}"
  echo "- EXTRA_PACKAGES=${EXTRA_PACKAGES:-<none>}"
  echo "- CUSTOM_FEEDS=${CUSTOM_FEEDS:-<none>}"
  echo "- GITHUB_RELEASES=${RELEASE_LIST:-<none>}"
  if is_true "$INCLUDE_DOMAIN_LIMIT"; then
    echo "- DOMAIN_LIMIT_RELEASE=${DOMAIN_LIMIT_RELEASE}"
  fi
  echo
  echo "PACKAGES:"
  echo "$PACKAGES"
  echo
  echo "Images:"
  for img in "${IMAGES[@]}"; do
    echo "- $(basename "$img") ($(wc -c < "$img" | tr -d ' ') bytes)"
  done
  echo
  echo "SHA256:"
  cat "${OUT_DIR}/sha256sums.txt"
} > "${OUT_DIR}/build-info.txt"

echo
echo "Firmware ready:"
ls -la "$OUT_DIR"
echo
cat "${OUT_DIR}/sha256sums.txt"
echo
cat "${OUT_DIR}/build-info.txt"
