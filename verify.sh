#!/usr/bin/env bash
# Print the current state of everything this project manages.
# Exits non-zero when a required piece is missing.
set -uo pipefail

rc=0

echo "== identity"
BOARD=$(cat /sys/class/dmi/id/board_name 2>/dev/null)
printf 'model   : %s %s\n' "$(cat /sys/class/dmi/id/sys_vendor 2>/dev/null)" "$(cat /sys/class/dmi/id/product_name 2>/dev/null)"
printf 'board   : %s\n' "$BOARD"
printf 'kernel  : %s\n' "$(uname -r)"
case "$BOARD" in
NT960QGK*) ;;
*)
	echo "unexpected board '$BOARD', expected NT960QGK*" >&2
	rc=1
	;;
esac

echo "== power"
printf 'profile : %s\n' "$(cat /sys/firmware/acpi/platform_profile 2>/dev/null)"
command -v powerprofilesctl >/dev/null && printf 'ppd     : %s\n' "$(powerprofilesctl get 2>/dev/null)"
for rail in intel-rapl:0 intel-rapl-mmio:0; do
	value=$(cat "/sys/class/powercap/$rail/constraint_0_power_limit_uw" 2>/dev/null) || value=""
	if [ "$rail" = intel-rapl:0 ]; then
		label=msr
	else
		label=mmio
	fi
	if [ -n "$value" ]; then
		printf 'PL1 %-4s: %s W\n' "$label" "$((value / 1000000))"
	else
		echo "PL1 $label: unreadable (/sys/class/powercap/$rail)" >&2
		rc=1
	fi
done
svc_active=$(systemctl is-active samsung-thermal-guard 2>/dev/null)
svc_enabled=$(systemctl is-enabled samsung-thermal-guard 2>/dev/null)
printf 'service : %s (%s)\n' "$svc_active" "$svc_enabled"
if [ "$svc_active" != active ]; then
	echo "samsung-thermal-guard is not active" >&2
	rc=1
fi
if [ "$svc_enabled" != enabled ]; then
	echo "samsung-thermal-guard is not enabled (it will not start after reboot)" >&2
	rc=1
fi
if ! command -v samsung-mode >/dev/null; then
	echo "samsung-mode is not installed (run sudo ./install.sh)" >&2
	rc=1
fi

echo "== thermal"
for z in /sys/class/thermal/thermal_zone*/; do
	t=$(cat "$z/type" 2>/dev/null)
	case "$t" in SNS1 | SNS2 | SNS3 | TCPU | x86_pkg_temp) printf '%-12s %s C\n' "$t" "$(( $(cat "$z/temp" 2>/dev/null || echo 0) / 1000 ))" ;; esac
done
for h in /sys/class/hwmon/hwmon*; do
	[ "$(cat "$h/name" 2>/dev/null)" = acpi_fan ] && printf 'fan          %s RPM\n' "$(cat "$h/fan1_input" 2>/dev/null)"
done

echo "== audio"
lsmod | grep -q max98390 && echo "max98390 DKMS: loaded" || echo "max98390 DKMS: not loaded"
sink=$(pactl get-default-sink 2>/dev/null)
printf 'default sink: %s\n' "$sink"
if [ "$sink" = easyeffects_sink ]; then
	echo "default sink is easyeffects_sink: the desktop volume keys cannot control the virtual sink" >&2
	echo "select the hardware output instead (GNOME Settings -> Sound, or run scripts/install-user.sh)" >&2
	rc=1
fi
if ! pactl list short sinks 2>/dev/null | awk '{print $2}' | grep -qx easyeffects_sink; then
	echo "warning: easyeffects_sink is missing (is EasyEffects running? audio works without it)" >&2
fi

echo "== display"
DEV=$(LC_ALL=C colormgr get-devices 2>/dev/null | sed -n 's/^Object Path:[[:space:]]*\(\/org\/freedesktop\/ColorManager\/devices\/xrandr_Samsung[^[:space:]]*\)/\1/p' | head -1)
if [ -n "$DEV" ]; then
	default_profile=$(LC_ALL=C colormgr device-get-default-profile "$DEV" 2>/dev/null | sed -n 's/^Title:[[:space:]]*//p' | head -1)
	if [ -n "$default_profile" ]; then
		printf 'icc default : %s\n' "$default_profile"
	else
		echo "icc default : (none)" >&2
		rc=1
	fi
else
	echo "Samsung panel not found in colord" >&2
	rc=1
fi

exit "$rc"
