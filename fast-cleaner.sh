#!/usr/bin/env bash
# Reduce excessive temporary BlueZ objects without disrupting active, paired,
# or trusted devices. Cleanup only begins above the high-water mark and stops
# at the target count.

set -u

HIGH_WATER_MARK="${BLE_CLEANER_HIGH_WATER_MARK:-100}"
TARGET_COUNT="${BLE_CLEANER_TARGET_COUNT:-60}"
INTERVAL_SECONDS="${BLE_CLEANER_INTERVAL_SECONDS:-10}"

for value in "${HIGH_WATER_MARK}" "${TARGET_COUNT}" "${INTERVAL_SECONDS}"; do
    [[ "${value}" =~ ^[0-9]+$ ]] || {
        echo "[BLE Cleaner] thresholds and interval must be non-negative integers" >&2
        exit 2
    }
done

if (( TARGET_COUNT >= HIGH_WATER_MARK )); then
    echo "[BLE Cleaner] target count must be lower than the high-water mark" >&2
    exit 2
fi

echo "[BLE Cleaner] Starting (clean above ${HIGH_WATER_MARK}, stop at ${TARGET_COUNT})"

while true; do
    mapfile -t macs < <(bluetoothctl devices 2>/dev/null | awk '$1 == "Device" { print $2 }')
    count=${#macs[@]}

    if (( count > HIGH_WATER_MARK )); then
        removed=0
        for mac in "${macs[@]}"; do
            (( count - removed <= TARGET_COUNT )) && break

            info=$(timeout 3 bluetoothctl info "${mac}" 2>/dev/null || true)
            if [[ "${info}" == *"Paired: yes"* ]] ||
               [[ "${info}" == *"Connected: yes"* ]] ||
               [[ "${info}" == *"Trusted: yes"* ]]; then
                continue
            fi

            if timeout 3 bluetoothctl remove "${mac}" >/dev/null 2>&1; then
                ((removed += 1))
            fi
        done
        echo "[BLE Cleaner] Removed ${removed} temporary device(s); started with ${count}"
    fi

    sleep "${INTERVAL_SECONDS}"
done
