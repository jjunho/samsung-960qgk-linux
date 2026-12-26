// Reference fixed FAN0._FST method verified on NT960QGK-KC71G.
// NOT a standalone compilable file: acpi/scripts/02-build-override.sh patches
// your own extracted DSDT via acpi/scripts/patch_fst.py.

Method (_FST, 0, Serialized)  // _FST: Fan Status
{
    Local0 = ^^H_EC.FANS /* \_SB_.PC00.LPCB.H_EC.FANS */
    Switch (ToInteger (Local0))
    {
        Case (One)
        {
            Local0 = One
        }
        Case (0x02)
        {
            Local0 = 0x02
        }
        Case (0x03)
        {
            Local0 = 0x03
        }
        Case (0x04)
        {
            Local0 = 0x03
        }
        Case (0x05)
        {
            Local0 = 0x04
        }
        Default                        // BUG 1 FIX: handle out-of-range EC readings
        {
            Local0 = Zero
        }
    }

    SFST [One] = Local0
    If ((Local0 == Zero))
    {
        SFST [0x02] = Local0
    }
    Else
    {
        Local0--
        Switch (ToInteger (Local0))    // BUG 2 FIX: avoid missing DerefOf() on FANT[Local0]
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

        Local1 += 0x0A
        SFST [0x02] = Local1
    }

    Return (SFST) /* \_SB_.PC00.LPCB.FAN0.SFST */
}
