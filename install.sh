#!/usr/bin/env bash
# Install the system-level parts: thermal governor service and samsung-mode CLI.
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
	echo "run as root: sudo $0" >&2
	exit 1
fi

ROOT=$(cd "$(dirname "$0")" && pwd)

install -Dm755 "$ROOT/scripts/samsung-thermal-guard.sh" /usr/local/sbin/samsung-thermal-guard.sh
install -Dm755 "$ROOT/scripts/samsung-mode" /usr/local/bin/samsung-mode
install -Dm644 "$ROOT/systemd/samsung-thermal-guard.service" /etc/systemd/system/samsung-thermal-guard.service

systemctl daemon-reload
systemctl enable samsung-thermal-guard.service
systemctl restart samsung-thermal-guard.service

echo "installed:"
echo "  /usr/local/sbin/samsung-thermal-guard.sh"
echo "  /usr/local/bin/samsung-mode"
echo "  /etc/systemd/system/samsung-thermal-guard.service (enabled)"
echo
echo "display profiles are per-user, run as your user: $ROOT/scripts/install-icc.sh"
