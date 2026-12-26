#!/usr/bin/env bash
# Dumps the live DSDT from firmware and disassembles it to acpi/out/dsdt.dsl.
# Requires: acpidump, iasl (acpica-tools package) and sudo access.
set -euo pipefail

ACPI_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ACPI_DIR/out"
mkdir -p "$OUT"
cd "$OUT"

echo "==> Dumping ACPI tables (needs sudo)..."
sudo acpidump -b

if [ ! -f dsdt.dat ]; then
	echo "ERROR: dsdt.dat not produced by acpidump. Check acpidump output above." >&2
	exit 1
fi

echo "==> Disassembling dsdt.dat -> dsdt.dsl ..."
iasl -d dsdt.dat

echo
echo "==> Checking OEM ID / OEM Table ID (this fix targets SECCSD / LH43STAR)..."
HEADER_LINE="$(grep -m1 '^DefinitionBlock' dsdt.dsl || true)"
echo "$HEADER_LINE"

if echo "$HEADER_LINE" | grep -q '"SECCSD", "LH43STAR"'; then
	echo "OK: matches the 960QGK firmware this fix was built for."
else
	echo
	echo "WARNING: your OEM ID / OEM Table ID do NOT match SECCSD / LH43STAR."
	echo "Inspect acpi/out/dsdt.dsl's FAN0._FST method manually before proceeding."
fi

echo
echo "Done. Disassembled DSDT at: $OUT/dsdt.dsl"
