#!/usr/bin/env bash
# Re-extract the Samsung data this project depends on from a mounted Windows
# partition: display ICC profiles and the Intel DTT DataVault.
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

echo "== ICC profiles"
cp -f "$WIN/Windows/System32/spool/drivers/color/"SDC4187*.icm "$ROOT/vendor/samsung/icc/"
ls -l "$ROOT/vendor/samsung/icc/"

echo "== DTT DataVault"
VAULT=/sys/bus/platform/devices/INTC1042:00/data_vault
if [ -e "$VAULT" ]; then
	sudo cp "$VAULT" "$ROOT/vendor/samsung/dtt/data_vault.bin"
	sudo chown "$(id -u):$(id -g)" "$ROOT/vendor/samsung/dtt/data_vault.bin"
	python3 "$ROOT/scripts/extract-dtt.py" "$ROOT/vendor/samsung/dtt/data_vault.bin" "$ROOT/vendor/samsung/dtt"
else
	echo "no $VAULT (kernel without INTC1042 DTT device?)" >&2
fi
