#!/usr/bin/env python3
"""Copy existing translations onto new Settings strings.

When a Settings pane is converted to code (docs/settings-rewrite.md), its strings move from
the XIB's catalog (sources/**/mul.lproj/*.xcstrings, keyed by object ID) to
xcstrings/Localizable.xcstrings under "Settings." keys. Their English is unchanged, so their
translations can be reused rather than redone.

For each key with the prefix (default "Settings.") and each language it lacks, this finds
every other string, in the XIB catalogs or in Localizable.xcstrings, with the same English.
If all of them that are translated into that language agree, that translation is copied.
Disagreements are reported and left untranslated, for a person (or a translator) to decide.
Existing translations are never changed.

Run `make extract-strings` first, so the new keys are in the catalog. This writes the catalog
in xcstringstool's own serialization, so the diff shows only the new translations. (Don't
count on `make extract-strings` to fix the serialization afterwards: it leaves a catalog alone
when it has nothing to sync.)

To settle a conflict, name the source to prefer for a key with --prefer KEY=SOURCE, where
SOURCE is a name from the conflict report's source list (e.g.
PreferencePanel.xcstrings:H6p-WE-6DF.label, the XIB object the string came from).

Usage: tools/copy_settings_translations.py [--dry-run] [--prefix Settings.Pointer.]
                                           [--prefer KEY=SOURCE ...]
"""

import argparse
import glob
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CATALOG = os.path.join(ROOT, "xcstrings", "Localizable.xcstrings")
# A XIB catalog's comment: Class = "NSButtonCell"; title = "Clicks:"; ObjectID = "axW-bU-qkO";
XIB_ENGLISH = re.compile(r'; [A-Za-z]+ = "((?:[^"\\]|\\.)*)"; ObjectID = ')


def unescape(text):
    return re.sub(r'\\(.)', lambda m: {"n": "\n", "t": "\t"}.get(m.group(1), m.group(1)), text)


def english(key, entry, is_xib):
    if is_xib:
        match = XIB_ENGLISH.search(entry.get("comment", ""))
        return unescape(match.group(1)) if match else None
    unit = entry.get("localizations", {}).get("en", {}).get("stringUnit")
    if unit:
        return unit.get("value")
    if entry.get("extractionState") != "extracted_with_value":
        return key
    return None


def normalized(text):
    """Some XIB strings have straight apostrophes where the new code strings have curly ones."""
    return text.replace("\u2019", "'") if text else text


def translations(entry):
    result = {}
    for language, localization in entry.get("localizations", {}).items():
        unit = localization.get("stringUnit")
        if language != "en" and unit and unit.get("state") == "translated" and unit.get("value"):
            result[language] = unit["value"]
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--dry-run", action="store_true", help="report without writing")
    parser.add_argument("--prefix", default="Settings.", help="keys to fill (default: Settings.)")
    parser.add_argument("--prefer", action="append", default=[], metavar="KEY=SOURCE",
                        help="for KEY, use SOURCE's translations where sources disagree")
    args = parser.parse_args()
    preferred = {}
    for item in args.prefer:
        key, separator, source = item.partition("=")
        if not separator or not key or not source:
            parser.error(f"--prefer needs KEY=SOURCE, not {item!r}")
        preferred[key] = source

    with open(CATALOG, encoding="utf-8") as f:
        catalog = json.load(f)
    strings = catalog["strings"]

    # English -> list of (source name, {language: translation})
    sources = {}
    xib_catalogs = sorted(glob.glob(os.path.join(ROOT, "sources", "**", "mul.lproj", "*.xcstrings"), recursive=True))
    for path in xib_catalogs:
        with open(path, encoding="utf-8") as f:
            for key, entry in json.load(f)["strings"].items():
                text = english(key, entry, True)
                if text:
                    sources.setdefault(normalized(text), []).append((os.path.basename(path) + ":" + key, translations(entry)))
    for key, entry in strings.items():
        if key.startswith(args.prefix):
            continue
        text = english(key, entry, False)
        if text:
            sources.setdefault(normalized(text), []).append((key, translations(entry)))

    copied = 0
    conflicts = []
    unmatched = []
    for key in sorted(k for k in strings if k.startswith(args.prefix)):
        entry = strings[key]
        text = english(key, entry, False)
        candidates = sources.get(normalized(text), [])
        have = translations(entry)
        if not candidates:
            if not have:
                unmatched.append(key)
            continue
        languages = sorted({language for _, found in candidates for language in found} - set(have))
        for language in languages:
            values = {found[language] for _, found in candidates if language in found}
            if len(values) > 1:
                chosen = [found[language] for name, found in candidates
                          if name == preferred.get(key) and language in found]
                if not chosen:
                    names = sorted(f"{name}={found[language]}" for name, found in candidates if language in found)
                    conflicts.append((key, language, names))
                    continue
                values = {chosen[0]}
            value = values.pop()
            localizations = entry.setdefault("localizations", {})
            localizations[language] = {"stringUnit": {"state": "translated", "value": value}}
            # xcstringstool orders languages by name.
            entry["localizations"] = dict(sorted(localizations.items()))
            copied += 1

    all_sources = {name for found in sources.values() for name, _ in found}
    for key, source in preferred.items():
        if key not in strings or source not in all_sources:
            print(f"warning: --prefer {key}={source} matches no key or no source")
    for key, language, values in conflicts:
        print(f"conflict: {key} [{language}]: " + " | ".join(values))
    for key in unmatched:
        print(f"no source: {key} ({english(key, strings[key], False)!r})")
    print(f"copied {copied} translations; {len(conflicts)} conflicts; {len(unmatched)} keys with no source")

    if not args.dry_run and copied:
        with open(CATALOG, "w", encoding="utf-8") as f:
            # The serialization xcstringstool writes, so the diff shows only the new translations.
            f.write(json.dumps(catalog, ensure_ascii=False, indent=2, separators=(",", " : ")))
    return 0


if __name__ == "__main__":
    sys.exit(main())
