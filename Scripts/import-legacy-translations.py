#!/usr/bin/env python3
"""Fills the string catalog with translations from the Objective-C app.

Only strings whose English text is unchanged are carried over; existing
translations in the catalog are never overwritten.
"""
import json
import pathlib
import re
import subprocess

ROOT = pathlib.Path(__file__).resolve().parent.parent
CATALOG = ROOT / "App/Resources/Localizable.xcstrings"
LEGACY = ROOT / "Legacy"
LANGUAGES = {"ar": "ar", "de": "de", "es": "es", "fr": "fr", "it": "it", "ja": "ja",
             "pt": "pt-BR", "pt_PT": "pt-PT", "tr": "tr", "zh-Hans": "zh-Hans"}


def read(path):
    result = subprocess.run(["plutil", "-convert", "json", "-o", "-", str(path)], capture_output=True)
    return json.loads(result.stdout) if result.returncode == 0 else {}


def normalized(text):
    return re.sub(r"(\.\.\.|…|:)$", "", text.strip()).casefold()


def translations(language):
    """English text (normalized) to translated text."""
    found = {}
    for table in sorted((LEGACY / "en.lproj").glob("*.strings")):
        english = read(table)
        translated = read(LEGACY / f"{language}.lproj" / table.name)
        for key, value in translated.items():
            source = english.get(key, key)
            if value and value != source and "%" not in source:
                found.setdefault(normalized(source), value)
    return found


def main():
    catalog = json.loads(CATALOG.read_text())
    for legacy, language in LANGUAGES.items():
        table = translations(legacy)
        count = 0
        for key, entry in catalog["strings"].items():
            value = table.get(normalized(key))
            localizations = entry.setdefault("localizations", {})
            if value is None or language in localizations:
                continue
            # Keep the ellipsis convention of the new interface.
            value = re.sub(r"(\.\.\.|…|:)$", "", value.strip())
            if key.endswith("…"):
                value += "…"
            localizations[language] = {"stringUnit": {"state": "translated", "value": value}}
            count += 1
        print(f"{language}: {count} strings")
    for entry in catalog["strings"].values():
        if not entry.get("localizations"):
            entry.pop("localizations", None)
    CATALOG.write_text(json.dumps(catalog, indent=2, ensure_ascii=False, sort_keys=True, separators=(",", " : ")) + "\n")


if __name__ == "__main__":
    main()
