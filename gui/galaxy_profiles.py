"""Power-source presets (2x3: battery/AC x economy/balanced/performance).

Used by both the Galaxy Book settings window and the user service
samsung-power-profiles.service. Automatically migrates legacy v1 configs
(single battery/ac dicts) into the v2 six-preset schema in memory.
"""

from contextlib import contextmanager
from copy import deepcopy
import fcntl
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
PPD = {
    "low-power": "power-saver",
    "quiet": "power-saver",
    "balanced": "balanced",
    "performance": "performance",
}

SOURCES = ("battery", "ac")
TIERS = ("economy", "balanced", "performance")

# Calibrated for the Core Ultra 7 155H (base 1.4/0.9/0.7 GHz, max 4.5/3.8/2.5 GHz)
# and the NT960QGK DTT ceilings (low-power 15 W, quiet 25 W, balanced 28 W,
# performance 34 W). Keeping Turbo on with a percentage cap preserves race-to-idle
# while staying on the efficient part of the V/f curve.
DEFAULT_PRESETS = {
    "battery": {
        "economy": {"mode": "low-power", "turbo": True, "min": 8, "max": 55},
        "balanced": {"mode": "low-power", "turbo": True, "min": 8, "max": 70},
        "performance": {"mode": "balanced", "turbo": True, "min": 8, "max": 85},
    },
    "ac": {
        "economy": {"mode": "quiet", "turbo": True, "min": 8, "max": 75},
        "balanced": {"mode": "balanced", "turbo": True, "min": 8, "max": 100},
        "performance": {"mode": "performance", "turbo": True, "min": 10, "max": 100},
    },
}

DEFAULTS = {
    "version": 2,
    "enabled": False,
    "auto": {"battery": "balanced", "ac": "balanced"},
    "presets": DEFAULT_PRESETS,
}


def default_config():
    return deepcopy(DEFAULTS)


def _validate_preset(preset, label):
    if (
        not isinstance(preset, dict)
        or not isinstance(preset.get("mode"), str)
        or preset["mode"] not in PPD
        or type(preset.get("turbo")) is not bool
        or type(preset.get("min")) is not int
        or type(preset.get("max")) is not int
        or not 0 <= preset["min"] <= preset["max"] <= 100
    ):
        raise ValueError(f"Invalid {label} profile")
    return {
        "mode": preset["mode"],
        "turbo": preset["turbo"],
        "min": preset["min"],
        "max": preset["max"],
    }


def load_config():
    try:
        raw = json.loads(CONFIG.read_text(encoding="utf-8"))
    except FileNotFoundError:
        return default_config()
    if not isinstance(raw, dict) or type(raw.get("enabled")) is not bool:
        raise ValueError("Invalid automation setting")

    # Migrate legacy v1 config: {"enabled": bool, "battery": {...}, "ac": {...}}
    if "presets" not in raw:
        presets = deepcopy(DEFAULT_PRESETS)
        for source in SOURCES:
            presets[source]["balanced"] = _validate_preset(raw.get(source), source)
        return {
            "version": 2,
            "enabled": raw["enabled"],
            "auto": {"battery": "balanced", "ac": "balanced"},
            "presets": presets,
        }

    raw_auto = raw.get("auto")
    raw_presets = raw.get("presets")
    if not isinstance(raw_auto, dict) or not isinstance(raw_presets, dict):
        raise ValueError("Invalid v2 profile configuration")

    auto = {}
    presets = {}
    for source in SOURCES:
        tier = raw_auto.get(source)
        if tier not in TIERS:
            raise ValueError(f"Invalid auto tier for {source}")
        auto[source] = tier
        group = raw_presets.get(source)
        if not isinstance(group, dict):
            raise ValueError(f"Invalid {source} presets")
        presets[source] = {
            name: _validate_preset(group.get(name), f"{source}.{name}")
            for name in TIERS
        }
    return {
        "version": 2,
        "enabled": raw["enabled"],
        "auto": auto,
        "presets": presets,
    }


def preset_for(config, source, tier):
    return config["presets"][source][tier]


def active_preset(config, source):
    return config["presets"][source][config["auto"][source]]


def matching_tier(config, source, mode, cpu):
    if source not in SOURCES or mode is None or cpu is None:
        return None
    target_cpu = tuple(str(v) for v in cpu)
    for tier in TIERS:
        p = config["presets"][source][tier]
        preset_cpu = (str(int(not p["turbo"])), str(p["min"]), str(p["max"]))
        if p["mode"] == mode and preset_cpu == target_cpu:
            return tier
    return None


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
    proc = subprocess.run(
        args, capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=10
    )
    if proc.returncode != 0:
        detail = (proc.stderr or proc.stdout).strip()
        raise OSError(detail or f"{args[0]} failed (exit {proc.returncode})")


@contextmanager
def _profile_lock():
    lock_path = STATUS.parent / "apply.lock"
    lock_path.parent.mkdir(parents=True, exist_ok=True)
    with open(lock_path, "a+", encoding="ascii") as fh:
        fcntl.flock(fh.fileno(), fcntl.LOCK_EX)
        try:
            yield
        finally:
            fcntl.flock(fh.fileno(), fcntl.LOCK_UN)


def change_mode(mode):
    if mode not in PPD:
        raise ValueError(f"Unknown platform profile: {mode}")
    mode_file = SYSFS / "firmware/acpi/platform_profile"
    run("powerprofilesctl", "set", PPD[mode])
    # power-profiles-daemon exposes only 3 profiles (both "quiet" and
    # "low-power" share "power-saver"), so switching between them via
    # powerprofilesctl can leave sysfs on the other profile. Align PPD/EPP
    # first, then write the exact EC profile directly whenever sysfs differs.
    if mode_file.read_text().strip() != mode:
        run("pkexec", "--disable-internal-agent", HELPER, "profile", mode)
    if mode_file.read_text().strip() != mode:
        raise OSError("Profile readback mismatch")


def set_mode(mode):
    with _profile_lock():
        change_mode(mode)


def change_cpu(target):
    current = cpu_state()
    if current != target:
        run("pkexec", "--disable-internal-agent", HELPER, "cpu", *current, *target)


def apply_profile(profile):
    with _profile_lock():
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
            STATUS.parent.mkdir(parents=True, exist_ok=True)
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
        preset = active_preset(config, source)
        event = (source, preset)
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
            apply_profile(preset)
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
