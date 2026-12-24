#!/usr/bin/env bash
# Remove the system-level parts installed by install.sh and the user-level
# parts installed by scripts/install-user.sh, and hand PL1 back to the EC.
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
	echo "run as root: sudo $0" >&2
	exit 1
fi

PROFILE=/sys/firmware/acpi/platform_profile

systemctl disable --now samsung-thermal-guard.service 2>/dev/null || true
rm -f /etc/systemd/system/samsung-thermal-guard.service
systemctl daemon-reload
rm -f /usr/local/sbin/samsung-thermal-guard.sh /usr/local/bin/samsung-mode \
	/usr/local/libexec/samsung-960qgk-set \
	/etc/polkit-1/rules.d/50-samsung-960qgk-settings.rules
rm -rf /run/samsung-thermal-guard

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

# The audio supervisor is a per-user unit; remove it for the invoking user.
if [ -n "${SUDO_USER:-}" ]; then
	home=$(getent passwd "$SUDO_USER" | cut -d: -f6)
	uid=$(id -u "$SUDO_USER")
	runtime="/run/user/$uid"
	rmunit() {
		runuser -u "$SUDO_USER" -- env XDG_RUNTIME_DIR="$runtime" systemctl --user "$@"
	}
	rmunit disable --now samsung-audio-route.service >/dev/null 2>&1 || true
	rmunit disable --now samsung-kbd-backlight.service >/dev/null 2>&1 || true
	rmunit disable --now samsung-power-profiles.service >/dev/null 2>&1 || true
	rm -f "$home/.config/systemd/user/samsung-power-profiles.service" \
		"$home/.local/bin/galaxy_profiles.py"
	rm -f "$home/.config/systemd/user/samsung-audio-route.service" "$home/.local/bin/samsung-audio-route"
	rm -f "$home/.config/systemd/user/samsung-kbd-backlight.service" \
		"$home/.local/bin/samsung-kbd-backlight" \
		"$home/.local/bin/samsung-960qgk-settings" \
		"$home/.local/share/applications/samsung-960qgk-settings.desktop" \
		"$home/.local/share/icons/hicolor/scalable/apps/samsung-960qgk-settings.svg"
	rmunit daemon-reload >/dev/null 2>&1 || true
	echo "removed the user services and GUI for $SUDO_USER"
else
	echo "SUDO_USER is unset; remove the samsung-audio-route user unit manually if installed" >&2
fi

echo "removed service and CLI. Display profiles in ~/.local/share/color/icc/samsung and colord entries are left untouched."
