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
5. floor 10 W, then write the cap to each RAPL rail independently:
   `intel-rapl:0` and `intel-rapl-mmio:0` constraint 0.

A rail below the last value the governor wrote was lowered by the EC for its
own protection; it is never raised, even when the other rail is lowered by a
cut. The last written values are kept in `/run/samsung-thermal-guard/state`, so
a service restart does not confuse its own cut with an EC limit; on a cold
start (no state file) the governor clamps to the profile ceiling, and yields to
the EC if it lowers a rail again. The daemon logs only when the platform
profile or the cap changes, so the journal is not filled by fluctuating sensor
readings.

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
`CEIL_*`, `CUT_*`, `RESTORE`, `PL1_MIN`. `STATE_FILE` overrides the path of the
last-written state file (the tests point it inside their fake sysfs tree).

## Battery vs performance sweet spot (Core Ultra 7 155H)

Measured `cpufreq` limits on the `NT960QGK` Meteor Lake 155H:

| Core type | Base (`no_turbo=1`) | Max (`no_turbo=0`) | 70% cap |
|---|---|---|---|
| P-cores (`policy0..11`) | 1.4 GHz | 4.5 GHz | ~3.15 GHz |
| E-cores (`policy12..19`) | 0.9 GHz | 3.8 GHz | ~2.65 GHz |
| LP-E cores (`policy20..21`) | 0.7 GHz | 2.5 GHz | ~1.75 GHz |

Disabling Turbo Boost on battery (`no_turbo=1`) caps the CPU to 0.7–1.4 GHz,
which degrades UI responsiveness and prevents quick race-to-idle. The default
battery preset in `gui/galaxy_profiles.py` therefore pairs `low-power` (15 W
PL1 ceiling + `power-saver` EPP) with **Turbo on** and `max_perf_pct = 70%`.

In addition, `install.sh` installs reversible idle-wakeup tuning that does not
throttle active workloads:

- `sysctl/90-samsung-960qgk-power.conf`: `kernel.nmi_watchdog = 0` and
  `vm.dirty_writeback_centisecs = 1500`.
- `udev/80-samsung-960qgk-power.rules`: PCIe runtime PM (`auto`) for NVMe
  controllers (`0x010802`, Samsung PM9A1) so the SoC can reach deeper Package
  C-states while idle.

### Display & audio battery notes

- **OLED Variable Refresh Rate (VRR)**: the `SDC4187` panel exposes native VRR
  modes (`+vrr`, 48–120 Hz) on GNOME Wayland rather than a fixed 60 Hz mode;
  enabling VRR in GNOME Settings → Displays drops refresh power while idle
  while keeping 120 Hz during motion.
- **Panel Self Refresh (`i915.enable_psr`)**: forcing `i915.enable_psr=0` on
  the kernel command line keeps the display link active and can add ~1–2.5 W
  at idle; removing it enables PSR2 with selective fetch (`SLEEP` state
  verified in `i915_edp_psr_status`). Only keep `i915.enable_psr=0` if your
  kernel triggers panel flicker without it.
- **HDR vs SDR**: enabling HDR in GNOME Settings pins `intel_backlight` at max
  and dims SDR content in the compositor colour pipeline, adding GPU overhead
  on battery; disable HDR when not viewing HDR content.
- **Keyboard backlight SMI avoidance**: `scripts/samsung-kbd-backlight` is
  event-driven (`brightness_hw_changed` + `Mutter.IdleMonitor`) because polling
  `kbd_backlight/brightness` triggers a broadcast SMI across all CPU threads.
- **EasyEffects DSP**: the full Dolby chain uses continuous CPU when streams
  are active; switch to `Flat (Bypass)` on headphones or when maximizing
  battery runtime.
