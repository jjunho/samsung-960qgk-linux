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
DISPLAY_DIR="$ROOT/vendor/samsung/display"
AUDIO_DIR="$ROOT/vendor/samsung/audio"
UPDATE_DIR="$ROOT/vendor/samsung/update"
COLOR_DIR="$WIN/Windows/System32/spool/drivers/color"

mkdir -p "$ICC_DIR" "$DTT_DIR" "$DISPLAY_DIR" "$AUDIO_DIR" "$UPDATE_DIR"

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

echo "== ColorEngine panel configs (DPST/HDR+/Vision Booster/tone curves)"
CE_DATA="$WIN/ProgramData/ColorMode/CeData"
if [ -d "$CE_DATA" ]; then
	for f in IntelConfigs.ini IntelConfigsV4.ini IntelColorMode.ini \
		IntelColorToneCurve.ini; do
		[ -f "$CE_DATA/$f" ] && cp -f "$CE_DATA/$f" "$DISPLAY_DIR/"
	done
	ls -l "$DISPLAY_DIR/"
else
	echo "no ColorMode CeData on this partition, skipping" >&2
fi

echo "== Dolby DAX3 tuning (ALC298 subsystem 144DC892)"
DAX=$(find "$WIN/Windows/System32/DriverStore/FileRepository" -maxdepth 2 \
	-name 'DEV_0298_SUBSYS_144DC892_*.xml' 2>/dev/null | head -1)
if [ -n "$DAX" ]; then
	cp -f "$DAX" "$AUDIO_DIR/"
	echo "copied $(basename "$DAX")"
else
	echo "no DAX3 XML for 144DC892, skipping" >&2
fi

echo "== Samsung/Realtek APO extension tuning (MATCH 144DC892)"
APOT_MDAT=$(find "$WIN/Windows/System32/DriverStore/FileRepository" -maxdepth 2 \
	-name 'gen5pkey_samsung_nb-80.mdat' 2>/dev/null | head -1)
if [ -n "$APOT_MDAT" ]; then
	APOT_DIR=$(dirname "$APOT_MDAT")
	mkdir -p "$AUDIO_DIR/apot"
	for f in "$APOT_DIR"/*.mdat "$APOT_DIR"/*.cond "$APOT_DIR"/*.rbin \
		"$APOT_DIR"/*.inf; do
		[ -f "$f" ] && cp -f "$f" "$AUDIO_DIR/apot/"
	done
	ls -l "$AUDIO_DIR/apot/"
else
	echo "no HDX Samsung APOT tuning on this partition, skipping" >&2
fi

echo "== Samsung Update catalog metadata"
SU_META="$WIN/ProgramData/Samsung/SamsungUpdate3/metadata"
if [ -d "$SU_META" ]; then
	cp -f "$SU_META/ItemInfo.db" "$SU_META/PolicyInfo.db" "$UPDATE_DIR/" 2>/dev/null || true
	echo "copied catalog metadata (ItemInfo.db is JSON, see docs/firmware-updates.md)"
else
	echo "no SamsungUpdate3 metadata on this partition, skipping" >&2
fi

# The extractor runs as root (sudo) but the files belong to the checkout's
# owner, otherwise the next non-root extraction cannot overwrite them.
if [ "$(id -u)" -eq 0 ] && [ -n "${SUDO_USER:-}" ]; then
	chown -R "$SUDO_USER:" "$ICC_DIR" "$DTT_DIR" "$DISPLAY_DIR" \
		"$AUDIO_DIR" "$UPDATE_DIR"
fi
