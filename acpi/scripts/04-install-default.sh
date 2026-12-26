#!/usr/bin/env bash
# Promotes the verified ACPI fan/IETM fix (acpi/out/acpi_override.img) to the
# DEFAULT boot path for every kernel via GRUB_EARLY_INITRD_LINUX_CUSTOM, so it
# survives future kernel updates automatically.
#
# Only run this AFTER ./acpi/scripts/verify.sh has confirmed the override works
# via the separate TESTE GRUB entry.
#
# Must be run with sudo.
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
	echo "ERROR: run this with sudo." >&2
	exit 1
fi

ACPI_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IMG="$ACPI_DIR/out/acpi_override.img"

if [ ! -f "$IMG" ]; then
	echo "ERROR: $IMG not found. Run ./acpi/scripts/02-build-override.sh first." >&2
	exit 1
fi

TARGET=/boot/acpi_override.img
if [ -f "$TARGET" ]; then
	BACKUP="${TARGET}.bak-$(date +%Y%m%d%H%M%S)"
	echo "==> Backing up existing $TARGET -> $BACKUP"
	cp "$TARGET" "$BACKUP"
fi
echo "==> Installing $IMG -> $TARGET"
cp "$IMG" "$TARGET"

CUSTOM=/etc/grub.d/40_custom
if [ -f "$CUSTOM" ]; then
	# Back up outside /etc/grub.d/ so update-grub does not re-execute it.
	GRUB_BACKUP_DIR="$ACPI_DIR/out/grub-backups"
	mkdir -p "$GRUB_BACKUP_DIR"
	BACKUP="$GRUB_BACKUP_DIR/40_custom.bak-$(date +%Y%m%d%H%M%S)"
	echo "==> Backing up $CUSTOM -> $BACKUP"
	cp "$CUSTOM" "$BACKUP"
	chmod -x "$BACKUP"
fi
echo "==> Resetting $CUSTOM to the stock stub (removes TESTE entries)"
cat >"$CUSTOM" <<'STUB'
#!/bin/sh
exec tail -n +3 $0
# This file provides an easy way to add custom menu entries.  Simply type the
# menu entries you want to add after this comment.  Be careful not to change
# the 'exec tail' line above.
STUB
chmod +x "$CUSTOM"

DEFAULTS=/etc/default/grub
BACKUP="${DEFAULTS}.bak-$(date +%Y%m%d%H%M%S)"
echo "==> Backing up $DEFAULTS -> $BACKUP"
cp "$DEFAULTS" "$BACKUP"

set_grub_var() {
	local key="$1" val="$2"
	if grep -qE "^${key}=" "$DEFAULTS"; then
		sed -i "s|^${key}=.*|${key}=${val}|" "$DEFAULTS"
	elif grep -qE "^#${key}=" "$DEFAULTS"; then
		sed -i "s|^#${key}=.*|${key}=${val}|" "$DEFAULTS"
	else
		echo "${key}=${val}" >>"$DEFAULTS"
	fi
}

echo "==> Setting GRUB_EARLY_INITRD_LINUX_CUSTOM (applies override to every kernel entry)"
set_grub_var GRUB_EARLY_INITRD_LINUX_CUSTOM '"acpi_override.img"'

echo "==> Setting legible 16:10 GRUB video mode"
sed -i '/^GRUB_TERMINAL=console/d' "$DEFAULTS"
set_grub_var GRUB_GFXMODE '1280x800,1920x1200,auto'
set_grub_var GRUB_GFXPAYLOAD_LINUX 'keep'

while IFS= read -r stray; do
	echo "==> Removing stray backup inside /etc/grub.d/: $stray"
	rm -f "$stray"
done < <(find /etc/grub.d/ -maxdepth 1 -name '*.bak*' 2>/dev/null)

echo
echo "==> Resulting $DEFAULTS:"
cat "$DEFAULTS"

echo
echo "==> Regenerating GRUB config (update-grub) ..."
update-grub

echo
echo "Done. Reboot and run ./acpi/scripts/verify.sh to confirm."
