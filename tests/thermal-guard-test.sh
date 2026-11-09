#!/usr/bin/env bash
# Exercise the thermal governor against a fake sysfs tree.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
GUARD="$ROOT/scripts/samsung-thermal-guard.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

assert_eq() {
	if [ "$1" != "$2" ]; then
		echo "FAIL: $3: expected '$2', got '$1'" >&2
		exit 1
	fi
}

new_tree() {
	local dir=$1
	mkdir -p "$dir/firmware/acpi" "$dir/class/powercap/intel-rapl:0" \
		"$dir/class/powercap/intel-rapl-mmio:0" \
		"$dir/class/thermal/thermal_zone0" "$dir/class/thermal/thermal_zone1" \
		"$dir/class/hwmon/hwmon0"
	printf 'performance\n' >"$dir/firmware/acpi/platform_profile"
	printf '200000000\n' >"$dir/class/powercap/intel-rapl:0/constraint_0_power_limit_uw"
	printf '200000000\n' >"$dir/class/powercap/intel-rapl-mmio:0/constraint_0_power_limit_uw"
	printf 'SNS1\n' >"$dir/class/thermal/thermal_zone0/type"
	printf '50000\n' >"$dir/class/thermal/thermal_zone0/temp"
	printf 'TCPU\n' >"$dir/class/thermal/thermal_zone1/type"
	printf '60000\n' >"$dir/class/thermal/thermal_zone1/temp"
	printf 'acpi_fan\n' >"$dir/class/hwmon/hwmon0/name"
	printf '3000\n' >"$dir/class/hwmon/hwmon0/fan1_input"
}

msr() { printf '%s\n' "$1/class/powercap/intel-rapl:0/constraint_0_power_limit_uw"; }
mmio() { printf '%s\n' "$1/class/powercap/intel-rapl-mmio:0/constraint_0_power_limit_uw"; }

# A hot chassis lowers the performance ceiling by 6 W on both RAPI rails.
tree="$tmp/hot"
new_tree "$tree"
SYSFS_ROOT="$tree" MAX_TICKS=1 INTERVAL=0 "$GUARD" 2>/dev/null
assert_eq "$(cat "$(msr "$tree")")" 28000000 "MSR clamp at 49 C"
assert_eq "$(cat "$(mmio "$tree")")" 28000000 "MMIO clamp at 49 C"

# An EC protection limit below our ceiling is not raised by a later cut.
tree="$tmp/ec"
new_tree "$tree"
(
	seen=0
	for _ in {1..100}; do
		if [ "$(cat "$(msr "$tree")")" = 28000000 ]; then
			seen=1
			break
		fi
		sleep 0.02
	done
	[ "$seen" -eq 1 ] || {
		echo "FAIL: governor did not write 28 W before the EC step" >&2
		exit 1
	}
	printf '15000000\n' >"$(msr "$tree")"
	printf '15000000\n' >"$(mmio "$tree")"
) &
writer=$!
SYSFS_ROOT="$tree" MAX_TICKS=2 INTERVAL=0.5 "$GUARD" 2>/dev/null
wait "$writer"
assert_eq "$(cat "$(msr "$tree")")" 15000000 "EC limit preserved on MSR"
assert_eq "$(cat "$(mmio "$tree")")" 15000000 "EC limit preserved on MMIO"

# A stable ceiling produces a single log line, not one per tick.
tree="$tmp/quiet"
new_tree "$tree"
printf 'balanced\n' >"$tree/firmware/acpi/platform_profile"
printf '40000\n' >"$tree/class/thermal/thermal_zone0/temp"
printf '50000\n' >"$tree/class/thermal/thermal_zone1/temp"
SYSFS_ROOT="$tree" MAX_TICKS=2 INTERVAL=0.1 "$GUARD" 2>"$tmp/log" >/dev/null
assert_eq "$(awk 'END { print NR }' "$tmp/log")" 1 "log only on ceiling transition"

echo "thermal-guard: all checks passed"
