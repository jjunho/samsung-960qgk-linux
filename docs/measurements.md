# Raw measurements

All runs with `stress-ng --cpu 0` (22 threads), ambient ~24 °C, governor
active unless stated. `SNS1` is the chassis sensor that tracks the CPU side.

## Before the governor

| Profile | PL1 (MSR) | SNS1 @5 s | SNS1 @25 s | TCPU peak |
|---|---|---|---|---|
| balanced | 20 W | 36 °C | 46 °C | 89 °C |
| performance (EC value) | 200 W | 49 °C | 55 °C | 96 °C |

## Static clamp at 28 W (first fix)

| Scenario | PL1 | SNS1 @5 s | SNS1 @25 s | TCPU |
|---|---|---|---|---|
| performance, cold start | 28 W | 38 °C | 53 °C | 96 °C |
| performance, hot start | 28 W | 44 °C | 47 °C | 53–58 °C |

## Governor with DTT ceilings (final)

| Scenario | PL1 | SNS1 | TCPU | RPM |
|---|---|---|---|---|
| performance, 44 s load | 34 -> 20 W | 44 -> 46 °C | 47 -> 52 °C | 0 |
| performance, recovery | 20 -> 34 W | 45 °C | ~48 °C | 0 |
| balanced, idle | 28 W ceiling | 45 °C | 48 °C | 0 |
| silent | 15 W | 44 °C | — | 0 |

## Fan behaviour

| Observation | Value |
|---|---|
| Idle, balanced | 0 RPM |
| First ramp under load | after ~15–20 s |
| Levels seen (hwmon) | 3510, 3820 RPM |
| ACPI levels | 3500 / 3810 / 4420 / 4730 RPM |

## Audio

- EasyEffects sink in path confirmed:
  `easyeffects_sink -> ee_soe_filter -> ... -> Speaker`.
- MAX98390 probes: `2-0039`, `2-003c`, `2-003d` plus `i2c-MAX98390:00` (0x38).
- SOF firmware 2.14.1.1, 2 DMICs detected.

## Display

- colord device: `xrandr_Samsung_Display_Corp__0x4187_...`
- 5 Samsung profiles attached; default `Samsung AMOLED Profile`.
