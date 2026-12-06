//
//  KittyPlaceholderLegacyRangeTests.m
//  ModernTests
//
//  The legacy renderer builds the attributed strings of a line for a range of its columns,
//  which may start in the middle of a run of kitty Unicode placeholder cells when only part of
//  the line is redrawn. A bare placeholder cell takes its image row and column from the cells
//  before it in its run, so a range starting inside a run must resolve its cells as the whole
//  line would: the third cell of a run that starts at row 0, column 0 shows column 2.
//
//  This is Objective-C because reading the builder's output needs
//  iTermMutableAttributedStringBuilder.h (see AttributedStringBuilderSpacingMarkTests.m).
//

#import <XCTest/XCTest.h>
#import <AppKit/AppKit.h>

// iTermAttributedStringBuilder.h mixes pointers with and without nullability annotations. The
// app's targets turn that warning off; this target does not.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wnullability-completeness"
#import "CVector.h"
#import "ScreenChar.h"
#import "iTermAttributedStringBuilder.h"
#import "iTermBackgroundColorRun.h"
#import "iTermColorMap.h"
#import "iTermMutableAttributedStringBuilder.h"
#import "iTermTextDrawingHelper.h"
#pragma clang diagnostic pop

// A Swift class that ModernTests cannot import through iTerm2SharedARC-Swift.h.
@interface iTermFontTable : NSObject
@end

@interface KittyPlaceholderLegacyRangeTests : XCTestCase<iTermAttributedStringBuilderDelegate>
@end

@implementation KittyPlaceholderLegacyRangeTests {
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
                   zippy:NO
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

static NSDictionary *AttributesOfString(id<iTermAttributedString> string) {
    iTermCheapAttributedString *cheap = [iTermCheapAttributedString castFrom:string];
    if (cheap) {
        return cheap.attributes;
    }
    return [(NSAttributedString *)string attributesAtIndex:0 effectiveRange:nil];
}

- (void)testRangeStartingInsideARunResolvesItsCellsAsTheWholeLineWould {
    // Four placeholder cells of image 5: the first gives row 0 and column 0, the rest are bare.
    NSString *text = @"\U0010EEEE̅̅\U0010EEEE\U0010EEEE\U0010EEEE";
    screen_char_t line[iTermStringToScreenCharsCapacity(16)] = { 0 };
    screen_char_t fg = { 0 };
    screen_char_t bg = { 0 };
    int width = 0;
    StringToScreenChars(text, line, fg, bg, &width, NO, NULL, NULL, iTermUnicodeNormalizationNone, 9, NO, NULL);
    XCTAssertEqual(width, 4);
    for (int i = 0; i < width; i++) {
        line[i].foregroundColorMode = ColorModeNormal;
        line[i].foregroundColor = 5;
    }
    iTermBackgroundColorRun run = {
        .modelRange = NSMakeRange(0, width),
        .visualRange = NSMakeRange(0, width),
        .bgColor = ALTSEM_DEFAULT,
        .bgColorMode = ColorModeAlternate,
    };
    CTVector(CGFloat) positions;
    CTVectorCreate(&positions, width);
    NSArray<id<iTermAttributedString>> *strings =
        [[self builder] attributedStringsForLine:line
                                        bidiInfo:nil
                              externalAttributes:nil
                                           range:NSMakeRange(2, 2)
                                 hasSelectedText:NO
                                 backgroundColor:[NSColor blackColor]
                                  forceTextColor:nil
                                        colorRun:&run
                                     findMatches:nil
                                 underlinedRange:NSMakeRange(0, 0)
                                       positions:&positions];
    CTVectorDestroy(&positions);
    NSMutableArray *columns = [NSMutableArray array];
    for (id<iTermAttributedString> string in strings) {
        NSDictionary *attributes = AttributesOfString(string);
        XCTAssertEqualObjects(attributes[iTermKittyImageRowAttribute], @0);
        XCTAssertEqualObjects(attributes[iTermKittyImageIDAttribute], @5);
        [columns addObject:attributes[iTermKittyImageColumnAttribute] ?: [NSNull null]];
    }
    XCTAssertEqualObjects(columns, (@[ @2, @3 ]));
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
