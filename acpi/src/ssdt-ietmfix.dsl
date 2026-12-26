// Fixes bug 3 (DPTF/IETM thermal framework init failure) — see acpi/README.md.
//
// \_SB.IETM._ART and \_SB.IETM._OSC abort at boot because the firmware
// references two symbols that are never defined anywhere in the DSDT:
//   \_SB.IETM.SEN3.CTYP
//   \_TZ.ETMD
//
// This standalone SSDT adds inert stub definitions so symbol resolution
// succeeds and DPTF initializes cleanly. Uses its own OEM ID ("CLFIX3") /
// OEM Table ID ("IETMFIX"), so the kernel installs it as an additional table.
DefinitionBlock ("", "SSDT", 2, "CLFIX3", "IETMFIX", 0x00000001)
{
    External (_SB_.IETM, DeviceObj)

    Scope (\_SB.IETM)
    {
        Device (SEN3)
        {
            Name (_HID, "SEN30000")  // _HID: Hardware ID
            Method (_STA, 0, NotSerialized)  // _STA: Status — report "not present"
            {
                Return (Zero)
            }

            Name (CTYP, Zero)  // stub: satisfies \_SB.IETM.SEN3.CTYP symbol lookup
        }
    }

    Scope (\_TZ)
    {
        Name (ETMD, Zero)  // stub: satisfies \_TZ.ETMD symbol lookup
    }
}
