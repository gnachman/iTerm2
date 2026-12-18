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

    // MARK: - Locations kept in marks

    /// The prompt mark in the interval tree whose command has been run, and the absolute line its
    /// interval starts on.
    private func commandMark(_ screen: VT100Screen) -> (VT100ScreenMark, Int64)? {
        var result: (VT100ScreenMark, Int64)?
        screen.performBlock(joinedThreads: { _, ms, _ in
            for obj in ms.intervalTree.allObjects() {
                guard let mark = obj as? VT100ScreenMark,
                      mark.isPrompt,
                      mark.fullCommand != nil,
                      let interval = mark.entry?.interval else {
                    continue
                }
                result = (mark, ms.absCoordRange(for: interval).start.y)
            }
        })
        return result
    }

    /// A command “ls” at a prompt on absolute line 6 printed “out” and finished, and a new prompt
    /// followed. The screen then shows L5, the command, its output and the new prompt, with L0
    /// through L4 in the scrollback. Clearing the scrollback moves the command's mark up by five
    /// lines, and the prompt range, command range and output start kept in the mark must move up
    /// with it.
    func testClearingScrollbackMovesTheLocationsKeptInMarks() {
        // This delegate passes resilient coordinate moves on to the main thread's copies of the
        // marks as the session does, and records them.
        let recorder = ResizeRecordingDelegate()
        session = recorder
        let screen = makeScreenWithThreeLinesOfScrollback()
        feed(screen, "\u{1b}]133;A\u{07}$ \u{1b}]133;B\u{07}ls\u{1b}]133;C\u{07}\r\nout\r\n" +
             "\u{1b}]133;D;0\u{07}\u{1b}]133;A\u{07}$ \u{1b}]133;B\u{07}")
        guard let (markBefore, lineBefore) = commandMark(screen) else {
            XCTFail("precondition: no mark with a command")
            return
        }
        XCTAssertEqual(lineBefore, 6, "precondition")
        XCTAssertTrue(VT100GridAbsCoordRangeEquals(markBefore.promptRange, VT100GridAbsCoordRangeMake(0, 6, 2, 6)),
                      "precondition: " + VT100GridAbsCoordRangeDescription(markBefore.promptRange))
        XCTAssertEqual(markBefore.commandRange.start.y, 6, "precondition")
        XCTAssertEqual(markBefore.outputStart.y, 7, "precondition")
        var history: Int32 = -1
        screen.performBlock(joinedThreads: { _, ms, _ in
            history = ms.numberOfScrollbackLines
        })
        XCTAssertEqual(history, 5, "precondition")
        let convertersBefore = recorder.converters.count

        clearScrollback(screen)

        guard let (mark, line) = commandMark(screen) else {
            XCTFail("The mark with the command is on the screen and must survive")
            return
        }
        XCTAssertEqual(line, 1, "the mark moved up with its line")
        XCTAssertTrue(VT100GridAbsCoordRangeEquals(mark.promptRange, VT100GridAbsCoordRangeMake(0, 1, 2, 1)),
                      "prompt range: " + VT100GridAbsCoordRangeDescription(mark.promptRange))
        XCTAssertEqual(mark.commandRange.start.x, 2)
        XCTAssertEqual(mark.commandRange.start.y, 1,
                       "command range: " + VT100GridAbsCoordRangeDescription(mark.commandRange))
        XCTAssertEqual(mark.commandRange.end.y, 1,
                       "command range: " + VT100GridAbsCoordRangeDescription(mark.commandRange))
        XCTAssertEqual(mark.outputStart.x, 0)
        XCTAssertEqual(mark.outputStart.y, 2)

        // The main thread's copy of the mark, which the session reads, must have moved exactly
        // once too.
        var mainPromptRange = VT100GridAbsCoordRangeMake(-2, -2, -2, -2)
        var mainCommandRange = VT100GridAbsCoordRangeMake(-2, -2, -2, -2)
        var mainOutputStart = VT100GridAbsCoord(x: -2, y: -2)
        screen.performBlock(joinedThreads: { _, _, _ in
            let copy: any VT100ScreenMarkReading = mark.doppelganger()
            mainPromptRange = copy.promptRange
            mainCommandRange = copy.commandRange
            mainOutputStart = copy.outputStart
        })
        XCTAssertTrue(VT100GridAbsCoordRangeEquals(mainPromptRange, VT100GridAbsCoordRangeMake(0, 1, 2, 1)),
                      "main thread prompt range: " + VT100GridAbsCoordRangeDescription(mainPromptRange))
        XCTAssertEqual(mainCommandRange.start.x, 2)
        XCTAssertEqual(mainCommandRange.start.y, 1,
                       "main thread command range: " + VT100GridAbsCoordRangeDescription(mainCommandRange))
        XCTAssertEqual(mainCommandRange.end.y, 1,
                       "main thread command range: " + VT100GridAbsCoordRangeDescription(mainCommandRange))
        XCTAssertEqual(mainOutputStart.x, 0)
        XCTAssertEqual(mainOutputStart.y, 2)

        // The session reads its marks from the main thread's copies, whose resilient coordinates
        // are moved by the converter handed to the delegate. Line 8 was the screen's last line and
        // is now line 3; line 4 was in the cleared scrollback.
        XCTAssertEqual(recorder.converters.count, convertersBefore + 1, "the main thread's copies are moved once")
        if recorder.converters.count > convertersBefore, let convert = recorder.converters.last {
            let moved = convert(VT100GridAbsCoord(x: 2, y: 8))
            XCTAssertEqual(moved.x, 2)
            XCTAssertEqual(moved.y, 3)
            XCTAssertFalse(VT100GridAbsCoordIsValid(convert(VT100GridAbsCoord(x: 0, y: 4))),
                           "a location in the cleared scrollback becomes invalid")
        }
    }
}

/// Records the converters that move the resilient coordinates of the main thread's copies of the
/// marks, and passes them on as the session does.
private final class ResizeRecordingDelegate: SpyingScreenDelegate {
    private(set) var converters = [(VT100GridAbsCoord) -> VT100GridAbsCoord]()

    override func screenResizeResilientCoordinates(_ convert: @escaping (VT100GridAbsCoord) -> VT100GridAbsCoord) {
        converters.append(convert)
        super.screenResizeResilientCoordinates(convert)
    }
}
