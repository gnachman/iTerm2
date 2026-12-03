//
//  KittyUnicodePlaceholderDiacriticPositionTests.m
//  ModernTests
//
//  How a kitty Unicode placeholder cell's combining characters are read, as kitty 0.51.1's
//  screen_render_line_graphics reads them: the first combining character after U+10EEEE gives
//  the row, the second the column and the third the most significant byte of the image id. A
//  combining character that is not one of kitty's diacritics leaves its position not given
//  (-1 here) and still takes that position.
//

#import <XCTest/XCTest.h>

#import "NSStringITerm.h"
#import "VT100GridTypes.h"

@interface KittyUnicodePlaceholderDiacriticPositionTests : XCTestCase
@end

@implementation KittyUnicodePlaceholderDiacriticPositionTests

- (NSString *)placeholderWithCombiningCharacters:(NSArray<NSNumber *> *)characters {
    // U+10EEEE as a surrogate pair, then the combining characters, all in the BMP.
    NSMutableString *string = [NSMutableString stringWithFormat:@"%C%C", (unichar)0xDBFB, (unichar)0xDEEE];
    for (NSNumber *character in characters) {
        [string appendFormat:@"%C", (unichar)character.unsignedIntValue];
    }
    return string;
}

// U+0301 is not a diacritic, so the row is not given; U+030D, the diacritic for 1, is in the
// column's position and U+0305, the diacritic for 0, in the image id byte's.
- (void)testANonDiacriticTakesThePositionItIsIn {
    NSString *string = [self placeholderWithCombiningCharacters:@[ @0x0301, @0x030D, @0x0305 ]];
    VT100GridCoord coord = VT100GridCoordMake(-2, -2);
    int msb = -2;
    XCTAssertTrue([string parseKittyUnicodePlaceholder:&coord imageMSB:&msb]);
    XCTAssertEqual(coord.y, -1);
    XCTAssertEqual(coord.x, 1);
    XCTAssertEqual(msb, 0);
}

// A non-diacritic in the column's position leaves the column not given and the next
// combining character is the image id byte.
- (void)testANonDiacriticInTheColumnsPosition {
    NSString *string = [self placeholderWithCombiningCharacters:@[ @0x030D, @0x0301, @0x030E ]];
    VT100GridCoord coord = VT100GridCoordMake(-2, -2);
    int msb = -2;
    XCTAssertTrue([string parseKittyUnicodePlaceholder:&coord imageMSB:&msb]);
    XCTAssertEqual(coord.y, 1);
    XCTAssertEqual(coord.x, -1);
    XCTAssertEqual(msb, 2);
}

// Guard: diacritics in all three positions are read in order.
- (void)testThreeDiacritics {
    NSString *string = [self placeholderWithCombiningCharacters:@[ @0x030D, @0x0305, @0x030E ]];
    VT100GridCoord coord = VT100GridCoordMake(-2, -2);
    int msb = -2;
    XCTAssertTrue([string parseKittyUnicodePlaceholder:&coord imageMSB:&msb]);
    XCTAssertEqual(coord.y, 1);
    XCTAssertEqual(coord.x, 0);
    XCTAssertEqual(msb, 2);
}

// The diacritics outside the Basic Multilingual Plane are found too: U+10A0F is kitty's
// diacritic for 283 and U+1D244 its diacritic for 296, the last one.
- (void)testDiacriticsOutsideTheBasicMultilingualPlane {
    NSString *string = [NSString stringWithFormat:@"%C%C%C%C%C%C",
                        (unichar)0xDBFB, (unichar)0xDEEE,
                        (unichar)0xD802, (unichar)0xDE0F,
                        (unichar)0xD834, (unichar)0xDE44];
    VT100GridCoord coord = VT100GridCoordMake(-2, -2);
    int msb = -2;
    XCTAssertTrue([string parseKittyUnicodePlaceholder:&coord imageMSB:&msb]);
    XCTAssertEqual(coord.y, 283);
    XCTAssertEqual(coord.x, 296);
    XCTAssertEqual(msb, -1);
}

@end
