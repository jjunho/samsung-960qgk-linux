"""Power-source presets for the Galaxy Book settings window and user service."""

import json
import os
from pathlib import Path
import subprocess
import sys
import time

SYSFS = Path(os.environ.get("SYSFS_ROOT", "/sys"))
CONFIG = Path.home() / ".config/samsung-960qgk/power-profiles.json"
STATUS = Path(os.environ.get("XDG_RUNTIME_DIR", "/run/user/" + str(os.getuid()))) / "samsung-power-profiles/status"
HELPER = "/usr/local/libexec/samsung-960qgk-set"
PPD = {"low-power": "power-saver", "quiet": None, "balanced": "balanced", "performance": "performance"}
# On the Core Ultra 7 155H, disabling Turbo caps P-cores at 1.4 GHz and E-cores
# at 0.9 GHz, hurting responsiveness and race-to-idle. Keeping Turbo on with a
# 70% cap under the 15 W low-power ceiling sits at the V/f efficiency knee.
DEFAULTS = {
    "enabled": False,
    "battery": {"mode": "low-power", "turbo": True, "min": 8, "max": 70},
    "ac": {"mode": "balanced", "turbo": True, "min": 8, "max": 100},
}


def load_config():
    try:
        config = json.loads(CONFIG.read_text(encoding="utf-8"))
    except FileNotFoundError:
        return DEFAULTS
    if not isinstance(config, dict) or type(config.get("enabled")) is not bool:
        raise ValueError("Invalid automation setting")
    for source in ("battery", "ac"):
        p = config.get(source)
        if (not isinstance(p, dict) or not isinstance(p.get("mode"), str)
                or p["mode"] not in PPD or type(p.get("turbo")) is not bool
                or type(p.get("min")) is not int or type(p.get("max")) is not int
                or not 0 <= p["min"] <= p["max"] <= 100):
            raise ValueError(f"Invalid {source} profile")
    return config


def power_source():
    try:
        online = (SYSFS / "class/power_supply/ADP1/online").read_text().strip()
    except OSError:
        return None
    return {"1": "ac", "0": "battery"}.get(online)


def cpu_state():
    base = SYSFS / "devices/system/cpu/intel_pstate"
    return tuple((base / key).read_text().strip()
                 for key in ("no_turbo", "min_perf_pct", "max_perf_pct"))


def run(*args):
    if SYSFS != Path("/sys"):
        raise OSError("Refusing real commands with a test sysfs")
    subprocess.run(args, check=True, stdin=subprocess.DEVNULL, timeout=10)


def change_mode(mode):
    if PPD[mode] is None:
        run("pkexec", "--disable-internal-agent", HELPER, "profile", mode)
    else:
        run("powerprofilesctl", "set", PPD[mode])


def change_cpu(target):
    current = cpu_state()
    if current != target:
        run("pkexec", "--disable-internal-agent", HELPER, "cpu", *current, *target)


def apply_profile(profile):
    mode_file = SYSFS / "firmware/acpi/platform_profile"
    original = mode_file.read_text().strip()
    if original not in PPD:
        raise OSError("Unknown platform profile")
    before = cpu_state()
    target = (str(int(not profile["turbo"])), str(profile["min"]), str(profile["max"]))
    try:
        # The platform driver may adjust the CPU limits when changing mode.
        if original != profile["mode"]:
            change_mode(profile["mode"])
        change_cpu(target)
        if mode_file.read_text().strip() != profile["mode"] or cpu_state() != target:
            raise OSError("Profile readback mismatch")
    except (OSError, subprocess.SubprocessError):
        try:
            if mode_file.read_text().strip() != original:
                change_mode(original)
            change_cpu(before)
        except (OSError, subprocess.SubprocessError) as rollback_exc:
            print(f"rollback: {rollback_exc}", file=sys.stderr, flush=True)
        raise


class Monitor:
    def __init__(self):
        self.pending = self.applied = None
        self.failures = 0
        self.status = None

    def report(self, message):
        if self.status != message:
            STATUS.write_text(message, encoding="ascii")
            self.status = message

    def tick(self):
        try:
            config = load_config()
        except (ValueError, OSError):
            self.pending = self.applied = None
            self.report("invalid")
            return
        source = power_source() if config["enabled"] else None
        if source is None:
            self.pending = self.applied = None
            self.report("unknown" if config["enabled"] else "off")
            return
        event = (source, config[source])
        # Wait for two matching samples; don't override later manual edits.
        if event != self.pending:
            self.pending = event
            self.failures = 0
            self.report("waiting")
            return
        if event == self.applied:
            self.report(source)
            return
        if self.failures >= 3:
            return
        try:
            apply_profile(config[source])
        except (OSError, subprocess.SubprocessError) as exc:
            print(f"{source}: {exc}", file=sys.stderr, flush=True)
            self.failures += 1
            self.report("error")
            return
        self.applied = event
        self.report(source)


if __name__ == "__main__":
    monitor = Monitor()
    while True:
        monitor.tick()
        time.sleep(2)
