# Samsung Galaxy Book4 Pro 360 (NT960QGK) on Linux

Linux fixes and reverse-engineering notes for the Samsung Galaxy Book4 Pro 360
`NT960QGK-KC71G` (Intel Core Ultra 7 155H, Meteor Lake, 14 GiB, Intel Arc,
Realtek ALC298 + 4x MAX98390, Samsung SDC4187 OLED). Verified on Ubuntu 26.04,
kernel 7.0.0-38.

The goal is not to replace the distribution packages: it is to keep the
device-specific pieces that Samsung ships only for Windows in one reproducible
place.

## What is here

| Area | What it does | Status |
|---|---|---|
| `scripts/samsung-thermal-guard.sh` | Userspace DPTF substitute: PL1 ceilings from Samsung's own DTT DataVault, clamped on MSR and MMIO RAPL, lowered when the chassis/CPU get hot | working |
| `scripts/samsung-mode` | exposes the 4th EC profile (`quiet`) that GNOME/power-profiles-daemon hide, plus fan RPM readout | working |
| `scripts/install-icc.sh` | original Samsung AMOLED ICC profiles (base, AdobeRGB, P3, sRGB, Auto), extracted locally from Windows, attached to the panel via colord | working |
| `scripts/install-user.sh` | per-user display ICC profiles, EasyEffects 8 speaker presets (`easyeffects/output/`), the Galaxy Book GUI entry, the keyboard backlight service, and legacy supervisor cleanup | working |
| `gui/samsung-960qgk-settings` | small GTK4/libadwaita window (battery charge limit, 4 EC profiles, keyboard backlight, firmware attributes) with a GNOME app-grid entry; writes go through the root-owned `samsung-960qgk-set` helper allowed by a polkit rule | working |
| `scripts/samsung-kbd-backlight` | keyboard backlight automation: idle timeout off (30 s-10 min) and ambient-light (ALS) off, like Samsung Settings (`docs/keyboard-backlight.md`) | working |
| `easyeffects/output/` | EasyEffects 8 presets derived from the Windows `144DC892` Dolby DAX3 tuning (`Dynamic`, `Music`, `Warm Bass`) | working |
| `scripts/extract-windows.sh` + `scripts/extract-dtt.py` | extract the Samsung ICC profiles, panel ColorEngine configs, DAX3/APO audio tuning, Samsung Update catalog and the Intel DTT DataVault from this unit's own Windows partition | reference |
| `docs/` | hardware inventory, control matrix, measurements and RE findings | reference |

Audio and camera already work through upstream kernels plus the community
DKMS packages this machine needs; see [docs/audio.md](docs/audio.md).

## Quick start (fresh distribution)

Prerequisites (Ubuntu 26.04 or a distro with kernel >= 7.0 and the
`samsung-galaxybook` platform driver):

```bash
sudo apt install power-profiles-daemon colord python3 easyeffects iio-sensor-proxy
```

Speaker amps (MAX98390) and the IPU6 camera need the community DKMS fixes:

- https://github.com/Andycodeman/samsung-galaxy-book-linux-fixes

Install this project:

```bash
git clone https://github.com/jjunho/samsung-960qgk-linux ~/samsung-960qgk-linux
cd ~/samsung-960qgk-linux
sudo ./install.sh            # thermal governor + samsung-mode (NT960QGK only)
./scripts/install-user.sh    # ICC profiles, EasyEffects presets & cleanup
./verify.sh
```

`install.sh` refuses to install on a board that is not `NT960QGK*`; set
`FORCE=1` only if you know the sysfs paths and DTT ceilings apply.

EasyEffects 8 already sends every output stream to its virtual sink
("Process all outputs", enabled by default in Preferences). The default sink
must therefore stay the hardware output: that is the device GNOME's volume
slider and media keys control. Do **not** set `easyeffects_sink` as the default
— the GNOME mixer cannot drive a port-less virtual sink, so the volume keys
stop working. The EasyEffects sink volume is a second gain stage; set it to
100% once if you want the desktop slider to cover the full range.

`install.sh` and `install-user.sh` are idempotent. `uninstall.sh` removes the
service, the CLI and any legacy per-user audio supervisor, hands PL1 back to
the EC and leaves colord profiles alone. `verify.sh` exits non-zero when the
model, the governor service or CLI, a virtual sink set as the default output,
or the display profile is missing.

## Thermal governor

The EC programs PL1 = 200 W in the performance profile and the Linux kernel
applies no skin-temperature policy for this model. The governor:

1. clamps PL1 to Samsung's DTT ceilings on **both** RAPL interfaces
   (the PCU enforces `min(MSR, MMIO)`): `low-power` 15 W, `quiet` 25 W,
   `balanced` 28 W, `performance` 34 W;
2. decreases the ceiling when `SNS1..SNS3` reach 45/47/49 °C or the package
   reaches 96 °C;
3. restores it (+2 W / 4 s) when the chassis is at or below 44 °C, or idle at
   or below 46 °C and not warming.

Each RAPL rail is written independently: a rail the EC lowered for its own
protection is never raised, even while the other rail is lowered by a cut.
The governor records the values it wrote in `/run/samsung-thermal-guard/state`,
so a restart can tell its own cut from an EC limit. On a cold start it clamps
to the profile ceiling; if the EC lowers a rail again, the governor yields.

Measurements, policy table and rationale: [docs/power-thermal.md](docs/power-thermal.md).

```bash
samsung-mode status
samsung-mode performance|balanced|quiet|silent
journalctl -u samsung-thermal-guard -f
```

## Settings GUI

`scripts/install-user.sh` installs the `Galaxy Book` launcher in the GNOME app
grid (Settings category). It exposes the battery charge limit
(`charge_control_end_threshold`), the four EC profiles (including `quiet`),
the keyboard backlight (0-3) and the Samsung firmware attributes
(`power_on_lid_open`, `block_recording`, `usb_charging`). Writes go through
`pkexec` against the root-owned helper `/usr/local/libexec/samsung-960qgk-set`;
`install.sh` installs it with the polkit rule that lets the active local user
run it without a password prompt.

## Keyboard backlight automation

`scripts/install-user.sh` installs `samsung-kbd-backlight` and its user unit
`systemd/samsung-kbd-backlight.service`. It reproduces the Samsung Settings
options: turn the keyboard backlight off after an idle timeout (default 60 s)
and, optionally, in bright light using the ALS. Configuration lives in
`~/.config/samsung-960qgk/kbd-backlight.conf`. Details:
[docs/keyboard-backlight.md](docs/keyboard-backlight.md).

## Display colour

The Windows `ColorEngine` applies `SDC4187*.icm` profiles that are not shipped
by any Linux package. They were extracted from this machine's Windows
partition and are attached to the internal panel through colord. Switch modes
in GNOME Settings -> Color. See [docs/display-color.md](docs/display-color.md).

## Checks

```bash
./tests/thermal-guard-test.sh   # governor against a fake sysfs tree
./tests/gui-set-test.sh         # privileged sysfs writer against a fake tree
./tests/kbd-backlight-test.sh   # keyboard backlight automation against a fake tree
./verify.sh
```

CI runs shellcheck, the Python syntax check and the three test suites.

## Reverse-engineering notes

- Fans: the EC is autonomous, there is no `_FSL`, no driver IOCTL and the
  `IMOK(0x0E)` EC command does not change fan speed. Linux reads RPM and can
  select the four EC fan curves only. [docs/fans.md](docs/fans.md)
- Windows-only gaps (DTT, ColorEngine DPST/HDR+, Dolby APO/DSM, Samsung
  Update): [docs/windows-gaps.md](docs/windows-gaps.md)
- Display RE (DPST/HDR+/Vision Booster, Intel IGCL, panel configs):
  [docs/display-re.md](docs/display-re.md)
- Keyboard backlight idle/ALS automation: [docs/keyboard-backlight.md](docs/keyboard-backlight.md)
- Firmware update catalog findings: [docs/firmware-updates.md](docs/firmware-updates.md)
- Raw measurements from the sessions: [docs/measurements.md](docs/measurements.md)

## Vendor data

The display profiles and the DTT DataVault are machine-specific Samsung/Intel
data. They are **not** part of this repository: the files stay on the machine
that owns them and are ignored by git.

To recreate them on your own unit, mount its Windows partition read-only and
run the extractor:

```bash
udisksctl mount -b /dev/nvme0n1pX --options ro
sudo ./scripts/extract-windows.sh /path/to/windows/mount
```

It copies `Windows/System32/spool/drivers/color/SDC4187*.icm` into
`vendor/samsung/icc/`, the ColorEngine panel configs (`IntelConfigs*.ini`,
`IntelColorMode.ini`, `IntelColorToneCurve.ini`) into
`vendor/samsung/display/`, the DAX3 XML and Realtek APO extension tuning into
`vendor/samsung/audio/`, the Samsung Update catalog JSON into
`vendor/samsung/update/`, and dumps the Intel DTT DataVault of this model into
`vendor/samsung/dtt/`, then decompresses the ESIF `dptf` table. The profiles
feed `scripts/install-icc.sh`; the DTT table is the evidence for the PL1
ceilings in `scripts/samsung-thermal-guard.sh`.

The files remain Samsung/Intel property; do not redistribute them.

## License

Code and documentation: MIT (see `LICENSE`). Vendor data referenced by the
scripts is not part of this repository and is not licensed here.
