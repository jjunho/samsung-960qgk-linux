# Power and thermal

## Discovery

- The EC (`samsung_galaxybook` driver) writes **PL1 = 200 W** in the
  performance profile; `constraint_0_max_power_uw` only reports 28 W.
- The kernel exposes `INTC1042:00` (Intel DTT) with `data_vault`, `odvp0..5`
  and `imok`. The vault is an LZMA stream at offset 148 that decompresses to a
  25 KB ESIF `dptf` table (`scripts/extract-dtt.py`).
- The PCU enforces `min(MSR RAPL, MMIO RAPL)`, so writing only MSR is not
  enough to reach a ceiling; both must be set.

## Policy table from this machine's DataVault

| Policy | PL1 min | PL1 max | PL2 | PL4 | PSVT |
|---|---|---|---|---|---|
| High_Perf (plus High_HOT TccOffset) | 23 W | 34 W | — | — | high |
| Op_Auto_Perf | 20 W | 32 W | — | — | optimize |
| Default | 18 W | 28 W | — | — | optimize |
| Quiet | 15 W | 25 W | — | — | quiet |
| Silent | 8 W | 15 W | — | — | silent |
| Inbag | 5 W | 9 W | — | — | inbag |
| Optimize_HT | 18 W | 22 W | 30 W | 40 W | optimize |

The governor uses the maxima per platform profile: silent 15 W, quiet 25 W,
balanced 28 W, performance 34 W. The 34 W value is legal even though
`constraint_0_max_power_uw` says 28 W; DTT itself programs above it.

## Governor algorithm

Every 2 s:

1. read profile, ceiling, `SNS1-3`, `TCPU`, fan RPM and CPU busy from
   `/proc/stat`;
2. reset the working cap to the ceiling on profile change;
3. cut the cap: -6 W at 49 °C or TCPU 96 °C, -3 W at 47 °C, -1 W at 45 °C
   (only while busy or warming);
4. restore +2 W every 4 s when the skin is at or below 44 °C, or while idle
   with the skin at or below 46 °C and not rising;
5. floor 10 W, then write the cap to `intel-rapl:0` and
   `intel-rapl-mmio:0` constraint 0.

A limit lower than the cap set by the EC for its own protection is left alone:
raises are skipped while a rail sits below the last value the governor wrote.
The daemon logs only when the platform profile or the cap changes, so the
journal is not filled by fluctuating sensor readings.

## Measured behaviour

| Scenario | PL1 | SNS1 | TCPU |
|---|---|---|---|
| performance, 44 s full load | 34 -> 20 W (cuts) | 44 -> 46 °C | 47 -> 52 °C |
| performance, after load | back to 34 W | ~45 °C | ~48 °C |
| balanced | up to 28 W | ~45 °C | ~50 °C |
| silent | 15 W | ~44 °C | — |

Before the governor, performance reached 55 °C on the chassis sensor and
96 °C on the package in the same test.

## Tuning

Constants at the top of `scripts/samsung-thermal-guard.sh`:
`CEIL_*`, `CUT_*`, `RESTORE`, `PL1_MIN`.
