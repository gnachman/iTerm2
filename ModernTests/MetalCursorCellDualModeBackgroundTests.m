//
//  MetalCursorCellDualModeBackgroundTests.m
//  ModernTests
//
//  A cell can have a dual-mode background: one color for light mode and one for dark mode, kept
//  in its external attribute, while the cell itself holds the light color with the color mode
//  set to external. The GPU renderer draws cell backgrounds in the variant for the current
//  appearance, and the background it computes for the cell under the cursor (which decides the
//  password key image, HDR text under the cursor and the color a fading block cursor's glyph is
//  antialiased against) must use the same variant.
//

#import <XCTest/XCTest.h>

#import "iTermExternalAttributeIndex.h"
#import "ScreenChar.h"

// Declared in iTermMetalPerFrameState.h, which needs headers this target does not see.
screen_char_t iTermMetalCellWithResolvedBackground(screen_char_t c,
                                                   iTermExternalAttribute *_Nullable ea,
                                                   BOOL darkMode);

@interface MetalCursorCellDualModeBackgroundTests : XCTestCase
@end

@implementation MetalCursorCellDualModeBackgroundTests

static VT100TerminalColorValue Color24(int r, int g, int b) {
    VT100TerminalColorValue value;
    memset(&value, 0, sizeof(value));
    value.red = r;
    value.green = g;
    value.blue = b;
    value.mode = ColorMode24bit;
    return value;
}

// A cell holding the light variant, white, with a dark variant of dark blue.
- (screen_char_t)cellWithDualModeBackground:(iTermExternalAttribute **)eaOut {
    iTermDualModeColor dual;
    memset(&dual, 0, sizeof(dual));
    dual.valid = YES;
    dual.light = Color24(255, 255, 255);
    dual.dark = Color24(0, 0, 64);
    iTermDualModeColor none;
    memset(&none, 0, sizeof(none));
    *eaOut = [iTermExternalAttribute attributeHavingUnderlineColor:NO
                                                    underlineColor:(VT100TerminalColorValue){0}
                                                               url:nil
                                                       blockIDList:nil
                                                       controlCode:nil
                                                dualModeForeground:none
                                                dualModeBackground:dual];
    screen_char_t c;
    memset(&c, 0, sizeof(c));
    c.code = 'x';
    c.backgroundColor = 255;
    c.bgGreen = 255;
    c.bgBlue = 255;
    c.backgroundColorMode = ColorModeExternal;
    return c;
}

- (void)testDarkModeUsesTheDarkVariant {
    iTermExternalAttribute *ea = nil;
    const screen_char_t c = [self cellWithDualModeBackground:&ea];
    XCTAssertNotNil(ea);
    const screen_char_t resolved = iTermMetalCellWithResolvedBackground(c, ea, YES);
    XCTAssertEqual((int)resolved.backgroundColorMode, (int)ColorMode24bit);
    XCTAssertEqual((int)resolved.backgroundColor, (int)0);
    XCTAssertEqual((int)resolved.bgGreen, (int)0);
    XCTAssertEqual((int)resolved.bgBlue, (int)64);
    XCTAssertEqual((int)resolved.code, (int)'x');
}

- (void)testLightModeUsesTheLightVariant {
    iTermExternalAttribute *ea = nil;
    const screen_char_t c = [self cellWithDualModeBackground:&ea];
    const screen_char_t resolved = iTermMetalCellWithResolvedBackground(c, ea, NO);
    XCTAssertEqual((int)resolved.backgroundColorMode, (int)ColorMode24bit);
    XCTAssertEqual((int)resolved.backgroundColor, (int)255);
    XCTAssertEqual((int)resolved.bgGreen, (int)255);
    XCTAssertEqual((int)resolved.bgBlue, (int)255);
}

// A cell without a dual-mode background is left as it is.
- (void)testOrdinaryCellIsUnchanged {
    screen_char_t c;
    memset(&c, 0, sizeof(c));
    c.backgroundColor = 4;
    c.backgroundColorMode = ColorModeNormal;
    const screen_char_t resolved = iTermMetalCellWithResolvedBackground(c, nil, YES);
    XCTAssertEqual((int)resolved.backgroundColor, (int)4);
    XCTAssertEqual((int)resolved.backgroundColorMode, (int)ColorModeNormal);
}

@end
