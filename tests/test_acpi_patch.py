import io
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

ACPI_SCRIPTS = Path(__file__).resolve().parents[1] / "acpi" / "scripts"
sys.path.insert(0, str(ACPI_SCRIPTS))
import patch_fst  # noqa: E402

SAMPLE_DSDT = """DefinitionBlock ("", "DSDT", 2, "SECCSD", "LH43STAR", 0x01072009)
{
    External (_SB_.PC00.CNVW.EFUN.CRFI, UnknownObj)
    External (_SB_.PC00.RP05.PXSX.EFUN.CRFI, UnknownObj)
    External (_SB_.PC00.XHCI._PS0.PS0X, MethodObj)    // 0 Arguments
    External (_SB_.PC02.XHCI._PS3.PS3X, MethodObj)    // 0 Arguments

    Method (_FST, 0, Serialized)
    {
        Local0 = ^^H_EC.FANS
        Switch (ToInteger (Local0))
        {
                    Case (0x05)
                    {
                        Local0 = 0x04
                    }

                }
        If ((Local0 != Zero))
        {
                    Local1 = FANT [Local0]
                    Local1 += 0x0A
        }
        Return (SFST)
    }
}
"""


class AcpiPatchTests(unittest.TestCase):
    def test_patches_all_bugs_and_bumps_revision(self):
        with patch("sys.stdout", new=io.StringIO()):
            patched = patch_fst.patch_text(SAMPLE_DSDT)
        self.assertIn('DefinitionBlock ("", "DSDT", 2, "SECCSD", "LH43STAR", 0x0107200A)', patched)
        self.assertIn("Default\n                    {\n                        Local0 = Zero\n                    }", patched)
        self.assertIn("Local1 = 0x0DAC", patched)
        self.assertNotIn("Local1 = FANT [Local0]", patched)
        self.assertNotIn("EFUN.CRFI", patched)
        self.assertIn("External (_SB_.PC00.XHCI.PS0X, MethodObj)", patched)
        self.assertIn("External (_SB_.PC02.XHCI.PS3X, MethodObj)", patched)

    def test_idempotent_on_already_patched_dsdt(self):
        with patch("sys.stdout", new=io.StringIO()):
            once = patch_fst.patch_text(SAMPLE_DSDT)
            twice = patch_fst.patch_text(once)
        self.assertEqual(twice.count("Default"), 1)
        self.assertEqual(twice.count("Local1 = 0x0DAC"), 1)
        self.assertIn("0x0107200B", twice)

    def test_rejects_mismatched_dsdt_without_writing(self):
        with tempfile.TemporaryDirectory() as tmp:
            src = Path(tmp) / "dsdt.dsl"
            dst = Path(tmp) / "out.dsl"
            src.write_text('DefinitionBlock ("", "DSDT", 2, "OTHER", "TABLE", 0x00000001) {}', encoding="utf-8")
            with patch("sys.stdout", new=io.StringIO()):
                with self.assertRaises(SystemExit):
                    patch_fst.main(["patch_fst.py", str(src), str(dst)])
            self.assertFalse(dst.exists())


if __name__ == "__main__":
    unittest.main()
