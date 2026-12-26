# Samsung Galaxy Book4 Pro 360 (NT960QGK) on Linux

**Galaxy Book** is a GNOME settings app for the Samsung Galaxy Book4 Pro 360
`NT960QGK-KC71G`. It uses controls exposed by Linux. You don't need Windows
files, a firmware update or a BIOS modification to use the app.

The reference laptop runs Ubuntu 26.04 LTS (kernel 7.0) with an Intel Core
Ultra 7 155H, 14 GiB of memory, Intel Arc graphics, Realtek ALC298 audio,
four MAX98390 amplifiers and a Samsung SDC4187 OLED panel. The measurements
and reverse-engineering notes in `docs/` are reference material, not setup steps.

## What is here

| Area | What it does | Status |
|---|---|---|
| `scripts/samsung-thermal-guard.sh` | Userspace DPTF substitute: PL1 ceilings from Samsung's own DTT DataVault, clamped on MSR and MMIO RAPL, lowered when the chassis/CPU get hot | working |
| `sysctl/` + `udev/` | Low-wakeup power tuning (`nmi_watchdog=0`, `dirty_writeback_centisecs=1500`, NVMe PCIe runtime PM `auto`) for deeper idle C-states without sacrificing speed | working |
| `scripts/samsung-mode` | aligns `power-profiles-daemon`/EPP across all 4 EC profiles (including `quiet` and `quiet` → `low-power`), plus fan RPM readout | working |
| `scripts/install-icc.sh` | original Samsung AMOLED ICC profiles (base, AdobeRGB, P3, sRGB, Auto), extracted locally from Windows, attached to the panel via colord | working |
| `scripts/install-user.sh` | per-user display ICC profiles, EasyEffects 8 speaker presets (`easyeffects/output/`), the Galaxy Book GUI entry, the keyboard backlight service, and legacy supervisor cleanup | working |
| `gui/samsung-960qgk-settings` | Adaptive GTK4/libadwaita window (`en`, `pt`, `ko` via GNU gettext `.po` catalogs in `po/`) for battery readings, charge limits, 2×3 energy presets, manual CPU controls, keyboard lighting, system health and an About/diagnostics dialog | working |
| `gui/galaxy_profiles.py` | Optional switching between saved AC and battery settings, with PPD alignment, flock serialization, readback and rollback on failure | working |
| `scripts/samsung-kbd-backlight` | event-driven keyboard backlight automation (`brightness_hw_changed`, UPower, `Mutter.IdleMonitor`, 0 SMIs at idle): idle timeout off (30 s-10 min) and ambient-light (ALS) off, like Samsung Settings (`docs/keyboard-backlight.md`) | working |
| `acpi/` | optional, non-destructive ACPI DSDT + SSDT override fixing `FAN0._FST` (restores `fan1_input` RPM) and `IETM`/DPTF boot errors (`acpi/README.md`) | working |
| `easyeffects/output/` | EasyEffects 8 presets derived from the Windows `144DC892` Dolby DAX3 tuning (`Dynamic`, `Music`, `Warm Bass`) | working |
| `scripts/extract-windows.sh` + `scripts/extract-dtt.py` | extract the Samsung ICC profiles, panel ColorEngine configs, DAX3/APO audio tuning, Samsung Update catalog and the Intel DTT DataVault from this unit's own Windows partition | reference |
| `docs/` | hardware inventory, control matrix, measurements and RE findings | reference |

## Complete setup on a fresh NT960QGK

Use this repository as the main checklist for a Samsung Galaxy Book4 Pro 360
(`NT960QGK`) on Linux. Third-party kernel drivers are kept in their upstream
repositories so they stay up to date with new kernels.

### 1. Kernel drivers (third-party / upstream)

1. **Platform driver (`samsung-galaxybook`)**: already built into Linux 6.15+
   (including Ubuntu 26.04). On older kernels, install
   [joshuagrisham/samsung-galaxybook-extras](https://github.com/joshuagrisham/samsung-galaxybook-extras).
2. **Internal speakers, microphone and webcam (DKMS)**: install the Book4
   (Meteor Lake) fixes from
   [Andycodeman/samsung-galaxy-book-linux-fixes](https://github.com/Andycodeman/samsung-galaxy-book-linux-fixes):
   - **Speakers (4× MAX98390)**: [`speaker-fix/`](https://github.com/Andycodeman/samsung-galaxy-book-linux-fixes/tree/main/speaker-fix)
   - **Internal microphone (SOF DMIC)**: [`mic-fix/`](https://github.com/Andycodeman/samsung-galaxy-book-linux-fixes/tree/main/mic-fix)
   - **Webcam (IPU6 + OV02C10 + camera-relay)**: [`webcam-fix-libcamera/`](https://github.com/Andycodeman/samsung-galaxy-book-linux-fixes/tree/main/webcam-fix-libcamera)

These drivers are independent of the settings app and thermal governor below,
so you can install them before or after step 2.

### 2. Core setup (thermal governor, Galaxy Book GUI, keyboard & audio presets)

Use Ubuntu 26.04 Desktop with GNOME, systemd and the `samsung-galaxybook`
kernel driver. Run these commands from your normal desktop session, not a
root shell.

```bash
sudo apt update
sudo apt install git python3 python3-gi gir1.2-gtk-4.0 gir1.2-adw-1 \
  pkexec polkitd power-profiles-daemon desktop-file-utils kmod
git clone -b master https://github.com/jjunho/samsung-960qgk-linux.git
cd samsung-960qgk-linux
sudo ./install.sh
./scripts/install-user.sh
./verify.sh
```

The system installer checks for an `NT960QGK*` board, installs the CLI,
privileged helper and polkit rule, and **starts the thermal governor**.
The user installer adds the launcher, starts the keyboard and power profile
services, and copies the EasyEffects presets. Automatic power switching is
off until you enable it. Open **Galaxy Book** from the GNOME app grid or
run `~/.local/bin/samsung-960qgk-settings`.

For an update, close the app, run `git pull --ff-only` from `master`, then
repeat the two install commands and `./verify.sh`. This preserves your
keyboard and power settings. The installer replaces the bundled EasyEffects
preset files, so save any edits under different names.

### 3. Optional ACPI override (fan RPM readout & clean DPTF boot)

Stock `NT960QGK` firmware (`SECCSD` / `LH43STAR`) ships with three ACPI bugs
that break `fan1_input` (`Input/output error`) and emit `IETM`/`_FST` errors
at boot. The opt-in override under [`acpi/`](acpi/README.md) fixes them without
touching the BIOS or your default boot entry:

```bash
sudo apt install acpica-tools cpio
./acpi/install.sh
```

Reboot into the separate **`Ubuntu (TEST - ACPI fan override)`** GRUB
entry, confirm with `./acpi/scripts/verify.sh`, and then optionally promote it
to your default boot path (so it survives future kernel updates) with
`sudo ./acpi/scripts/04-install-default.sh`. See [`acpi/README.md`](acpi/README.md)
for details and rollback.

### Optional desktop integrations

Samsung colour profiles are local files. If absent, the installer skips them.
To add them later, install `colord`, supply your own [vendor data](#vendor-data)
and run `./scripts/install-icc.sh` as the desktop user.

For audio EQ/loudness on top of the `max98390-hda` speaker driver, install
`easyeffects` and `pulseaudio-utils` (`pactl`). The bundled EasyEffects 8
presets are copied automatically by `./scripts/install-user.sh`; see
[docs/audio.md](docs/audio.md) for autoload setup.

EasyEffects 8 already sends every output stream to its virtual sink
("Process all outputs", enabled by default in Preferences). The default sink
must therefore stay the hardware output: that is the device GNOME's volume
slider and media keys control. Do **not** set `easyeffects_sink` as the default
— the GNOME mixer cannot drive a port-less virtual sink, so the volume keys
stop working. The EasyEffects sink volume is a second gain stage; set it to
100% once if you want the desktop slider to cover the full range.

### Uninstall

Close Galaxy Book and run `sudo ./uninstall.sh` from the same user's GNOME
session. It disables the two user services and the thermal governor, removes
the launcher, helper, rule and CLI, then asks the platform driver to restore
its own power limits by rewriting the current profile. Running directly as
root without a desktop user removes only the system components.

Uninstalling does not reset your charge limit, CPU settings or system switches.
It keeps `~/.config/samsung-960qgk/`, EasyEffects presets and colour profiles
for reuse. It does not uninstall distribution packages.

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
samsung-mode quiet  # or: silent, balanced, performance
journalctl -u samsung-thermal-guard -f
```

## Settings GUI

The interface follows your system locale (`en`, `pt`, and `ko` via standard
GNU gettext `.po` files in `po/`, with English as fallback) and adapts cleanly
to any window size (switching between a header bar `ViewSwitcher` on wide
windows and a bottom `ViewSwitcherBar` on narrow windows via `Adw.Breakpoint`
+ `Adw.Clamp`). Use the four tabs:

- **Battery**: choose a charge limit (80%, 85%, 90% or 100%). Check charge,
  status, cycle count, charging power or battery draw, and estimated runtime
  while discharging. Under **Capacity**, compare design capacity
  and current full capacity in mAh. Health is the full-to-design ratio capped
  at 100%. Estimated wear is the remainder. Neither depends on the charge
  limit. A reading above design capacity is shown without implying negative wear.
- **Performance**: live cards for CPU temperature, average frequency, fan RPM
  and active PL1 limit (4 columns wide, 2×2 narrow). Switch immediately between
  **Economy**, **Balanced** and **Performance** for the current power source
  (battery or AC) in one click; the hardware `Fn+F11` hotkey also stays in sync
  with the window. Configure automatic AC/battery switching, open
  **Customize all 6 presets** to edit or reset all six presets, or expand
  **Advanced manual controls** for direct EC profile, Turbo Boost and CPU
  percentage controls with session undo.
- **Keyboard**: change brightness immediately. Choose an idle timeout and
  whether to turn off the backlight in bright rooms. **Apply** saves these
  two settings and restarts only the keyboard service. The ambient light
  reading is in lux. See [keyboard automation](#keyboard-backlight-automation)
  for custom light thresholds.
- **System**: check the model, OS, kernel, hardware switches (turn on when the
  lid opens, block microphone recording, USB charging while off) and live
  power-tuning status (PL1, NVMe runtime PM, NMI watchdog).

The header bar primary menu (`F10`) opens the native **About Galaxy Book**
dialog (`Adw.AboutDialog`) with version, repository links, license and live
troubleshooting diagnostics.

Live power, CPU and fan readings refresh every two seconds. Missing
controls are disabled. If a write fails, the dialog shows the full error,
with selectable text and scrolling for long messages.

The app reads sysfs directly. It aligns `powerprofilesctl` first and uses
`pkexec` via the root-owned, input-validating helper
`/usr/local/libexec/samsung-960qgk-set` whenever the EC profile differs (such
as `quiet` or `quiet` → `low-power`) and for device-specific writes, authorized
without a password prompt by the polkit rule for the active local user.

### Six calibrated power presets (2 × 3: Battery / AC)

Under **Performance**, choose **Economy**, **Balanced** or **Performance**
to apply the calibrated preset for the current power source, or enable
**Switch on AC and battery changes** to switch automatically. Open
**Customize all 6 presets** to customize any preset or restore defaults:

| Source | Preset | Mode (PL1) | Turbo Boost | CPU range |
|---|---|---|---|---|
| Battery | Economy | Low-power (15 W, fan off) | On | 8–55% |
| Battery | Balanced *(default)* | Low-power (15 W, fan off) | On | 8–70% |
| Battery | Performance | Balanced (28 W) | On | 8–85% |
| AC | Economy | Quiet (25 W) | On | 8–75% |
| AC | Balanced *(default)* | Balanced (28 W) | On | 8–100% |
| AC | Performance | Performance (34 W) | On | 10–100% |

Why Turbo stays **On** on battery: on the Core Ultra 7 155H, disabling Turbo
locks P-cores at 1.4 GHz and E-cores at 0.9 GHz, hurting both responsiveness
and race-to-idle. Capping `max_perf_pct` at 55–70% under the 15 W `low-power`
ceiling stays at the voltage/frequency efficiency knee.

For extra battery life without sacrificing CPU speed: enable **Variable Refresh
Rate** (48–120 Hz on the `SDC4187` OLED panel) in GNOME Settings → Displays,
avoid disabling `i915` Panel Self Refresh (`i915.enable_psr=0`) unless your
kernel flickers, and keep EasyEffects on `Flat (Bypass)` when using headphones.
Details: [docs/power-thermal.md](docs/power-thermal.md).

The user service checks the power source every two seconds. It applies the
configured preset after two consistent readings at login, when enabled, after
a power source change or when you edit the active preset. Manual changes
persist between those events. The presets live in
`~/.config/samsung-960qgk/power-profiles.json` (legacy v1 configs migrate
automatically). For diagnostics, run `journalctl --user -u samsung-power-profiles`.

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
./tests/gui-set-test.sh         # privileged sysfs writer and samsung-mode against a fake tree
./tests/kbd-backlight-test.sh   # keyboard backlight automation against a fake tree
python3 -B tests/test_profiles.py -v
python3 -B tests/test_i18n.py -v
python3 -B tests/test_cpu.py -v
python3 -B tests/test_acpi_patch.py -v
./tests/ubuntu-test.sh          # disposable Ubuntu 26.04 container (requires Docker)
./verify.sh                     # read-only checks on the installed laptop
```

GitHub Actions runs ShellCheck, Python compilation and the regression tests.
The Ubuntu job uses the distribution packages, no vendor data, a simulated
sysfs tree and a stand-in for systemd. It tests installation, reinstallation,
settings preservation, the GTK window under Xvfb, and removal. It does not
emulate physical sensors or confirm real GNOME login or polkit authorization.

Run `./verify.sh` as your desktop user to check the board, power limits,
governor, CLI, helper, desktop files and user services. It also flags a
virtual default audio output and checks colord when Samsung profiles have
been installed. A missing EasyEffects sink by itself is only a warning.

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
