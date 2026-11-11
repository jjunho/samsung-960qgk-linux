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

## EasyEffects routing bug (fixed)

EasyEffects was installed and running, with presets (`144DC892 -...`) and the
IR `speaker-correction-960QGK.irs`, but the default sink was the raw ALSA
speaker, so nothing was processed. Setting the default to `easyeffects_sink`
puts the chain in the path:

```bash
pactl set-default-sink easyeffects_sink
```

Verified with a test tone: `easyeffects_sink -> ee_soe_filter -> ... -> Speaker`.

The EasyEffects sink is in the path and is supervised by the user unit
`samsung-audio-route.service` installed by `scripts/install-user.sh`. The
supervisor re-applies `easyeffects_sink` whenever the sink exists and is not
the current default, and records the choice with `wpctl set-default` so
WirePlumber keeps it across restarts, device changes and profile switches.
Without it, WirePlumber falls back to the raw speaker sink before EasyEffects
creates `easyeffects_sink`. To send audio to another output, stop
`samsung-audio-route.service`; it only acts while it is running.

The SOF DSP also exposes IIR/FIR/DRC byte controls
(`Post Mixer Analog Playback IIR/FIR Eq bytes`, `DRC switch`) that remain at
defaults; they are the natural place to reproduce the Windows tuning later.
