#!/usr/bin/env bash
# Installs acpi/out/acpi_override.img to /boot and adds a NEW, separate GRUB
# test entry that boots the current kernel with the override initrd prepended.
# Does NOT modify your existing default entry or any other OS entry.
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

KVER="$(uname -r)"
UUID="$(findmnt -no UUID /)"
CMDLINE="$(grep -o 'BOOT_IMAGE=[^ ]*\s\+\K.*' /proc/cmdline 2>/dev/null || sed -E 's/^BOOT_IMAGE=\S+\s*//' /proc/cmdline)"

CUSTOM=/etc/grub.d/40_custom
MARKER="960QGK ACPI fan fix — TEST"

if grep -qE "960QGK ACPI fan fix — TESTE?" "$CUSTOM" 2>/dev/null; then
	echo "==> $CUSTOM already has the test entry, leaving it as-is."
else
	echo "==> Appending test entry to $CUSTOM"
	cat >>"$CUSTOM" <<EOF

# --- $MARKER ---
menuentry "Ubuntu (TEST - ACPI fan override)" {
    search --no-floppy --fs-uuid --set=root $UUID
    linux /boot/vmlinuz-$KVER $CMDLINE
    initrd /boot/acpi_override.img /boot/initrd.img-$KVER
}
# --- end $MARKER ---
EOF
fi

echo "==> Regenerating GRUB config (update-grub) ..."
update-grub

echo
echo "Done. Reboot and select \"Ubuntu (TEST - ACPI fan override)\" from the GRUB menu."
echo "Your default entry and any other OS entries were not modified."
