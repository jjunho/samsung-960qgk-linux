#!/usr/bin/env bash
# Remove the system-level parts installed by install.sh.
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
	echo "run as root: sudo $0" >&2
	exit 1
fi

systemctl disable --now samsung-thermal-guard.service 2>/dev/null || true
rm -f /etc/systemd/system/samsung-thermal-guard.service
systemctl daemon-reload
rm -f /usr/local/sbin/samsung-thermal-guard.sh /usr/local/bin/samsung-mode

echo "removed service and CLI. Display profiles in ~/.local/share/color/icc/samsung and colord entries are left untouched."
