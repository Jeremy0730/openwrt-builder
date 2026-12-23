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
# Custom GitHub package repos (space/comma-separated):
#   CUSTOM_REPOS     e.g. "owner/repo owner/repo@ref https://github.com/o/r.git"
# Domain Rate Limit source (used when INCLUDE_DOMAIN_LIMIT=true):
#   DOMAIN_LIMIT_REPO  default Jeremy0730/luci-app-domain-limit
#   DOMAIN_LIMIT_REF   default main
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
CUSTOM_REPOS="${CUSTOM_REPOS:-}"
DOMAIN_LIMIT_REPO="${DOMAIN_LIMIT_REPO:-Jeremy0730/luci-app-domain-limit}"
DOMAIN_LIMIT_REF="${DOMAIN_LIMIT_REF:-main}"

CACHE_DIR="${CACHE_DIR:-.cache}"
REPOS_DIR="${CACHE_DIR}/repos"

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

# Normalize "owner/repo", "owner/repo@ref", or a GitHub URL into clone URL + ref.
# Sets: _REPO_URL _REPO_REF _REPO_NAME
parse_github_repo() {
  local spec="$1"
  local url ref name path

  ref="main"
  case "$spec" in
    *@*)
      url="${spec%@*}"
      ref="${spec##*@}"
      ;;
    *)
      url="$spec"
      ;;
  esac

  case "$url" in
    https://github.com/*|http://github.com/*|git@github.com:*)
      ;;
    */*)
      url="https://github.com/${url}.git"
      ;;
    *)
      die "Unrecognized repo spec: $spec (expected owner/repo, owner/repo@ref, or GitHub URL)"
      ;;
  esac

  # Strip .git and trailing slash for a stable directory name.
  path="${url%.git}"
  path="${path%/}"
  case "$path" in
    https://github.com/*) name="${path#https://github.com/}" ;;
    http://github.com/*)  name="${path#http://github.com/}" ;;
    git@github.com:*)     name="${path#git@github.com:}" ;;
    *)                    name="${path##*/}" ;;
  esac
  name="${name//\//__}"

  _REPO_URL="$url"
  _REPO_REF="$ref"
  _REPO_NAME="$name"
}

clone_or_update_repo() {
  local url="$1"
  local ref="$2"
  local name="$3"
  local dest="${REPOS_DIR}/${name}"

  mkdir -p "$REPOS_DIR"
  if [ -d "${dest}/.git" ]; then
    echo "Updating ${name} @ ${ref}..." >&2
    git -C "$dest" fetch --tags --prune origin >&2
    if git -C "$dest" rev-parse --verify --quiet "refs/remotes/origin/${ref}" >/dev/null; then
      git -C "$dest" checkout -B "$ref" "origin/${ref}" >&2
    elif git -C "$dest" rev-parse --verify --quiet "refs/tags/${ref}" >/dev/null; then
      git -C "$dest" checkout --detach "refs/tags/${ref}" >&2
    else
      git -C "$dest" checkout --detach "$ref" >&2
    fi
  else
    echo "Cloning ${url} @ ${ref}..." >&2
    rm -rf "$dest"
    git clone --depth 1 --branch "$ref" "$url" "$dest" >&2 \
      || { git clone "$url" "$dest" >&2 && git -C "$dest" checkout "$ref" >&2; }
  fi
  printf '%s\n' "$dest"
}

# Build or collect .apk files from a cloned repo into $IB/packages/.
harvest_repo_apks() {
  local dest="$1"
  local copied=0
  local apk
  local -A seen=()

  if [ -f "${dest}/tools/build_apk.py" ]; then
    echo "Running tools/build_apk.py in ${dest}..."
    (cd "$dest" && python3 tools/build_apk.py)
  fi

  # Prefer dist/*.apk; also accept repo-root or packages/*.apk drop-ins.
  for apk in "${dest}/dist"/*.apk "${dest}"/*.apk "${dest}/packages"/*.apk; do
    [ -f "$apk" ] || continue
    [ -n "${seen[$(basename "$apk")]:-}" ] && continue
    seen["$(basename "$apk")"]=1
    cp -f "$apk" "$IB/packages/"
    echo "  + $(basename "$apk")"
    copied=$((copied + 1))
  done

  if [ "$copied" -eq 0 ]; then
    echo "Warning: no .apk files found in ${dest}" >&2
  fi
}

normalize_repo_list() {
  # Convert commas to spaces and collapse whitespace.
  echo "$1" | tr ',' ' ' | tr -s '[:space:]' ' ' | sed 's/^ //;s/ $//'
}

if [ ! -d files ]; then
  die "Missing files/ overlay directory"
fi

# --- Package selection -------------------------------------------------------

# Slim base: keep OpenWrt's default mbedTLS stack (no OpenSSL swaps),
# no luci-app-attendedsysupgrade, and drop unused IPv6/PPP helpers.
PACKAGES="-ppp -ppp-mod-pppoe -odhcp6c -odhcpd-ipv6only"

if is_true "$INCLUDE_LUCI"; then
  PACKAGES="$PACKAGES luci"
else
  # Headless pure-SSH: no web UI / port 80.
  PACKAGES="$PACKAGES -luci -luci-light -luci-ssl -uhttpd -uhttpd-mod-ubus"
  # Temp status is LuCI-only.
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

# Collapse whitespace for logging / make.
PACKAGES=$(echo "$PACKAGES" | tr -s '[:space:]' ' ' | sed 's/^ //;s/ $//')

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
echo "CUSTOM_REPOS=${CUSTOM_REPOS:-<none>}"
echo "DOMAIN_LIMIT_REPO=$DOMAIN_LIMIT_REPO"
echo "DOMAIN_LIMIT_REF=$DOMAIN_LIMIT_REF"
echo "PACKAGES=$PACKAGES"
echo "IB_URL=$IB_URL"
echo "==========================="

# --- ImageBuilder ------------------------------------------------------------

if [ ! -d "$IB" ]; then
  echo "Downloading ImageBuilder ${OPENWRT_VERSION} (${TARGET})..."
  wget -q --show-progress "$IB_URL"
  tar --zstd -xf "${IB}.tar.zst"
fi

mkdir -p "$IB/packages"

# Refresh local package dir each rebuild.
rm -f "$IB/packages"/*.apk
rm -f "$IB/packages/packages.adb"

# Optional user drop-in .apk files from packages/.
if [ -d packages ]; then
  for apk in packages/*.apk; do
    [ -f "$apk" ] || continue
    cp -f "$apk" "$IB/packages/"
    echo "Local package: $(basename "$apk")"
  done
fi

# Domain Rate Limit: fetch + build from GitHub when enabled.
if is_true "$INCLUDE_DOMAIN_LIMIT"; then
  parse_github_repo "${DOMAIN_LIMIT_REPO}@${DOMAIN_LIMIT_REF}"
  DL_DIR=$(clone_or_update_repo "$_REPO_URL" "$_REPO_REF" "$_REPO_NAME")
  echo "Building Domain Rate Limit packages from ${DOMAIN_LIMIT_REPO}@${DOMAIN_LIMIT_REF}..."
  harvest_repo_apks "$DL_DIR"

  if ! ls "$IB/packages"/domain-limit-*.apk >/dev/null 2>&1; then
    die "domain-limit-*.apk was not produced (required when INCLUDE_DOMAIN_LIMIT=true)"
  fi
  if is_true "$INCLUDE_LUCI" && ! ls "$IB/packages"/luci-app-domain-limit-*.apk >/dev/null 2>&1; then
    die "luci-app-domain-limit-*.apk was not produced (required when INCLUDE_LUCI=true and INCLUDE_DOMAIN_LIMIT=true)"
  fi
fi

# Additional custom GitHub package repos.
REPO_LIST=$(normalize_repo_list "$CUSTOM_REPOS")
if [ -n "$REPO_LIST" ]; then
  for spec in $REPO_LIST; do
    parse_github_repo "$spec"
    # Skip if this is the same as the domain-limit repo already harvested.
    DEST=$(clone_or_update_repo "$_REPO_URL" "$_REPO_REF" "$_REPO_NAME")
    echo "Harvesting custom repo ${spec}..."
    harvest_repo_apks "$DEST"
  done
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
# Clear previous firmware artifacts but keep the directory.
find "$OUT_DIR" -mindepth 1 -maxdepth 1 -exec rm -rf {} +

SRC_DIR="${IB}/${IB_TARGET_DIR}"
if [ ! -d "$SRC_DIR" ]; then
  die "ImageBuilder output directory not found: $SRC_DIR"
fi

# Collect sysupgrade images (and x86 combined images) for this profile/build.
# Prefer matches that include EXTRA_IMAGE_NAME + PROFILE; fall back to PROFILE only.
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

# x86/64 often ships *-combined*.img.gz instead of (or in addition to) sysupgrade.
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

# Deduplicate paths (combined + sysupgrade overlap is unlikely but cheap to guard).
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
  echo "- CUSTOM_REPOS=${CUSTOM_REPOS:-<none>}"
  if is_true "$INCLUDE_DOMAIN_LIMIT"; then
    echo "- DOMAIN_LIMIT_REPO=${DOMAIN_LIMIT_REPO}@${DOMAIN_LIMIT_REF}"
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
