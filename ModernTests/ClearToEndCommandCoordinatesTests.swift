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

    /// The prompt range kept inside the only prompt mark in the interval tree.
    private func promptMarkPromptRange(_ screen: VT100Screen) -> VT100GridAbsCoordRange {
        var result = VT100GridAbsCoordRangeMake(-2, -2, -2, -2)
        screen.performBlock(joinedThreads: { _, ms, _ in
            let marks = ms.intervalTree.allObjects().compactMap { $0 as? VT100ScreenMark }.filter { $0.isPrompt }
            XCTAssertEqual(marks.count, 1)
            if let mark = marks.first {
                result = mark.promptRange
            }
        })
        return result
    }

    /// The command range kept inside the only prompt mark in the interval tree.
    private func promptMarkCommandRange(_ screen: VT100Screen) -> VT100GridAbsCoordRange {
        var result = VT100GridAbsCoordRangeMake(-2, -2, -2, -2)
        screen.performBlock(joinedThreads: { _, ms, _ in
            let marks = ms.intervalTree.allObjects().compactMap { $0 as? VT100ScreenMark }.filter { $0.isPrompt }
            XCTAssertEqual(marks.count, 1)
            if let mark = marks.first {
                result = mark.commandRange
            }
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

    /// The same screen. The prompt mark keeps its own prompt range and command range, which were on
    /// rows 4 and 5 before the clear. They must move up by three rows with the text, as the mark
    /// does, and not become unknown.
    func testClearingToEndAboveTheCursorsWrappedLineMovesTheRangesKeptInItsPromptMark() {
        let screen = makeScreen()
        typePromptAndCommand(screen, "echo hi")
        let promptRangeBefore = promptMarkPromptRange(screen)
        let commandRangeBefore = promptMarkCommandRange(screen)
        XCTAssertTrue(VT100GridAbsCoordRangeEquals(promptRangeBefore, VT100GridAbsCoordRangeMake(0, 4, 2, 4)),
                      "precondition: " + VT100GridAbsCoordRangeDescription(promptRangeBefore))
        XCTAssertTrue(VT100GridAbsCoordRangeEquals(commandRangeBefore, VT100GridAbsCoordRangeMake(2, 4, 4, 5)),
                      "precondition: " + VT100GridAbsCoordRangeDescription(commandRangeBefore))

        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.clearFromAbsoluteLine(toEnd: 1)
        })
        screen.waitForQueuedTokensForTesting()
        let promptRange = promptMarkPromptRange(screen)
        let commandRange = promptMarkCommandRange(screen)
        XCTAssertTrue(VT100GridAbsCoordRangeEquals(promptRange, VT100GridAbsCoordRangeMake(0, 1, 2, 1)),
                      VT100GridAbsCoordRangeDescription(promptRange))
        XCTAssertTrue(VT100GridAbsCoordRangeEquals(commandRange, VT100GridAbsCoordRangeMake(2, 1, 4, 2)),
                      VT100GridAbsCoordRangeDescription(commandRange))
    }

    /// The prompt is on row 3 and the command “echo hello” wraps onto rows 4 and 5. The user
    /// erases the whole command and types “x” at the same prompt. The prompt range kept in the
    /// mark must end where the new command starts, on row 3, not on row 5, where the erased
    /// command ended.
    func testRetypingAWrappedCommandKeepsThePromptRangeOnThePromptsRow() {
        let screen = makeScreen(lines: ["A", "B", "C"])
        typePromptAndCommand(screen, "echo hello")
        let commandRangeBefore = promptMarkCommandRange(screen)
        XCTAssertTrue(VT100GridAbsCoordRangeEquals(commandRangeBefore, VT100GridAbsCoordRangeMake(2, 3, 2, 5)),
                      "precondition: " + VT100GridAbsCoordRangeDescription(commandRangeBefore))
        // Erase rows 5 and 4 and then the command's part of row 3, leaving the cursor after the
        // prompt, and type the new command.
        feed(screen, "\u{1b}[6;1H\u{1b}[K\u{1b}[5;1H\u{1b}[K\u{1b}[4;3H\u{1b}[K")
        feed(screen, "x")
        XCTAssertEqual(screen.compactLineDumpWithHistory(),
                       ["A....", "B....", "C....", "$ x..", ".....", "....."].joined(separator: "\n"),
                       "precondition")
        let promptRange = promptMarkPromptRange(screen)
        XCTAssertTrue(VT100GridAbsCoordRangeEquals(promptRange, VT100GridAbsCoordRangeMake(0, 3, 2, 3)),
                      VT100GridAbsCoordRangeDescription(promptRange))
    }

    /// The prompt is on row 3 and the command wraps onto rows 4 and 5, with the cursor on row 5.
    /// Clearing from line 4, inside the wrapped line, must keep the line being typed once, where it
    /// is: the lines from line 4 on that are not part of it go, and the line's first row stays. The
    /// prompt mark, the command start and the prompt range stay on row 3 with the kept text.
    func testClearingToEndFromInsideTheCursorsWrappedLineKeepsTheLineOnce() {
        let screen = makeScreen(lines: ["A", "B", "C"])
        typePromptAndCommand(screen, "echo hello")
        screen.performBlock(joinedThreads: { _, ms, _ in
            XCTAssertEqual(ms.currentGrid.cursor.y, 5, "precondition: the command wrapped twice")
        })
        XCTAssertEqual(promptMarkLines(screen), [3], "precondition")
        XCTAssertTrue(VT100GridAbsCoordRangeEquals(promptMarkPromptRange(screen), VT100GridAbsCoordRangeMake(0, 3, 2, 3)),
                      "precondition: " + VT100GridAbsCoordRangeDescription(promptMarkPromptRange(screen)))

        var commandStart = VT100GridAbsCoord(x: -2, y: -2)
        var promptRange = VT100GridAbsCoordRangeMake(-2, -2, -2, -2)
        var promptLine: Int64 = -2
        var cursor = VT100GridCoord(x: -2, y: -2)
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.clearFromAbsoluteLine(toEnd: 4)
            commandStart = ms.commandStartCoord
            promptRange = ms.currentPromptRange
            promptLine = ms.lastPromptLine
            cursor = ms.currentGrid.cursor
        })
        screen.waitForQueuedTokensForTesting()
        XCTAssertEqual(screen.compactLineDumpWithHistory(),
                       ["A....",
                        "B....",
                        "C....",
                        "$ ech",
                        "o hel",
                        "lo..."].joined(separator: "\n"),
                       "the line being typed appears once, where it was")
        XCTAssertEqual(cursor.x, 2)
        XCTAssertEqual(cursor.y, 5, "the cursor stays after the command")
        XCTAssertEqual(promptMarkLines(screen), [3], "the prompt mark stays on the prompt's row")
        let markPromptRange = promptMarkPromptRange(screen)
        XCTAssertEqual(markPromptRange.start.x, 0, VT100GridAbsCoordRangeDescription(markPromptRange))
        XCTAssertEqual(markPromptRange.start.y, 3,
                       "the prompt range kept in the mark still starts at the prompt: " +
                       VT100GridAbsCoordRangeDescription(markPromptRange))
        XCTAssertEqual(markPromptRange.end.x, 2, VT100GridAbsCoordRangeDescription(markPromptRange))
        XCTAssertEqual(markPromptRange.end.y, 3,
                       "the prompt range kept in the mark ends where the command starts: " +
                       VT100GridAbsCoordRangeDescription(markPromptRange))
        XCTAssertEqual(commandStart.x, 2)
        XCTAssertEqual(commandStart.y, 3, "the command starts after the prompt, on row 3")
        XCTAssertEqual(promptRange.start.y, 3, VT100GridAbsCoordRangeDescription(promptRange))
        XCTAssertEqual(promptRange.end.y, 3, VT100GridAbsCoordRangeDescription(promptRange))
        XCTAssertEqual(promptLine, 3)
    }

    /// The same with history above the screen, so the absolute line numbers differ from the screen
    /// rows: the prompt is on absolute line 5 (row 3) and the command wraps onto lines 6 and 7.
    /// Clearing from line 6 keeps the line being typed once, starting on line 5.
    func testClearingToEndFromInsideTheCursorsWrappedLineWithHistory() {
        let screen = makeScreen(lines: ["A", "B", "C", "D", "E"])
        typePromptAndCommand(screen, "echo hello")
        var firstScreenLine: Int64 = -1
        screen.performBlock(joinedThreads: { _, ms, _ in
            XCTAssertEqual(ms.numberOfScrollbackLines, 2, "precondition: two lines scrolled into history")
            XCTAssertEqual(ms.currentGrid.cursor.y, 5, "precondition")
            firstScreenLine = Int64(ms.numberOfScrollbackLines) + ms.cumulativeScrollbackOverflow
        })
        XCTAssertEqual(promptMarkLines(screen), [5], "precondition")

        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.clearFromAbsoluteLine(toEnd: firstScreenLine + 4)
        })
        screen.waitForQueuedTokensForTesting()
        XCTAssertEqual(screen.compactLineDumpWithHistory(),
                       ["A....",
                        "B....",
                        "C....",
                        "D....",
                        "E....",
                        "$ ech",
                        "o hel",
                        "lo..."].joined(separator: "\n"))
        XCTAssertEqual(promptMarkLines(screen), [5])
    }

    /// The prompt is on absolute line 5 and the command wraps over seven rows, so the prompt's row
    /// has scrolled into the scrollback while the rest of the line is on the screen. Clearing from
    /// line 7, the screen's second row, removes the line's first row from the scrollback and puts
    /// the whole line back from there, so nothing visible changes.
    func testClearingToEndFromInsideTheCursorsWrappedLineThatStartsInTheScrollback() {
        let screen = makeScreen(lines: ["A", "B", "C", "D", "E"])
        typePromptAndCommand(screen, "echo " + String(repeating: "x", count: 27))
        let expected = ["A....",
                        "B....",
                        "C....",
                        "D....",
                        "E....",
                        "$ ech",
                        "o xxx",
                        "xxxxx",
                        "xxxxx",
                        "xxxxx",
                        "xxxxx",
                        "xxxx."].joined(separator: "\n")
        XCTAssertEqual(screen.compactLineDumpWithHistory(), expected, "precondition")
        screen.performBlock(joinedThreads: { _, ms, _ in
            XCTAssertEqual(ms.numberOfScrollbackLines, 6, "precondition: the prompt's row is in the scrollback")
            XCTAssertEqual(ms.cumulativeScrollbackOverflow, 0, "precondition")
        })
        XCTAssertEqual(promptMarkLines(screen), [5], "precondition")

        var commandStart = VT100GridAbsCoord(x: -2, y: -2)
        var promptRange = VT100GridAbsCoordRangeMake(-2, -2, -2, -2)
        var promptLine: Int64 = -2
        var cursor = VT100GridCoord(x: -2, y: -2)
        var scrollbackLines: Int32 = -2
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.clearFromAbsoluteLine(toEnd: 7)
            commandStart = ms.commandStartCoord
            promptRange = ms.currentPromptRange
            promptLine = ms.lastPromptLine
            cursor = ms.currentGrid.cursor
            scrollbackLines = ms.numberOfScrollbackLines
        })
        screen.waitForQueuedTokensForTesting()
        XCTAssertEqual(screen.compactLineDumpWithHistory(), expected,
                       "the line being typed appears once, where it was")
        XCTAssertEqual(scrollbackLines, 6)
        XCTAssertEqual(cursor.x, 4)
        XCTAssertEqual(cursor.y, 5, "the cursor stays after the command")
        XCTAssertEqual(promptMarkLines(screen), [5], "the prompt mark stays on the prompt's row")
        let markPromptRange = promptMarkPromptRange(screen)
        XCTAssertEqual(markPromptRange.start.x, 0, VT100GridAbsCoordRangeDescription(markPromptRange))
        XCTAssertEqual(markPromptRange.start.y, 5, VT100GridAbsCoordRangeDescription(markPromptRange))
        XCTAssertEqual(commandStart.x, 2)
        XCTAssertEqual(commandStart.y, 5)
        XCTAssertEqual(promptRange.start.y, 5, VT100GridAbsCoordRangeDescription(promptRange))
        XCTAssertEqual(promptRange.end.y, 5, VT100GridAbsCoordRangeDescription(promptRange))
        XCTAssertEqual(promptLine, 5)
    }

    /// The user moved the cursor two columns left within the command, which wraps onto rows 4 and
    /// 5. Clearing from line 4 keeps the line where it is, and the cursor must stay where the
    /// shell's line editor thinks it is, not move to the end of the restored text.
    func testClearingToEndFromInsideTheCursorsWrappedLineKeepsTheCursorsColumn() {
        let screen = makeScreen(lines: ["A", "B", "C"])
        typePromptAndCommand(screen, "echo hello!!")
        feed(screen, "\u{1b}[2D")
        screen.performBlock(joinedThreads: { _, ms, _ in
            XCTAssertEqual(ms.currentGrid.cursor.x, 2, "precondition")
            XCTAssertEqual(ms.currentGrid.cursor.y, 5, "precondition")
        })
        var cursor = VT100GridCoord(x: -2, y: -2)
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.clearFromAbsoluteLine(toEnd: 4)
            cursor = ms.currentGrid.cursor
        })
        screen.waitForQueuedTokensForTesting()
        XCTAssertEqual(screen.compactLineDumpWithHistory(),
                       ["A....", "B....", "C....", "$ ech", "o hel", "lo!!."].joined(separator: "\n"))
        XCTAssertEqual(cursor.x, 2)
        XCTAssertEqual(cursor.y, 5)
    }

    /// The same when the line moves up: the command wraps onto rows 4 and 5 with the cursor moved
    /// two columns left on row 5. Clearing from line 1 puts the line back on rows 1 and 2, and the
    /// cursor moves up with its text.
    func testClearingToEndAboveTheCursorsWrappedLineKeepsTheCursorsColumn() {
        let screen = makeScreen()
        typePromptAndCommand(screen, "echo hi")
        feed(screen, "\u{1b}[2D")
        screen.performBlock(joinedThreads: { _, ms, _ in
            XCTAssertEqual(ms.currentGrid.cursor.x, 2, "precondition")
            XCTAssertEqual(ms.currentGrid.cursor.y, 5, "precondition")
        })
        var cursor = VT100GridCoord(x: -2, y: -2)
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.clearFromAbsoluteLine(toEnd: 1)
            cursor = ms.currentGrid.cursor
        })
        screen.waitForQueuedTokensForTesting()
        XCTAssertEqual(cursor.x, 2)
        XCTAssertEqual(cursor.y, 2)
    }

    /// The prompt is on row 4 and the command wraps onto row 5. Clearing from line 3 puts the
    /// wrapped line back on rows 3 and 4, one row up, so the line's new rows overlap its old ones.
    /// The prompt and command ranges kept in the prompt mark must describe the rows where the text
    /// ends up, not ranges built from the command start's old row.
    func testClearingToEndOneRowAboveTheCursorsWrappedLineKeepsTheRangesInItsPromptMark() {
        let screen = makeScreen()
        typePromptAndCommand(screen, "echo hi")
        XCTAssertTrue(VT100GridAbsCoordRangeEquals(promptMarkCommandRange(screen), VT100GridAbsCoordRangeMake(2, 4, 4, 5)),
                      "precondition: " + VT100GridAbsCoordRangeDescription(promptMarkCommandRange(screen)))

        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.clearFromAbsoluteLine(toEnd: 3)
        })
        screen.waitForQueuedTokensForTesting()
        let rows = screen.compactLineDump().components(separatedBy: "\n")
        XCTAssertEqual(Array(rows.prefix(5)), ["A....", "B....", "C....", "$ ech", "o hi."],
                       "precondition: the wrapped line is back on rows 3 and 4")
        XCTAssertEqual(promptMarkLines(screen), [3], "precondition: the prompt mark moved up with its text")
        let promptRange = promptMarkPromptRange(screen)
        let commandRange = promptMarkCommandRange(screen)
        XCTAssertTrue(VT100GridAbsCoordRangeEquals(promptRange, VT100GridAbsCoordRangeMake(0, 3, 2, 3)),
                      VT100GridAbsCoordRangeDescription(promptRange))
        XCTAssertTrue(VT100GridAbsCoordRangeEquals(commandRange, VT100GridAbsCoordRangeMake(2, 3, 4, 4)),
                      VT100GridAbsCoordRangeDescription(commandRange))
    }

    /// The prompt and command fill row 3 exactly, “x” wrapped onto row 4 and was then erased with a
    /// backspace and EL, so the cursor is at the start of the empty row 4 and row 3 still ends with
    /// a soft wrap. Clearing from line 4 must leave the screen as it was: a character typed next
    /// continues the same logical line.
    func testClearingToEndWithTheCursorOnTheEmptyRowAfterAWrapKeepsTheWrap() {
        let screen = makeScreen(lines: ["A", "B", "C"])
        typePromptAndCommand(screen, "abc")
        feed(screen, "x\u{08}\u{1b}[K")
        screen.performBlock(joinedThreads: { _, ms, _ in
            XCTAssertEqual(ms.currentGrid.cursor.x, 0, "precondition")
            XCTAssertEqual(ms.currentGrid.cursor.y, 4, "precondition")
        })
        var cursor = VT100GridCoord(x: -2, y: -2)
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.clearFromAbsoluteLine(toEnd: 4)
            cursor = ms.currentGrid.cursor
        })
        XCTAssertEqual(cursor.x, 0)
        XCTAssertEqual(cursor.y, 4, "the cursor stays at the start of the empty row after the wrap")
        screen.waitForQueuedTokensForTesting()
        feed(screen, "y")
        XCTAssertEqual(screen.compactLineDumpWithHistory(),
                       ["A....", "B....", "C....", "$ abc", "y....", "....."].joined(separator: "\n"))
        var wrapped = false
        var commandStart = VT100GridAbsCoord(x: -2, y: -2)
        screen.performBlock(joinedThreads: { _, ms, _ in
            wrapped = ms.currentGrid.screenChars(atLineNumber: 3)[5].code == unichar(EOL_SOFT)
            commandStart = ms.commandStartCoord
        })
        XCTAssertTrue(wrapped, "row 3 still wraps softly onto row 4, so “$ abcy” is one line")
        XCTAssertEqual(commandStart.x, 2)
        XCTAssertEqual(commandStart.y, 3)
    }

    /// Makes the screen of the test above (the prompt and “abc” fill row `promptRow` exactly and
    /// the row wraps softly onto the empty row below it) and then moves the cursor up onto the
    /// full row, to its last column, as a line editor does when the user presses the left arrow
    /// key there.
    private func makeScreenWithTheCursorOnAFullWrappedRow(lines: [String]) -> VT100Screen {
        let screen = makeScreen(lines: lines)
        typePromptAndCommand(screen, "abc")
        feed(screen, "x\u{08}\u{1b}[K\u{1b}[A\u{1b}[5G")
        let promptRow = Int32(lines.count)
        screen.performBlock(joinedThreads: { _, ms, _ in
            XCTAssertEqual(ms.currentGrid.cursor.x, 4, "precondition")
            XCTAssertEqual(ms.currentGrid.cursor.y, promptRow, "precondition")
            XCTAssertEqual(ms.currentGrid.screenChars(atLineNumber: promptRow)[5].code, unichar(EOL_SOFT),
                           "precondition: the full row wraps softly")
        })
        return screen
    }

    /// Whether row `row` of the screen ends in a soft wrap.
    private func rowWrapsSoftly(_ screen: VT100Screen, _ row: Int32) -> Bool {
        var result = false
        screen.performBlock(joinedThreads: { _, ms, _ in
            result = ms.currentGrid.screenChars(atLineNumber: row)[5].code == unichar(EOL_SOFT)
        })
        return result
    }

    /// The cursor is on the full row 3, which wraps softly onto the empty row 4. Clearing from
    /// line 3 puts the line back where it was: row 3 must still wrap, so that text typed past its
    /// end continues the same line, and the cursor stays on its column of row 3.
    func testClearingToEndWithTheCursorOnAFullWrappedRowKeepsTheWrap() {
        let screen = makeScreenWithTheCursorOnAFullWrappedRow(lines: ["A", "B", "C"])
        var cursor = VT100GridCoord(x: -2, y: -2)
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.clearFromAbsoluteLine(toEnd: 3)
            cursor = ms.currentGrid.cursor
        })
        screen.waitForQueuedTokensForTesting()
        XCTAssertEqual(screen.compactLineDumpWithHistory(),
                       ["A....", "B....", "C....", "$ abc", ".....", "....."].joined(separator: "\n"))
        XCTAssertEqual(cursor.x, 4)
        XCTAssertEqual(cursor.y, 3)
        XCTAssertTrue(rowWrapsSoftly(screen, 3), "row 3 still wraps softly onto row 4")
    }

    /// The same when the line moves up: the full row is row 4 and clearing from line 1 puts the
    /// line back on row 1, which must wrap softly onto row 2, with the cursor on its column of
    /// row 1.
    func testClearingToEndAboveTheCursorOnAFullWrappedRowKeepsTheWrap() {
        let screen = makeScreenWithTheCursorOnAFullWrappedRow(lines: ["A", "B", "C", "D"])
        var cursor = VT100GridCoord(x: -2, y: -2)
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.clearFromAbsoluteLine(toEnd: 1)
            cursor = ms.currentGrid.cursor
        })
        screen.waitForQueuedTokensForTesting()
        XCTAssertEqual(screen.compactLineDumpWithHistory(),
                       ["A....", "$ abc", ".....", ".....", ".....", "....."].joined(separator: "\n"))
        XCTAssertEqual(cursor.x, 4)
        XCTAssertEqual(cursor.y, 1)
        XCTAssertTrue(rowWrapsSoftly(screen, 1), "row 1 wraps softly onto row 2")
    }

    /// The command wraps over seven rows from absolute line 5, so putting it back from the top of
    /// the screen scrolls one row into the scrollback. The user moved the cursor two columns left
    /// on the last row; it must end up there again, two columns left of the text's end, which
    /// needs the rows scrolled by the append taken into account.
    func testClearingToEndKeepsTheCursorsColumnWhenPuttingTheLineBackScrolls() {
        let screen = makeScreen(lines: ["A", "B", "C", "D", "E"])
        typePromptAndCommand(screen, "echo " + String(repeating: "x", count: 27))
        feed(screen, "\u{1b}[2D")
        screen.performBlock(joinedThreads: { _, ms, _ in
            XCTAssertEqual(ms.numberOfScrollbackLines, 6, "precondition")
            XCTAssertEqual(ms.currentGrid.cursor.x, 2, "precondition")
            XCTAssertEqual(ms.currentGrid.cursor.y, 5, "precondition")
        })
        var cursor = VT100GridCoord(x: -2, y: -2)
        var scrollbackLines: Int32 = -2
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.clearFromAbsoluteLine(toEnd: 7)
            cursor = ms.currentGrid.cursor
            scrollbackLines = ms.numberOfScrollbackLines
        })
        screen.waitForQueuedTokensForTesting()
        XCTAssertEqual(scrollbackLines, 6, "putting the line back scrolled its first row into the scrollback")
        XCTAssertEqual(cursor.x, 2)
        XCTAssertEqual(cursor.y, 5)
    }
}
