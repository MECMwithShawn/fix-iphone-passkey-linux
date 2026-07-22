# Manual installation

These steps mirror `fix.sh` for users who want to inspect each system change.
They assume Ubuntu 24.04 and BlueZ 5.77. Do not downgrade a newer BlueZ release
without first checking whether the patch is still relevant.

## 1. Back up configuration

```bash
sudo cp -a /etc/bluetooth/main.conf \
  /etc/bluetooth/main.conf.bak.pre-passkey-fix
```

## 2. Install build dependencies

```bash
sudo apt update
sudo apt install -y build-essential libreadline-dev libical-dev \
  libdbus-1-dev libudev-dev libglib2.0-dev python3-docutils \
  flex bison libdw-dev libell-dev libjson-c-dev wget patch xz-utils
```

## 3. Download, verify, patch, and build BlueZ

Use a private temporary directory so another local user cannot substitute build
inputs.

```bash
work_dir="$(mktemp -d /tmp/iphone-passkey-bluez.XXXXXX)"
cd "$work_dir"
wget --https-only -O bluez-5.77.tar.xz \
  https://www.kernel.org/pub/linux/bluetooth/bluez-5.77.tar.xz
echo '5d032fdc1d4a085813554f57591e2e1fb0ceb2b3616ee56f689bc00e1d150812  bluez-5.77.tar.xz' \
  | sha256sum --check
tar --extract --xz --file bluez-5.77.tar.xz --no-same-owner
cd bluez-5.77
patch --batch --forward -p1 \
  < /path/to/project/patches/bluez-5.77-discovery-filter.patch
./configure --prefix=/usr --mandir=/usr/share/man --sysconfdir=/etc \
  --localstatedir=/var --enable-experimental --enable-testing
make -j"$(nproc)"
sudo systemctl stop bluetooth
sudo make install
```

Keep the terminal open until BlueZ has restarted successfully. Remove
`$work_dir` afterward.

## 4. Update BlueZ configuration

Edit `/etc/bluetooth/main.conf` and update or add these keys in their existing
sections. Preserve all unrelated settings.

```ini
[General]
Experimental = true
KernelExperimental = 15c0a148-c273-11ea-b3de-0242ac130004
FastConnectable = true

[GATT]
Cache = no
```

Do not set `JustWorksRepairing = always`, and do not reduce
`TemporaryTimeout` globally; both changes affect Bluetooth behavior beyond
passkeys.

## 5. Install the supplied units

From the project directory:

```bash
sudo install -d -m 0755 /etc/systemd/system/bluetooth.service.d
sudo install -m 0644 systemd/bluetooth-override.conf \
  /etc/systemd/system/bluetooth.service.d/passkey-fix.conf
sudo install -m 0644 systemd/bluetooth-privacy.service \
  /etc/systemd/system/bluetooth-privacy.service
sudo install -m 0644 systemd/ble-device-cleaner.service \
  /etc/systemd/system/ble-device-cleaner.service
sudo install -m 0644 systemd/passkey-ready.service \
  /etc/systemd/system/passkey-ready.service
sudo install -m 0755 fast-cleaner.sh \
  /usr/local/bin/ble-device-cleaner.sh

sudo systemctl daemon-reload
sudo systemctl enable --now bluetooth-privacy.service \
  ble-device-cleaner.service passkey-ready.service
```

The passkey-ready unit uses a 180-second discoverability timeout. It does not
start a background D-Bus monitor.

## 6. Verify

```bash
bluetoothd --version
timeout 5 btmgmt info
systemctl is-active bluetooth bluetooth-privacy.service \
  ble-device-cleaner.service passkey-ready.service
systemctl show --property=ExecStart bluetooth.service
```

Check that Bluetooth is active, privacy and LE appear in the current settings,
and the daemon command includes `--experimental`.

## 7. Roll back

Run the project rollback script:

```bash
sudo ./rollback.sh
```
