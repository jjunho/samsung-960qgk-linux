#!/usr/bin/env bash
# Print the current state of everything this project manages.
set -uo pipefail

echo "== identity"
printf 'model   : %s %s\n' "$(cat /sys/class/dmi/id/sys_vendor 2>/dev/null)" "$(cat /sys/class/dmi/id/product_name 2>/dev/null)"
printf 'board   : %s\n' "$(cat /sys/class/dmi/id/board_name 2>/dev/null)"
printf 'kernel  : %s\n' "$(uname -r)"

echo "== power"
printf 'profile : %s\n' "$(cat /sys/firmware/acpi/platform_profile 2>/dev/null)"
command -v powerprofilesctl >/dev/null && printf 'ppd     : %s\n' "$(powerprofilesctl get 2>/dev/null)"
printf 'PL1 msr : %s W\n' "$(( $(cat /sys/class/powercap/intel-rapl:0/constraint_0_power_limit_uw 2>/dev/null || echo 0) / 1000000 ))"
printf 'PL1 mmio: %s W\n' "$(( $(cat /sys/class/powercap/intel-rapl-mmio:0/constraint_0_power_limit_uw 2>/dev/null || echo 0) / 1000000 ))"
printf 'service : %s (%s)\n' "$(systemctl is-active samsung-thermal-guard 2>/dev/null)" "$(systemctl is-enabled samsung-thermal-guard 2>/dev/null)"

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
command -v pactl >/dev/null && printf 'default sink: %s\n' "$(pactl get-default-sink 2>/dev/null)"

echo "== display"
DEV=$(colormgr get-devices 2>/dev/null | sed -n 's/^Caminho do Objeto:\(\/org\/freedesktop\/ColorManager\/devices\/xrandr_Samsung[^ ]*\)/\1/p' | head -1)
if [ -n "$DEV" ]; then
	colormgr device-get-default-profile "$DEV" 2>/dev/null | sed -n 's/^Título: */icc default : /p'
fi
