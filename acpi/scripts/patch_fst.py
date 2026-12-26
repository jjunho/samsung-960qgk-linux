#!/usr/bin/env python3
"""Patch a decompiled NT960QGK DSDT (acpi/out/dsdt.dsl) to fix FAN0._FST bugs.

Called by acpi/scripts/02-build-override.sh. Applies four targeted, exact-text
or narrowly-scoped substitutions so line-number shifts across BIOS/iasl
versions do not break patching:

  1. Adds a `Default { Local0 = Zero }` case to the EC-state Switch (bug 1).
  2. Replaces `Local1 = FANT [Local0]` (missing DerefOf(), returns a Reference)
     with a literal-value Switch over the same four RPM constants (bug 2).
  3. Cleans up disassembler-generated External(...) declarations rejected by
     iasl recompile (bogus `<dev>.EFUN.CRFI` duplicates and mis-scoped
     `XHCI._PS0.PS0X` / `XHCI._PS3.PS3X` externals).
  4. Increments the DSDT DefinitionBlock OEM Revision by 1 so the kernel's
     initrd ACPI table anti-downgrade check accepts the override.
"""

import re
import sys

ORIGINAL_SWITCH_TAIL = """                    Case (0x05)
                    {
                        Local0 = 0x04
                    }

                }"""

PATCHED_SWITCH_TAIL = """                    Case (0x05)
                    {
                        Local0 = 0x04
                    }
                    Default
                    {
                        Local0 = Zero
                    }

                }"""

ORIGINAL_FANT_LOOKUP = """                    Local1 = FANT [Local0]
                    Local1 += 0x0A"""

PATCHED_FANT_LOOKUP = """                    Switch (ToInteger (Local0))
                    {
                        Case (Zero)
                        {
                            Local1 = 0x0DAC
                        }
                        Case (One)
                        {
                            Local1 = 0x0EE2
                        }
                        Case (0x02)
                        {
                            Local1 = 0x1144
                        }
                        Case (0x03)
                        {
                            Local1 = 0x127A
                        }
                    }

                    Local1 += 0x0A"""

BOGUS_EFUN_CRFI_RE = re.compile(
    r"^ {4}External \(_SB_\.PC00\.(?:CNVW|RP\d\d\.PXSX)\.EFUN\.CRFI, UnknownObj\)\n",
    re.MULTILINE,
)

MISSCOPED_PS_EXTERNS = [
    ("_SB_.PC00.XHCI._PS0.PS0X", "_SB_.PC00.XHCI.PS0X"),
    ("_SB_.PC00.XHCI._PS3.PS3X", "_SB_.PC00.XHCI.PS3X"),
    ("_SB_.PC02.XHCI._PS0.PS0X", "_SB_.PC02.XHCI.PS0X"),
    ("_SB_.PC02.XHCI._PS3.PS3X", "_SB_.PC02.XHCI.PS3X"),
]


def patch_text(text):
    if "Method (_FST, 0, Serialized)" not in text:
        raise ValueError("no Method (_FST, ...) found at all — wrong file?")

    if ORIGINAL_SWITCH_TAIL not in text:
        if PATCHED_SWITCH_TAIL in text:
            print("NOTE: Default case already present — bug 1 fix already applied, skipping.")
        else:
            raise ValueError(
                "expected original Switch tail (bug 1 site) not found; "
                "your firmware's _FST likely differs from the NT960QGK's."
            )
    else:
        text = text.replace(ORIGINAL_SWITCH_TAIL, PATCHED_SWITCH_TAIL, 1)
        print("Applied bug 1 fix (Default case).")

    if ORIGINAL_FANT_LOOKUP not in text:
        if "Local1 = 0x0DAC" in text:
            print("NOTE: literal-value switch already present — bug 2 fix already applied, skipping.")
        else:
            raise ValueError(
                "expected original FANT[Local0] lookup (bug 2 site) not found; "
                "your firmware's _FST likely differs from the NT960QGK's."
            )
    else:
        text = text.replace(ORIGINAL_FANT_LOOKUP, PATCHED_FANT_LOOKUP, 1)
        print("Applied bug 2 fix (literal RPM switch instead of Package reference).")

    text, n = BOGUS_EFUN_CRFI_RE.subn("", text)
    if n:
        print(f"Removed {n} bogus disassembler-generated EFUN.CRFI external(s).")
    else:
        print("NOTE: no bogus EFUN.CRFI externals found — already clean or firmware differs.")

    ps_fixed = 0
    for bad_scope, good_scope in MISSCOPED_PS_EXTERNS:
        bad_line_re = re.compile(
            re.escape(f"External ({bad_scope}, MethodObj)") + r"(\s*// 0 Arguments)"
        )
        text, n = bad_line_re.subn(f"External ({good_scope}, MethodObj)" + r"\1", text)
        ps_fixed += n
    if ps_fixed:
        print(f"Corrected scope of {ps_fixed} misdeclared XHCI PS0X/PS3X external(s).")
    else:
        print("NOTE: no misdeclared XHCI PS0X/PS3X externals found — already clean or firmware differs.")

    m = re.search(
        r'(DefinitionBlock \("", "DSDT", 2, "SECCSD", "LH43STAR", 0x)([0-9A-Fa-f]+)(\))',
        text,
    )
    if not m:
        raise ValueError("could not find SECCSD/LH43STAR DefinitionBlock header to bump OEM Revision.")
    old_rev = int(m.group(2), 16)
    new_rev = old_rev + 1
    text = text[:m.start()] + f"{m.group(1)}{new_rev:08X}{m.group(3)}" + text[m.end():]
    print(f"Bumped OEM Revision: 0x{old_rev:08X} -> 0x{new_rev:08X}")
    return text


def main(argv=None):
    argv = sys.argv if argv is None else argv
    if len(argv) != 3:
        print(f"usage: {argv[0]} <in dsdt.dsl> <out dsdt.dsl>", file=sys.stderr)
        sys.exit(2)

    src_path, dst_path = argv[1], argv[2]
    with open(src_path, encoding="utf-8", errors="replace") as f:
        text = f.read()

    try:
        patched = patch_text(text)
    except ValueError as exc:
        sys.exit(f"ERROR: {exc}")

    with open(dst_path, "w", encoding="utf-8") as f:
        f.write(patched)
    print(f"Wrote patched DSDT to {dst_path}")


if __name__ == "__main__":
    main()
