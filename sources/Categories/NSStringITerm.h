// $Id: NSStringITerm.h,v 1.2 2006-11-13 06:57:47 yfabian Exp $
//
//  NSStringJTerminal.h
//
//  Additional function to NSString Class by Category
//  2001.11.13 by Y.Hanahara
//  2002.05.18 by Kiichi Kusama
/*
 **  NSStringIterm.h
 **
 **  Copyright (c) 2002, 2003
 **
 **  Author: Fabian
 **      Initial code by Kiichi Kusama
 **
 **  Project: iTerm
 **
 **  Description: Implements NSString extensions.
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

#import <Cocoa/Cocoa.h>

// DebugLogging.h declares C functions, which Objective-C++ files that import this header must see
// with C linkage.
#if __cplusplus
extern "C" {
#endif
#import "DebugLogging.h"
#if __cplusplus
}
#endif
#import "iTermTuple.h"
#import "iTermUnicodeNormalization.h"
#import "VT100GridTypes.h"

NS_ASSUME_NONNULL_BEGIN

@class iTermOrderedDictionary;
@class iTermVariableScope;
@class ScreenCharArray;

// This is the standard unicode replacement character for when input couldn't
// be parsed properly but we need to render something there.
#define UNICODE_REPLACEMENT_CHAR 0xfffd

// What [object isEqualToString:string] returns, without passing a nil string to
// -isEqualToString:, whose parameter is declared nonnull. For a nil string that is
// NO when object is nil or a string: every Foundation string class returns NO for
// nil, and so does a nil receiver. An object of another class (a malformed value
// read from a property list) still gets the message with nil, as before.
FOUNDATION_EXTERN BOOL iTermObjectIsEqualToString(id _Nullable object, NSString * _Nullable string);

// Examine the leading UTF-8 sequence in a char array and check that it
// is properly encoded. Computes the number of bytes to use for the
// first code point. Returns the first code point, if it exists, in *result.
//
// Return value:
// positive: This many bytes compose a legal Unicode character.
// negative: abs(this many) bytes are illegal, should be replaced by one
//   single replacement symbol.
// zero: Unfinished sequence, input needs to grow.
#ifndef __cplusplus
int decode_utf8_char(const unsigned char * restrict datap,
                     int datalen,
                     int * restrict result);
#endif

extern NSString *const kTagRestrictionOperator;

@interface NSString (iTerm)

@property (nonatomic, readonly) NSString *jsonEncodedString;

+ (NSString *)stringWithInt:(int)num;
+ (BOOL)isDoubleWidthCharacter:(int)unicode
        ambiguousIsDoubleWidth:(BOOL)ambiguousIsDoubleWidth
                unicodeVersion:(NSInteger)version
                fullWidthFlags:(BOOL)fullWidthFlags;
+ (NSString *)stringWithLongCharacter:(UTF32Char)longCharacter;

// Returns the current string on the pasteboard (if any).
+ (NSString * _Nullable)stringFromPasteboard;

// Returns the set of characters that should be backslash-escaped.
+ (NSString *)shellEscapableCharacters;

// Every encoding in +availableStringEncodings, as NSNumbers, sorted by localized name.
// Computed once and cached.
+ (NSArray<NSNumber *> *)it_sortedAvailableStringEncodings;

// Whether the encoding is in +availableStringEncodings.
+ (BOOL)it_isAvailableStringEncoding:(NSStringEncoding)encoding;

// Returns the number of lines in a string. CR, LF and CRLF each end a line, and a
// trailing line ending does not start another line, so "a\nb\n" has 2 lines. Not named
// numberOfLines because NSString(iTermTextDataSource) defines that with different semantics.
- (NSUInteger)it_lineCount;
// May use single quotes by user preference. Only safe to use with user's default shell.
- (NSString *)stringWithEscapedShellCharactersIncludingNewlines:(BOOL)includingNewlines;

// foo' -> $'foo\\x27'
// Suitable for use as bash -c 'escaped string'
- (NSString *)stringEscapedForBash;

// foo -> "foo"
// foo"bar -> "foo\"bar"
// foo\nbar -> "foo\\nbar"
- (NSString *)quotedStringForPaste;

// Always uses backslash.
- (NSString *)stringWithBackslashEscapedShellCharactersIncludingNewlines:(BOOL)includingNewlines;
- (NSString *)stringWithEscapedShellCharactersExceptTabAndNewline;

// Replaces tab with ^V + tab.
- (NSString *)stringWithShellEscapedTabs;

// Convert DOS-style and \n newlines to \r newlines.
- (NSString*)stringWithLinefeedNewlines;

// Takes a shell command like
//   foo ~root "~"    bar\ baz   ""
// and returns an array like:
//   @[ @"foo", @"/Users/root", @"~", @"bar baz", @"" ]
- (NSArray<NSString *> *)componentsInShellCommand;

// Same as componentsInShellCommand but \r, \n, \t, and \a map to the letters r, n, t, and a,
// not to controls.
- (NSArray<NSString *> *)componentsBySplittingProfileListQuery;

- (NSString *)stringByReplacingBackreference:(int)n withString:(NSString *)s;
- (NSString *)stringByReplacingEscapedChar:(unichar)echar withString:(NSString *)s;
- (NSString *)stringByReplacingEscapedHexValuesWithChars;
- (NSString *)stringByEscapingQuotes;
- (NSString *)stringByReplacingCommonlyEscapedCharactersWithControls;
- (NSString *)stringByEscapingControlCharactersAndBackslash;

// Convert a string of hex values (an even number of [0-9A-Fa-f]) into data.
- (NSData *)dataFromHexValues;
- (NSData * _Nullable)dataFromWhitespaceDelimitedHexValues;

// Always returns a non-null value, but it may contain replacement chars for
// malformed utf-8 sequences.
- (NSString *)initWithUTF8DataIgnoringErrors:(NSData *)data;

// Returns a string containing only the digits.
- (NSString *)stringWithOnlyDigits;

// The it_ prefix is needed: an Apple framework implements the unprefixed selector on this class.
- (NSString *)it_stringByTrimmingLeadingWhitespace;
- (NSString *)it_stringByTrimmingTrailingWhitespace;

- (NSString *)stringByTrimmingTrailingCharactersFromCharacterSet:(NSCharacterSet *)charset;

- (NSString * _Nullable)stringByBase64DecodingStringWithEncoding:(NSStringEncoding)encoding;
- (NSString * _Nullable)base64EncodedWithEncoding:(NSStringEncoding)encoding;
- (BOOL)mayBeBase64Encoded;

// Returns a substring of contiguous characters only from a given character set
// including some character in the middle of the target.
- (NSString *)substringIncludingOffset:(int)offset
                      fromCharacterSet:(NSCharacterSet *)charSet
                  charsTakenFromPrefix:(int * _Nullable)charsTakenFromPrefixPtr;

- (NSArray *)componentsBySplittingStringWithQuotesAndBackslashEscaping:(NSDictionary *)escapes;

// This handles a few kinds of URLs, after trimming whitespace from the beginning and end:
// 1. Well formed strings like:
//    "http://example.com/foo?query#fragment"
// 2. URLs in parens:
//    "(http://example.com/foo?query#fragment)" -> http://example.com/foo?query#fragment
// 3. URLs at the end of a sentence:
//    "http://example.com/foo?query#fragment." -> http://example.com/foo?query#fragment
// 4. Case 2 & 3 combined:
//    "(http://example.com/foo?query#fragment)." -> http://example.com/foo?query#fragment
//    "(http://example.com/foo?query#fragment.)" -> http://example.com/foo?query#fragment
// 5. Strings wrapped by parens, square brackets, double quotes, or single quotes.
//    "'example.com/foo'" -> http://example.com/foo
//    "(example.com/foo)" -> http://example.com/foo
//    "[example.com/foo]" -> http://example.com/foo
//    "\"example.com/foo\"" -> http://example.com/foo
//    "(example.com/foo.)" -> http://example.com/foo
// 6. URLs with cruft before the scheme
//    "*http://example.com" -> "http://example.com"
- (NSRange)rangeOfURLInString;

// Like -rangeOfURLInString, but when assumeScheme is NO the first colon is not taken to end a
// scheme, so scheme-less text with a port like example.com:8080/path is kept whole rather than
// being cut down to com:8080/path.
- (NSRange)rangeOfURLInStringAssumingScheme:(BOOL)assumeScheme;

- (NSString *)stringByRemovingSuffix:(NSString *)suffix;
- (NSString *)stringByRemovingPrefix:(NSString *)prefix;

- (NSString *)stringByCapitalizingFirstLetter;

// String starts with http:// or https://. Used to tell if a custom prefs
// location is a path or URL.
- (BOOL)stringIsUrlLike;

// Fonts are encoded as strings when stored in a profile. This returns the font for such a string.
// When ligatures are enabled then stylistic alternatives are allowed.
- (NSFont *)fontValueWithLigaturesEnabled:(BOOL)ligaturesEnabled;

// Returns a 2-hex-chars-per-char encoding of this string.
- (NSString *)hexEncodedString;
+ (NSString *)stringWithHexEncodedString:(NSString *)hexEncodedString;

// Compose/Decompose UTF8 string without normalization

// This is better than -precomposedStringWithCanonicalMapping because it preserves compatibility
// equivalence. It's most relevant when two canonically equivalent characters have different widths
// (one is half-width while the other is ambiguous width). The difference is in the following
// ranges: 2000-2FFF, F900-FAFF, 2F800-2FAFF. See issue 2872.
- (NSString *)precomposedStringWithHFSPlusMapping;
- (NSString *)decomposedStringWithHFSPlusMapping;

// Expands a vim-style string's special characters
- (NSString *)stringByExpandingVimSpecialCharacters;
- (NSString *)stringByExpandingTildeInPathPreservingSlash;

// How tall is this string when rendered within a fixed width?
- (CGFloat)heightWithAttributes:(NSDictionary * _Nullable)attributes
             constrainedToWidth:(CGFloat)maxWidth;

- (iTermTuple<NSString *, NSString *> * _Nullable)keyValuePair;
- (iTermTuple<NSString *, NSString *> * _Nullable)it_stringBySplittingOnFirstSubstring:(NSString *)substring;

- (NSIndexSet *)indicesOfCharactersInSet:(NSCharacterSet *)characterSet;

- (NSString *)stringByPerformingSubstitutions:(NSDictionary *)substitutions;

// Returns self repeated |n| times.
- (NSString *)stringRepeatedTimes:(int)n;

// Truncates the string and adds an ellipsis if it is longer than maxLength.
- (NSString *)ellipsizedDescriptionNoLongerThan:(int)maxLength;

// Turns a string like fooBar into FooBar.
- (NSString *)stringWithFirstLetterCapitalized;

// Given a bitmask of modifiers like NSEventModifierFlagOption, return a string indicating those modifiers.
+ (NSString *)stringForModifiersWithMask:(NSUInteger)mask NS_SWIFT_NAME(modifierSymbols(mask:));

// Returns a fresh UUID
+ (NSString *)uuid;

// Characters in [0, 31] and 127 get replaced with ?
- (NSString *)stringByReplacingControlCharactersWithCaretLetter;

// The Unicode Cc category: C0 0x00-0x1F, DEL 0x7F, and C1 0x80-0x9F. Unlike
// +[NSCharacterSet controlCharacterSet] this excludes Cf (ZWJ, bidi marks, etc.).
+ (NSCharacterSet *)it_reportUnsafeControlCharacterSet;

// Replaces every control character (the Unicode Cc category: C0 0x00-0x1F, DEL
// 0x7F, and C1 0x80-0x9F) with a space. Format characters (Cf) such as ZWJ and
// bidi marks are left alone. Use this on any attacker-influenced text
// that is echoed back to the terminal in a report written to the PTY input
// stream, where a control character (a newline, or a line-accepting key such as
// ^O) would be interpreted by the shell as typed input and allow command
// injection. When a report echoes free text a program chose, use
// -stringByReplacingReportUnsafeCharactersWithSpace, which also removes shell
// metacharacters.
- (NSString *)stringByReplacingControlCharactersWithSpace;

// The characters that let a report become more than one shell command, or
// trigger shell expansion, once the user submits the line the report was
// written to: ; | & $ ` \ " ' ( ) { } [ ] < > * ? ~ ! #
+ (NSCharacterSet *)it_reportUnsafeShellMetacharacterSet;

// Replaces control characters (as -stringByReplacingControlCharactersWithSpace
// does) and shell metacharacters with spaces. Use it on free text a program
// chose that is echoed in a report written to the PTY input stream, such as a
// title report. Stripping control
// characters alone leaves the report on the shell's command line, where a
// metacharacter such as ; splits it into separate commands when the user
// presses return.
- (NSString *)stringByReplacingReportUnsafeCharactersWithSpace;

// Returns the set of $$VARIABLES$$ in the string.
- (NSSet *)doubleDollarVariables;

// Returns whether |self| is matched by |glob|, which is a shell-like glob pattern (e.g., *x or
// x*y).
// Only * is supported as a wildcard.
- (BOOL)stringMatchesGlobPattern:(NSString *)glob caseSensitive:(BOOL)caseSensitive;

// Call |block| for each composed character in the string. If it is a single base character or a
// high surrogate, then |simple| will be valid and |complex| will be nil. Otherwise, |complex| will
// be non-nil.
- (void)enumerateComposedCharacters:(void (^)(NSRange range,
                                              unichar simple,
                                              NSString *complexString,
                                              BOOL *stop))block;
// Like -enumerateComposedCharacters:, which assumes a macOS host (see
// iTermDefaultJoinCrossCellSpacingMarks), but says whether a spacing combining mark in a script
// that needs cross-cell shaping stays in its base letter's cell.
- (void)enumerateComposedCharactersJoiningCrossCellSpacingMarks:(BOOL)joinCrossCellSpacingMarks
                                                          block:(void (^)(NSRange range,
                                                                          unichar simple,
                                                                          NSString *complexString,
                                                                          BOOL *stop))block;

- (nullable NSString *)firstComposedCharacter:(NSString * _Nullable * _Nullable)rest;
// The range of the first cell-sized unit as segmented by -enumerateComposedCharacters:, which can
// be shorter than -rangeOfComposedCharacterSequenceAtIndex:0. {0, 0} for an empty string.
- (NSRange)rangeOfFirstComposedCharacter;
- (NSRange)rangeOfFirstComposedCharacterJoiningCrossCellSpacingMarks:(BOOL)joinCrossCellSpacingMarks;
// The it_ prefix is needed: an Apple framework implements the unprefixed selector on this class.
- (NSString *)it_lastComposedCharacter;
- (NSInteger)numberOfComposedCharacters;
- (NSString * _Nullable)byTruncatingComposedCharactersInCenter:(NSInteger)count;

// It is safe to modify, delete, or insert characters in `range` within `block`.
- (void)reverseEnumerateSubstringsEqualTo:(NSString *)query
                                    block:(void (^ NS_NOESCAPE)(NSRange range))block;

- (NSUInteger)iterm_unsignedIntegerValue;

// Returns modified attributes for drawing self fitting size within one point.
- (NSDictionary *)attributesUsingFont:(NSFont *)font
                          fittingSize:(NSSize)size
                           attributes:(NSDictionary * _Nullable)attributes;

// Removes trailing zeros from a floating point value, leaving at most one.
// 1.0000 -> 1.0
// 1.0010 -> 1.001
- (NSString *)stringByCompactingFloatingPointString;

// A fast, non-crypto-quality hash.
- (NSUInteger)hashWithDJB2;

// The it_ prefix is needed: an Apple framework implements the unprefixed selector on this class.
- (UTF32Char)it_firstCharacter;
// Is this a phrase enclosed in quotation marks?
- (BOOL)isInQuotationMarks;

// Stick punctuation (should be a comma or a period) at the end, placing it
// before the terminal quotation mark if needed.
- (NSString *)stringByInsertingTerminalPunctuation:(NSString *)punctuation;

// Escape special characters and wrap result in quotes.
- (NSString *)stringByEscapingForJSON;

// Escape special characters.
- (NSString *)stringByEscapingForXML;

// Escape tmux special characters.
- (NSString *)stringByEscapingForTmux;

// Makes the string safe to put inside single quotes in a tmux command. Newlines become spaces
// because they end a command even when quoted.
- (NSString *)stringByEscapingForTmuxSingleQuotes;

// tmux expands formats in many arguments, and the format #(command) runs a command. Quoting does
// not prevent that. This gives a format that expands to the original string. (Before tmux 3.2,
// two or more #s followed by [ expand to fewer #s.)
- (NSString *)stringByEscapingTmuxFormats;

// Returns an interpolated string that evaluates to the receiver, without evaluating any part of it.
- (NSString *)stringByEscapingForInterpolatedString;

// Puts a zero-width space between each \ and ( so that, as an interpolated string, the result has no
// expressions.
- (NSString *)stringByBreakingUpInterpolatedExpressions;

// Like stringByPerformingSubstitutions:, but for when the receiver is an interpolated string. The
// replacement values are escaped so they are not evaluated.
- (NSString *)interpolatedStringByPerformingSubstitutions:(nullable NSDictionary<NSString *, NSString *> *)substitutions;

// Returns an array of numbers giving code points for each character in the string. Surrogate pairs
// get combined. Combining marks do not.
- (NSArray<NSNumber *> *)codePoints;

// Returns a person's surname.
- (NSString *)surname;

// Contains only digits?
- (BOOL)it_isNumeric;
// Accepts strings like .2, 1, 1.2
- (BOOL)isNonnegativeFractionalNumber;

// First character is a digit?
- (BOOL)startsWithDigit;

// Modify the range's endpoint to not sever a surrogate pair.
- (NSRange)makeRangeSafe:(NSRange)range;

- (NSString *)stringByMakingControlCharactersToPrintable;

// These methods work on 10.13 with strings that include newlines, and are consistent with each other.
// The built in NSString API ignores everything from the first newline on for computing bounds.
- (NSRect)it_boundingRectWithSize:(NSSize)bounds
                       attributes:(NSDictionary * _Nullable)attributes
                        truncated:(BOOL *)truncated;
- (void)it_drawInRect:(CGRect)rect
           attributes:(NSDictionary * _Nullable)attributes;
- (void)it_drawInRect:(CGRect)rect
           attributes:(NSDictionary * _Nullable)attributes
                alpha:(CGFloat)alpha;

- (BOOL)startsWithEmoji;
+ (NSString *)it_formatBytes:(double)bytes;
// Exposed for testing. Pass nil for an English UI.
+ (NSString *)it_formatBytes:(double)bytes nonEnglishLanguage:(NSString * _Nullable)language;
+ (NSString *)it_formatBytesCompact:(double)bytes;

// For a string like
// lll\(eee(eee,eee,"eee","\\"","ee\(EE())"))ll
// Invoke block for each literal and expression. In the above example there would be three calls:
// lll                                      YES
// eee(eee,eee,"eee","\\"","ee\(EE())")     NO
// ll                                       YES
- (void)enumerateSwiftySubstrings:(void (^)(NSUInteger index, NSString *substring, BOOL isLiteral, BOOL *stop))block;
- (NSString *)it_stringByExpandingBackslashEscapedCharacters;
+ (NSString *)sparkWithHeight:(double)fraction;
- (id)it_jsonSafeValue;
- (NSInteger)it_numberOfLines;

// Empty strings are prefixes of all strings.
- (BOOL)it_hasPrefix:(NSString *)prefix;

// If this is a 2+ part version number, return a 2 part version number. Otherwise, nil.
- (NSString * _Nullable)it_twoPartVersionNumber;
- (NSString *)stringByEscapingForSandboxLiteral;
- (NSString *)stringByKeepingLastCharacters:(NSInteger)count;
- (NSString *)stringByTrimmingOrphanedSurrogates;

- (NSString *)stringByAppendingVariablePathComponent:(NSString *)component;
- (NSString *)stringByAppendingPathComponents:(NSArray<NSString *> *)pathComponents;
- (NSArray<NSString *> *)it_normalizedTokens;
- (double)it_localizedDoubleValue;
- (NSString * _Nullable)it_contentHash;
- (NSString *)it_unescapedTmuxWindowName;
- (NSString *)it_substringToIndex:(NSInteger)index;
- (NSString *)it_escapedForRegex;
- (NSString * _Nullable)it_compressedString;

// Use this in #!/usr/bin/env -S "%@"
// Important! It assumes you put the value in double quotes. Amusingly, the man page for env
// trolls you by explaining that single-quoted values only need to escape ' and \ but neglects to
// mention that other characters simple won't work at all, escaped or otherwise.
- (NSString *)it_escapedForEnv;

// Perform substitutions in order.
- (NSString *)stringByPerformingOrderedSubstitutions:(iTermSwiftErasedGeneric(iTermOrderedDictionary, NSString *, NSString *) *)substitutions;
- (NSString *)stringByReplacingCharactersAtIndices:(NSIndexSet *)indexSet
                               withStringFromBlock:(NSString *(^ NS_NOESCAPE)(void))replacement;
- (BOOL)caseInsensitiveHasPrefix:(NSString *)prefix;
- (NSString *)removingHTMLFromTabTitleIfNeeded;
// nil if this is not scannable as an integer.
- (NSNumber *)integerNumber;
- (BOOL)getHashColorRed:(unsigned int *)red green:(unsigned int *)green blue:(unsigned int *)blue;
- (BOOL)interpolatedStringContainsNonliteral;
- (NSString *)it_stringByAppendingCharacter:(unichar)theChar;
- (NSDictionary<NSString *, NSString *> *)it_keyValuePairsSeparatedBy:(NSString *)separator;

- (UTF32Char)longCharacterAtIndex:(NSInteger)i;
- (NSString *)stringByReplacingBaseCharacterWith:(UTF32Char)base;

@property (nonatomic, readonly) BOOL beginsWithWhitespace;
@property (nonatomic, readonly) BOOL endsWithWhitespace;

- (NSArray<NSString *> *)lastWords:(NSUInteger)count;
@property (nonatomic, readonly) NSString *firstNonEmptyLine;
- (NSString *)truncatedToLength:(NSInteger)maxLength ellipsis:(NSString *)ellipsis;
- (NSString * _Nullable)sanitizedUsername;
- (NSString * _Nullable)sanitizedHostname;
- (NSString *)sanitizedCommand;
- (NSString *)removingInvisibles;
- (NSString *)stringByReplacingUnicodeSpacesWithASCIISpace;
- (NSString *)stringByEscapingForRegex;

- (NSString *)chunkedWithLineLength:(NSInteger)length
                          separator:(NSString *)separator;

- (BOOL)parseKittyUnicodePlaceholder:(out VT100GridCoord * _Nullable)coord
                            imageMSB:(out int * _Nullable)imageMSB;

@property (nonatomic, readonly) NSString *it_sanitized;
@property(nonatomic, readonly) NSString *stringEnclosedInMarkdownInlineCode;

- (NSString *)it_normalized;

// `foo "bar baz" blotz "punk"` -> (["bar baz", "punk", "foo blotz")

- (iTermTuple<NSArray<NSString *> *, NSString *> *)queryBySplittingLiteralPhrases;
- (ScreenCharArray *)asScreenCharArray;

// Returns the number of terminal cells this string occupies when rendered.
- (int)screenWidthWithAmbiguousIsDoubleWidth:(BOOL)ambiguousIsDoubleWidth
                              unicodeVersion:(NSInteger)unicodeVersion
                               normalization:(iTermUnicodeNormalization)normalization;

+ (NSData *)dataForHexCodes:(NSString *)codes;
- (NSString *)it_pasteBracketed;

// Returns tuples of (substring, subsequent separator). The last tuple may have a nil subsequent separator.
- (NSArray<iTermTuple<NSString *, NSString *> *> *)it_componentsSeparatedByAnyStringIn:(NSArray<NSString *> *)separators;

@end

@interface NSMutableString (iTerm)

- (void)trimTrailingWhitespace;

// Puts backslashes before characters in shellEscapableCharacters.
- (void)escapeShellCharactersIncludingNewlines:(BOOL)includingNewlines;
- (void)escapeShellCharactersWithBackslashIncludingNewlines:(BOOL)includingNewlines;
- (void)escapeShellCharactersExceptTabAndNewline;

// foo' -> $'foo\\x27'
- (void)escapeShellCharactersForBash;

// Convenience method to append a single character.
- (void)appendCharacter:(unichar)c;
- (void)escapeCharacters:(NSString *)charsToEscape;

@end

NS_ASSUME_NONNULL_END
