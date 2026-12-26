#!/usr/bin/env bash
# Patches acpi/out/dsdt.dsl (from 01-extract-dsdt.sh), recompiles it, compiles
# the IETM/DPTF SSDT fix (acpi/src/ssdt-ietmfix.dsl), and packages both into
# acpi/out/acpi_override.img.
set -euo pipefail

ACPI_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ACPI_DIR/out"
mkdir -p "$OUT"
cd "$OUT"

if [ ! -f dsdt.dsl ]; then
	echo "ERROR: $OUT/dsdt.dsl not found. Run ./acpi/scripts/01-extract-dsdt.sh first." >&2
	exit 1
fi

echo "==> Patching dsdt.dsl ..."
python3 "$ACPI_DIR/scripts/patch_fst.py" dsdt.dsl dsdt-patched.dsl

echo
echo "==> Recompiling patched DSDT ..."
iasl -tc dsdt-patched.dsl

if [ ! -f dsdt-patched.aml ]; then
	echo "ERROR: iasl did not produce dsdt-patched.aml — check compile errors above." >&2
	exit 1
fi

echo
echo "==> Compiling IETM/DPTF SSDT fix (acpi/src/ssdt-ietmfix.dsl) ..."
cp "$ACPI_DIR/src/ssdt-ietmfix.dsl" ssdt-ietmfix.dsl
iasl -tc ssdt-ietmfix.dsl

if [ ! -f ssdt-ietmfix.aml ]; then
	echo "ERROR: iasl did not produce ssdt-ietmfix.aml — check compile errors above." >&2
	exit 1
fi

echo
echo "==> Packaging cpio overlay (dsdt.aml override + ssdt-ietmfix.aml) ..."
rm -rf overlay
mkdir -p overlay/kernel/firmware/acpi
cp dsdt-patched.aml overlay/kernel/firmware/acpi/dsdt.aml
cp ssdt-ietmfix.aml overlay/kernel/firmware/acpi/ssdt-ietmfix.aml

(
	cd overlay
	find kernel -print | cpio -o -H newc >"$OUT/acpi_override.img" 2>"$OUT/cpio-build.log"
)

echo
echo "==> Verifying image is clean (size must be a multiple of 512)..."
SIZE=$(stat -c '%s' acpi_override.img)
if [ $((SIZE % 512)) -ne 0 ]; then
	echo "ERROR: acpi_override.img size ($SIZE bytes) is not a multiple of 512 — packaging is corrupt." >&2
	echo "Check $OUT/cpio-build.log for stray stdout/stderr mixed into the archive." >&2
	exit 1
fi

echo "OK: acpi_override.img is $SIZE bytes (clean)."
echo
echo "Built: $OUT/acpi_override.img (DSDT fan fix + IETM/DPTF SSDT fix)"
echo "Next: sudo ./acpi/scripts/03-install-test-entry.sh"
