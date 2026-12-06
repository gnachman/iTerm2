//
//  CSICountOfZeroTests.swift
//  ModernTests
//
//  Many control sequences take a count that defaults to 1 when it is omitted, such as Delete
//  Character (CSI Pn P). xterm also treats an explicit count of 0 as 1 for these sequences, so
//  CSI 0 P deletes one character just as CSI P does. These tests feed each such sequence with an
//  explicit 0 through the real parser and check that it acts once.
//
//  Scroll Up (CSI Pn S) and Scroll Down (CSI Pn T) are the exceptions: as in kitty, an explicit
//  count of 0 scrolls nothing.
//

import XCTest
@testable import iTerm2SharedARC

final class CSICountOfZeroTests: XCTestCase {
    private static let width: Int32 = 10
    private static let height: Int32 = 4

    private var session = FakeSession()
    private var screen: VT100Screen!

    override func setUp() {
        super.setUp()
        session = FakeSession()
        session.configuration.unicodeVersion = 9
        session.configuration.maxScrollbackLines = 1000
        session.configuration.isDirty = true
        let screen = VT100Screen()
        session.screen = screen
        screen.delegate = session
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.terminalEnabled = true
            mutableState.terminal?.termType = "xterm"
            mutableState.terminal?.encoding = String.Encoding.utf8.rawValue
            screen.destructivelySetScreenWidth(Self.width,
                                               height: Self.height,
                                               mutableState: mutableState)
        })
        self.screen = screen
    }

    override func tearDown() {
        screen = nil
        super.tearDown()
    }

    // MARK: - Helpers

    /// Feeds a string through the real parser and executes the resulting tokens.
    private func feed(_ string: String) {
        screen.inject(Data(string.utf8))
        screen.waitForQueuedTokensForTesting()
    }

    private func csi(_ s: String) -> String {
        return "\u{1b}[" + s
    }

    /// Screen rows top to bottom, with an empty cell shown as a period.
    private var rows: [String] {
        return screen.compactLineDump().components(separatedBy: "\n")
    }

    private var cursor: VT100GridCoord {
        var result = VT100GridCoordMake(-1, -1)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            result = mutableState.currentGrid.cursor
        })
        return result
    }

    /// Prints abc on the first row and moves the cursor back to the first column.
    private func printABCAndHome() {
        feed(csi("1;1H") + "abc" + csi("1;1H"))
        XCTAssertEqual(rows[0], "abc.......", "precondition")
        XCTAssertEqual(cursor.x, 0, "precondition")
    }

    /// Prints a, b and c at the start of the first three rows, leaving the last row empty, and
    /// moves the cursor to the first column of the first row.
    private func printThreeRowsAndHome() {
        feed(csi("1;1H") + "a" + csi("2;1H") + "b" + csi("3;1H") + "c" + csi("1;1H"))
        XCTAssertEqual(rows, ["a.........", "b.........", "c.........", ".........."], "precondition")
    }

    // MARK: - Editing within a line

    func testDCHWithCountOfZeroDeletesOneCharacter() {
        printABCAndHome()
        feed(csi("0P"))
        XCTAssertEqual(rows[0], "bc........")
    }

    func testICHWithCountOfZeroInsertsOneBlank() {
        printABCAndHome()
        feed(csi("0@"))
        XCTAssertEqual(rows[0], ".abc......")
    }

    func testECHWithCountOfZeroErasesOneCharacter() {
        printABCAndHome()
        feed(csi("0X"))
        XCTAssertEqual(rows[0], ".bc.......")
    }

    func testREPWithCountOfZeroRepeatsOnce() {
        feed(csi("1;1H") + "a" + csi("0b"))
        XCTAssertEqual(rows[0], "aa........")
    }

    // MARK: - Shifting columns

    func testSLWithCountOfZeroShiftsLeftOneColumn() {
        printABCAndHome()
        feed(csi("0 @"))
        XCTAssertEqual(rows[0], "bc........")
    }

    func testSRWithCountOfZeroShiftsRightOneColumn() {
        printABCAndHome()
        feed(csi("0 A"))
        XCTAssertEqual(rows[0], ".abc......")
    }

    func testDECICWithCountOfZeroInsertsOneColumn() {
        printThreeRowsAndHome()
        feed(csi("0'}"))
        XCTAssertEqual(rows, [".a........", ".b........", ".c........", ".........."])
    }

    func testDECDCWithCountOfZeroDeletesOneColumn() {
        printThreeRowsAndHome()
        feed(csi("0'~"))
        XCTAssertEqual(rows, ["..........", "..........", "..........", ".........."])
    }

    // MARK: - Lines and scrolling

    func testILWithCountOfZeroInsertsOneLine() {
        printThreeRowsAndHome()
        feed(csi("0L"))
        XCTAssertEqual(rows, ["..........", "a.........", "b.........", "c........."])
    }

    func testDLWithCountOfZeroDeletesOneLine() {
        printThreeRowsAndHome()
        feed(csi("0M"))
        XCTAssertEqual(rows, ["b.........", "c.........", "..........", ".........."])
    }

    func testSUWithCountOfZeroDoesNothing() {
        printThreeRowsAndHome()
        feed(csi("0S"))
        XCTAssertEqual(rows, ["a.........", "b.........", "c.........", ".........."])
        XCTAssertEqual(cursor.x, 0)
        XCTAssertEqual(cursor.y, 0)
    }

    func testSDWithCountOfZeroDoesNothing() {
        printThreeRowsAndHome()
        feed(csi("0T"))
        XCTAssertEqual(rows, ["a.........", "b.........", "c.........", ".........."])
        XCTAssertEqual(cursor.x, 0)
        XCTAssertEqual(cursor.y, 0)
    }

    /// CSI Pn ^ is the scroll down sequence as ECMA-48 misprinted it, which xterm also accepts.
    func testSDWithCaretAndCountOfZeroScrollsDownOneLine() {
        printThreeRowsAndHome()
        feed(csi("0^"))
        XCTAssertEqual(rows, ["..........", "a.........", "b.........", "c........."])
    }

    // MARK: - Cursor movement

    func testCHTWithCountOfZeroAdvancesToTheNextTabStop() {
        feed(csi("1;1H") + csi("0I"))
        XCTAssertEqual(cursor.x, 8, "the default tab stops are every eight columns")
    }

    func testCBTWithCountOfZeroMovesBackToThePreviousTabStop() {
        feed(csi("1;10H") + csi("0Z"))
        XCTAssertEqual(cursor.x, 8, "the default tab stops are every eight columns")
    }

    func testHPRWithCountOfZeroMovesRightOneColumn() {
        feed(csi("1;1H") + csi("0a"))
        XCTAssertEqual(cursor.x, 1)
    }
}
