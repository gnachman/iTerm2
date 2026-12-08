//
//  PendingWrapResizeAndPersistenceTests.swift
//  ModernTests
//
//  A pending wrap through a resize, through saving and restoring a grid, and through copying a
//  grid. When the screen is resized its lines are reflowed, so a wrap stays pending only when the
//  cursor still follows a full row: making the screen narrower leaves the wrap pending, and
//  making it wider puts the cursor right after the text with nothing pending.
//
//  The grid tests also pin the saved format: a grid saved with the cursor one column past the
//  right edge, as older versions write a pending wrap, must restore with the wrap pending.
//

import XCTest
@testable import iTerm2SharedARC

final class PendingWrapResizeTests: PendingWrapTestCase {
    private func resize(width: Int32, height: Int32) {
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.setSize(VT100GridSizeMake(width, height), delegate: self.screen.delegate!)
        })
    }

    func testMakingTheScreenNarrowerKeepsTheWrapPending() {
        fillRow(1)
        resize(width: 5, height: 5)
        // The reflow may move the first half into the scrollback, so look in the history too.
        feed("Z")
        let history = rowsWithHistory
        guard let first = history.firstIndex(of: "abcde") else {
            XCTFail("abcde is missing from \(history)")
            return
        }
        XCTAssertEqual(Array(history[first...].prefix(3)), ["abcde", "fghij", "Z...."])
    }

    func testMakingTheScreenWiderPutsTheCursorAfterTheText() {
        fillRow(1)
        resize(width: 20, height: 5)
        XCTAssertEqual(rows[0], "abcdefghij..........")
        feed("Z")
        XCTAssertEqual(rows[0], "abcdefghijZ.........")
        XCTAssertEqual(rows[1], "....................")
    }

    func testMakingTheScreenWiderReportsNoPendingWrap() {
        fillRow(1)
        resize(width: 20, height: 5)
        XCTAssertEqual(cursorInformation(),
                       PendingWrapCursorInformation(row: 1, column: 11, wrapPending: false))
    }

    func testMakingTheScreenWiderAfterAWrappedLineKeepsTheCursorAfterTheText() {
        feed(csi("1;1H") + "abcdefghij" + "klmnopqrst")
        resize(width: 20, height: 5)
        XCTAssertEqual(rows[0], "abcdefghijklmnopqrst")
        feed("Z")
        XCTAssertEqual(rows[1], "Z...................")
    }

    func testChangingOnlyTheHeightKeepsTheWrapPending() {
        fillRow(1)
        resize(width: 10, height: 8)
        feed("Z")
        XCTAssertEqual(rows[0], "abcdefghij")
        XCTAssertEqual(rows[1], "Z.........")
    }

    func testResizingToTheSameWidthKeepsTheWrapPending() {
        fillRow(3)
        resize(width: 10, height: 4)
        let filledRow = rows.firstIndex(of: "abcdefghij")
        XCTAssertNotNil(filledRow)
        feed("Z")
        if let filledRow {
            XCTAssertEqual(rows[filledRow + 1], "Z.........")
        }
    }
}

final class PendingWrapGridPersistenceTests: XCTestCase {
    private let width: Int32 = 10

    private func makeGrid() -> VT100Grid {
        return VT100Grid(size: VT100GridSize(width: width, height: 4), delegate: nil)!
    }

    private func append(_ string: String, to grid: VT100Grid) {
        let sca = screenCharArrayWithDefaultStyle(string, eol: EOL_HARD)
        grid.appendChars(atCursor: sca.line,
                         length: sca.length,
                         scrollingInto: nil,
                         unlimitedScrollback: false,
                         useScrollbackWithRegion: false,
                         wraparound: true,
                         ansi: false,
                         insert: false,
                         externalAttributeIndex: nil,
                         rtlUpdate: .none,
                         bidiDirection: .default,
                         dwcFree: false)
    }

    private func rows(_ grid: VT100Grid) -> [String] {
        return grid.compactLineDump().components(separatedBy: "\n")
    }

    private func encoded(_ grid: VT100Grid) -> [AnyHashable: Any] {
        let encoder = iTermMutableDictionaryEncoderAdapter.encoder()
        grid.encode(encoder)
        return encoder.mutableDictionary as! [AnyHashable: Any]
    }

    func testFillingARowDefersTheWrap() {
        let grid = makeGrid()
        append("abcdefghij", to: grid)
        XCTAssertEqual(rows(grid)[1], "..........")
        append("Z", to: grid)
        XCTAssertEqual(rows(grid)[0], "abcdefghij")
        XCTAssertEqual(rows(grid)[1], "Z.........")
    }

    func testAPendingWrapSurvivesEncodingAndDecoding() {
        let grid = makeGrid()
        append("abcdefghij", to: grid)
        let restored = VT100Grid(dictionary: encoded(grid), delegate: nil)!
        append("Z", to: restored)
        XCTAssertEqual(rows(restored)[0], "abcdefghij")
        XCTAssertEqual(rows(restored)[1], "Z.........")
    }

    func testTheLastColumnWithoutAPendingWrapSurvivesEncodingAndDecoding() {
        let grid = makeGrid()
        append("abcdefghij", to: grid)
        grid.cursorX = width - 1
        let restored = VT100Grid(dictionary: encoded(grid), delegate: nil)!
        append("Z", to: restored)
        XCTAssertEqual(rows(restored)[0], "abcdefghiZ")
        XCTAssertEqual(rows(restored)[1], "..........")
    }

    /// Older versions save a pending wrap as a cursor one column past the right edge.
    func testASavedCursorPastTheRightEdgeRestoresAsAPendingWrap() {
        let grid = makeGrid()
        append("abcdefghij", to: grid)
        var dict = encoded(grid)
        dict["cursor"] = NSDictionary(gridCoord: VT100GridCoordMake(width, 0))
        let restored = VT100Grid(dictionary: dict, delegate: nil)!
        append("Z", to: restored)
        XCTAssertEqual(rows(restored)[0], "abcdefghij")
        XCTAssertEqual(rows(restored)[1], "Z.........")
    }

    /// Older versions read the cursor as a plain coordinate, so a pending wrap must still be saved
    /// as a cursor one column past the right edge for a downgrade to restore it.
    func testAPendingWrapIsSavedAsACursorPastTheRightEdge() {
        let grid = makeGrid()
        append("abcdefghij", to: grid)
        let cursor = (encoded(grid)["cursor"] as? NSDictionary)?.gridCoord()
        XCTAssertEqual(cursor?.x, width)
        XCTAssertEqual(cursor?.y, 0)
    }

    func testACopyOfAGridKeepsThePendingWrap() {
        let grid = makeGrid()
        append("abcdefghij", to: grid)
        let copy = grid.copy() as! VT100Grid
        append("Z", to: copy)
        XCTAssertEqual(rows(copy)[0], "abcdefghij")
        XCTAssertEqual(rows(copy)[1], "Z.........")
    }
}
