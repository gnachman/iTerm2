//
//  MetalCursorNeighborsTests.m
//  ModernTests
//
//  The GPU renderer's Smart Cursor Color contrasts the block cursor with the cells above, left,
//  right and below it, read from the frame's visible rows. While the view is scrolled back the
//  first visible row is above the screen, and the neighbors must still be the rows next to the
//  cursor's, as the legacy renderer reads them from the screen.
//

#import <XCTest/XCTest.h>

#import "iTermSmartCursorColor.h"

// Declared in iTermMetalPerFrameState.h, which needs headers this target does not see.
iTermCursorNeighbors iTermMetalCursorNeighbors(VT100GridCoord visibleCoord,
                                               int firstVisibleScreenRow,
                                               VT100GridSize gridSize,
                                               int numberOfVisibleRows,
                                               BOOL darkMode,
                                               const screen_char_t *(^NS_NOESCAPE lineForVisibleRow)(int),
                                               id<iTermExternalAttributeIndexReading> _Nullable (^NS_NOESCAPE _Nullable externalAttributesForVisibleRow)(int));

@interface MetalCursorNeighborsTests : XCTestCase
@end

@implementation MetalCursorNeighborsTests {
    // Four visible rows of five cells. The cell at visible row y and column x has the code
    // 'A' + y * 5 + x.
    screen_char_t _rows[4][5];
}

- (void)setUp {
    [super setUp];
    memset(_rows, 0, sizeof(_rows));
    for (int y = 0; y < 4; y++) {
        for (int x = 0; x < 5; x++) {
            _rows[y][x].code = 'A' + y * 5 + x;
        }
    }
}

- (iTermCursorNeighbors)neighborsOfVisibleCoord:(VT100GridCoord)coord firstVisibleScreenRow:(int)first {
    return iTermMetalCursorNeighbors(coord,
                                     first,
                                     VT100GridSizeMake(5, 4),
                                     4,
                                     NO,
                                     ^const screen_char_t *(int i) {
        return self->_rows[i];
    },
                                     nil);
}

// At the bottom of the scrollback the visible rows are the screen's rows.
- (void)testAtTheBottom {
    const iTermCursorNeighbors n = [self neighborsOfVisibleCoord:VT100GridCoordMake(2, 1) firstVisibleScreenRow:0];
    XCTAssertTrue(n.valid[0][1]);
    XCTAssertEqual(n.chars[0][1].code, 'A' + 0 * 5 + 2);
    XCTAssertTrue(n.valid[2][1]);
    XCTAssertEqual(n.chars[2][1].code, 'A' + 2 * 5 + 2);
    XCTAssertEqual(n.chars[1][0].code, 'A' + 1 * 5 + 1);
}

// Scrolled back two lines, the first two visible rows are scrollback and the cursor, on screen
// row 0, is on visible row 2. The row above it is in the scrollback, which neither renderer
// reads (the legacy renderer reads only screen rows); the row below it is visible row 3.
- (void)testScrolledBack {
    const iTermCursorNeighbors n = [self neighborsOfVisibleCoord:VT100GridCoordMake(2, 2) firstVisibleScreenRow:-2];
    XCTAssertFalse(n.valid[0][1], @"the row above is in the scrollback, but %c was read", (char)n.chars[0][1].code);
    XCTAssertTrue(n.valid[2][1], @"the row below was not read");
    XCTAssertEqual(n.chars[2][1].code, 'A' + 3 * 5 + 2);
    XCTAssertTrue(n.valid[1][0]);
    XCTAssertEqual(n.chars[1][0].code, 'A' + 2 * 5 + 1);
    XCTAssertTrue(n.valid[1][2]);
    XCTAssertEqual(n.chars[1][2].code, 'A' + 2 * 5 + 3);
}

// Scrolled back one line, the cursor on screen row 1 is on visible row 2, with screen row 0
// above it on visible row 1 and screen row 2 below it on visible row 3.
- (void)testScrolledBackOneLine {
    const iTermCursorNeighbors n = [self neighborsOfVisibleCoord:VT100GridCoordMake(2, 2) firstVisibleScreenRow:-1];
    XCTAssertTrue(n.valid[0][1]);
    XCTAssertEqual(n.chars[0][1].code, 'A' + 1 * 5 + 2);
    XCTAssertTrue(n.valid[2][1]);
    XCTAssertEqual(n.chars[2][1].code, 'A' + 3 * 5 + 2);
}

@end
