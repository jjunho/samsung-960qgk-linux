# Keyboard backlight automation

The EC exposes the keyboard backlight as a 4-level LED
(`/sys/class/leds/samsung-galaxybook::kbd_backlight`, 0-3, root write). The
hardware shortcut keys already change the level. The two automation options
that Windows adds in Samsung Settings are replicated in userspace:

| Samsung Settings string | Option on Windows |
|---|---|
| `PC_SAMSUNGSETTINGS_KBDBACKLIGHT_TIMEOUT_30S` … `_10M` | turn the backlight off after 30 s / 1 min / 3 min / 5 min / 10 min idle |
| `PC_SAMSUNGSETTINGS_KBDBACKLIGHT_TITLE_IDLEOFF` | enable/disable the idle timeout |
| `PC_SAMSUNGSETTINGS_KBDBACKLIGHT_DESC_ALS` | use the ambient light sensor (`SupportALS` / `get_IdleOnoff`, `IdleTime` in `SamsungSettings.dll`) |

The Windows side only stores those choices in the registry; there is no EC
register for them, so the logic lives in userspace on Linux too.

## Linux implementation

`scripts/samsung-kbd-backlight` (installed to `~/.local/bin` by
`scripts/install-user.sh`, run by the user unit
`samsung-kbd-backlight.service`) is event-driven:

- reading `/sys/class/leds/samsung-galaxybook::kbd_backlight/brightness` on
  `samsung-galaxybook` triggers an ACPI SCAI/SABI BIOS call that fires a
  broadcast SMM SMI across all 22 CPU threads; the daemon therefore reads
  `brightness` only once at startup (and on `SIGUSR1` after manual GUI writes),
  never in a polling loop (verified 0 SMIs at idle via `MSR_SMI_COUNT` and
  `turbostat`);
- hardware `Fn+F9` changes arrive immediately via `POLLPRI` on
  `brightness_hw_changed` (kernel RAM cache, 0 SMIs) and UPower
  `BrightnessChanged` signals on the system D-Bus;
- idle and activity transitions use `org.gnome.Mutter.IdleMonitor`
  `AddIdleWatch` / `AddUserActiveWatch` (`WatchFired` signals, 0 polling);
- ambient light is read from the IIO `als` device (`in_illuminance_raw × scale`,
  0 SMIs) every 3 s only when `als = 1`;
- writes go through the existing privileged helper
  `/usr/local/libexec/samsung-960qgk-set keyboard-backlight N` (polkit rule
  installed by `install.sh`), so the daemon runs unprivileged;
- the last non-zero level set by the user (Fn key or the GUI) is remembered
  in `$XDG_RUNTIME_DIR/samsung-kbd-backlight-<uid>.state` and restored when
  activity returns or the room gets dark again; a manual off is respected;
- ALS uses hysteresis (`als_bright_lux` turns off, `als_dim_lux` turns back
  on) to avoid flicker.

## Configuration

`~/.config/samsung-960qgk/kbd-backlight.conf` (created on first install):

```ini
# Seconds without input before the keyboard backlight turns off (0 disables).
idle_timeout_s = 60
# 1 = turn the backlight off in bright ambient light (ALS), 0 = disabled.
als = 0
als_bright_lux = 200
als_dim_lux = 140
```

`idle_timeout_s = 60` matches Samsung's "1 min" option; the ALS thresholds
are our defaults (Samsung's exact lux thresholds were not in the extracted
files), calibrated against this unit's ALS scale (`0.001`).

```bash
samsung-kbd-backlight --status        # brightness, idle, lux, config, state
samsung-kbd-backlight --once          # one tick (systemd timer/debug)
systemctl --user restart samsung-kbd-backlight.service
```

`tests/kbd-backlight-test.sh` exercises the idle off/restore, manual off,
ALS hysteresis and dry-run against a fake sysfs tree.

Requires the root helper and polkit rule from `sudo ./install.sh`; without
them the daemon logs a missing-helper error and changes nothing.
