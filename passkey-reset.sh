#!/bin/bash
# =============================================================================
# Passkey Reset — Quick adapter reset for when passkeys stop working
# Usage: sudo ./passkey-reset.sh
#
# Run this after sleep/resume, or whenever "Connecting..." stalls.
# =============================================================================
set -Eeuo pipefail

warn() { printf '⚠ %s\n' "$*" >&2; }

if [ "${EUID:-0}" -ne 0 ]; then
    printf 'Run as root: sudo %s\n' "$0" >&2
    exit 1
fi

echo "Resetting Bluetooth for passkeys..."

# 1. Full service restart
timeout 30 systemctl restart bluetooth
sleep 3

# 2. Configure adapter (ORDER MATTERS: power off → settings → power on)
# NOTE: btmgmt can hang indefinitely (especially power off after boot).
# Wrap all calls with timeout to prevent blocking the auto-reset daemon.
timeout 5 btmgmt power off 2>/dev/null || warn "btmgmt power off failed or timed out (continuing)"
sleep 1
timeout 5 btmgmt bondable on 2>/dev/null || warn "could not enable bondable mode"
timeout 5 btmgmt privacy on 2>/dev/null || warn "could not enable privacy"
sleep 1
timeout 5 btmgmt power on 2>/dev/null || warn "btmgmt power on failed or timed out"
sleep 2

# 3. Open a short, bounded discovery window. Permanent discoverability is not
# necessary and needlessly exposes the host.
timeout 10 bluetoothctl discoverable-timeout 180 >/dev/null 2>&1 || warn "could not set discoverable timeout"
timeout 10 bluetoothctl pairable on >/dev/null 2>&1 || warn "could not enable pairable mode"
timeout 10 bluetoothctl discoverable on >/dev/null 2>&1 || warn "could not enable discoverability"

# 4. Ensure runtime services are active
timeout 15 systemctl start ble-device-cleaner.service 2>/dev/null || true

# 5. Verify
sleep 1
SETTINGS=$(
    timeout 5 btmgmt info 2>/dev/null | grep "current settings" | head -1 || true
)
echo ""
echo "✅ Ready — $SETTINGS"
echo ""

# If btmgmt hangs, we don't want to block the whole reset script.
if [ -z "$SETTINGS" ]; then
    echo "⚠ btmgmt info timed out or returned no settings (continuing)"
    echo ""
fi

# Check key flags
if echo "$SETTINGS" | grep -q "privacy"; then
    echo "   Privacy: ON ✓"
else
    echo "   Privacy: MISSING ✗ (try rebooting)"
fi

if echo "$SETTINGS" | grep -q "bondable"; then
    echo "   Bondable: ON ✓"
else
    echo "   Bondable: MISSING ✗"
fi

if echo "$SETTINGS" | grep -q "discoverable"; then
    echo "   Discoverable: ON ✓"
else
    echo "   Discoverable: MISSING ✗"
fi

CLEANER=$(systemctl is-active ble-device-cleaner.service 2>/dev/null || true)
if [ "$CLEANER" = "active" ]; then
    echo "   Device Cleaner: RUNNING ✓"
else
    echo "   Device Cleaner: NOT RUNNING (optional; no unmanaged process started)"
fi

echo ""
echo "Next: open chrome://bluetooth-internals in your browser (Chrome, Brave, Edge), close it, then try passkey"
