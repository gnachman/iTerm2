//
//  AttributedStringBuilderOutputTests.m
//  ModernTests
//
//  Pins down exactly what the attributed-string builders produce: the class of each
//  string (cheap or NSAttributedString), its text, its attribute runs, and every
//  attribute value, including the source-column range and the per-character cell
//  index blobs that both renderers read. These guard changes to how the strings are
//  built (one dictionary construction per string, a reused builder) that must not
//  change the output.
//
//  Objective-C rather than Swift for the same reason as
//  AttributedStringBuilderSpacingMarkTests.m.
//

#import <XCTest/XCTest.h>
#import <AppKit/AppKit.h>
#import <CoreText/CoreText.h>

#import "CVector.h"
#import "ScreenChar.h"
#import "ScreenCharArray.h"
#import "iTermAttributedStringBuilder.h"
#import "iTermBackgroundColorRun.h"
#import "iTermColorMap.h"
#import "iTermMutableAttributedStringBuilder.h"
#import "NSFont+iTerm.h"
#import "NSObject+iTerm.h"
#import "iTermTextDrawingHelper.h"

// Swift classes ModernTests cannot see through iTerm2SharedARC-Swift.h; declare
// just what these tests use.
@interface iTermFontTable : NSObject
@end

@interface iTermBidiDisplayInfo : NSObject
- (instancetype)initWithScreenCharArray:(ScreenCharArray *)sca paddedTo:(int)width;
+ (BOOL)annotateWithBidiInfo:(iTermBidiDisplayInfo *)bidiInfo msca:(MutableScreenCharArray *)msca;
@end

#pragma mark - Describing output

static NSString *DescribeValue(NSString *key, id value);

static NSString *DescribeCellIndexes(NSData *data) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    const int *ints = (const int *)data.bytes;
    for (NSUInteger i = 0; i < data.length / sizeof(int); i++) {
        [parts addObject:[@(ints[i]) stringValue]];
    }
    return [NSString stringWithFormat:@"[%@]", [parts componentsJoinedByString:@","]];
}

static NSString *DescribeCGColor(CGColorRef color) {
    const size_t n = CGColorGetNumberOfComponents(color);
    const CGFloat *components = CGColorGetComponents(color);
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (size_t i = 0; i < n; i++) {
        [parts addObject:[NSString stringWithFormat:@"%.3f", components[i]]];
    }
    return [NSString stringWithFormat:@"cgcolor(%@)", [parts componentsJoinedByString:@","]];
}

// The builder stores the -it_metalFontID of the string's NSFontAttributeName font under
// iTermMetalFontIDAttribute. Those IDs are numbered in the order the process first sees each
// font, so the number for a given font depends on which tests ran earlier in the same process.
// This function prints the value as "idOfNSFont" when it equals that font's ID, and otherwise
// prints both numbers so that a mismatch shows in the failure message.
static NSString *DescribeMetalFontID(NSNumber *fontID, NSFont *font) {
    if (font && fontID.intValue == font.it_metalFontID) {
        return @"idOfNSFont";
    }
    return [NSString stringWithFormat:@"%@(NSFont's ID is %@)", fontID, font ? @(font.it_metalFontID) : @"none"];
}

static NSString *DescribeAttributes(NSDictionary *attributes) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSString *key in [attributes.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        NSString *description = [key isEqualToString:iTermMetalFontIDAttribute]
            ? DescribeMetalFontID(attributes[key], attributes[NSFontAttributeName])
            : DescribeValue(key, attributes[key]);
        [parts addObject:[NSString stringWithFormat:@"%@=%@", key, description]];
    }
    return [parts componentsJoinedByString:@" "];
}

static NSString *DescribeValue(NSString *key, id value) {
    if ([value isKindOfClass:[NSData class]]) {
        return DescribeCellIndexes(value);
    }
    if (CFGetTypeID((__bridge CFTypeRef)value) == CGColorGetTypeID()) {
        return DescribeCGColor((__bridge CGColorRef)value);
    }
    if ([value isKindOfClass:[NSColor class]]) {
        NSColor *color = [value colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
        return [NSString stringWithFormat:@"color(%.3f,%.3f,%.3f,%.3f)",
                color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent];
    }
    if ([value isKindOfClass:[NSFont class]]) {
        NSFont *font = value;
        return [NSString stringWithFormat:@"font(%@ %.1f)", font.fontName, font.pointSize];
    }
    if ([value isKindOfClass:[NSNumber class]]) {
        return [value stringValue];
    }
    if ([value isKindOfClass:[NSValue class]] && strcmp([value objCType], @encode(NSRange)) == 0) {
        return NSStringFromRange([value rangeValue]);
    }
    if ([value isKindOfClass:[NSString class]]) {
        return value;
    }
    if ([value isKindOfClass:[NSArray class]]) {
        NSMutableArray<NSString *> *parts = [NSMutableArray array];
        for (id element in value) {
            [parts addObject:DescribeValue(key, element)];
        }
        return [NSString stringWithFormat:@"(%@)", [parts componentsJoinedByString:@","]];
    }
    if ([value isKindOfClass:[NSDictionary class]]) {
        return [NSString stringWithFormat:@"{%@}", DescribeAttributes(value)];
    }
    return NSStringFromClass([value class]);
}

static NSString *DescribeString(id<iTermAttributedString> string) {
    iTermCheapAttributedString *cheap = [iTermCheapAttributedString castFrom:string];
    if (cheap) {
        NSString *text = [NSString stringWithCharacters:cheap.characters length:cheap.length];
        return [NSString stringWithFormat:@"cheap \"%@\" %@", text, DescribeAttributes(cheap.attributes)];
    }
    NSAttributedString *real = [NSAttributedString castFrom:string];
    NSMutableArray<NSString *> *runs = [NSMutableArray array];
    [real enumerateAttributesInRange:NSMakeRange(0, real.length)
                             options:0
                          usingBlock:^(NSDictionary<NSAttributedStringKey, id> *attrs, NSRange range, BOOL *stop) {
        [runs addObject:[NSString stringWithFormat:@"  run %@ %@", NSStringFromRange(range), DescribeAttributes(attrs)]];
    }];
    return [NSString stringWithFormat:@"real \"%@\"\n%@", real.string, [runs componentsJoinedByString:@"\n"]];
}

static NSString *DescribeStrings(NSArray<id<iTermAttributedString>> *strings) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (id<iTermAttributedString> string in strings) {
        [parts addObject:DescribeString(string)];
    }
    return [parts componentsJoinedByString:@"\n"];
}

#pragma mark - Tests

@interface AttributedStringBuilderOutputTests : XCTestCase<iTermAttributedStringBuilderDelegate>
@end

@implementation AttributedStringBuilderOutputTests {
    iTermColorMap *_colorMap;
    iTermAttributedStringBuilderStats _stats;
}

- (iTermAttributedStringBuilder *)builder {
    _colorMap = [[iTermColorMap alloc] init];
    [_colorMap setColor:[NSColor whiteColor] forKey:kColorMapForeground];
    [_colorMap setColor:[NSColor blackColor] forKey:kColorMapBackground];
    iTermFontTable *fontTable = [[iTermFontTable alloc] init];
    iTermAttributedStringBuilderStatsPointers pointers = {
        .attrsForChar = &_stats.attrsForChar,
        .shouldSegment = &_stats.shouldSegment,
        .buildMutableAttributedString = &_stats.buildMutableAttributedString,
        .combineAttributes = &_stats.combineAttributes,
        .updateBuilder = &_stats.updateBuilder,
        .advances = &_stats.advances,
    };
    iTermPreciseTimerStatsInit(pointers.attrsForChar, "attrsForChar");
    iTermPreciseTimerStatsInit(pointers.shouldSegment, "shouldSegment");
    iTermPreciseTimerStatsInit(pointers.buildMutableAttributedString, "build");
    iTermPreciseTimerStatsInit(pointers.combineAttributes, "combine");
    iTermPreciseTimerStatsInit(pointers.updateBuilder, "update");
    iTermPreciseTimerStatsInit(pointers.advances, "advances");
    iTermAttributedStringBuilder *builder = [[iTermAttributedStringBuilder alloc] initWithStats:pointers];
    [builder setColorMap:_colorMap
            reverseVideo:NO
         minimumContrast:0
                   zippy:YES
 asciiLigaturesAvailable:NO
          asciiLigatures:NO
preferSpeedToFullLigatureSupport:YES
     lowFiCombiningMarks:NO
                cellSize:NSMakeSize(7, 14)
    blinkingItemsVisible:YES
            blinkAllowed:NO
         useNonAsciiFont:NO
          asciiAntiAlias:YES
       nonAsciiAntiAlias:YES
                isRetina:YES
forceAntialiasingOnRetina:NO
             boldAllowed:YES
           italicAllowed:YES
       nonAsciiLigatures:NO
useNativePowerlineGlyphs:NO
            fontProvider:(id<FontProviderProtocol>)fontTable
               fontTable:fontTable
                delegate:self];
    return builder;
}

// Converts `text` to cells, lets `modify` change each cell, and returns the line. If `bidiOut`
// is non-nil, the line is annotated for bidi and its display info returned there.
- (MutableScreenCharArray *)lineWithText:(NSString *)text
                                  modify:(void (^)(int i, screen_char_t *c))modify
                                    bidi:(iTermBidiDisplayInfo **)bidiOut {
    screen_char_t line[iTermStringToScreenCharsCapacity(64)] = { 0 };
    screen_char_t fg = { 0 };
    screen_char_t bg = { 0 };
    int width = 0;
    BOOL foundDwc = NO;
    BOOL rtlFound = NO;
    StringToScreenChars(text, line, fg, bg, &width, NO, NULL, &foundDwc, iTermUnicodeNormalizationNone, 9, NO, iTermDefaultJoinCrossCellSpacingMarks(), &rtlFound);
    if (modify) {
        for (int i = 0; i < width; i++) {
            modify(i, &line[i]);
        }
    }
    screen_char_t continuation = { 0 };
    MutableScreenCharArray *msca = [[[ScreenCharArray alloc] initWithCopyOfLine:line
                                                                         length:width
                                                                   continuation:continuation] mutableCopy];
    if (bidiOut) {
        iTermBidiDisplayInfo *bidi = [[iTermBidiDisplayInfo alloc] initWithScreenCharArray:msca paddedTo:width];
        [iTermBidiDisplayInfo annotateWithBidiInfo:bidi msca:msca];
        *bidiOut = bidi;
    }
    return msca;
}

- (NSString *)describeLine:(MutableScreenCharArray *)msca bidi:(iTermBidiDisplayInfo *)bidi {
    const int width = msca.length;
    iTermBackgroundColorRun run = {
        .modelRange = NSMakeRange(0, width),
        .visualRange = NSMakeRange(0, width),
        .bgColor = ALTSEM_DEFAULT,
        .bgColorMode = ColorModeAlternate,
    };
    CTVector(CGFloat) positions;
    CTVectorCreate(&positions, width);
    NSArray<id<iTermAttributedString>> *strings =
        [[self builder] attributedStringsForLine:msca.line
                                        bidiInfo:bidi
                              externalAttributes:nil
                                           range:NSMakeRange(0, width)
                                 hasSelectedText:NO
                                 backgroundColor:[NSColor blackColor]
                                  forceTextColor:nil
                                        colorRun:&run
                                     findMatches:nil
                                 underlinedRange:NSMakeRange(0, 0)
                                       positions:&positions];
    CTVectorDestroy(&positions);
    return DescribeStrings(strings);
}

- (void)assertDescription:(NSString *)actual equals:(NSString *)expected {
    if (![actual isEqualToString:expected]) {
        // Print both in full so a failure shows exactly which string or attribute changed.
        NSLog(@"Expected:\n%@\nActual:\n%@", expected, actual);
    }
    XCTAssertEqualObjects(actual, expected);
}

#pragma mark Line-level output

// Each word is its own string: spaces aren't drawable, so they end a segment. With zippy drawing,
// a word made only of single code units (ab, हो) is a cheap string; a word with a cell holding
// several code units (क्य) is a real one. The vowel signs ा and ो have their own cells but are
// drawn in their base's cell.
- (void)testDevanagariAndASCIIWords {
    MutableScreenCharArray *line = [self lineWithText:@"ab क्या हो xy" modify:nil bidi:nil];
    [self assertDescription:[self describeLine:line bidi:nil] equals:
                                @"cheap \"ab\" CTForegroundColor=cgcolor(1.000,1.000) NSFont=font(Menlo-Regular 11.0) NSLigature=0 NSParagraphStyle=NSMutableParagraphStyle NSStrikethrough=0 NSUnderline=0 NSWritingDirection=(2) iTermAntiAliasAttribute=1 iTermBoldAttribute=0 iTermDrawInCellIndexAttribute=[0,1] iTermFaintAttribute=0 iTermFakeBoldAttribute=0 iTermFakeItalicAttribute=0 iTermHasUnderlineColorAttribute=0 iTermIsBoxDrawingAttribute=0 iTermMetalFontIDAttribute=idOfNSFont iTermOverlineAttribute=0 iTermSourceCellIndexAttribute=[0,1] iTermSourceColumnsAttribute={0, 2} iTermUnderlineColorAttribute=(0,0,0,0)\n"
                                @"real \"क्या\"\n"
                                @"  run {0, 4} CTForegroundColor=cgcolor(1.000,1.000) NSFont=font(Menlo-Regular 11.0) NSLigature=0 NSParagraphStyle=NSMutableParagraphStyle NSStrikethrough=0 NSUnderline=0 NSWritingDirection=(2) iTermAntiAliasAttribute=1 iTermBoldAttribute=0 iTermDrawInCellIndexAttribute=[3,3,4,4] iTermFaintAttribute=0 iTermFakeBoldAttribute=0 iTermFakeItalicAttribute=0 iTermHasUnderlineColorAttribute=0 iTermIsBoxDrawingAttribute=0 iTermMetalFontIDAttribute=idOfNSFont iTermOverlineAttribute=0 iTermSourceCellIndexAttribute=[3,3,4,5] iTermSourceColumnsAttribute={3, 3} iTermUnderlineColorAttribute=(0,0,0,0)\n"
                                @"cheap \"हो\" CTForegroundColor=cgcolor(1.000,1.000) NSFont=font(Menlo-Regular 11.0) NSLigature=0 NSParagraphStyle=NSMutableParagraphStyle NSStrikethrough=0 NSUnderline=0 NSWritingDirection=(2) iTermAntiAliasAttribute=1 iTermBoldAttribute=0 iTermDrawInCellIndexAttribute=[7,7] iTermFaintAttribute=0 iTermFakeBoldAttribute=0 iTermFakeItalicAttribute=0 iTermHasUnderlineColorAttribute=0 iTermIsBoxDrawingAttribute=0 iTermMetalFontIDAttribute=idOfNSFont iTermOverlineAttribute=0 iTermSourceCellIndexAttribute=[7,8] iTermSourceColumnsAttribute={7, 2} iTermUnderlineColorAttribute=(0,0,0,0)\n"
                                @"cheap \"xy\" CTForegroundColor=cgcolor(1.000,1.000) NSFont=font(Menlo-Regular 11.0) NSLigature=0 NSParagraphStyle=NSMutableParagraphStyle NSStrikethrough=0 NSUnderline=0 NSWritingDirection=(2) iTermAntiAliasAttribute=1 iTermBoldAttribute=0 iTermDrawInCellIndexAttribute=[10,11] iTermFaintAttribute=0 iTermFakeBoldAttribute=0 iTermFakeItalicAttribute=0 iTermHasUnderlineColorAttribute=0 iTermIsBoxDrawingAttribute=0 iTermMetalFontIDAttribute=idOfNSFont iTermOverlineAttribute=0 iTermSourceCellIndexAttribute=[10,11] iTermSourceColumnsAttribute={10, 2} iTermUnderlineColorAttribute=(0,0,0,0)"];
}

// Without bidi, a color change inside a word starts a new string.
- (void)testColorChangeInsideDevanagariWord {
    MutableScreenCharArray *line = [self lineWithText:@"क्या हो" modify:^(int i, screen_char_t *c) {
        if (i >= 2) {
            c->foregroundColorMode = ColorModeNormal;
            c->foregroundColor = 1;
        }
    } bidi:nil];
    [self assertDescription:[self describeLine:line bidi:nil] equals:
                                @"real \"क्या\"\n"
                                @"  run {0, 4} CTForegroundColor=cgcolor(1.000,1.000) NSFont=font(Menlo-Regular 11.0) NSLigature=0 NSParagraphStyle=NSMutableParagraphStyle NSStrikethrough=0 NSUnderline=0 NSWritingDirection=(2) iTermAntiAliasAttribute=1 iTermBoldAttribute=0 iTermDrawInCellIndexAttribute=[0,0,1,1] iTermFaintAttribute=0 iTermFakeBoldAttribute=0 iTermFakeItalicAttribute=0 iTermHasUnderlineColorAttribute=0 iTermIsBoxDrawingAttribute=0 iTermMetalFontIDAttribute=idOfNSFont iTermOverlineAttribute=0 iTermSourceCellIndexAttribute=[0,0,1,2] iTermSourceColumnsAttribute={0, 3} iTermUnderlineColorAttribute=(0,0,0,0)\n"
                                @"cheap \"हो\" CTForegroundColor=cgcolor(1.000,0.000,0.000,1.000) NSFont=font(Menlo-Regular 11.0) NSLigature=0 NSParagraphStyle=NSMutableParagraphStyle NSStrikethrough=0 NSUnderline=0 NSWritingDirection=(2) iTermAntiAliasAttribute=1 iTermBoldAttribute=0 iTermDrawInCellIndexAttribute=[4,4] iTermFaintAttribute=0 iTermFakeBoldAttribute=0 iTermFakeItalicAttribute=0 iTermHasUnderlineColorAttribute=0 iTermIsBoxDrawingAttribute=0 iTermMetalFontIDAttribute=idOfNSFont iTermOverlineAttribute=0 iTermSourceCellIndexAttribute=[4,5] iTermSourceColumnsAttribute={4, 2} iTermUnderlineColorAttribute=(0,0,0,0)"];
}

// An underlined word gets the underline attributes and the caller's underline length.
- (void)testUnderlinedWord {
    MutableScreenCharArray *line = [self lineWithText:@"ab हो cd" modify:^(int i, screen_char_t *c) {
        c->underline = (i >= 3 && i <= 4);
    } bidi:nil];
    [self assertDescription:[self describeLine:line bidi:nil] equals:
                                @"cheap \"ab\" CTForegroundColor=cgcolor(1.000,1.000) NSFont=font(Menlo-Regular 11.0) NSLigature=0 NSParagraphStyle=NSMutableParagraphStyle NSStrikethrough=0 NSUnderline=0 NSWritingDirection=(2) iTermAntiAliasAttribute=1 iTermBoldAttribute=0 iTermDrawInCellIndexAttribute=[0,1] iTermFaintAttribute=0 iTermFakeBoldAttribute=0 iTermFakeItalicAttribute=0 iTermHasUnderlineColorAttribute=0 iTermIsBoxDrawingAttribute=0 iTermMetalFontIDAttribute=idOfNSFont iTermOverlineAttribute=0 iTermSourceCellIndexAttribute=[0,1] iTermSourceColumnsAttribute={0, 2} iTermUnderlineColorAttribute=(0,0,0,0)\n"
                                @"cheap \"हो\" CTForegroundColor=cgcolor(1.000,1.000) NSFont=font(Menlo-Regular 11.0) NSLigature=0 NSParagraphStyle=NSMutableParagraphStyle NSStrikethrough=0 NSUnderline=1 NSWritingDirection=(2) iTermAntiAliasAttribute=1 iTermBoldAttribute=0 iTermDrawInCellIndexAttribute=[3,3] iTermFaintAttribute=0 iTermFakeBoldAttribute=0 iTermFakeItalicAttribute=0 iTermHasUnderlineColorAttribute=0 iTermIsBoxDrawingAttribute=0 iTermMetalFontIDAttribute=idOfNSFont iTermOverlineAttribute=0 iTermSourceCellIndexAttribute=[3,4] iTermSourceColumnsAttribute={3, 2} iTermUnderlineColorAttribute=(0,0,0,0) iTermUnderlineLengthAttribute=2\n"
                                @"cheap \"cd\" CTForegroundColor=cgcolor(1.000,1.000) NSFont=font(Menlo-Regular 11.0) NSLigature=0 NSParagraphStyle=NSMutableParagraphStyle NSStrikethrough=0 NSUnderline=0 NSWritingDirection=(2) iTermAntiAliasAttribute=1 iTermBoldAttribute=0 iTermDrawInCellIndexAttribute=[6,7] iTermFaintAttribute=0 iTermFakeBoldAttribute=0 iTermFakeItalicAttribute=0 iTermHasUnderlineColorAttribute=0 iTermIsBoxDrawingAttribute=0 iTermMetalFontIDAttribute=idOfNSFont iTermOverlineAttribute=0 iTermSourceCellIndexAttribute=[6,7] iTermSourceColumnsAttribute={6, 2} iTermUnderlineColorAttribute=(0,0,0,0)"];
}

// A different color on every ASCII character makes one cheap string per character.
- (void)testPerCharacterASCIIColors {
    MutableScreenCharArray *line = [self lineWithText:@"abc" modify:^(int i, screen_char_t *c) {
        c->foregroundColorMode = ColorModeNormal;
        c->foregroundColor = i;
    } bidi:nil];
    [self assertDescription:[self describeLine:line bidi:nil] equals:
                                @"cheap \"a\" CTForegroundColor=cgcolor(1.000,1.000) NSFont=font(Menlo-Regular 11.0) NSLigature=0 NSParagraphStyle=NSMutableParagraphStyle NSStrikethrough=0 NSUnderline=0 NSWritingDirection=(2) iTermAntiAliasAttribute=1 iTermBoldAttribute=0 iTermDrawInCellIndexAttribute=[0] iTermFaintAttribute=0 iTermFakeBoldAttribute=0 iTermFakeItalicAttribute=0 iTermHasUnderlineColorAttribute=0 iTermIsBoxDrawingAttribute=0 iTermMetalFontIDAttribute=idOfNSFont iTermOverlineAttribute=0 iTermSourceCellIndexAttribute=[0] iTermSourceColumnsAttribute={0, 1} iTermUnderlineColorAttribute=(0,0,0,0)\n"
                                @"cheap \"b\" CTForegroundColor=cgcolor(1.000,0.000,0.000,1.000) NSFont=font(Menlo-Regular 11.0) NSLigature=0 NSParagraphStyle=NSMutableParagraphStyle NSStrikethrough=0 NSUnderline=0 NSWritingDirection=(2) iTermAntiAliasAttribute=1 iTermBoldAttribute=0 iTermDrawInCellIndexAttribute=[1] iTermFaintAttribute=0 iTermFakeBoldAttribute=0 iTermFakeItalicAttribute=0 iTermHasUnderlineColorAttribute=0 iTermIsBoxDrawingAttribute=0 iTermMetalFontIDAttribute=idOfNSFont iTermOverlineAttribute=0 iTermSourceCellIndexAttribute=[1] iTermSourceColumnsAttribute={1, 1} iTermUnderlineColorAttribute=(0,0,0,0)\n"
                                @"cheap \"c\" CTForegroundColor=cgcolor(0.000,1.000,0.000,1.000) NSFont=font(Menlo-Regular 11.0) NSLigature=0 NSParagraphStyle=NSMutableParagraphStyle NSStrikethrough=0 NSUnderline=0 NSWritingDirection=(2) iTermAntiAliasAttribute=1 iTermBoldAttribute=0 iTermDrawInCellIndexAttribute=[2] iTermFaintAttribute=0 iTermFakeBoldAttribute=0 iTermFakeItalicAttribute=0 iTermHasUnderlineColorAttribute=0 iTermIsBoxDrawingAttribute=0 iTermMetalFontIDAttribute=idOfNSFont iTermOverlineAttribute=0 iTermSourceCellIndexAttribute=[2] iTermSourceColumnsAttribute={2, 1} iTermUnderlineColorAttribute=(0,0,0,0)"];
}

// On a bidi line a color-only change merges into the same string as a second attribute run,
// and the cell indexes and source columns cover the whole string.
- (void)testBidiLineWithColorChangeInsideWord {
    iTermBidiDisplayInfo *bidi = nil;
    MutableScreenCharArray *line = [self lineWithText:@"سلام دنیا خوب" modify:^(int i, screen_char_t *c) {
        if (i == 5 || i == 6) {
            c->foregroundColorMode = ColorModeNormal;
            c->foregroundColor = 1;
        }
    } bidi:&bidi];
    XCTAssertNotNil(bidi);
    [self assertDescription:[self describeLine:line bidi:bidi] equals:
                                @"real \"سلام\"\n"
                                @"  run {0, 4} CTForegroundColor=cgcolor(1.000,1.000) NSFont=font(Menlo-Regular 11.0) NSLigature=0 NSParagraphStyle=NSMutableParagraphStyle NSStrikethrough=0 NSUnderline=0 NSWritingDirection=(3) iTermAntiAliasAttribute=1 iTermBoldAttribute=0 iTermDrawInCellIndexAttribute=[12,11,10,9] iTermFaintAttribute=0 iTermFakeBoldAttribute=0 iTermFakeItalicAttribute=0 iTermHasUnderlineColorAttribute=0 iTermIsBoxDrawingAttribute=0 iTermMetalFontIDAttribute=idOfNSFont iTermOverlineAttribute=0 iTermSourceCellIndexAttribute=[0,1,2,3] iTermSourceColumnsAttribute={0, 4} iTermUnderlineColorAttribute=(0,0,0,0)\n"
                                @"real \"دنیا\"\n"
                                @"  run {0, 2} CTForegroundColor=cgcolor(1.000,0.000,0.000,1.000) NSFont=font(Menlo-Regular 11.0) NSLigature=0 NSParagraphStyle=NSMutableParagraphStyle NSStrikethrough=0 NSUnderline=0 NSWritingDirection=(3) iTermAntiAliasAttribute=1 iTermBoldAttribute=0 iTermDrawInCellIndexAttribute=[7,6,5,4] iTermFaintAttribute=0 iTermFakeBoldAttribute=0 iTermFakeItalicAttribute=0 iTermHasUnderlineColorAttribute=0 iTermIsBoxDrawingAttribute=0 iTermMetalFontIDAttribute=idOfNSFont iTermOverlineAttribute=0 iTermSourceCellIndexAttribute=[5,6,7,8] iTermSourceColumnsAttribute={5, 4} iTermUnderlineColorAttribute=(0,0,0,0)\n"
                                @"  run {2, 2} CTForegroundColor=cgcolor(1.000,1.000) NSFont=font(Menlo-Regular 11.0) NSLigature=0 NSParagraphStyle=NSMutableParagraphStyle NSStrikethrough=0 NSUnderline=0 NSWritingDirection=(3) iTermAntiAliasAttribute=1 iTermBoldAttribute=0 iTermDrawInCellIndexAttribute=[7,6,5,4] iTermFaintAttribute=0 iTermFakeBoldAttribute=0 iTermFakeItalicAttribute=0 iTermHasUnderlineColorAttribute=0 iTermIsBoxDrawingAttribute=0 iTermMetalFontIDAttribute=idOfNSFont iTermOverlineAttribute=0 iTermSourceCellIndexAttribute=[5,6,7,8] iTermSourceColumnsAttribute={5, 4} iTermUnderlineColorAttribute=(0,0,0,0)\n"
                                @"real \"خوب\"\n"
                                @"  run {0, 3} CTForegroundColor=cgcolor(1.000,1.000) NSFont=font(Menlo-Regular 11.0) NSLigature=0 NSParagraphStyle=NSMutableParagraphStyle NSStrikethrough=0 NSUnderline=0 NSWritingDirection=(3) iTermAntiAliasAttribute=1 iTermBoldAttribute=0 iTermDrawInCellIndexAttribute=[2,1,0] iTermFaintAttribute=0 iTermFakeBoldAttribute=0 iTermFakeItalicAttribute=0 iTermHasUnderlineColorAttribute=0 iTermIsBoxDrawingAttribute=0 iTermMetalFontIDAttribute=idOfNSFont iTermOverlineAttribute=0 iTermSourceCellIndexAttribute=[10,11,12] iTermSourceColumnsAttribute={10, 3} iTermUnderlineColorAttribute=(0,0,0,0)"];
}

// A combining accent, an emoji with a skin tone modifier, and ASCII.
- (void)testCombiningMarkAndEmoji {
    MutableScreenCharArray *line = [self lineWithText:@"é \U0001F44D\U0001F3FD x" modify:nil bidi:nil];
    [self assertDescription:[self describeLine:line bidi:nil] equals:
                                @"real \"é\"\n"
                                @"  run {0, 2} CTForegroundColor=cgcolor(1.000,1.000) NSFont=font(Menlo-Regular 11.0) NSLigature=0 NSParagraphStyle=NSMutableParagraphStyle NSStrikethrough=0 NSUnderline=0 NSWritingDirection=(2) iTermAntiAliasAttribute=1 iTermBoldAttribute=0 iTermDrawInCellIndexAttribute=[0,0] iTermFaintAttribute=0 iTermFakeBoldAttribute=0 iTermFakeItalicAttribute=0 iTermHasUnderlineColorAttribute=0 iTermIsBoxDrawingAttribute=0 iTermMetalFontIDAttribute=idOfNSFont iTermOverlineAttribute=0 iTermSourceCellIndexAttribute=[0,0] iTermSourceColumnsAttribute={0, 1} iTermUnderlineColorAttribute=(0,0,0,0)\n"
                                @"real \"👍🏽\"\n"
                                @"  run {0, 4} CTForegroundColor=cgcolor(1.000,1.000) NSFont=font(Menlo-Regular 11.0) NSLigature=0 NSParagraphStyle=NSMutableParagraphStyle NSStrikethrough=0 NSUnderline=0 NSWritingDirection=(2) iTermAntiAliasAttribute=1 iTermBoldAttribute=0 iTermDrawInCellIndexAttribute=[2,2,2,2] iTermFaintAttribute=0 iTermFakeBoldAttribute=0 iTermFakeItalicAttribute=0 iTermHasUnderlineColorAttribute=0 iTermIsBoxDrawingAttribute=0 iTermMetalFontIDAttribute=idOfNSFont iTermOverlineAttribute=0 iTermSourceCellIndexAttribute=[2,2,2,2] iTermSourceColumnsAttribute={2, 2} iTermUnderlineColorAttribute=(0,0,0,0)\n"
                                @"cheap \"x\" CTForegroundColor=cgcolor(1.000,1.000) NSFont=font(Menlo-Regular 11.0) NSLigature=0 NSParagraphStyle=NSMutableParagraphStyle NSStrikethrough=0 NSUnderline=0 NSWritingDirection=(2) iTermAntiAliasAttribute=1 iTermBoldAttribute=0 iTermDrawInCellIndexAttribute=[5] iTermFaintAttribute=0 iTermFakeBoldAttribute=0 iTermFakeItalicAttribute=0 iTermHasUnderlineColorAttribute=0 iTermIsBoxDrawingAttribute=0 iTermMetalFontIDAttribute=idOfNSFont iTermOverlineAttribute=0 iTermSourceCellIndexAttribute=[5] iTermSourceColumnsAttribute={5, 1} iTermUnderlineColorAttribute=(0,0,0,0)"];
}

#pragma mark iTermMutableAttributedStringBuilder

- (iTermMutableAttributedStringBuilder *)newMutableBuilder {
    iTermMutableAttributedStringBuilder *builder =
        [[iTermMutableAttributedStringBuilder alloc] initWithPreferSpeedToFullLigatureSupport:YES
                                                                          lowFiCombiningMarks:NO];
    builder.zippy = YES;
    return builder;
}

// One run of real text: a single attribute run covering the whole string with the base
// attributes plus the source columns and both cell index blobs.
- (void)testMutableBuilderSingleRealRun {
    iTermMutableAttributedStringBuilder *builder = [self newMutableBuilder];
    builder.startColumn = 3;
    [builder setAttributes:@{ @"color": @"red" }];
    [builder appendString:@"क्" rtl:NO sourceCell:3 drawInCell:3];
    [builder appendString:@"या" rtl:NO sourceCell:4 drawInCell:4];
    builder.endColumn = 5;
    [self assertDescription:DescribeString(builder.attributedString) equals:
                                @"real \"क्या\"\n"
                                @"  run {0, 4} color=red iTermDrawInCellIndexAttribute=[3,3,4,4] iTermSourceCellIndexAttribute=[3,3,4,4] iTermSourceColumnsAttribute={3, 2}"];
}

- (void)testZippyRTLShaping {
    for (NSString *text in @[ @"سلام", @"éЖ", @"éЖسلام" ]) {
        iTermMutableAttributedStringBuilder *builder = [self newMutableBuilder];
        [builder setAttributes:@{}];
        for (int i = 0; i < (int)text.length; i++) {
            unichar code = [text characterAtIndex:i];
            [builder appendCharacter:code rtl:(code >= 0x0600 && code <= 0x06ff) sourceCell:i drawInCell:i];
        }
        builder.endColumn = text.length;
        id result = builder.attributedString;
        if ([text isEqualToString:@"éЖ"]) {
            XCTAssertTrue([result isKindOfClass:[iTermCheapAttributedString class]]);
        } else {
            XCTAssertTrue([result isKindOfClass:[NSAttributedString class]], @"%@", text);
            XCTAssertEqualObjects([NSAttributedString castFrom:result].string, text);
        }
    }
}

// ASCII appended character by character makes a cheap string carrying the same attributes.
- (void)testMutableBuilderCheapString {
    iTermMutableAttributedStringBuilder *builder = [self newMutableBuilder];
    builder.startColumn = 7;
    [builder setAttributes:@{ @"color": @"red" }];
    [builder appendCharacter:'x' rtl:NO sourceCell:7 drawInCell:7];
    [builder appendCharacter:'y' rtl:NO sourceCell:8 drawInCell:8];
    builder.endColumn = 9;
    [self assertDescription:DescribeString(builder.attributedString) equals:
                                @"cheap \"xy\" color=red iTermDrawInCellIndexAttribute=[7,8] iTermSourceCellIndexAttribute=[7,8] iTermSourceColumnsAttribute={7, 2}"];
}

// An attribute change after real text makes a second run; both runs carry the source columns
// and the cell indexes for the whole string.
- (void)testMutableBuilderTwoRealRuns {
    iTermMutableAttributedStringBuilder *builder = [self newMutableBuilder];
    builder.startColumn = 0;
    [builder setAttributes:@{ @"color": @"red" }];
    [builder appendString:@"क्" rtl:NO sourceCell:0 drawInCell:0];
    [builder setAttributes:@{ @"color": @"green" }];
    [builder appendString:@"या" rtl:NO sourceCell:1 drawInCell:1];
    builder.endColumn = 2;
    [self assertDescription:DescribeString(builder.attributedString) equals:
                                @"real \"क्या\"\n"
                                @"  run {0, 2} color=red iTermDrawInCellIndexAttribute=[0,0,1,1] iTermSourceCellIndexAttribute=[0,0,1,1] iTermSourceColumnsAttribute={0, 2}\n"
                                @"  run {2, 2} color=green iTermDrawInCellIndexAttribute=[0,0,1,1] iTermSourceCellIndexAttribute=[0,0,1,1] iTermSourceColumnsAttribute={0, 2}"];
}

// An attribute change after cheap-eligible characters converts the string to a real one with
// two runs.
- (void)testMutableBuilderCheapThenAttributeChange {
    iTermMutableAttributedStringBuilder *builder = [self newMutableBuilder];
    builder.startColumn = 0;
    [builder setAttributes:@{ @"color": @"red" }];
    [builder appendCharacter:'a' rtl:NO sourceCell:0 drawInCell:0];
    [builder setAttributes:@{ @"color": @"green" }];
    [builder appendCharacter:'b' rtl:NO sourceCell:1 drawInCell:1];
    builder.endColumn = 2;
    [self assertDescription:DescribeString(builder.attributedString) equals:
                                @"real \"ab\"\n"
                                @"  run {0, 1} color=red iTermDrawInCellIndexAttribute=[0,1] iTermSourceCellIndexAttribute=[0,1] iTermSourceColumnsAttribute={0, 2}\n"
                                @"  run {1, 1} color=green iTermDrawInCellIndexAttribute=[0,1] iTermSourceCellIndexAttribute=[0,1] iTermSourceColumnsAttribute={0, 2}"];
}

// Explicit direction controls mark right-to-left and left-to-right ranges.
- (void)testMutableBuilderExplicitDirectionControls {
    iTermMutableAttributedStringBuilder *builder = [self newMutableBuilder];
    [builder enableExplicitDirectionControls];
    builder.startColumn = 0;
    [builder setAttributes:@{ @"color": @"red" }];
    [builder appendString:@"سل" rtl:YES sourceCell:0 drawInCell:1];
    [builder appendString:@"ab" rtl:NO sourceCell:2 drawInCell:2];
    builder.endColumn = 3;
    [self assertDescription:DescribeString(builder.attributedString) equals:
                                @"real \"سلab\"\n"
                                @"  run {0, 2} NSWritingDirection=(3) color=red iTermDrawInCellIndexAttribute=[1,1,2,2] iTermSourceCellIndexAttribute=[0,0,2,2] iTermSourceColumnsAttribute={0, 3}\n"
                                @"  run {2, 2} NSWritingDirection=(2) color=red iTermDrawInCellIndexAttribute=[1,1,2,2] iTermSourceCellIndexAttribute=[0,0,2,2] iTermSourceColumnsAttribute={0, 3}"];
}

// A builder reset for reuse produces exactly what a new builder would, and doesn't change the
// strings it returned before the reset (a cheap string shares the builder's character buffer).
- (void)testMutableBuilderResetMatchesNewBuilder {
    iTermMutableAttributedStringBuilder *reused = [self newMutableBuilder];
    NSMutableArray<NSString *> *before = [NSMutableArray array];
    NSMutableArray<id<iTermAttributedString>> *returned = [NSMutableArray array];
    NSMutableArray<NSString *> *fromReused = [NSMutableArray array];
    NSMutableArray<NSString *> *fromNew = [NSMutableArray array];
    NSArray<void (^)(iTermMutableAttributedStringBuilder *)> *scripts = @[
        // A cheap string.
        ^(iTermMutableAttributedStringBuilder *b) {
            b.startColumn = 7;
            [b setAttributes:@{ @"color": @"red" }];
            [b appendCharacter:'x' rtl:NO sourceCell:7 drawInCell:7];
            [b appendCharacter:'y' rtl:NO sourceCell:8 drawInCell:8];
            b.endColumn = 9;
        },
        // Explicit direction controls and two attribute runs.
        ^(iTermMutableAttributedStringBuilder *b) {
            [b enableExplicitDirectionControls];
            b.startColumn = 0;
            [b setAttributes:@{ @"color": @"red" }];
            [b appendString:@"سل" rtl:YES sourceCell:0 drawInCell:1];
            [b setAttributes:@{ @"color": @"green" }];
            [b appendString:@"ab" rtl:NO sourceCell:2 drawInCell:2];
            b.endColumn = 3;
        },
        // A real string with one run, after a builder that had direction controls.
        ^(iTermMutableAttributedStringBuilder *b) {
            b.startColumn = 3;
            [b setAttributes:@{ @"color": @"blue" }];
            [b appendString:@"क्" rtl:NO sourceCell:3 drawInCell:3];
            [b appendString:@"या" rtl:NO sourceCell:4 drawInCell:4];
            b.endColumn = 5;
        },
        // Cheap-eligible characters, then an attribute change.
        ^(iTermMutableAttributedStringBuilder *b) {
            b.startColumn = 0;
            [b setAttributes:@{ @"color": @"red" }];
            [b appendCharacter:'a' rtl:NO sourceCell:0 drawInCell:0];
            [b setAttributes:@{ @"color": @"green" }];
            [b appendCharacter:'b' rtl:NO sourceCell:1 drawInCell:1];
            b.endColumn = 2;
        },
        // Another cheap string, after a real one.
        ^(iTermMutableAttributedStringBuilder *b) {
            b.startColumn = 9;
            [b setAttributes:@{ @"color": @"red" }];
            [b appendCharacter:'z' rtl:NO sourceCell:9 drawInCell:9];
            b.endColumn = 10;
        },
    ];
    for (void (^script)(iTermMutableAttributedStringBuilder *) in scripts) {
        [reused reset];
        reused.zippy = YES;
        script(reused);
        id<iTermAttributedString> string = reused.attributedString;
        [returned addObject:string];
        [before addObject:DescribeString(string)];
        [fromReused addObject:DescribeString(string)];

        iTermMutableAttributedStringBuilder *fresh = [self newMutableBuilder];
        script(fresh);
        [fromNew addObject:DescribeString(fresh.attributedString)];
    }
    XCTAssertEqualObjects(fromReused, fromNew);
    for (NSUInteger i = 0; i < returned.count; i++) {
        XCTAssertEqualObjects(DescribeString(returned[i]), before[i], @"string %@ changed after the builder was reused", @(i));
    }
}

#pragma mark - iTermAttributedStringBuilderDelegate

- (BOOL)useSelectedTextColor {
    return NO;
}

- (NSColor *)unprocessedColorForBackgroundRun:(const iTermBackgroundColorRun *)run
                               enableBlending:(BOOL)enableBlending {
    return [NSColor blackColor];
}

- (NSColor *)colorForCode:(int)theIndex
                    green:(int)green
                     blue:(int)blue
                colorMode:(ColorMode)theMode
                     bold:(BOOL)isBold
                    faint:(BOOL)isFaint
             isBackground:(BOOL)isBackground {
    if (isBackground) {
        return [NSColor blackColor];
    }
    if (theMode == ColorModeNormal && theIndex == 1) {
        return [NSColor redColor];
    }
    if (theMode == ColorModeNormal && theIndex == 2) {
        return [NSColor greenColor];
    }
    return [NSColor whiteColor];
}

@end
