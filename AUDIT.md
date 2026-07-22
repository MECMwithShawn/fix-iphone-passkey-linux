# Security and reliability audit

Audit date: 2026-07-21

Scope: installer, rollback/reset tools, cleaner daemons, systemd units, BlueZ
patch, Python advertisement monitor, and documentation.

## Corrected findings

| Severity | Finding | Resolution |
|---|---|---|
| Critical | Root installer downloaded an unverified archive into a predictable `/tmp` path | Pinned the kernel.org SHA-256 digest and moved download/build work into a private `mktemp` directory |
| High | Installer replaced all of `main.conf` and enabled globally permissive pairing/timeouts | Added scoped INI updates, preserved the per-run configuration, and removed `JustWorksRepairing=always` and the one-second temporary timeout |
| High | Cleaner removed every unpaired device every two seconds, including legitimate in-progress flows | Added high/low water marks and preserved paired, trusted, and connected devices |
| High | Adapter was permanently discoverable and an unmanaged privileged `dbus-monitor` was launched | Limited discoverability to 180 seconds and removed background monitor launches |
| High | Raw vendor-HCI script could report that MSFT scanning was disabled without establishing that state | Removed the script and its incomplete, non-buildable kernel patch |
| Medium | Python advertisement monitor registered the monitor object instead of an ObjectManager application root | Implemented the documented BlueZ hierarchy, capability check, adapter selection, and unregistration |
| Medium | Rollback left `passkey-ready.service` and the legacy MSFT service behind | Stop, disable, and remove all project/legacy units |
| Medium | Trace output used a predictable root-writable path | Create a private randomized directory with mode `0700` |
| Medium | Reset commands and service restarts could block indefinitely | Added timeouts and explicit nonfatal warnings |
| Low | Experimental cleaners were easy to run accidentally | Require an explicit destructive-cleanup environment opt-in |

## Verification performed

- All shell scripts pass `bash -n` using Git Bash.
- The Python monitor parses and compiles with Python 3.12.
- Seven project audit tests pass (the test suite's PATH-based Bash check is
  skipped on Windows; the explicit Bash pass covers it).
- The BlueZ patch applies cleanly in dry-run mode to the verified upstream
  BlueZ 5.77 archive.
- The pinned archive digest matches kernel.org's published checksum list.

## Remaining risks

1. `make install` writes a source-built BlueZ into `/usr`, outside normal
   package ownership. `rollback.sh` reinstalls Ubuntu's `bluez` package, but an
   upstream build can leave files that are not owned by that package. Packaging
   the patched build as a `.deb` would be the strongest long-term improvement.
2. This audit environment is Windows, so the scripts were not executed against
   a live Linux Bluetooth adapter or systemd. Hardware validation on the target
   AX211/kernel/firmware combination is still required.
3. The discovery-filter patch is project-specific and is not represented here
   as an accepted upstream BlueZ fix. Test repeated passkey attempts as well as
   ordinary BLE discovery before relying on it.
4. The installer assumes Ubuntu/Debian paths, `apt-get`, systemd, and the default
   `hci0` adapter for cache cleanup. Multi-adapter and non-Debian systems need
   explicit adaptation.
