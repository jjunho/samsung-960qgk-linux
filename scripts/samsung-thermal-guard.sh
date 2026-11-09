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

# PL1 ceilings from the Samsung/Intel DTT DataVault of this machine
# (INTC1042:00, /shared/tables/dptf): High_Perf 34 W, Default 28 W,
# Quiet 25 W, Silent 15 W. The firmware's constraint_0_max_power_uw (28 W)
# understates what DTT itself programs, so it is not used as a cap.
CEIL_PERFORMANCE=34000000
CEIL_BALANCED=28000000
CEIL_QUIET=25000000
CEIL_LOW_POWER=15000000
CEIL_HARD_MAX=34000000

CUT_HARD=49000
CUT_MID=47000
CUT_SOFT=45000
RESTORE=44000
CPU_CUT=96000
RESTORE_TICKS=2

PL1_MIN=10000000

log() { printf '%s\n' "$*" >&2; }

profile_ceiling() {
	local profile base
	profile=$(cat "$PROFILE" 2>/dev/null) || profile=balanced
	case "$profile" in
	low-power) base=$CEIL_LOW_POWER ;;
	quiet) base=$CEIL_QUIET ;;
	performance) base=$CEIL_PERFORMANCE ;;
	*) base=$CEIL_BALANCED ;;
	esac
	[ "$base" -gt "$CEIL_HARD_MAX" ] && base=$CEIL_HARD_MAX
	printf '%s\n' "$base"
}

skin_max() {
	local t max=0
	for z in "$SYSFS"/class/thermal/thermal_zone*/; do
		case "$(cat "$z/type" 2>/dev/null)" in
		SNS1 | SNS2 | SNS3) ;;
		*) continue ;;
		esac
		t=$(cat "$z/temp" 2>/dev/null) || continue
		[ "$t" -gt "$max" ] && max=$t
	done
	printf '%s\n' "$max"
}

cpu_temp() {
	local z t
	for z in "$SYSFS"/class/thermal/thermal_zone*/; do
		[ "$(cat "$z/type" 2>/dev/null)" = TCPU ] || continue
		t=$(cat "$z/temp" 2>/dev/null) || continue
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

cap=0
cool_ticks=0
last_profile=""
last_logged=""
last_written=0
prev_skin=""
prev_busy=""
prev_idle=""
busy_pct=100
ticks=0

trap 'exit 0' TERM INT
while :; do
	ticks=$((ticks + 1))
	profile=$(cat "$PROFILE" 2>/dev/null || echo balanced)
	base=$(profile_ceiling)
	# A profile change rewrites the EC limits: start again from its ceiling.
	if [ "$profile" != "$last_profile" ] || [ "$cap" -eq 0 ]; then
		cap=$base
		cool_ticks=0
		last_profile=$profile
	fi
	[ "$cap" -gt "$base" ] && cap=$base

	# CPU busy percentage over the last tick (idle recovery needs it).
	read -r _busy _idle < <(awk '/^cpu /{print $2+$3+$4+$6+$7+$8, $5}' /proc/stat)
	if [ -n "$prev_busy" ]; then
		_db=$((_busy - prev_busy))
		_di=$((_idle - prev_idle))
		_tot=$((_db + _di))
		[ "$_tot" -gt 0 ] && busy_pct=$((_db * 100 / _tot))
	fi
	prev_busy=$_busy
	prev_idle=$_idle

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

	# Apply a changed ceiling (raise or lower). A limit below the ceiling that
	# the EC set for its own protection is left alone: raises are only written
	# when neither rail sits below our previous value.
	lowered=0
	if [ "$cur" -ge 0 ] && [ "$cur" -lt "$last_written" ]; then
		lowered=1
	fi
	if [ "$cur_mmio" -ge 0 ] && [ "$cur_mmio" -lt "$last_written" ]; then
		lowered=1
	fi
	if [ "$cur" -gt "$cap" ] || [ "$cur_mmio" -gt "$cap" ] ||
		{ [ "$cap" -ne "$last_written" ] && [ "$lowered" -eq 0 ]; }; then
		if [ "$DRY_RUN" != 0 ]; then
			log "$(date '+%F %T') dry-run: would set PL1 to $cap"
		else
			printf '%s\n' "$cap" >"$PL1" 2>/dev/null || true
			printf '%s\n' "$cap" >"$MMIO_PL1" 2>/dev/null || true
		fi
		last_written=$cap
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
