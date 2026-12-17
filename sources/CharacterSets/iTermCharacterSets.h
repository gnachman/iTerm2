//
//  iTermCharacterSets.h
//  iTerm2
//
//  Fast character set membership tests using bitmaps and binary search.
//  Replaces NSCharacterSet lookups in StringToScreenChars hot path.
//

#ifndef iTermCharacterSets_h
#define iTermCharacterSets_h

#import <Foundation/Foundation.h>

// Check if a code point is a default ignorable character.
// The zeroWidthSpaceAdvancesCursor parameter controls whether U+200B is ignorable.
BOOL iTermIsIgnorableCharacter(uint32_t cp, BOOL zeroWidthSpaceAdvancesCursor);

// Check if a code point is a spacing combining mark (gc=Mc).
BOOL iTermIsSpacingCombiningMark(uint32_t cp);

// Check if a code point is an emoji that accepts VS16 (U+FE0F).
BOOL iTermIsEmojiAcceptingVS16(uint32_t cp);

// Check if a code point is an emoji modifier (Fitzpatrick skin tone, U+1F3FB..U+1F3FF).
NS_INLINE BOOL iTermIsEmojiModifier(uint32_t cp) {
    return cp >= 0x1F3FB && cp <= 0x1F3FF;
}

// Check if a code point has Emoji_Modifier_Base, i.e., an emoji modifier following it
// forms an emoji modifier sequence.
BOOL iTermIsEmojiModifierBase(uint32_t cp);

// Check if a code point is a modifier forcing full-width rendition
// (VS16 or skin tone modifier).
NS_INLINE BOOL iTermIsModifierForcingFullWidth(uint32_t cp) {
    return cp == 0xFE0F || iTermIsEmojiModifier(cp);
}

// Check if a code point is an RTL-indicating code point.
BOOL iTermIsRTLCodePoint(uint32_t cp);

// Scan a CFString for any RTL code point. Returns YES if found.
BOOL iTermStringContainsRTL(CFStringRef s);

// Scan a CFString for any modifier forcing full-width rendition.
// Returns YES if it contains VS16 (U+FE0F) or skin tone modifiers.
BOOL iTermStringContainsModifierForcingFullWidth(CFStringRef s);

// Scan a CFString for any spacing combining mark (gc=Mc). Returns YES if found.
BOOL iTermStringContainsSpacingCombiningMark(CFStringRef s);

// Check if a code point should have its own cell.
// This is the union of Grapheme_Base - Default_Ignorable, spacing combining marks, and modifier letters.
BOOL iTermIsCodePointWithOwnCell(uint32_t cp);

// Check if a code point belongs to a script whose shaping joins letters in different cells:
// conjuncts and stacks formed through a virama or stacker (Devanagari, Khmer, Myanmar, ...) or
// left-to-right cursive joining (Mongolian, Phags-pa). Drawing such text one cell at a time
// can't form those joins. Right-to-left scripts are excluded because they are shaped as part of
// bidi support. Derived from the Unicode data by tools/generate_nscharacterset.py.
BOOL iTermCodePointNeedsCrossCellShaping(uint32_t cp);

// No code point below this needs cross-cell shaping.
extern const uint32_t iTermMinimumCrossCellShapingCodePoint;

// Find the first code point with its own cell in a UTF-16 buffer.
// When aggressive is YES, checks against the full codePointsWithOwnCell set
// (Grapheme_Base - Default_Ignorable + spacing combining marks + modifier letters),
// except that an emoji modifier following an Emoji_Modifier_Base does not count.
// chars[start - 1] must be valid; it is the start of the grapheme cluster being split.
// When aggressive is NO, only checks for 0xFF9E and 0xFF9F.
// When joinCrossCellSpacingMarks is YES, a spacing combining mark in a script that needs
// cross-cell shaping (such as Devanagari's ा and ो) does not count: it stays in its base
// letter's cell, which is what wcwidth assumes. The natural-width layout draws such cells.
// Returns the UTF-16 index of the first match, or kCFNotFound.
CFIndex iTermFindFirstCodePointWithOwnCell(const UniChar *chars,
                                           CFIndex start,
                                           CFIndex length,
                                           BOOL aggressive,
                                           BOOL joinCrossCellSpacingMarks);

// YES if cp is a spacing combining mark in a script that needs cross-cell shaping.
BOOL iTermIsCrossCellSpacingCombiningMark(uint32_t cp);

// Returns the Bidi_Mirroring_Glyph counterpart of cp (e.g. '(' -> ')'), or cp
// itself if it has none. Implements rule L4 of the Unicode bidirectional
// algorithm: a mirrorable character whose resolved direction is right-to-left
// must be drawn as its counterpart. Display-time only; the model keeps the
// logical character.
unichar iTermBidiMirroredCounterpart(unichar cp);

#endif /* iTermCharacterSets_h */
