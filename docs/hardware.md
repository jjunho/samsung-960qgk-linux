# Hardware and current control level

`NT960QGK-KC71G` — Galaxy Book4 Pro 360, Meteor Lake.

| Component | Detail |
|---|---|
| CPU | Intel Core Ultra 7 155H, 22 threads |
| RAM | 14 GiB |
| GPU | Intel Arc (Meteor Lake), `i915` bound; `xe` also available |
| Storage | Samsung MZVL2512HCJQ-00B, 512 GB, firmware GXA7GK2Q |
| Display | Samsung SDC4187 OLED (`ATNA60CL09-0`), eDP |
| Audio | Realtek ALC298 + 4x MAX98390 (I2C 0x38/0x39/0x3c/0x3d), SOF DSP |
| Camera | Intel IPU6 + OmniVision OV02C10, privacy LED |
| Wireless | Intel AX211 (Wi-Fi 6E + BT 5.3) |
| EC/platform | `samsung_galaxybook` driver, SCAI `SAM0430`, FAN0 `PNP0C0B` |
| Security | TPM 2.0, Thunderbolt 4, fingerprint Egis/LighTuning 1c7a:05a1 |

Control scale: **0** none, **1** read-only, **2** presets/selection,
**3** direct write, **4** closed loop (our controller).

| Subsystem | Level | Interface / limit |
|---|---|---|
| Platform profiles (4 EC curves) | 3 | `/sys/firmware/acpi/platform_profile`; GNOME shows 3 |
| PL1 ceiling | 4 | RAPL MSR + MMIO, DTT ceilings, thermal guard |
| Fan speed | 0 | no `_FSL`; `cooling_device1` writes return `EIO` |
| Fan RPM | 1 | `acpi_fan` hwmon, ACPI levels 0/3500/3810/4420/4730 (hwmon reads ≈3510/3820) |
| Temperatures | 1 | `SNS1-3`, `TCPU`, `x86_pkg_temp`, 10 zones |
| Battery charge limit | 3 | `charge_control_end_threshold` (e.g. 90) |
| USB charging / lid power / block recording | 3 | `/sys/class/firmware-attributes/samsung-galaxybook/` |
| Keyboard backlight | 3 | 0-3; idle/ALS automation via `scripts/samsung-kbd-backlight` |
| Display brightness | 3 | `intel_backlight` |
| ALS / gyro / accel / hinge | 1 | IIO, `iio-sensor-proxy` |
| Audio out | 2 | SOF + ALC298 + MAX98390; DSP via EasyEffects |
| Audio in | 1 | DMIC raw + analog mic |
| Camera | 2 | IPU6/libcamera + relay, privacy LED |
| Fingerprint | 2 | libfprint Egis MoC; no finger enrolled |
| GPU driver | 2 | `i915` (default) or `xe` |
| Wi-Fi / BT | 2 | AX211 |
| TPM / Thunderbolt 4 | 1 | `/dev/tpm0`, TB4 NHI |
| Stylus / touchscreen / touchpad | 1 | Wacom `WCOM0171`, Goodix `GXTP7936`, `IMG4100` |
| EC registers | 1 | `ec_sys` read-only (`0x84` battery, `0x87` fan level) |
| Intel DTT policies | 1/4 | vault readable; our governor replaces the policy |
| OLED DPST / HDR+ / Vision Booster | 0 | Windows uses Intel IGCL + panel configs (`docs/display-re.md`); no Linux interface |
