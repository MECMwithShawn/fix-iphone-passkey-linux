import ast
import shutil
import subprocess
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


class ProjectAuditTests(unittest.TestCase):
    def test_python_monitor_parses(self):
        ast.parse((ROOT / "cable-filter.py").read_text(encoding="utf-8"))

    def test_shell_scripts_parse(self):
        bash = shutil.which("bash")
        if bash is None:
            self.skipTest("bash is not installed")
        for script in ROOT.glob("*.sh"):
            with self.subTest(script=script.name):
                subprocess.run([bash, "-n", str(script)], check=True)

    def test_installer_pins_and_verifies_bluez(self):
        installer = (ROOT / "fix.sh").read_text(encoding="utf-8")
        self.assertIn("BLUEZ_SHA256=", installer)
        self.assertIn("sha256sum --check --status", installer)
        self.assertIn("mktemp -d", installer)
        self.assertIn("ALLOW_BLUEZ_DOWNGRADE", installer)

    def test_passkey_service_has_bounded_discoverability(self):
        unit = (ROOT / "systemd" / "passkey-ready.service").read_text(encoding="utf-8")
        self.assertIn("discoverable-timeout 180", unit)
        self.assertNotIn("discoverable-timeout 0", unit)
        self.assertNotIn("dbus-monitor", unit)

    def test_cleaner_preserves_in_use_devices(self):
        cleaner = (ROOT / "fast-cleaner.sh").read_text(encoding="utf-8")
        for state in ("Paired: yes", "Connected: yes", "Trusted: yes"):
            self.assertIn(state, cleaner)
        self.assertIn("HIGH_WATER_MARK", cleaner)

    def test_rollback_covers_every_installed_service(self):
        rollback = (ROOT / "rollback.sh").read_text(encoding="utf-8")
        for service in (
            "bluetooth-privacy.service",
            "ble-device-cleaner.service",
            "passkey-ready.service",
        ):
            self.assertIn(service, rollback)

    def test_legacy_unverified_msft_command_is_absent(self):
        self.assertFalse((ROOT / "disable-msft-scanning.sh").exists())
        self.assertFalse((ROOT / "patches" / "btintel-disable-msft.patch").exists())


if __name__ == "__main__":
    unittest.main()
