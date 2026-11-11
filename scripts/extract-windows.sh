#!/usr/bin/env bash
# Re-extract the machine-specific vendor data from this unit's own Windows
# partition: display ICC profiles and the Intel DTT DataVault. The files are
# not distributed with the repository (see vendor/README.md).
#
# usage: scripts/extract-windows.sh /path/to/windows/mount
set -euo pipefail

WIN=${1:-}
if [ -z "$WIN" ] || [ ! -d "$WIN/Windows/System32" ]; then
	echo "usage: $0 /path/to/windows/mount" >&2
	echo "example: udisksctl mount -b /dev/nvme0n1p3 --options ro" >&2
	exit 1
fi

ROOT=$(cd "$(dirname "$0")/.." && pwd)
ICC_DIR="$ROOT/vendor/samsung/icc"
DTT_DIR="$ROOT/vendor/samsung/dtt"
COLOR_DIR="$WIN/Windows/System32/spool/drivers/color"

mkdir -p "$ICC_DIR" "$DTT_DIR"

echo "== ICC profiles"
if ! compgen -G "$COLOR_DIR/SDC4187*.icm" >/dev/null; then
	echo "no SDC4187*.icm in $COLOR_DIR" >&2
	exit 1
fi
cp -f "$COLOR_DIR/"SDC4187*.icm "$ICC_DIR/"
ls -l "$ICC_DIR/"

echo "== DTT DataVault"
VAULT=/sys/bus/platform/devices/INTC1042:00/data_vault
if [ -e "$VAULT" ]; then
	sudo cp "$VAULT" "$DTT_DIR/data_vault.bin"
	python3 "$ROOT/scripts/extract-dtt.py" "$DTT_DIR/data_vault.bin" "$DTT_DIR"
else
	echo "no $VAULT (kernel without INTC1042 DTT device?)" >&2
fi

# The extractor runs as root (sudo) but the files belong to the checkout's
# owner, otherwise the next non-root extraction cannot overwrite them.
if [ "$(id -u)" -eq 0 ] && [ -n "${SUDO_USER:-}" ]; then
	chown -R "$SUDO_USER:" "$ICC_DIR" "$DTT_DIR"
fi
