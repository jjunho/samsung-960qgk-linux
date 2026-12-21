# Windows-only features and current Linux status

| Feature | Windows owner | Linux status | Feasibility |
|---|---|---|---|
| Battery charge limit | Samsung Settings / EC | works (`charge_control_end_threshold`) | done |
| USB charging, lid power, block recording | Samsung Settings / EC | works (`firmware-attributes`) | done |
| Keyboard backlight level | Samsung Settings / EC | works (LED 0-3); idle (30 s-10 min) and ALS automation via `scripts/samsung-kbd-backlight` (`docs/keyboard-backlight.md`) | done |
| Performance modes (4) | SCAI + EC | works, `samsung-mode` exposes `quiet` | done |
| Power/thermal policy (DTT) | Intel DTT | vault decoded; governor reproduces ceilings and skin cuts | mostly done |
| Fan RPM | EC | readable via `acpi_fan` | done |
| Fan speed | EC only | not possible (no `_FSL`, no IOCTL) | no |
| Display ICC/gamut | Samsung ColorEngine | original profiles installed in colord | done |
| DPST / HDR+ / Vision Booster | ColorEngine / Intel IGCL | RE done from the Windows partition (`docs/display-re.md`); uses Intel IGCL `ctl*` (DPST/LACE/pixel transformation) + panel configs; no Linux userspace interface | kernel work needed |
| Speaker EQ / Dolby Atmos | Realtek APO + DAX3 | EasyEffects 8 presets reproduce `144DC892` DAX3 EQ + 4-band multiband bass boost + loudness + limiter; Samsung DSM not extracted | mostly done |
| Speaker protection | Realtek APO / MAX98390 | DSM from Redrix, not Samsung; Samsung/Realtek `APOTunings` files (`.mdat`/`.cond`) extracted to `vendor/samsung/audio/apot/` but binary format not decoded yet | partial |
| BIOS/EC/SSD firmware | Samsung Update | fwupd sees ESRT/BIOS devices but no Samsung channel; catalog metadata extracted (JSON, no firmware cached) — `docs/firmware-updates.md` | manual |
| Fingerprint | Windows Hello | libfprint Egis MoC, no finger enrolled yet | done (enrol) |
| Camera | Intel IPU6 driver | libcamera + relay + privacy LED | done |
| ALS / auto-brightness | Windows sensor stack | IIO + iio-sensor-proxy | done |
| Easy Connect / Second Screen / Quick Share | Samsung apps | no Samsung equivalent | alternative apps |
| Device Care / battery degradation notice | Samsung apps | not present | low value |
| Windows Hello face | IR camera | hardware absent | n/a |
