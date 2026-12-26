#!/usr/bin/env bash
# Remove the system-level parts installed by install.sh and the user-level
# parts installed by scripts/install-user.sh, and hand PL1 back to the EC.
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
	echo "run as root: sudo $0" >&2
	exit 1
fi

PROFILE=${SYSFS_ROOT:-/sys}/firmware/acpi/platform_profile

# Stop the user's writers before removing their helper. Never follow paths
# inside a user-controlled home directory as root.
if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != root ]; then
	home=$(getent passwd "$SUDO_USER" | cut -d: -f6)
	runtime="/run/user/$(id -u "$SUDO_USER")"
	as_user() {
		runuser -u "$SUDO_USER" -- env XDG_RUNTIME_DIR="$runtime" "$@"
	}
	for unit in samsung-audio-route samsung-kbd-backlight samsung-power-profiles; do
		file="$home/.config/systemd/user/$unit.service"
		if [ -f "$file" ]; then
			as_user systemctl --user disable --now "$unit.service"
			as_user rm -f "$file"
		fi
	done
	as_user rm -f "$home/.local/bin/galaxy_i18n.py" \
		"$home/.local/bin/galaxy_profiles.py" \
		"$home/.local/bin/samsung-audio-route" \
		"$home/.local/bin/samsung-mode" \
		"$home/.local/bin/samsung-kbd-backlight" \
		"$home/.local/bin/samsung-960qgk-settings" \
		"$home/.local/share/applications/samsung-960qgk-settings.desktop" \
		"$home/.local/share/icons/hicolor/scalable/apps/samsung-960qgk-settings.svg" \
		"$home/.local/share/locale/pt/LC_MESSAGES/samsung-960qgk-settings.mo" \
		"$home/.local/share/locale/ko/LC_MESSAGES/samsung-960qgk-settings.mo"
	as_user systemctl --user daemon-reload
	echo "removed the user services and GUI for $SUDO_USER"
else
	echo "no desktop user specified; removing system components only" >&2
fi

if [ -f /etc/systemd/system/samsung-thermal-guard.service ]; then
	systemctl disable --now samsung-thermal-guard.service
fi
rm -f /etc/systemd/system/samsung-thermal-guard.service
systemctl daemon-reload
rm -f /usr/local/sbin/samsung-thermal-guard.sh /usr/local/bin/samsung-mode \
	/usr/local/libexec/samsung-960qgk-set \
	/etc/polkit-1/rules.d/50-samsung-960qgk-settings.rules \
	/etc/sysctl.d/90-samsung-960qgk-power.conf \
	/etc/udev/rules.d/80-samsung-960qgk-power.rules
rm -rf /run/samsung-thermal-guard

if [ "${SYSFS_ROOT:-/sys}" = /sys ]; then
	[ -w /proc/sys/kernel/nmi_watchdog ] && printf '1\n' >/proc/sys/kernel/nmi_watchdog 2>/dev/null || true
	[ -w /proc/sys/vm/dirty_writeback_centisecs ] && printf '500\n' >/proc/sys/vm/dirty_writeback_centisecs 2>/dev/null || true
	command -v udevadm >/dev/null && udevadm control --reload >/dev/null 2>&1 || true
fi
for pci_dev in "${SYSFS_ROOT:-/sys}"/bus/pci/devices/*; do
	[ -r "$pci_dev/class" ] || continue
	if [ "$(cat "$pci_dev/class" 2>/dev/null)" = 0x010802 ] && [ -w "$pci_dev/power/control" ]; then
		printf 'on\n' >"$pci_dev/power/control" 2>/dev/null || true
	fi
done

# Rewriting the current profile makes the EC program its own PL1 limits again;
# otherwise the governor's last value stays until a profile change or reboot.
if [ -w "$PROFILE" ]; then
	current=$(cat "$PROFILE")
	if ! printf '%s\n' "$current" >"$PROFILE"; then
		echo "warning: could not rewrite $PROFILE; PL1 keeps the governor's last value" >&2
	fi
else
	echo "warning: $PROFILE is not writable; PL1 keeps the governor's last value" >&2
fi

echo "removed system components; user settings, EasyEffects presets and display profiles were preserved"
