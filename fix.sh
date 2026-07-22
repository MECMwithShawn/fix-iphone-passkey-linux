#!/bin/bash
# =============================================================================
# Fix iPhone Passkey (caBLE) on Ubuntu 24.04 / Linux
# Upgrades BlueZ 5.72 → 5.77, applies discovery filter patch, and configures
# all required services for reliable iPhone passkey connections.
#
# Usage: sudo ./fix.sh
# Rollback: sudo ./rollback.sh
# =============================================================================
set -Eeuo pipefail

BLUEZ_VERSION="5.77"
BLUEZ_URL="https://www.kernel.org/pub/linux/bluetooth/bluez-${BLUEZ_VERSION}.tar.xz"
BLUEZ_SHA256="5d032fdc1d4a085813554f57591e2e1fb0ceb2b3616ee56f689bc00e1d150812"
MAIN_CONF="/etc/bluetooth/main.conf"
BACKUP_SUFFIX=".bak.pre-passkey-fix"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ADAPTER_DIR=""
WORK_DIR=""
RUN_CONF_BACKUP=""
SKIP_BLUEZ_BUILD=false

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

log()  { echo -e "${GREEN}[✓]${NC} $1"; }
warn() { echo -e "${YELLOW}[!]${NC} $1"; }
fail() { echo -e "${RED}[✗]${NC} $1"; exit 1; }

cleanup() {
    local status=$?
    if [ -n "${WORK_DIR}" ] && [ -d "${WORK_DIR}" ]; then
        if [ "${status}" -eq 0 ]; then
            rm -rf -- "${WORK_DIR}"
        else
            warn "Installation failed; build logs were kept in ${WORK_DIR}"
        fi
    fi
    if [ -n "${RUN_CONF_BACKUP}" ]; then
        rm -f -- "${RUN_CONF_BACKUP}"
    fi
    return "${status}"
}
trap cleanup EXIT

set_ini_value() {
    local section=$1 key=$2 value=$3 tmp
    tmp=$(mktemp "${MAIN_CONF}.passkey.XXXXXX")
    awk -v target="${section}" -v key="${key}" -v value="${value}" '
        function section_name(line, name) {
            name = line
            sub(/^[[:space:]]*\[/, "", name)
            sub(/\].*$/, "", name)
            return name
        }
        BEGIN { in_target = 0; saw_target = 0; wrote = 0 }
        /^[[:space:]]*\[[^]]+\]/ {
            if (in_target && !wrote) {
                print key " = " value
                wrote = 1
            }
            in_target = (section_name($0) == target)
            if (in_target) saw_target = 1
            print
            next
        }
        {
            if (in_target && $0 ~ "^[[:space:]#;]*" key "[[:space:]]*=") {
                if (!wrote) {
                    print key " = " value
                    wrote = 1
                }
                next
            }
            print
        }
        END {
            if (in_target && !wrote) print key " = " value
            if (!saw_target) {
                print ""
                print "[" target "]"
                print key " = " value
            }
        }
    ' "${MAIN_CONF}" > "${tmp}"
    chown --reference="${MAIN_CONF}" "${tmp}"
    chmod --reference="${MAIN_CONF}" "${tmp}"
    mv -f -- "${tmp}" "${MAIN_CONF}"
}

# --- Pre-flight checks -------------------------------------------------------

if [ "$EUID" -ne 0 ]; then
    fail "Please run as root: sudo ./fix.sh"
fi

for command in apt-get awk bluetoothd btmgmt dpkg install mktemp sha256sum systemctl; do
    command -v "${command}" >/dev/null 2>&1 || fail "Required command not found: ${command}"
done

[ -f "${SCRIPT_DIR}/patches/bluez-5.77-discovery-filter.patch" ] || \
    fail "Required BlueZ patch is missing"

echo "============================================="
echo " iPhone Passkey (caBLE) Fix for Linux"
echo " Patched BlueZ ${BLUEZ_VERSION} + Runtime Services"
echo "============================================="
echo ""

CURRENT_VERSION=$(bluetoothd --version 2>/dev/null || echo "unknown")
echo "Current BlueZ version: ${CURRENT_VERSION}"
echo "Target BlueZ version:  ${BLUEZ_VERSION}"
echo ""

if [ "${CURRENT_VERSION}" != "unknown" ] && \
   dpkg --compare-versions "${CURRENT_VERSION}" gt "${BLUEZ_VERSION}" && \
   [ "${ALLOW_BLUEZ_DOWNGRADE:-0}" != "1" ]; then
    SKIP_BLUEZ_BUILD=true
    warn "Installed BlueZ ${CURRENT_VERSION} is newer than ${BLUEZ_VERSION}; it will not be downgraded"
    warn "Set ALLOW_BLUEZ_DOWNGRADE=1 only if you intentionally want the patched 5.77 build"
fi

# Detect adapter
ADAPTER_MAC=$(hciconfig hci0 2>/dev/null | grep -oP 'BD Address: \K[A-F0-9:]+' || true)
if [ -n "$ADAPTER_MAC" ]; then
    ADAPTER_DIR="/var/lib/bluetooth/${ADAPTER_MAC}"
    log "Detected adapter: ${ADAPTER_MAC}"
else
    warn "Could not detect adapter MAC — skipping cache purge"
fi

# --- Step 1: Backup ----------------------------------------------------------

echo ""
echo "--- Step 1: Backup current configuration ---"

if [ -f "${MAIN_CONF}" ] && [ ! -f "${MAIN_CONF}${BACKUP_SUFFIX}" ]; then
    cp "${MAIN_CONF}" "${MAIN_CONF}${BACKUP_SUFFIX}"
    log "Backed up ${MAIN_CONF}"
else
    warn "Backup already exists or config not found"
fi

# make install may replace main.conf. Keep a per-run copy so the scoped edits
# below always start from the configuration that existed when this run began.
if [ -f "${MAIN_CONF}" ]; then
    RUN_CONF_BACKUP=$(mktemp "/tmp/iphone-passkey-main-conf.XXXXXX")
    cp -a -- "${MAIN_CONF}" "${RUN_CONF_BACKUP}"
fi

# --- Step 2: Install build dependencies --------------------------------------

echo ""
echo "--- Step 2: Install build dependencies ---"

if [ "${SKIP_BLUEZ_BUILD}" = false ]; then
    apt-get update -qq
    apt-get install -y -qq \
        build-essential \
        libreadline-dev \
        libical-dev \
        libdbus-1-dev \
        libudev-dev \
        libglib2.0-dev \
        python3-docutils \
        flex bison \
        libdw-dev \
        libell-dev \
        libjson-c-dev \
        wget patch xz-utils \
        > /dev/null 2>&1
    log "Build dependencies installed"

    for command in make nproc patch tar wget; do
        command -v "${command}" >/dev/null 2>&1 || \
            fail "Required command not found after dependency installation: ${command}"
    done
else
    log "Build dependencies not needed"
fi

# --- Step 3: Download, patch, and build BlueZ --------------------------------

echo ""
echo "--- Step 3: Build BlueZ ${BLUEZ_VERSION} with discovery filter patch ---"

if [ "${SKIP_BLUEZ_BUILD}" = false ]; then
    WORK_DIR=$(mktemp -d "/tmp/iphone-passkey-bluez.XXXXXX")
    ARCHIVE="${WORK_DIR}/bluez-${BLUEZ_VERSION}.tar.xz"
    BUILD_DIR="${WORK_DIR}/bluez-${BLUEZ_VERSION}"

    echo "Downloading BlueZ ${BLUEZ_VERSION}..."
    wget --quiet --https-only --secure-protocol=TLSv1_2 \
        --output-document="${ARCHIVE}" "${BLUEZ_URL}"
    echo "${BLUEZ_SHA256}  ${ARCHIVE}" | sha256sum --check --status || \
        fail "BlueZ archive checksum verification failed"
    log "Downloaded and verified"

    tar --extract --xz --file="${ARCHIVE}" --directory="${WORK_DIR}" --no-same-owner
    log "Extracted"

    cd "${BUILD_DIR}"
    echo "Applying discovery filter patch..."
    patch --batch --forward -p1 < "${SCRIPT_DIR}/patches/bluez-5.77-discovery-filter.patch"
    log "Patch applied"

    echo "Configuring (this takes a moment)..."
    ./configure \
        --prefix=/usr \
        --mandir=/usr/share/man \
        --sysconfdir=/etc \
        --localstatedir=/var \
        --enable-experimental \
        --enable-testing \
        > "${WORK_DIR}/configure.log" 2>&1
    log "Configured"

    echo "Compiling (this takes 2-3 minutes)..."
    make -j"$(nproc)" > "${WORK_DIR}/make.log" 2>&1
    log "Compiled"

    echo "Installing..."
    systemctl stop bluetooth 2>/dev/null || true
    sleep 1
    make install > "${WORK_DIR}/install.log" 2>&1
    log "Installed BlueZ ${BLUEZ_VERSION}"
else
    log "Preserving newer BlueZ ${CURRENT_VERSION}; applying configuration and services only"
fi

# --- Step 4: Configure BlueZ -------------------------------------------------

echo ""
echo "--- Step 4: Configure BlueZ ---"

if [ -n "${RUN_CONF_BACKUP}" ]; then
    cp -a -- "${RUN_CONF_BACKUP}" "${MAIN_CONF}"
fi

if [ ! -f "${MAIN_CONF}" ]; then
    install -m 0644 /dev/null "${MAIN_CONF}"
fi

# Change only the settings this project owns. Preserve all unrelated local
# Bluetooth configuration and its file permissions.
set_ini_value General Experimental true
set_ini_value General KernelExperimental 15c0a148-c273-11ea-b3de-0242ac130004
set_ini_value General FastConnectable true
set_ini_value GATT Cache no

log "BlueZ config updated without replacing unrelated settings"

# --- Step 5: Systemd override ------------------------------------------------

echo ""
echo "--- Step 5: Create systemd override ---"

mkdir -p /etc/systemd/system/bluetooth.service.d
install -m 0644 "${SCRIPT_DIR}/systemd/bluetooth-override.conf" \
    /etc/systemd/system/bluetooth.service.d/passkey-fix.conf
log "Systemd override created (--experimental -P battery)"

# --- Step 6: Privacy startup service -----------------------------------------

echo ""
echo "--- Step 6: Create BLE privacy startup service ---"

install -m 0644 "${SCRIPT_DIR}/systemd/bluetooth-privacy.service" \
    /etc/systemd/system/bluetooth-privacy.service

log "BLE privacy service created"

# --- Step 7: BLE device cleaner service --------------------------------------

echo ""
echo "--- Step 7: Create BLE device cleaner service ---"

install -m 0755 "${SCRIPT_DIR}/fast-cleaner.sh" /usr/local/bin/ble-device-cleaner.sh
install -m 0644 "${SCRIPT_DIR}/systemd/ble-device-cleaner.service" \
    /etc/systemd/system/ble-device-cleaner.service

log "BLE device cleaner service created"

# --- Step 8: Passkey-ready service -------------------------------------------

echo ""
echo "--- Step 8: Create passkey-ready service ---"

install -m 0644 "${SCRIPT_DIR}/systemd/passkey-ready.service" \
    /etc/systemd/system/passkey-ready.service

log "Passkey-ready service created"

# --- Step 9: Enable and reload -----------------------------------------------

echo ""
echo "--- Step 9: Enable services ---"

systemctl daemon-reload
systemctl enable --now bluetooth-privacy.service 2>/dev/null
systemctl enable --now ble-device-cleaner.service 2>/dev/null
systemctl enable --now passkey-ready.service 2>/dev/null
log "Services enabled"

# --- Step 10: Clear device cache ---------------------------------------------

echo ""
echo "--- Step 10: Clear stale device cache ---"

if [ -n "$ADAPTER_DIR" ] && [ -d "${ADAPTER_DIR}/cache" ]; then
    find "${ADAPTER_DIR}/cache" -mindepth 1 -maxdepth 1 -delete
    log "Device cache cleared"
else
    warn "Skipped cache clear (adapter dir not found)"
fi

# --- Step 11: Restart and verify ---------------------------------------------

echo ""
echo "--- Step 11: Restart and verify ---"

systemctl start bluetooth
sleep 3

# Enable privacy
systemctl start bluetooth-privacy.service 2>/dev/null
sleep 3

# Start cleaner
systemctl start ble-device-cleaner.service 2>/dev/null

NEW_VERSION=$(bluetoothd --version 2>/dev/null || echo "unknown")
SETTINGS=$(timeout 5 btmgmt info 2>/dev/null | grep "current settings" | head -1 || echo "unknown")

echo ""
echo "============================================="
echo " Verification"
echo "============================================="
echo ""
echo "BlueZ version: ${NEW_VERSION}"
echo "Settings: ${SETTINGS}"
echo ""

# Check key requirements
PASS=true

if [ "${SKIP_BLUEZ_BUILD}" = true ]; then
    log "BlueZ ${NEW_VERSION}: preserved (newer than pinned build)"
elif [ "$NEW_VERSION" != "$BLUEZ_VERSION" ]; then
    warn "BlueZ version mismatch: expected ${BLUEZ_VERSION}, got ${NEW_VERSION}"
    PASS=false
else
    log "BlueZ ${BLUEZ_VERSION}: OK"
fi

if echo "$SETTINGS" | grep -q "privacy"; then
    log "BLE Privacy: ON"
else
    warn "BLE Privacy: OFF (will apply on next reboot)"
    PASS=false
fi

if echo "$SETTINGS" | grep -q "le"; then
    log "BLE (LE): ON"
else
    warn "BLE (LE): OFF"
    PASS=false
fi

if echo "$SETTINGS" | grep -q "discoverable"; then
    log "Discoverable: ON"
else
    warn "Discoverable: OFF"
fi

PROC=$(systemctl show --property=ExecStart --value bluetooth.service 2>/dev/null || true)
if echo "$PROC" | grep -q "\-\-experimental"; then
    log "Experimental mode: ON"
else
    warn "Experimental mode: OFF"
    PASS=false
fi

if systemctl is-active ble-device-cleaner.service >/dev/null 2>&1; then
    log "Device cleaner: RUNNING"
else
    warn "Device cleaner: NOT RUNNING"
fi

echo ""
if [ "$PASS" = true ]; then
    echo -e "${GREEN}============================================="
    echo " ✅ ALL CHECKS PASSED"
    echo ""
    echo " Next steps:"
    echo "   1. Open your Chromium-based browser (Chrome, Brave, Edge, etc.)"
    echo "   2. Visit chrome://bluetooth-internals (then close it)"
    echo "   3. Try the passkey QR flow!"
    echo -e "=============================================${NC}"
else
    echo -e "${YELLOW}============================================="
    echo " ⚠️  SOME CHECKS NEED ATTENTION"
    echo " Review the warnings above"
    echo " Try rebooting — privacy service will auto-apply"
    echo -e "=============================================${NC}"
fi
echo ""
