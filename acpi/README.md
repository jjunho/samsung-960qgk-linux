# ACPI Fan (`_FST`) and IETM/DPTF Override (`NT960QGK`)

Optional, non-destructive ACPI table override for Samsung Galaxy Book4 Pro 360
(`NT960QGK`) firmware bugs that cause:

- `fan1_input` under `hwmon` (`acpi_fan`) to fail with `Input/output error`
  instead of reporting real fan RPM;
- red ACPI BIOS errors on every boot (`\_SB.PC00.LPCB.FAN0._FST`,
  `\_SB.IETM._ART`, `\_SB.IETM._OSC`).

This patches ACPI tables at the OS level via the Linux kernel's initrd override
mechanism (`CONFIG_ACPI_TABLE_UPGRADE`), without modifying your BIOS or
overwriting your default boot entry.

## Applies to

- **Model:** Samsung Galaxy Book4 Pro 360 (`NT960QGK`)
- **BIOS/ACPI identifiers:** OEM ID `SECCSD`, OEM Table ID `LH43STAR`
  (check with `sudo cat /sys/firmware/acpi/tables/DSDT | head -c 36 | xxd`)

The scripts verify your firmware's OEM ID and Table ID before building. If they
do not match, abort and inspect `acpi/out/dsdt.dsl` manually.

## What it fixes

1. **`FAN0._FST` missing `Default` case**: out-of-range EC readings left
   `Local0` unnormalized and caused `AE_AML_PACKAGE_LIMIT`.
2. **`FAN0._FST` missing `DerefOf()` on `FANT[Local0]`**: variable-index
   `Package` lookup returned an unresolved `Reference` instead of an `Integer`
   (`AE_AML_OPERAND_TYPE`), failing every fan RPM read. Replaced with a
   literal-value `Switch` returning the same four RPM constants.
3. **`IETM._ART` / `IETM._OSC` unresolved symbols**: firmware references
   `\_SB.IETM.SEN3.CTYP` and `\_TZ.ETMD` without defining them. Fixed via the
   standalone inert SSDT [`src/ssdt-ietmfix.dsl`](src/ssdt-ietmfix.dsl).
4. **OEM Revision bump**: `acpi/scripts/patch_fst.py` increments the DSDT
   `DefinitionBlock` OEM Revision by 1 so Linux's `acpi_table_initrd_override()`
   anti-downgrade check accepts the replacement table.

## How to apply (Ubuntu / Debian with GRUB)

Install the ACPICA tools first:

```bash
sudo apt install acpica-tools cpio
```

### 1. Build and install a separate GRUB test entry (safe first step)

```bash
./acpi/install.sh
```

This runs:
1. `./acpi/scripts/01-extract-dsdt.sh` — extracts and disassembles your live DSDT to `acpi/out/dsdt.dsl`
2. `./acpi/scripts/02-build-override.sh` — patches `_FST`, compiles `ssdt-ietmfix.dsl` and packages `acpi/out/acpi_override.img`
3. `sudo ./acpi/scripts/03-install-test-entry.sh` — installs `/boot/acpi_override.img` and appends a separate GRUB test menu entry without touching your default boot entry

Reboot, choose **`Ubuntu (TESTE - correcao ACPI ventoinha)`** in GRUB, and verify:

```bash
./acpi/scripts/verify.sh
```

### 2. Promote to default boot (survives kernel updates)

Only after `./acpi/scripts/verify.sh` confirms zero `_FST`/`IETM` errors and a
real RPM reading on `fan1_input`:

```bash
sudo ./acpi/scripts/04-install-default.sh
```

This configures `GRUB_EARLY_INITRD_LINUX_CUSTOM="acpi_override.img"` in
`/etc/default/grub` so every future kernel entry automatically loads
`/boot/acpi_override.img`, and removes the temporary `TESTE` entry from
`/etc/grub.d/40_custom`.

### Rollback

- **Before step 2**: simply boot your normal default GRUB entry.
- **After step 2**: press `e` on the GRUB entry and remove `acpi_override.img`
  from the `initrd` line for a one-time unpatched boot; to revert permanently,
  remove `GRUB_EARLY_INITRD_LINUX_CUSTOM` from `/etc/default/grub`, delete
  `/boot/acpi_override.img`, and run `sudo update-grub`.

## Other distros

The override image (`acpi/out/acpi_override.img`) uses the upstream kernel
initrd path convention (`kernel/firmware/acpi/*.aml`) and is distro-agnostic.
Only `03-install-test-entry.sh` and `04-install-default.sh` assume
Debian/Ubuntu GRUB (`/etc/grub.d/40_custom`, `/etc/default/grub`,
`update-grub`); on Fedora, Arch or systemd-boot, load `acpi_override.img` as an
additional initrd before your main initramfs.
