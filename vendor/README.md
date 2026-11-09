# Vendor data

`icc/` — Samsung AMOLED display profiles extracted from this device's Windows
partition (`Windows/System32/spool/drivers/color/SDC4187*.icm`). They are the
profiles Samsung ColorEngine applies.

`dtt/` — the Intel DTT DataVault of this machine
(`/sys/bus/platform/devices/INTC1042:00/data_vault`), the decompressed ESIF
`dptf` table and its string listing. Used as evidence for the PL1 ceilings in
`scripts/samsung-thermal-guard.sh`.

Both sets are vendor data, not MIT-licensed. Re-extract at any time with
`scripts/extract-windows.sh <windows-mount>`.
