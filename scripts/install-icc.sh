#!/usr/bin/env bash
# Import the Samsung AMOLED ICC profiles extracted from Windows and attach them
# to the internal panel. Runs as the desktop user (no root needed). Idempotent.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
SRC="$ROOT/vendor/samsung/icc"
DST="${XDG_DATA_HOME:-$HOME/.local/share}/color/icc/samsung"

[ -d "$SRC" ] || {
	echo "no ICC profiles in $SRC (run scripts/extract-windows.sh against the Windows partition)" >&2
	exit 1
}

mkdir -p "$DST"
cp -f "$SRC"/*.icm "$DST"/

DEV=$(colormgr get-devices 2>/dev/null | sed -n 's/^Caminho do Objeto:\(\/org\/freedesktop\/ColorManager\/devices\/xrandr_Samsung[^ ]*\)/\1/p' | head -1)
if [ -z "$DEV" ]; then
	echo "internal Samsung panel not found in colord" >&2
	exit 1
fi
echo "device: $DEV"

# Return an object path or profile id usable by device-add-profile.
profile_ref() {
	local f candidate out
	f=$1
	for candidate in "$HOME/.local/share/icc/$(basename "$f")" "$f"; do
		if out=$(colormgr find-profile-by-filename "$candidate" 2>/dev/null) &&
			[[ $out =~ (/org/freedesktop/ColorManager/profiles/[^[:space:]]+) ]]; then
			printf '%s\n' "${BASH_REMATCH[1]}"
			return 0
		fi
	done
	out=$(colormgr import-profile "$f" 2>&1) || true
	if [[ $out =~ (icc-[0-9a-f]{32}) ]]; then
		printf '%s\n' "${BASH_REMATCH[1]}"
		return 0
	fi
	echo "could not import $(basename "$f"): $out" >&2
	return 1
}

base_ref=""
for f in "$DST"/*.icm; do
	if ref=$(profile_ref "$f"); then
		colormgr device-add-profile "$DEV" "$ref" >/dev/null 2>&1 || true
		echo "attached $(basename "$f") -> $ref"
		case "$(basename "$f")" in
		SDC4187.icm) base_ref=$ref ;;
		esac
	fi
done

if [ -n "$base_ref" ]; then
	colormgr device-make-profile-default "$DEV" "$base_ref" >/dev/null 2>&1 || true
	echo "default profile: Samsung AMOLED Profile"
fi
echo "switch modes in GNOME Settings -> Color (AMOLED, AdobeRGB, P3, sRGB, Auto)."
