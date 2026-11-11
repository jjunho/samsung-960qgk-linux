#!/usr/bin/env bash
# Userspace DPTF substitute for the Samsung Galaxy Book4 Pro 360 (NT960QGK).
#
# The EC sets PL1 to 200 W in the performance profile and the Linux kernel
# applies no skin-temperature policy (int3400_thermal has no DPTF policies on
# this model). This daemon:
#   1. clamps PL1 on both RAPL interfaces (MSR and MMIO, PCU enforces the
#      lower) to the ceiling from the Samsung/Intel DTT DataVault of this
#      machine: low-power 15 W, quiet 25 W, balanced 28 W, performance 34 W;
#   2. lowers that ceiling while the chassis sensors (SNS1-SNS3) or the CPU
#      package approach their comfort/trip limits;
#   3. restores the ceiling after the sensors stay cool for a while.
#
# PL2 is a 2.44 ms burst window and is left to the EC.
set -uo pipefail

# SYSFS_ROOT, DRY_RUN, INTERVAL and MAX_TICKS exist so the controller can be
# exercised against a fake sysfs tree (tests/thermal-guard-test.sh).
SYSFS=${SYSFS_ROOT:-/sys}
DRY_RUN=${DRY_RUN:-0}
INTERVAL=${INTERVAL:-2}
MAX_TICKS=${MAX_TICKS:-0}

RAIL="$SYSFS/class/powercap/intel-rapl:0"
PL1="$RAIL/constraint_0_power_limit_uw"
MMIO_PL1="$SYSFS/class/powercap/intel-rapl-mmio:0/constraint_0_power_limit_uw"
PROFILE="$SYSFS/firmware/acpi/platform_profile"

# What the governor last wrote, so a restart does not mistake its own cut for
# an EC protection limit (or vice versa). Tests keep it inside the fake tree.
if [ -z "${STATE_FILE:-}" ]; then
	if [ "$SYSFS" = /sys ]; then
		STATE_FILE=/run/samsung-thermal-guard/state
	else
		STATE_FILE="$SYSFS/state"
	fi
fi
mkdir -p "$(dirname "$STATE_FILE")" 2>/dev/null || true

# PL1 ceilings from the Samsung/Intel DTT DataVault of this machine
# (INTC1042:00, /shared/tables/dptf): High_Perf 34 W, Default 28 W,
# Quiet 25 W, Silent 15 W. The firmware's constraint_0_max_power_uw (28 W)
# understates what DTT itself programs, so it is not used as a cap.
CEIL_PERFORMANCE=34000000
CEIL_BALANCED=28000000
CEIL_QUIET=25000000
CEIL_LOW_POWER=15000000

CUT_HARD=49000
CUT_MID=47000
CUT_SOFT=45000
RESTORE=44000
CPU_CUT=96000
RESTORE_TICKS=2

PL1_MIN=10000000

log() { printf '%s\n' "$*" >&2; }

# Sysfs and /proc counters are trusted only when they are plain digits.
is_uint() {
	case "$1" in
	'' | *[!0-9]*) return 1 ;;
	esac
	return 0
}

profile_ceiling() {
	case "$1" in
	low-power) printf '%s\n' "$CEIL_LOW_POWER" ;;
	quiet) printf '%s\n' "$CEIL_QUIET" ;;
	performance) printf '%s\n' "$CEIL_PERFORMANCE" ;;
	*) printf '%s\n' "$CEIL_BALANCED" ;;
	esac
}

skin_max() {
	local z t max=0
	for z in "$SYSFS"/class/thermal/thermal_zone*/; do
		case "$(cat "$z/type" 2>/dev/null)" in
		SNS1 | SNS2 | SNS3) ;;
		*) continue ;;
		esac
		t=$(cat "$z/temp" 2>/dev/null) || continue
		is_uint "$t" || continue
		[ "$t" -gt "$max" ] && max=$t
	done
	printf '%s\n' "$max"
}

cpu_temp() {
	local z t
	for z in "$SYSFS"/class/thermal/thermal_zone*/; do
		[ "$(cat "$z/type" 2>/dev/null)" = TCPU ] || continue
		t=$(cat "$z/temp" 2>/dev/null) || continue
		is_uint "$t" || continue
		printf '%s\n' "$t"
		return 0
	done
	echo 0
}

fan_rpm() {
	local h
	for h in "$SYSFS"/class/hwmon/hwmon*; do
		[ "$(cat "$h/name" 2>/dev/null)" = acpi_fan ] || continue
		cat "$h/fan1_input" 2>/dev/null && return
	done
	echo "-"
}

# Write one RAPL rail, tracked independently from the other one.
#   - cur > cap: lower it. Always safe and required for a cut;
#   - cur == cap: already at the target;
#   - cur < cap and cur < last: the EC lowered this rail below what the
#     governor last wrote. Leave it alone; raising it would override the
#     EC's own protection. The other rail is still handled on its own;
#   - otherwise: raise it to cap.
# Sets rail_last for the next tick and state_dirty when a write happened.
apply_rail() {
	local path=$1 cur=$2 last=$3
	rail_last=$last
	if ! is_uint "$cur" || [ "$cur" -eq "$cap" ]; then
		return 0
	fi
	if [ "$cur" -lt "$cap" ] && [ "$cur" -lt "$last" ]; then
		return 0
	fi
	rail_last=$cap
	state_dirty=1
	if [ "$DRY_RUN" != 0 ]; then
		log "$(date '+%F %T') dry-run: would set $cap on $path"
	elif ! printf '%s\n' "$cap" >"$path" 2>/dev/null; then
		log "$(date '+%F %T') warning: could not write $cap to $path"
	fi
}

cap=0
cool_ticks=0
last_profile=""
last_logged=""
last_written_msr=0
last_written_mmio=0
_saved_msr="" _saved_mmio=""
if [ -r "$STATE_FILE" ]; then
	read -r _saved_msr _saved_mmio <"$STATE_FILE" || true
	is_uint "$_saved_msr" && last_written_msr=$_saved_msr
	is_uint "$_saved_mmio" && last_written_mmio=$_saved_mmio
fi
state_dirty=0
prev_skin=""
prev_busy=""
prev_idle=""
busy_pct=100
ticks=0

trap 'exit 0' TERM INT
while :; do
	ticks=$((ticks + 1))
	profile=$(cat "$PROFILE" 2>/dev/null || echo balanced)
	base=$(profile_ceiling "$profile")
	# A profile change rewrites the EC limits: start again from its ceiling.
	if [ "$profile" != "$last_profile" ] || [ "$cap" -eq 0 ]; then
		cap=$base
		cool_ticks=0
		last_profile=$profile
	fi
	[ "$cap" -gt "$base" ] && cap=$base

	# CPU busy percentage over the last tick (idle recovery needs it).
	_busy="" _idle=""
	if read -r _busy _idle < <(awk '/^cpu /{print $2+$3+$4+$6+$7+$8, $5}' /proc/stat 2>/dev/null) &&
		is_uint "$_busy" && is_uint "$_idle"; then
		if [ -n "$prev_busy" ]; then
			_db=$((_busy - prev_busy))
			_di=$((_idle - prev_idle))
			# Counters do not normally go backwards; ignore a reset.
			[ "$_db" -lt 0 ] && _db=0
			[ "$_di" -lt 0 ] && _di=0
			_tot=$((_db + _di))
			[ "$_tot" -gt 0 ] && busy_pct=$((_db * 100 / _tot))
		fi
		prev_busy=$_busy
		prev_idle=$_idle
	fi

	skin=$(skin_max)
	[ -n "$prev_skin" ] || prev_skin=$skin
	cpu=$(cpu_temp)
	fan=$(fan_rpm)
	cur=$(cat "$PL1" 2>/dev/null) || cur=-1
	cur_mmio=$(cat "$MMIO_PL1" 2>/dev/null) || cur_mmio=-1

	# The EC may rewrite the limit on a profile or power-source change.
	# The corrected ceiling is applied after the controller step below.

	if [ "$skin" -ge "$CUT_HARD" ] || [ "$cpu" -ge "$CPU_CUT" ]; then
		cap=$((cap - 6000000))
		cool_ticks=0
	elif [ "$skin" -ge "$CUT_MID" ]; then
		cap=$((cap - 3000000))
		cool_ticks=0
	elif [ "$skin" -ge "$CUT_SOFT" ] && { [ "$busy_pct" -ge 20 ] || [ "$skin" -gt "$prev_skin" ]; }; then
		cap=$((cap - 1000000))
		cool_ticks=0
	elif [ "$skin" -le "$RESTORE" ] ||
		{ [ "$busy_pct" -lt 20 ] && [ "$skin" -le 46000 ] && [ "$skin" -le "$prev_skin" ]; }; then
		cool_ticks=$((cool_ticks + 1))
		if [ "$cool_ticks" -ge "$RESTORE_TICKS" ] && [ "$cap" -lt "$base" ]; then
			cap=$((cap + 2000000))
			cool_ticks=0
		fi
	else
		cool_ticks=0
	fi
	prev_skin=$skin

	[ "$cap" -lt "$PL1_MIN" ] && cap=$PL1_MIN
	[ "$cap" -gt "$base" ] && cap=$base

	state_dirty=0
	apply_rail "$PL1" "$cur" "$last_written_msr"
	last_written_msr=$rail_last
	apply_rail "$MMIO_PL1" "$cur_mmio" "$last_written_mmio"
	last_written_mmio=$rail_last
	if [ "$state_dirty" -eq 1 ] && [ "$DRY_RUN" = 0 ]; then
		printf '%s %s\n' "$last_written_msr" "$last_written_mmio" >"$STATE_FILE" 2>/dev/null || true
	fi

	# Log only transitions of profile or cap: temperatures fluctuate every tick
	# and would otherwise fill the journal.
	key="$profile $cap"
	if [ "$key" != "$last_logged" ]; then
		log "$(date '+%F %T') profile=$profile base=$base cap=$cap skin=$skin cpu=$cpu rpm=$fan"
		last_logged=$key
	fi

	if [ "$MAX_TICKS" -gt 0 ] && [ "$ticks" -ge "$MAX_TICKS" ]; then
		break
	fi
	sleep "$INTERVAL"
done
