#!/usr/bin/env python3
"""
Generate NSCharacterSet+iTerm.m from Unicode data files.

This script downloads necessary Unicode data files and generates the
NSCharacterSet+iTerm.m file with up-to-date character set definitions.

Data sources:
- UnicodeData.txt: Basic character properties (bidi classes, general categories)
- DerivedCoreProperties.txt: Derived properties like Grapheme_Base, Default_Ignorable_Code_Point
- emoji-data.txt: Emoji properties (Emoji, Emoji_Presentation, Emoji_Modifier_Base)
- emoji-sequences.txt: Emoji sequences (for VS16 detection)
- idn-chars.txt: IDN characters for URL detection
- HangulSyllableType.txt: Conjoining jamo (L/V/T) that must not start their own cell
- GraphemeBreakProperty.txt: Regional indicators, which must not start their own cell
- Scripts.txt, IndicSyllabicCategory.txt, DerivedJoiningType.txt: Scripts whose shaping
  joins letters in different cells, which the GPU renderer must shape

Usage:
    python3 tools/generate_nscharacterset.py

Output:
    sources/Categories/NSCharacterSet+iTerm.m
    sources/CharacterSets/iTermCharacterSets.m
"""

import itertools
import os
import re
import sys
import urllib.request
import ssl
from pathlib import Path

# The Unicode version the generated files are built from. It is pinned so that regenerating
# to change one table doesn't also move every other table to whatever Unicode version is newest.
# Moving to a new version is its own change: update this and regenerate.
UNICODE_VERSION = "17.0.0"

# URLs for Unicode data files
UCD_URL = f"https://unicode.org/Public/{UNICODE_VERSION}/ucd"
UNICODE_DATA_URL = f"{UCD_URL}/UnicodeData.txt"
DERIVED_CORE_PROPS_URL = f"{UCD_URL}/DerivedCoreProperties.txt"
EMOJI_DATA_URL = f"{UCD_URL}/emoji/emoji-data.txt"
EMOJI_SEQUENCES_URL = f"https://unicode.org/Public/{UNICODE_VERSION}/emoji/emoji-sequences.txt"
IDN_CHARS_URL = "https://unicode.org/reports/tr36/idn-chars.txt"
HANGUL_SYLLABLE_TYPE_URL = f"{UCD_URL}/HangulSyllableType.txt"
BIDI_MIRRORING_URL = f"{UCD_URL}/BidiMirroring.txt"
GRAPHEME_BREAK_PROPERTY_URL = f"{UCD_URL}/auxiliary/GraphemeBreakProperty.txt"
SCRIPTS_URL = f"{UCD_URL}/Scripts.txt"
INDIC_SYLLABIC_CATEGORY_URL = f"{UCD_URL}/IndicSyllabicCategory.txt"
DERIVED_JOINING_TYPE_URL = f"{UCD_URL}/extracted/DerivedJoiningType.txt"

# Cache directory for downloaded files, one per Unicode version so a version change can't
# silently reuse files downloaded for another.
CACHE_DIR = Path(__file__).parent / ".unicode_cache" / UNICODE_VERSION


def fetch_url(url: str) -> str:
    """Fetch URL content with robust TLS handling."""
    def _open_with_context(ctx):
        if ctx is None:
            with urllib.request.urlopen(url, timeout=30) as resp:
                return resp.read().decode("utf-8", errors="replace")
        else:
            opener = urllib.request.build_opener(urllib.request.HTTPSHandler(context=ctx))
            with opener.open(url, timeout=30) as resp:
                return resp.read().decode("utf-8", errors="replace")

    # Try with certifi first if available
    try:
        import certifi
        ctx = ssl.create_default_context(cafile=certifi.where())
        return _open_with_context(ctx)
    except ImportError:
        pass

    # Fall back to default context
    try:
        return _open_with_context(None)
    except ssl.SSLCertVerificationError:
        # Try unverified as last resort
        ctx = ssl.create_default_context()
        ctx.check_hostname = False
        ctx.verify_mode = ssl.CERT_NONE
        return _open_with_context(ctx)


def get_cached_or_fetch(url: str, filename: str) -> str:
    """Get file from cache or fetch from URL."""
    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    cache_path = CACHE_DIR / filename

    if cache_path.exists():
        print(f"  Using cached {filename}")
        return cache_path.read_text(encoding="utf-8", errors="replace")

    print(f"  Downloading {filename}...")
    content = fetch_url(url)
    cache_path.write_text(content, encoding="utf-8")
    return content


def get_ranges(nums):
    """Convert a sorted list of numbers into (start, end) ranges."""
    if not nums:
        return
    nums = sorted(set(nums))
    for _, group in itertools.groupby(enumerate(nums), lambda t: t[1] - t[0]):
        g = list(group)
        yield g[0][1], g[-1][1]


def format_ranges(nums, variable: str, indent: str = "        ") -> list[str]:
    """Format number ranges as Objective-C addCharactersInRange calls."""
    lines = []
    for start, end in get_ranges(nums):
        count = end - start + 1
        lines.append(f"{indent}[{variable} addCharactersInRange:NSMakeRange({hex(start)}, {count})];")
    return lines


def format_ranges_with_comments(nums_with_names: dict, variable: str, indent: str = "        ") -> list[str]:
    """Format number ranges with comments showing character names."""
    lines = []
    nums = sorted(nums_with_names.keys())
    for start, end in get_ranges(nums):
        count = end - start + 1
        if count == 1:
            comment = nums_with_names.get(start, "")
        else:
            start_name = nums_with_names.get(start, "")
            end_name = nums_with_names.get(end, "")
            comment = f"{start_name}...{end_name}"
        lines.append(f"{indent}[{variable} addCharactersInRange:NSMakeRange({hex(start)}, {count})];  // {comment}")
    return lines


# ============================================================================
# C code formatters (for iTermCharacterSets.c)
# ============================================================================

def split_bmp_supp(code_points):
    """Split code points into BMP (< 0x10000) and supplementary (>= 0x10000)."""
    bmp = [cp for cp in code_points if cp < 0x10000]
    supp = [cp for cp in code_points if cp >= 0x10000]
    return sorted(set(bmp)), sorted(set(supp))


def format_c_bmp_init(nums, bitmap_name, indent="        "):
    """Format code points as C setRange calls for BMP bitmap initialization."""
    lines = []
    for start, end in get_ranges(nums):
        count = end - start + 1
        lines.append(f"{indent}setRange(&{bitmap_name}, {hex(start)}, {count});")
    return lines


def format_c_supp_ranges(nums, indent="    "):
    """Format supplementary code points as C CharRange array entries."""
    lines = []
    for start, end in get_ranges(nums):
        lines.append(f"{indent}{{{hex(start)}, {hex(end)}}},")
    return lines


def parse_bidi_mirroring(content: str):
    """Parse BidiMirroring.txt into a sorted list of (code, mirror) pairs."""
    pairs = []
    for line in content.splitlines():
        line = line.split("#", 1)[0].strip()
        if not line:
            continue
        left, right = (field.strip() for field in line.split(";"))
        code = int(left, 16)
        mirror = int(right, 16)
        if code > 0xFFFF or mirror > 0xFFFF:
            # iTermBidiMirroredCounterpart maps a unichar to a unichar, and its
            # callers substitute the result in place, so a pair with either side
            # outside the BMP can't be applied. Skip the pair in both directions
            # (e.g., 221D;1DB10 and 1DB10;221D) so the table stays an involution.
            continue
        pairs.append((code, mirror))
    return sorted(pairs)


def format_bidi_mirroring_pairs(pairs, indent="    "):
    """Format (code, mirror) pairs as C uint16_t array entries."""
    return [f"{indent}{{0x{code:04X}, 0x{mirror:04X}}}," for code, mirror in pairs]


# ============================================================================
# Parsers for Unicode data files
# ============================================================================

def parse_unicode_data(content: str) -> dict:
    """
    Parse UnicodeData.txt and return a dict with:
    - 'by_code': {code_point: {'name': str, 'gc': str, 'bidi': str}}
    """
    result = {}
    for line in content.splitlines():
        if not line or line.startswith("#"):
            continue
        fields = line.split(";")
        if len(fields) < 5:
            continue
        try:
            code = int(fields[0], 16)
            result[code] = {
                'name': fields[1],
                'gc': fields[2],
                'bidi': fields[4]
            }
        except ValueError:
            continue
    return result


def parse_derived_props(content: str, prop_name: str) -> set[int]:
    """Parse DerivedCoreProperties.txt for a specific property."""
    prop_re = re.compile(r"^\s*([0-9A-Fa-f]{4,6})(?:\.\.([0-9A-Fa-f]{4,6}))?\s*;\s*(\S+)")
    result = set()
    for line in content.splitlines():
        m = prop_re.match(line)
        if not m:
            continue
        start_s, end_s, name = m.groups()
        if name != prop_name:
            continue
        start = int(start_s, 16)
        end = start if end_s is None else int(end_s, 16)
        result.update(range(start, end + 1))
    return result


def parse_property_values(content: str) -> dict[int, str]:
    """Parse a UCD file of `code point or range ; value` lines into {code point: value}."""
    prop_re = re.compile(r"^\s*([0-9A-Fa-f]{4,6})(?:\.\.([0-9A-Fa-f]{4,6}))?\s*;\s*(\S+)")
    result = {}
    for line in content.splitlines():
        m = prop_re.match(line)
        if not m:
            continue
        start_s, end_s, value = m.groups()
        start = int(start_s, 16)
        end = start if end_s is None else int(end_s, 16)
        for code in range(start, end + 1):
            result[code] = value
    return result


def cross_cell_shaping_codes(unicode_data: dict,
                             scripts_content: str,
                             indic_syllabic_category_content: str,
                             joining_type_content: str) -> list[int]:
    """
    Code points of the scripts whose shaping joins letters in different cells.

    A terminal gives each letter its own cell. The GPU renderer draws most text one cell at a
    time, which is enough when a cluster is one letter plus marks: a nonspacing mark shares its
    letter's cell, and a spacing mark, which gets a cell of its own, is drawn together with the
    letter in the cell before it. It isn't enough when shaping joins separate letters, so the
    renderer shapes those scripts' text with Core Text instead. A script joins letters if
    - it has a character that forms conjuncts or stacks from separate letters
      (Indic_Syllabic_Category Virama or Invisible_Stacker, like Devanagari's virama or Khmer's
      coeng; a Pure_Killer only silences one letter), or
    - its letters join cursively (Joining_Type Dual_Joining, like Mongolian).
    Right-to-left scripts are left out: the renderer already shapes their text as part of its
    bidi support. A script is right-to-left if most of its letters with a strong direction have
    bidi class R or AL. Common and Inherited aren't scripts of their own and are left out.
    """
    script_of = parse_property_values(scripts_content)
    indic_syllabic_category = parse_property_values(indic_syllabic_category_content)
    joining_type = parse_property_values(joining_type_content)

    codes_by_script = {}
    for code, script in script_of.items():
        codes_by_script.setdefault(script, []).append(code)

    def is_rtl(script):
        directions = [unicode_data[code]['bidi'] for code in codes_by_script[script]
                      if code in unicode_data and unicode_data[code]['bidi'] in ("L", "R", "AL")]
        return sum(d in ("R", "AL") for d in directions) * 2 > len(directions)

    joining_scripts = (
        {script_of[code] for code, category in indic_syllabic_category.items()
         if category in ("Virama", "Invisible_Stacker") and code in script_of}
        | {script_of[code] for code, value in joining_type.items()
           if value == "D" and code in script_of}
    ) - {"Common", "Inherited"}
    chosen = {script for script in joining_scripts if not is_rtl(script)}
    return sorted(code for script in chosen for code in codes_by_script[script])


def parse_emoji_data(content: str, prop_name: str) -> set[int]:
    """Parse emoji-data.txt for a specific property."""
    result = set()
    for line in content.splitlines():
        # Remove comments
        if "#" in line:
            line = line[:line.index("#")]
        line = line.strip()
        if not line:
            continue

        parts = line.split(";")
        if len(parts) < 2:
            continue

        prop = parts[1].strip()
        if prop != prop_name:
            continue

        # Parse code point range
        range_part = parts[0].strip()
        if ".." in range_part:
            start_s, end_s = range_part.split("..")
            start = int(start_s, 16)
            end = int(end_s, 16)
            result.update(range(start, end + 1))
        else:
            result.add(int(range_part, 16))

    return result


def parse_emoji_sequences_vs16(content: str) -> set[int]:
    """Parse emoji-sequences.txt for emoji that accept VS16."""
    result = set()
    for line in content.splitlines():
        if line.startswith("#"):
            continue
        parts = line.split(";")
        if len(parts) < 1:
            continue
        sequences = parts[0].split()
        if len(sequences) >= 2 and sequences[1].upper() == "FE0F":
            try:
                code = int(sequences[0], 16)
                result.add(code)
            except ValueError:
                continue
    return result


def parse_idn_chars(content: str) -> list[int]:
    """Parse idn-chars.txt for IDN characters."""
    values = []
    category = None
    last_was_empty = False
    is_comment = False

    for line in content.splitlines():
        if len(line.strip()) == 0:
            last_was_empty = True
            continue

        is_comment = line.startswith("#")
        if last_was_empty and is_comment:
            category = line[1:].strip()
        last_was_empty = False

        if is_comment:
            continue

        if category in ["IDN-Deleted", "IDN-Illegal"]:
            continue

        # Remove comments
        if "#" in line:
            line = line[:line.index("#")]

        parts = line.split(";")
        if len(parts) == 0:
            continue

        parts = parts[0].strip().split("..")
        try:
            value = int(parts[0], 16)
        except (ValueError, IndexError):
            continue

        if len(parts) == 1:
            values.append(value)
        elif len(parts) == 2:
            count = int(parts[1], 16) - int(parts[0], 16) + 1
            for i in range(count):
                values.append(value + i)

    return values


# ============================================================================
# Character set generators
# ============================================================================

def generate_idn_characters(idn_content: str) -> list[str]:
    """Generate idnCharacters method."""
    values = parse_idn_chars(idn_content)
    return format_ranges(values, "set")


def generate_emoji_default_text_presentation(emoji_data_content: str) -> list[str]:
    """Generate emojiWithDefaultTextPresentation (Emoji - Emoji_Presentation)."""
    all_emoji = parse_emoji_data(emoji_data_content, "Emoji")
    emoji_presentation = parse_emoji_data(emoji_data_content, "Emoji_Presentation")
    text_presentation = sorted(all_emoji - emoji_presentation)
    return format_ranges(text_presentation, "textPresentation")


def generate_emoji_default_emoji_presentation(emoji_data_content: str) -> tuple[list[str], int]:
    """Generate emojiWithDefaultEmojiPresentation and return min code point."""
    emoji_presentation = parse_emoji_data(emoji_data_content, "Emoji_Presentation")
    if not emoji_presentation:
        raise ValueError("No Emoji_Presentation characters found - emoji-data.txt may be corrupt")
    codes = sorted(emoji_presentation)
    min_code = min(codes)
    return format_ranges(codes, "emojiPresentation"), min_code


def generate_strong_rtl_codes(unicode_data: dict) -> list[str]:
    """Generate strongRTLCodePoints method."""
    bidi_classes = {"R", "AL"}
    codes_with_names = {
        code: info['name']
        for code, info in unicode_data.items()
        if info['bidi'] in bidi_classes
    }
    return format_ranges_with_comments(codes_with_names, "mutableCharacterSet")


def generate_strong_ltr_codes(unicode_data: dict) -> list[str]:
    """Generate strongLTRCodePoints method."""
    codes_with_names = {
        code: info['name']
        for code, info in unicode_data.items()
        if info['bidi'] == "L"
    }
    return format_ranges_with_comments(codes_with_names, "mutableCharacterSet")


# ============================================================================
# Main generation
# ============================================================================

def main():
    script_dir = Path(__file__).parent
    repo_root = script_dir.parent
    objc_template_path = script_dir / "NSCharacterSet+iTerm.m.template"
    objc_output_path = repo_root / "sources" / "Categories" / "NSCharacterSet+iTerm.m"
    c_template_path = script_dir / "iTermCharacterSets.m.template"
    c_output_path = repo_root / "sources" / "CharacterSets" / "iTermCharacterSets.m"

    print("Downloading Unicode data files...")
    unicode_data_content = get_cached_or_fetch(UNICODE_DATA_URL, "UnicodeData.txt")
    derived_props_content = get_cached_or_fetch(DERIVED_CORE_PROPS_URL, "DerivedCoreProperties.txt")
    emoji_data_content = get_cached_or_fetch(EMOJI_DATA_URL, "emoji-data.txt")
    emoji_sequences_content = get_cached_or_fetch(EMOJI_SEQUENCES_URL, "emoji-sequences.txt")
    idn_content = get_cached_or_fetch(IDN_CHARS_URL, "idn-chars.txt")
    hangul_syllable_type_content = get_cached_or_fetch(HANGUL_SYLLABLE_TYPE_URL, "HangulSyllableType.txt")
    bidi_mirroring_content = get_cached_or_fetch(BIDI_MIRRORING_URL, "BidiMirroring.txt")
    grapheme_break_content = get_cached_or_fetch(GRAPHEME_BREAK_PROPERTY_URL, "GraphemeBreakProperty.txt")
    scripts_content = get_cached_or_fetch(SCRIPTS_URL, "Scripts.txt")
    indic_syllabic_category_content = get_cached_or_fetch(INDIC_SYLLABIC_CATEGORY_URL, "IndicSyllabicCategory.txt")
    joining_type_content = get_cached_or_fetch(DERIVED_JOINING_TYPE_URL, "DerivedJoiningType.txt")

    print("Parsing Unicode data...")
    unicode_data = parse_unicode_data(unicode_data_content)

    print("Generating character sets...")

    # Generate Objective-C character sets (for NSCharacterSet+iTerm.m)
    idn_ranges = generate_idn_characters(idn_content)
    text_presentation_ranges = generate_emoji_default_text_presentation(emoji_data_content)
    emoji_presentation_ranges, min_emoji_code = generate_emoji_default_emoji_presentation(emoji_data_content)
    strong_rtl_ranges = generate_strong_rtl_codes(unicode_data)
    strong_ltr_ranges = generate_strong_ltr_codes(unicode_data)

    # ---- Generate NSCharacterSet+iTerm.m ----

    print("Reading ObjC template...")
    objc_template = objc_template_path.read_text(encoding="utf-8")

    print("Substituting ObjC values...")
    objc_replacements = {
        "{{IDN_RANGES}}": "\n".join(idn_ranges),
        "{{EMOJI_TEXT_PRESENTATION_RANGES}}": "\n".join(text_presentation_ranges),
        "{{EMOJI_PRESENTATION_RANGES}}": "\n".join(emoji_presentation_ranges),
        "{{STRONG_RTL_RANGES}}": "\n".join(strong_rtl_ranges),
        "{{STRONG_LTR_RANGES}}": "\n".join(strong_ltr_ranges),
        "{{MIN_EMOJI_PRESENTATION_CODE}}": hex(min_emoji_code),
    }

    objc_output = objc_template
    for placeholder, value in objc_replacements.items():
        objc_output = objc_output.replace(placeholder, value)

    print(f"Writing {objc_output_path}...")
    objc_output_path.write_text(objc_output, encoding="utf-8")

    # ---- Generate iTermCharacterSets.c ----

    print("Generating C character set data...")

    # Get raw code point sets for C generation
    ignorable_codes = sorted(
        parse_derived_props(derived_props_content, "Default_Ignorable_Code_Point") - {0x200b}
    )
    spacing_combining_codes = sorted(
        code for code, info in unicode_data.items() if info['gc'] == 'Mc'
    )

    vs16_emoji = parse_emoji_sequences_vs16(emoji_sequences_content)
    all_emoji = parse_emoji_data(emoji_data_content, "Emoji")
    emoji_presentation = parse_emoji_data(emoji_data_content, "Emoji_Presentation")
    emoji_vs16_codes = sorted(vs16_emoji | (all_emoji - emoji_presentation))
    emoji_modifier_base_codes = sorted(parse_emoji_data(emoji_data_content, "Emoji_Modifier_Base"))

    bidi_classes = {"R", "AL", "AN", "RLE", "RLO", "RLI", "FSI", "PDF", "PDI", "LRE", "LRO", "LRI"}
    rtl_codes = sorted(
        code for code, info in unicode_data.items() if info['bidi'] in bidi_classes
    )

    # codePointsWithOwnCell = baseCharacters + spacingCombiningMarks + modifierLetters
    # baseCharacters = Grapheme_Base - Default_Ignorable_Code_Point
    grapheme_base = parse_derived_props(derived_props_content, "Grapheme_Base")
    default_ignorable = parse_derived_props(derived_props_content, "Default_Ignorable_Code_Point")
    base_codes = grapheme_base - default_ignorable
    modifier_letter_codes = set(
        code for code, info in unicode_data.items() if info['gc'] == 'Lm'
    )
    # Conjoining Hangul jamo (Hangul_Syllable_Type L, V, T) are Grapheme_Base, so
    # they land in the own-cell set above. But UAX #29 rules GB6-GB8 forbid breaking
    # within an L(+)V(+T) sequence, and CFStringGetRangeOfComposedCharactersAtIndex
    # already groups such a sequence into one grapheme cluster. Letting the own-cell
    # scan re-split it renders decomposed Hangul (e.g. from HFS+ filenames, printf
    # '가') as separate letters with the wrong width. Exclude conjoining
    # jamo so a mid-cluster jamo stays attached. Precomposed syllables (LV/LVT,
    # U+AC00..U+D7A3) are single code points and keep their own cell.
    conjoining_jamo = (
        parse_derived_props(hangul_syllable_type_content, "L")
        | parse_derived_props(hangul_syllable_type_content, "V")
        | parse_derived_props(hangul_syllable_type_content, "T")
    )
    # Regional indicators are Grapheme_Base for the same reason and need the same
    # exclusion. UAX #29 rules GB12/GB13 pair them up, so a flag emoji is one cluster that
    # CFStringGetRangeOfComposedCharactersAtIndex already segments correctly (including a
    # trailing odd indicator, which stands alone). Letting the own-cell scan re-split a
    # pair made a flag four columns wide instead of two: each indicator became its own
    # cell and the fullWidthFlags rule then doubled each one. See issue 13070.
    #
    # Note that emoji modifiers (skin tones) are Grapheme_Base too and are NOT excluded
    # here. They have Grapheme_Cluster_Break=Extend, so Apple attaches one to whatever
    # precedes it, valid base or not, and CoreText draws a separate swatch glyph when the
    # sequence is not a real emoji modifier sequence. Excluding them outright would
    # collapse "A" + modifier into a single cell and overlap the swatch. Instead,
    # iTermFindFirstCodePointWithOwnCell declines to split a modifier that follows an
    # Emoji_Modifier_Base, using the table generated from emoji_modifier_base_codes.
    # See issue 13079.
    regional_indicators = parse_derived_props(grapheme_break_content, "Regional_Indicator")
    own_cell_codes = sorted(
        (base_codes | set(spacing_combining_codes) | modifier_letter_codes)
        - conjoining_jamo
        - regional_indicators
    )

    cross_cell_codes = cross_cell_shaping_codes(unicode_data,
                                                scripts_content,
                                                indic_syllabic_category_content,
                                                joining_type_content)
    if not cross_cell_codes:
        sys.exit("No scripts need cross-cell shaping; the Unicode data files changed format?")

    # Split into BMP and supplementary for each set
    ignorable_bmp, ignorable_supp = split_bmp_supp(ignorable_codes)
    scm_bmp, scm_supp = split_bmp_supp(spacing_combining_codes)
    vs16_bmp, vs16_supp = split_bmp_supp(emoji_vs16_codes)
    rtl_bmp, rtl_supp = split_bmp_supp(rtl_codes)
    own_cell_bmp, own_cell_supp = split_bmp_supp(own_cell_codes)
    cross_cell_bmp, cross_cell_supp = split_bmp_supp(cross_cell_codes)

    bidi_mirroring_pairs = parse_bidi_mirroring(bidi_mirroring_content)

    print("Reading C template...")
    c_template = c_template_path.read_text(encoding="utf-8")

    print("Substituting C values...")
    c_replacements = {
        "{{IGNORABLE_SUPP_RANGES}}": "\n".join(format_c_supp_ranges(ignorable_supp)),
        "{{SPACING_COMBINING_MARKS_SUPP_RANGES}}": "\n".join(format_c_supp_ranges(scm_supp)),
        "{{EMOJI_VS16_SUPP_RANGES}}": "\n".join(format_c_supp_ranges(vs16_supp)),
        "{{RTL_SUPP_RANGES}}": "\n".join(format_c_supp_ranges(rtl_supp)),
        "{{CODE_POINTS_WITH_OWN_CELL_SUPP_RANGES}}": "\n".join(format_c_supp_ranges(own_cell_supp)),
        "{{EMOJI_MODIFIER_BASE_RANGES}}": "\n".join(format_c_supp_ranges(emoji_modifier_base_codes)),
        "{{IGNORABLE_BMP_INIT}}": "\n".join(format_c_bmp_init(ignorable_bmp, "sIgnorableBMP")),
        "{{SPACING_COMBINING_MARKS_BMP_INIT}}": "\n".join(format_c_bmp_init(scm_bmp, "sSpacingCombiningMarksBMP")),
        "{{EMOJI_VS16_BMP_INIT}}": "\n".join(format_c_bmp_init(vs16_bmp, "sEmojiAcceptingVS16BMP")),
        "{{RTL_BMP_INIT}}": "\n".join(format_c_bmp_init(rtl_bmp, "sRTLBMP")),
        "{{CODE_POINTS_WITH_OWN_CELL_BMP_INIT}}": "\n".join(format_c_bmp_init(own_cell_bmp, "sCodePointsWithOwnCellBMP")),
        "{{BIDI_MIRRORING_PAIRS}}": "\n".join(format_bidi_mirroring_pairs(bidi_mirroring_pairs)),
        "{{BIDI_MIRRORING_PAIR_COUNT}}": str(len(bidi_mirroring_pairs)),
        "{{CROSS_CELL_SHAPING_SUPP_RANGES}}": "\n".join(format_c_supp_ranges(cross_cell_supp)),
        "{{CROSS_CELL_SHAPING_BMP_INIT}}": "\n".join(format_c_bmp_init(cross_cell_bmp, "sCrossCellShapingBMP")),
        "{{MIN_CROSS_CELL_SHAPING_CODE_POINT}}": hex(cross_cell_codes[0]),
        "{{UNICODE_VERSION}}": UNICODE_VERSION,
    }

    c_output = c_template
    for placeholder, value in c_replacements.items():
        c_output = c_output.replace(placeholder, value)

    print(f"Writing {c_output_path}...")
    c_output_path.write_text(c_output, encoding="utf-8")

    print("Done!")
    print(f"\nTo refresh the cache, delete: {CACHE_DIR}")


if __name__ == "__main__":
    main()
