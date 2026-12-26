import ast
from pathlib import Path
import re
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "gui"))
import galaxy_i18n as i18n  # noqa: E402

PLACEHOLDER_RE = re.compile(r"\{[a-zA-Z0-9_]+(?::[^}]*)?\}")


def extract_gui_messages():
    tree = ast.parse((ROOT / "gui/samsung-960qgk-settings").read_text(encoding="utf-8"))
    keys = set()
    for node in ast.walk(tree):
        if not isinstance(node, ast.Call):
            continue
        func = node.func
        if isinstance(func, ast.Name) and func.id == "_" and node.args:
            arg = node.args[0]
            if isinstance(arg, ast.Constant) and isinstance(arg.value, str):
                keys.add(arg.value)
        elif isinstance(func, ast.Attribute) and func.attr == "pgettext" and len(node.args) >= 2:
            ctx, msg = node.args[0], node.args[1]
            if (
                isinstance(ctx, ast.Constant) and isinstance(ctx.value, str)
                and isinstance(msg, ast.Constant) and isinstance(msg.value, str)
            ):
                keys.add(f"{ctx.value}\x04{msg.value}")
        elif isinstance(func, ast.Attribute) and func.attr == "ngettext" and len(node.args) >= 2:
            s, p = node.args[0], node.args[1]
            if (
                isinstance(s, ast.Constant) and isinstance(s.value, str)
                and isinstance(p, ast.Constant) and isinstance(p.value, str)
            ):
                keys.add(f"{s.value}\x00{p.value}")
    return keys


class I18nTests(unittest.TestCase):
    def test_locale_detection(self):
        self.assertEqual(i18n.detect_lang({}), "en")
        self.assertEqual(i18n.detect_lang({"LANG": "C.UTF-8"}), "en")
        self.assertEqual(i18n.detect_lang({"LANG": "pt_BR.UTF-8"}), "pt")
        self.assertEqual(i18n.detect_lang({"LANG": "pt_PT.UTF-8"}), "pt")
        self.assertEqual(i18n.detect_lang({"LANG": "ko_KR.UTF-8"}), "ko")
        self.assertEqual(i18n.detect_lang({"LANG": "fr_FR.UTF-8"}), "en")
        self.assertEqual(i18n.detect_lang({"LANG": "en_US.UTF-8", "LANGUAGE": "ko:pt:en"}), "ko")
        self.assertEqual(i18n.detect_lang({"LC_ALL": "C", "LANGUAGE": "pt"}), "en")

    def test_po_catalogs_cover_all_gui_strings_and_placeholders(self):
        gui_keys = extract_gui_messages()
        self.assertGreater(len(gui_keys), 80)

        for lang in ("pt", "ko"):
            entries = i18n.parse_po((ROOT / "po" / f"{lang}.po").read_text(encoding="utf-8"))
            self.assertIn("", entries, f"missing header in {lang}.po")
            missing = gui_keys - set(entries)
            self.assertFalse(missing, f"missing strings in {lang}.po: {sorted(missing)}")
            for key, value in entries.items():
                if key == "":
                    continue
                if "\x00" in key:
                    source_parts = key.split("\x00")
                    expected = set(PLACEHOLDER_RE.findall(source_parts[1]))
                    for form in value.split("\x00"):
                        self.assertTrue(form.strip(), f"empty plural form in {lang}.po for {key!r}")
                        self.assertTrue(
                            set(PLACEHOLDER_RE.findall(form)).issubset(expected),
                            f"bad plural placeholder in {lang}.po for {key!r}: {form!r}",
                        )
                else:
                    src = key.split("\x04", 1)[-1]
                    self.assertEqual(
                        set(PLACEHOLDER_RE.findall(src)),
                        set(PLACEHOLDER_RE.findall(value)),
                        f"placeholder mismatch in {lang}.po for {key!r}: {value!r}",
                    )

    def test_compile_mo_and_gettext_runtime(self):
        with tempfile.TemporaryDirectory() as tmp:
            compiled = i18n.compile_po_dir(ROOT / "po", tmp)
            self.assertEqual(len(compiled), 2)

            en = i18n.Translator(lang="en", localedir=tmp)
            pt = i18n.Translator(lang="pt", localedir=tmp)
            ko = i18n.Translator(lang="ko", localedir=tmp)

            self.assertEqual(en("Battery"), "Battery")
            self.assertEqual(pt("Battery"), "Bateria")
            self.assertEqual(ko("Battery"), "배터리")

            # Context-sensitive strings (msgctxt / pgettext)
            self.assertEqual(ko("Performance"), "성능")
            self.assertEqual(ko.pgettext("mode", "Performance"), "고성능")
            self.assertEqual(pt("Off"), "Desligado")
            self.assertEqual(pt.pgettext("keyboard", "Off"), "Desligada")

            # Plurals (ngettext)
            self.assertEqual(en.ngettext("1 cycle", "{n} cycles", 1), "1 cycle")
            self.assertEqual(en.ngettext("1 cycle", "{n} cycles", 5), "5 cycles")
            self.assertEqual(pt.ngettext("1 cycle", "{n} cycles", 1), "1 ciclo")
            self.assertEqual(pt.ngettext("1 cycle", "{n} cycles", 5), "5 ciclos")
            self.assertEqual(ko.ngettext("1 cycle", "{n} cycles", 1), "1회")
            self.assertEqual(ko.ngettext("1 cycle", "{n} cycles", 5), "5회")

            # Number & duration formatting
            self.assertEqual(pt.fmt_decimal(13.2), "13,2")
            self.assertEqual(en.fmt_decimal(13.2), "13.2")
            self.assertEqual(pt.fmt_int(4762), "4.762")
            self.assertEqual(ko.fmt_int(4762), "4,762")
            self.assertEqual(ko.fmt_duration(125), "2시간 05분")
            self.assertEqual(en.fmt_duration(0), "less than 1 min")


if __name__ == "__main__":
    unittest.main()
