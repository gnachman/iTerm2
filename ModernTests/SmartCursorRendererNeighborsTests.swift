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

// Each screen row holds six distinct letters: "abcdef", "ghijkl", "mnopqr" and "stuvwx".
private func letteredScreen(_ test: LegacyCursorDrawingTestCase) -> VT100Screen {
    let screen = test.makeScreen()
    for (i, row) in ["abcdef", "ghijkl", "mnopqr", "stuvwx"].enumerated() {
        test.feed(screen, test.goto(i + 1, 1) + row)
    }
    test.feed(screen, test.gotoCursor)
    return screen
}

private func letter(_ c: screen_char_t) -> Character {
    return Character(UnicodeScalar(UInt8(truncatingIfNeeded: c.code)))
}

// Scrolled back two lines, the view shows the two lines of scrollback and screen rows 0 and 1, so
// the cursor (screen row 1, column 2) is on the bottom row of the view. The screen row below it is
// not shown, so it is not a neighbor; the row above it, “c”, and the cells beside it, “h” and
// “j”, are.
final class LegacySmartCursorNeighborsScrolledBackTests: LegacyCursorDrawingTestCase {
    override class var scrollbackLines: Int32 { 2 }

    func testRowBelowTheViewIsNotANeighbor() {
        let screen = letteredScreen(self)
        let prepared = prepare(screen, cursor: .block, images: false, options: Options(smartCursorColor: true))
        let scrolledBack = prepared.visibleRect.offsetBy(dx: 0, dy: -2 * Self.cellSize.height)
        prepared.helper.configureForOffscreenRendering(withFrame: prepared.frame, visibleRect: scrolledBack)
        let n = prepared.helper.cursorNeighbors()
        XCTAssertTrue(n.valid.0.1.boolValue)
        XCTAssertEqual(letter(n.chars.0.1), "c")
        XCTAssertEqual(letter(n.chars.1.0), "h")
        XCTAssertEqual(letter(n.chars.1.2), "j")
        XCTAssertFalse(n.valid.2.1.boolValue, "the row below the view was read: \(letter(n.chars.2.1))")
        withExtendedLifetime(prepared.delegate) {}
    }

    // Not scrolled back, the row below is shown and is a neighbor.
    func testRowBelowIsANeighborAtTheBottom() {
        let screen = letteredScreen(self)
        let prepared = prepare(screen, cursor: .block, images: false, options: Options(smartCursorColor: true))
        prepared.helper.configureForOffscreenRendering(withFrame: prepared.frame, visibleRect: prepared.visibleRect)
        let n = prepared.helper.cursorNeighbors()
        XCTAssertTrue(n.valid.2.1.boolValue)
        XCTAssertEqual(letter(n.chars.2.1), "o")
        XCTAssertEqual(letter(n.chars.0.1), "c")
        withExtendedLifetime(prepared.delegate) {}
    }
}

// The GPU renderer in the same position, which the legacy renderer must agree with.
final class MetalSmartCursorNeighborsScrolledBackTests: MetalPerFrameStateTestCase {
    override class var scrollbackLines: Int32 { 2 }

    func testRowBelowTheViewIsNotANeighbor() {
        let screen = letteredScreen(self)
        let state = perFrameState(makeView(screen, scrolledBack: 2), screen: screen)
        XCTAssertEqual(state.cursorCoord.y, Self.cursorCoord.y + 2, "the view is not scrolled back two lines")
        let n = state.cursorNeighbors
        XCTAssertEqual(letter(n.chars.0.1), "c")
        XCTAssertEqual(letter(n.chars.1.0), "h")
        XCTAssertEqual(letter(n.chars.1.2), "j")
        XCTAssertFalse(n.valid.2.1.boolValue, "the row below the view was read: \(letter(n.chars.2.1))")
    }
}

// On a line with right-to-left text the cells are displayed in another order than they are
// stored. The cursor is drawn at the column where its cell is displayed, and Smart Cursor Color's
// neighbors are the cells displayed around it there.
final class LegacySmartCursorNeighborsRightToLeftTests: LegacyCursorDrawingTestCase {
    // Row 0 is "abcdef". Row 1, the cursor's, starts with “שלום”, whose letters are stored in
    // columns 0 to 3 and displayed in columns 3 to 0. Row 2 starts with “אבג”, stored in
    // columns 0 to 2 and displayed in columns 2 to 0.
    private func screen() -> VT100Screen {
        let screen = makeScreen()
        feed(screen, goto(1, 1) + "abcdef")
        feed(screen, goto(2, 1) + "\u{05E9}\u{05DC}\u{05D5}\u{05DD}")
        feed(screen, goto(3, 1) + "\u{05D0}\u{05D1}\u{05D2}")
        return screen
    }

    private func lut(_ screen: VT100Screen, row: Int32) -> [Int32] {
        guard let info = BidiDisplayInfoObjc(screen.screenCharArray(forLine: row)) else {
            XCTFail("row \(row) has no right-to-left text")
            return []
        }
        return (0..<Int(info.numberOfCells)).map { info.lut[$0] }
    }

    // The cursor is on “ל”, stored in column 1 and displayed in column 2. Displayed left of it is
    // “ו” (stored in column 2), right of it “ש” (stored in column 0), above it “c” and below it
    // “א” (stored in column 0 of its row).
    func testNeighborsAreTheCellsDisplayedAroundTheCursor() {
        let screen = screen()
        XCTAssertEqual(lut(screen, row: 1), [3, 2, 1, 0], "the cursor's row is not displayed as expected")
        XCTAssertEqual(lut(screen, row: 2), [2, 1, 0], "the row below is not displayed as expected")
        var options = Options(smartCursorColor: true)
        options.bidi = true
        options.cursorColumn = 1
        let prepared = prepare(screen, cursor: .block, images: false, options: options)
        prepared.helper.configureForOffscreenRendering(withFrame: prepared.frame, visibleRect: prepared.visibleRect)
        let n = prepared.helper.cursorNeighbors()
        XCTAssertEqual(n.chars.1.0.code, 0x05D5, "left")
        XCTAssertEqual(n.chars.1.2.code, 0x05E9, "right")
        XCTAssertEqual(n.chars.0.1.code, UInt16(UInt8(ascii: "c")), "above")
        XCTAssertEqual(n.chars.2.1.code, 0x05D0, "below")
        withExtendedLifetime(prepared.delegate) {}
    }
}
