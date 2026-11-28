"""Check macOS power conditions outside each measured interval."""

import atexit
import json
import os
import re
import subprocess
import sys


def verify_mac_power(status, low_power, thermal, limits):
    if not status.startswith("Now drawing from 'AC Power'"):
        raise RuntimeError(f"benchmark needs AC power: {status.strip()}")
    if re.search(r";\s*discharging\b|Battery Warning:", status, re.IGNORECASE):
        raise RuntimeError(f"benchmark needs stable external power: {status.strip()}")
    # pmset can exit successfully after a sandbox denies its power queries.
    # Empty limit metadata from that failure does not establish nominal power.
    if re.search(r"^\s*Error:", limits, re.MULTILINE | re.IGNORECASE):
        raise RuntimeError(f"cannot verify macOS thermal conditions: {limits.strip()}")
    if low_power is not False or thermal != 0:
        raise RuntimeError(f"benchmark needs Low Power Mode off and nominal thermal state "
                           f"(low power={low_power}, thermal={thermal})")
    cpu_limits = {key: int(value) for key, value in re.findall(
        r"(CPU_Speed_Limit|Scheduler_Limit)\s*=\s*(\d+)", limits
    )}
    if any(value < 100 for value in cpu_limits.values()):
        raise RuntimeError(f"macOS reports a CPU performance limit: {cpu_limits}")
    snapshot = {"source": "AC Power", "low_power": False, "thermal": "nominal",
                "cpu_limits": cpu_limits}
    battery = re.search(r"(\d+)%;\s*([^;\n]+)", status)
    if battery:
        snapshot.update(battery_percent=int(battery[1]), battery_status=battery[2])
    return snapshot


_sleep_assertion = None


def check_power():
    global _sleep_assertion
    if sys.platform != "darwin":
        return None
    status = subprocess.check_output(["/usr/bin/pmset", "-g", "batt"], text=True)
    query = ('ObjC.import("Foundation"); const p = $.NSProcessInfo.processInfo; '
             'JSON.stringify([p.isLowPowerModeEnabled, Number(p.thermalState)])')
    low_power, thermal = json.loads(subprocess.check_output(
        ["/usr/bin/osascript", "-l", "JavaScript", "-e", query], text=True
    ))
    limits = subprocess.check_output(["/usr/bin/pmset", "-g", "therm"], text=True)
    snapshot = verify_mac_power(status, low_power, thermal, limits)
    if _sleep_assertion is None:
        _sleep_assertion = subprocess.Popen(["/usr/bin/caffeinate", "-i", "-w", str(os.getpid())])
        atexit.register(_sleep_assertion.terminate)
    if _sleep_assertion.poll() is not None:
        raise RuntimeError("benchmark idle-sleep assertion exited")
    return snapshot


if __name__ == "__main__":
    try:
        print(json.dumps(check_power()))
    except RuntimeError as error:
        sys.exit(str(error))
