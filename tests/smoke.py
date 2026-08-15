#!/usr/bin/env python3
"""
Smoke test for lefthand-mouse (run as root; needs /dev/uinput + python3-evdev).

Create a synthetic source mouse via uinput, run the T3 grab+swap daemon against it,
inject a physical BTN_LEFT, and assert the daemon's cloned device emits BTN_RIGHT
(the actual button swap end-to-end). Matcher/rule-generation logic is covered
separately and offline by tests/unit.sh.

Usage: sudo HELPER=./lefthand-mouse-evdev python3 tests/smoke.py
"""
import os
import select
import subprocess
import sys
import time

from evdev import InputDevice, UInput, ecodes as e, list_devices

HELPER = os.environ.get("HELPER", "lefthand-mouse-evdev")
VENDOR, PRODUCT = 0x1234, 0x5678
SRC_NAME = "lhm-test-mouse"


def find_by_name(name):
    for path in list_devices():
        try:
            d = InputDevice(path)
            if d.name == name:
                return d
        except OSError:
            pass
    return None


def test_swap(src):
    proc = subprocess.Popen([HELPER, "daemon", src.device.path], stderr=subprocess.PIPE)
    try:
        clone = None
        for _ in range(50):
            clone = find_by_name("Lefthand " + SRC_NAME)
            if clone:
                break
            time.sleep(0.1)
        if not clone:
            print("FAIL: cloned 'Lefthand' device never appeared")
            return False
        print("clone device: %s (%s)" % (clone.path, clone.name))
        time.sleep(0.3)

        # inject a physical LEFT click at the source
        src.write(e.EV_KEY, e.BTN_LEFT, 1); src.syn()
        time.sleep(0.05)
        src.write(e.EV_KEY, e.BTN_LEFT, 0); src.syn()

        seen = set()
        deadline = time.time() + 3
        while time.time() < deadline:
            r, _, _ = select.select([clone.fd], [], [], 0.2)
            if r:
                for ev in clone.read():
                    if ev.type == e.EV_KEY:
                        seen.add((ev.code, ev.value))
        print("clone key events:", sorted(seen))
        if (e.BTN_RIGHT, 1) in seen and not any(c == e.BTN_LEFT for c, _ in seen):
            print("PASS: physical BTN_LEFT delivered as BTN_RIGHT")
            return True
        print("FAIL: expected BTN_RIGHT, never saw BTN_LEFT")
        return False
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=3)
        except subprocess.TimeoutExpired:
            proc.kill()


def main():
    src = UInput(
        {e.EV_KEY: [e.BTN_LEFT, e.BTN_RIGHT, e.BTN_MIDDLE], e.EV_REL: [e.REL_X, e.REL_Y]},
        name=SRC_NAME, vendor=VENDOR, product=PRODUCT,
    )
    time.sleep(0.6)  # let udev enumerate
    print("source device: %s" % src.device.path)
    try:
        ok = test_swap(src)
    finally:
        src.close()
    print("RESULT:", "PASS" if ok else "FAIL")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
