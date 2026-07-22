#!/usr/bin/env python3
"""Register a BlueZ advertisement monitor for the FIDO caBLE UUID (0xFFF9)."""

import argparse
import re
import signal
import sys

import dbus
import dbus.mainloop.glib
import dbus.service
from gi.repository import GLib


BLUEZ_BUS = "org.bluez"
MONITOR_IFACE = "org.bluez.AdvertisementMonitor1"
MONITOR_MGR_IFACE = "org.bluez.AdvertisementMonitorManager1"
OBJECT_MANAGER_IFACE = "org.freedesktop.DBus.ObjectManager"
PROPERTIES_IFACE = "org.freedesktop.DBus.Properties"
APP_PATH = "/com/passkey"
MONITOR_PATH = f"{APP_PATH}/monitor0"


class InvalidArgs(dbus.exceptions.DBusException):
    _dbus_error_name = "org.freedesktop.DBus.Error.InvalidArgs"


class PropertyReadOnly(dbus.exceptions.DBusException):
    _dbus_error_name = "org.freedesktop.DBus.Error.PropertyReadOnly"


def monitor_properties():
    pattern = dbus.Struct(
        (
            dbus.Byte(0),
            dbus.Byte(0x16),  # Service Data - 16-bit UUID
            dbus.Array([dbus.Byte(0xF9), dbus.Byte(0xFF)], signature="y"),
        ),
        signature="yyay",
    )
    return {
        "Type": dbus.String("or_patterns"),
        "Patterns": dbus.Array([pattern], signature="(yyay)"),
    }


class AdvMonitor(dbus.service.Object):
    """D-Bus object implementing BlueZ AdvertisementMonitor1."""

    @dbus.service.method(MONITOR_IFACE, in_signature="", out_signature="")
    def Release(self):
        print("[Monitor] Released by BlueZ")

    @dbus.service.method(MONITOR_IFACE, in_signature="", out_signature="")
    def Activate(self):
        print("[Monitor] Advertisement monitor active")

    @dbus.service.method(MONITOR_IFACE, in_signature="o", out_signature="")
    def DeviceFound(self, device):
        print(f"[Monitor] caBLE device found: {device}")

    @dbus.service.method(MONITOR_IFACE, in_signature="o", out_signature="")
    def DeviceLost(self, device):
        print(f"[Monitor] caBLE device lost: {device}")

    @dbus.service.method(PROPERTIES_IFACE, in_signature="ss", out_signature="v")
    def Get(self, interface, prop):
        if interface != MONITOR_IFACE or prop not in monitor_properties():
            raise InvalidArgs("Unknown property")
        return monitor_properties()[prop]

    @dbus.service.method(PROPERTIES_IFACE, in_signature="s", out_signature="a{sv}")
    def GetAll(self, interface):
        if interface != MONITOR_IFACE:
            raise InvalidArgs("Unknown interface")
        return monitor_properties()

    @dbus.service.method(PROPERTIES_IFACE, in_signature="ssv", out_signature="")
    def Set(self, interface, prop, value):
        raise PropertyReadOnly("Properties are read-only")


class MonitorApplication(dbus.service.Object):
    """ObjectManager root required by RegisterMonitor."""

    @dbus.service.method(OBJECT_MANAGER_IFACE, out_signature="a{oa{sa{sv}}}")
    def GetManagedObjects(self):
        return {dbus.ObjectPath(MONITOR_PATH): {MONITOR_IFACE: monitor_properties()}}


def parse_args():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "adapter",
        nargs="?",
        default="hci0",
        help="BlueZ adapter name (default: hci0)",
    )
    args = parser.parse_args()
    if not re.fullmatch(r"hci[0-9]+", args.adapter):
        parser.error("adapter must look like hci0 or hci1")
    return args


def main():
    args = parse_args()
    adapter_path = f"/org/bluez/{args.adapter}"

    dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
    bus = dbus.SystemBus()
    manager_object = bus.get_object(BLUEZ_BUS, adapter_path)
    manager = dbus.Interface(manager_object, MONITOR_MGR_IFACE)
    manager_properties = dbus.Interface(manager_object, PROPERTIES_IFACE)

    try:
        supported = manager_properties.Get(MONITOR_MGR_IFACE, "SupportedMonitorTypes")
    except dbus.exceptions.DBusException as error:
        print(f"[Monitor] Adapter does not expose advertisement monitoring: {error}", file=sys.stderr)
        return 1

    if "or_patterns" not in supported:
        print("[Monitor] BlueZ does not support or_patterns monitors", file=sys.stderr)
        return 1

    # Keep references alive for the lifetime of the registration.
    application = MonitorApplication(bus, APP_PATH)
    monitor = AdvMonitor(bus, MONITOR_PATH)
    loop = GLib.MainLoop()
    registered = False

    def stop(_signal, _frame):
        loop.quit()

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)

    try:
        print(f"[Monitor] Registering caBLE filter on {adapter_path}")
        manager.RegisterMonitor(dbus.ObjectPath(APP_PATH))
        registered = True
        print("[Monitor] Running (Ctrl+C to stop)")
        loop.run()
    except dbus.exceptions.DBusException as error:
        print(f"[Monitor] Registration failed: {error}", file=sys.stderr)
        return 1
    finally:
        if registered:
            try:
                manager.UnregisterMonitor(dbus.ObjectPath(APP_PATH))
            except dbus.exceptions.DBusException as error:
                print(f"[Monitor] Unregister warning: {error}", file=sys.stderr)
        # Explicitly retain these objects through unregistration.
        _ = (application, monitor)

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
