#!/usr/bin/env python3
"""Extract the Intel DTT policy strings from a Samsung DataVault dump.

The vault exported by the kernel (INTC1042:00/data_vault) starts with a small
header; a raw LZMA stream at some offset decompresses to an ESIF "dptf" table
containing the per-policy PL1/PL2/PL4 and PSVT entries. This script finds the
stream, decompresses it and lists the printable strings (the policy table).
"""
import lzma
import pathlib
import re
import sys

# The vault starts with a small header followed by a raw LZMA stream; the
# stream decompresses to an ESIF table whose signature starts with these
# bytes. Both the header size and the signature are properties of this
# machine's INTC1042 DataVault, so the scan is bounded to the header area.
ESIF_MAGIC = b"\xe5\x1f\x94"
SCAN_LIMIT = 1024

if len(sys.argv) not in (2, 3):
    sys.exit(f"usage: {pathlib.Path(sys.argv[0]).name} data_vault.bin [outdir]")

data = pathlib.Path(sys.argv[1]).read_bytes()
outdir = pathlib.Path(sys.argv[2] if len(sys.argv) > 2 else ".")

blob = None
for offset in range(0, SCAN_LIMIT):
    try:
        candidate = lzma.decompress(data[offset:])
    except Exception:
        continue
    if candidate.startswith(ESIF_MAGIC):
        blob = candidate
        print(f"LZMA stream at offset {offset}, {len(candidate)} bytes")
        break
if blob is None:
    sys.exit("no ESIF LZMA stream found")

outdir.mkdir(parents=True, exist_ok=True)
(outdir / "dptf.bin").write_bytes(blob)
strings = [f"{m.start()} {m.group().decode()}" for m in re.finditer(rb"[ -~]{4,}", blob)]
(outdir / "dptf_strings.txt").write_text("\n".join(strings) + "\n")
print(f"wrote {outdir/'dptf.bin'} and dptf_strings.txt ({len(strings)} strings)")
