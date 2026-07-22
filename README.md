# iPhone Passkey (caBLE) Troubleshooting for Linux

This project contains an experimental workaround for iPhone cross-device
passkey failures seen with Chromium, BlueZ, and some Intel Bluetooth adapters.
It is aimed at Ubuntu 24.04-class systems. It is not a universal WebAuthn fix,
and the exact failure mode should be confirmed on other distributions or
adapters before installation.

## Important safety notes

- `fix.sh` runs as root, builds BlueZ 5.77, and installs it over the
  distribution copy. Read the script and keep a system backup first.
- The installer will not downgrade a BlueZ version newer than 5.77 unless
  `ALLOW_BLUEZ_DOWNGRADE=1` is explicitly set.
- Bluetooth discoverability is limited to 180 seconds. The project no longer
  enables permanent discoverability or launches unmanaged `dbus-monitor`
  processes.
- The optional device cleaner acts only above 100 known devices, stops at 60,
  and preserves paired, trusted, and connected devices.

## What the installer changes

1. Backs up `/etc/bluetooth/main.conf`.
2. Downloads BlueZ 5.77 from kernel.org and verifies its pinned SHA-256 digest.
3. Applies `patches/bluez-5.77-discovery-filter.patch` and builds BlueZ, unless
   a newer version is already installed.
4. Updates only the owned BlueZ settings (`Experimental`,
   `KernelExperimental`, `FastConnectable`, and GATT `Cache`) while preserving
   unrelated configuration.
5. Installs the privacy, bounded passkey-ready, and high-water cleaner services.

The BlueZ patch clears `current_discovery_filter` when discovery stops. This
addresses the stale-filter behavior this project was designed around. A large
number of temporary BLE objects is treated as a separate pressure symptom, not
as proof of a fixed D-Bus slot limit.

## Install

Requirements:

- Ubuntu 24.04 or a compatible Debian/systemd-based distribution
- BlueZ and an available Bluetooth adapter
- A Chromium-based browser and an iPhone configured with passkeys

```bash
sudo ./fix.sh
```

The build takes several minutes. If it fails, the installer prints the private
temporary directory containing the build logs.

## Use and recovery

Try the cross-device passkey flow normally. If Bluetooth is stuck after a
suspend/resume cycle or failed attempt, run:

```bash
sudo ./passkey-reset.sh
```

The reset power-cycles the adapter, reapplies privacy, and opens a three-minute
discoverability window. Every potentially blocking `btmgmt` operation has a
timeout.

Check the installed services with:

```bash
systemctl is-active bluetooth-privacy.service \
  ble-device-cleaner.service passkey-ready.service
```

For a reproducible diagnostic capture:

```bash
sudo ./trace-cable.sh hci0
```

The trace is written below `/tmp/cable-trace-<timestamp>/` and can contain
Bluetooth addresses and device metadata. Review it before sharing.

## Advertisement monitor utility

`cable-filter.py` is an optional diagnostic monitor for FIDO caBLE service data
(UUID `0xFFF9`). It now implements BlueZ's required ObjectManager application
hierarchy and unregisters cleanly. It does not globally suppress unrelated
advertisements. It requires the Python `dbus` and PyGObject packages:

```bash
sudo python3 ./cable-filter.py hci0
```

## Files

| File | Purpose |
|---|---|
| `fix.sh` | Verified BlueZ build, scoped configuration update, and service install |
| `passkey-reset.sh` | Bounded adapter recovery |
| `fast-cleaner.sh` | High-water cleanup of temporary BlueZ devices |
| `cable-filter.py` | Optional caBLE advertisement monitor |
| `trace-cable.sh` | Bluetooth, D-Bus, and HCI diagnostic capture |
| `rollback.sh` | Reinstall distribution BlueZ and remove project services |
| `patches/bluez-5.77-discovery-filter.patch` | Patch applied to BlueZ 5.77 |

The other cleaner and keepalive scripts are experiments and are not installed
by `fix.sh`.

## Rollback

```bash
sudo ./rollback.sh
```

Rollback reinstalls the distribution's `bluez` package, restores the saved
configuration when present, removes every project service (including the
passkey-ready and legacy MSFT service), and disables the privacy setting.

## Scope of the diagnosis

The original project attributed failures to a stale BlueZ discovery filter,
Intel/MSFT advertisement monitoring, and an accumulation of temporary BlueZ
objects. The discovery-filter patch is directly testable against BlueZ 5.77.
The adapter-specific claims vary by kernel and firmware and should be treated as
a working hypothesis, not a guarantee. The legacy raw-HCI “disable MSFT” script
was removed because a one-shot vendor command did not establish that firmware
monitoring was disabled and could report success without changing the state.

## License

MIT
