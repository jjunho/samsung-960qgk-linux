# Vendor data

The ICC profiles and the Intel DTT DataVault in this directory are property of
Samsung and Intel and are specific to this machine model. They are not tracked
by git and are not distributed with the repository.

To recreate them on your own unit, with its Windows partition mounted
read-only:

```bash
sudo scripts/extract-windows.sh /path/to/windows/mount
```

- `icc/` gets `Windows/System32/spool/drivers/color/SDC4187*.icm`, the profiles
  Samsung ColorEngine applies.
- `dtt/` gets `/sys/bus/platform/devices/INTC1042:00/data_vault` (requires the
  kernel's INTC1042 DTT device) and the decompressed ESIF `dptf` table plus its
  string listing, used as evidence for the PL1 ceilings in
  `scripts/samsung-thermal-guard.sh`.
- `display/` gets `ProgramData/ColorMode/CeData/IntelConfigs*.ini`,
  `IntelColorMode.ini` and `IntelColorToneCurve.ini` (ColorEngine panel tables,
  see `docs/display-re.md`).
- `audio/` gets the Dolby DAX3 XML for subsystem `144DC892` and `apot/` with
  the Samsung/Realtek APO extension tuning files (see `docs/audio.md`).
- `update/` gets the Samsung Update catalog JSON (`ItemInfo.db`,
  `PolicyInfo.db`, see `docs/firmware-updates.md`).

Do not redistribute these files.
