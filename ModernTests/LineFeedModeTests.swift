//
//  LineFeedModeTests.swift
//  ModernTests
//
//  Linefeed mode (LNM, SM 20): LF, VT and FF also return to the first column, or to the left
//  margin when the cursor starts within the left and right margins. kitty's behavior without
//  margins is pinned by the lnm-* cases of the terminal compatibility harness.
//

import XCTest
@testable import iTerm2SharedARC

final class LineFeedModeTests: PendingWrapTestCase {
    func testLFInLinefeedModeReturnsToTheFirstColumn() {
        feed(csi("20h") + csi("2;5H") + "\nX")
        XCTAssertEqual(rows[2], "X.........")
    }

    func testResettingLinefeedModeKeepsTheColumn() {
        feed(csi("20h") + csi("20l") + csi("2;5H") + "\nX")
        XCTAssertEqual(rows[2], "....X.....")
    }

    func testWithinLeftAndRightMarginsLinefeedModeReturnsToTheLeftMargin() {
        setLeftRightMargins(3, 6)
        feed(csi("20h") + csi("2;5H") + "\nX")
        XCTAssertEqual(rows[2], "..X.......")
    }

    func testOnTheBottomMarginLinefeedModeScrollsAndReturnsToTheLeftMargin() {
        feed(csi("1;1H") + "0123456789")
        feed(csi("1;3r"))
        setLeftRightMargins(3, 6)
        feed(csi("20h") + csi("3;5H") + "\nX")
        XCTAssertEqual(rows[0], "01....6789")
        XCTAssertEqual(rows[2], "..X.......")
    }

    func testDECRQMReportsLinefeedMode() {
        XCTAssertEqual(report(for: csi("20$p")), csi("20;2$y"))
        feed(csi("20h"))
        XCTAssertEqual(report(for: csi("20$p")), csi("20;1$y"))
    }

    func testLinefeedModeIsSavedWithTheTerminalState() {
        feed(csi("20h"))
        var restoredMode = false
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            let terminal = mutableState.terminal!
            let state = terminal.stateDictionary
            terminal.lineFeedMode = false
            terminal.setStateFrom(state)
            restoredMode = terminal.lineFeedMode
        })
        XCTAssertTrue(restoredMode)
    }
}
