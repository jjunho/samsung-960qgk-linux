#!/usr/bin/env python3
"""GNU gettext i18n loader and pure-Python .po -> .mo compiler (en, pt, ko).

Uses Python's standard gettext.GNUTranslations at runtime. Translations live in
standard GNU gettext .po files under po/ and compile to .mo files during
scripts/install-user.sh without requiring msgfmt at install time.
"""

import ast
import gettext
import io
import os
from pathlib import Path
import struct
import sys

DOMAIN = "samsung-960qgk-settings"
SUPPORTED = ("en", "pt", "ko")


def _normalize(locale_value):
    if not locale_value:
        return None
    tag = locale_value.split(".", 1)[0].split("@", 1)[0].strip().lower()
    if tag in ("", "c", "posix"):
        return "en"
    primary = tag.replace("-", "_").split("_", 1)[0]
    return primary if primary in SUPPORTED else None


def detect_lang(env=None):
    source = os.environ if env is None else env
    lc_all = source.get("LC_ALL", "")
    lc_msg = source.get("LC_MESSAGES", "")
    lang = source.get("LANG", "")
    base = lc_all or lc_msg or lang
    base_tag = base.split(".", 1)[0].split("@", 1)[0].strip().lower()
    if base_tag not in ("c", "posix"):
        language_list = source.get("LANGUAGE", "")
        if language_list:
            for item in language_list.split(":"):
                matched = _normalize(item)
                if matched:
                    return matched
    for candidate in (lc_all, lc_msg, lang):
        matched = _normalize(candidate)
        if matched:
            return matched
    return "en"


def parse_po(text):
    """Parse a GNU gettext .po file into a {mo_key: mo_value} map."""
    entries = {}
    msgctxt = None
    msgid = None
    msgid_plural = None
    msgstr = {}
    section = None

    def flush():
        nonlocal msgctxt, msgid, msgid_plural, msgstr
        if msgid is not None and msgstr:
            prefix = f"{msgctxt}\x04" if msgctxt is not None else ""
            if msgid_plural is not None:
                key = f"{prefix}{msgid}\x00{msgid_plural}"
                ordered = [msgstr[i] for i in sorted(msgstr)]
                if any(ordered):
                    entries[key] = "\x00".join(ordered)
            else:
                value = msgstr.get(0, "")
                if value or msgid == "":
                    entries[f"{prefix}{msgid}"] = value
        msgctxt = None
        msgid = None
        msgid_plural = None
        msgstr = {}

    for raw_line in text.splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#"):
            if not line:
                flush()
                section = None
            continue
        if line.startswith("msgctxt "):
            flush()
            section = ("msgctxt", 0)
            msgctxt = ast.literal_eval(line[8:].strip())
        elif line.startswith("msgid "):
            if msgid is not None:
                flush()
            section = ("msgid", 0)
            msgid = ast.literal_eval(line[6:].strip())
        elif line.startswith("msgid_plural "):
            section = ("msgid_plural", 0)
            msgid_plural = ast.literal_eval(line[13:].strip())
        elif line.startswith("msgstr["):
            close = line.index("]")
            idx = int(line[7:close])
            section = ("msgstr", idx)
            msgstr[idx] = ast.literal_eval(line[close + 1:].strip())
        elif line.startswith("msgstr "):
            section = ("msgstr", 0)
            msgstr[0] = ast.literal_eval(line[7:].strip())
        elif line.startswith('"') and section is not None:
            piece = ast.literal_eval(line)
            kind, idx = section
            if kind == "msgctxt":
                msgctxt += piece
            elif kind == "msgid":
                msgid += piece
            elif kind == "msgid_plural":
                msgid_plural += piece
            elif kind == "msgstr":
                msgstr[idx] = msgstr.get(idx, "") + piece
        else:
            raise ValueError(f"Unsupported .po line: {raw_line!r}")

    flush()
    return entries


def compile_mo(entries):
    """Serialize parsed .po entries into standard GNU gettext .mo bytes."""
    keys = sorted(entries)
    ids = b""
    strs = b""
    offsets = []
    for key in keys:
        k_bytes = key.encode("utf-8")
        v_bytes = entries[key].encode("utf-8")
        offsets.append((len(k_bytes), len(ids), len(v_bytes), len(strs)))
        ids += k_bytes + b"\x00"
        strs += v_bytes + b"\x00"

    n = len(keys)
    keystart = 7 * 4 + 16 * n
    valuestart = keystart + len(ids)
    koffsets = []
    voffsets = []
    for klen, koff, vlen, voff in offsets:
        koffsets += [klen, koff + keystart]
        voffsets += [vlen, voff + valuestart]

    header = struct.pack(
        "<7I",
        0x950412DE,
        0,
        n,
        7 * 4,
        7 * 4 + 8 * n,
        0,
        0,
    )
    table = struct.pack(f"<{2 * n}I", *koffsets) + struct.pack(f"<{2 * n}I", *voffsets)
    return header + table + ids + strs


def compile_po_dir(po_dir, locale_dir):
    po_dir = Path(po_dir)
    locale_dir = Path(locale_dir)
    compiled = []
    for po_file in sorted(po_dir.glob("*.po")):
        lang = po_file.stem
        out = locale_dir / lang / "LC_MESSAGES" / f"{DOMAIN}.mo"
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_bytes(compile_mo(parse_po(po_file.read_text(encoding="utf-8"))))
        compiled.append(out)
    return compiled


def _load_translation(lang, localedir=None):
    if lang == "en":
        return gettext.NullTranslations()

    search_dirs = []
    if localedir is not None:
        search_dirs.append(Path(localedir))
    else:
        data_home = Path(os.environ.get("XDG_DATA_HOME", Path.home() / ".local/share"))
        search_dirs.extend([data_home / "locale", Path("/usr/local/share/locale")])

    for directory in search_dirs:
        try:
            return gettext.translation(DOMAIN, localedir=str(directory), languages=[lang])
        except OSError:
            continue

    # Fallback when running uninstalled directly from a git checkout.
    po_file = Path(__file__).resolve().parents[1] / "po" / f"{lang}.po"
    if po_file.is_file():
        mo_bytes = compile_mo(parse_po(po_file.read_text(encoding="utf-8")))
        return gettext.GNUTranslations(io.BytesIO(mo_bytes))

    return gettext.NullTranslations()


class Translator:
    def __init__(self, lang=None, localedir=None):
        self.lang = lang if lang in SUPPORTED else detect_lang()
        self._tr = _load_translation(self.lang, localedir=localedir)

    def __call__(self, message, **kwargs):
        text = self._tr.gettext(message)
        return text.format(**kwargs) if kwargs else text

    def pgettext(self, context, message, **kwargs):
        text = self._tr.pgettext(context, message)
        return text.format(**kwargs) if kwargs else text

    def ngettext(self, singular, plural, n, **kwargs):
        text = self._tr.ngettext(singular, plural, n)
        return text.format(n=n, **kwargs)

    def fmt_decimal(self, value, digits=1):
        text = f"{value:.{digits}f}"
        return text.replace(".", ",") if self.lang == "pt" else text

    def fmt_percent(self, value):
        text = f"{value:.1f}".removesuffix(".0")
        if self.lang == "pt":
            text = text.replace(".", ",")
        return f"{text}%"

    def fmt_int(self, value):
        text = f"{value:,}"
        return text.replace(",", ".") if self.lang == "pt" else text

    def fmt_duration(self, minutes):
        if minutes == 0:
            return self("less than 1 min")
        hours, rest = divmod(minutes, 60)
        if hours:
            return self("{hours} h {minutes:02d} min", hours=hours, minutes=rest)
        return self("{minutes} min", minutes=rest)


def main(argv=None):
    argv = sys.argv if argv is None else argv
    if len(argv) == 4 and argv[1] == "--compile":
        compiled = compile_po_dir(argv[2], argv[3])
        if not compiled:
            sys.exit(f"no .po files found in {argv[2]}")
        return
    sys.exit(f"usage: {argv[0]} --compile <po_dir> <locale_dir>")


if __name__ == "__main__":
    main()
