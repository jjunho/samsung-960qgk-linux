#!/usr/bin/env bash
# One-shot opt-in installer for the NT960QGK ACPI fan (_FST) and IETM/DPTF fix.
# Runs extract -> build -> install-test-entry in order, adding a separate GRUB
# test entry without touching your default boot entry.
#
# Usage:
#   ./acpi/install.sh          # prompts if OEM ID / Table ID do not match
#   ./acpi/install.sh -y       # skip that confirmation (non-interactive)
set -euo pipefail

ACPI_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ASSUME_YES=0

for arg in "$@"; do
	case "$arg" in
	-y | --yes) ASSUME_YES=1 ;;
	*)
		echo "ERROR: unknown argument '$arg' (only -y/--yes is supported)" >&2
		exit 2
		;;
	esac
done

echo "=== 960QGK ACPI fan/IETM fix: installer ==="
echo

echo "--- Step 1/3: extract & disassemble your current DSDT ---"
"$ACPI_DIR/scripts/01-extract-dsdt.sh"

echo
HEADER_LINE="$(grep -m1 '^DefinitionBlock' "$ACPI_DIR/out/dsdt.dsl" || true)"
if ! echo "$HEADER_LINE" | grep -q '"SECCSD", "LH43STAR"'; then
	echo "WARNING: your firmware's OEM ID / OEM Table ID do not match SECCSD / LH43STAR"
	echo "(the exact firmware this fix was built for). Applying it anyway may fail to"
	echo "compile, or compile without matching your bug. See acpi/README.md first."
	echo
	if [ "$ASSUME_YES" -ne 1 ]; then
		read -r -p "Continue anyway? [y/N] " REPLY
		case "$REPLY" in
		[yY] | [yY][eE][sS]) ;;
		*)
			echo "Aborted." >&2
			exit 1
			;;
		esac
	else
		echo "-y given, continuing anyway."
	fi
fi

echo
echo "--- Step 2/3: patch, recompile, and package the ACPI override ---"
"$ACPI_DIR/scripts/02-build-override.sh"

echo
echo "--- Step 3/3: install as a new, separate GRUB test entry (needs sudo) ---"
sudo "$ACPI_DIR/scripts/03-install-test-entry.sh"

echo
echo "=== Done ==="
echo "Reboot and select \"Ubuntu (TESTE - correcao ACPI ventoinha)\" from the GRUB menu,"
echo "then run ./acpi/scripts/verify.sh to confirm the fix is active."
echo "Your default boot entry and any other OS entries (e.g. Windows) were not touched."
