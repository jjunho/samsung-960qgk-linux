# Firmware updates (Samsung Update)

The Windows partition contains Samsung Update 3 state in
`ProgramData/Samsung/SamsungUpdate3/`:

- `config/SU3Engine.cfg`, `config/SU3Service.cfg` — engine/service settings;
- `log/SU3Engine*.log` — update history;
- `metadata/ItemInfo.db`, `PolicyInfo.db`, `SysMon.db`, `InstallCount.db`,
  `ConfigInfo.db` and `*.CACHE` — despite the `.db` extension these are
  **JSON text files**, not SQLite databases.

`ItemInfo.db` on this unit caches 126 items: 87 `SOFTWARE` and 39
`INFORMATION` (drivers, Samsung apps, Device Care, fingerprint driver, …).
There is **no BIOS, EC or SSD firmware package** in the cache, and no
firmware binary (`*.cap`, `*.cab`, `*.rom`, `*.bin`) anywhere in
`ProgramData/Samsung` or `Program Files/Samsung`. Samsung Update fills the
catalog online per model, so the cache only holds what was installed.

`scripts/extract-windows.sh` copies `ItemInfo.db` and `PolicyInfo.db` to
`vendor/samsung/update/` for inspection; the files are gitignored. The JSON
structure is `{"data": [{"DisplayName", "ItemType", "InstallType",
"Version", "CISCode", "ModelRev", "GUID", ...}]}`.

Consequence: offline firmware flashing cannot be derived from the partition
alone; it would need the Samsung Update service endpoints and a safe
BIOS/EC flashing path on Linux (fwupd/EFI capsule), which remains an open
item in `docs/windows-gaps.md`.
