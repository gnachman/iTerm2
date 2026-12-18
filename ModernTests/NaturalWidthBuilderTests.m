//
//  NaturalWidthBuilderTests.m
//  ModernTests
//
//  The attributed-string builder computes a row's natural-width geometry with its own fonts, so
//  both renderers lay a row out identically, and with that geometry it gives the legacy renderer
//  each character's drawn x position.
//
//  Objective-C rather than Swift for the same reason as AttributedStringBuilderSpacingMarkTests.m.
//

#import <XCTest/XCTest.h>
#import <AppKit/AppKit.h>

#import "CVector.h"
#import "ScreenChar.h"
#import "ScreenCharArray.h"
#import "iTermAttributedStringBuilder.h"
#import "iTermBackgroundColorRun.h"
#import "iTermColorMap.h"
#import "iTermMutableAttributedStringBuilder.h"
#import "NSObject+iTerm.h"
#import "PTYFontInfo.h"

// Swift classes ModernTests cannot see through iTerm2SharedARC-Swift.h; declare just what these
// tests use.
@interface iTermFontTable : NSObject
- (instancetype)initWithAscii:(PTYFontInfo *)ascii nonAscii:(PTYFontInfo *)nonAscii browserZoom:(CGFloat)browserZoom;
@end

@interface iTermColumnGeometry : NSObject
@property (nonatomic, readonly) int width;
- (CGFloat)xForColumn:(int)column;
@end

@interface iTermNaturalWidthGeometryCache : NSObject
@end

@interface iTermComplexShapingDetector : NSObject
+ (NSRange)rangeOfCellsNeedingShapingInLine:(const screen_char_t *)line width:(int)width;
@end

@interface NaturalWidthBuilderTests : XCTestCase<iTermAttributedStringBuilderDelegate>
@end

static const CGFloat kCellWidth = 7;

@implementation NaturalWidthBuilderTests {
    iTermAttributedStringBuilderStats _stats;
}

- (iTermAttributedStringBuilder *)builder {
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
    [self configureBuilder:builder fontTable:[[iTermFontTable alloc] init] blinkAllowed:NO blinkingItemsVisible:YES];
    return builder;
}

- (void)configureBuilder:(iTermAttributedStringBuilder *)builder
               fontTable:(iTermFontTable *)fontTable
            blinkAllowed:(BOOL)blinkAllowed
    blinkingItemsVisible:(BOOL)blinkingItemsVisible {
    iTermColorMap *colorMap = [[iTermColorMap alloc] init];
    [colorMap setColor:[NSColor whiteColor] forKey:kColorMapForeground];
    [colorMap setColor:[NSColor blackColor] forKey:kColorMapBackground];
    [builder setColorMap:colorMap
            reverseVideo:NO
         minimumContrast:0
                   zippy:YES
 asciiLigaturesAvailable:NO
          asciiLigatures:NO
preferSpeedToFullLigatureSupport:YES
     lowFiCombiningMarks:NO
                cellSize:NSMakeSize(kCellWidth, 14)
    blinkingItemsVisible:blinkingItemsVisible
            blinkAllowed:blinkAllowed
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
}

static MutableScreenCharArray *Line(NSString *text) {
    screen_char_t line[iTermStringToScreenCharsCapacity(32)] = { 0 };
    screen_char_t fg = { 0 };
    screen_char_t bg = { 0 };
    int width = 0;
    BOOL foundDwc = NO;
    BOOL rtlFound = NO;
    StringToScreenChars(text, line, fg, bg, &width, NO, NULL, &foundDwc, iTermUnicodeNormalizationNone, 9, NO, iTermDefaultJoinCrossCellSpacingMarks(), &rtlFound);
    screen_char_t continuation = { 0 };
    return [[[ScreenCharArray alloc] initWithCopyOfLine:line
                                                 length:width
                                           continuation:continuation] mutableCopy];
}

- (iTermColumnGeometry *)geometryForLine:(MutableScreenCharArray *)msca
                                 builder:(iTermAttributedStringBuilder *)builder {
    const NSRange range = [iTermComplexShapingDetector rangeOfCellsNeedingShapingInLine:msca.line width:msca.length];
    return [builder naturalWidthGeometryForLine:msca.line
                                          width:msca.length
                                   complexRange:range
                             externalAttributes:nil];
}

- (void)testRowWithoutComplexScriptHasNoGeometry {
    MutableScreenCharArray *msca = Line(@"ls -la");
    XCTAssertNil([self geometryForLine:msca builder:[self builder]]);
}

// "ab पूरब cd": the word starts at its own cell, 3, and र (column 4) is drawn where the font puts
// it rather than at the start of its cell.
- (void)testBuilderComputesGeometryForComplexScriptRow {
    MutableScreenCharArray *msca = Line(@"ab पूरब cd");
    iTermColumnGeometry *geometry = [self geometryForLine:msca builder:[self builder]];
    XCTAssertNotNil(geometry);
    XCTAssertEqual(geometry.width, msca.length);
    XCTAssertEqualWithAccuracy([geometry xForColumn:3], 3 * kCellWidth, 0.001);
    XCTAssertNotEqualWithAccuracy([geometry xForColumn:4], 4 * kCellWidth, 0.01,
                                  @"र is drawn where the font puts it");
    XCTAssertEqualWithAccuracy([geometry xForColumn:6], 6 * kCellWidth, 0.001,
                               @"the word's spare room is its last column's");
}

// साकिनो's characters are one UTF-16 unit each, so zippy drawing gives it a cheap string. The
// font has no Devanagari, so both renderers shape that string with Core Text, and the word must be
// laid out too: क (column 5) is drawn where the font puts it.
- (void)testWordInCheapStringIsLaidOut {
    MutableScreenCharArray *msca = Line(@"ab साकिनो cd");
    XCTAssertEqual(msca.length, 12, @"a, b, space, स, ा, क, ि, न, ो, space, c, d");
    iTermColumnGeometry *geometry = [self geometryForLine:msca builder:[self builder]];
    XCTAssertNotNil(geometry);
    XCTAssertEqualWithAccuracy([geometry xForColumn:3], 3 * kCellWidth, 0.001);
    XCTAssertNotEqualWithAccuracy([geometry xForColumn:5], 5 * kCellWidth, 0.01,
                                  @"क is drawn where the font puts it");
    XCTAssertEqualWithAccuracy([geometry xForColumn:9], 9 * kCellWidth, 0.001,
                               @"the word's spare room is its last column's");
}

// With a font that has every glyph, the renderers draw a cheap string one glyph per cell without
// shaping it, so its word stays on the grid.
- (void)testCheapStringDrawnPerCellIsNotLaidOut {
    NSFont *font = [NSFont fontWithName:@"Devanagari Sangam MN" size:12];
    if (!font) {
        XCTSkip(@"No Devanagari font");
    }
    MutableScreenCharArray *msca = Line(@"ab साकिनो cd");
    iTermAttributedStringBuilder *builder = [self builder];
    PTYFontInfo *fontInfo = [PTYFontInfo fontInfoWithFont:font];
    [self configureBuilder:builder
                 fontTable:[[iTermFontTable alloc] initWithAscii:fontInfo nonAscii:nil browserZoom:1]
              blinkAllowed:NO
      blinkingItemsVisible:YES];
    XCTAssertNil([self geometryForLine:msca builder:builder]);
}

// With a cache, the same row content is laid out once: the second call returns the first result.
- (void)testCachedGeometryIsReused {
    iTermAttributedStringBuilder *builder = [self builder];
    builder.naturalWidthGeometryCache = [[iTermNaturalWidthGeometryCache alloc] init];
    iTermColumnGeometry *first = [self geometryForLine:Line(@"ab पूरब cd") builder:builder];
    iTermColumnGeometry *second = [self geometryForLine:Line(@"ab पूरब cd") builder:builder];
    XCTAssertNotNil(first);
    XCTAssertTrue(first == second);
    iTermColumnGeometry *other = [self geometryForLine:Line(@"ab पूरा cd") builder:builder];
    XCTAssertTrue(other != first);
}

// The blink phase doesn't change the key of a row without blinking text, so it isn't laid out again
// on every blink.
- (void)testBlinkPhaseDoesNotAffectRowsWithoutBlinkingText {
    iTermAttributedStringBuilder *builder = [self builder];
    builder.naturalWidthGeometryCache = [[iTermNaturalWidthGeometryCache alloc] init];
    iTermFontTable *fontTable = builder.fontTable;
    [self configureBuilder:builder fontTable:fontTable blinkAllowed:YES blinkingItemsVisible:YES];
    iTermColumnGeometry *visible = [self geometryForLine:Line(@"ab पूरब cd") builder:builder];
    [self configureBuilder:builder fontTable:fontTable blinkAllowed:YES blinkingItemsVisible:NO];
    iTermColumnGeometry *hidden = [self geometryForLine:Line(@"ab पूरब cd") builder:builder];
    XCTAssertNotNil(visible);
    XCTAssertTrue(visible == hidden);
}

// Blinking text that is hidden isn't drawn, so its row is laid out separately for each phase.
- (void)testBlinkPhaseAffectsRowsWithBlinkingText {
    iTermAttributedStringBuilder *builder = [self builder];
    builder.naturalWidthGeometryCache = [[iTermNaturalWidthGeometryCache alloc] init];
    iTermFontTable *fontTable = builder.fontTable;
    MutableScreenCharArray *msca = Line(@"ab पूरब cd");
    for (int i = 3; i <= 5; i++) {
        msca.mutableLine[i].blink = 1;
    }
    [self configureBuilder:builder fontTable:fontTable blinkAllowed:YES blinkingItemsVisible:YES];
    iTermColumnGeometry *visible = [self geometryForLine:msca builder:builder];
    [self configureBuilder:builder fontTable:fontTable blinkAllowed:YES blinkingItemsVisible:NO];
    iTermColumnGeometry *hidden = [self geometryForLine:msca builder:builder];
    [self configureBuilder:builder fontTable:fontTable blinkAllowed:YES blinkingItemsVisible:YES];
    iTermColumnGeometry *visibleAgain = [self geometryForLine:msca builder:builder];
    XCTAssertNotNil(visible);
    XCTAssertNil(hidden, @"with the word hidden there's nothing to lay out");
    XCTAssertTrue(visibleAgain == visible, @"each phase keeps its own entry");
}

// With the geometry, each character's position is where its column is drawn, and without it,
// where its cell is.
- (void)testPositionsFollowTheGeometry {
    MutableScreenCharArray *msca = Line(@"ab पूरब cd");
    iTermAttributedStringBuilder *builder = [self builder];
    iTermColumnGeometry *geometry = [self geometryForLine:msca builder:builder];
    XCTAssertNotNil(geometry);
    const int width = msca.length;
    for (int pass = 0; pass < 2; pass++) {
        iTermColumnGeometry *passGeometry = pass == 0 ? nil : geometry;
        iTermBackgroundColorRun run = {
            .modelRange = NSMakeRange(0, width),
            .visualRange = NSMakeRange(0, width),
            .bgColor = ALTSEM_DEFAULT,
            .bgColorMode = ColorModeAlternate,
        };
        CTVector(CGFloat) positions;
        CTVectorCreate(&positions, width);
        NSArray<id<iTermAttributedString>> *strings =
            [builder attributedStringsForLine:msca.line
                                     bidiInfo:nil
                           externalAttributes:nil
                                        range:NSMakeRange(0, width)
                              hasSelectedText:NO
                              selectedIndexes:nil
                              backgroundColor:nil
                               forceTextColor:nil
                                     colorRun:&run
                                  findMatches:nil
                              underlinedRange:NSMakeRange(0, 0)
                                    positions:&positions
                               columnGeometry:passGeometry];
        // Walk the strings' characters alongside the positions vector, which has one entry per
        // character of every string in order, and check the word's characters.
        NSUInteger offset = 0;
        int checked = 0;
        for (id<iTermAttributedString> string in strings) {
            NSAttributedString *attributed = iTermAttributedStringAsNSAttributedString(string);
            NSData *drawInCellData = [attributed attribute:iTermDrawInCellIndexAttribute atIndex:0 effectiveRange:nil];
            const int *drawInCell = (const int *)drawInCellData.bytes;
            for (NSUInteger i = 0; i < attributed.length; i++) {
                const int cell = drawInCell[i];
                if (cell >= 3 && cell <= 5) {
                    const CGFloat expected = passGeometry ? [geometry xForColumn:cell] : cell * kCellWidth;
                    XCTAssertEqualWithAccuracy(CTVectorGet(&positions, offset + i), expected, 0.001,
                                               @"pass %d cell %d", pass, cell);
                    checked++;
                }
            }
            offset += attributed.length;
        }
        XCTAssertGreaterThan(checked, 0);
        CTVectorDestroy(&positions);
    }
}

// An underlined word wider than its cell is underlined to where its column ends, not one cell.
- (void)testUnderlineWidthFollowsTheGeometry {
    MutableScreenCharArray *msca = Line(@"मैं x");
    msca.mutableLine[0].underline = 1;
    iTermAttributedStringBuilder *builder = [self builder];
    // A font in which मैं is wider than these tests' cells.
    PTYFontInfo *fontInfo = [PTYFontInfo fontInfoWithFont:[NSFont fontWithName:@"Menlo" size:13]];
    [self configureBuilder:builder
                 fontTable:[[iTermFontTable alloc] initWithAscii:fontInfo nonAscii:nil browserZoom:1]
              blinkAllowed:NO
      blinkingItemsVisible:YES];
    iTermColumnGeometry *geometry = [self geometryForLine:msca builder:builder];
    XCTAssertNotNil(geometry);
    XCTAssertGreaterThan([geometry xForColumn:1], kCellWidth, @"precondition: मैं is wider than a cell");
    for (int pass = 0; pass < 2; pass++) {
        iTermColumnGeometry *passGeometry = pass == 0 ? nil : geometry;
        NSAttributedString *underlined = [self underlinedStringInLine:msca builder:builder geometry:passGeometry];
        XCTAssertNotNil(underlined, @"pass %d", pass);
        XCTAssertEqualObjects([underlined attribute:iTermUnderlineLengthAttribute atIndex:0 effectiveRange:nil], @1);
        NSNumber *widthInPoints = [underlined attribute:iTermUnderlineWidthAttribute atIndex:0 effectiveRange:nil];
        if (passGeometry) {
            XCTAssertEqualWithAccuracy(widthInPoints.doubleValue, [geometry xForColumn:1], 0.001);
        } else {
            XCTAssertNil(widthInPoints, @"without a geometry the cell count is enough");
        }
    }
}

// A spacing vowel sign has its own cell, which the underline must reach even without a geometry.
- (void)testUnderlineLengthIncludesSpacingMarkCell {
    MutableScreenCharArray *msca = Line(@"का x");
    XCTAssertEqual(msca.length, 4);
    XCTAssertTrue(msca.line[1].complexChar && ComplexCharCodeIsSpacingCombiningMark(msca.line[1].code),
                  @"precondition: the vowel sign has its own cell");
    msca.mutableLine[0].underline = 1;
    msca.mutableLine[1].underline = 1;
    NSAttributedString *underlined = [self underlinedStringInLine:msca builder:[self builder] geometry:nil];
    XCTAssertNotNil(underlined);
    XCTAssertEqualObjects([underlined attribute:iTermUnderlineLengthAttribute atIndex:0 effectiveRange:nil], @2);
}

// The last underlined attributed string the builder makes for `msca`.
- (NSAttributedString *)underlinedStringInLine:(MutableScreenCharArray *)msca
                                       builder:(iTermAttributedStringBuilder *)builder
                                      geometry:(iTermColumnGeometry *)geometry {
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
        [builder attributedStringsForLine:msca.line
                                 bidiInfo:nil
                       externalAttributes:nil
                                    range:NSMakeRange(0, width)
                          hasSelectedText:NO
                          selectedIndexes:nil
                          backgroundColor:nil
                           forceTextColor:nil
                                 colorRun:&run
                              findMatches:nil
                          underlinedRange:NSMakeRange(0, 0)
                                positions:&positions
                           columnGeometry:geometry];
    CTVectorDestroy(&positions);
    NSAttributedString *underlined = nil;
    for (id<iTermAttributedString> string in strings) {
        NSAttributedString *attributed = iTermAttributedStringAsNSAttributedString(string);
        if ([attributed attribute:iTermUnderlineLengthAttribute atIndex:0 effectiveRange:nil]) {
            underlined = attributed;
        }
    }
    return underlined;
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
    return isBackground ? [NSColor blackColor] : [NSColor whiteColor];
}

@end
