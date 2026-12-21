# Audio

## Stack on this machine

- Intel SOF (`sof-hda-dsp`, IPC4, topology `sof-hda-generic-2ch.tplg`).
- Realtek ALC298 codec.
- Four MAX98390 I2C amplifiers (woofers 0x38/0x39, tweeters 0x3c/0x3d) with an
  out-of-tree HDA side-codec driver (`max98390-hda` DKMS from
  Andycodeman/samsung-galaxy-book-linux-fixes).
- Dual DMIC exposed by SOF (`DMIC Raw` capture).

The amplifiers use the DSM firmware shipped by the community driver, which was
extracted from a Google Redrix Chromebook (same MAX98390 hardware), plus a
3 kHz high-pass for the tweeters.

## What Windows does differently

- Realtek APO + Samsung extension APO + Dolby DAX3 (`DolbyEnable=1`) apply
  speaker EQ, crossover, limiter and speaker protection.
- `MaximExtension.inf`, section `[IntcAzAudModel_144DC892_AddReg]`, defines
  254 `SSTPPCfg\...\SPK\EFX` registry parameters (two channels, identical
  values) that `MaximAudioService64.exe` reads (`ReadDSMparam`). These are
  protection/EFX parameters; they are not the DSP tuning blob.
- The Samsung DSM itself was not found statically in the DriverStore. Exact
  parity would need a dynamic Windows trace or decompiling
  `RtkIntU642.dll` (10 MB).

### Extracted Windows audio data (`vendor/samsung/audio/`, gitignored)

`scripts/extract-windows.sh` now also pulls the reference data from the
Windows partition:

- `DEV_0298_SUBSYS_144DC892_PCI_SUBSYS_C892144D.xml` from
  `DriverStore/FileRepository/dax3_ext_rtk.inf_amd64_*/` — the Dolby DAX3
  tuning XML used to build the bundled EasyEffects presets;
- `apot/` from `hdx_samsungext_apot_g5_nb-80_st_omni-on-on_1.*` — Realtek
  APO extension tuning that matches this unit's codec
  (`INTELAUDIO\FUNC_01&VEN_10EC&DEV_0298&SUBSYS_144DC892`):
  `gen5pkey_samsung_nb-80.mdat` (180 KB), `gen5CapCond_samsung_st_omni-on-on.cond`,
  `gen5RenCond_samsung_off.cond` and the INF. The INF registers them under
  `APOTunings` (TuningVersion 213). Sibling DriverStore packages carry `.rbin`
  variants (`NNAEC.rbin`, `UBD_AA38_85.rbin`, `netstate2_spkrverf.rbin`). The
  binary `.mdat`/`.cond` format has not been decoded yet; they are the
  closest thing to Samsung's speaker protection/tuning data available on this
  partition;
- `MaximExtension.inf` (DriverStore `maximextension.inf_64*`) keeps the
  `[IntcAzAudModel_144DC892_AddReg]` EFX parameters documented above.

None of these is a standalone DSP firmware blob.

## Sink selection and volume control

EasyEffects keeps every output stream on its virtual sink: with **Process all
outputs** enabled (Preferences, on by default in EasyEffects 8) it retargets
both existing and new streams to `easyeffects_sink`, regardless of the default
sink. Verified with a silent test stream: `paplay -> Easy Effects Sink ->
ee_soe_filter -> ... -> Speaker`.

The default sink must stay the hardware output
(`...HiFi__Speaker__sink`). GNOME's volume slider and media keys act on the
default sink through GVC, which cannot drive a port-less virtual sink (it logs
`gvc_mixer_stream_get_port: assertion 'stream->priv->ports != NULL' failed`).
An earlier version of this repository shipped `samsung-audio-route.service` to
force `easyeffects_sink` as the default; that made the volume jump between the
two sinks and was removed. `scripts/install-user.sh` disables and removes the
unit if it finds it.

Do not pass the PulseAudio index printed by `pactl` to `wpctl set-default`: the
PipeWire node ids differ (`wpctl status -n` lists names and ids). Select the
output in GNOME Settings, or use `pactl set-default-sink <name>`.

The EasyEffects sink volume is a second gain stage after the hardware volume.
Set it once to the loudest level you want
(`pactl set-sink-volume easyeffects_sink 100%`) and use the desktop slider
below that; leaving it lower caps the maximum output.

The SOF DSP also exposes IIR/FIR/DRC byte controls
(`Post Mixer Analog Playback IIR/FIR Eq bytes`, `DRC switch`) that remain at
defaults; they are the natural place to reproduce the Windows tuning later.

## EasyEffects 8 presets (`easyeffects/output/`)

Three EasyEffects 8 output presets derived from the Windows Dolby DAX3 tuning
(`DEV_0298_SUBSYS_144DC892_PCI_SUBSYS_C892144D.xml`) are bundled in
`easyeffects/output/` and installed by `scripts/install-user.sh`:

- `960QGK - Dolby Dynamic (Full Body).json` — general use (video, movies, music)
- `960QGK - Dolby Music (Full Body).json` — cleaner stereo image for music
- `960QGK - Dolby Warm Bass.json` — warmer `ieq_warm` curve for low/mid volume
- `Flat (Bypass).json` — empty passthrough preset for headphones/external audio

An autoload rule in `easyeffects/autoload/output/` binds the internal speakers
(`HiFi__Speaker__sink:Speaker`) to `960QGK - Dolby Dynamic (Full Body)`; set
`Flat (Bypass)` as the autoload fallback preset in EasyEffects so headphones
and Bluetooth speakers stay unprocessed.

Signal chain: single 4th-order high-pass filter (`75 Hz`) for woofer protection,
`bass_enhancer` (psychoacoustic low-end compensation for the Redrix DSM),
20-band `equalizer` on the DAX3 center frequencies, 4-band
`multiband_compressor` (`469 / 1031 / 5813 Hz` splits with `+5.5` to `+6.5 dB`
makeup below `469 Hz` matching `mb-compressor-tuning`), ISO 226 `loudness`,
subtle `stereo_tools`, and True Peak `limiter`.
