#!/usr/bin/env bash
# Install the system-level parts: thermal governor service and samsung-mode CLI.
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
	echo "run as root: sudo $0" >&2
	exit 1
fi

ROOT=$(cd "$(dirname "$0")" && pwd)

# The ceilings and sysfs paths are specific to this model. Refuse to install
# the governor on anything else unless the caller insists.
BOARD=$(cat "${SYSFS_ROOT:-/sys}/class/dmi/id/board_name" 2>/dev/null || true)
case "$BOARD" in
NT960QGK*) ;;
*)
	if [ "${FORCE:-0}" != 1 ]; then
		echo "this project targets the Samsung NT960QGK (found '${BOARD:-unknown}')" >&2
		echo "set FORCE=1 to install anyway" >&2
		exit 1
	fi
	echo "warning: installing on '${BOARD:-unknown}' because FORCE=1" >&2
	;;
esac

for command in systemctl python3 pkexec powerprofilesctl; do
	if ! command -v "$command" >/dev/null; then
		echo "missing $command; install the prerequisites in README.md first" >&2
		exit 1
	fi
done

install -Dm755 "$ROOT/scripts/samsung-thermal-guard.sh" /usr/local/sbin/samsung-thermal-guard.sh
install -Dm755 "$ROOT/scripts/samsung-mode" /usr/local/bin/samsung-mode
install -Dm644 "$ROOT/systemd/samsung-thermal-guard.service" /etc/systemd/system/samsung-thermal-guard.service
install -Dm755 "$ROOT/gui/samsung-960qgk-set" /usr/local/libexec/samsung-960qgk-set
install -Dm644 "$ROOT/polkit/50-samsung-960qgk-settings.rules" \
	/etc/polkit-1/rules.d/50-samsung-960qgk-settings.rules

systemctl daemon-reload
systemctl enable samsung-thermal-guard.service
systemctl restart samsung-thermal-guard.service

echo "installed:"
echo "  /usr/local/sbin/samsung-thermal-guard.sh"
echo "  /usr/local/bin/samsung-mode"
echo "  /usr/local/libexec/samsung-960qgk-set"
echo "  /etc/polkit-1/rules.d/50-samsung-960qgk-settings.rules"
echo "  /etc/systemd/system/samsung-thermal-guard.service (enabled)"
echo
echo "run the desktop setup as your user, without sudo:"
echo "  $ROOT/scripts/install-user.sh"
