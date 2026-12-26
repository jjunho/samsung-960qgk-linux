#!/usr/bin/env bash
# Print the current state of everything this project manages.
# Exits non-zero when a required piece is missing.
set -uo pipefail

rc=0
SYSFS=${SYSFS_ROOT:-/sys}

echo "== identity"
BOARD=$(cat "$SYSFS/class/dmi/id/board_name" 2>/dev/null)
printf 'model   : %s %s\n' "$(cat "$SYSFS/class/dmi/id/sys_vendor" 2>/dev/null)" "$(cat "$SYSFS/class/dmi/id/product_name" 2>/dev/null)"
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
printf 'profile : %s\n' "$(cat "$SYSFS/firmware/acpi/platform_profile" 2>/dev/null)"
command -v powerprofilesctl >/dev/null && printf 'ppd     : %s\n' "$(powerprofilesctl get 2>/dev/null)"
for rail in intel-rapl:0 intel-rapl-mmio:0; do
	value=$(cat "$SYSFS/class/powercap/$rail/constraint_0_power_limit_uw" 2>/dev/null) || value=""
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
for legacy in thermal-profile.service thermal-cap.service; do
	if [ -e "/etc/systemd/system/$legacy" ] ||
		systemctl is-active --quiet "$legacy" 2>/dev/null ||
		systemctl is-enabled --quiet "$legacy" 2>/dev/null; then
		echo "conflicting legacy service present: $legacy (run sudo ./install.sh to remove it)" >&2
		rc=1
	fi
done
mode_path=$(command -v samsung-mode 2>/dev/null || true)
if [ -z "$mode_path" ]; then
	echo "samsung-mode is not installed (run sudo ./install.sh)" >&2
	rc=1
elif [ "$mode_path" = "$HOME/.local/bin/samsung-mode" ]; then
	echo "legacy $HOME/.local/bin/samsung-mode shadows /usr/local/bin/samsung-mode (run ./scripts/install-user.sh)" >&2
	rc=1
fi
for cfg in /etc/sysctl.d/90-samsung-960qgk-power.conf /etc/udev/rules.d/80-samsung-960qgk-power.rules; do
	if [ ! -r "$cfg" ]; then
		echo "missing power config: $cfg (run sudo ./install.sh)" >&2
		rc=1
	fi
done
if [ -r /proc/sys/kernel/nmi_watchdog ] && [ -r /proc/sys/vm/dirty_writeback_centisecs ]; then
	printf 'tuning  : nmi_watchdog=%s dirty_writeback=%s\n' \
		"$(cat /proc/sys/kernel/nmi_watchdog 2>/dev/null)" \
		"$(cat /proc/sys/vm/dirty_writeback_centisecs 2>/dev/null)"
fi
for pci_dev in "$SYSFS"/bus/pci/devices/*; do
	[ -r "$pci_dev/class" ] || continue
	if [ "$(cat "$pci_dev/class" 2>/dev/null)" = 0x010802 ]; then
		printf 'nvme pm : %s (%s)\n' "$(cat "$pci_dev/power/control" 2>/dev/null)" "$(basename "$pci_dev")"
	fi
done

echo "== desktop"
for file in /usr/local/libexec/samsung-960qgk-set "$HOME/.local/bin/samsung-960qgk-settings" \
	"$HOME/.local/bin/samsung-kbd-backlight"; do
	if [ ! -x "$file" ]; then
		echo "missing executable: $file" >&2
		rc=1
	fi
done
for file in "$HOME/.local/bin/galaxy_i18n.py" \
	"$HOME/.local/bin/galaxy_profiles.py" \
	"${XDG_DATA_HOME:-$HOME/.local/share}/locale/pt/LC_MESSAGES/samsung-960qgk-settings.mo" \
	"${XDG_DATA_HOME:-$HOME/.local/share}/locale/ko/LC_MESSAGES/samsung-960qgk-settings.mo" \
	"$HOME/.local/share/applications/samsung-960qgk-settings.desktop" \
	"$HOME/.local/share/icons/hicolor/scalable/apps/samsung-960qgk-settings.svg"; do
	if [ ! -r "$file" ]; then
		echo "missing desktop file: $file" >&2
		rc=1
	fi
done
for unit in samsung-kbd-backlight.service samsung-power-profiles.service; do
	if systemctl --user is-enabled --quiet "$unit" && systemctl --user is-active --quiet "$unit"; then
		echo "$unit: active (enabled)"
	else
		echo "$unit is not enabled and active; run ./scripts/install-user.sh in GNOME" >&2
		rc=1
	fi
done

echo "== thermal"
for z in "$SYSFS"/class/thermal/thermal_zone*/; do
	t=$(cat "$z/type" 2>/dev/null)
	case "$t" in SNS1 | SNS2 | SNS3 | TCPU | x86_pkg_temp) printf '%-12s %s C\n' "$t" "$(( $(cat "$z/temp" 2>/dev/null || echo 0) / 1000 ))" ;; esac
done
for h in "$SYSFS"/class/hwmon/hwmon*; do
	if [ "$(cat "$h/name" 2>/dev/null)" = acpi_fan ]; then
		if rpm=$(cat "$h/fan1_input" 2>/dev/null) && [ -n "$rpm" ]; then
			printf 'fan          %s RPM\n' "$rpm"
		else
			echo "fan          unreadable (optional ACPI fix: ./acpi/install.sh)"
		fi
	fi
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
if ! compgen -G "${XDG_DATA_HOME:-$HOME/.local/share}/color/icc/samsung/*.icm" >/dev/null; then
	echo "no optional Samsung ICC profiles installed"
	exit "$rc"
fi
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
