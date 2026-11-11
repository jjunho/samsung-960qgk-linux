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

# Wait until the governor writes the expected value to the MSR rail, then run
# the given command. The governor sleeps INTERVAL between ticks, so this keeps
# the "the EC changed the limit between two ticks" scenarios deterministic.
after_msr() {
	local tree=$1 value=$2
	shift 2
	for _ in $(seq 1 400); do
		[ "$(cat "$(msr "$tree")")" = "$value" ] && break
		sleep 0.01
	done
	"$@"
}

# A hot chassis lowers the performance ceiling by 6 W on both RAPI rails.
tree="$tmp/hot"
new_tree "$tree"
SYSFS_ROOT="$tree" MAX_TICKS=1 INTERVAL=0 "$GUARD" 2>/dev/null
assert_eq "$(cat "$(msr "$tree")")" 28000000 "MSR clamp at 49 C"
assert_eq "$(cat "$(mmio "$tree")")" 28000000 "MMIO clamp at 49 C"

# The package trip point cuts the balanced ceiling by 6 W.
tree="$tmp/cpu"
new_tree "$tree"
printf 'balanced\n' >"$tree/firmware/acpi/platform_profile"
printf '40000\n' >"$tree/class/thermal/thermal_zone0/temp"
printf '97000\n' >"$tree/class/thermal/thermal_zone1/temp"
SYSFS_ROOT="$tree" MAX_TICKS=1 INTERVAL=0 "$GUARD" 2>/dev/null
assert_eq "$(cat "$(msr "$tree")")" 22000000 "CPU trip clamp at 97 C"
assert_eq "$(cat "$(mmio "$tree")")" 22000000 "CPU trip clamp on MMIO"

# The EC-only profile ceiling is used when the profile is not performance.
tree="$tmp/profile"
new_tree "$tree"
printf 'quiet\n' >"$tree/firmware/acpi/platform_profile"
printf '40000\n' >"$tree/class/thermal/thermal_zone0/temp"
printf '50000\n' >"$tree/class/thermal/thermal_zone1/temp"
SYSFS_ROOT="$tree" MAX_TICKS=1 INTERVAL=0 "$GUARD" 2>/dev/null
assert_eq "$(cat "$(msr "$tree")")" 25000000 "quiet ceiling"

# An EC protection limit below our ceiling is not raised by a later cut.
tree="$tmp/ec"
new_tree "$tree"
after_msr "$tree" 28000000 sh -c '
	printf "15000000\n" >"$1"
	printf "15000000\n" >"$2"
' sh "$(msr "$tree")" "$(mmio "$tree")" &
writer=$!
SYSFS_ROOT="$tree" MAX_TICKS=2 INTERVAL=0.5 "$GUARD" 2>/dev/null
wait "$writer"
assert_eq "$(cat "$(msr "$tree")")" 15000000 "EC limit preserved on MSR"
assert_eq "$(cat "$(mmio "$tree")")" 15000000 "EC limit preserved on MMIO"

# A rail lowered by the EC alone is not raised while the other rail is
# lowered to the new cap.
tree="$tmp/mixed"
new_tree "$tree"
after_msr "$tree" 28000000 sh -c 'printf "15000000\n" >"$1"' sh "$(msr "$tree")" &
writer=$!
SYSFS_ROOT="$tree" MAX_TICKS=2 INTERVAL=0.5 "$GUARD" 2>/dev/null
wait "$writer"
assert_eq "$(cat "$(msr "$tree")")" 15000000 "EC limit preserved when MMIO moved"
assert_eq "$(cat "$(mmio "$tree")")" 22000000 "MMIO lowered to the new cap"

# On a cold start (no state file) the governor clamps up to the profile
# ceiling when the EC is below it.
tree="$tmp/cold"
new_tree "$tree"
printf 'balanced\n' >"$tree/firmware/acpi/platform_profile"
printf '20000000\n' >"$(msr "$tree")"
printf '28000000\n' >"$(mmio "$tree")"
printf '36000\n' >"$tree/class/thermal/thermal_zone0/temp"
printf '40000\n' >"$tree/class/thermal/thermal_zone1/temp"
SYSFS_ROOT="$tree" MAX_TICKS=1 INTERVAL=0 "$GUARD" 2>/dev/null
assert_eq "$(cat "$(msr "$tree")")" 28000000 "cold start clamps up to the balanced ceiling"

# A restart remembers what the governor wrote: the rail the EC lowered after
# that write is not raised back by the new process.
tree="$tmp/restart"
new_tree "$tree"
SYSFS_ROOT="$tree" MAX_TICKS=1 INTERVAL=0 "$GUARD" 2>/dev/null
assert_eq "$(cat "$(msr "$tree")")" 28000000 "first run clamps on the hot tree"
printf '15000000\n' >"$(msr "$tree")"
printf '43000\n' >"$tree/class/thermal/thermal_zone0/temp"
SYSFS_ROOT="$tree" MAX_TICKS=1 INTERVAL=0 "$GUARD" 2>/dev/null
assert_eq "$(cat "$(msr "$tree")")" 15000000 "restart does not raise the EC-lowered rail"
assert_eq "$(cat "$(mmio "$tree")")" 34000000 "restart restores the other rail to the ceiling"

# Two cool ticks restore 2 W at a time.
tree="$tmp/restore"
new_tree "$tree"
after_msr "$tree" 28000000 sh -c 'printf "43000\n" >"$1"' sh "$tree/class/thermal/thermal_zone0/temp" &
writer=$!
SYSFS_ROOT="$tree" MAX_TICKS=4 INTERVAL=0.4 "$GUARD" 2>/dev/null
wait "$writer"
assert_eq "$(cat "$(msr "$tree")")" 30000000 "restore adds 2 W after two cool ticks"

# A stable ceiling produces a single log line, not one per tick.
tree="$tmp/quiet"
new_tree "$tree"
printf 'balanced\n' >"$tree/firmware/acpi/platform_profile"
printf '40000\n' >"$tree/class/thermal/thermal_zone0/temp"
printf '50000\n' >"$tree/class/thermal/thermal_zone1/temp"
SYSFS_ROOT="$tree" MAX_TICKS=2 INTERVAL=0.1 "$GUARD" 2>"$tmp/log" >/dev/null
assert_eq "$(awk 'END { print NR }' "$tmp/log")" 1 "log only on ceiling transition"

echo "thermal-guard: all checks passed"
