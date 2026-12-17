/*
 **  ScreenChar.m
 **
 **  Copyright (c) 2011
 **
 **  Author: George Nachman
 **
 **  Project: iTerm2
 **
 **  Description: Code related to screen_char_t. Most of this has to do with
 **    storing multiple code points together in one cell by using a "color
 **    palette" approach where the code point can be used as an index into a
 **    string table, and the strings can have surrogate pairs and combining
 **    marks.
 **
 **  This program is free software; you can redistribute it and/or modify
 **  it under the terms of the GNU General Public License as published by
 **  the Free Software Foundation; either version 2 of the License, or
 **  (at your option) any later version.
 **
 **  This program is distributed in the hope that it will be useful,
 **  but WITHOUT ANY WARRANTY; without even the implied warranty of
 **  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 **  GNU General Public License for more details.
 **
 **  You should have received a copy of the GNU General Public License
 **  along with this program; if not, write to the Free Software
 **  Foundation, Inc., 675 Mass Ave, Cambridge, MA 02139, USA.
 */

#import "ScreenChar.h"

#import "DebugLogging.h"
#import "iTermCharacterSets.h"
#import "charmaps.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermImageInfo.h"
#import "iTermMalloc.h"
#import "NSArray+iTerm.h"
#import "NSCharacterSet+iTerm.h"
#import "NSDictionary+iTerm.h"
#import "NSStringITerm.h"
#import "ScreenChar.h"

static NSString *const kScreenCharComplexCharMapKey = @"Complex Char Map";
static NSString *const kScreenCharSpacingCombiningMarksKey = @"Spacing Combining Marks";
static NSString *const kScreenCharInverseComplexCharMapKey = @"Inverse Complex Char Map";
static NSString *const kScreenCharImageMapKey = @"Image Map";
static NSString *const kScreenCharCCMNextKeyKey = @"Next Key";
static NSString *const kScreenCharHasWrappedKey = @"Has Wrapped";

static iTermComplexCharRegistry *GetComplexCharRegistry(void) {
    static iTermComplexCharRegistry *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [iTermComplexCharRegistry sharedInstance];
    });
    return instance;
}

iTermTriState iTermTriStateFromBool(BOOL b) {
    return b ? iTermTriStateTrue : iTermTriStateFalse;
}

@interface iTermStringLine()
@property(nonatomic, strong) NSString *stringValue;
@end

@implementation iTermStringLine {
    unichar *_backingStore;
    int *_deltas;
    int _length;
}

+ (iTermStringLine *)stringLineWithString:(NSString *)string {
    screen_char_t screenChars[string.length];
    memset(screenChars, 0, string.length * sizeof(screen_char_t));
    for (int i = 0; i < string.length; i++) {
        screenChars[i].code = [string characterAtIndex:i];
        screenChars[i].complexChar = NO;
    }
    return [[self alloc] initWithScreenChars:screenChars length:string.length];
}

+ (instancetype)bell {
    static iTermStringLine *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] initWithLength:1 stringValue:@"\a"];
    });
    return instance;
}

- (instancetype)initWithLength:(int)length stringValue:(NSString *)stringValue {
    self = [super init];
    if (self) {
        _length = length;
        _stringValue = stringValue;
        _deltas = iTermCalloc(length, sizeof(int));
    }
    return self;
}

- (instancetype)initWithScreenChars:(const screen_char_t *)screenChars
                             length:(NSInteger)length {
    self = [super init];
    if (self) {
        _length = length;
        _stringValue = ScreenCharArrayToString(screenChars,
                                               0,
                                               length,
                                               &_backingStore,
                                               &_deltas);
    }
    return self;
}

- (void)dealloc {
    if (_backingStore) {
        free(_backingStore);
    }
    if (_deltas) {
        free(_deltas);
    }
}

- (NSRange)rangeOfScreenCharsForRangeInString:(NSRange)rangeInString {
    if (_length == 0) {
        return NSMakeRange(NSNotFound, 0);
    }

    // Convert to signed types because subtraction is used later on.
    const NSInteger location = rangeInString.location;
    const NSInteger length = rangeInString.length;
    NSInteger indexInScreenCharsOfFirstCharInRange = location + _deltas[MIN(_length - 1, location)];
    if (length == 0) {
        return NSMakeRange(indexInScreenCharsOfFirstCharInRange, 0);
    }

    const NSInteger indexInStringOfLastCharInRange = location + length - 1;
    const NSInteger indexInScreenCharsOfLastCharInRange =
        indexInStringOfLastCharInRange + _deltas[MIN(_length - 1, indexInStringOfLastCharInRange)];
    const NSInteger numberOfScreenChars =
        indexInScreenCharsOfLastCharInRange - indexInScreenCharsOfFirstCharInRange + 1;
    return NSMakeRange(indexInScreenCharsOfFirstCharInRange, numberOfScreenChars);
}

@end

NSString *ComplexCharToStr(int key) {
    return [GetComplexCharRegistry() stringFor:key];
}

BOOL ComplexCharCodeIsSpacingCombiningMark(unichar code) {
    return [GetComplexCharRegistry() codeIsSpacingCombiningMark:code];
}

NSString* ScreenCharToKittyPlaceholder(const screen_char_t *const sct) {
    return [GetComplexCharRegistry() charToKittyPlaceholder:*sct];
}

NSString *ScreenCharToStr(const screen_char_t *const sct) {
    return [GetComplexCharRegistry() charToString:*sct];
}

NSString *CharToStr(unichar code, BOOL isComplex) {
    return [GetComplexCharRegistry() stringForCode:code isComplex:isComplex];
}

UTF32Char BaseCharacterForComplexChar(unichar code) {
    return [GetComplexCharRegistry() baseCharacterForComplexCode:code];
}

int ExpandScreenChar(const screen_char_t *sct, unichar* dest) {
    if (!sct[0].complexChar) {
        // Fast path
        *dest = sct[0].code;
        return 1;
    }
    return [GetComplexCharRegistry() expandScreenChar:sct[0] to:dest];
}

screen_char_t ImageCharForNewImage(NSString *name,
                                   int width,
                                   int height,
                                   BOOL preserveAspectRatio,
                                   NSEdgeInsets inset) {
    [[iTermScreenCharGeneration counter] advance];
    const unichar newKey = [GetComplexCharRegistry() nextCode];

    screen_char_t c;
    memset(&c, 0, sizeof(c));
    c.image = 1;
    c.virtualPlaceholder = 0;
    c.code = newKey;

    iTermImageInfo *imageInfo = [[iTermImageInfo alloc] initWithCode:c.code];
    imageInfo.filename = name;
    imageInfo.preserveAspectRatio = preserveAspectRatio;
    imageInfo.size = NSMakeSize(width, height);
    imageInfo.inset = inset;
    [[iTermImageRegistry sharedInstance] assignCode:c.code toImageInfo:imageInfo];
    DLog(@"Assign %@ to image code %@", imageInfo, @(c.code));

    return c;
}

void SetPositionInImageChar(screen_char_t *charPtr, int x, int y)
{
    charPtr->foregroundColor = x;
    charPtr->backgroundColor = y;
}

void SetDecodedImage(unichar code, iTermImage *image, NSData *data) {
    [[iTermImageRegistry sharedInstance] setData:data forImage:image code:code];
    if ([iTermAdvancedSettingsModel restoreWindowContents]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [NSApp invalidateRestorableState];
        });
    }
}

void ReleaseImage(unichar code) {
    [[iTermImageRegistry sharedInstance] removeCode:code];
}

id<iTermImageInfoReading> GetImageInfo(unichar code) {
    return [[iTermImageRegistry sharedInstance] infoForCode:code];
}

iTermImageInfo *GetMutableImageInfo(unichar code) {
    return [[iTermImageRegistry sharedInstance] infoForCode:code];
}

VT100GridCoord GetPositionOfImageInChar(screen_char_t c) {
    return VT100GridCoordMake(c.foregroundColor,
                              c.backgroundColor);
}

unichar AppendToComplexChar(unichar key, unichar codePoint) {
    return [GetComplexCharRegistry() appendCodePoint:codePoint to:key];
}

void SetComplexCharInScreenChar(screen_char_t *screenChar,
                                NSString *theString,
                                iTermUnicodeNormalization normalization,
                                BOOL isSpacingCombiningMark) {
    return [GetComplexCharRegistry() setComplexCharIn:screenChar
                                               string:theString
                                        normalization:normalization
                               isSpacingCombiningMark:isSpacingCombiningMark];
}

void AppendToChar(screen_char_t *dest, unichar c) {
    if (dest->complexChar) {
        dest->code = AppendToComplexChar(dest->code, c);
    } else {
        unichar chars[2] = { dest->code, c };
        NSString *combined = [[NSString alloc] initWithCharacters:chars length:sizeof(chars) / sizeof(*chars)];
        SetComplexCharInScreenChar(dest,
                                   combined,
                                   iTermUnicodeNormalizationNone, NO);
    }
}

BOOL StringContainsCombiningMark(NSString *s) {
    if (s.length < 2) {
        return NO;
    }
    __block BOOL result = NO;
    [s enumerateComposedCharacters:^(NSRange range, unichar simple, NSString *complexString, BOOL *stop) {
        if (range.length == 1) {
            // Definitely no combining mark here.
            return;
        } else if (range.length == 2) {
            // Could be a surrogate pair or a BMP base character plus combining mark.
            unichar c = [s characterAtIndex:range.location + 1];
            result = !IsLowSurrogate(c);
            *stop = result;
        } else if (range.length > 2) {
            // Must have a combining mark
            result = YES;
            *stop = YES;
        }
    }];
    return result;
}

/*
 * TODO: Use the standard functions for these things:
 *
 * CFStringIsSurrogateHighCharacter
 * CFStringIsSurrogateLowCharacter
 * CFStringGetLongCharacterForSurrogatePair
 * CFStringGetSurrogatePairForLongCharacter
 */

UTF32Char DecodeSurrogatePair(unichar high, unichar low) {
    return 0x10000 + (high - 0xd800) * 0x400 + (low - 0xdc00);
}

BOOL IsLowSurrogate(unichar c) {
    // http://en.wikipedia.org/wiki/Mapping_of_Unicode_characters#Surrogates
    return c >= 0xdc00 && c <= 0xdfff;
}

BOOL IsHighSurrogate(unichar c)
{
    // http://en.wikipedia.org/wiki/Mapping_of_Unicode_characters#Surrogates
    return c >= 0xd800 && c <= 0xdbff;
}

NSString* ScreenCharArrayToString(const screen_char_t *screenChars,
                                  int start,
                                  int end,
                                  unichar** backingStorePtr,
                                  int** deltasPtr) {
    return ScreenCharArrayToStringWithInteriorNulsAsSpaces(screenChars,
                                                           start,
                                                           end,
                                                           backingStorePtr,
                                                           deltasPtr,
                                                           NO);
}

static BOOL ScreenCharIsNul(const screen_char_t *c) {
    return !c->image && !c->complexChar && c->code == 0;
}

NSString* ScreenCharArrayToStringWithInteriorNulsAsSpaces(const screen_char_t *screenChars,
                                                          int start,
                                                          int end,
                                                          unichar** backingStorePtr,
                                                          int** deltasPtr,
                                                          BOOL interiorNulsAsSpaces) {
    // A cell the cursor moved over without writing is a nul. It looks like a space, so
    // when asked, convert nuls that come before the last non-nul cell into spaces.
    // Trailing nuls are left alone. This is still one unichar per cell, so it does not
    // affect deltas.
    int interiorEnd = start;
    if (interiorNulsAsSpaces) {
        interiorEnd = end;
        while (interiorEnd > start && ScreenCharIsNul(&screenChars[interiorEnd - 1])) {
            --interiorEnd;
        }
    }
    const int lineLength = end - start;
    unichar* charHaystack = iTermMalloc(sizeof(unichar) * lineLength * kMaxParts + 1);
    *backingStorePtr = charHaystack;
    int* deltas = iTermMalloc(sizeof(int) * (lineLength * kMaxParts + 1));
    *deltasPtr = deltas;
    // The 'deltas' array gives the difference in position between the screenChars
    // and the charHaystack. The formula to convert an index in the charHaystack
    // 'i' into an index in the screenChars 'r' is:
    //     r = i + deltas[i]
    //
    // Array of screen_char_t with some double-width characters, where DWC_RIGHT is
    // shown as '-', and d & f have combining marks/surrogate pairs (not shown here):
    // 0123456789
    // ab-c-de-fg
    //
    // charHaystack, with combining marks/low surrogates shown as '*':
    // 0123456789A
    // abcd**ef**g
    //
    // Mapping:
    // charHaystack index i -> screenChars index  deltas[i]
    // 0 -> 0   (a@0->a@0)                        0
    // 1 -> 1   (b@1->b-@1)                       0
    // 2 -> 3   (c@2->c-@3)                       1
    // 3 -> 5   (d@3->d@5)                        2
    // 4 -> 5   (*@4->d@5)                        1
    // 5 -> 5   (*@5->d@5)                        0
    // 6 -> 6   (e@6->e-@6)                       0
    // 7 -> 8   (f@7->f@8)                        1
    // 8 -> 8   (*@8->f@8)                        0
    // 9 -> 8   (*@9->f@8)                       -1
    // A -> 9   (g@A->g@9)                       -1
    //
    // Note that delta is just the difference of the indices.
    //
    // screen_char_t[i + deltas[i]] begins its run at charHaystack[i]
    // CharHaystackIndexToScreenCharTIndex(i) : i + deltas[i]
    int delta = 0;
    int o = 0;
    for (int i = start; i < end; ++i) {
        const unichar c = screenChars[i].code;
        if (screenChars[i].image || (!screenChars[i].complexChar && c >= ITERM2_PRIVATE_BEGIN && c <= ITERM2_PRIVATE_END)) {
            // Skip private-use characters which signify things like double-width characters and
            // tab fillers.
            ++delta;
        } else {
            int len;
            if (i < interiorEnd && ScreenCharIsNul(&screenChars[i])) {
                charHaystack[o] = ' ';
                len = 1;
            } else {
                len = ExpandScreenChar(&screenChars[i], charHaystack + o);
            }
            ++delta;
            for (int j = o; j < o + len; ++j) {
                deltas[j] = --delta;
            }
            o += len;
        }
    }
    deltas[o] = delta;

    return CharArrayToString(charHaystack, o);
}

NSString* CharArrayToString(unichar* charHaystack, int o)
{
    // I have no idea why NSUnicodeStringEncoding doesn't work, but it has
    // the wrong endianness on x86. Perhaps it's a relic of PPC days? Anyway,
    // LittleEndian seems to work on my x86, and BigEndian works under Rosetta
    // with a ppc-only binary. Oddly, testing for defined(LITTLE_ENDIAN) does
    // not produce the correct results under ppc+Rosetta.
    const NSStringEncoding encoding = NSUTF16LittleEndianStringEncoding;
    return [[NSString alloc] initWithBytesNoCopy:charHaystack
                                          length:o * sizeof(unichar)
                                        encoding:encoding
                                    freeWhenDone:NO];
}

void DumpScreenCharArray(screen_char_t* screenChars, int lineLength) {
    NSLog(@"%@", ScreenCharArrayToStringDebug(screenChars, lineLength));
}

NSString* ScreenCharArrayToStringDebug(const screen_char_t *screenChars,
                                       int lineLength) {
    while (lineLength > 0 && screenChars[lineLength - 1].code == 0) {
        --lineLength;
    }
    NSMutableString* result = [NSMutableString stringWithCapacity:lineLength];
    for (int i = 0; i < lineLength; ++i) {
        if (screenChars[i].image) {
            VT100GridCoord coord = GetPositionOfImageInChar(screenChars[i]);
            [result appendFormat:@"[img %d %d,%d]", screenChars[i].code, coord.x, coord.y];
            continue;
        }
        const unichar c = screenChars[i].code;
        if (c != 0 && !ScreenCharIsDWC_RIGHT(screenChars[i]) && !ScreenCharIsDWL_SPACER(screenChars[i])) {
            [result appendString:ScreenCharToStr(&screenChars[i]) ?: @"😮"];
        }
    }
    return result;
}

int EffectiveLineLength(screen_char_t* theLine, int totalLength) {
    for (int i = totalLength - 1; i >= 0; i--) {
        if (theLine[i].complexChar || theLine[i].code) {
            return i + 1;
        }
    }
    return 0;
}

NSString *DebugStringForScreenChar(screen_char_t c) {
    NSArray *modes = @[ @"default", @"selected", @"altsem", @"altsem-reversed" ];
    return [NSString stringWithFormat:@"code=%x (%@) foregroundColor=%@ fgGreen=%@ fgBlue=%@ backgroundColor=%@ bgGreen=%@ bgBlue=%@ foregroundColorMode=%@ backgroundColorMode=%@ complexChar=%@ bold=%@ faint=%@ italic=%@ blink=%@ underline=%@ underlineStyle=%@ strikethrough=%@ image=%@ virtualPlaceholder=%@ invisible=%@ inverse=%@ guarded=%@ rtl=%@ unused=%@",
            (int)c.code,
            ScreenCharToStr(&c),
            @(c.foregroundColor),
            @(c.fgGreen),
            @(c.fgBlue),
            @(c.backgroundColor),
            @(c.bgGreen),
            @(c.bgBlue),
            modes[c.foregroundColorMode],
            modes[c.backgroundColorMode],
            @(c.complexChar),
            @(c.bold),
            @(c.faint),
            @(c.italic),
            @(c.blink),
            @(c.underline),
            @(ScreenCharGetUnderlineStyle(c)),
            @(c.strikethrough),
            @(c.image),
            @(c.virtualPlaceholder),
            @(c.invisible),
            @(c.inverse),
            @(c.guarded),
            @(c.rtlStatus),
            @(c.unused)];
}

static BOOL iTermCodePointIsRegionalIndicator(UTF32Char c) {
    return c >= 0x1F1E6 && c <= 0x1F1FF;
}

// YES if `s` is a flag: two or more regional indicators, which UAX #29 rules GB12/GB13
// group into one cluster. `baseChar` is the already-decoded first code point.
static BOOL iTermComposedCharIsFlag(NSString *s, UTF32Char baseChar) {
    if (!iTermCodePointIsRegionalIndicator(baseChar)) {
        return NO;
    }
    if (s.length < 4) {
        return NO;
    }
    const unichar high = [s characterAtIndex:2];
    if (!IsHighSurrogate(high)) {
        return NO;
    }
    return iTermCodePointIsRegionalIndicator(DecodeSurrogatePair(high, [s characterAtIndex:3]));
}

// YES if `s` begins with an emoji modifier sequence: an Emoji_Modifier_Base followed by
// a skin tone modifier, as in U+1F44D U+1F3FB, optionally with a U+FE0F between them to
// match iTermFindFirstCodePointWithOwnCell. `baseChar` is the already-decoded first code
// point and `next` is the UTF-16 index just past it.
static BOOL iTermComposedCharIsEmojiModifierSequence(NSString *s, UTF32Char baseChar, NSInteger next) {
    if (!iTermIsEmojiModifierBase(baseChar)) {
        return NO;
    }
    if ((NSUInteger)next < s.length && [s characterAtIndex:next] == 0xFE0F) {
        next += 1;
    }
    if (s.length < (NSUInteger)next + 2) {
        return NO;
    }
    const unichar high = [s characterAtIndex:next];
    if (!IsHighSurrogate(high)) {
        return NO;
    }
    return iTermIsEmojiModifier(DecodeSurrogatePair(high, [s characterAtIndex:next + 1]));
}

BOOL iTermJoinCrossCellSpacingMarksForHost(BOOL naturalWidth, NSString *unameSystem) {
    if (!naturalWidth) {
        return NO;
    }
    // `uname -s` gives Darwin on macOS. The command is an advanced setting, so allow for more
    // output after the system name.
    return unameSystem == nil || [unameSystem hasPrefix:@"Darwin"];
}

BOOL iTermDefaultJoinCrossCellSpacingMarks(void) {
    return iTermJoinCrossCellSpacingMarksForHost([iTermPreferences naturalWidthComplexScripts], nil);
}

// Convert a string into an array of screen characters, dealing with surrogate
// pairs, combining marks, nonspacing marks, and double-width characters.
void StringToScreenChars(NSString *s,
                         screen_char_t *buf,
                         screen_char_t fg,
                         screen_char_t bg,
                         int *len,
                         BOOL ambiguousIsDoubleWidth,
                         int* cursorIndex,
                         BOOL *foundDwc,
                         iTermUnicodeNormalization normalization,
                         NSInteger unicodeVersion,
                         BOOL softAlternateScreenMode,
                         BOOL joinCrossCellSpacingMarks,
                         BOOL *rtlFound) {
    __block NSInteger j = 0;
    __block BOOL foundCursor = NO;
    const BOOL shouldSupportVS16 = [iTermAdvancedSettingsModel vs16Supported] || (!softAlternateScreenMode && [iTermAdvancedSettingsModel vs16SupportedInPrimaryScreen]);
    const BOOL fullWidthFlags = [iTermAdvancedSettingsModel fullWidthFlags];
    const BOOL zeroWidthSpaceAdvancesCursor = [iTermAdvancedSettingsModel zeroWidthSpaceAdvancesCursor];
    const BOOL aggressiveBaseCharacterDetection = [iTermAdvancedSettingsModel aggressiveBaseCharacterDetection];
    if (rtlFound) {
        if ([iTermPreferences bidiEnabled]) {
            *rtlFound = iTermStringContainsRTL((__bridge CFStringRef)s);
        } else {
            *rtlFound = NO;
        }
    }

    // When joinCrossCellSpacingMarks is set, a spacing mark in a script that natural-width layout
    // draws stays with its base letter (see iTermFindFirstCodePointWithOwnCell), so it is never a
    // cell of its own here.
    [s enumerateComposedCharactersJoiningCrossCellSpacingMarks:joinCrossCellSpacingMarks
                                                         block:^(NSRange range,
                                                                 unichar baseBmpChar,
                                                                 NSString *composedOrNonBmpChar,
                                                                 BOOL *stop) {
        if (cursorIndex && !foundCursor && NSLocationInRange(*cursorIndex, range)) {
            foundCursor = YES;
            *cursorIndex = j;
        }

        BOOL isDoubleWidth = NO;
        BOOL spacingCombiningMark = NO;
        InitializeScreenChar(buf + j, fg, bg);

        // Set the code and the complex flag. Also return early if no cell should be used by this
        // grapheme cluster. Set the isDoubleWidth flag.
        if (!composedOrNonBmpChar) {
            if (baseBmpChar == 0x200c && j > 0) {
                // Zero-width non-joiner. Although this is default ignorable we don't want to ignore it becuse
                // otherwise a ligature could be formed at drawing time.
                AppendToChar(&buf[j - 1], baseBmpChar);
                return;
            }
            if (iTermIsIgnorableCharacter(baseBmpChar, zeroWidthSpaceAdvancesCursor)) {
                return;
            } else if (aggressiveBaseCharacterDetection &&
                       iTermIsSpacingCombiningMark(baseBmpChar) &&
                       !(joinCrossCellSpacingMarks && iTermIsCrossCellSpacingCombiningMark(baseBmpChar))) {
                composedOrNonBmpChar = [NSString stringWithLongCharacter:baseBmpChar];
                baseBmpChar = 0;
                spacingCombiningMark = YES;
            } else if (baseBmpChar >= ITERM2_PRIVATE_BEGIN && baseBmpChar <= ITERM2_PRIVATE_END) {
                // Convert private range characters into the replacement character.
                baseBmpChar = UNICODE_REPLACEMENT_CHAR;
            } else if (IsLowSurrogate(baseBmpChar)) {
                // Low surrogate without high surrogate.
                baseBmpChar = UNICODE_REPLACEMENT_CHAR;
            } else if (IsHighSurrogate(baseBmpChar) && NSMaxRange(range) != s.length) {
                // High surrogate not followed by low surrogate.
                baseBmpChar = UNICODE_REPLACEMENT_CHAR;
            }
            if (!composedOrNonBmpChar) {
                buf[j].code = baseBmpChar;
                buf[j].complexChar = NO;

                isDoubleWidth = [NSString isDoubleWidthCharacter:baseBmpChar
                                          ambiguousIsDoubleWidth:ambiguousIsDoubleWidth
                                                  unicodeVersion:unicodeVersion
                                                  fullWidthFlags:fullWidthFlags];
            }
        }
        if (composedOrNonBmpChar) {
            const NSUInteger composedLength = composedOrNonBmpChar.length;
            // Ensure the string is not longer than what we support.
            if (composedLength > kMaxParts) {
                composedOrNonBmpChar = [composedOrNonBmpChar substringToIndex:kMaxParts];

                // Ensure a high surrogate isn't left dangling at the end.
                if (CFStringIsSurrogateHighCharacter([composedOrNonBmpChar characterAtIndex:kMaxParts - 1])) {
                    composedOrNonBmpChar = [composedOrNonBmpChar substringToIndex:kMaxParts - 1];
                }
            }
            const UTF32Char firstCodePoint = [composedOrNonBmpChar longCharacterAtIndex:0];
            if (!spacingCombiningMark &&
                aggressiveBaseCharacterDetection &&
                iTermIsSpacingCombiningMark(firstCodePoint) &&
                !(joinCrossCellSpacingMarks && iTermIsCrossCellSpacingCombiningMark(firstCodePoint))) {
                // enumerateComposedCharacters: starts a new cell at a spacing mark. The cell arrives
                // here instead of in the lone-mark case above when the rest of its cluster comes
                // with it (a nonspacing mark after it, as in हाँ) or when the mark is a surrogate
                // pair (Brahmi U+11000, Kaithi U+110B0). Either way it must be flagged so its
                // predecessor draws it.
                spacingCombiningMark = YES;
            }
            SetComplexCharInScreenChar(buf + j, composedOrNonBmpChar, normalization, spacingCombiningMark);
            NSInteger next = 1;
            UTF32Char baseChar = [composedOrNonBmpChar characterAtIndex:0];
            if (IsHighSurrogate(baseChar) && composedLength > 1) {
                baseChar = DecodeSurrogatePair(baseChar, [composedOrNonBmpChar characterAtIndex:1]);
                next += 1;
                if (composedLength == 2 && iTermIsIgnorableCharacter(baseChar, zeroWidthSpaceAdvancesCursor)) {
                    return;
                }
            }
            BOOL disambiguated = NO;
            if (baseChar == 0x10EEEE) {
                // Kitty image placeholder
                buf[j].image = YES;
                buf[j].virtualPlaceholder = YES;
                disambiguated = YES;
                isDoubleWidth = NO;
            } else if (unicodeVersion >= 9) {  // really should be 16 but there's no UI to choose that.
                if (baseChar == 0x2018 ||
                    baseChar == 0x2019 ||
                    baseChar == 0x201C ||
                    baseChar == 0x201D) {
                    const unichar peek = [composedOrNonBmpChar characterAtIndex:next];
                    if (peek == 0xfe00 || peek == 0xfe01) {
                        // VS0 or VS1
                        // https://www.unicode.org/L2/L2023/23231.htm#177-C36
                        isDoubleWidth = (peek == 0xfe01);
                        disambiguated = YES;
                    }
                }
            }
            if (!disambiguated && iTermComposedCharIsFlag(composedOrNonBmpChar, baseChar)) {
                // A flag is a pair of regional indicators. It occupies two columns no matter
                // how fullWidthFlags and the Unicode version are set: that is the width
                // wcwidth reports for the pair, and it is what the two own-cell indicators
                // gave before flags became a single cluster. A single narrow cell would put
                // a program's cursor arithmetic out of step with the grid. A lone indicator
                // is not a flag and keeps the width those settings give it.
                isDoubleWidth = YES;
                disambiguated = YES;
            }
            if (!disambiguated && iTermComposedCharIsEmojiModifierSequence(composedOrNonBmpChar, baseChar, next)) {
                // An emoji modifier sequence is one emoji glyph, so it occupies two columns
                // even when the base alone is narrow (e.g., U+261D). This is deliberately
                // not gated on the alternate screen the way VS16 widening is: every emoji
                // modifier sequence gets the same width everywhere. Note that wcwidth sums
                // the two code points (4 columns for U+1F44D U+1F3FB), so a program that
                // measures with it will disagree. See issue 13079.
                isDoubleWidth = YES;
                disambiguated = YES;
            }
            if (!disambiguated) {
                isDoubleWidth = [NSString isDoubleWidthCharacter:baseChar
                                          ambiguousIsDoubleWidth:ambiguousIsDoubleWidth
                                                  unicodeVersion:unicodeVersion
                                                  fullWidthFlags:fullWidthFlags];
                if (!isDoubleWidth &&
                    shouldSupportVS16 &&
                    iTermIsEmojiAcceptingVS16(baseChar) &&
                    iTermStringContainsModifierForcingFullWidth((__bridge CFStringRef)composedOrNonBmpChar)) {
                    isDoubleWidth = YES;
                    disambiguated = YES;
                }
            }
        }

        // Append a DWC_RIGHT if the base character is double-width.
        if (isDoubleWidth) {
            j++;
            buf[j] = buf[j - 1];
            ScreenCharSetDWC_RIGHT(&buf[j]);
            if (foundDwc) {
                *foundDwc = YES;
            }
        }

        j++;
    }];
    *len = j;
    if (cursorIndex && !foundCursor && *cursorIndex >= s.length) {
        // We were asked for the position of the cursor to the right
        // of the last character.
        *cursorIndex = j;
    }
}

void InitializeScreenChar(screen_char_t *s, screen_char_t fg, screen_char_t bg) {
    s->code = 0;
    s->complexChar = NO;

    s->foregroundColor = fg.foregroundColor;
    s->fgGreen = fg.fgGreen;
    s->fgBlue = fg.fgBlue;

    s->backgroundColor = bg.backgroundColor;
    s->bgGreen = bg.bgGreen;
    s->bgBlue = bg.bgBlue;

    s->foregroundColorMode = fg.foregroundColorMode;
    s->backgroundColorMode = bg.backgroundColorMode;

    s->bold = fg.bold;
    s->faint = fg.faint;
    s->italic = fg.italic;
    s->blink = fg.blink;
    s->invisible = fg.invisible;
    s->underline = fg.underline;
    s->strikethrough = fg.strikethrough;
    ScreenCharSetUnderlineStyle(s, ScreenCharGetUnderlineStyle(fg));
    s->image = NO;
    s->virtualPlaceholder = NO;
    s->inverse = fg.inverse;
    s->guarded = fg.guarded;
    s->rtlStatus = RTLStatusUnknown;
    s->unused = 0;
}

void ConvertCharsToGraphicsCharset(screen_char_t *s, int len) {
    [GetComplexCharRegistry() convertToGraphicsWithChars:s count:len];
}

NSInteger ScreenCharGeneration(void) {
    return [[iTermScreenCharGeneration counter] value];
}

void ScreenCharSetMinimumGeneration(NSInteger generation) {
    [[iTermScreenCharGeneration counter] setMinimum:generation];
}

NSDictionary *ScreenCharEncodedRestorableState(void) {
    return @{ kScreenCharComplexCharMapKey: [GetComplexCharRegistry() complexCharMap] ?: @{},
              kScreenCharSpacingCombiningMarksKey: [GetComplexCharRegistry() spacingCombiningMarkCodeNumbers].allObjects ?: @[],
              kScreenCharInverseComplexCharMapKey: [GetComplexCharRegistry() inverseComplexCharMap] ?: @{},
              kScreenCharImageMapKey: [[iTermImageRegistry sharedInstance] imageMap],
              kScreenCharCCMNextKeyKey: @([GetComplexCharRegistry() peekNextCode]),
              kScreenCharHasWrappedKey: @([GetComplexCharRegistry() hasWrapped]) };
}

void ScreenCharGarbageCollectImages(void) {
    [[iTermImageRegistry sharedInstance] collectGarbage];
}

void ScreenCharClearProvisionalFlagForImageWithCode(int code) {
    [[iTermImageRegistry sharedInstance] clearProvisionalFlagForCode:code];
}

void ScreenCharDecodeRestorableState(NSDictionary *state) {
    [GetComplexCharRegistry() loadCharMap:state[kScreenCharComplexCharMapKey]
                    spacingCombiningMarks:state[kScreenCharSpacingCombiningMarksKey]
                               inverseMap:state[kScreenCharInverseComplexCharMapKey]
                                  nextKey:[state[kScreenCharCCMNextKeyKey] unsignedShortValue]
                               hasWrapped:[state[kScreenCharHasWrappedKey] boolValue]];
    [[iTermImageRegistry sharedInstance] restoreFrom:state[kScreenCharImageMapKey]];
}

static NSString *ScreenCharColorDescription(unsigned int red,
                                            unsigned int green,
                                            unsigned int blue,
                                            ColorMode mode,
                                            BOOL fg) {
    switch (mode) {
        case ColorModeAlternate:
            switch (red) {
                case ALTSEM_DEFAULT:
                    return fg ? @"Default fg" : @"Default bg";
                case ALTSEM_SELECTED:
                    return @"Selected";
                case ALTSEM_CURSOR:
                    return @"Cursor";
                case ALTSEM_REVERSED_DEFAULT:
                    return fg ? @"Default bg" : @"Default fg";
                case ALTSEM_SYSTEM_MESSAGE:
                    return @"System";
            }
            return @"Invalid";

        case ColorModeNormal:
            if (red < 16) {
                NSString *color = @"";
                NSArray<NSString *> *names = @[ @"Black", @"Red", @"Green", @"Yellow", @"Blue",
                                                @"Magenta", @"Cyan", @"White" ];
                if (red > 7) {
                    color = [color stringByAppendingString:@"ANSI Bright "];
                }
                color = [color stringByAppendingString:names[red & 7]];
                return color;
            }
            if (red < 232) {
                const int r = (red - 16) / 36;
                const int g = ((red - 16) - r*36) / 6;
                const int b = ((red - 16) - r*36 - g*6);
                return [NSString stringWithFormat:@"8bit(%@/5,%@/5,%@/5)", @(r), @(g), @(b)];
            }
            const int gray = red-232;
            return [NSString stringWithFormat:@"gray%@/22", @(gray)];
        case ColorMode24bit:
            return [NSString stringWithFormat:@"24bit(%@,%@,%@)", @(red), @(green), @(blue)];
        case ColorModeExternal:
            return [NSString stringWithFormat:@"external(fallback=24bit(%@,%@,%@))",
                    @(red), @(green), @(blue)];
    }
    return @"Invalid";
}

NSString *VT100TerminalColorValueDescription(VT100TerminalColorValue value, BOOL fg) {
    return ScreenCharColorDescription(value.red, value.green, value.blue, value.mode, fg);
}

NSString *ScreenCharDescription(screen_char_t c) {
    if (c.image) {
        return nil;
    }
    NSMutableArray<NSString *> *attrs = [NSMutableArray array];
    if (c.bold) {
        [attrs addObject:@"Bold"];
    }
    if (c.faint) {
        [attrs addObject:@"Faint"];
    }
    if (c.italic) {
        [attrs addObject:@"Italic"];
    }
    if (c.blink) {
        [attrs addObject:@"Blink"];
    }
    if (c.invisible) {
        [attrs addObject:@"Invisible"];
    }
    if (c.guarded) {
        [attrs addObject:@"Guarded"];
    }
    if (c.underline) {
        switch (ScreenCharGetUnderlineStyle(c)) {
            case VT100UnderlineStyleSingle:
                [attrs addObject:@"Underline"];
                break;
            case VT100UnderlineStyleCurly:
                [attrs addObject:@"Curly-Underline"];
                break;
            case VT100UnderlineStyleDouble:
                [attrs addObject:@"Double-Underline"];
                break;
            case VT100UnderlineStyleDotted:
                [attrs addObject:@"Dotted-Underline"];
                break;
            case VT100UnderlineStyleDashed:
                [attrs addObject:@"Dashed-Underline"];
                break;
        }
    }
    if (c.strikethrough) {
        [attrs addObject:@"Strike"];
    }
    if (c.inverse) {
        [attrs addObject:@"Inverse"];
    }
    switch (c.rtlStatus) {
        case RTLStatusUnknown:
            [attrs addObject:@"Dir-Unk"];
            break;
        case RTLStatusLTR:
            [attrs addObject:@"LTR"];
            break;
        case RTLStatusRTL:
            [attrs addObject:@"RTL"];
            break;
    }
    NSString *style = [attrs componentsJoinedByString:@" "];
    if (style.length) {
        style = [@"; " stringByAppendingString:style];
    }
    return [NSString stringWithFormat:@"fg=%@ bg=%@%@",
            ScreenCharColorDescription(c.foregroundColor,
                                       c.fgGreen,
                                       c.fgBlue,
                                       c.foregroundColorMode,
                                       YES),
            ScreenCharColorDescription(c.backgroundColor,
                                       c.bgGreen,
                                       c.bgBlue,
                                       c.backgroundColorMode,
                                       NO),
            style];
}

void ScreenCharInvert(screen_char_t *c) {
    const screen_char_t saved = *c;

    c->foregroundColorMode = saved.backgroundColorMode;
    if (saved.backgroundColorMode == ColorModeAlternate &&
        saved.backgroundColor == ALTSEM_DEFAULT) {
        c->foregroundColor = ALTSEM_REVERSED_DEFAULT;
    } else if (saved.backgroundColorMode == ColorModeAlternate &&
               saved.backgroundColor == ALTSEM_REVERSED_DEFAULT) {
        c->foregroundColor = ALTSEM_DEFAULT;
    } else {
        c->foregroundColor = saved.backgroundColor;
    }
    c->fgGreen = saved.bgGreen;
    c->fgBlue = saved.bgBlue;

    c->backgroundColorMode = saved.foregroundColorMode;
    if (saved.foregroundColorMode == ColorModeAlternate &&
        saved.foregroundColor == ALTSEM_REVERSED_DEFAULT) {
        c->backgroundColor = ALTSEM_DEFAULT;
    } else if (saved.foregroundColorMode == ColorModeAlternate &&
               saved.foregroundColor == ALTSEM_DEFAULT) {
        c->backgroundColor = ALTSEM_REVERSED_DEFAULT;
    } else {
        c->backgroundColor = saved.foregroundColor;
    }
    c->bgGreen = saved.fgGreen;
    c->bgBlue = saved.fgBlue;
    
    c->inverse = !c->inverse;
}

screen_char_t *ScreenCharLineCopyWithBoldCursorCell(const screen_char_t *line,
                                                    size_t count,
                                                    int cursorX,
                                                    BOOL doubleWidth) {
    screen_char_t *copy = iTermMalloc(sizeof(screen_char_t) * count);
    memmove(copy, line, sizeof(screen_char_t) * count);
    if (cursorX >= 0 && (size_t)cursorX < count) {
        copy[cursorX].bold = YES;
        if (doubleWidth && (size_t)(cursorX + 1) < count) {
            copy[cursorX + 1].bold = YES;
        }
    }
    return copy;
}

BOOL AnnotateRightToLeftInScreenChars(screen_char_t *c, int len) {
    MutableScreenCharArray *msca = [[MutableScreenCharArray alloc] initWithLine:c length:len continuation:(screen_char_t){.code=EOL_HARD}];
    iTermBidiDisplayInfo *bidi = [[iTermBidiDisplayInfo alloc] initUnpaddedWithScreenCharArray:msca];
    [iTermBidiDisplayInfo annotateWithBidiInfo:bidi msca:msca];
    return bidi != nil;
}

int CellOffsetFromUTF16Offset(int utf16Offset,
                              const int *deltas) {
    return deltas[utf16Offset] + utf16Offset;
}

// This may return a value for the next cell if `cellOffset` points at something without a corresponding
// code point, such as a DWC_RIGHT.
int UTF16OffsetFromCellOffset(int cellOffset,  // search for utf-16 offset with this cell offset
                              const int *deltas,  // indexed by code point
                              int numCodePoints) {
    // `deltas[i] + i` gives the cell offset for UTF-16 offset `i`.
    // Example:
    //
    //         0  1  2  3  4  5  6  7  8  9  A
    // cells   a  b  -  c  -  d  e  -  f  g
    // utf-16  a  b  c  d  +  +  e  f  +  +  g         // + means combining mark
    // deltas  0  0  1  2  1  0  0  1  0 -1 -1
    //
    // An index `i` into utf-16 can be converted to an index into cells by adding `deltas[i]`.
    // To go in reverse is more difficult. Starting with an index in cells doesn't give you a
    // clue where to look in deltas. There can easily be more cells than deltas (e.g., lots of
    // DWCs and no combining marks).
    //
    // You could do a binary search but I haven't implemented it yet because it
    // adds risk and this is fast enough.
    for (int utf16Index = 0; utf16Index < numCodePoints; utf16Index++) {
        const int cellIndex = utf16Index + deltas[utf16Index];
        if (cellIndex >= cellOffset) {
            return utf16Index;
        }
    }
    return numCodePoints;
}

