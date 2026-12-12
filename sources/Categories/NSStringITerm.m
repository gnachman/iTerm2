/*
 **  NSStringIterm.m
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

#import "DebugLogging.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermCharacterSets.h"
#import "iTermMalloc.h"
#import "iTermKeyMappings.h"
#import "iTermKeystroke.h"
#import "iTermKeystrokeFormatter.h"
#import "iTermOrderedDictionary.h"
#import "iTermPreferences.h"
#import "iTermTuple.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermVariableScope.h"
#import "PorterStemmer/objc/PorterStemmer.h"
#import "NSArray+iTerm.h"
#import "NSAttributedString+PSM.h"
#import "NSData+iTerm.h"
#import "NSDictionary+iTerm.h"
#import "NSMutableAttributedString+iTerm.h"
#import "NSStringITerm.h"
#import "NSCharacterSet+iTerm.h"
#import "NSJSONSerialization+iTerm.h"
#import "NSObject+iTerm.h"
#import "RegexKitLite.h"
#import "ScreenChar.h"
#import "ScreenCharArray.h"
#import <apr-1/apr_base64.h>
#import <Carbon/Carbon.h>
#import <os/lock.h>
#import <Foundation/Foundation.h>
#import <NaturalLanguage/NaturalLanguage.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <wctype.h>

#import "iTermCharacterWidth.h"

BOOL iTermObjectIsEqualToString(id object, NSString *string) {
    if (!string && (!object || [object isKindOfClass:[NSString class]])) {
        return NO;
    }
    return [object isEqualToString:string];
}

@implementation NSString (iTerm)

+ (NSArray<NSNumber *> *)it_sortedAvailableStringEncodings {
    static NSArray<NSNumber *> *sorted;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableArray<NSDictionary *> *pairs = [NSMutableArray array];
        for (const NSStringEncoding *ptr = [NSString availableStringEncodings]; *ptr; ++ptr) {
            [pairs addObject:@{ @"encoding": @(*ptr),
                                @"name": [NSString localizedNameOfStringEncoding:*ptr] }];
        }
        [pairs sortUsingComparator:^NSComparisonResult(NSDictionary *lhs, NSDictionary *rhs) {
            return [lhs[@"name"] caseInsensitiveCompare:rhs[@"name"]];
        }];
        sorted = [pairs mapWithBlock:^id(NSDictionary *pair) {
            return pair[@"encoding"];
        }];
    });
    return sorted;
}

+ (BOOL)it_isAvailableStringEncoding:(NSStringEncoding)encoding {
    for (const NSStringEncoding *ptr = [NSString availableStringEncodings]; *ptr; ++ptr) {
        if (*ptr == encoding) {
            return YES;
        }
    }
    return NO;
}

+ (NSString *)stringWithInt:(int)num {
    return [NSString stringWithFormat:@"%d", num];
}

+ (BOOL)isDoubleWidthCharacter:(int)unicode
        ambiguousIsDoubleWidth:(BOOL)ambiguousIsDoubleWidth
                unicodeVersion:(NSInteger)version
                fullWidthFlags:(BOOL)fullWidthFlags {
    return iTermIsDoubleWidthCharacter(unicode, ambiguousIsDoubleWidth, (int)version, fullWidthFlags);
}

+ (NSString *)stringWithLongCharacter:(UTF32Char)longCharacter {
    if (longCharacter <= 0xffff) {
        unichar c = longCharacter;
        return [self stringWithCharacters:&c length:1];
    }
    UniChar c[2];
    CFStringGetSurrogatePairForLongCharacter(longCharacter, c);
    return [[NSString alloc] initWithCharacters:c length:2];
}

+ (NSString *)stringFromPasteboard {
    NSPasteboard *board;
    if (gDebugLogging) {
        DLog(@"--- begin list of items ---");
        for (NSPasteboardItem *item in [[NSPasteboard generalPasteboard] pasteboardItems]) {
            DLog(@"Item=%@", item);
            for (NSPasteboardType type in item.types) {
                DLog(@"  For type %@: plist=%@ data=%@ string=%@", type, [item propertyListForType:type], [item dataForType:type], [item stringForType:type]);
            }
        }
        DLog(@"--- end list of items ---");
    }
    board = [NSPasteboard generalPasteboard];
    if (!board) {
        RLog(@"Failed to get the general pasteboard!");
        return nil;
    }

    NSArray *supportedTypes = @[ NSPasteboardTypeFileURL, NSPasteboardTypeString ];
    NSString *bestType = [board availableTypeFromArray:supportedTypes];

    NSString* info = nil;
    DLog(@"Getting pasteboard string...");
    const BOOL remote = ([board availableTypeFromArray:@[ (NSPasteboardType)@"com.apple.is-remote-clipboard" ]] != nil);
    const BOOL isURL = [bestType isEqualToString:NSPasteboardTypeFileURL];
    if (remote && isURL) {
        DLog(@"Pasteboard has a string from a remote clipboard");
        NSArray<NSURL *> *urls = [board readObjectsForClasses:@[ [NSURL class] ]
                                                      options:nil];
        NSArray<NSString *> *strings = [urls mapWithBlock:^id _Nullable(NSURL * _Nonnull url) {
            DLog(@"Load %@", url);
            NSAttributedString *attributedString = [[NSAttributedString alloc] initWithURL:url
                                                                                   options:@{}
                                                                        documentAttributes:nil
                                                                                     error:nil];
            DLog(@"Got string of length %@", @(attributedString.length));
            return attributedString.string;
        }];
        DLog(@"Concatenate %@ strings", @(strings.count));
        info = [strings componentsJoinedByString:@"\n"];
    } else if (isURL) {
        NSArray<NSURL *> *urls = [board readObjectsForClasses:@[ [NSURL class] ]
                                                      options:nil];
        NSMutableArray *escapedFilenames = [NSMutableArray array];
        DLog(@"Pasteboard has filenames: %@.", urls);
        for (NSURL *url in urls) {
            NSString *filename = url.path;
            NSString *escaped = [filename stringWithEscapedShellCharactersIncludingNewlines:YES];
            if (escaped) {
                [escapedFilenames addObject:escaped];
            }
        }
        if (escapedFilenames.count > 0) {
            info = [escapedFilenames componentsJoinedByString:@" "];
        }
        if ([info length] == 0) {
            info = nil;
        }
    } else {
        DLog(@"Pasteboard has a string.");
        info = [board stringForType:NSPasteboardTypeString];
    }
    if (!info) {
        DLog(@"Using fallback technique of iterating pasteboard items %@", [[NSPasteboard generalPasteboard] pasteboardItems]);
        for (NSPasteboardItem *item in [[NSPasteboard generalPasteboard] pasteboardItems]) {
            info = [item stringForType:UTTypeUTF8PlainText.identifier];
            if (info) {
                return info;
            }
        }
    }
    return info;
}

+ (NSString *)shellEscapableCharacters {
    return @"\\ ()\"&'!$<>;|*?[]#`\t{}^+=@~";
}

- (NSString *)stringWithBackslashEscapedShellCharactersIncludingNewlines:(BOOL)includingNewlines {
    NSMutableString *aMutableString = [[NSMutableString alloc] initWithString:self];
    [aMutableString escapeShellCharactersWithBackslashIncludingNewlines:includingNewlines];
    return [NSString stringWithString:aMutableString];
}

- (NSString *)stringEscapedForBash {
    NSMutableString *aMutableString = [[NSMutableString alloc] initWithString:self];
    [aMutableString escapeShellCharactersForBash];
    return [NSString stringWithString:aMutableString];
}

- (NSString *)quotedStringForPaste {
    const NSUInteger length = self.length;
    NSMutableString *result = [NSMutableString stringWithCapacity:length + 2];
    [result appendString:@"\""];

    for (NSUInteger i = 0; i < length; i++) {
        uint32_t cp = [self characterAtIndex:i];

        if (CFStringIsSurrogateHighCharacter(cp)) {
            if (i + 1 < length) {
                uint16_t lo = [self characterAtIndex:i + 1];
                if (CFStringIsSurrogateLowCharacter(lo)) {
                    cp = CFStringGetLongCharacterForSurrogatePair((UniChar)cp, lo);
                    i += 1;
                }
            }
        }

        switch (cp) {
            case '\"': {
                [result appendString:@"\\\""];
                break;
            }
            case '\\': {
                [result appendString:@"\\\\"];
                break;
            }
            case '\n': {
                [result appendString:@"\\n"];
                break;
            }
            case '\r': {
                [result appendString:@"\\r"];
                break;
            }
            case '\t': {
                [result appendString:@"\\t"];
                break;
            }
            case '\b': {
                [result appendString:@"\\b"];
                break;
            }
            case '\f': {
                [result appendString:@"\\f"];
                break;
            }
            case '\a': {
                [result appendString:@"\\a"];
                break;
            }
            case '\v': {
                [result appendString:@"\\v"];
                break;
            }
            default: {
                if (cp < 0x20 || cp == 0x7F) {
                    [result appendFormat:@"\\x%02x", (unsigned int)cp];
                } else if (cp >= 0x80 && cp <= 0x9F) {
                    [result appendFormat:@"\\x%02x", (unsigned int)cp];
                } else if (cp >= 0xD800 && cp <= 0xDFFF) {
                    // Lone surrogate (invalid UTF-16) - escape it
                    [result appendFormat:@"\\u%04x", (unsigned int)cp];
                } else if (cp > 0xFFFF) {
                    // Valid supplementary plane character - output directly
                    uint32_t chars[1] = { cp };
                    NSString *s = [[NSString alloc] initWithBytes:chars
                                                           length:sizeof(uint32_t)
                                                         encoding:NSUTF32LittleEndianStringEncoding];
                    [result appendString:s];
                } else {
                    [result appendFormat:@"%C", (unichar)cp];
                }
                break;
            }
        }
    }

    [result appendString:@"\""];
    return result;
}

- (NSString *)stringWithEscapedShellCharactersIncludingNewlines:(BOOL)includingNewlines {
    NSMutableString *aMutableString = [[NSMutableString alloc] initWithString:self];
    [aMutableString escapeShellCharactersIncludingNewlines:includingNewlines];
    return [NSString stringWithString:aMutableString];
}

- (NSString *)stringWithEscapedShellCharactersExceptTabAndNewline {
    NSMutableString *aMutableString = [[NSMutableString alloc] initWithString:self];
    [aMutableString escapeShellCharactersExceptTabAndNewline];
    return [NSString stringWithString:aMutableString];
}

- (NSString *)stringWithShellEscapedTabs {
    const int kLNEXT = 22;
    NSString *replacement = [NSString stringWithFormat:@"%c\t", kLNEXT];

    return [self stringByReplacingOccurrencesOfString:@"\t" withString:replacement];
}

- (NSString*)stringWithLinefeedNewlines
{
    return [[self stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\r"]
            stringByReplacingOccurrencesOfString:@"\n" withString:@"\r"];
}

- (NSArray<NSString *> *)componentsBySplittingProfileListQuery {
    NSMutableArray<NSString *> *result = [NSMutableArray array];

    BOOL inDoubleQuotes = NO; // Are we inside double quotes?
    BOOL escape = NO;  // Should this char be escaped?
    NSMutableString *currentValue = [NSMutableString string];
    BOOL isFirstCharacterOfWord = YES;

    for (NSInteger i = 0; i <= self.length; i++) {
        unichar c;
        if (i < self.length) {
            c = [self characterAtIndex:i];
            if (c == 0) {
                // Pretty sure this can't happen, but better to be safe.
                c = ' ';
            }
        } else {
            // Signifies end-of-string.
            c = 0;
            escape = NO;
        }

        if (c == '\\' && !escape) {
            escape = YES;
            continue;
        }

        if (escape) {
            isFirstCharacterOfWord = NO;
            escape = NO;
            if (inDoubleQuotes) {
                // Determined by testing with bash.
                if (c == '"') {
                    [currentValue appendString:@"\""];
                } else if (c == '\\') {
                    [currentValue appendString:@"\\"];
                } else {
                    [currentValue appendFormat:@"\\%C", c];
                }
            } else {
                [currentValue appendFormat:@"%C", c];
            }
            continue;
        }

        if (c == '"') {
            inDoubleQuotes = !inDoubleQuotes;
            isFirstCharacterOfWord = NO;
            continue;
        }
        if (c == 0) {
            inDoubleQuotes = NO;
        }

        // Treat end-of-string like whitespace.
        BOOL isWhitespace = (c == 0 || iswspace(c));

        if (!inDoubleQuotes && isWhitespace) {
            if (!isFirstCharacterOfWord) {
                [result addObject:currentValue];

                currentValue = [NSMutableString string];
                isFirstCharacterOfWord = YES;
            }
            // Ignore whitespace not in quotes or escaped.
            continue;
        }

        if (isFirstCharacterOfWord) {
            isFirstCharacterOfWord = NO;
        }
        [currentValue appendFormat:@"%C", c];
    }

    return result;
}

- (NSString *)it_substringToIndex:(NSInteger)index {
    if (index < 0) {
        return @"";
    }
    if (self.length < index) {
        return self;
    }
    return [self substringToIndex:index];
}

- (void)enumerateLongCharacters:(void (^)(UTF32Char c, BOOL *stop))block {
    const NSInteger length = self.length;
    BOOL expectingLowSurrogate = NO;
    unichar highSurrogate = 0;

    BOOL stop = NO;
    for (NSInteger i = 0; !stop && i < length; i++) {
        unichar c = [self characterAtIndex:i];
        if (IsHighSurrogate(c)) {
            // If the previous character was also a high surrogate, quitely ignore it.
            expectingLowSurrogate = YES;
            highSurrogate = c;
            continue;
        }
        if (IsLowSurrogate(c)) {
            if (expectingLowSurrogate) {
                block(DecodeSurrogatePair(highSurrogate, c), &stop);
                expectingLowSurrogate = NO;
            }
            // If the previous character was not a high surrogate, quitely ignore this one.
            continue;
        }
        // Not a surrogate
        block(c, &stop);
    }
}

- (void)enumerateLongCharactersWithIndex:(void (^)(UTF32Char c, NSUInteger i, BOOL *stop))block {
    const NSInteger length = self.length;
    BOOL expectingLowSurrogate = NO;
    unichar highSurrogate = 0;

    BOOL stop = NO;
    for (NSInteger i = 0; !stop && i < length; i++) {
        unichar c = [self characterAtIndex:i];
        if (IsHighSurrogate(c)) {
            // If the previous character was also a high surrogate, quitely ignore it.
            expectingLowSurrogate = YES;
            highSurrogate = c;
            continue;
        }
        if (IsLowSurrogate(c)) {
            if (expectingLowSurrogate) {
                block(DecodeSurrogatePair(highSurrogate, c), i, &stop);
                expectingLowSurrogate = NO;
            }
            // If the previous character was not a high surrogate, quitely ignore this one.
            continue;
        }
        // Not a surrogate
        block(c, i, &stop);
    }
}

- (NSString *)it_escapedForRegex {
    NSMutableString *result = [NSMutableString string];
    [self enumerateLongCharacters:^(UTF32Char c, BOOL *stop) {
        if ((c >= '0' && c <= '9') ||
            (c >= 'A' && c <= 'Z') ||
            (c >= 'a' && c <= 'z')) {
            [result appendCharacter:c];
        } else {
            [result appendFormat:@"\\U%08x", c];
        }
    }];
    return result;
}

- (NSArray<NSString *> *)componentsInShellCommand {
    NSNumber *nkey = @'n';
    NSNumber *akey = @'a';
    NSNumber *tkey = @'t';
    NSNumber *rkey = @'r';
    return [self componentsBySplittingStringWithQuotesAndBackslashEscaping:@{ nkey: @"\n",
                                                                              akey: @"\x07",
                                                                              tkey: @"\t",
                                                                              rkey: @"\r" } ];
}

- (NSString *)it_compressedString {
    NSData *data = [self dataUsingEncoding:NSUTF8StringEncoding];
    data = [data it_compressedData];
    return [data base64EncodedStringWithOptions:0];
}

- (NSString *)it_stringByExpandingBackslashEscapedCharacters {
    // Covers the superset of C-style (\n \r \t \a \e \\) and JSON-style
    // (\n \r \t \b \f \" \\ \/) single-character escapes, plus \uXXXX below.
    NSDictionary *escapes = @{ @'n':  @('\n'),
                               @'r':  @('\r'),
                               @'t':  @('\t'),
                               @'a':  @('\x07'),
                               @'b':  @('\x08'),
                               @'f':  @('\x0c'),
                               @'e':  @('\e'),
                               @'\\': @('\\'),
                               @'"':  @('"'),
                               @'/':  @('/') };
    NSMutableString *result = [NSMutableString string];
    NSInteger start = 0;
    BOOL escape = NO;
    for (NSInteger i = 0; i < self.length; i++) {
        unichar c = [self characterAtIndex:i];
        if (escape) {
            if (c == 'u' && i + 4 < self.length) {
                NSString *substring = [self substringWithRange:NSMakeRange(i + 1, 4)];
                NSScanner *scanner = [NSScanner scannerWithString:substring];
                unsigned int hexValue = 0;

                if ([scanner scanHexInt:&hexValue] && scanner.scanLocation == 4) {
                    NSString *replacement = [NSString stringWithLongCharacter:hexValue];
                    [result appendString:[self substringWithRange:NSMakeRange(start, i - start - 1)]];
                    [result appendString:replacement];
                    i += 4;
                    start = i + 1;
                }
            } else {
                NSNumber *replacement = escapes[@(c)];
                if (replacement) {
                    [result appendString:[self substringWithRange:NSMakeRange(start, i - start - 1)]];
                    [result appendCharacter:replacement.shortValue];
                    start = i + 1;
                }
            }
            escape = NO;
        } else if (c == '\\') {
            escape = YES;
        }
    }
    if (self.length > start) {
        [result appendString:[self substringWithRange:NSMakeRange(start, self.length - start)]];
    }
    return result;
}

- (NSArray<NSString *> *)componentsBySplittingStringWithQuotesAndBackslashEscaping:(NSDictionary *)escapes {
    NSMutableArray<NSString *> *result = [NSMutableArray array];

    BOOL inSingleQuotes = NO;
    BOOL inDoubleQuotes = NO; // Are we inside double quotes?
    BOOL escape = NO;  // Should this char be escaped?
    NSMutableString *currentValue = [NSMutableString string];
    BOOL isFirstCharacterOfWord = YES;
    BOOL firstCharacterOfThisWordWasQuoted = YES;

    for (NSInteger i = 0; i <= self.length; i++) {
        unichar c;
        if (i < self.length) {
            c = [self characterAtIndex:i];
            if (c == 0) {
                // Pretty sure this can't happen, but better to be safe.
                c = ' ';
            }
        } else {
            // Signifies end-of-string.
            c = 0;
            escape = NO;
        }

        if (c == '\\' && !escape) {
            escape = YES;
            continue;
        }

        if (escape) {
            isFirstCharacterOfWord = NO;
            escape = NO;
            if (escapes[@(c)]) {
                [currentValue appendString:escapes[@(c)]];
            } else if (inDoubleQuotes) {
                // Determined by testing with bash.
                if (c == '"') {
                    [currentValue appendString:@"\""];
                } else if (c == '\\') {
                    [currentValue appendString:@"\\"];
                } else {
                    [currentValue appendFormat:@"\\%C", c];
                }
            } else if (inSingleQuotes) {
                // Determined by testing with bash.
                if (c == '\'') {
                    [currentValue appendFormat:@"\\"];
                } else {
                    [currentValue appendFormat:@"\\%C", c];
                }
            } else {
                [currentValue appendFormat:@"%C", c];
            }
            continue;
        }

        if (c == '"' && !inSingleQuotes) {
            inDoubleQuotes = !inDoubleQuotes;
            isFirstCharacterOfWord = NO;
            continue;
        }
        if (c == '\'' && !inDoubleQuotes) {
            inSingleQuotes = !inSingleQuotes;
            isFirstCharacterOfWord = NO;
            continue;
        }
        if (c == 0) {
            inSingleQuotes = NO;
            inDoubleQuotes = NO;
        }

        // Treat end-of-string like whitespace.
        BOOL isWhitespace = (c == 0 || iswspace(c));

        if (!inSingleQuotes && !inDoubleQuotes && isWhitespace) {
            if (!isFirstCharacterOfWord) {
                if (!firstCharacterOfThisWordWasQuoted) {
                    [result addObject:[currentValue stringByExpandingTildeInPathPreservingSlash]];
                } else {
                    [result addObject:currentValue];
                }
                currentValue = [NSMutableString string];
                firstCharacterOfThisWordWasQuoted = YES;
                isFirstCharacterOfWord = YES;
            }
            // Ignore whitespace not in quotes or escaped.
            continue;
        }

        if (isFirstCharacterOfWord) {
            firstCharacterOfThisWordWasQuoted = inDoubleQuotes || inSingleQuotes;
            isFirstCharacterOfWord = NO;
        }
        [currentValue appendFormat:@"%C", c];
    }

    return result;
}

// For unknown reasons stringByExpandingTildeInPath removes terminal slashes. This method puts them
// back. That is useful for completion suggestions.
// ~                   -> /Users/example
// ~/                  -> /Users/example/
// /Users/example/foo  -> /Users/example/foo
// /Users/example/foo/ -> /Users/example/foo/
- (NSString *)stringByExpandingTildeInPathPreservingSlash {
    // -[NSString stringByExpandingTildeInPath] silently truncates its
    // result at PATH_MAX (1024 chars on macOS) — a leftover from when
    // it was strictly a filesystem-path helper. The shell-arg splitter
    // hands us long argv elements (e.g. the prompt of a Code Review
    // claude invocation), which were getting capped at 1024.
    //
    // Tilde expansion only needs the first path component anyway —
    // ~ or ~user — so split there, expand just that prefix (which is
    // short), then glue the rest back on verbatim. Inputs without a
    // leading ~ get returned unchanged. A first component longer than
    // PATH_MAX wouldn't survive stringByExpandingTildeInPath either,
    // and almost certainly isn't a path, so leave those alone too.
    if (![self hasPrefix:@"~"]) {
        return self;
    }
    NSRange slashRange = [self rangeOfString:@"/"];
    NSString *firstComponent;
    NSString *rest;
    if (slashRange.location == NSNotFound) {
        firstComponent = self;
        rest = @"";
    } else {
        firstComponent = [self substringToIndex:slashRange.location];
        rest = [self substringFromIndex:slashRange.location];
    }
    if (firstComponent.length >= 1024) {
        return self;
    }
    NSString *expandedFirst = [firstComponent stringByExpandingTildeInPath];
    return [expandedFirst stringByAppendingString:rest];
}

- (NSString *)stringByReplacingBackreference:(int)n withString:(NSString *)s {
    return [self stringByReplacingEscapedChar:'0' + n withString:s];
}

static BOOL ishex(unichar c) {
    return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
}

static int fromhex(unichar c) {
    if (c >= '0' && c <= '9') {
        return c - '0';
    }
    if (c >= 'a' && c <= 'f') {
        return c - 'a' + 10;
    }
    return c - 'A' + 10;
}

- (NSData *)dataFromHexValues {
    NSMutableData *data = [NSMutableData data];
    int length = self.length;  // Convert to signed so length-1 is safe below.
    for (int i = 0; i < length - 1; i+=2) {
        const char high = fromhex([self characterAtIndex:i]) << 4;
        const char low = fromhex([self characterAtIndex:i + 1]);
        const char b = high | low;
        [data appendBytes:&b length:1];
    }
    return data;
}

- (NSData *)dataFromWhitespaceDelimitedHexValues {
    if (![self isMatchedByRegex:@"^[0-9A-Fa-f\\s]+$"]) {
        return nil;
    }
    NSArray<NSString *> *parts = [self componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSMutableData *result = [NSMutableData data];
    for (NSString *string in parts) {
        if (string.length % 2 != 0) {
            return nil;
        }
        NSData *subdata = [string dataFromHexValues];
        [result appendData:subdata];
    }
    return result;
}

- (NSString *)stringByReplacingEscapedHexValuesWithChars {
    NSMutableArray *ranges = [NSMutableArray array];
    NSRange range = [self rangeOfString:@"\\x"];
    while (range.location != NSNotFound) {
        int numSlashes = 0;
        for (int i = range.location - 1; i >= 0 && [self characterAtIndex:i] == '\\'; i--) {
            ++numSlashes;
        }
        if (range.location + 3 < self.length) {
            if (numSlashes % 2 == 0) {
                unichar c1 = [self characterAtIndex:range.location + 2];
                unichar c2 = [self characterAtIndex:range.location + 3];
                if (ishex(c1) && ishex(c2)) {
                    range.length += 2;
                    [ranges insertObject:[NSValue valueWithRange:range] atIndex:0];
                }
            }
        }
        range = [self rangeOfString:@"\\x"
                            options:0
                              range:NSMakeRange(range.location + 1, self.length - range.location - 1)];
    }

    NSString *newString = self;
    for (NSValue *value in ranges) {
        NSRange r = [value rangeValue];

        unichar c1 = [self characterAtIndex:r.location + 2];
        unichar c2 = [self characterAtIndex:r.location + 3];
        unichar c = (fromhex(c1) << 4) + fromhex(c2);
        NSString *s = [NSString stringWithCharacters:&c length:1];
        newString = [newString stringByReplacingCharactersInRange:r withString:s];
    }

    return newString;
}

- (NSString *)stringByReplacingEscapedChar:(unichar)echar withString:(NSString *)maybeString {
    NSString *s = maybeString ?: @"";
    NSString *br = [NSString stringWithFormat:@"\\%C", echar];
    NSMutableArray *ranges = [NSMutableArray array];
    NSRange range = [self rangeOfString:br];
    while (range.location != NSNotFound) {
        int numSlashes = 0;
        for (int i = range.location - 1; i >= 0 && [self characterAtIndex:i] == '\\'; i--) {
            ++numSlashes;
        }
        if (numSlashes % 2 == 0) {
            [ranges insertObject:[NSValue valueWithRange:range] atIndex:0];
        }
        range = [self rangeOfString:br
                            options:0
                              range:NSMakeRange(range.location + 1, self.length - range.location - 1)];
    }

    NSString *newString = self;
    for (NSValue *value in ranges) {
        NSRange r = [value rangeValue];
        newString = [newString stringByReplacingCharactersInRange:r withString:s];
    }

    return newString;
}

- (NSString *)stringByReplacingCommonlyEscapedCharactersWithControls {
    NSString *p = [self stringByReplacingEscapedChar:'a' withString:@"\x07"];
    p = [p stringByReplacingEscapedChar:'b' withString:@"\x08"];
    p = [p stringByReplacingEscapedChar:'e' withString:@"\x1b"];
    p = [p stringByReplacingEscapedChar:'n' withString:@"\n"];
    p = [p stringByReplacingEscapedChar:'r' withString:@"\r"];
    p = [p stringByReplacingEscapedChar:'t' withString:@"\t"];
    p = [p stringByReplacingEscapedChar:'\\' withString:@"\\"];
    p = [p stringByReplacingEscapedHexValuesWithChars];
    return p;
}

- (NSString *)stringByEscapingControlCharactersAndBackslash {
    NSString *result = [self stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
    for (int i = 0; i < 32; i++) {
        NSString *replacement = [NSString stringWithFormat:@"\\x%04x", i];
        if (i == '\n') {
            replacement = @"\\n";
        } else if (i == '\r') {
            replacement = @"\\r";
        } else if (i == '\t') {
            replacement = @"\\t";
        }
        result = [result stringByReplacingOccurrencesOfString:[NSString stringWithLongCharacter:i]
                                                   withString:replacement];
    }
    return result;
}

// foo"bar -> foo\"bar
// foo\bar -> foo\\bar
// foo\"bar -> foo\\\"bar
- (NSString *)stringByEscapingQuotes {
    return [[self stringByReplacingLiteralOccurrencesOfString:@"\\" withString:@"\\\\"]
            stringByReplacingLiteralOccurrencesOfString:@"\"" withString:@"\\\""];
}

// -stringByReplacingOccurrencesOfString:withString: does not find a character that is followed by a
// combining mark. Code that parses the result one code unit at a time does, so escaping has to also.
- (NSString *)stringByReplacingLiteralOccurrencesOfString:(NSString *)target
                                               withString:(NSString *)replacement {
    return [self stringByReplacingOccurrencesOfString:target
                                           withString:replacement
                                              options:NSLiteralSearch
                                                range:NSMakeRange(0, self.length)];
}

// Returns the number of valid bytes in a sequence from a row in table 3-7 of the Unicode 6.2 spec.
// Returns 0 if no bytes are valid (a true maximal subpart is never less than 1).
static int maximal_subpart_of_row(const unsigned char *datap,
                                  int datalen,
                                  int bytesInRow,
                                  int *min,  // array of min values, with |bytesInRow| elements.
                                  int *max)  // array of max values, with |bytesInRow| elements.
{
    for (int i = 0; i < bytesInRow && i < datalen; i++) {
        const int v = datap[i];
        if (v < min[i] || v > max[i]) {
            return i;
        }
    }
    return bytesInRow;
}

// This function finds the longest initial sequence of bytes that look like a valid UTF-8 sequence.
// It's used to gobble them up and replace them with a <?> replacement mark in an invalid sequence.
static int minimal_subpart(const unsigned char *datap, int datalen)
{
    // This comes from table 3-7 in http://www.unicode.org/versions/Unicode6.2.0/ch03.pdf
    struct {
        int numBytes;  // Num values in min, max arrays
        int min[4];    // Minimum values for each byte in a utf-8 sequence.
        int max[4];    // Max values.
    } wellFormedSequencesTable[] = {
        {
            1,
            { 0x00, -1, -1, -1, },
            { 0x7f, -1, -1, -1, },
        },
        {
            2,
            { 0xc2, 0x80, -1, -1, },
            { 0xdf, 0xbf, -1, -1 },
        },
        {
            3,
            { 0xe0, 0xa0, 0x80, -1, },
            { 0xe0, 0xbf, 0xbf, -1 },
        },
        {
            3,
            { 0xe1, 0x80, 0x80, -1, },
            { 0xec, 0xbf, 0xbf, -1, },
        },
        {
            3,
            { 0xed, 0x80, 0x80, -1, },
            { 0xed, 0x9f, 0xbf, -1 },
        },
        {
            3,
            { 0xee, 0x80, 0x80, -1, },
            { 0xef, 0xbf, 0xbf, -1, },
        },
        {
            4,
            { 0xf0, 0x90, 0x80, -1, },
            { 0xf0, 0xbf, 0xbf, -1, },
        },
        {
            4,
            { 0xf1, 0x80, 0x80, 0x80, },
            { 0xf3, 0xbf, 0xbf, 0xbf, },
        },
        {
            4,
            { 0xf4, 0x80, 0x80, 0x80, },
            { 0xf4, 0x8f, 0xbf, 0xbf },
        },
        { -1, { -1 }, { -1 } }
    };

    int longest = 0;
    for (int row = 0; wellFormedSequencesTable[row].numBytes > 0; row++) {
        longest = MAX(longest,
                      maximal_subpart_of_row(datap,
                                             datalen,
                                             wellFormedSequencesTable[row].numBytes,
                                             wellFormedSequencesTable[row].min,
                                             wellFormedSequencesTable[row].max));
    }
    return MIN(datalen, MAX(1, longest));
}

int decode_utf8_char(const unsigned char *datap,
                     int datalen,
                     int * restrict result) {
    unsigned int theChar;
    int utf8Length;
    unsigned char c;
    // This maps a utf-8 sequence length to the smallest code point it should
    // encode (e.g., using 5 bytes to encode an ascii character would be
    // considered an error).
    unsigned int smallest[7] = { 0, 0, 0x80UL, 0x800UL, 0x10000UL, 0x200000UL, 0x4000000UL };

    if (datalen == 0) {
        return 0;
    }

    c = *datap;
    if ((c & 0x80) == 0x00) {
        *result = c;
        return 1;
    } else if ((c & 0xE0) == 0xC0) {
        theChar = c & 0x1F;
        utf8Length = 2;
    } else if ((c & 0xF0) == 0xE0) {
        theChar = c & 0x0F;
        utf8Length = 3;
    } else if ((c & 0xF8) == 0xF0) {
        theChar = c & 0x07;
        utf8Length = 4;
    } else if ((c & 0xFC) == 0xF8) {
        theChar = c & 0x03;
        utf8Length = 5;
    } else if ((c & 0xFE) == 0xFC) {
        theChar = c & 0x01;
        utf8Length = 6;
    } else {
        return -1;
    }
    for (int i = 1; i < utf8Length; i++) {
        if (datalen <= i) {
            return 0;
        }
        c = datap[i];
        if ((c & 0xc0) != 0x80) {
            // Expected a continuation character but did not get one.
            return -i;
        }
        theChar = (theChar << 6) | (c & 0x3F);
    }

    if (theChar < smallest[utf8Length]) {
        // A too-long sequence was used to encode a value. For example, a 4-byte sequence must encode
        // a value of at least 0x10000 (it is F0 90 80 80). A sequence like F0 8F BF BF is invalid
        // because there is a 3-byte sequence to encode U+FFFF (the sequence is EF BF BF).
        return -minimal_subpart(datap, datalen);
    }

    // Reject UTF-16 surrogates. They are invalid UTF-8 sequences.
    // Reject characters above U+10FFFF, as they are also invalid UTF-8 sequences.
    if ((theChar >= 0xD800 && theChar <= 0xDFFF) || theChar > 0x10FFFF) {
        return -minimal_subpart(datap, datalen);
    }

    *result = (int)theChar;
    return utf8Length;
}

- (NSString *)initWithUTF8DataIgnoringErrors:(NSData *)data {
    const unsigned char *p = data.bytes;
    int len = data.length;
    int utf8DecodeResult;
    int theChar = 0;
    NSMutableData *utf16Data = [NSMutableData data];

    while (len > 0) {
        utf8DecodeResult = decode_utf8_char(p, len, &theChar);
        if (utf8DecodeResult == 0) {
            // Stop on end of stream.
            break;
        } else if (utf8DecodeResult < 0) {
            theChar = UNICODE_REPLACEMENT_CHAR;
            utf8DecodeResult = -utf8DecodeResult;
        } else if (theChar > 0xFFFF) {
            // Convert to surrogate pair.
            UniChar high, low;
            high = ((theChar - 0x10000) >> 10) + 0xd800;
            low = (theChar & 0x3ff) + 0xdc00;

            [utf16Data appendBytes:&high length:sizeof(high)];
            theChar = low;
        }

        UniChar c = theChar;
        [utf16Data appendBytes:&c length:sizeof(c)];

        p += utf8DecodeResult;
        len -= utf8DecodeResult;
    }

    return [self initWithData:utf16Data encoding:NSUTF16LittleEndianStringEncoding];
}

- (NSString *)stringWithOnlyDigits {
    NSMutableString *s = [NSMutableString string];
    for (int i = 0; i < self.length; i++) {
        unichar c = [self characterAtIndex:i];
        if (iswdigit(c)) {
            [s appendFormat:@"%c", (char)c];
        }
    }
    return s;
}

- (NSString*)it_stringByTrimmingLeadingWhitespace {
    int i = 0;

    while ((i < self.length) &&
           [[NSCharacterSet whitespaceCharacterSet] characterIsMember:[self characterAtIndex:i]]) {
        i++;
    }
    return [self substringFromIndex:i];
}

- (NSString *)base64EncodedWithEncoding:(NSStringEncoding)encoding {
    NSData *data = [self dataUsingEncoding:encoding];
    return [data base64EncodedStringWithOptions:0];
}

- (BOOL)mayBeBase64Encoded {
    if ([self rangeOfCharacterFromSet:[NSCharacterSet it_base64Characters].invertedSet].location == NSNotFound) {
        return YES;
    }
    if ([self rangeOfCharacterFromSet:[NSCharacterSet it_urlSafeBase64Characters].invertedSet].location == NSNotFound) {
        return YES;
    }
    return NO;
}

- (NSString *)stringByBase64DecodingStringWithEncoding:(NSStringEncoding)encoding {
    // The data is nil when nothing decodes. -initWithData:encoding: is declared nonnull and
    // gives the same empty string for nil as for empty data.
    return [[NSString alloc] initWithData:[NSData dataWithBase64EncodedString:self] ?: [NSData data]
                                 encoding:encoding];
}

- (NSString *)it_stringByTrimmingTrailingWhitespace {
    return [self stringByTrimmingTrailingCharactersFromCharacterSet:[NSCharacterSet whitespaceCharacterSet]];
}

- (NSString *)stringByTrimmingTrailingCharactersFromCharacterSet:(NSCharacterSet *)charset {
    NSCharacterSet *invertedCharset = [charset invertedSet];
    NSRange rangeOfLastWantedCharacter = [self rangeOfCharacterFromSet:invertedCharset
                                                               options:NSBackwardsSearch];
    if (rangeOfLastWantedCharacter.location == NSNotFound) {
        if ([self rangeOfCharacterFromSet:charset].location == NSNotFound) {
            return self;
        } else {
            return @"";
        }
    } else if (rangeOfLastWantedCharacter.location + rangeOfLastWantedCharacter.length < self.length) {
        NSUInteger i = rangeOfLastWantedCharacter.location + rangeOfLastWantedCharacter.length;
        return [self substringToIndex:i];
    }
    return self;
}

// Returns a substring of contiguous characters only from a given character set
// including some character in the middle of the "haystack" (source) string.
- (NSString *)substringIncludingOffset:(int)offset
                      fromCharacterSet:(NSCharacterSet *)charSet
                  charsTakenFromPrefix:(int*)charsTakenFromPrefixPtr
{
    if (![self length]) {
        if (charsTakenFromPrefixPtr) {
            *charsTakenFromPrefixPtr = 0;
        }
        return @"";
    }
    NSRange firstBadCharRange = [self rangeOfCharacterFromSet:[charSet invertedSet]
                                                      options:NSBackwardsSearch
                                                        range:NSMakeRange(0, offset)];
    NSRange lastBadCharRange = [self rangeOfCharacterFromSet:[charSet invertedSet]
                                                     options:0
                                                       range:NSMakeRange(offset, [self length] - offset)];
    int start = 0;
    int end = [self length];
    if (firstBadCharRange.location != NSNotFound) {
        start = NSMaxRange(firstBadCharRange);
        if (charsTakenFromPrefixPtr) {
            *charsTakenFromPrefixPtr = offset - start;
        }
    } else if (charsTakenFromPrefixPtr) {
        *charsTakenFromPrefixPtr = offset;
    }

    if (lastBadCharRange.location != NSNotFound) {
        end = lastBadCharRange.location;
    }

    return [self substringWithRange:NSMakeRange(start, end - start)];
}

// Transforms a string like "(abc)def" into "abc".
- (NSString *)stringByRemovingEnclosingPunctuationMarks {
    if (self.length == 0) {
        return self;
    }
    NSDictionary *wrappers = @{ @('('): @")",
                                @('[') : @"]",
                                @('"'): @"\"",
                                @('\''): @"'",
                                @((unichar)0xFF08): @"）",
                                @((unichar)0xFF3B): @"］",
                                @((unichar)0xFF5B): @"｝",
                                @((unichar)0x3010): @"】",
                                @((unichar)0x300A): @"》",
                                @((unichar)0x3008): @"〉",
                                @((unichar)0x300C): @"」",
                                @((unichar)0x300E): @"』",
                                @((unichar)0x201C): @"”",
                                @((unichar)0x2018): @"’" };
    unichar c = [self characterAtIndex:0];
    NSString *closingString = wrappers[@(c)];
    NSString *string = self;
    if (closingString) {
        string = [string substringFromIndex:1];
        NSRange range = [string rangeOfString:closingString];
        if (range.location != NSNotFound) {
            return [string substringToIndex:range.location];
        }
    }

    return string;
}

- (NSRange)rangeOfURLInString {
    return [self rangeOfURLInStringAssumingScheme:YES];
}

- (NSRange)rangeOfURLInStringAssumingScheme:(BOOL)assumeScheme {
    NSString *trimmedURLString;

    // Trim whitespace
    trimmedURLString = [self stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

    if (![trimmedURLString length]) {
        return NSMakeRange(NSNotFound, 0);
    }

    const NSRange range = assumeScheme ? [trimmedURLString rangeOfString:@":"] : NSMakeRange(NSNotFound, 0);
    if (range.location != NSNotFound) {
        // Search backward to find the start of the scheme.
        NSMutableCharacterSet *schemeCharacterSet = [NSMutableCharacterSet alphanumericCharacterSet];
        [schemeCharacterSet addCharactersInString:@"-"];  // for chrome-devtools: and x-man-page:, issue 5298
        for (NSInteger i = ((NSInteger)range.location) - 1; i >= 0; i--) {
            if (![schemeCharacterSet characterIsMember:[trimmedURLString characterAtIndex:i]]) {
                trimmedURLString = [trimmedURLString substringFromIndex:i];

                // Handle URLs like *(http://example.com)
                NSInteger lengthBefore = trimmedURLString.length;
                trimmedURLString = [trimmedURLString stringByRemovingEnclosingPunctuationMarks];
                if (trimmedURLString.length == lengthBefore) {
                    // Handle URLs like *http://example.com
                    trimmedURLString = [trimmedURLString substringFromIndex:1];
                }
                break;
            }
        }
    } else {
        // If the string begins with an opening brace or quote, return just the bracketed string.
        trimmedURLString = [trimmedURLString stringByRemovingEnclosingPunctuationMarks];
    }
    if (![trimmedURLString length]) {
        return NSMakeRange(NSNotFound, 0);
    }

    // Remove trailing punctuation.
    trimmedURLString = [trimmedURLString stringByRemovingTerminatingPunctuation];
    trimmedURLString = [trimmedURLString stringByTrimmingLeadingHyphens];

    return [self rangeOfString:trimmedURLString];
}

- (NSString *)stringByRemovingSuffix:(NSString *)suffix {
    if (![self hasSuffix:suffix]) {
        return self;
    }
    return [self stringByDroppingLastCharacters:suffix.length];
}

- (NSString *)stringByRemovingPrefix:(NSString *)prefix {
    if (![self hasPrefix:prefix]) {
        return self;
    }
    return [self substringFromIndex:prefix.length];
}

- (NSString *)stringByRemovingTerminatingPunctuation {
    // Full-width CJK marks are always trimmed, independent of the user-configurable ASCII marks.
    NSString *marks = [[iTermAdvancedSettingsModel trailingPunctuationMarks] stringByAppendingString:@"。，、；：！？）］｝」』】》〉”’"];
    NSCharacterSet *punctuationCharacterSet = [NSCharacterSet characterSetWithCharactersInString:marks];
    NSRange range = [self rangeOfCharacterFromSet:punctuationCharacterSet options:(NSBackwardsSearch | NSAnchoredSearch)];
    if (range.length > 0 && range.location != NSNotFound) {
        return [self substringToIndex:range.location];
    } else {
        return self;
    }
}

- (NSString *)stringByTrimmingLeadingHyphens {
    NSCharacterSet *characterSet = [[NSCharacterSet characterSetWithCharactersInString:@"-"] invertedSet];
    const NSRange range = [self rangeOfCharacterFromSet:characterSet];
    if (range.location == NSNotFound) {
        return @"";
    }
    return [self substringFromIndex:range.location];
}

- (NSString *)stringByCapitalizingFirstLetter {
    if ([self length] == 0) {
        return self;
    }
    NSString *prefix = [self substringToIndex:1];
    NSString *suffix = [self substringFromIndex:1];
    return [[prefix uppercaseString] stringByAppendingString:suffix];
}

- (NSString *)it_contentHash {
    return [self dataUsingEncoding:NSUTF8StringEncoding].it_sha256.it_hexEncoded;
}

- (NSString *)it_unescapedTmuxWindowName {
    return [self stringByReplacingOccurrencesOfString:@"\\\\" withString:@"\\"];
}

- (BOOL)stringIsUrlLike {
    return [self hasPrefix:@"http://"] || [self hasPrefix:@"https://"];
}

- (NSFont *)fontValue {
    return [self fontValueWithLigaturesEnabled:YES];
}

- (NSFont *)fontValueWithLigaturesEnabled:(BOOL)ligaturesEnabled {
    if ([self length] == 0) {
        return [NSFont userFixedPitchFontOfSize:0.0] ?: [NSFont systemFontOfSize:[NSFont systemFontSize]];
    }

    NSScanner *scanner = [NSScanner scannerWithString:self];
    NSString *fontName = nil;
    [scanner scanUpToString:@" " intoString:&fontName];
    if (!fontName) {
        RLog(@"Failed to scan font name from “%@” so using system standard font", self);
        return [NSFont userFixedPitchFontOfSize:0.0] ?: [NSFont systemFontOfSize:[NSFont systemFontSize]];
    }
    scanner.charactersToBeSkipped = [NSCharacterSet characterSetWithCharactersInString:@" "];
    float fontSize = 0;
    if (![scanner scanFloat:&fontSize]) {
        RLog(@"Failed to scan font size from “%@” so using system standard font", self);
        return [NSFont userFixedPitchFontOfSize:0.0] ?: [NSFont systemFontOfSize:[NSFont systemFontSize]];
    }
    if ([fontName hasPrefix:@"."] && ![fontName hasPrefix:@".AppleSystemUIFont"]) {
        // Well this is terrible
        // Starting in, I guess, Ventura you can't round-trip font names for some mystery fonts.
        // Somehow users have a font name of .SFNS-Regular in their prefs. This came from maybe
        // an older OS version? Who the hell knows.
        // Anyway when you try to create it now it gives you motherfucking times roman out of pure
        // unadulterated spite.
        // I reversed coretext and found that it fucks you for not names that start with a . except
        // .AppleSystemUIFont. I guess I have to reverse this code every new OS version?
        // 🖕to you too, CoreText.
        // This will probably break something but fucked if I know what.
        // Issue 10625
        DLog(@"Translate font %@ to system font", fontName);
        return [NSFont systemFontOfSize:fontSize];
    }
    NSString *suffix = [self substringFromIndex:scanner.scanLocation];
    NSDictionary *dict = [NSDictionary castFrom:[NSJSONSerialization JSONObjectWithData:[suffix dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil]];
    NSArray *featureSettings = [NSArray castFrom:dict[@"featureSettings"]];
    NSMutableDictionary *attributes = [@{
        NSFontNameAttribute: fontName,
        NSFontSizeAttribute: @(fontSize),
    } mutableCopy];
    if (featureSettings) {
        if (!ligaturesEnabled) {
            featureSettings = [featureSettings filteredArrayUsingBlock:^BOOL(id anObject) {
                NSDictionary *dict = [NSDictionary castFrom:anObject];
                if (!dict) {
                    return YES;
                }
                NSNumber *value = [NSNumber castFrom:dict[(__bridge NSString *)kCTFontFeatureTypeIdentifierKey]];
                if (!value) {
                    return YES;
                }
                return value.integerValue != kStylisticAlternativesType;
            }];
        }
        attributes[NSFontFeatureSettingsAttribute] = featureSettings;
    }
    NSFontDescriptor *descriptor = [[NSFontDescriptor alloc] initWithFontAttributes:attributes];
    NSFont *aFont = [NSFont fontWithDescriptor:descriptor textTransform:nil];
    if (aFont == nil) {
        RLog(@"Failed to look up font named %@. Falling back to to user font", fontName);
        CGFloat fallbackSize = fontSize > 0 ? fontSize : 0.0;
        return [NSFont userFixedPitchFontOfSize:fallbackSize] ?: [NSFont systemFontOfSize:fallbackSize ?: [NSFont systemFontSize]];
    }
    DLog(@"Font %@ is %@", fontName, aFont);

    return aFont;
}

- (NSString *)hexEncodedString {
    NSMutableString *result = [NSMutableString string];
    for (int i = 0; i < self.length; i++) {
        [result appendFormat:@"%02X", [self characterAtIndex:i]];
    }
    return [result copy];
}

+ (NSString *)stringWithHexEncodedString:(NSString *)hexEncodedString {
    NSMutableString *result = [NSMutableString string];
    for (int i = 0; i + 1 < hexEncodedString.length; i += 2) {
        char buffer[3] = { [hexEncodedString characterAtIndex:i],
            [hexEncodedString characterAtIndex:i + 1],
            0 };
        int value;
        sscanf(buffer, "%02x", &value);
        [result appendFormat:@"%C", (unichar)value];
    }
    return [result copy];
}

// Return TEC converter between UTF16 variants, or NULL on failure.
// You should call TECDisposeConverter on the returned obj.
static TECObjectRef CreateTECConverterForUTF8Variants(TextEncodingVariant variant) {
    TextEncoding utf16Encoding = CreateTextEncoding(kTextEncodingUnicodeDefault,
                                                    kTextEncodingDefaultVariant,
                                                    kUnicodeUTF16Format);
    TextEncoding hfsPlusEncoding = CreateTextEncoding(kTextEncodingUnicodeDefault,
                                                      variant,
                                                      kUnicodeUTF16Format);

    TECObjectRef conv;
    if (TECCreateConverter(&conv, utf16Encoding, hfsPlusEncoding) != noErr) {
        NSLog(@"Failed to create HFS Plus converter.\n");
        return NULL;
    }

    return conv;
}

- (NSString *)_convertBetweenUTF8AndHFSPlusAsPrecomposition:(BOOL)precompose {
    static TECObjectRef gHFSPlusComposed;
    static TECObjectRef gHFSPlusDecomposed;
    static os_unfair_lock gTECLock = OS_UNFAIR_LOCK_INIT;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        gHFSPlusComposed = CreateTECConverterForUTF8Variants(kUnicodeHFSPlusCompVariant);
        gHFSPlusDecomposed = CreateTECConverterForUTF8Variants(kUnicodeHFSPlusDecompVariant);
    });

    size_t in_len = sizeof(unichar) * [self length];
    size_t out_len;
    unichar *in = iTermMalloc(in_len);
    if (!in) {
        return self;
    }
    unichar *out;
    NSString *ret;

    [self getCharacters:in range:NSMakeRange(0, [self length])];
    out_len = in_len;
    if (!precompose) {
        out_len *= 2;
    }
    out = iTermMalloc(sizeof(unichar) * out_len);
    if (!out) {
        free(in);
        return self;
    }

    // TECConvertText is not thread-safe: it mutates internal converter state.
    // Multiple threads (preconversion queue, parser thread, mutation queue) call this concurrently.
    os_unfair_lock_lock(&gTECLock);
    OSStatus status = TECConvertText(precompose ? gHFSPlusComposed : gHFSPlusDecomposed,
                                     (TextPtr)in,
                                     in_len,
                                     &in_len,
                                     (TextPtr)out,
                                     out_len,
                                     &out_len);
    os_unfair_lock_unlock(&gTECLock);

    if (status != noErr) {
        ret = self;
    } else {
        int numCharsOut = out_len / sizeof(unichar);
        ret = [NSString stringWithCharacters:out length:numCharsOut];
    }

    free(in);
    free(out);

    return ret;
}

- (NSString *)precomposedStringWithHFSPlusMapping {
    return [self _convertBetweenUTF8AndHFSPlusAsPrecomposition:YES];
}

- (NSString *)decomposedStringWithHFSPlusMapping {
    return [self _convertBetweenUTF8AndHFSPlusAsPrecomposition:NO];
}

- (NSUInteger)indexOfSubstring:(NSString *)substring fromIndex:(NSUInteger)index {
    return [self rangeOfString:substring options:0 range:NSMakeRange(index, self.length - index)].location;
}

- (NSString *)octalCharacter {
    unichar value = 0;
    for (int i = 0; i < self.length; i++) {
        value *= 8;
        unichar c = [self characterAtIndex:i];
        if (c < '0' || c >= '8') {
            return @"";
        }
        value += c - '0';
    }
    return [NSString stringWithCharacters:&value length:1];
}

- (NSString *)hexCharacter {
    if (self.length == 0 || self.length == 3 || self.length > 4) {
        return @"";
    }

    unsigned int value;
    NSScanner *scanner = [NSScanner scannerWithString:self];
    if (![scanner scanHexInt:&value]) {
        return @"";
    }

    unichar c = value;
    return [NSString stringWithCharacters:&c length:1];
}

- (NSString *)controlCharacter {
    unichar c = [[self lowercaseString] characterAtIndex:0];
    if (c < 'a' || c > 'z') {
        return @"";
    }
    c -= 'a' - 1;
    return [NSString stringWithFormat:@"%c", c];
}

- (NSString *)metaCharacter {
    return [NSString stringWithFormat:@"%c%@", 27, self];
}

- (NSString *)stringByExpandingVimSpecialCharacters {
    enum {
        kSpecialCharacterThreeDigitOctal,  // \...    three-digit octal number (e.g., "\316")
        kSpecialCharacterTwoDigitOctal,    // \..     two-digit octal number (must be followed by non-digit)
        kSpecialCharacterOneDigitOctal,    // \.      one-digit octal number (must be followed by non-digit)
        kSpecialCharacterTwoDigitHex,      // \x..    byte specified with two hex numbers (e.g., "\x1f")
        kSpecialCharacterOneDigitHex,      // \x.     byte specified with one hex number (must be followed by non-hex char)
        kSpecialCharacterFourDigitUnicode, // \u....  character specified with up to 4 hex numbers
        kSpecialCharacterBackspace,        // \b      backspace <BS>
        kSpecialCharacterEscape,           // \e      escape <Esc>
        kSpecialCharacterFormFeed,         // \f      formfeed <FF>
        kSpecialCharacterNewline,          // \n      newline <NL>
        kSpecialCharacterReturn,           // \r      return <CR>
        kSpecialCharacterTab,              // \t      tab <Tab>
        kSpecialCharacterBackslash,        // \\      backslash
        kSpecialCharacterDoubleQuote,      // \"      double quote
        kSpecialCharacterControlKey,       // \<C-W>  Control key
        kSpecialCharacterMetaKey,          // \<M-W>  Meta key
    };

    NSDictionary *regexes =
    @{ @"^(([0-7]{3}))": @(kSpecialCharacterThreeDigitOctal),
       @"^(([0-7]{2}))(?:[^0-8]|$)": @(kSpecialCharacterTwoDigitOctal),
       @"^(([0-7]))(?:[^0-8]|$)": @(kSpecialCharacterOneDigitOctal),
       @"^(x([0-9a-fA-F]{2}))": @(kSpecialCharacterTwoDigitHex),
       @"^(x([0-9a-fA-F]))(?:[^0-9a-fA-F]|$)": @(kSpecialCharacterOneDigitHex),
       @"^(u([0-9a-fA-F]{4}))": @(kSpecialCharacterFourDigitUnicode),
       @"^(b)": @(kSpecialCharacterBackspace),
       @"^(e)": @(kSpecialCharacterEscape),
       @"^(f)": @(kSpecialCharacterFormFeed),
       @"^(n)": @(kSpecialCharacterNewline),
       @"^(r)": @(kSpecialCharacterReturn),
       @"^(t)": @(kSpecialCharacterTab),
       @"^(\\\\)": @(kSpecialCharacterBackslash),
       @"^(\")": @(kSpecialCharacterDoubleQuote),
       @"^(<C-([A-Za-z])>)": @(kSpecialCharacterControlKey),
       @"^(<M-([A-Za-z])>)": @(kSpecialCharacterMetaKey) };


    NSMutableString *result = [NSMutableString string];
    __block int haveAppendedUpToIndex = 0;
    NSUInteger index = [self indexOfSubstring:@"\\" fromIndex:0];
    while (index != NSNotFound && index < self.length) {
        [result appendString:[self substringWithRange:NSMakeRange(haveAppendedUpToIndex,
                                                                  index - haveAppendedUpToIndex)]];
        haveAppendedUpToIndex = index + 1;
        NSString *fragment = [self substringFromIndex:haveAppendedUpToIndex];
        BOOL foundMatch = NO;
        for (NSString *regex in regexes) {
            NSRange regexRange = [fragment rangeOfRegex:regex];
            if (regexRange.location != NSNotFound) {
                foundMatch = YES;
                NSArray *capture = [fragment captureComponentsMatchedByRegex:regex];
                index += [capture[1] length] + 1;
                // capture[0]: The whole match
                // capture[1]: Characters to consume
                // capture[2]: Optional. Characters of interest.
                switch ([regexes[regex] intValue]) {
                    case kSpecialCharacterThreeDigitOctal:
                    case kSpecialCharacterTwoDigitOctal:
                    case kSpecialCharacterOneDigitOctal:
                        [result appendString:[capture[2] octalCharacter]];
                        break;

                    case kSpecialCharacterFourDigitUnicode:
                    case kSpecialCharacterTwoDigitHex:
                    case kSpecialCharacterOneDigitHex:
                        [result appendString:[capture[2] hexCharacter]];
                        break;

                    case kSpecialCharacterBackspace:
                        [result appendFormat:@"%c", 0x7f];
                        break;

                    case kSpecialCharacterEscape:
                        [result appendFormat:@"%c", 27];
                        break;

                    case kSpecialCharacterFormFeed:
                        [result appendFormat:@"%c", 12];
                        break;

                    case kSpecialCharacterNewline:
                        [result appendString:@"\n"];
                        break;

                    case kSpecialCharacterReturn:
                        [result appendString:@"\r"];
                        break;

                    case kSpecialCharacterTab:
                        [result appendString:@"\t"];
                        break;

                    case kSpecialCharacterBackslash:
                        [result appendString:@"\\"];
                        break;

                    case kSpecialCharacterDoubleQuote:
                        [result appendString:@"\""];
                        break;

                    case kSpecialCharacterControlKey:
                        [result appendString:[capture[2] controlCharacter]];
                        break;

                    case kSpecialCharacterMetaKey:
                        [result appendString:[capture[2] metaCharacter]];
                        break;
                }
                haveAppendedUpToIndex = index;
                break;
            }  // If a regex matched
        }  // for loop over regexes
        if (!foundMatch) {
            ++index;
        }
        index = [self indexOfSubstring:@"\\" fromIndex:index];
    }  // while searching for backslashes

    index = self.length;
    [result appendString:[self substringWithRange:NSMakeRange(haveAppendedUpToIndex,
                                                              index - haveAppendedUpToIndex)]];

    return result;
}

- (CGFloat)heightWithAttributes:(NSDictionary *)attributes constrainedToWidth:(CGFloat)maxWidth {
    NSAttributedString *attributedString =
    [[NSAttributedString alloc] initWithString:self attributes:attributes];
    return [attributedString heightForWidth:maxWidth];
}

- (iTermTuple *)keyValuePair {
    return [self it_stringBySplittingOnFirstSubstring:@"="];
}

- (iTermTuple<NSString *, NSString *> *)it_stringBySplittingOnFirstSubstring:(NSString *)substring {
    NSRange range = [self rangeOfString:substring];
    if (range.location == NSNotFound) {
        return nil;
    } else {
        return [iTermTuple tupleWithObject:[self substringToIndex:range.location]
                                 andObject:[self substringFromIndex:range.location + 1]];
    }
}

- (NSRange)rangeOfCharacterFromSet:(NSCharacterSet *)searchSet fromIndex:(NSInteger)index {
    if (index >= self.length) {
        return NSMakeRange(NSNotFound, 0);
    }
    return [self rangeOfCharacterFromSet:searchSet options:0 range:NSMakeRange(index, self.length - index)];
}

// Add the entire matched range, not just its first index: a character outside the BMP occupies two
// UTF-16 units and -rangeOfCharacterFromSet: reports both. Recording only the first index left the
// low surrogate out of the set, so callers that slice the string by these indices split the pair and
// produced substrings containing a lone surrogate. It also skipped whatever character followed,
// since the search resumed in the middle of the pair. See issue 13063.
- (NSIndexSet *)indicesOfCharactersInSet:(NSCharacterSet *)characterSet {
    NSMutableIndexSet *result = [[NSMutableIndexSet alloc] init];
    NSInteger start = 0;
    NSRange range = [self rangeOfCharacterFromSet:characterSet fromIndex:start];
    while (range.location != NSNotFound) {
        [result addIndexesInRange:range];
        start = NSMaxRange(range);
        range = [self rangeOfCharacterFromSet:characterSet fromIndex:start];
    }
    return result;
}

- (NSString *)stringByPerformingSubstitutions:(NSDictionary *)substitutions {
    NSMutableString *temp = [self mutableCopy];
    for (NSString *original in substitutions) {
        NSString *replacement = substitutions[original];
        [temp replaceOccurrencesOfString:original
                              withString:replacement
                                 options:NSLiteralSearch
                                   range:NSMakeRange(0, temp.length)];
    }
    return temp;
}

- (BOOL)interpolatedStringContainsNonliteral {
    iTermSwiftyStringParser *parser = [[iTermSwiftyStringParser alloc] initWithString:self];
    __block BOOL result = NO;
    [parser enumerateSwiftySubstringsWithBlock:^(NSUInteger index,
                                                 NSString * _Nonnull substring,
                                                 BOOL isLiteral,
                                                 BOOL * _Nonnull stop) {
        if (!isLiteral) {
            result = YES;
            *stop = YES;
        }
    }];
    return result;
}

- (void)enumerateSwiftySubstrings:(void (^)(NSUInteger index, NSString *substring, BOOL isLiteral, BOOL *stop))block {
    iTermSwiftyStringParser *parser = [[iTermSwiftyStringParser alloc] initWithString:self];
    [parser enumerateSwiftySubstringsWithBlock:block];
}

- (NSString *)stringRepeatedTimes:(int)n {
    NSMutableString *result = [NSMutableString string];
    for (int i = 0; i < n; i++) {
        [result appendString:self];
    }
    return result;
}

- (NSUInteger)it_lineCount {
    NSUInteger stringLength = [self length];
    NSUInteger numberOfLines = 0;
    for (NSUInteger index = 0; index < stringLength; numberOfLines++) {
        index = NSMaxRange([self lineRangeForRange:NSMakeRange(index, 0)]);
    }
    return numberOfLines;
}

- (NSString *)ellipsizedDescriptionNoLongerThan:(int)maxLength {
    NSString *noNewlineSelf = [self stringByReplacingOccurrencesOfRegex:@"[\\r\\n]" withString:@"↩"];
    if (noNewlineSelf.length <= maxLength) {
        return [noNewlineSelf stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    }
    NSCharacterSet *whitespace = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSRange firstNonWhitespaceRange = [noNewlineSelf rangeOfCharacterFromSet:[whitespace invertedSet]];
    if (firstNonWhitespaceRange.location == NSNotFound) {
        return @"";
    }
    int length = noNewlineSelf.length - firstNonWhitespaceRange.location;
    NSString *prefix;
    BOOL truncated = NO;
    if (length < maxLength) {
        prefix = [noNewlineSelf substringFromIndex:firstNonWhitespaceRange.location];
    } else {
        prefix = [noNewlineSelf substringWithRange:NSMakeRange(firstNonWhitespaceRange.location, maxLength - 1)];
        truncated = YES;
    }
    prefix = [prefix stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSString *result = prefix;
    if (truncated) {
        result = [result stringByAppendingString:@"…"];
    }
    return result;
}

- (NSString *)stringWithFirstLetterCapitalized {
    if (self.length == 0) {
        return self;
    }
    if (self.length == 1) {
        return [self uppercaseString];
    }
    return [[[self substringToIndex:1] uppercaseString] stringByAppendingString:[self substringFromIndex:1]];
}

+ (NSString *)stringForModifiersWithMask:(NSUInteger)keyMods {
    NSMutableString *theKeyString = [NSMutableString string];
    if (keyMods & iTermLeaderModifierFlag) {
        [theKeyString appendString:[self stringForLeader]];
    }
    if (keyMods & NSEventModifierFlagControl) {
        [theKeyString appendString:@"^"];
    }
    if (keyMods & NSEventModifierFlagOption) {
        [theKeyString appendString:@"⌥"];
    }
    if (keyMods & NSEventModifierFlagShift) {
        [theKeyString appendString:@"⇧"];
    }
    if (keyMods & NSEventModifierFlagCommand) {
        [theKeyString appendString:@"⌘"];
    }
    if (keyMods & NSEventModifierFlagFunction) {
        [theKeyString appendString:@"fn"];
    }
    return theKeyString;
}

+ (NSString *)stringForLeader {
    iTermKeystroke *leader = [[iTermKeyMappings leader] copy];
    if (!leader) {
        return @"L⃢";
    }
    leader.modifierFlags &= ~iTermLeaderModifierFlag;
    return [[iTermKeystrokeFormatter stringForKeystroke:leader] stringByAppendingString:@" "];
}

+ (NSString *)uuid {
    return [[NSUUID UUID] UUIDString];
}

- (NSString *)stringByReplacingControlCharactersWithCaretLetter {
    return [self stringByReplacingOccurrencesOfRegex:@"[\x00-\x1f\x7f]" usingBlock:^NSString *(NSInteger captureCount, NSString *const __unsafe_unretained *capturedStrings, const NSRange *capturedRanges, volatile BOOL *const stop) {
        NSMutableString *replacement = [NSMutableString string];
        const NSInteger index = capturedRanges[0].location;
        for (NSInteger i = 0; i < capturedRanges[0].length; i++) {
            unichar c = [[self substringWithRange:NSMakeRange(index + i, 1)] characterAtIndex:0];
            if (c == 0x7f) {
                [replacement appendString:@"^?"];
            } else {
                [replacement appendFormat:@"^%c", c + '@'];
            }
        }
        return replacement;
    }];
}

+ (NSCharacterSet *)it_reportUnsafeControlCharacterSet {
    // Deliberately not +[NSCharacterSet controlCharacterSet], which is Cc plus Cf.
    // Cf (ZWJ, bidi marks, soft hyphen, tag characters) is harmless to a shell,
    // and stripping it would mangle emoji sequences and RTL text.
    static NSCharacterSet *set;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableCharacterSet *mutableSet = [NSMutableCharacterSet characterSetWithRange:NSMakeRange(0, 0x20)];
        [mutableSet addCharactersInRange:NSMakeRange(0x7F, 0x21)];
        set = [mutableSet copy];
    });
    return set;
}

// Replaces each character in unsafeSet with exactly one space, so a run of
// unsafe characters becomes the same number of spaces.
static NSString *iTermStringByReplacingCharactersInSetWithSpace(NSString *string,
                                                                NSCharacterSet *unsafeSet) {
    if ([string rangeOfCharacterFromSet:unsafeSet].location == NSNotFound) {
        return string;
    }
    return [[string componentsSeparatedByCharactersInSet:unsafeSet] componentsJoinedByString:@" "];
}

- (NSString *)stringByReplacingControlCharactersWithSpace {
    return iTermStringByReplacingCharactersInSetWithSpace(self, [NSString it_reportUnsafeControlCharacterSet]);
}

+ (NSCharacterSet *)it_reportUnsafeShellMetacharacterSet {
    // A report is written to the PTY input stream, i.e. to whatever is reading
    // the terminal, which is usually a shell. Replacing control characters keeps
    // a report from ending the line, but not from being split into several
    // commands: a report that lands on the command line with a ; in it runs the
    // rest as its own command when the user presses return.
    static NSCharacterSet *set;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        set = [NSCharacterSet characterSetWithCharactersInString:@";|&$`\\\"'(){}[]<>*?~!#"];
    });
    return set;
}

+ (NSCharacterSet *)it_reportUnsafeCharacterSet {
    static NSCharacterSet *set;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableCharacterSet *mutableSet = [[NSString it_reportUnsafeControlCharacterSet] mutableCopy];
        [mutableSet formUnionWithCharacterSet:[NSString it_reportUnsafeShellMetacharacterSet]];
        set = [mutableSet copy];
    });
    return set;
}

- (NSString *)stringByReplacingReportUnsafeCharactersWithSpace {
    return iTermStringByReplacingCharactersInSetWithSpace(self, [NSString it_reportUnsafeCharacterSet]);
}

- (NSSet *)doubleDollarVariables {
    NSMutableSet *set = [NSMutableSet set];
    NSRange rangeToSearch = NSMakeRange(0, self.length);
    NSInteger start = -1;
    NSRange range;
    while (rangeToSearch.length > 0) {
        range = [self rangeOfString:@"$$" options:NSLiteralSearch range:rangeToSearch];
        if (start < 0) {
            start = range.location;
        } else if (range.location == NSNotFound) {
            break;
        } else {
            NSRange capture = NSMakeRange(start, NSMaxRange(range) - start);
            NSString *string = [self substringWithRange:capture];
            if (string.length >= 4) {  // length of 4 implies $$$$, which should be interpreted as $$
                [set addObject:string];
            }
            start = -1;
        }
        rangeToSearch = NSMakeRange(NSMaxRange(range), MAX(0, (NSInteger)self.length - (NSInteger)NSMaxRange(range)));
    }

    return set;
}

- (BOOL)stringMatchesGlobPattern:(NSString *)glob caseSensitive:(BOOL)caseSensitive {
    NSArray *parts = [glob componentsSeparatedByString:@"*"];
    const BOOL anchorToStart = ![glob hasPrefix:@"*"];

    NSUInteger start = 0;
    for (NSString *part in parts) {
        if (part.length == 0) {
            // This happens with an empty glob or with two stars in a row.
            continue;
        }
        assert(start <= self.length);
        NSRange searchRange = NSMakeRange(start, self.length - start);
        NSRange matchingRange = [self rangeOfString:part
                                            options:caseSensitive ? 0 : NSCaseInsensitiveSearch
                                              range:searchRange];
        if (matchingRange.location == NSNotFound) {
            return NO;
        }
        if (anchorToStart && start == 0 && matchingRange.location != 0) {
            return NO;
        }
        start = NSMaxRange(matchingRange);
    }

    const BOOL anchorToEnd = ![glob hasSuffix:@"*"];
    if (anchorToEnd) {
        return start == self.length;
    } else {
        return YES;
    }
}

- (void)enumerateComposedCharacters:(void (^)(NSRange, unichar, NSString *, BOOL *))block {
    const CFIndex len = self.length;
    if (len == 0) {
        return;
    }
    const bool aggressive = [iTermAdvancedSettingsModel aggressiveBaseCharacterDetection];

    // Get direct access to UTF-16 buffer for fast scanning.
    const UniChar *chars = CFStringGetCharactersPtr((CFStringRef)self);
    UniChar *heapBuf = NULL;
    if (!chars) {
        heapBuf = iTermUninitializedCalloc(len, sizeof(UniChar));
        CFStringGetCharacters((CFStringRef)self, CFRangeMake(0, len), heapBuf);
        chars = heapBuf;
    }

    CFIndex index = 0;
    NSInteger minimumLocation = 0;
    NSRange range;
    do {
        CFRange tempRange = CFStringGetRangeOfComposedCharactersAtIndex((CFStringRef)self, index);
        if (tempRange.location < minimumLocation) {
            NSInteger diff = minimumLocation - tempRange.location;
            tempRange.location += diff;
            if (diff > tempRange.length) {
                tempRange.length = 0;
            } else {
                tempRange.length -= diff;
            }
        }
        range = NSMakeRange(tempRange.location, tempRange.length);
        if (range.length > 0) {
            // Search for "exception" characters that should start their own cell.
            // See issues 7788 and 6048.
            CFIndex exceptionIdx = iTermFindFirstCodePointWithOwnCell(chars,
                                                                      range.location + 1,
                                                                      range.length - 1,
                                                                      aggressive);
            if (exceptionIdx != kCFNotFound) {
                const BOOL precededByZWJ = (exceptionIdx > 0 &&
                                            chars[exceptionIdx - 1] == 0x200d);
                if (!precededByZWJ) {
                    range.length = exceptionIdx - range.location;
                    minimumLocation = NSMaxRange(range);
                }
            }
            unichar simple = range.length == 1 ? chars[range.location] : 0;
            NSString *complexString = range.length == 1 ? nil : [self substringWithRange:range];
            BOOL stop = NO;
            block(range, simple, complexString, &stop);
            if (stop) {
                free(heapBuf);
                return;
            }
        }
        index = NSMaxRange(range);
    } while (NSMaxRange(range) < (NSUInteger)len);
    free(heapBuf);
}

- (NSRange)rangeOfFirstComposedCharacter {
    __block NSRange result = NSMakeRange(0, 0);
    [self enumerateComposedCharacters:^(NSRange range, unichar simple, NSString *complexString, BOOL *stop) {
        result = range;
        *stop = YES;
    }];
    return result;
}

- (NSString *)firstComposedCharacter:(NSString **)rest {
    __block NSString *first = nil;
    __block NSString *tail = self;
    [self enumerateComposedCharacters:^(NSRange range, unichar simple, NSString *complexString, BOOL *stop) {
        first = [self substringWithRange:range];
        tail = [self substringFromIndex:NSMaxRange(range)];
        *stop = YES;
    }];
    if (rest) {
        *rest = tail;
    }
    return first;
}

- (NSString *)it_lastComposedCharacter {
    __block NSString *substring = nil;
    [self enumerateComposedCharacters:^(NSRange range, unichar simple, NSString *complexString, BOOL *stop) {
        substring = [self substringWithRange:range];
    }];
    return substring;
}

- (NSInteger)numberOfComposedCharacters {
    __block NSInteger count = 0;
    [self enumerateComposedCharacters:^(NSRange range, unichar simple, NSString *complexString, BOOL *stop) {
        count += 1;
    }];
    return count;
}

- (NSString *)byTruncatingComposedCharactersInCenter:(NSInteger)numberToOmit {
    const NSInteger length = self.numberOfComposedCharacters;
    if (length < numberToOmit + 2) {
        return nil;
    }
    NSMutableArray<NSString *> *characters = [NSMutableArray array];
    [self enumerateComposedCharacters:^(NSRange range, unichar simple, NSString *complexString, BOOL *stop) {
        [characters addObject:[self substringWithRange:range]];
    }];
    const NSInteger prefixLength = (length - numberToOmit) / 2;
    NSString *prefix = [[characters subarrayWithRange:NSMakeRange(0, prefixLength)] componentsJoinedByString:@""];
    const NSInteger suffixLength = length - numberToOmit - prefixLength;
    NSString *suffix = [[characters subarrayWithRange:NSMakeRange(characters.count - suffixLength, suffixLength)] componentsJoinedByString:@""];
    return [NSString stringWithFormat:@"%@…%@", prefix, suffix];
}

- (void)reverseEnumerateSubstringsEqualTo:(NSString *)query
                                    block:(void (^ NS_NOESCAPE)(NSRange range))block {
    NSRange range = [self rangeOfString:query options:NSBackwardsSearch];
    while (range.location != NSNotFound) {
        block(range);
        range = [self rangeOfString:query options:NSBackwardsSearch range:NSMakeRange(0, range.location)];
    }
}

- (NSUInteger)iterm_unsignedIntegerValue {
    NSScanner *scanner = [NSScanner scannerWithString:self];
    unsigned long long ull;
    if (![scanner scanUnsignedLongLong:&ull]) {
        ull = 0;
    }
    return ull;
}

- (NSDictionary *)attributesUsingFont:(NSFont *)font fittingSize:(NSSize)maxSize attributes:(NSDictionary *)baseAttributes {
    // Perform a binary search for the point size that best fits |maxSize|.
    CGFloat min = 4;
    CGFloat max = 100;
    int points = (min + max) / 2;
    int prevPoints = -1;
    NSMutableDictionary *attributes = [baseAttributes ?: @{} mutableCopy];
    while (points != prevPoints) {
        attributes[NSFontAttributeName] = [NSFont fontWithName:font.fontName size:points];
        NSRect boundingRect = [self boundingRectWithSize:NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX)
                                                 options:NSStringDrawingUsesLineFragmentOrigin
                                              attributes:attributes];
        if (boundingRect.size.width > maxSize.width ||
            boundingRect.size.height > maxSize.height) {
            max = points;
        } else if (boundingRect.size.width < maxSize.width &&
                   boundingRect.size.height < maxSize.height) {
            min = points;
        }
        prevPoints = points;
        points = (min + max) / 2;
    }

    attributes[NSFontAttributeName] = [NSFont fontWithName:font.fontName size:points];
    return attributes;
}

- (NSString *)stringByCompactingFloatingPointString {
    if ([self rangeOfString:@"."].location == NSNotFound) {
        // Bogus input. Don't even try.
        return self;
    }
    NSString *compact = [self stringByTrimmingTrailingCharactersFromCharacterSet:[NSCharacterSet characterSetWithCharactersInString:@"0"]];
    if ([compact hasSuffix:@"."]) {
        compact = [compact stringByAppendingString:@"0"];
    }
    return compact;
}

// http://www.cse.yorku.ca/~oz/hash.html
- (NSUInteger)hashWithDJB2 {
    NSUInteger hash = 5381;

    for (NSUInteger i = 0; i < self.length; i++) {
        unichar c = [self characterAtIndex:i];
        hash = (hash * 33) ^ c;
    }

    return hash;
}

- (NSData *)hashWithSHA256 {
    return [[self dataUsingEncoding:NSUTF8StringEncoding] it_sha256];
}

- (UTF32Char)it_firstCharacter {
    if (self.length == 0) {
        return 0;
    } else {
        unichar firstUTF16 = [self characterAtIndex:0];
        if (self.length == 1 || !IsHighSurrogate(firstUTF16)) {
            return firstUTF16;
        }
        unichar secondUTF16 = [self characterAtIndex:1];
        if (!IsLowSurrogate(secondUTF16)) {
            return 0;
        }
        return DecodeSurrogatePair(firstUTF16, secondUTF16);
    }
}

- (BOOL)startsWithQuotationMark {
    return [self hasPrefix:[[NSLocale currentLocale] objectForKey:NSLocaleQuotationBeginDelimiterKey]];
}

- (BOOL)endsWithQuotationMark {
    return [self hasSuffix:[[NSLocale currentLocale] objectForKey:NSLocaleQuotationEndDelimiterKey]];
}

- (BOOL)isInQuotationMarks {
    return [self startsWithQuotationMark] && [self endsWithQuotationMark];
}

- (NSString *)stringByInsertingTerminalPunctuation:(NSString *)punctuation {
    if ([[NSLocale currentLocale] commasAndPeriodsGoInsideQuotationMarks] && [self endsWithQuotationMark]) {
        NSString *endQuote = [[NSLocale currentLocale] objectForKey:NSLocaleQuotationEndDelimiterKey];
        NSInteger quotationLength = [endQuote length];
        NSString *stringWithoutEndQuote = [self substringToIndex:self.length - quotationLength];
        return [[stringWithoutEndQuote stringByAppendingString:punctuation] stringByAppendingString:endQuote];
    } else {
        return [self stringByAppendingString:punctuation];
    }
}

- (NSString *)stringByEscapingForTmuxSingleQuotes {
    // In single quotes tmux treats every character but ' literally, including backslash. To include
    // a ', end the quoted part, add a double-quoted ', and start a new one.
    NSString *singleLine = [[self componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]] componentsJoinedByString:@" "];
    return [singleLine stringByReplacingLiteralOccurrencesOfString:@"'" withString:@"'\"'\"'"];
}

- (NSString *)stringByEscapingTmuxFormats {
    // tmux 3.2 and later copy #s followed by [ unchanged because they belong to a style, so doubling
    // them would change the string. They can be left alone because they do not begin a command. The
    // possessive ++ keeps the match from ending partway through such a run.
    return [self stringByReplacingOccurrencesOfString:@"#++(?!\\[)"
                                           withString:@"$0$0"
                                              options:NSRegularExpressionSearch
                                                range:NSMakeRange(0, self.length)];
}

- (NSString *)stringByEscapingForInterpolatedString {
    return [self stringByReplacingLiteralOccurrencesOfString:@"\\" withString:@"\\\\"];
}

- (NSString *)stringByBreakingUpInterpolatedExpressions {
    return [self stringByReplacingLiteralOccurrencesOfString:@"\\(" withString:@"\\\u200B("];
}

- (NSString *)interpolatedStringByPerformingSubstitutions:(nullable NSDictionary<NSString *, NSString *> *)substitutions {
    if (substitutions.count == 0) {
        return self;
    }
    // An unpaired backslash just before a variable, as in DOMAIN\$$USER$$, would combine with the
    // beginning of its value, so pair it.
    NSString *names = [[substitutions.allKeys mapWithBlock:^id(NSString *name) {
        return [NSRegularExpression escapedPatternForString:name];
    }] componentsJoinedByString:@"|"];
    NSString *pattern = [NSString stringWithFormat:@"(?<!\\\\)(?:\\\\\\\\)*+\\\\(?=%@)", names];
    NSString *safeFormat = [self stringByReplacingOccurrencesOfString:pattern
                                                           withString:@"$0\\\\"
                                                              options:NSRegularExpressionSearch
                                                                range:NSMakeRange(0, self.length)];
    // Escape quotes as well as backslashes because the variable might be in a string literal in an
    // expression.
    return [safeFormat stringByPerformingSubstitutions:[substitutions mapValuesWithBlock:^id(NSString *key, NSString *value) {
        return [value stringByEscapingQuotes];
    }]];
}

- (NSString *)stringByEscapingForTmux {
    NSMutableString *result = [NSMutableString string];
    for (NSUInteger i = 0; i < self.length; i++) {
        unichar c = [self characterAtIndex:i];
        if (c < 32) {
            [result appendFormat:@"\\%03o", c];
            continue;
        }
        if (c == '\\' || c == '"') {
            [result appendString:@"\\"];
        }
        [result appendCharacter:c];
    }
    return result;
}

- (NSString *)stringByEscapingForJSON {
    // Escape backslash and " with unicode literals.
    NSString *escaped =
    [[self stringByReplacingOccurrencesOfString:@"\\" withString:@"\\u005c"]
     stringByReplacingOccurrencesOfString:@"\"" withString:@"\\u0022"];
    return [NSString stringWithFormat:@"\"%@\"", escaped];
}

- (NSString *)stringByEscapingForXML {
    return [[[[[self stringByReplacingOccurrencesOfString:@"&" withString:@"&amp;"]
               stringByReplacingOccurrencesOfString:@"\"" withString:@"&quot;"]
              stringByReplacingOccurrencesOfString:@"'" withString:@"&#39;"]
             stringByReplacingOccurrencesOfString:@">" withString:@"&gt;"]
            stringByReplacingOccurrencesOfString:@"<" withString:@"&lt;"];
}

- (NSArray<NSNumber *> *)codePoints {
    NSMutableArray<NSNumber *> *result = [NSMutableArray array];
    for (NSUInteger i = 0; i < self.length; i++) {
        unichar c = [self characterAtIndex:i];
        if (IsHighSurrogate(c) && i + 1 < self.length) {
            i++;
            unichar c2 = [self characterAtIndex:i];
            [result addObject:@(DecodeSurrogatePair(c, c2))];
        } else if (!IsHighSurrogate(c) && !IsLowSurrogate(c)) {
            [result addObject:@(c)];
        }
    }
    return result;
}

- (NSString *)surname {
    return [[self componentsSeparatedByString:@" "] lastObject];
}

- (BOOL)isNumeric {
    if (self.length == 0) {
        return NO;
    }
    NSCharacterSet *nonNumericCharacterSet = [[NSCharacterSet decimalDigitCharacterSet] invertedSet];
    NSRange range = [self rangeOfCharacterFromSet:nonNumericCharacterSet];
    return range.location == NSNotFound;
}

- (BOOL)isNonnegativeFractionalNumber {
    NSArray<NSString *> *parts = [self componentsSeparatedByString:@"."];
    if (parts.count == 0 || parts.count > 2) {
        return NO;
    }
    if (parts.count == 1) {
        // "123"
        return [parts.firstObject isNumeric];
    }
    if (parts.count == 2) {
        if (parts[0].length == 0) {
            // ".1"
            return [parts[1] isNumeric];
        }
        // "1.2"
        return [parts[0] isNumeric] && [parts[1] isNumeric];
    }
    return NO;
}

- (BOOL)startsWithDigit {
    if (![self length]) {
        return NO;
    }

    NSCharacterSet *digitsSet = [NSCharacterSet decimalDigitCharacterSet];
    return [digitsSet characterIsMember:[self characterAtIndex:0]];
}

- (NSRange)makeRangeSafe:(NSRange)range {
    if (range.location == NSNotFound || range.length == 0) {
        return range;
    }
    unichar lastCharacter = [self characterAtIndex:NSMaxRange(range) - 1];
    if (CFStringIsSurrogateHighCharacter(lastCharacter)) {
        if (NSMaxRange(range) == self.length) {
            range.length -= 1;
        } else {
            range.length += 1;
        }
    }
    return range;
}

- (NSString *)stringByMakingControlCharactersToPrintable {
    if (self.length == 0) {
        return self;
    }
    NSMutableString *temp = [self mutableCopy];
    for (NSInteger i = temp.length - 1; i >= 0; i--) {
        unichar c = [temp characterAtIndex:i];
        NSString *replacement = nil;
        if (c >= 1 && c <= 26) {
            replacement = [NSString stringWithFormat:@"^%c", c - 1 + 'A'];
        } else if (c == 0) {
            replacement = @"^@";
        } else if (c == 27) {
            replacement = @"^[";
        } else if (c == 28) {
            replacement = @"^\\";
        } else if (c == 29) {
            replacement = @"^]";
        } else if (c == 30) {
            replacement = @"^^";
        } else if (c == 31) {
            replacement = @"^_";
        } else if (c == 127) {
            replacement = @"^?";
        }
        if (replacement) {
            [temp replaceCharactersInRange:NSMakeRange(i, 1) withString:replacement];
        }
    }
    return temp;
}

- (NSRect)it_boundingRectWithSize:(NSSize)bounds attributes:(NSDictionary *)attributes truncated:(BOOL *)truncated {
    CGSize size = { 0, 0 };
    *truncated = NO;
    for (NSString *part in [self componentsSeparatedByString:@"\n"]) {
        NSAttributedString *string = [[NSAttributedString alloc] initWithString:part
                                                                     attributes:attributes];

        CTFramesetterRef framesetter = CTFramesetterCreateWithAttributedString((__bridge CFMutableAttributedStringRef)string);
        CFRange fitRange;

        CFRange textRange = CFRangeMake(0, part.length);
        CGSize frameSize = CTFramesetterSuggestFrameSizeWithConstraints(framesetter,
                                                                        textRange,
                                                                        NULL,
                                                                        bounds,
                                                                        &fitRange);
        if (fitRange.length != part.length) {
            *truncated = YES;
        }
        CFRelease(framesetter);
        size.width = MAX(size.width, frameSize.width);
        size.height += frameSize.height;
    }

    return NSMakeRect(0, 0, ceil(size.width), ceil(size.height));
}

- (void)it_drawInRect:(CGRect)rect attributes:(NSDictionary *)attributes {
    [self it_drawInRect:rect attributes:attributes alpha:1];
}

- (void)it_drawInRect:(CGRect)rect attributes:(NSDictionary *)attributes alpha:(CGFloat)alpha {
    CGContextRef ctx = [[NSGraphicsContext currentContext] CGContext];
    CGContextSaveGState(ctx);
    CGContextSetAlpha(ctx, alpha);

    for (NSString *part in [self componentsSeparatedByString:@"\n"]) {
        NSAttributedString *string = [[NSAttributedString alloc] initWithString:part
                                                                     attributes:attributes];

        CTFramesetterRef framesetter = CTFramesetterCreateWithAttributedString((__bridge CFMutableAttributedStringRef)string);

        CGMutablePathRef path = CGPathCreateMutable();
        CGPathAddRect(path, NULL, rect);

        CTFrameRef textFrame = CTFramesetterCreateFrame(framesetter, CFRangeMake(0,0), path, NULL);

        CTFrameDraw(textFrame, ctx);

        CFRelease(textFrame);

        CFRange fitRange;

        // Get the height of the line and translate the context down by it
        CFRange textRange = CFRangeMake(0, part.length);
        CGSize frameSize = CTFramesetterSuggestFrameSizeWithConstraints(framesetter,
                                                                        textRange,
                                                                        NULL,
                                                                        rect.size,
                                                                        &fitRange);
        CGContextTranslateCTM(ctx, 0, -frameSize.height);


        CGPathRelease(path);
        CFRelease(framesetter);

    }

    CGContextRestoreGState(ctx);
}

- (BOOL)startsWithEmoji {
    static dispatch_once_t onceToken;
    static NSMutableCharacterSet *emojiSet;
    dispatch_once(&onceToken, ^{
        emojiSet = [[NSMutableCharacterSet alloc] init];
        void (^addRange)(NSUInteger, NSUInteger) = ^(NSUInteger first, NSUInteger last){
            [emojiSet addCharactersInRange:NSMakeRange(first, last - first + 1)];
        };
        addRange(0x1F600, 0x1F64F);  // Emoticons
        addRange(0x1F300, 0x1F5FF);  // Misc Symbols and Pictographs
        addRange(0x1F680, 0x1F6FF);  // Transport and Map
        addRange(0x2600, 0x26FF);    // Misc symbols
        addRange(0x2700, 0x27BF);    // Dingbats
        addRange(0xFE00, 0xFE0F);    // Variation Selectors
        addRange(0x1F900, 0x1F9FF);  // Supplemental Symbols and Pictographs
    });
    return [emojiSet longCharacterIsMember:[self it_firstCharacter]];
}

- (NSString *)jsonEncodedString {
    NSMutableString *s = [NSMutableString stringWithString:self];
    [s replaceOccurrencesOfString:@"\\" withString:@"\\\\" options:NSCaseInsensitiveSearch range:NSMakeRange(0, [s length])];
    [s replaceOccurrencesOfString:@"\"" withString:@"\\\"" options:NSCaseInsensitiveSearch range:NSMakeRange(0, [s length])];
    [s replaceOccurrencesOfString:@"/" withString:@"\\/" options:NSCaseInsensitiveSearch range:NSMakeRange(0, [s length])];
    [s replaceOccurrencesOfString:@"\n" withString:@"\\n" options:NSCaseInsensitiveSearch range:NSMakeRange(0, [s length])];
    [s replaceOccurrencesOfString:@"\b" withString:@"\\b" options:NSCaseInsensitiveSearch range:NSMakeRange(0, [s length])];
    [s replaceOccurrencesOfString:@"\f" withString:@"\\f" options:NSCaseInsensitiveSearch range:NSMakeRange(0, [s length])];
    [s replaceOccurrencesOfString:@"\r" withString:@"\\r" options:NSCaseInsensitiveSearch range:NSMakeRange(0, [s length])];
    [s replaceOccurrencesOfString:@"\t" withString:@"\\t" options:NSCaseInsensitiveSearch range:NSMakeRange(0, [s length])];

    static dispatch_once_t onceToken;
    static NSMutableArray *froms;
    static NSMutableArray *tos;
    static const int numberOfControlCharacters = 0x20;
    dispatch_once(&onceToken, ^{
        froms = [[NSMutableArray alloc] init];
        tos = [[NSMutableArray alloc] init];
        for (int i = 0; i < numberOfControlCharacters; i++) {
            unichar c = i;
            NSString *from = [NSString stringWithCharacters:&c length:1];
            NSString *to = [NSString stringWithFormat:@"\\u%04x", i];
            [froms addObject:from];
            [tos addObject:to];
        }
    });
    for (int i = 0; i < numberOfControlCharacters ; i++) {
        [s replaceOccurrencesOfString:froms[i]
                           withString:tos[i]
                              options:0
                                range:NSMakeRange(0, [s length])];
    }
    return [NSString stringWithFormat:@"\"%@\"", s];
}

+ (NSString *)it_formatBytes:(double)bytes {
    return [self it_formatBytes:bytes nonEnglishLanguage:iTermLocalizedUnitFormatter.nonEnglishUILanguage];
}

+ (NSString *)it_formatBytes:(double)bytes nonEnglishLanguage:(NSString *)language {
    const double k = 1000.0;
    const double mb = k * k;
    const double gb = mb * k;
    const double tb = gb * k;
    const double pb = tb * k;
    struct {
        double limit;
        double divisor;
        NSString *format;
        int exponent;
        int fractionDigits;
    } units[] = {
        { 1,        1, @"%.0f bytes", 0, 0 }, // 0 bytes
        { k,        1, @"%.0f bytes", 0, 0 }, // 999 bytes
        { 10 * k,   k, @"%.1f kB",    1, 1 },  // 9.9 KB
        { mb,       k, @"%.0f kB",    1, 0 },  // 999 KB
        { 10 * mb, mb, @"%.1f MB",    2, 1 },  // 9.9 MB
        { gb,      mb, @"%.0f MB",    2, 0 },  // 999 MB
        { 10 * gb, gb, @"%.1f GB",    3, 1 },  // 9.9 GB
        { tb,      gb, @"%.0f GB",    3, 0 },  // 999 GB
        { 10 * tb, tb, @"%.1f TB",    4, 1 },  // 9.9 TB
        { pb,      tb, @"%.0f TB",    4, 0 },  // 999 TB
        { 10 * pb, pb, @"%.1f PB",    5, 1 },  // 9.9 PB
        { k * pb,  pb, @"%.0f PB",    5, 0 },  // 999 PB
    };

    for (int i = 0; i < sizeof(units) / sizeof(*units); i++) {
        if (bytes < units[i].limit) {
            const double value = bytes / units[i].divisor;
            if (language) {
                // Round like the English format does so both show the same number.
                return [iTermLocalizedUnitFormatter stringForValue:value
                                                              unit:[iTermLocalizedUnitFormatter informationStorageUnitForExponent:units[i].exponent]
                                             minimumFractionDigits:units[i].fractionDigits
                                             maximumFractionDigits:units[i].fractionDigits
                                                          language:language];
            }
            return [NSString stringWithFormat:units[i].format, value];
        }
    }
    return @"∞";
}

+ (NSString *)it_formatBytesCompact:(double)bytes {
    const double k = 1000.0;
    const double mb = k * k;
    const double gb = mb * k;
    const double tb = gb * k;
    const double pb = tb * k;
    struct {
        double limit;
        double divisor;
        NSString *format;
    } units[] = {
        { 10 * k,   k, @"%1.1f kB" },  // 9.9 KB
        { 100 * k,  k, @" %2.0f kB" }, //  99 KB
        { mb,       k, @"%3.0f kB" },  // 999 KB

        { 10 * mb,  mb, @"%1.1f MB" },  // 9.9 MB
        { 100 * mb, mb, @" %2.0f MB" }, //  99 MB
        { gb,       mb, @"%3.0f MB" },  // 999 MB

        { 10 * gb,  gb, @"%1.1f GB" },  // 9.9 GB
        { 100 * gb, gb, @" %2.0f GB" }, //  99 GB
        { tb,       gb, @"%3.0f GB" },  // 999 GB

        { 10 * tb,  tb, @"%1.1f TB" },  // 9.9 TB
        { 100 * tb, tb, @" %2.0f TB" }, //  99 TB
        { pb,       tb, @"%3.0f TB" },  // 999 GB
    };

    for (int i = 0; i < sizeof(units) / sizeof(*units); i++) {
        if (bytes < units[i].limit) {
            return [NSString stringWithFormat:units[i].format, bytes / units[i].divisor];
        }
    }
    return @"     ∞";
}

+ (NSString *)sparkWithHeight:(double)fraction {
    if (fraction <= 0) {
        return @" ";
    }
    if (fraction != fraction) {
        return @" ";
    }
    if (fraction > 1) {
        fraction = 1;
    }
    NSArray *characters = @[ @"▁", @"▂", @"▃", @"▄", @"▅", @"▆", @"▇", @"█" ];
    int index = round(fraction * (characters.count - 1));
    return characters[index];
}

- (id)it_jsonSafeValue {
    return self;
}

- (NSInteger)it_numberOfLines {
    if (self.length == 0) {
        return 0;
    }
    NSMutableData *data = [NSMutableData dataWithLength:self.length * sizeof(unichar)];
    unichar *bytes = data.mutableBytes;
    [self getCharacters:bytes];
    const NSInteger length = self.length;
    NSInteger numberOfLines = 1;
    for (NSInteger i = 0; i < length; i++) {
        if (bytes[i] == '\r' || bytes[i] == '\n') {
            numberOfLines++;
        }
    }
    return numberOfLines;
}

- (BOOL)it_hasPrefix:(NSString *)prefix {
    return prefix.length == 0 || [self hasPrefix:prefix];
}

- (NSString *)it_twoPartVersionNumber {
    NSArray<NSString *> *parts = [self componentsSeparatedByString:@"."];
    if (![parts allWithBlock:^BOOL(NSString *anObject) {
        return anObject.isNumeric;
    }]) {
        return nil;
    }
    if (parts.count < 2) {
        return nil;
    }
    return [[parts subarrayToIndex:2] componentsJoinedByString:@"."];
}

// Adapted from Chromium's Sandbox::QuotePlainString
- (NSString *)stringByEscapingForSandboxLiteral {
    NSMutableString *result = [NSMutableString string];
    for (NSUInteger i = 0; i < self.length; i++) {
        unichar c = [self characterAtIndex:i];
        if (c < 128) {
            switch (c) {
                case '\b':
                    [result appendString:@"\\b"];
                    break;
                case '\f':
                    [result appendString:@"\\f"];
                    break;
                case '\n':
                    [result appendString:@"\\n"];
                    break;
                case '\r':
                    [result appendString:@"\\r"];
                    break;
                case '\t':
                    [result appendString:@"\\t"];
                    break;
                case '\\':
                    [result appendString:@"\\\\"];
                    break;
                case '"':
                    [result appendString:@"\\\""];
                    break;
                default:
                    [result appendCharacter:c];
                    break;
            }
        } else {
            [result appendFormat:@"\\u%04X", (unsigned int)c];
        }
    }
    return result;
}

- (NSString *)stringByEscapingForRegex {
    NSCharacterSet *specialCharacters = [NSCharacterSet characterSetWithCharactersInString:@"*?+[(){}^$|\\-&"];
    NSMutableString *escapedString = [NSMutableString stringWithCapacity:[self length]];

    for (NSUInteger i = 0; i < [self length]; i++) {
        unichar character = [self characterAtIndex:i];
        if ([specialCharacters characterIsMember:character]) {
            [escapedString appendString:@"\\"];
        }
        [escapedString appendFormat:@"%C", character];
    }

    return escapedString;
}

- (NSString *)stringByKeepingLastCharacters:(NSInteger)count {
    if (count >= self.length) {
        return self;
    }
    if (count <= 0) {
        return @"";
    }
    return [self substringFromIndex:self.length - count];
}

- (NSString *)stringByAppendingVariablePathComponent:(NSString *)component {
    if (self.length == 0) {
        return component;
    } else {
        return [self stringByAppendingFormat:@".%@", component];
    }
}

- (NSString *)stringByTrimmingOrphanedSurrogates {
    if (self.length == 0) {
        return self;
    }
    NSInteger i;
    for (i = 0; i < self.length; i++) {
        const unichar firstUTF16 = [self characterAtIndex:i];
        if (!IsHighSurrogate(firstUTF16)) {
            break;
        }
    }
    if (i == self.length) {
        return @"";
    }
    const NSInteger startIndex = i;
    for (i = self.length - 1; i > startIndex; i--) {
        const unichar utf16 = [self characterAtIndex:i];
        if (!IsLowSurrogate(utf16)) {
            break;
        }
    }
    const NSInteger endIndex = i;
    assert(endIndex >= startIndex);
    return [self substringWithRange:NSMakeRange(startIndex, endIndex - startIndex + 1)];
}

- (NSString *)stringByAppendingPathComponents:(NSArray<NSString *> *)pathComponents {
    NSString *result = self;
    for (NSString *component in pathComponents) {
        result = [result stringByAppendingPathComponent:component];
    }
    return result;
}

- (NSString *)it_normalized {
    static NSLocale *usEnglish;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        usEnglish = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US"];
    });
    return [[self lowercaseString] stringByFoldingWithOptions:NSDiacriticInsensitiveSearch
                                                       locale:usEnglish];
}

- (NSArray<NSString *> *)it_normalizedTokens {
    NSMutableArray<NSString *> *tokens = [NSMutableArray array];
    [self enumerateSubstringsInRange:NSMakeRange(0, self.length)
                             options:NSStringEnumerationByWords
                          usingBlock:^(NSString * _Nullable substring, NSRange substringRange, NSRange enclosingRange, BOOL * _Nonnull stop) {
        [tokens addObject:[substring it_normalized]];
    }];
    return tokens;
}

- (iTermTuple<NSArray<NSString *> *, NSString *> *)queryBySplittingLiteralPhrases {
    NSError *error = nil;
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:@"\"([^\"]*)\""
                                                                           options:0
                                                                             error:&error];

    NSArray<NSTextCheckingResult *> *matches = [regex matchesInString:self
                                                              options:0
                                                                range:NSMakeRange(0, self.length)];
    NSMutableArray<NSString *> *literals = [NSMutableArray array];
    for (NSTextCheckingResult *match in matches) {
        if (match.numberOfRanges < 2) {
            continue;
        }
        NSRange literalRange = [match rangeAtIndex:1];
        NSString *literal = [self substringWithRange:literalRange];
        [literals addObject:literal];
    }
    NSString *stripped = [regex stringByReplacingMatchesInString:self
                                                         options:0
                                                           range:NSMakeRange(0, self.length)
                                                    withTemplate:@""];
    NSArray<NSString *> *parts =
    [stripped componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSMutableArray<NSString *> *tokens = [NSMutableArray array];
    for (NSString *token in parts) {
        if (token.length > 0) {
            [tokens addObject:token];
        }
    }
    NSString *remaining = [tokens componentsJoinedByString:@" "];
    return [iTermTuple tupleWithObject:literals
                             andObject:remaining];
}

- (double)it_localizedDoubleValue {
    if ([[self stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] isEqualToString:@"∞"]) {
        return INFINITY;
    }
    if ([[self stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] isEqualToString:@"-∞"]) {
        return -INFINITY;
    }
    NSScanner *scanner = [NSScanner localizedScannerWithString:self];
    double d;
    if (![scanner scanDouble:&d]) {
        return 0;
    }
    return d;
}

- (NSString *)it_escapedForEnv {
    NSArray<iTermTuple<NSString *, NSString *> *> *substitutions =
    @[
        [iTermTuple tupleWithObject:@"\\" andObject:@"\\\\"],
        [iTermTuple tupleWithObject:@"\f" andObject:@"\\f"],
        [iTermTuple tupleWithObject:@"\n" andObject:@"\\n"],
        [iTermTuple tupleWithObject:@"\r" andObject:@"\\r"],
        [iTermTuple tupleWithObject:@"\t" andObject:@"\\t"],
        [iTermTuple tupleWithObject:@"\v" andObject:@"\\v"],
        [iTermTuple tupleWithObject:@"#" andObject:@"\\#"],
        [iTermTuple tupleWithObject:@"$" andObject:@"\\$"],
        [iTermTuple tupleWithObject:@" " andObject:@"\\_"],
        [iTermTuple tupleWithObject:@"\"" andObject:@"\\\""],
        [iTermTuple tupleWithObject:@"'" andObject:@"\\'"],
    ];
    return [self stringByPerformingOrderedSubstitutions:[iTermOrderedDictionary withTuples:substitutions]];
}

- (NSString *)stringByPerformingOrderedSubstitutions:(iTermOrderedDictionary<NSString *, NSString *> *)substitutions {
    return [substitutions.keys reduceWithFirstValue:self block:^NSString *(NSString *accumulator, NSString *key) {
        NSString *replacement = substitutions[key];
        return [accumulator stringByReplacingOccurrencesOfString:key withString:replacement];
    }];
}

- (NSString *)stringByReplacingCharactersAtIndices:(NSIndexSet *)indexSet
                               withStringFromBlock:(NSString *(^ NS_NOESCAPE)(void))replacement {
    NSMutableString *result = [self mutableCopy];
    [indexSet enumerateRangesWithOptions:NSEnumerationReverse usingBlock:^(NSRange range, BOOL * _Nonnull stop) {
        [result replaceCharactersInRange:range withString:replacement()];
    }];
    return [result copy];
}

- (BOOL)caseInsensitiveHasPrefix:(NSString *)prefix {
    const NSRange prefixRange = [self rangeOfString:prefix
                                            options:(NSAnchoredSearch | NSCaseInsensitiveSearch)];
    return prefixRange.location == 0;
}

- (NSString *)removingHTMLFromTabTitleIfNeeded {
    if (![iTermPreferences boolForKey:kPreferenceKeyHTMLTabTitles]) {
        return self;
    }
    NSAttributedString *attributedString = [NSAttributedString newAttributedStringWithHTML:self attributes:@{}];
    return attributedString.string;
}

- (NSNumber *)integerNumber {
    NSInteger value;
    NSScanner *scanner = [NSScanner scannerWithString:self];
    if (![scanner scanInteger:&value]) {
        return nil;
    }
    return @(value);
}

- (BOOL)getHashColorRed:(unsigned int *)red green:(unsigned int *)green blue:(unsigned int *)blue {
    if (![self hasPrefix:@"#"]) {
        return NO;
    }
    if (self.length == 4) {
        NSString *first = [self substringWithRange:NSMakeRange(1, 1)];
        NSString *second = [self substringWithRange:NSMakeRange(2, 1)];
        NSString *third = [self substringWithRange:NSMakeRange(3, 1)];
        NSString *extended = [NSString stringWithFormat:@"#%@%@%@%@%@%@", first, first, second, second, third, third];
        return [extended getHashColorRed:red green:green blue:blue];
    }
    if (self.length == 7) {
        NSScanner *scanner = [NSScanner scannerWithString:[self substringFromIndex:1]];
        unsigned long long ll;
        if (![scanner scanHexLongLong:&ll]) {
            return NO;
        }
        // Callers divide the result by 65535 and we want them to get the same as when they used to divide it by 255.
        double (^f)(long long) = ^double(long long ival) {
            return ((ival & 0xff) * 257);
        };
        *red = f(ll >> 16);
        *green = f(ll >> 8);
        *blue = f(ll >> 0);
        return YES;
    }
    if (self.length != 13) {
        return NO;
    }

    NSUInteger offset = 1;
    const NSUInteger stride = 4;
    unsigned int *pointers[] = {red, green, blue};
    for (int i = 0; i < 3; i++, offset += stride) {
        NSScanner *scanner = [NSScanner scannerWithString:[self substringWithRange:NSMakeRange(offset, 4)]];
        unsigned long long ll;
        if (![scanner scanHexLongLong:&ll]) {
            return NO;
        }
        *pointers[i] = (unsigned int)ll;
    }
    return YES;
}

- (NSString *)it_stringByAppendingCharacter:(unichar)theChar {
    return [self stringByAppendingString:[NSString stringWithCharacters:&theChar length:1]];
}

- (NSDictionary<NSString *, NSString *> *)it_keyValuePairsSeparatedBy:(NSString *)separator {
    NSArray<iTermTuple<NSString *, NSString *> *> *parts = [[self componentsSeparatedByString:separator] mapWithBlock:^id _Nullable(NSString * _Nonnull string) {
        return [string keyValuePair];
    }];
    NSDictionary<NSString *, iTermTuple<NSString *,NSString *> *> *tupleDict = [parts classifyUniquelyWithBlock:^id(iTermTuple<NSString *,NSString *> *tuple) {
        return tuple.firstObject;
    }];
    NSDictionary<NSString *, NSString *> *dict = [tupleDict mapValuesWithBlock:^id(NSString *key, iTermTuple<NSString *, NSString *> *tuple) {
        return tuple.secondObject;
    }];
    return dict;
}

- (UTF32Char)longCharacterAtIndex:(NSInteger)i {
    if (self.length < i + 1) {
        return 0;
    }
    const UniChar c1 = [self characterAtIndex:i];
    if (!IsHighSurrogate(c1)) {
        return c1;
    }
    if (self.length < i + 2) {
        return 0;
    }
    const UniChar c2 = [self characterAtIndex:i + 1];
    if (!IsLowSurrogate(c2)) {
        return 0;
    }
    return CFStringGetLongCharacterForSurrogatePair(c1, c2);
}

- (NSString *)stringByReplacingBaseCharacterWith:(UTF32Char)base {
    NSString *baseString = [NSString stringWithLongCharacter:base];
    const NSUInteger length = self.length;
    if (length == 0) {
        return baseString;
    }
    if (IsHighSurrogate([self characterAtIndex:0])) {
        if (length == 1) {
            return baseString;
        }
        if (IsLowSurrogate([self characterAtIndex:1])) {
            return [baseString stringByAppendingString:[self substringFromIndex:2]];
        }
    }
    return [baseString stringByAppendingString:[self substringFromIndex:1]];
}

- (BOOL)beginsWithWhitespace {
    if (self.length == 0) {
        return NO;
    }
    return [[NSCharacterSet whitespaceAndNewlineCharacterSet] longCharacterIsMember:[self longCharacterAtIndex:0]];
}

- (BOOL)endsWithWhitespace {
    if (self.length == 0) {
        return NO;
    }
    NSInteger i = self.length - 1;
    return [[NSCharacterSet whitespaceAndNewlineCharacterSet] longCharacterIsMember:[self longCharacterAtIndex:i]];
}

- (NSRange)rangeOfLastWordFromIndex:(NSUInteger)index {
    NSCharacterSet *whitespaceCharacterSet = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    const NSRange searchRange = NSMakeRange(0, index);
    const NSRange nonWhitespaceRange = [self rangeOfCharacterFromSet:whitespaceCharacterSet.invertedSet
                                                             options:NSBackwardsSearch
                                                               range:searchRange];
    if (nonWhitespaceRange.location == NSNotFound) {
        return NSMakeRange(NSNotFound, 0);
    }

    const NSRange whitespaceRange = [self rangeOfCharacterFromSet:whitespaceCharacterSet
                                                          options:NSBackwardsSearch
                                                            range:NSMakeRange(0, nonWhitespaceRange.location)];
    const NSUInteger startIndex = whitespaceRange.location == NSNotFound ? 0 : NSMaxRange(whitespaceRange);
    const NSUInteger endIndex = NSMaxRange(nonWhitespaceRange);
    return NSMakeRange(startIndex, endIndex - startIndex);
}

- (NSArray<NSString *> *)lastWords:(NSUInteger)count {
    NSMutableArray<NSString *> *words = [NSMutableArray arrayWithCapacity:count];
    NSUInteger index = [self length];

    while ([words count] < count && index > 0) {
        const NSRange range = [self rangeOfLastWordFromIndex:index];
        NSString *word = [self substringWithRange:range];
        if (word.length > 0) {
            [words insertObject:word atIndex:0];
        }
        index = range.location;
    }

    return words;
}

- (NSString *)firstNonEmptyLine {
    NSCharacterSet *whitespace = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    const NSInteger indexOfFirstNonWhitespace = [self rangeOfCharacterFromSet:[whitespace invertedSet]].location;
    if (indexOfFirstNonWhitespace == NSNotFound) {
        return @"";
    }

    NSCharacterSet *newlines = [NSCharacterSet newlineCharacterSet];
    const NSInteger indexOfSubsequentNewline =
    [self rangeOfCharacterFromSet:newlines
                          options:0
                            range:NSMakeRange(indexOfFirstNonWhitespace,
                                              self.length - indexOfFirstNonWhitespace)].location;
    if (indexOfSubsequentNewline == NSNotFound) {
        return [self substringFromIndex:indexOfFirstNonWhitespace];
    }
    return [self substringWithRange:NSMakeRange(indexOfFirstNonWhitespace,
                                                indexOfSubsequentNewline - indexOfFirstNonWhitespace)];
}

- (NSString *)truncatedToLength:(NSInteger)maxLength ellipsis:(NSString *)ellipsis {
    if (self.length <= maxLength) {
        return self;
    }
    return [[self substringToIndex:maxLength - 1] stringByAppendingString:ellipsis];
}

- (NSString *)sanitizedUsername {
    DLog(@"validate %@", self);
    NSMutableCharacterSet *legalCharacters = [NSMutableCharacterSet alphanumericCharacterSet];
    [legalCharacters addCharactersInString:[iTermAdvancedSettingsModel validCharactersInSSHUserNames]];
    NSCharacterSet *illegalCharacters = [legalCharacters invertedSet];
    NSRange range = [self rangeOfCharacterFromSet:illegalCharacters];
    if (range.location != NSNotFound) {
        ELog(@"username %@ contains illegal character at position %@", self, @(range.location));
        return nil;
    }
    return [self stringWithEscapedShellCharactersIncludingNewlines:YES];
}

- (NSString *)sanitizedHostname {
    DLog(@"validate %@", self);
    {
        NSCharacterSet *legalInitialCharacters = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"];
        NSCharacterSet *illegalInitialCharacters = [legalInitialCharacters invertedSet];
        NSRange range = [self rangeOfCharacterFromSet:illegalInitialCharacters];
        if (range.location == 0) {
            ELog(@"Hostname %@ starts with an illegal character", self);
            return nil;
        }
    }
    NSCharacterSet *legalCharacters = [NSCharacterSet characterSetWithCharactersInString:@":abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-."];
    NSCharacterSet *illegalCharacters = [legalCharacters invertedSet];
    NSRange range = [self rangeOfCharacterFromSet:illegalCharacters];
    if (range.location != NSNotFound) {
        ELog(@"Hostname %@ contains illegal character at position %@", self, @(range.location));
        return nil;
    }
    return [self stringWithEscapedShellCharactersIncludingNewlines:YES];
}

- (NSString *)sanitizedCommand {
    NSMutableCharacterSet *separators = [NSMutableCharacterSet whitespaceAndNewlineCharacterSet];
    [separators formUnionWithCharacterSet:[NSCharacterSet characterSetWithCharactersInString:@";<>&!#$*()\'\"`"]];
    const NSRange range = [self rangeOfCharacterFromSet:separators];
    if (range.location == NSNotFound) {
        return self;
    }
    return [self substringToIndex:range.location];
}

- (NSString *)removingInvisibles {
    NSPredicate *predicate = [NSPredicate predicateWithFormat:@"SELF MATCHES %@", @"[\\p{Cf}\\p{Cc}]"];
    NSMutableString *string = [NSMutableString string];

    [self enumerateComposedCharacters:^(NSRange range, unichar simple, NSString *complexString, BOOL *stop) {
        NSString *character = complexString ?: [NSString stringWithLongCharacter:simple];
        if (![predicate evaluateWithObject:character]) {
            [string appendString:character];
        }
    }];
    return string;
}

- (NSString *)stringByReplacingUnicodeSpacesWithASCIISpace {
    static NSRegularExpression *regex;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSError *error = NULL;
        regex = [NSRegularExpression regularExpressionWithPattern:@"\\p{Zs}"
                                                          options:NSRegularExpressionCaseInsensitive
                                                            error:&error];
        if (error) {
            NSLog(@"Error creating regular expression: %@", error);
        }
    });
    if (!regex) {
        return self;
    }
    NSString *modifiedString = [regex stringByReplacingMatchesInString:self
                                                               options:0
                                                                 range:NSMakeRange(0, self.length)
                                                          withTemplate:@" "];
    return modifiedString;
}

- (NSString *)chunkedWithLineLength:(NSInteger)length separator:(NSString *)separator {
    NSMutableString *result = [NSMutableString stringWithCapacity:self.length + self.length / length + 1];
    NSInteger start = 0;
    while (start < self.length) {
        const NSInteger chunkLength = MIN(length, self.length - start);
        const NSRange range = NSMakeRange(start, chunkLength);
        [result appendString:[self substringWithRange:range]];
        start += chunkLength;
        if (start < self.length) {
            [result appendString:separator];
        }
    }
    return result;
}

static NSDictionary<NSString *, NSNumber *> *iTermKittyDiacriticIndex(void) {
    static NSMutableDictionary<NSString *, NSNumber *> *gKittyImageDiacriticIndex;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSArray<NSString *> *diacritics = @[
            @"\u0305", @"\u030D", @"\u030E", @"\u0310", @"\u0312", @"\u033D", @"\u033E", @"\u033F", @"\u0346", @"\u034A",
            @"\u034B", @"\u034C", @"\u0350", @"\u0351", @"\u0352", @"\u0357", @"\u035B", @"\u0363", @"\u0364", @"\u0365",
            @"\u0366", @"\u0367", @"\u0368", @"\u0369", @"\u036A", @"\u036B", @"\u036C", @"\u036D", @"\u036E", @"\u036F",
            @"\u0483", @"\u0484", @"\u0485", @"\u0486", @"\u0487", @"\u0592", @"\u0593", @"\u0594", @"\u0595", @"\u0597",
            @"\u0598", @"\u0599", @"\u059C", @"\u059D", @"\u059E", @"\u059F", @"\u05A0", @"\u05A1", @"\u05A8", @"\u05A9",
            @"\u05AB", @"\u05AC", @"\u05AF", @"\u05C4", @"\u0610", @"\u0611", @"\u0612", @"\u0613", @"\u0614", @"\u0615",
            @"\u0616", @"\u0617", @"\u0657", @"\u0658", @"\u0659", @"\u065A", @"\u065B", @"\u065D", @"\u065E", @"\u06D6",
            @"\u06D7", @"\u06D8", @"\u06D9", @"\u06DA", @"\u06DB", @"\u06DC", @"\u06DF", @"\u06E0", @"\u06E1", @"\u06E2",
            @"\u06E4", @"\u06E7", @"\u06E8", @"\u06EB", @"\u06EC", @"\u0730", @"\u0732", @"\u0733", @"\u0735", @"\u0736",
            @"\u073A", @"\u073D", @"\u073F", @"\u0740", @"\u0741", @"\u0743", @"\u0745", @"\u0747", @"\u0749", @"\u074A",
            @"\u07EB", @"\u07EC", @"\u07ED", @"\u07EE", @"\u07EF", @"\u07F0", @"\u07F1", @"\u07F3", @"\u0816", @"\u0817",
            @"\u0818", @"\u0819", @"\u081B", @"\u081C", @"\u081D", @"\u081E", @"\u081F", @"\u0820", @"\u0821", @"\u0822",
            @"\u0823", @"\u0825", @"\u0826", @"\u0827", @"\u0829", @"\u082A", @"\u082B", @"\u082C", @"\u082D", @"\u0951",
            @"\u0953", @"\u0954", @"\u0F82", @"\u0F83", @"\u0F86", @"\u0F87", @"\u135D", @"\u135E", @"\u135F", @"\u17DD",
            @"\u193A", @"\u1A17", @"\u1A75", @"\u1A76", @"\u1A77", @"\u1A78", @"\u1A79", @"\u1A7A", @"\u1A7B", @"\u1A7C",
            @"\u1B6B", @"\u1B6D", @"\u1B6E", @"\u1B6F", @"\u1B70", @"\u1B71", @"\u1B72", @"\u1B73", @"\u1CD0", @"\u1CD1",
            @"\u1CD2", @"\u1CDA", @"\u1CDB", @"\u1CE0", @"\u1DC0", @"\u1DC1", @"\u1DC3", @"\u1DC4", @"\u1DC5", @"\u1DC6",
            @"\u1DC7", @"\u1DC8", @"\u1DC9", @"\u1DCB", @"\u1DCC", @"\u1DD1", @"\u1DD2", @"\u1DD3", @"\u1DD4", @"\u1DD5",
            @"\u1DD6", @"\u1DD7", @"\u1DD8", @"\u1DD9", @"\u1DDA", @"\u1DDB", @"\u1DDC", @"\u1DDD", @"\u1DDE", @"\u1DDF",
            @"\u1DE0", @"\u1DE1", @"\u1DE2", @"\u1DE3", @"\u1DE4", @"\u1DE5", @"\u1DE6", @"\u1DFE", @"\u20D0", @"\u20D1",
            @"\u20D4", @"\u20D5", @"\u20D6", @"\u20D7", @"\u20DB", @"\u20DC", @"\u20E1", @"\u20E7", @"\u20E9", @"\u20F0",
            @"\u2CEF", @"\u2CF0", @"\u2CF1", @"\u2DE0", @"\u2DE1", @"\u2DE2", @"\u2DE3", @"\u2DE4", @"\u2DE5", @"\u2DE6",
            @"\u2DE7", @"\u2DE8", @"\u2DE9", @"\u2DEA", @"\u2DEB", @"\u2DEC", @"\u2DED", @"\u2DEE", @"\u2DEF", @"\u2DF0",
            @"\u2DF1", @"\u2DF2", @"\u2DF3", @"\u2DF4", @"\u2DF5", @"\u2DF6", @"\u2DF7", @"\u2DF8", @"\u2DF9", @"\u2DFA",
            @"\u2DFB", @"\u2DFC", @"\u2DFD", @"\u2DFE", @"\u2DFF", @"\uA66F", @"\uA67C", @"\uA67D", @"\uA6F0", @"\uA6F1",
            @"\uA8E0", @"\uA8E1", @"\uA8E2", @"\uA8E3", @"\uA8E4", @"\uA8E5", @"\uA8E6", @"\uA8E7", @"\uA8E8", @"\uA8E9",
            @"\uA8EA", @"\uA8EB", @"\uA8EC", @"\uA8ED", @"\uA8EE", @"\uA8EF", @"\uA8F0", @"\uA8F1", @"\uAAB0", @"\uAAB2",
            @"\uAAB3", @"\uAAB7", @"\uAAB8", @"\uAABE", @"\uAABF", @"\uAAC1", @"\uFE20", @"\uFE21", @"\uFE22", @"\uFE23",
            @"\uFE24", @"\uFE25", @"\uFE26", @"\U00010A0F", @"\U00010A38", @"\U0001D185", @"\U0001D186", @"\U0001D187", @"\U0001D188", @"\U0001D189",
            @"\U0001D1AA", @"\U0001D1AB", @"\U0001D1AC", @"\U0001D1AD", @"\U0001D242", @"\U0001D243", @"\U0001D244"
        ];
        gKittyImageDiacriticIndex = [NSMutableDictionary dictionary];
        [diacritics enumerateObjectsUsingBlock:^(NSString * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
            gKittyImageDiacriticIndex[obj]= @(idx);
        }];
    });
    return gKittyImageDiacriticIndex;
}

- (BOOL)parseKittyUnicodePlaceholder:(out VT100GridCoord *)coord
                            imageMSB:(out int *)imageMSB {
    NSDictionary<NSString *, NSNumber *> *diacriticIndex = iTermKittyDiacriticIndex();
    __block int row = -1;
    __block int column = -1;
    __block int image = -1;
    __block BOOL valid = NO;
    // The number of combining characters after U+10EEEE read so far.
    __block int position = 0;

    [self enumerateLongCharactersWithIndex:^(UTF32Char ch, NSUInteger i, BOOL *stop) {
        if (i == 0) {
            // Didn't start with a long char
            *stop = YES;
            return;
        }
        if (i == 1) {
            if (ch == 0x10EEEE) {
                // Skip the placeholder character U+10EEEE
                valid = YES;
                return;
            } else {
                *stop = YES;
                return;
            }
        }

        // As in kitty, the first combining character after U+10EEEE gives the row, the second
        // the column and the third the most significant byte of the image id. One that is not
        // a diacritic leaves its position not given (-1) and still takes that position.
        NSNumber *index = diacriticIndex[[NSString stringWithLongCharacter:ch]];
        const int value = index ? [index intValue] : -1;
        switch (position) {
            case 0:
                row = value;
                break;
            case 1:
                column = value;
                break;
            case 2:
                image = value;
                break;
        }
        position += 1;
        if (position == 3) {
            *stop = YES;
        }
    }];

    if (valid) {
        if (coord) {
            *coord = VT100GridCoordMake(column, row);
        }
        if (imageMSB) {
            *imageMSB = image;
        }
    }
    return valid;
}

- (NSString *)it_sanitized {
    NSCharacterSet *unsafe = [NSCharacterSet it_unsafeForDisplayCharacters];
    NSMutableString *sanitized = [NSMutableString stringWithCapacity:self.length];

    NSInteger startIndex = 0;
    while (startIndex < self.length) {
        const NSRange unsafeRange = [self rangeOfCharacterFromSet:unsafe fromIndex:startIndex];

        if (unsafeRange.location == NSNotFound) {
            // No more unsafe characters, append the rest of the string
            [sanitized appendString:[self substringFromIndex:startIndex]];
            break;
        }

        // Append safe portion of the string
        if (unsafeRange.location > startIndex) {
            [sanitized appendString:[self substringWithRange:NSMakeRange(startIndex, unsafeRange.location - startIndex)]];
        }

        // Replace unsafe character with <U+xxxx>
        NSString *unsafeCharacter = [self substringWithRange:unsafeRange];
        for (NSUInteger i = 0; i < unsafeCharacter.length; i++) {
            UTF32Char character = [unsafeCharacter longCharacterAtIndex:i];
            if (character > 0xffff) {
                [sanitized appendFormat:@"<U+%06X>", character];
                i++; // Skip low surrogate
                continue;
            } else if (character == 0xa) {
                [sanitized appendString:@"\\n"];
            } else if (character == 0x1b) {
                [sanitized appendString:@"\\e"];
            } else {
                [sanitized appendFormat:@"<U+%04X>", character];
            }
        }

        startIndex = NSMaxRange(unsafeRange);
    }
    return sanitized;
}

- (BOOL)it_hasZeroValue {
    return [self isEqualToString:@""];
}

- (NSString *)stringEnclosedInMarkdownInlineCode {
    // SwiftyMarkdown doesn't support escaped backslashes.
    NSString *escaped = [self stringByReplacingOccurrencesOfString:@"`" withString:@"\\`"];
    return [NSString stringWithFormat:@"`%@`", escaped];
}

- (NSString *)it_stem {
    if (self.length == 0) {
        return @"";
    }
    NSString *normalized = [self it_normalized];
    return [PorterStemmer stemFromString:normalized];
}

- (ScreenCharArray *)asScreenCharArray {
    screen_char_t *buf = iTermCalloc(self.length * 3, sizeof(screen_char_t));
    int len = self.length;
    StringToScreenChars(self, buf, (screen_char_t){0}, (screen_char_t){0}, &len, NO, NULL, NULL, iTermUnicodeNormalizationNone, 9, NO, NULL);
    ScreenCharArray *sca = [[ScreenCharArray alloc] initWithLine:buf length:len continuation:(screen_char_t){.code=EOL_HARD}];
    [sca makeSafe];
    free(buf);
    return sca;
}

- (int)screenWidthWithAmbiguousIsDoubleWidth:(BOOL)ambiguousIsDoubleWidth
                              unicodeVersion:(NSInteger)unicodeVersion
                               normalization:(iTermUnicodeNormalization)normalization {
    if (self.length == 0) {
        return 0;
    }
    screen_char_t *buf = iTermCalloc(self.length * 3, sizeof(screen_char_t));
    int len = (int)self.length;
    StringToScreenChars(self,
                        buf,
                        (screen_char_t){0},
                        (screen_char_t){0},
                        &len,
                        ambiguousIsDoubleWidth,
                        NULL,
                        NULL,
                        normalization,
                        unicodeVersion,
                        NO,
                        NULL);
    free(buf);
    return len;
}

+ (NSData *)dataForHexCodes:(NSString *)codes {
    NSMutableData *data = [NSMutableData data];
    NSArray* components = [codes componentsSeparatedByString:@" "];
    for (NSString* part in components) {
        const char* utf8 = [part UTF8String];
        char* endPtr;
        unsigned char c = strtol(utf8, &endPtr, 16);
        if (endPtr != utf8) {
            [data appendData:[NSData dataWithBytes:&c length:sizeof(c)]];
        }
    }
    return data;
}

- (NSString *)it_pasteBracketed {
    NSString *startBracket = [NSString stringWithFormat:@"%c[200~", 27];
    NSString *endBracket = [NSString stringWithFormat:@"%c[201~", 27];
    NSArray *components = @[ startBracket, self, endBracket ];
    return [components componentsJoinedByString:@""];
}

- (NSArray<NSValue *> *)it_rangesOfString:(NSString *)needle {
    if (needle.length == 0) {
        return @[];
    }
    NSMutableArray<NSValue *> *found = [NSMutableArray array];
    NSRange rangeToSearch = NSMakeRange(0, self.length);
    while (rangeToSearch.location < self.length) {
        NSRange r = [self rangeOfString:needle options:0 range:rangeToSearch];
        if (r.location == NSNotFound) {
            break;
        }
        [found addObject:[NSValue valueWithRange:r]];
        NSUInteger next = r.location + r.length; // advance by match length
        if (next >= self.length) {
            break;
        }
        rangeToSearch = NSMakeRange(next, self.length - next);
    }
    return found;
}

// Overlapping ranges are unioned.
- (NSArray<NSValue *> *)it_rangesOfStringsIn:(NSArray<NSString *> *)needles {
    if (needles.count == 0) {
        return @[];
    }

    NSMutableArray<NSValue *> *found = [NSMutableArray array];
    for (NSString *needle in needles) {
        if (needle.length == 0) {
            continue;
        }
        [found addObjectsFromArray:[self it_rangesOfString:needle]];
    }
    if (found.count == 0) {
        return @[];
    }

    [found sortUsingComparator:^NSComparisonResult(NSValue * _Nonnull a, NSValue * _Nonnull b) {
        NSRange ra = a.rangeValue;
        NSRange rb = b.rangeValue;
        if (ra.location < rb.location) {
            return NSOrderedAscending;
        }
        if (ra.location > rb.location) {
            return NSOrderedDescending;
        }
        if (ra.length < rb.length) {
            return NSOrderedAscending;
        }
        if (ra.length > rb.length) {
            return NSOrderedDescending;
        }
        return NSOrderedSame;
    }];

    NSMutableArray<NSValue *> *merged = [NSMutableArray array];
    NSRange current = [found[0] rangeValue];
    for (NSUInteger i = 1; i < found.count; i++) {
        NSRange next = [found[i] rangeValue];
        if (NSMaxRange(current) > next.location) {
            current = NSUnionRange(current, next);
            continue;
        }
        [merged addObject:[NSValue valueWithRange:current]];
        current = next;
    }
    [merged addObject:[NSValue valueWithRange:current]];

    return merged;
}

- (NSArray<iTermTuple<NSString *, NSString *> *> *)it_componentsSeparatedAtRanges:(NSArray<NSValue *> *)ranges {
    // Expect sorted, non-overlapping ranges. If empty, return whole string.
    if (ranges.count == 0) {
        return @[[iTermTuple tupleWithObject:self andObject:nil]];
    }

    NSMutableArray<iTermTuple<NSString *, NSString *> *> *result = [NSMutableArray array];
    NSUInteger start = 0;
    for (NSValue *value in ranges) {
        NSRange range = value.rangeValue;
        if (range.location < start) {
            // Defensive: skip bad input that would underflow.
            continue;
        }
        NSString *prefix = [self substringWithRange:NSMakeRange(start, range.location - start)];
        NSString *sep = [self substringWithRange:range];
        [result addObject:[iTermTuple tupleWithObject:prefix andObject:sep]];
        start = NSMaxRange(range);
    }
    if (start <= self.length) {
        NSString *tail = [self substringWithRange:NSMakeRange(start, self.length - start)];
        // There's no need to emit an empty item when there is a terminal empty range.
        if (tail.length > 0 || [[ranges lastObject] rangeValue].length == 0) {
            [result addObject:[iTermTuple tupleWithObject:tail andObject:nil]];
        }
    }
    return result;
}

- (NSArray<iTermTuple<NSString *, NSString *> *> *)it_componentsSeparatedByAnyStringIn:(NSArray<NSString *> *)separators {
    NSArray<NSValue *> *ranges = [self it_rangesOfStringsIn:separators];
    return [self it_componentsSeparatedAtRanges:ranges];
}

- (NSString *)it_classDescription {
    return @"string";
}

@end

@implementation NSMutableString (iTerm)

- (void)trimTrailingWhitespace {
    NSCharacterSet *nonWhitespaceSet = [[NSCharacterSet whitespaceCharacterSet] invertedSet];
    NSRange rangeOfLastWantedCharacter = [self rangeOfCharacterFromSet:nonWhitespaceSet
                                                               options:NSBackwardsSearch];
    if (rangeOfLastWantedCharacter.location == NSNotFound) {
        [self deleteCharactersInRange:NSMakeRange(0, self.length)];
    } else if (NSMaxRange(rangeOfLastWantedCharacter) < self.length) {
        [self deleteCharactersInRange:NSMakeRange(NSMaxRange(rangeOfLastWantedCharacter),
                                                  self.length - NSMaxRange(rangeOfLastWantedCharacter))];
    }
}

- (void)escapeShellCharactersExceptTabAndNewline {
    NSString *charsToEscape = [[NSString shellEscapableCharacters] stringByReplacingOccurrencesOfString:@"\t" withString:@""];
    return [self escapeCharacters:charsToEscape];
}

- (void)escapeShellCharactersForBash {
    [self escapeShellCharactersWithSingleQuotesIncludingNewlines:YES
                                                         forBash:YES];
}
        
- (void)escapeShellCharactersIncludingNewlines:(BOOL)includingNewlines {
    if ([iTermAdvancedSettingsModel escapeWithQuotes]) {
        [self escapeShellCharactersWithSingleQuotesIncludingNewlines:includingNewlines];
    } else {
        [self escapeShellCharactersWithBackslashIncludingNewlines:includingNewlines];
    }
}

- (void)escapeShellCharactersWithSingleQuotesIncludingNewlines:(BOOL)includingNewlines {
    return [self escapeShellCharactersWithSingleQuotesIncludingNewlines:includingNewlines
                                                                forBash:NO];
}
        
- (void)escapeShellCharactersWithSingleQuotesIncludingNewlines:(BOOL)includingNewlines
                                                       forBash:(BOOL)forBash {
    // Bail out early when nothing inside needs quoting at all.
    NSMutableCharacterSet *charsToSearch = [NSMutableCharacterSet characterSetWithCharactersInString:[NSString shellEscapableCharacters]];
    if (includingNewlines) {
        [charsToSearch addCharactersInString:@"\r\n"];
    }
    if ([self rangeOfCharacterFromSet:charsToSearch].location == NSNotFound) {
        return;
    }

    if (forBash) {
        // $'...' (ANSI-C) quoting: bash and zsh decode backslash
        // escapes, so embed control chars as their two-character
        // letter form (\n, \r, \t) and apostrophes as \x27. Backslash
        // must go first so subsequent additions of \ aren't
        // re-escaped.
        [self replaceOccurrencesOfString:@"\\"
                              withString:@"\\\\"
                                 options:0
                                   range:NSMakeRange(0, self.length)];
        [self replaceOccurrencesOfString:@"'"
                              withString:@"\\x27"
                                 options:0
                                   range:NSMakeRange(0, self.length)];
        if (includingNewlines) {
            [self replaceOccurrencesOfString:@"\r"
                                  withString:@"\\r"
                                     options:0
                                       range:NSMakeRange(0, self.length)];
            [self replaceOccurrencesOfString:@"\n"
                                  withString:@"\\n"
                                     options:0
                                       range:NSMakeRange(0, self.length)];
        }
        [self insertString:@"$'" atIndex:0];
        [self appendString:@"'"];
    } else {
        // POSIX '...' quoting: nothing inside is special, including
        // backslash and CR/LF. They are all literal. The single
        // exception is the apostrophe itself, which has to be done
        // with the close-escape-reopen idiom: ' -> '\''.
        [self replaceOccurrencesOfString:@"'"
                              withString:@"'\\''"
                                 options:0
                                   range:NSMakeRange(0, self.length)];
        [self insertString:@"'" atIndex:0];
        [self appendString:@"'"];
    }
}

- (void)escapeShellCharactersWithBackslashIncludingNewlines:(BOOL)includingNewlines {
    NSString *charsToEscape = [NSString shellEscapableCharacters];
    if (includingNewlines) {
        charsToEscape = [charsToEscape stringByAppendingString:@"\r\n"];
    }
    [self escapeCharacters:charsToEscape];
}

- (void)escapeCharacters:(NSString *)charsToEscape {
    [self escapeCharacters:charsToEscape forBash:NO];
}

- (void)escapeCharacters:(NSString *)charsToEscape forBash:(BOOL)forBash {
    for (int i = 0; i < [charsToEscape length]; i++) {
        NSString *before = [charsToEscape substringWithRange:NSMakeRange(i, 1)];
        NSString *after = [@"\\" stringByAppendingString:before];
        if (forBash & [before isEqualToString:@"'"]) {
            after = @"\\x27";
        }
        [self replaceOccurrencesOfString:before
                              withString:after
                                 options:0
                                   range:NSMakeRange(0, [self length])];
    }
}

- (void)appendCharacter:(unichar)c {
    [self appendString:[NSString stringWithCharacters:&c length:1]];
}

@end
