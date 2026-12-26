#!/usr/bin/env bash
# Verifies whether the NT960QGK ACPI fan/IETM override is active on the
# currently booted kernel. Exits non-zero if fan1_input is unreadable or
# _FST / IETM ACPI errors are present in the current boot log.
set -uo pipefail

rc=0
PATCHED_SIZE=427282
ORIGINAL_SIZE=431563

echo "--- active DSDT table size ---"
ACTUAL_SIZE=$(stat -c '%s' /sys/firmware/acpi/tables/DSDT 2>/dev/null || echo "unreadable")
echo "$ACTUAL_SIZE bytes"
if [ "$ACTUAL_SIZE" = "$PATCHED_SIZE" ]; then
	echo "=> PATCHED table is active."
elif [ "$ACTUAL_SIZE" = "$ORIGINAL_SIZE" ]; then
	echo "=> ORIGINAL table is active (override was not applied on this boot)." >&2
	rc=1
else
	echo "=> Size differs from reference BIOS ($ACTUAL_SIZE bytes); rely on the runtime checks below."
fi
echo

echo "--- _FST / fan-status ACPI errors (should be empty) ---"
fst_errors=$(journalctl -b -k | grep -iE "_FST|AE_AML_OPERAND_TYPE|AE_AML_PACKAGE_LIMIT" || true)
if [ -n "$fst_errors" ]; then
	printf '%s\n' "$fst_errors"
	rc=1
else
	echo "(none found)"
fi
echo

echo "--- fan1_input (should be a real RPM number) ---"
fan_found=0
for h in /sys/class/hwmon/hwmon*; do
	if [ "$(cat "$h/name" 2>/dev/null)" = acpi_fan ]; then
		fan_found=1
		if rpm=$(cat "$h/fan1_input" 2>&1) && [[ "$rpm" =~ ^[0-9]+$ ]]; then
			echo "$rpm RPM"
		else
			echo "ERROR: unreadable fan1_input ($rpm)" >&2
			rc=1
		fi
		break
	fi
done
if [ "$fan_found" -eq 0 ]; then
	echo "ERROR: could not find acpi_fan hwmon device" >&2
	rc=1
fi
echo

echo "--- IETM/DPTF SSDT install ---"
if ! journalctl -b -k | grep -iE "Table Upgrade: install \[SSDT-CLFIX3"; then
	echo "(not found — ssdt-ietmfix.aml may not be in the current initrd override)"
fi
echo

echo "--- IETM symbol-resolution errors (should be empty) ---"
ietm_errors=$(journalctl -b -k | grep -iE "SEN3\.CTYP|_TZ\.ETMD|Aborting method.*IETM" || true)
if [ -n "$ietm_errors" ]; then
	printf '%s\n' "$ietm_errors"
	rc=1
else
	echo "(none found)"
fi

exit "$rc"
