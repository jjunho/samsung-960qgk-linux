# Display colour (Samsung ColorEngine)

Windows applies a per-panel ICC profile through Samsung ColorEngine. Linux has
no vendor profiles, so the panel renders unmanaged. The profiles were
extracted from this machine's Windows partition:

| File | Description |
|---|---|
| `SDC4187.icm` | Samsung AMOLED Profile (ColorEngine default) |
| `SDC4187A.icm` | Samsung AMOLED AdobeRGB Profile |
| `SDC4187P.icm` | Samsung AMOLED P3 Profile |
| `SDC4187S.icm` | Samsung AMOLED sRGB Profile |
| `SDC4187Settings.icm` | Samsung Settings Auto mode |

The profiles are not distributed with this repository. Extract them from your
own unit's Windows partition with `scripts/extract-windows.sh <windows-mount>`;
they land in `vendor/samsung/icc/` (ignored by git).

## Install

```bash
./scripts/install-icc.sh
```

It copies the profiles to `~/.local/share/color/icc/samsung`, imports them
through colord and attaches all five to the internal panel, setting
`SDC4187.icm` as default.

Switch modes in GNOME Settings -> Color, or:

```bash
colormgr device-make-profile-default <device> <icc-id>
```

## Limits

- No DPST (panel self-refresh power saving) interface in Linux.
- No HDR+ / Vision Booster / Black Equalizer equivalent.
- ICC is applied by the compositor through colord; verify with
  `colormgr device-get-default-profile`.
