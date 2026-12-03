//
//  ClearToEndCommandCoordinatesTests.swift
//  ModernTests
//
//  Clear to Start of Selection and Clear to Last Mark remove every line from a given absolute line
//  to the end. When the cursor was among the removed lines, the wrapped line holding it is put back
//  at the first removed line, and the marks on it move up with it. Shell integration records where
//  the current prompt, the command being typed, the running command's output, the last command's
//  output and the last prompt are, as absolute line numbers, so those records must move the same
//  way: unchanged above the removed lines, up with the cursor's line, and, for a record on any
//  other removed line, to the start of the first removed line (or undefined, for a range whose
//  two ends were both removed).
//

import XCTest
@testable import iTerm2SharedARC

final class ClearToEndCommandCoordinatesTests: XCTestCase {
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

    /// A 5x6 screen with no scrollback showing `lines` on the rows from the top (A, B, C and D on
    /// rows 0 to 3 by default) and the cursor at the start of the row below them.
    private func makeScreen(lines: [String] = ["A", "B", "C", "D"]) -> VT100Screen {
        let screen = VT100Screen()
        session.screen = screen
        screen.delegate = session
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.terminalEnabled = true
            ms.terminal!.termType = "xterm"
            screen.destructivelySetScreenWidth(5, height: 6, mutableState: ms)
            for line in lines {
                ms.appendString(atCursor: line)
                ms.appendCarriageReturnLineFeed()
            }
        })
        screen.performBlock(joinedThreads: { _, ms, _ in
            XCTAssertEqual(ms.numberOfScrollbackLines, 0, "precondition")
            XCTAssertEqual(ms.currentGrid.cursor.y, Int32(lines.count), "precondition")
        })
        return screen
    }

    /// With shell integration, a running command that has printed nothing and moves the cursor
    /// above the start of its output has the screen saved into the scrollback first. Clearing from
    /// line 1 puts the cursor's line, where the output begins, back on row 1, so moving the cursor
    /// to row 1 is not above the output and the screen must be left alone.
    func testCursorMoveToTheOutputStartAfterClearingToEndDoesNotSaveTheScreen() {
        let screen = makeScreen()
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.setCoordinateOfCommandStart(VT100GridAbsCoord(x: 0, y: 3))
            ms.terminalCommandDidEnd()
            XCTAssertEqual(ms.startOfRunningCommandOutput.y, 4, "precondition")
            ms.clearFromAbsoluteLine(toEnd: 1)
            XCTAssertEqual(ms.currentGrid.cursor.y, 1, "precondition: the cursor's line moved up")
        })
        screen.waitForQueuedTokensForTesting()
        feed(screen, "\u{1b}[2;1Hhi")
        XCTAssertEqual(screen.compactLineDumpWithHistory(),
                       ["A....",
                        "hi...",
                        ".....",
                        ".....",
                        ".....",
                        "....."].joined(separator: "\n"))
    }

    /// The prompt, the command start and the last prompt line are on the cursor's line, which
    /// moves up from line 4 to line 1.
    func testClearingToEndMovesLocationsOnTheCursorsLineUpWithIt() {
        let screen = makeScreen()
        var commandStart = VT100GridAbsCoord(x: -2, y: -2)
        var promptRange = VT100GridAbsCoordRangeMake(-2, -2, -2, -2)
        var promptLine: Int64 = -2
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.commandStartCoord = VT100GridAbsCoord(x: 2, y: 4)
            ms.currentPromptRange = VT100GridAbsCoordRangeMake(0, 4, 2, 4)
            ms.lastPromptLine = 4
            ms.clearFromAbsoluteLine(toEnd: 1)
            commandStart = ms.commandStartCoord
            promptRange = ms.currentPromptRange
            promptLine = ms.lastPromptLine
        })
        XCTAssertEqual(commandStart.x, 2)
        XCTAssertEqual(commandStart.y, 1)
        XCTAssertTrue(VT100GridAbsCoordRangeEquals(promptRange, VT100GridAbsCoordRangeMake(0, 1, 2, 1)),
                      VT100GridAbsCoordRangeDescription(promptRange))
        XCTAssertEqual(promptLine, 1)
    }

    /// Line 0 is above the removed lines, so a location there does not move.
    func testClearingToEndLeavesLocationsAboveTheRemovedLinesAlone() {
        let screen = makeScreen()
        var outputStart = VT100GridAbsCoord(x: -2, y: -2)
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.startOfRunningCommandOutput = VT100GridAbsCoord(x: 3, y: 0)
            ms.clearFromAbsoluteLine(toEnd: 1)
            outputStart = ms.startOfRunningCommandOutput
        })
        XCTAssertEqual(outputStart.x, 3)
        XCTAssertEqual(outputStart.y, 0)
    }

    /// Lines 2 and 3 were removed and are not the cursor's line. A location there moves to the
    /// start of line 1, a range wholly there becomes undefined, and a last prompt line there
    /// becomes -1.
    func testClearingToEndMovesLocationsOnOtherRemovedLinesToTheFirstRemovedLine() {
        let screen = makeScreen()
        var outputStart = VT100GridAbsCoord(x: -2, y: -2)
        var outputRange = VT100GridAbsCoordRangeMake(-2, -2, -2, -2)
        var promptLine: Int64 = -2
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.startOfRunningCommandOutput = VT100GridAbsCoord(x: 3, y: 2)
            ms.lastCommandOutputRange = VT100GridAbsCoordRangeMake(0, 2, 1, 3)
            ms.lastPromptLine = 3
            ms.clearFromAbsoluteLine(toEnd: 1)
            outputStart = ms.startOfRunningCommandOutput
            outputRange = ms.lastCommandOutputRange
            promptLine = ms.lastPromptLine
        })
        XCTAssertEqual(outputStart.x, 0)
        XCTAssertEqual(outputStart.y, 1)
        XCTAssertTrue(VT100GridAbsCoordRangeEquals(outputRange, VT100GridAbsCoordRangeMake(-1, -1, -1, -1)),
                      VT100GridAbsCoordRangeDescription(outputRange))
        XCTAssertEqual(promptLine, -1)
    }

    /// A range that starts above the removed lines and ends on a removed line other than the
    /// cursor's keeps its start, and its end moves to the start of the first removed line.
    func testClearingToEndCutsARangeThatEndsOnARemovedLine() {
        let screen = makeScreen()
        var outputRange = VT100GridAbsCoordRangeMake(-2, -2, -2, -2)
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.lastCommandOutputRange = VT100GridAbsCoordRangeMake(1, 0, 1, 2)
            ms.clearFromAbsoluteLine(toEnd: 1)
            outputRange = ms.lastCommandOutputRange
        })
        XCTAssertTrue(VT100GridAbsCoordRangeEquals(outputRange, VT100GridAbsCoordRangeMake(1, 0, 0, 1)),
                      VT100GridAbsCoordRangeDescription(outputRange))
    }

    /// When the cursor is above the first removed line, nothing is put back, so a location on any
    /// removed line moves to the start of the first removed line.
    func testClearingToEndBelowTheCursorMovesRemovedLocationsToTheFirstRemovedLine() {
        let screen = makeScreen()
        var commandStart = VT100GridAbsCoord(x: -2, y: -2)
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.currentGrid.cursor = VT100GridCoord(x: 0, y: 1)
            ms.commandStartCoord = VT100GridAbsCoord(x: 2, y: 4)
            ms.clearFromAbsoluteLine(toEnd: 3)
            commandStart = ms.commandStartCoord
        })
        XCTAssertEqual(commandStart.x, 0)
        XCTAssertEqual(commandStart.y, 3)
    }

    // MARK: - A prompt and command that wrap

    /// Prints a prompt with shell integration (OSC 133 A, the prompt "$ ", OSC 133 B) followed by
    /// `command`, starting at the cursor, which must be at the start of a row.
    private func typePromptAndCommand(_ screen: VT100Screen, _ command: String) {
        feed(screen, "\u{1b}]133;A\u{07}$ \u{1b}]133;B\u{07}" + command)
    }

    /// The absolute line of every prompt mark in the interval tree, top to bottom.
    private func promptMarkLines(_ screen: VT100Screen) -> [Int64] {
        var result = [Int64]()
        screen.performBlock(joinedThreads: { _, ms, _ in
            result = ms.intervalTree.allObjects().compactMap { obj -> Int64? in
                guard let mark = obj as? VT100ScreenMark,
                      mark.isPrompt,
                      let interval = mark.entry?.interval else {
                    return nil
                }
                return ms.absCoordRange(for: interval).start.y
            }.sorted()
        })
        return result
    }

    /// The prompt is on row 4 and the command wraps onto row 5, where the cursor is. Clearing from
    /// line 1 puts the wrapped line back on rows 1 and 2, so the prompt's text moves up by three
    /// rows, not by the four rows between the cursor and line 1. The prompt mark and every location
    /// on the prompt's row must move up by three rows with the text.
    func testClearingToEndWithTheCursorOnAWrappedRowMovesThePromptWithItsText() {
        let screen = makeScreen()
        typePromptAndCommand(screen, "echo hi")
        screen.performBlock(joinedThreads: { _, ms, _ in
            XCTAssertEqual(ms.currentGrid.cursor.y, 5, "precondition: the command wrapped")
            XCTAssertEqual(ms.commandStartCoord.y, 4, "precondition")
            XCTAssertEqual(ms.lastPromptLine, 4, "precondition")
        })
        XCTAssertEqual(promptMarkLines(screen), [4], "precondition")

        var commandStart = VT100GridAbsCoord(x: -2, y: -2)
        var promptRange = VT100GridAbsCoordRangeMake(-2, -2, -2, -2)
        var promptLine: Int64 = -2
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.clearFromAbsoluteLine(toEnd: 1)
            commandStart = ms.commandStartCoord
            promptRange = ms.currentPromptRange
            promptLine = ms.lastPromptLine
        })
        screen.waitForQueuedTokensForTesting()
        let rows = screen.compactLineDump().components(separatedBy: "\n")
        XCTAssertEqual(Array(rows.prefix(3)), ["A....", "$ ech", "o hi."],
                       "precondition: the wrapped line is back on rows 1 and 2")
        XCTAssertEqual(promptMarkLines(screen), [1], "the prompt mark should be on the prompt's row")
        XCTAssertEqual(commandStart.x, 2)
        XCTAssertEqual(commandStart.y, 1, "the command should start after the prompt, on row 1")
        XCTAssertEqual(promptRange.start.y, 1, VT100GridAbsCoordRangeDescription(promptRange))
        XCTAssertEqual(promptRange.end.y, 1, VT100GridAbsCoordRangeDescription(promptRange))
        XCTAssertEqual(promptLine, 1)
    }

    /// The prompt is on row 3 and the command wraps onto rows 4 and 5, with the cursor on row 5.
    /// Clearing from line 4, inside the wrapped line, puts the whole wrapped line back starting at
    /// line 4 and leaves rows up to 3 alone, so the prompt mark on row 3 must stay where it is.
    func testClearingToEndFromInsideTheCursorsWrappedLineLeavesThePromptMarkAlone() {
        let screen = makeScreen(lines: ["A", "B", "C"])
        typePromptAndCommand(screen, "echo hello")
        screen.performBlock(joinedThreads: { _, ms, _ in
            XCTAssertEqual(ms.currentGrid.cursor.y, 5, "precondition: the command wrapped twice")
        })
        XCTAssertEqual(promptMarkLines(screen), [3], "precondition")

        var commandStart = VT100GridAbsCoord(x: -2, y: -2)
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.clearFromAbsoluteLine(toEnd: 4)
            commandStart = ms.commandStartCoord
        })
        screen.waitForQueuedTokensForTesting()
        XCTAssertEqual(promptMarkLines(screen), [3], "the prompt mark is above the removed lines")
        XCTAssertEqual(commandStart.x, 2)
        XCTAssertEqual(commandStart.y, 3)
    }
}
