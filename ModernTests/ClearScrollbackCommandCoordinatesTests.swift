//
//  ClearScrollbackCommandCoordinatesTests.swift
//  ModernTests
//
//  Shell integration records where the current prompt, the command being typed, the running
//  command's output and the last command's output are, as absolute line numbers. Clearing the
//  scrollback lowers the absolute line number of every screen row by the number of lines that
//  were in the scrollback, so those records must move up by the same amount. A record that was
//  in the cleared scrollback moves to the start of the top row, or, for a range that lay entirely
//  in the scrollback, becomes undefined.
//

import XCTest
@testable import iTerm2SharedARC

final class ClearScrollbackCommandCoordinatesTests: XCTestCase {
    private var session = FakeSession()

    override func setUp() {
        super.setUp()
        // The end-to-end test depends on the screen being saved when the cursor moves above the
        // running command's output, which this advanced setting controls.
        pinAdvancedSetting("SaveScrollbackWhenCursorMovesAbovePrompt", to: true)
    }

    /// Feeds raw bytes through the real parser and flushes the token executor.
    private func feed(_ screen: VT100Screen, _ string: String) {
        screen.inject(string.data(using: .utf8)!)
        screen.waitForQueuedTokensForTesting()
    }

    /// A 5x4 screen showing L3, L4 and L5 with L0, L1 and L2 in the scrollback, and the cursor at
    /// the start of the empty last row.
    private func makeScreenWithThreeLinesOfScrollback() -> VT100Screen {
        let screen = VT100Screen()
        session.screen = screen
        screen.delegate = session
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.terminalEnabled = true
            ms.terminal!.termType = "xterm"
            screen.destructivelySetScreenWidth(5, height: 4, mutableState: ms)
            for line in ["L0", "L1", "L2", "L3", "L4", "L5"] {
                ms.appendString(atCursor: line)
                ms.appendCarriageReturnLineFeed()
            }
        })
        screen.performBlock(joinedThreads: { _, ms, _ in
            XCTAssertEqual(ms.numberOfScrollbackLines, 3, "precondition")
            XCTAssertEqual(ms.cumulativeScrollbackOverflow, 0, "precondition")
            XCTAssertEqual(ms.currentGrid.cursor.y, 3, "precondition")
        })
        return screen
    }

    private func outputStart(_ screen: VT100Screen) -> VT100GridAbsCoord {
        var result = VT100GridAbsCoord(x: -2, y: -2)
        screen.performBlock(joinedThreads: { _, ms, _ in
            result = ms.startOfRunningCommandOutput
        })
        return result
    }

    private func clearScrollback(_ screen: VT100Screen) {
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.clearScrollbackBuffer()
        })
        screen.waitForQueuedTokensForTesting()
    }

    /// With shell integration, a running command that has printed nothing and moves the cursor
    /// above the start of its output has the screen saved into the scrollback first. After the
    /// scrollback is cleared, moving the cursor to the row where the output begins is not above
    /// the output, so the screen must be left alone.
    func testCursorMoveToTheOutputStartAfterClearingScrollbackDoesNotSaveTheScreen() {
        let screen = makeScreenWithThreeLinesOfScrollback()
        // The command's output begins at the cursor, on the last row (absolute line 6).
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.setCoordinateOfCommandStart(VT100GridAbsCoord(x: 0, y: 5))
            ms.terminalCommandDidEnd()
        })
        XCTAssertEqual(outputStart(screen).y, 6, "precondition")
        clearScrollback(screen)
        feed(screen, "\u{1b}[4;1Hhi")
        XCTAssertEqual(screen.compactLineDumpWithHistory(),
                       ["L3...",
                        "L4...",
                        "L5...",
                        "hi..."].joined(separator: "\n"))
    }

    func testClearingScrollbackMovesTheRunningCommandsOutputStartUp() {
        let screen = makeScreenWithThreeLinesOfScrollback()
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.startOfRunningCommandOutput = VT100GridAbsCoord(x: 2, y: 5)
        })
        clearScrollback(screen)
        XCTAssertEqual(outputStart(screen).x, 2)
        XCTAssertEqual(outputStart(screen).y, 2)
    }

    func testClearingScrollbackMovesAnOutputStartInTheScrollbackToTheTopRow() {
        let screen = makeScreenWithThreeLinesOfScrollback()
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.startOfRunningCommandOutput = VT100GridAbsCoord(x: 2, y: 1)
        })
        clearScrollback(screen)
        XCTAssertEqual(outputStart(screen).x, 0)
        XCTAssertEqual(outputStart(screen).y, 0)
    }

    /// A 5x4 screen that keeps one line of scrollback. Of L0 through L5, L0 and L1 have been
    /// dropped (absolute lines 0 and 1), L2 is in the scrollback (absolute line 2), and L3, L4 and
    /// L5 are on the screen (absolute lines 3 to 5), above the empty last row (absolute line 6).
    private func makeScreenThatHasDroppedLines() -> VT100Screen {
        session = FakeSession()
        session.configuration.maxScrollbackLines = 1
        session.configuration.isDirty = true
        let screen = VT100Screen()
        session.screen = screen
        screen.delegate = session
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.terminalEnabled = true
            ms.terminal!.termType = "xterm"
            screen.destructivelySetScreenWidth(5, height: 4, mutableState: ms)
            for line in ["L0", "L1", "L2", "L3", "L4", "L5"] {
                ms.appendString(atCursor: line)
                ms.appendCarriageReturnLineFeed()
            }
        })
        screen.performBlock(joinedThreads: { _, ms, _ in
            XCTAssertEqual(ms.numberOfScrollbackLines, 1, "precondition")
            XCTAssertEqual(ms.cumulativeScrollbackOverflow, 2, "precondition")
        })
        return screen
    }

    /// After lines have been dropped from the top of the scrollback, the top row of the screen is
    /// not absolute line 0. A location in the cleared scrollback moves to the top row's absolute
    /// line, and one on the screen moves up by the one line that was in the scrollback.
    func testClearingScrollbackAfterLinesWereDroppedMovesLocationsRelativeToTheTopRow() {
        let screen = makeScreenThatHasDroppedLines()
        var outputStart = VT100GridAbsCoord(x: -2, y: -2)
        var commandStart = VT100GridAbsCoord(x: -2, y: -2)
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.startOfRunningCommandOutput = VT100GridAbsCoord(x: 2, y: 2)
            ms.commandStartCoord = VT100GridAbsCoord(x: 1, y: 4)
            ms.clearScrollbackBuffer()
            outputStart = ms.startOfRunningCommandOutput
            commandStart = ms.commandStartCoord
        })
        XCTAssertEqual(outputStart.x, 0)
        XCTAssertEqual(outputStart.y, 2, "the top row is now absolute line 2")
        XCTAssertEqual(commandStart.x, 1)
        XCTAssertEqual(commandStart.y, 3)
    }

    func testClearingScrollbackMovesTheCommandStartUp() {
        let screen = makeScreenWithThreeLinesOfScrollback()
        var coord = VT100GridAbsCoord(x: -1, y: -1)
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.commandStartCoord = VT100GridAbsCoord(x: 3, y: 4)
            ms.clearScrollbackBuffer()
            coord = ms.commandStartCoord
        })
        XCTAssertEqual(coord.x, 3)
        XCTAssertEqual(coord.y, 1)
    }

    func testClearingScrollbackLeavesAnUnsetCommandStartUnset() {
        let screen = makeScreenWithThreeLinesOfScrollback()
        var coord = VT100GridAbsCoord(x: 0, y: 0)
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.commandStartCoord = VT100GridAbsCoord(x: -1, y: -1)
            ms.clearScrollbackBuffer()
            coord = ms.commandStartCoord
        })
        XCTAssertEqual(coord.x, -1)
        XCTAssertEqual(coord.y, -1)
    }

    func testClearingScrollbackMovesThePromptRangeUp() {
        let screen = makeScreenWithThreeLinesOfScrollback()
        var range = VT100GridAbsCoordRangeMake(0, 0, 0, 0)
        screen.performBlock(joinedThreads: { _, ms, _ in
            // The prompt starts in the scrollback and ends on the screen.
            ms.currentPromptRange = VT100GridAbsCoordRangeMake(1, 2, 2, 4)
            ms.clearScrollbackBuffer()
            range = ms.currentPromptRange
        })
        XCTAssertEqual(range.start.x, 0)
        XCTAssertEqual(range.start.y, 0)
        XCTAssertEqual(range.end.x, 2)
        XCTAssertEqual(range.end.y, 1)
    }

    /// An all-zero prompt range means that a command is running, and must stay all zero.
    func testClearingScrollbackKeepsTheRunningCommandPromptRange() {
        let screen = makeScreenWithThreeLinesOfScrollback()
        var range = VT100GridAbsCoordRangeMake(-1, -1, -1, -1)
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.currentPromptRange = VT100GridAbsCoordRangeMake(0, 0, 0, 0)
            ms.clearScrollbackBuffer()
            range = ms.currentPromptRange
        })
        XCTAssertTrue(VT100GridAbsCoordRangeEquals(range, VT100GridAbsCoordRangeMake(0, 0, 0, 0)))
    }

    func testClearingScrollbackMovesTheLastCommandsOutputRangeUp() {
        let screen = makeScreenWithThreeLinesOfScrollback()
        var range = VT100GridAbsCoordRangeMake(0, 0, 0, 0)
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.lastCommandOutputRange = VT100GridAbsCoordRangeMake(0, 4, 3, 5)
            ms.clearScrollbackBuffer()
            range = ms.lastCommandOutputRange
        })
        XCTAssertEqual(range.start.x, 0)
        XCTAssertEqual(range.start.y, 1)
        XCTAssertEqual(range.end.x, 3)
        XCTAssertEqual(range.end.y, 2)
    }

    func testClearingScrollbackUndefinesALastCommandOutputRangeEntirelyInTheScrollback() {
        let screen = makeScreenWithThreeLinesOfScrollback()
        var range = VT100GridAbsCoordRangeMake(0, 0, 0, 0)
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.lastCommandOutputRange = VT100GridAbsCoordRangeMake(0, 0, 3, 1)
            ms.clearScrollbackBuffer()
            range = ms.lastCommandOutputRange
        })
        XCTAssertTrue(VT100GridAbsCoordRangeEquals(range, VT100GridAbsCoordRangeMake(-1, -1, -1, -1)))
    }

    func testClearingScrollbackMovesTheLastPromptLineUp() {
        let screen = makeScreenWithThreeLinesOfScrollback()
        var line: Int64 = -2
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.lastPromptLine = 5
            ms.clearScrollbackBuffer()
            line = ms.lastPromptLine
        })
        XCTAssertEqual(line, 2)
    }

    func testClearingScrollbackUndefinesALastPromptLineInTheScrollback() {
        let screen = makeScreenWithThreeLinesOfScrollback()
        var line: Int64 = -2
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.lastPromptLine = 1
            ms.clearScrollbackBuffer()
            line = ms.lastPromptLine
        })
        XCTAssertEqual(line, -1)
    }
}
