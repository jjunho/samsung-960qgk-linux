#!/usr/bin/env bash
# Import the Samsung AMOLED ICC profiles extracted from Windows and attach them
# to the internal panel. Runs as the desktop user (no root needed). Idempotent.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
SRC="$ROOT/vendor/samsung/icc"
DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
DST="$DATA_HOME/color/icc/samsung"
STORE="$DATA_HOME/icc" # where colord keeps imported profiles

[ -d "$SRC" ] || {
	echo "no ICC profiles in $SRC (run scripts/extract-windows.sh against the Windows partition)" >&2
	exit 1
}

# colormgr prints localized labels; pin the locale and parse the English ones.
colormgr_c() { LC_ALL=C colormgr "$@"; }

mkdir -p "$DST"
cp -f "$SRC"/*.icm "$DST"/
chmod 644 "$DST"/*.icm

DEV=$(colormgr_c get-devices 2>/dev/null | sed -n 's/^Object Path:[[:space:]]*\(\/org\/freedesktop\/ColorManager\/devices\/xrandr_Samsung[^[:space:]]*\)/\1/p' | head -1)
if [ -z "$DEV" ]; then
	echo "internal Samsung panel not found in colord" >&2
	exit 1
fi
echo "device: $DEV"

# Return an object path or profile id usable by device-add-profile.
# colord keys imported profiles by their checksum, so the same profile is
# found regardless of the filename it was first imported under.
profile_ref() {
	local f md5 candidate out attempt
	f=$1
	md5=$(md5sum "$f" | awk '{ print $1 }')
	for attempt in 1 2 3; do
		if out=$(colormgr_c find-profile "icc-$md5" 2>/dev/null) &&
			[[ $out =~ (/org/freedesktop/ColorManager/profiles/[^[:space:]]+) ]]; then
			printf '%s\n' "${BASH_REMATCH[1]}"
			return 0
		fi
		if [ "$attempt" -eq 1 ]; then
			for candidate in "$STORE/$(basename "$f")" "$f"; do
				if out=$(colormgr_c find-profile-by-filename "$candidate" 2>/dev/null) &&
					[[ $out =~ (/org/freedesktop/ColorManager/profiles/[^[:space:]]+) ]]; then
					printf '%s\n' "${BASH_REMATCH[1]}"
					return 0
				fi
			done
		fi
		# colord can answer "not added in time" while it is still copying
		# the profile; the next attempt finds it by checksum.
		out=$(colormgr_c import-profile "$f" 2>&1) || true
		if [[ $out =~ (icc-[0-9a-f]{32}) ]]; then
			printf '%s\n' "${BASH_REMATCH[1]}"
			return 0
		fi
		sleep 1
	done
	echo "could not import $(basename "$f"): $out" >&2
	return 1
}

add_profile() {
	local out
	if out=$(colormgr_c device-add-profile "$DEV" "$1" 2>&1); then
		return 0
	fi
	case "$out" in
	*"already been added"*) return 0 ;;
	esac
	printf '%s\n' "$out" >&2
	return 1
}

attached=0
base_ref=""
for f in "$DST"/*.icm; do
	if ref=$(profile_ref "$f"); then
		if add_profile "$ref"; then
			attached=$((attached + 1))
			echo "attached $(basename "$f") -> $ref"
			case "$(basename "$f")" in
			SDC4187.icm) base_ref=$ref ;;
			esac
		else
			echo "could not attach $(basename "$f")" >&2
		fi
	fi
done

if [ "$attached" -eq 0 ]; then
	echo "no profile was attached to $DEV" >&2
	exit 1
fi
if [ -z "$base_ref" ]; then
	echo "base profile SDC4187.icm was not attached" >&2
	exit 1
fi
colormgr_c device-make-profile-default "$DEV" "$base_ref" >/dev/null 2>&1 ||
	{
		echo "could not set the default profile" >&2
		exit 1
	}
echo "default profile: Samsung AMOLED Profile"
echo "switch modes in GNOME Settings -> Color (AMOLED, AdobeRGB, P3, sRGB, Auto)."
