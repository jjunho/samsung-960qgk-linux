# Display colour, DPST, HDR+ and Vision Booster (RE notes)

Findings from this unit's own Windows partition (`nvme0n1p3`, mounted
read-only). The machine is a Galaxy Book4 Pro 360 `NT960QGK-KC71G` with the
Samsung `ATNA60CL09` / `SDC4187` OLED panel, same panel key (`ATNA60CL09-`)
used by Samsung's Windows colour configuration.

## Windows pieces

| Path (on the Windows partition) | Role |
|---|---|
| `Program Files/Samsung/ColorEngine/ColorEngine.exe` (5.9.10.0) | colour modes, DPST, HDR+, tone curves, LACE; logs to `C:\ProgramData\ColorMode\log.txt` |
| `Program Files/Samsung/ColorEngine/SetParam3264.exe` | registers the `ColorEngine`, `ColorSettings`, `DisplaySupporter` scheduled tasks |
| `Program Files/Samsung/ColorEngine/SamsungColorEngineService.exe` | service wrapper |
| `Program Files/WindowsApps/…SamsungSettings1.5…/Extensions/ScreenMode.exe` | Settings → Display backend; calls `ColorIntel.dll` / `ColorNvidia.dll` |
| `…/Extensions/ColorIntel.dll` | Intel side; wraps Intel IGCL (`ctl*` exports) |
| `Windows/System32/ControlLib.dll` + Intel driver store `IntelControlLib.dll` | Intel Graphics Control Library (`ctl*`) |
| `ProgramData/ColorMode/CeData/IntelConfigs*.ini`, `IntelColorMode.ini`, `IntelColorToneCurve.ini` | per-panel tables (panel key `ATNA60CL09-`) |
| `Windows/System32/spool/drivers/color/SDC4187*.icm` | 5 ICC profiles (already extracted by `extract-windows.sh`) |

Extracted per-panel files land in `vendor/samsung/display/` (gitignored).
Runtime `DisplayProfile.xml`/tasks are just logon glue.

## Mechanisms observed

`ColorIntel.dll` exports the Intel IGCL entry points it uses, including
`ctlAUXAccess`, `ctlPanelDescriptorAccess`, `ctlSetPowerOptimizationSetting`
(DPST), `ctlGetPowerOptimizationCaps`, `ctlGetLACEConfig` /
`ctlSetLACEConfig`, `ctlPixelTransformationGetConfig` /
`ctlPixelTransformationSetConfig` (1D LUT / 3x3 matrix blocks),
`ctlSoftwarePSR`, `ctlCheckDriverVersion`. `ScreenMode.exe`/`ColorEngine.exe`
strings list the operations: `check: ctlSetPowerOptimizationSetting(DPST)`,
`check: ctlGetLACEConfig()`, `check: GetDPST()`, `Check: WriteDPAuxData()`,
`Check: ReadDPAuxData()`, `Check: WriteDPAuxDataEx()`,
`Check: ctlPanelDescriptorAccess()`, `check DisplayHDR`,
`BlackEqualizerLevel`.

So the Windows stack is:

1. **Samsung colour modes** (Standard, Natural, Photo/Dynamic, AMOLED Native,
   Reading/E-Book, AdobeRGB, P3, sRGB): ICC profile per mode plus optional
   tone curve from `IntelColorToneCurve.ini`.
2. **Tone/gamma correction**: 1D LUTs + 3x3 colour matrices pushed through
   Intel IGCL pixel transformation; matrices for `CSC_ADAPT_DISPLAY`,
   `CSC_VIDEO_GALLERY`, `CSC_NATURAL` are in `IntelConfigsV4.ini`.
3. **DPST**: Intel GPU power saving, enabled through
   `ctlSetPowerOptimizationSetting(DPST)`; `[OPTION_DPST] ATNA60CL09- =
   SUPPORT`.
4. **HDR+**: panel entry `[HDRPLUS2]` (LNL) and `[HDRPLUS]` (ADL) in
   `IntelConfigsV4.ini`; `[DISPLAY_HDR_CERTIFICATION] = 1/SDC4187`;
   `[STREAM_HDR_VIDEO_LUMINANCE] = 440/440`. The UI toggle is
   `SamsungSettings.Views.Contents.HdrPlus`.
5. **Vision Booster**: `SamsungSettings.Views.Contents.VisionBooster`; the
   ambient-light thresholds in `IntelConfigsV4.ini` (`[OUTDOOR_DARKROOM_TH]`,
   `[ADAPT_DISPLAY]`) and ALS readings drive mode changes through the same
   ScreenMode/ColorEngine path.
6. **Black Equalizer**: exposed by `ScreenMode.exe` only for the NVIDIA
   backend (`ColorNvidia.dll`); irrelevant for this Intel-only unit.
7. **DP AUX**: `ReadDPAuxData`/`WriteDPAuxData` talk to the panel over the
   eDP AUX channel (EDID/panel descriptor and Samsung panel commands).

## Per-panel values (`ATNA60CL09-`)

| Section | Value |
|---|---|
| `[ONOFF]` (IntelConfigs.ini) | `0/1/1/0/1/1/0/1/0/1` (F,R,V,S,P,G,A,O,I,C) |
| `[OPTION_DPST]` / `[OPTION_COLORTONE]` / `[AMOLED_DISPLAY]` | `SUPPORT` |
| `[HDRPLUS2]` (LNL) | `0/50 /1/-4/10/10/0/10/10 /1 /1/0/0/ 130/180/180/130/180/160` |
| `[HDRPLUS]` (ADL) | `0/8 /1/-4/10/25/0/20/10 /1 /1/0/0/ 130/180/180/130/180/160` |
| `[STREAM_HDR_VIDEO_LUMINANCE]` | `440/440` |
| `[CSC_ADAPT_DISPLAY]` | `1/10000/0/0/0/10000/0/0/0/10000 /0/0` |
| `[CSC_VIDEO_GALLERY]` | `1/8847/911/242/55/9833/113/57/106/9837 /1/10` |
| `[CSC_NATURAL]` | `1/7233/2489/278/468/9472/59/255/776/8969 /0/0` |
| `IntelColorMode.ini` modes (`STANDARD`, `MOVIE`, `VIVID`, `NATURAL`) | identical parameters for this panel: `0/0/0/50/50/50/100/100/100/0/0/A/34/N/N/N/ATNA60CL09-/ 0/0/0/0 /0/0/0/ N/0/ 0/0/0/0/ 0/0/0/ 0/0/0/Y` |
| `IntelColorToneCurve.ini` | `MODE_STANDARD` identity RGB curves; `MODE_MOVIE`/`VIVID`/`NATURAL` share one non-identity 3×256 curve set |

The five ICC profiles (`SDC4187*`) are the only profile files shipped; the
remaining modes are produced dynamically by ColorEngine (tone curves/IGCL),
not by extra `.icm` files.

## Linux side and limits

- **Done**: original panel ICC profiles installed through colord
  (`scripts/install-icc.sh`); GNOME switches them as profiles.
- **Kernel**: `i915`/`xe` expose gamma/CTM via DRM, but there is no
  userspace Intel IGCL on Linux and no `dpst`/`lace` module parameter or
  sysfs control in this kernel (`/sys/module/i915/parameters` has none).
- **DP AUX**: `/dev/drm_dp_aux0..2` exist (root-only), so the panel channel
  is reachable in principle, but the Samsung AUX payloads were not recovered
  from the binaries yet; writing guessed panel commands is not worth the
  brick risk.
- Therefore DPST / HDR+ / Vision Booster / LACE cannot be toggled from
  userspace today. The paths forward are (a) a kernel patch exposing Intel
  DPST/LACE or the panel AUX sequences, or (b) translating the 1D LUT +
  matrix + tone-curve parts to DRM colour management properties.

Re-running the extraction after a Windows update:

```bash
udisksctl mount -b /dev/nvme0n1p3 --options ro
scripts/extract-windows.sh /run/media/$USER/<uuid>
udisksctl unmount -b /dev/nvme0n1p3
```
