# Fans

Conclusion: the fan exists, Linux reads it, but no operating system can set its
speed on this model. The EC (embedded controller) owns the fan curve.

## ACPI evidence

- `FAN0` is `PNP0C0B` under `\_SB.PC00.LPCB`, with `_FST` and `_DSM`
  (fan trip points) only. **No `_FSL` exists** in any ACPI table.
- `_FST` reads `H_EC.FANS` (EC offset `0x87`, 4 bits) and maps it to levels
  0-4 with speeds 0 / 3500 / 3810 / 4420 / 4730 RPM.
- Writing `cooling_device1/cur_state` fails with `EIO` because there is no
  `_FSL`. The kernel's `acpi_fan` driver still exposes RPM via hwmon.
- EC register read (`ec_sys`, read-only): `0x87 = 1` matches 3510 RPM;
  `0x84` is battery state.

## Fan curves are selected by the performance mode

`platform_profile` writes `CSXI(0x91, 0x51, 0x03, mode)`. ACPI `PRF3` then
sends `CMDD(0xEE, 0x02, {0x80, mode})` to the EC, selecting one of the fan
curve tables. Mode list queried from firmware:

```
0x00 0x01 0x02 0x0A 0x0B 0x15
```

`0x16` (Ultra) is rejected by this firmware. The four Linux profiles map to
fan-off (0x0B), low-noise (0x0A), optimized (0x02) and performance (0x15).

## Windows does not control RPM either

- `SamsungEventController.sys` exposes IOCTLs `0x82774000` (4-byte input),
  `0x82774004` (0x15-byte input, `CSFI`) and `0x82774008` (0x100-byte input,
  `CSXI`). The buffer is forwarded to ACPI; there is no fan IOCTL.
- Samsung Settings strings such as `FanMaxTitle`/`FanMaxMode` are the
  high-performance tile, not a separate fan control; no registry value or
  service method sets RPM.

## The one undocumented candidate, tested

ACPI `IMOK(0x0E)` (Intel DTT OEM hook) sends EC `0xEE {0x84, 1}`. A temporary
kernel module invoked it with monitoring:

- ACPI status success, return 1;
- 60 s idle and 40 s load: no change in RPM, profile, PL1 or temperatures.

So `0x84` is not a fan override.

## What remains

Only raw EC register writes (e.g. `0x87`) or a Windows kernel debugger/logic
analyser could reveal an override, with no evidence one exists and no
documented rollback. Not implemented.
