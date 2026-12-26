#!/usr/bin/env bash
# Exercise the GUI's privileged sysfs writer against a fake sysfs tree.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
SET="$ROOT/gui/samsung-960qgk-set"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

assert_eq() {
	if [ "$1" != "$2" ]; then
		echo "FAIL: $3: expected '$2', got '$1'" >&2
		exit 1
	fi
}

assert_fails() {
	if "$@" 2>/dev/null; then
		echo "FAIL: expected failure: $*" >&2
		exit 1
	fi
}

BATT="$tmp/class/power_supply/BAT1"
LED="$tmp/class/leds/samsung-galaxybook::kbd_backlight"
ATTR="$tmp/class/firmware-attributes/samsung-galaxybook/attributes"
mkdir -p "$tmp/firmware/acpi" "$BATT" "$LED" \
	"$ATTR/block_recording" "$ATTR/usb_charging"
printf '100\n' >"$BATT/charge_control_end_threshold"
printf 'performance\n' >"$tmp/firmware/acpi/platform_profile"
printf '0\n' >"$LED/brightness"
printf '3\n' >"$LED/max_brightness"
printf '0\n' >"$ATTR/block_recording/current_value"
printf '0\n' >"$ATTR/usb_charging/current_value"

export SYSFS_ROOT=$tmp

"$SET" battery-limit 80
assert_eq "$(cat "$BATT/charge_control_end_threshold")" 80 "battery limit written"
"$SET" profile quiet
assert_eq "$(cat "$tmp/firmware/acpi/platform_profile")" quiet "profile written"
"$SET" keyboard-backlight 2
assert_eq "$(cat "$LED/brightness")" 2 "keyboard backlight written"
"$SET" firmware-attribute usb_charging 1
assert_eq "$(cat "$ATTR/usb_charging/current_value")" 1 "firmware attribute written"

# Rejects unknown keys, attributes and out-of-range values without writing.
assert_fails "$SET" battery-limit 101
assert_fails "$SET" battery-limit 49
assert_fails "$SET" battery-limit 80x
assert_fails "$SET" profile turbo
assert_fails "$SET" keyboard-backlight 4
assert_fails "$SET" firmware-attribute power_on_lid_open 2
assert_fails "$SET" firmware-attribute unknown 1
assert_fails "$SET" reboot
assert_eq "$(cat "$BATT/charge_control_end_threshold")" 80 "battery limit unchanged"
assert_eq "$(cat "$LED/brightness")" 2 "keyboard backlight unchanged"

PSTATE="$tmp/devices/system/cpu/intel_pstate"
mkdir -p "$PSTATE"
printf '0\n' >"$PSTATE/no_turbo"
printf '8\n' >"$PSTATE/min_perf_pct"
printf '100\n' >"$PSTATE/max_perf_pct"
cpu_state() {
	echo "$(<"$PSTATE/no_turbo") $(<"$PSTATE/min_perf_pct") $(<"$PSTATE/max_perf_pct")"
}
"$SET" cpu 0 8 100 1 12 60
assert_eq "$(cpu_state)" "1 12 60" "disable turbo and set both limits"
assert_fails "$SET" cpu 0 8 100 0 10 90
assert_fails "$SET" cpu 1 12 60 2 10 90
assert_fails "$SET" cpu 1 12 60 0 90 10
assert_fails "$SET" cpu 1 12 60 0 -1 90
assert_fails "$SET" cpu 1 12 60 0 10 101
assert_fails "$SET" cpu 1 12 60 0 1a 50
assert_fails "$SET" cpu 1 12 60 0 50
assert_eq "$(cpu_state)" "1 12 60" "invalid or stale changes do not write"
"$SET" cpu 1 12 60 0 8 100
assert_eq "$(cpu_state)" "0 8 100" "restore turbo and both limits"
rm "$PSTATE/max_perf_pct"
assert_fails "$SET" cpu 0 8 100 1 15 80
assert_eq "$(<"$PSTATE/no_turbo")" 0 "missing controls prevent partial changes"
test ! -e "$PSTATE/max_perf_pct"

# Exercise samsung-mode against a stub powerprofilesctl that models real PPD
# behavior (quiet and low-power both map to power-saver, so power-saver is a
# no-op while quiet is active).
STUB="$tmp/bin"
mkdir -p "$STUB"
cat >"$STUB/powerprofilesctl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
prof="$SYSFS_ROOT/firmware/acpi/platform_profile"
cur=$(cat "$prof")
case "$cur" in
  low-power|quiet) cur_ppd=power-saver ;;
  *) cur_ppd=$cur ;;
esac
if [ "$1" = get ]; then
  echo "$cur_ppd"
elif [ "$1" = set ]; then
  [ "$cur_ppd" = "$2" ] && exit 0
  case "$2" in
    power-saver) echo low-power >"$prof" ;;
    balanced|performance) echo "$2" >"$prof" ;;
    *) exit 1 ;;
  esac
fi
EOF
chmod +x "$STUB/powerprofilesctl"
MODE="$ROOT/scripts/samsung-mode"
PATH="$STUB:$PATH" "$MODE" quiet
assert_eq "$(cat "$tmp/firmware/acpi/platform_profile")" quiet "samsung-mode quiet"
PATH="$STUB:$PATH" "$MODE" low-power
assert_eq "$(cat "$tmp/firmware/acpi/platform_profile")" low-power "samsung-mode quiet -> low-power"
PATH="$STUB:$PATH" "$MODE" balanced
assert_eq "$(cat "$tmp/firmware/acpi/platform_profile")" balanced "samsung-mode balanced"
PATH="$STUB:$PATH" "$MODE" performance
assert_eq "$(cat "$tmp/firmware/acpi/platform_profile")" performance "samsung-mode performance"

echo "gui-set tests passed"
