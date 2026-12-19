#!/usr/bin/env python3
"""Copies Snowball's libstemmer_c into ThirdParty/libstemmer_c, keeping only the UTF-8 stemmers
for the languages settings search stems (see sources/Settings/PreferencesSearchStemmer.swift).

Usage:
    curl -LO https://snowballstem.org/dist/libstemmer_c-<version>.tar.gz
    tar xzf libstemmer_c-<version>.tar.gz
    tools/import_libstemmer.py libstemmer_c-<version>

Then add any new files to the iTerm2SharedARC target with tools/add_file_to_xcodeproj.rb.
"""

import os
import re
import shutil
import sys

# Snowball's names for the algorithms. Keep in step with PreferencesSearchStemmer.algorithms.
ALGORITHMS = [
    "catalan", "czech", "danish", "dutch", "english", "finnish", "french", "german", "greek",
    "hindi", "hungarian", "indonesian", "italian", "norwegian", "polish", "portuguese",
    "romanian", "russian", "spanish", "swedish", "turkish", "ukrainian",
]

COPIED = [
    "COPYING",
    "include/libstemmer.h",
    "runtime/api.c",
    "runtime/api.h",
    "runtime/snowball_runtime.c",
    "runtime/snowball_runtime.h",
    "libstemmer/libstemmer_utf8.c",
]


def trimmed_module_list(text):
    """modules_utf8.h with only the kept algorithms' includes, aliases and names."""
    kept = set(ALGORITHMS)
    lines = []
    for line in text.split("\n"):
        include = re.match(r'#include "\.\./src_c/stem_UTF_8_(\w+)\.h"', line)
        module = re.match(r'\s*\{"\w+", ENC_UTF_8, (\w+)_UTF_8_create_env', line)
        name = re.match(r'\s*"(\w+)", ?$', line)
        match = include or module or name
        if match and match.group(1) not in kept:
            continue
        lines.append(line)
    text = "\n".join(lines)
    # The header comment lists the modules; say which were kept and where the file came from.
    text, count = re.subn(r"\* Modules included by this file are:.*?\*/",
                          "* Trimmed by tools/import_libstemmer.py to: " + ", ".join(ALGORITHMS) + "\n */",
                          text, flags=re.S)
    if count != 1:
        sys.exit("modules_utf8.h's header comment has changed; update trimmed_module_list")
    return text


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    source = sys.argv[1]
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    destination = os.path.join(root, "ThirdParty", "libstemmer_c")

    paths = list(COPIED)
    for algorithm in ALGORITHMS:
        paths += [f"src_c/stem_UTF_8_{algorithm}.c", f"src_c/stem_UTF_8_{algorithm}.h"]
    # Check before deleting the current copy, so a bad source doesn't leave half a library.
    missing = [path for path in paths + ["libstemmer/modules_utf8.h", "NEWS"]
               if not os.path.isfile(os.path.join(source, path))]
    if missing:
        sys.exit(f"{source} lacks: {', '.join(missing)}")
    with open(os.path.join(source, "libstemmer", "modules_utf8.h"), encoding="utf-8") as f:
        modules = trimmed_module_list(f.read())
    with open(os.path.join(source, "NEWS"), encoding="utf-8") as f:
        version = re.search(r"Snowball (\d+\.\d+\.\d+)", f.read())
    if not version:
        sys.exit("NEWS doesn't name a Snowball version; update import_libstemmer.py")

    if os.path.exists(destination):
        shutil.rmtree(destination)
    for path in paths:
        os.makedirs(os.path.dirname(os.path.join(destination, path)), exist_ok=True)
        shutil.copyfile(os.path.join(source, path), os.path.join(destination, path))

    with open(os.path.join(destination, "libstemmer", "modules_utf8.h"), "w", encoding="utf-8") as f:
        f.write(modules)

    with open(os.path.join(destination, "VERSION"), "w", encoding="utf-8") as f:
        f.write(f"libstemmer_c {version.group(1)}, imported by tools/import_libstemmer.py\n")


if __name__ == "__main__":
    main()
