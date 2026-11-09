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

Do not redistribute these files.
