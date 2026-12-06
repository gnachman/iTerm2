//
//  SmartCursorRendererNeighborsTests.swift
//  ModernTests
//
//  Smart Cursor Color picks the cursor's color to contrast with the backgrounds drawn in the
//  cells above, left, right and below the cursor. These tests check the neighbors each renderer
//  gives it: the legacy renderer through iTermTextDrawingHelper, and the GPU renderer through
//  its real per-frame state.
//

import XCTest
import AppKit
@testable import iTerm2SharedARC

// A background of red in light mode and green in dark mode. The cell holds the light color, red,
// with the color mode set to external, and the pair is kept in its external attribute.
private let dualModeBackground = "\u{1b}[48:12:200:0:0:0:200:0m"

private func assertIsDarkVariant(_ c: screen_char_t, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(c.backgroundColorMode, UInt32(ColorMode24bit.rawValue), "\(message): the background mode is not the dark variant's", file: file, line: line)
    XCTAssertEqual(c.backgroundColor, 0, "\(message): the red component is the light variant's", file: file, line: line)
    XCTAssertEqual(c.bgGreen, 200, "\(message): the green component is not the dark variant's", file: file, line: line)
    XCTAssertEqual(c.bgBlue, 0, message, file: file, line: line)
}

// A screen whose four cells around the cursor (column 2, row 1) have the dual-mode background.
private func screenWithDualModeNeighbors(_ test: LegacyCursorDrawingTestCase) -> VT100Screen {
    let screen = test.makeScreen()
    let cursor = LegacyCursorDrawingTestCase.cursorCoord
    let row = Int(cursor.y) + 1
    let column = Int(cursor.x) + 1
    for (y, x) in [(row - 1, column), (row, column - 1), (row, column + 1), (row + 1, column)] {
        test.feed(screen, test.goto(y, x) + dualModeBackground + "n\u{1b}[m")
    }
    test.feed(screen, test.gotoCursor)
    return screen
}

final class LegacySmartCursorNeighborsTests: LegacyCursorDrawingTestCase {
    // The profile's background is black, so the view is in dark mode, and each neighbor's
    // background is the dark variant, green, as the cells' backgrounds are drawn.
    func testNeighborsWithADualModeBackgroundUseTheDarkVariant() {
        let screen = screenWithDualModeNeighbors(self)
        let prepared = prepare(screen, cursor: .block, images: false, options: Options(smartCursorColor: true))
        prepared.helper.configureForOffscreenRendering(withFrame: prepared.frame, visibleRect: prepared.visibleRect)
        let n = prepared.helper.cursorNeighbors()
        XCTAssertTrue(n.valid.0.1.boolValue)
        XCTAssertTrue(n.valid.1.0.boolValue)
        XCTAssertTrue(n.valid.1.2.boolValue)
        XCTAssertTrue(n.valid.2.1.boolValue)
        assertIsDarkVariant(n.chars.0.1, "above")
        assertIsDarkVariant(n.chars.1.0, "left")
        assertIsDarkVariant(n.chars.1.2, "right")
        assertIsDarkVariant(n.chars.2.1, "below")
        withExtendedLifetime(prepared.delegate) {}
    }
}

final class MetalSmartCursorNeighborsTests: MetalPerFrameStateTestCase {
    // As in the legacy renderer, each neighbor's background is the dark variant in dark mode.
    func testNeighborsWithADualModeBackgroundUseTheDarkVariant() {
        let screen = screenWithDualModeNeighbors(self)
        let state = perFrameState(makeView(screen), screen: screen)
        let n = state.cursorNeighbors
        XCTAssertTrue(n.valid.0.1.boolValue)
        XCTAssertTrue(n.valid.1.0.boolValue)
        XCTAssertTrue(n.valid.1.2.boolValue)
        XCTAssertTrue(n.valid.2.1.boolValue)
        assertIsDarkVariant(n.chars.0.1, "above")
        assertIsDarkVariant(n.chars.1.0, "left")
        assertIsDarkVariant(n.chars.1.2, "right")
        assertIsDarkVariant(n.chars.2.1, "below")
    }
}
