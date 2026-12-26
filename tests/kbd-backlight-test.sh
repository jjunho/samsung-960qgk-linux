#!/usr/bin/env bash
# Exercise the keyboard backlight automation against a fake sysfs tree.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
DAEMON="$ROOT/scripts/samsung-kbd-backlight"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

assert_eq() {
	if [ "$1" != "$2" ]; then
		echo "FAIL: $3: expected '$2', got '$1'" >&2
		exit 1
	fi
}

LED="$tmp/class/leds/samsung-galaxybook::kbd_backlight"
mkdir -p "$LED"
printf '3\n' >"$LED/max_brightness"
printf '2\n' >"$LED/brightness"

export SYSFS_ROOT=$tmp
export KBD_CONFIG="$tmp/kbd.conf"
export KBD_STATE_FILE="$tmp/state.json"
export XDG_RUNTIME_DIR=$tmp

# Defaults: idle off after 60 s, ALS disabled.
printf 'idle_timeout_s = 60\n' >"$KBD_CONFIG"

KBD_IDLE_MS=1000 "$DAEMON" --once
assert_eq "$(cat "$LED/brightness")" 2 "backlight stays on while active"

KBD_IDLE_MS=61000 "$DAEMON" --once
assert_eq "$(cat "$LED/brightness")" 0 "idle timeout turns the backlight off"

KBD_IDLE_MS=1000 "$DAEMON" --once
assert_eq "$(cat "$LED/brightness")" 2 "activity restores the last level"

# A manual off (user/Fn key) must not be undone by the daemon.
printf '0\n' >"$LED/brightness"
KBD_IDLE_MS=1000 "$DAEMON" --once
assert_eq "$(cat "$LED/brightness")" 0 "manual off is respected"
printf '2\n' >"$LED/brightness"
KBD_IDLE_MS=1000 "$DAEMON" --once

# ALS: off above als_bright_lux, restored below als_dim_lux (hysteresis).
printf 'idle_timeout_s = 0\nals = 1\nals_bright_lux = 200\nals_dim_lux = 140\n' >"$KBD_CONFIG"
KBD_IDLE_MS=0 KBD_LUX=300 "$DAEMON" --once
assert_eq "$(cat "$LED/brightness")" 0 "bright room turns the backlight off"
KBD_IDLE_MS=0 KBD_LUX=170 "$DAEMON" --once
assert_eq "$(cat "$LED/brightness")" 0 "hysteresis keeps it off at 170 lux"
KBD_IDLE_MS=0 KBD_LUX=100 "$DAEMON" --once
assert_eq "$(cat "$LED/brightness")" 2 "dark room restores the backlight"

# Disabling ALS leaves the backlight alone.
printf 'idle_timeout_s = 0\nals = 0\n' >"$KBD_CONFIG"
KBD_IDLE_MS=0 KBD_LUX=1000 "$DAEMON" --once
assert_eq "$(cat "$LED/brightness")" 2 "ALS off ignores bright light"

# --dry-run never touches the file.
KBD_IDLE_MS=61000 "$DAEMON" --once --dry-run
assert_eq "$(cat "$LED/brightness")" 2 "dry run does not write"

# Write failures back off instead of hammering pkexec every second.
KBD_IDLE_MS=61000 python3 - "$DAEMON" <<'PY'
import runpy, sys

mod = runpy.run_path(sys.argv[1])
calls = []
mod["step"].__globals__["write_brightness"] = lambda v: (calls.append(v), False)[1]
state = {"seen": 2, "last_nonzero": 2, "auto_off": False, "als_off": False}
config = dict(mod["DEFAULTS"], idle_timeout_s=60)
retry = {}

assert mod["step"](state, config, retry=retry, now=10.0) is None
assert len(calls) == 1
assert mod["step"](state, config, retry=retry, now=11.0) is None
assert len(calls) == 1, "expected backoff to suppress immediate retry"
assert mod["step"](state, config, retry=retry, now=26.0) is None
assert len(calls) == 2, "expected retry after backoff expires"

# Event-driven path: when brightness and idle_ms are supplied, step() must
# never touch sysfs LED/brightness (which triggers broadcast SMIs on 960QGK).
reads = []
orig_read_number = mod["read_number"]
def spy_read_number(rel, cast=int):
    reads.append(rel)
    return orig_read_number(rel, cast)

mod["step"].__globals__["read_number"] = spy_read_number
written = []
mod["step"].__globals__["write_brightness"] = lambda v: (written.append(v), True)[1]
state = {"seen": 0, "last_nonzero": 0, "auto_off": False, "als_off": False}
config = dict(mod["DEFAULTS"], idle_timeout_s=60, als=0)
# Idle while manually off -> no brightness read, no write
assert mod["step"](state, config, brightness=0, idle_ms=65000, max_brightness=3) is None
# Hardware Fn+F9 turns backlight to 2 -> updates state with 0 brightness reads
assert mod["step"](state, config, brightness=2, idle_ms=0, max_brightness=3) is None
assert state["last_nonzero"] == 2 and not state["auto_off"]
# Idle watch fires -> writes 0, still 0 brightness reads
assert mod["step"](state, config, brightness=2, idle_ms=60000, max_brightness=3) is not None
assert written == [0] and state["auto_off"]
# User active watch fires -> restores 2, still 0 brightness reads
assert mod["step"](state, config, brightness=0, idle_ms=0, max_brightness=3) is not None
assert written == [0, 2] and not state["auto_off"]
assert not any(r.endswith("/brightness") for r in reads), f"unexpected SMI-inducing reads: {reads}"
PY

echo "kbd-backlight tests passed"
