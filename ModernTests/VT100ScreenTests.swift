//
//  VT100ScreenTests.swift
//  iTerm2
//
//  Created by George Nachman on 5/10/25.
//

import XCTest
@testable import iTerm2SharedARC

class VT100ScreenTests: XCTestCase {
    private var session = FakeSession()
    private func fiveByFourScreenWithThreeLinesOneWrapped() -> VT100Screen {
        let screen = VT100Screen()
        session.screen = screen
        screen.delegate = session
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.terminalEnabled = true
            screen.destructivelySetScreenWidth(5, height: 4, mutableState: mutableState)
            mutableState.appendString(atCursor: "abcdefgh")
            mutableState.appendCarriageReturnLineFeed()
            mutableState.appendString(atCursor: "ijkl")
            mutableState.appendCarriageReturnLineFeed()
        })
        return screen
    }

    // The reentrant-safe variant used to run its block inline, without joining, whenever it was
    // not inside a side effect, racing with token execution.
    func testReentrantSafeJoinActuallyJoins() {
        let screen = fiveByFourScreenWithThreeLinesOneWrapped()
        var joined = false
        screen.performBlock(joinedThreadsReentrantSafe: { _, mutableState, _ in
            joined = mutableState.performingJoinedBlock
        })
        XCTAssertTrue(joined)
    }

    // A tmux line counts against the gateway's budget from when it is handed to the main queue
    // until main has handled it. Otherwise the gateway keeps reading while main is behind and
    // overshoots the budget, then stops reading for seconds while the panes catch up.
    func testTmuxLineCountsAgainstBudgetUntilMainHandlesIt() {
        let screen = fiveByFourScreenWithThreeLinesOneWrapped()
        let budget = ByteBudget(capacity: 1000)
        screen.setTmuxInputBudget(budget)
        let line = "%output %1 hello"
        var inUseWhileHandling: Int?
        session.tmuxInputHandler = { _ in
            inUseWhileHandling = budget.inUse
        }
        let token = VT100Token()
        token.type = TMUX_LINE
        token.string = line
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.terminalHandleTmuxInput(token)
        })
        XCTAssertEqual(budget.inUse, line.utf16.count)

        let handled = expectation(description: "Main handled the line")
        DispatchQueue.main.async { handled.fulfill() }
        wait(for: [handled], timeout: 10)
        XCTAssertEqual(inUseWhileHandling, line.utf16.count)
        XCTAssertEqual(budget.inUse, 0)
    }

    private func fiveByNineScreenWithEmptyLineAtTop() -> VT100Screen {
        let screen = VT100Screen()
        session.screen = screen
        screen.delegate = session
        screen.performBlock(joinedThreads: { terminal, mutableState, _ in
            mutableState.terminalEnabled = true
            mutableState.terminal!.termType = "xterm"
            screen.destructivelySetScreenWidth(5, height: 9, mutableState: mutableState)
            mutableState.maxScrollbackLines = 10;
            for line in ["", "abcdefgh", "", "ijkl"] {
                mutableState.appendString(atCursor: line)
                mutableState.appendCarriageReturnLineFeed()
            }
        })
        XCTAssertEqual(screen.compactLineDumpWithHistory(),
                       ".....\n" +
                       "abcde\n" +
                       "fgh..\n" +
                       ".....\n" +
                       "ijkl.\n" +
                       ".....\n" +
                       ".....\n" +
                       ".....\n" +
                       ".....")
        return screen;
    }

    func testResizeNotes() {
        // Put a note on the primary grid, switch to alt, resize width, swap back to primary. Note should
        // still be there.
        let screen = fiveByFourScreenWithThreeLinesOneWrapped()
        XCTAssertEqual(screen.immutableState.currentGrid.compactLineDump(),
                       "abcde\n" +
                       "fgh..\n" +
                       "ijkl.\n" +
                       ".....");
        let note = PTYAnnotation()
        screen.addNote(note, in: VT100GridCoordRangeMake(0, 1, 2, 1), focus: false, visible: false)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.showAltBuffer()
        })
        screen.size = VT100GridSizeMake(4, 4)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.showPrimaryBuffer()
        })
        XCTAssertEqual(screen.immutableState.currentGrid.compactLineDump(),
                       "abcd\n" +
                       "efgh\n" +
                       "ijkl\n" +
                       "....");

        let notes = screen.annotations(in: VT100GridCoordRangeMake(0, 0, 5, 3))!
        XCTAssertEqual(notes.count, 1)
        XCTAssertTrue(notes[0].progenitor === note)
        let range = screen.coordRange(ofAnnotation: note)
        XCTAssertEqual(range, VT100GridCoordRangeMake(1, 1, 3, 1))
    }

    func testSwitchingScreenBuffersRefreshesChangedKeyReportingFlags() {
        let screen = screen(width: 80, height: 24)

        feed(screen, "\u{1b}[>1u")
        feed(screen, "\u{1b}[?1049h")
        feed(screen, "\u{1b}[>2u")

        session.keyReportingFlagsAtChange.removeAll()
        feed(screen, "\u{1b}[?1049l")
        XCTAssertEqual(session.keyReportingFlagsAtChange, [.disambiguateEscape])

        session.keyReportingFlagsAtChange.removeAll()
        feed(screen, "\u{1b}[?1049h")
        XCTAssertEqual(session.keyReportingFlagsAtChange, [.reportAllEventTypes])
    }

    func testSwitchingScreenBuffersDoesNotRefreshUnchangedKeyReportingFlags() {
        let screen = screen(width: 80, height: 24)

        feed(screen, "\u{1b}[?1049h")
        feed(screen, "\u{1b}[?1049l")
        XCTAssertTrue(session.keyReportingFlagsAtChange.isEmpty)

        // Each screen has its own flags, so give both the same value.
        feed(screen, "\u{1b}[=1;1u")
        feed(screen, "\u{1b}[?1049h")
        feed(screen, "\u{1b}[=1;1u")
        feed(screen, "\u{1b}[?1049l")
        session.keyReportingFlagsAtChange.removeAll()
        feed(screen, "\u{1b}[?1049h")
        feed(screen, "\u{1b}[?1049l")
        XCTAssertTrue(session.keyReportingFlagsAtChange.isEmpty)
    }

    private func waitUntil(_ screen: VT100Screen,
                           timeout: TimeInterval = 10,
                           file: StaticString = #filePath,
                           line: UInt = #line,
                           _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            screen.performBlock(joinedThreads: { _, _, _ in })
            if condition() {
                return
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        XCTFail("Timed out waiting for condition", file: file, line: line)
    }

    private func fileSequence(name: String, payload: Data, inline: Bool) -> String {
        let encodedName = name.data(using: .utf8)!.base64EncodedString()
        let body = payload.base64EncodedString(options: [.lineLength76Characters, .endLineWithLineFeed])
        let inlineArg = inline ? ";inline=1" : ""
        return "\u{1b}]1337;File=name=\(encodedName);size=\(payload.count)\(inlineArg):\(body)\u{07}"
    }

    // F-720: declining “Allow Terminal-Initiated Download?” drew the whole base64 payload.
    func testDeclinedDownloadDiscardsPayload() {
        declinedFileTest(inline: false)
    }

    // Same for “Allow Terminal-Initiated Display?”.
    func testDeclinedInlineFileDiscardsPayload() {
        declinedFileTest(inline: true)
    }

    private func declinedFileTest(inline: Bool) {
        let screen = screen(width: 20, height: 6)
        session.allowsDownloads = false
        let payload = Data((0..<300).map { UInt8(truncatingIfNeeded: $0 * 7) })
        feed(screen, "before\r\n" + fileSequence(name: "f.bin", payload: payload, inline: inline) + "after")
        waitUntil(screen) {
            screen.compactLineDump().contains("after")
        }
        XCTAssertEqual(session.downloadConfirmationRequests, 1)
        XCTAssertEqual(screen.compactLineDump(),
                       "before..............\n" +
                       "after...............\n" +
                       "....................\n" +
                       "....................\n" +
                       "....................\n" +
                       "....................")

        // The terminal is back to normal: another file is asked about and text after it shows.
        feed(screen, "\r\n" + fileSequence(name: "g.bin", payload: payload, inline: inline) + "more")
        waitUntil(screen) {
            screen.compactLineDump().contains("more")
        }
        XCTAssertEqual(session.downloadConfirmationRequests, 2)
        XCTAssertEqual(screen.compactLineDump(),
                       "before..............\n" +
                       "after...............\n" +
                       "more................\n" +
                       "....................\n" +
                       "....................\n" +
                       "....................")

        // While a declined payload is still arriving there is no download for ^C to abort.
        var partial = fileSequence(name: "h.bin", payload: payload, inline: inline)
        partial.removeLast()
        feed(screen, partial)
        waitUntil(screen) {
            session.downloadConfirmationRequests == 3
        }
        // The answer reaches the terminal on the mutation queue after the prompt returns, so
        // read it there in a later join, once that has run.
        var receiving = true
        screen.performBlock(joinedThreads: { terminal, _, _ in
            receiving = terminal!.receivingFile
        })
        XCTAssertFalse(receiving)
        feed(screen, "\u{07}end")
        waitUntil(screen) {
            screen.compactLineDump().contains("end")
        }
        XCTAssertEqual(screen.compactLineDump(),
                       "before..............\n" +
                       "after...............\n" +
                       "moreend.............\n" +
                       "....................\n" +
                       "....................\n" +
                       "....................")
    }

    private func screen(width: Int32, height: Int32) -> VT100Screen {
        let screen = VT100Screen()
        session.screen = screen
        screen.delegate = session
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.terminalEnabled = true
            mutableState.terminal!.termType = "xterm"
            screen.destructivelySetScreenWidth(width, height: height, mutableState: mutableState)
        })
        return screen
    }

    private func setSelectionRange(_ selectionRange: VT100GridCoordRange, width: Int32) {
        session.selection.clear()
        let theRange = VT100GridWindowedRangeMake(selectionRange, 0, 0)
        let theSub =
        iTermSubSelection.init(absRange: VT100GridAbsWindowedRangeFromRelative(theRange, 0),
                               mode: .kiTermSelectionModeCharacter,
                               width: width)
        session.selection.add(theSub)
    }

    private func appendLinesNoNewline(_ lines: [String], screen: VT100Screen) {
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            for (i, line) in lines.enumerated() {
                mutableState.appendString(atCursor: line)
                if i + 1 != lines.count {
                    mutableState.appendCarriageReturnLineFeed()
                }
            }
        })
    }

    private func feed(_ screen: VT100Screen, _ string: String) {
        screen.inject(string.data(using: .utf8)!)
        screen.waitForQueuedTokensForTesting()
    }

    // The per-row cache's combined screenCharArrayForLine:contentIdentity: must
    // return exactly what the two separate calls (screenCharArrayForLine: and
    // contentIdentityForLine:) return, for every displayed line across the history
    // and grid boundary. Guards the single-pass fold against copy-paste drift.
    func testScreenCharArrayForLineContentIdentityMatchesSeparateCalls() {
        let screen = fiveByFourScreenWithThreeLinesOneWrapped()
        appendLinesNoNewline(["hello world"], screen: screen)
        for line in 0..<screen.numberOfLines() {
            var combinedIdentity = iTermRowContentIdentity()
            let combinedSCA = screen.screenCharArray(forLine: line, contentIdentity: &combinedIdentity)
            let separateIdentity = screen.contentIdentity(forLine: line)
            let separateSCA = screen.screenCharArray(forLine: line)
            XCTAssertEqual(combinedIdentity.generation, separateIdentity.generation, "line \(line) generation")
            XCTAssertEqual(combinedIdentity.mutationCount, separateIdentity.mutationCount, "line \(line) mutationCount")
            XCTAssertEqual(combinedIdentity.remainder, separateIdentity.remainder, "line \(line) remainder")
            XCTAssertEqual(combinedIdentity.width, separateIdentity.width, "line \(line) width")
            XCTAssertEqual(combinedIdentity.source, separateIdentity.source, "line \(line) source")
            XCTAssertEqual(combinedIdentity.eligibleForDWC, separateIdentity.eligibleForDWC, "line \(line) eligibleForDWC")
            XCTAssertEqual(combinedSCA.stringValue, separateSCA.stringValue, "line \(line) content")
        }
    }

    func testResizeNoteInPrimaryWhileInAltAndSomeHistory() {
        // Put a note on the primary grid, switch to alt, resize width, swap back to primary. Note should
        // still be there.
        let screen = fiveByFourScreenWithThreeLinesOneWrapped()
        appendLinesNoNewline([ "hello world" ], screen: screen)

        XCTAssertEqual(screen.compactLineDumpWithHistory(),
                       "abcde\n" +   // history
                       "fgh..\n" +   // history
                       "ijkl.\n" +
                       "hello\n" +
                       " worl\n" +
                       "d....")
        let note = PTYAnnotation()
        screen.addNote(note, in: VT100GridCoordRangeMake(0, 2, 2, 2), focus: true, visible: true)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.showAltBuffer()
        })
        screen.size = VT100GridSizeMake(4, 4)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.showPrimaryBuffer()
        })

        XCTAssertEqual(screen.compactLineDumpWithHistory(),
                       "abcd\n" +  // history
                       "efgh\n" +  // history
                       "ijkl\n" +
                       "hell\n" +
                       "o wo\n" +
                       "rld.")
        let notes = screen.annotations(in: VT100GridCoordRangeMake(0, 0, 5, 3))!
        XCTAssertEqual(notes.count, 1)
        XCTAssertTrue(notes[0].progenitor === note)
        let range = screen.coordRange(ofAnnotation: note)
        XCTAssertEqual(range, VT100GridCoordRangeMake(0, 2, 2, 2))
    }

    func testResizeNoteInPrimaryWhileInAltAndPushingSomePrimaryIncludingWholeNoteIntoHistory() {
        let screen = fiveByFourScreenWithThreeLinesOneWrapped()
        appendLinesNoNewline(["hello world"], screen: screen)

        XCTAssertEqual(screen.compactLineDumpWithHistory(),
                       "abcde\n" +   // history
                       "fgh..\n" +   // history
                       "ijkl.\n" +
                       "hello\n" +
                       " worl\n" +
                       "d....")
        let note = PTYAnnotation()
        screen.addNote(note, in: VT100GridCoordRangeMake(0, 2, 2, 2), focus: true, visible: true)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.showAltBuffer()
        })
        screen.size = VT100GridSizeMake(3, 4)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.showPrimaryBuffer()
        })
        XCTAssertEqual(screen.compactLineDumpWithHistory(),
                       "abc\n" +
                       "def\n" +
                       "gh.\n" +
                       "ijk\n" +
                       "l..\n" +
                       "hel\n" +
                       "lo \n" +
                       "wor\n" +
                       "ld.")
        let notes = screen.annotations(in: VT100GridCoordRangeMake(0, 0, 8, 3))!
        XCTAssertEqual(notes.count, 1);
        XCTAssertTrue(notes[0].progenitor === note)
        let range = screen.coordRange(ofAnnotation: note)
        XCTAssertEqual(range, VT100GridCoordRangeMake(0, 3, 2, 3))
    }

    func testResizeNoteInPrimaryWhileInAltAndPushingSomePrimaryIncludingPartOfNoteIntoHistory() {
        let screen = fiveByFourScreenWithThreeLinesOneWrapped()
        appendLinesNoNewline(["hello world"], screen: screen)
        XCTAssertEqual(screen.compactLineDumpWithHistory(),
                       "abcde\n" +
                       "fgh..\n" +
                       "ijkl.\n" +
                       "hello\n" +
                       " worl\n" +
                       "d....")
        let note = PTYAnnotation()
        screen.addNote(note, in: VT100GridCoordRangeMake(0, 2, 5, 3), focus: true, visible: true)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.showAltBuffer()
        })
        screen.size = VT100GridSizeMake(3, 4)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.showPrimaryBuffer()
        })
        XCTAssertEqual(screen.compactLineDumpWithHistory(),
                       "abc\n" +
                       "def\n" +
                       "gh.\n" +
                       "ijk\n" +
                       "l..\n" +
                       "hel\n" +
                       "lo \n" +
                       "wor\n" +
                       "ld.")
        let notes = screen.annotations(in: VT100GridCoordRangeMake(0, 0, 8, 3))!
        XCTAssertEqual(notes.count, 1);
        XCTAssertTrue(notes[0].progenitor === note)
        let range = screen.coordRange(ofAnnotation: note)
        XCTAssertEqual(range, VT100GridCoordRangeMake(0, 3, 2, 6))
    }

    private func showAltAndUppercase(_ screen: VT100Screen) {
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            let temp = mutableState.currentGrid.copy()
            mutableState.showAltBuffer()
            for y in 0..<screen.height() {
                let lineIn = temp!.screenChars(atLineNumber: y)!
                let lineOut = mutableState.currentGrid.screenChars(atLineNumber: y)!
                for x in 0..<Int(screen.width()) {
                    lineOut[x] = lineIn[x]
                    var c = lineIn[x].code;
                    if isalpha(Int32(c)) != 0 {
                        c -= 32
                    }
                    lineOut[x].code = c
                }
                let w = Int(screen.width())
                lineOut[w] = lineIn[w]
            }
        })
    }

    func testResizeNoteInAlternateThatGetsTruncatedByShrinkage() {
        let screen = fiveByFourScreenWithThreeLinesOneWrapped()
        appendLinesNoNewline(["hello world"], screen: screen)
        XCTAssertEqual(screen.compactLineDumpWithHistory(),
                       "abcde\n" +
                       "fgh..\n" +
                       "ijkl.\n" +
                       "hello\n" +
                       " worl\n" +
                       "d....")
        showAltAndUppercase(screen)
        let note = PTYAnnotation()
        screen.addNote(note,
                       in: VT100GridCoordRangeMake(0, 1, 5, 3),
                       focus: true,
                       visible: true)
        screen.size = VT100GridSizeMake(3, 4)
        XCTAssertEqual(screen.compactLineDumpWithHistory(),
                       "abc\n" +
                       "def\n" +
                       "gh.\n" +
                       "ijk\n" +
                       "l..\n" +
                       "HEL\n" +
                       "LO \n" +
                       "WOR\n" +
                       "LD.")
        let notes = screen.annotations(in: VT100GridCoordRangeMake(0, 0, 3, 6))!
        XCTAssertEqual(notes.count, 1);
        XCTAssertTrue(notes[0].progenitor === note)
        let range = screen.coordRange(ofAnnotation: note)
        XCTAssertEqual(range, VT100GridCoordRangeMake(2, 1, 2, 6))
    }

    private func commonAnnotationRestoration(range: VT100GridCoordRange) {
        var screen = fiveByNineScreenWithEmptyLineAtTop()
        XCTAssertEqual(screen.compactLineDumpWithHistory(),
                       ".....\n" +
                       "abcde\n" +
                       "fgh..\n" +
                       ".....\n" +
                       "ijkl.\n" +
                       ".....\n" +
                       ".....\n" +
                       ".....\n" +
                       ".....")
        let note = PTYAnnotation()
        screen.addNote(note, in: range, focus: true, visible: true)
        let encoder = iTermMutableDictionaryEncoderAdapter.encoder()
        var linesDropped = Int32(0)
        screen.encodeContents(encoder, linesDropped: &linesDropped, unlimited: true)
        let state = encoder.mutableDictionary

        screen = self.screen(width: 3, height: 4)
        screen.restore(from: (state as? [AnyHashable : Any])!,
                       includeRestorationBanner: false,
                       reattached: false,
                       isArchive: false,
                       largeContentProvider: nil)
        XCTAssertEqual(screen.compactLineDumpWithHistory(),
                       ".....\n" +
                       "abcde\n" +
                       "fgh..\n" +
                       ".....\n" +
                       "ijkl.\n" +
                       ".....\n" +
                       ".....\n" +
                       ".....\n" +
                       ".....")
        let notes = screen.annotations(in: VT100GridCoordRangeMake(0, 0, 5, 8))!
        XCTAssertEqual(notes.count, 1)
        let restoredNote = notes[0]
        let rangeAfterResize = screen.coordRange(for: restoredNote.entry?.interval)
        XCTAssertTrue(VT100GridCoordRangeEqualsCoordRange(rangeAfterResize, range))
    }

    func testResizeWithNoteFirstLine() {
        commonAnnotationRestoration(range: VT100GridCoordRangeMake(0, 0, 5, 0))
    }

    func testResizeWithNoteFirstLinePlusFirstCharacterOfSecondLine() {
        commonAnnotationRestoration(range: VT100GridCoordRangeMake(0, 0, 2, 1))
    }

    func testResizeWithNoteFirstTwoCharactersOfSecondLine() {
        commonAnnotationRestoration(range: VT100GridCoordRangeMake(0, 1, 3, 1))
    }

    // QA finding F-224: a restored session is created at the wrong size and then fit to its
    // window, so its grid goes through a resize round trip. When the screen had been cleared
    // with the cursor moved down, the shrink drops the blank rows below the cursor and pulls
    // the pre-clear lines from scrollback onto the screen, and the grow does not push them
    // back. Restoring the preferred cursor position afterwards then left the cursor pointing
    // into the old text, above the new content. It must instead put the same content at the
    // same rows with the cursor where it was.
    private func clearScreenAndMoveCursorRestoration(transientSize: VT100GridSize,
                                                     maxScrollbackLines: UInt32 = 1000) {
        var screen = self.screen(width: 30, height: 24)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.maxScrollbackLines = maxScrollbackLines
        })
        feed(screen, "1\r\n2\r\n3\r\n4\r\n5\r\n6\r\n7\r\n8\r\nBEFORE2J\r\n")
        feed(screen, "\u{1b}[2J\u{1b}[HX\u{1b}[10;20H")
        let dumpBefore = screen.compactLineDumpWithHistory()
        let screenDumpBefore = screen.compactLineDump()
        XCTAssertEqual(screen.cursorX(), 20)
        XCTAssertEqual(screen.cursorY(), 10)
        // ED 2 pushed the pre-clear lines into history and left only X on the screen.
        XCTAssertEqual(screenDumpBefore.components(separatedBy: "\n").first,
                       "X" + String(repeating: ".", count: 29))

        let encoder = iTermMutableDictionaryEncoderAdapter.encoder()
        var linesDropped = Int32(0)
        screen.encodeContents(encoder, linesDropped: &linesDropped, unlimited: true)
        let state = encoder.mutableDictionary

        screen = self.screen(width: 30, height: 24)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.maxScrollbackLines = maxScrollbackLines
        })
        screen.restore(from: (state as? [AnyHashable : Any])!,
                       includeRestorationBanner: false,
                       reattached: true,
                       isArchive: false,
                       largeContentProvider: nil)
        // What PseudoTerminal does while restoring: the session is at the wrong size for a
        // moment, then fit to its window, then the preferred cursor position is restored.
        screen.size = transientSize
        screen.size = VT100GridSizeMake(30, 24)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.restorePreferredCursorPositionIfPossible()
        })

        XCTAssertEqual(screen.compactLineDump(), screenDumpBefore)
        XCTAssertEqual(screen.compactLineDumpWithHistory(), dumpBefore)
        XCTAssertEqual(screen.cursorX(), 20)
        XCTAssertEqual(screen.cursorY(), 10)
    }

    func testClearScreenAndMoveCursorSurvivesRestorationWithTransientShrink() {
        clearScreenAndMoveCursorRestoration(transientSize: VT100GridSizeMake(30, 23))
    }

    func testClearScreenAndMoveCursorSurvivesRestorationWithTransientGrow() {
        clearScreenAndMoveCursorRestoration(transientSize: VT100GridSizeMake(30, 30))
    }

    // The transient resize drops lines from a capped scrollback buffer; the restored screen
    // must still match.
    func testClearScreenAndMoveCursorSurvivesRestorationWithSmallScrollback() {
        clearScreenAndMoveCursorRestoration(transientSize: VT100GridSizeMake(30, 23),
                                            maxScrollbackLines: 5)
    }

    func testClearScreenAndMoveCursorSurvivesRestorationWithTinyTransientSize() {
        clearScreenAndMoveCursorRestoration(transientSize: VT100GridSizeMake(10, 2))
    }

    // With the “Session Contents Restored” banner, a resize round trip followed by the fix-up
    // must leave the same screen as a restoration that was never resized.
    func testClearScreenAndMoveCursorSurvivesRestorationWithBanner() {
        let screen = self.screen(width: 30, height: 24)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.maxScrollbackLines = 1000
        })
        feed(screen, "1\r\n2\r\n3\r\n4\r\n5\r\n6\r\n7\r\n8\r\nBEFORE2J\r\n")
        feed(screen, "\u{1b}[2J\u{1b}[HX\u{1b}[10;20H")
        let encoder = iTermMutableDictionaryEncoderAdapter.encoder()
        var linesDropped = Int32(0)
        screen.encodeContents(encoder, linesDropped: &linesDropped, unlimited: true)
        let state = (encoder.mutableDictionary as? [AnyHashable : Any])!

        func restored(transientSize: VT100GridSize?) -> VT100Screen {
            let screen = self.screen(width: 30, height: 24)
            screen.performBlock(joinedThreads: { _, mutableState, _ in
                mutableState.maxScrollbackLines = 1000
            })
            screen.restore(from: state,
                           includeRestorationBanner: true,
                           reattached: false,
                           isArchive: false,
                           largeContentProvider: nil)
            if let transientSize {
                screen.size = transientSize
                screen.size = VT100GridSizeMake(30, 24)
            }
            screen.performBlock(joinedThreads: { _, mutableState, _ in
                mutableState.restorePreferredCursorPositionIfPossible()
            })
            return screen
        }
        let expected = restored(transientSize: nil)
        let expectedDump = expected.compactLineDumpWithHistory()
        let expectedX = expected.cursorX()
        let expectedY = expected.cursorY()
        for size in [VT100GridSizeMake(30, 23), VT100GridSizeMake(30, 30)] {
            let actual = restored(transientSize: size)
            XCTAssertEqual(actual.compactLineDumpWithHistory(), expectedDump)
            XCTAssertEqual(actual.cursorX(), expectedX)
            XCTAssertEqual(actual.cursorY(), expectedY)
        }
    }

    // QA finding F-324: after restoring with the “Session Contents Restored” banner, the cursor
    // goes at the start of the row right after the banner, even if it was mid-line when the
    // state was saved. Returns the cursor and the number of non-blank rows on the screen.
    private func cursorAfterBannerRestoration(width: Int32,
                                              output: String) -> (cursor: VT100GridCoord, usedRows: Int) {
        var screen = self.screen(width: width, height: 24)
        feed(screen, "\u{1b}[2J\u{1b}[H" + output)
        let encoder = iTermMutableDictionaryEncoderAdapter.encoder()
        var linesDropped = Int32(0)
        screen.encodeContents(encoder, linesDropped: &linesDropped, unlimited: true)
        let state = (encoder.mutableDictionary as? [AnyHashable : Any])!

        screen = self.screen(width: width, height: 24)
        screen.restore(from: state,
                       includeRestorationBanner: true,
                       reattached: false,
                       isArchive: false,
                       largeContentProvider: nil)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.restorePreferredCursorPositionIfPossible()
        })
        let rows = screen.compactLineDump().components(separatedBy: "\n")
        let usedRows = (rows.lastIndex(where: { $0.contains { $0 != "." } }) ?? -1) + 1
        return (VT100GridCoordMake(screen.cursorX() - 1, screen.cursorY() - 1), usedRows)
    }

    func testCursorFollowsBannerWhenRestoredMidLine() {
        // Rows: 1, 2, abc, banner. The cursor belongs on the row after the banner.
        let (cursor, usedRows) = cursorAfterBannerRestoration(width: 80, output: "1\r\n2\r\nabc")
        XCTAssertEqual(cursor.x, 0)
        XCTAssertEqual(Int(cursor.y), usedRows)
    }

    func testCursorFollowsBannerWhenRestoredAtStartOfLine() {
        // Rows: 1, 2, banner. The cursor belongs on the row after the banner.
        let (cursor, usedRows) = cursorAfterBannerRestoration(width: 80, output: "1\r\n2\r\n")
        XCTAssertEqual(cursor.x, 0)
        XCTAssertEqual(Int(cursor.y), usedRows)
    }

    // In a narrow window the banner wraps; the cursor still goes right after its last row.
    func testCursorFollowsWrappedBanner() {
        for output in ["1\r\n2\r\nabc", "1\r\n2\r\n"] {
            let (cursor, usedRows) = cursorAfterBannerRestoration(width: 20, output: output)
            XCTAssertEqual(cursor.x, 0, output)
            XCTAssertEqual(Int(cursor.y), usedRows, output)
        }
    }

    // If output moved the cursor after the state was restored, the cursor is lower than its
    // preferred row because of that output and not because a resize pulled history onto the
    // screen, so nothing may be scrolled into history.
    func testRestorePreferredCursorPositionAfterOutputDoesNotScroll() {
        var screen = self.screen(width: 30, height: 24)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.maxScrollbackLines = 1000
        })
        feed(screen, "1\r\n2\r\n3\r\n4\r\n5\r\n6\r\n7\r\n8\r\nBEFORE2J\r\n")
        feed(screen, "\u{1b}[2J\u{1b}[HX\u{1b}[10;1H")

        let encoder = iTermMutableDictionaryEncoderAdapter.encoder()
        var linesDropped = Int32(0)
        screen.encodeContents(encoder, linesDropped: &linesDropped, unlimited: true)
        let state = encoder.mutableDictionary

        screen = self.screen(width: 30, height: 24)
        screen.restore(from: (state as? [AnyHashable : Any])!,
                       includeRestorationBanner: false,
                       reattached: true,
                       isArchive: false,
                       largeContentProvider: nil)
        feed(screen, "out1\r\nout2\r\nout3\r\n")
        let dumpBeforeFixUp = screen.compactLineDumpWithHistory()
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.restorePreferredCursorPositionIfPossible()
        })
        XCTAssertEqual(screen.compactLineDumpWithHistory(), dumpBeforeFixUp)
    }

    // A window restored taller than it was saved fills the new rows with history, as any grow
    // does. That is not a slide to undo, so the fix-up must not scroll it back into history.
    func testRestorePreferredCursorPositionInTallerWindowDoesNotScroll() {
        var screen = self.screen(width: 30, height: 24)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.maxScrollbackLines = 1000
        })
        for i in 0..<40 {
            feed(screen, "line\(i)\r\n")
        }

        let encoder = iTermMutableDictionaryEncoderAdapter.encoder()
        var linesDropped = Int32(0)
        screen.encodeContents(encoder, linesDropped: &linesDropped, unlimited: true)
        let state = encoder.mutableDictionary

        screen = self.screen(width: 30, height: 24)
        screen.restore(from: (state as? [AnyHashable : Any])!,
                       includeRestorationBanner: false,
                       reattached: true,
                       isArchive: false,
                       largeContentProvider: nil)
        screen.size = VT100GridSizeMake(30, 30)
        let dumpBeforeFixUp = screen.compactLineDumpWithHistory()
        let screenDumpBeforeFixUp = screen.compactLineDump()
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.restorePreferredCursorPositionIfPossible()
        })
        XCTAssertEqual(screen.compactLineDumpWithHistory(), dumpBeforeFixUp)
        XCTAssertEqual(screen.compactLineDump(), screenDumpBeforeFixUp)
    }

    // When nothing moved the content during restoration, restoring the preferred cursor
    // position must not scroll anything into history.
    func testRestorePreferredCursorPositionWithoutResizeLeavesContentAlone() {
        var screen = self.screen(width: 30, height: 24)
        feed(screen, "hello\r\nworld\u{1b}[10;20H")
        let dumpBefore = screen.compactLineDumpWithHistory()

        let encoder = iTermMutableDictionaryEncoderAdapter.encoder()
        var linesDropped = Int32(0)
        screen.encodeContents(encoder, linesDropped: &linesDropped, unlimited: true)
        let state = encoder.mutableDictionary

        screen = self.screen(width: 30, height: 24)
        screen.restore(from: (state as? [AnyHashable : Any])!,
                       includeRestorationBanner: false,
                       reattached: true,
                       isArchive: false,
                       largeContentProvider: nil)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.restorePreferredCursorPositionIfPossible()
        })
        XCTAssertEqual(screen.compactLineDumpWithHistory(), dumpBefore)
        XCTAssertEqual(screen.cursorX(), 20)
        XCTAssertEqual(screen.cursorY(), 10)
    }

    // QA finding F-225: a scroll region (DECSTBM) set by a program that is still running when
    // the app is killed must survive restoration. The restored grid is created at the wrong
    // size and then fit to its window, and each resize resets the scroll region.
    private func scrollRegionAfterRestoration(reattached: Bool,
                                              transientSize: VT100GridSize?,
                                              finalSize: VT100GridSize = VT100GridSizeMake(30, 24),
                                              scrollRegionAfterRestore: (top: Int32, bottom: Int32)? = nil) -> VT100GridRange {
        var screen = self.screen(width: 30, height: 24)
        feed(screen, "\u{1b}[5;15r")
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            XCTAssertEqual(mutableState.currentGrid.scrollRegionRows.location, 4)
            XCTAssertEqual(mutableState.currentGrid.scrollRegionRows.length, 11)
        })
        let encoder = iTermMutableDictionaryEncoderAdapter.encoder()
        var linesDropped = Int32(0)
        screen.encodeContents(encoder, linesDropped: &linesDropped, unlimited: true)
        let state = (encoder.mutableDictionary as? [AnyHashable : Any])!

        screen = self.screen(width: 30, height: 24)
        screen.restore(from: state,
                       includeRestorationBanner: false,
                       reattached: reattached,
                       isArchive: false,
                       largeContentProvider: nil)
        if let transientSize {
            screen.size = transientSize
        }
        screen.size = finalSize
        if let scrollRegionAfterRestore {
            // Stands in for the program sending DECSTBM after restoration.
            screen.performBlock(joinedThreads: { _, mutableState, _ in
                mutableState.terminalSetScrollRegionTop(scrollRegionAfterRestore.top,
                                                        bottom: scrollRegionAfterRestore.bottom)
            })
        }
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.restorePreferredCursorPositionIfPossible()
        })
        var result = VT100GridRangeMake(-1, -1)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            result = mutableState.currentGrid.scrollRegionRows
        })
        return result
    }

    func testScrollRegionSurvivesRestorationResizeRoundTrip() {
        for size in [VT100GridSizeMake(30, 23), VT100GridSizeMake(30, 30), VT100GridSizeMake(10, 2)] {
            let region = scrollRegionAfterRestoration(reattached: true, transientSize: size)
            XCTAssertEqual(region.location, 4, "transient size \(size.width)x\(size.height)")
            XCTAssertEqual(region.length, 11, "transient size \(size.width)x\(size.height)")
        }
    }

    func testScrollRegionNotRestoredForFreshShell() {
        let region = scrollRegionAfterRestoration(reattached: false, transientSize: VT100GridSizeMake(30, 23))
        XCTAssertEqual(region.location, 0)
        XCTAssertEqual(region.length, 24)
    }

    func testScrollRegionNotRestoredAtDifferentSize() {
        let region = scrollRegionAfterRestoration(reattached: true,
                                                  transientSize: nil,
                                                  finalSize: VT100GridSizeMake(30, 30))
        XCTAssertEqual(region.location, 0)
        XCTAssertEqual(region.length, 30)
    }

    func testScrollRegionSetAfterRestorationIsKept() {
        let region = scrollRegionAfterRestoration(reattached: true,
                                                  transientSize: VT100GridSizeMake(30, 23),
                                                  scrollRegionAfterRestore: (top: 1, bottom: 5))
        XCTAssertEqual(region.location, 1)
        XCTAssertEqual(region.length, 5)
    }

    func testResizeWithNoteSecondLine() {
        commonAnnotationRestoration(range: VT100GridCoordRangeMake(0, 1, 5, 1))
    }

    func testResizeWithNoteLastFourCharactersOfSecondLine() {
        commonAnnotationRestoration(range: VT100GridCoordRangeMake(2, 1, 5, 1))
    }

    func testResizeWithNoteSecondCharacterOfSecondLineToSecondCharacterOfThirdLine() {
        commonAnnotationRestoration(range: VT100GridCoordRangeMake(2, 1, 2, 2))
    }

    func testResizeWithNoteSecondAndThirdLines() {
        commonAnnotationRestoration(range: VT100GridCoordRangeMake(0, 1, 5, 2))
    }

    func testResizeWithNoteSecondThroughFourthLines() {
        commonAnnotationRestoration(range: VT100GridCoordRangeMake(0, 1, 5, 3))
    }

    func testResizeWithNoteSecondThroughFifthLines() {
        commonAnnotationRestoration(range: VT100GridCoordRangeMake(0, 1, 5, 4))
    }

    func testResizeWithNoteSecondCharacterOfSecondLineThroughFirstCharacterOfFifthLine() {
        commonAnnotationRestoration(range: VT100GridCoordRangeMake(2, 1, 2, 4))
    }

    func testResizeWithNoteThirdLineThroughFifthLine() {
        commonAnnotationRestoration(range: VT100GridCoordRangeMake(0, 3, 5, 4))
    }

    func testResizeWithNoteThirdLineThroughMiddleOfFifthLine() {
        commonAnnotationRestoration(range: VT100GridCoordRangeMake(0, 3, 3, 4))
    }

    func testResizeWithNoteFifthLine() {
        commonAnnotationRestoration(range: VT100GridCoordRangeMake(0, 4, 5, 4))
    }

    func testResizeWithNoteAllLines() {
        commonAnnotationRestoration(range: VT100GridCoordRangeMake(0, 0, 5, 4))
    }

    private func appendLines(_ lines: [String], screen: VT100Screen) {
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            for line in lines {
                mutableState.appendString(atCursor: line)
                mutableState.appendCarriageReturnLineFeed()
            }
        })
    }

    func testResizeWithBlanksBeforeAnnotation() {
        let range1 = VT100GridCoordRangeMake(0, 4, 10, 4)
        let expected = range1
        let screen = self.screen(width: 142, height: 8)

        screen.performBlock(joinedThreads: { terminal, mutableState, _ in
            mutableState.maxScrollbackLines = 1000
        })
        appendLines([
            "Last login: Mon Dec  9 23:22:07 on ttys011",
            "You have mail.",
            "Georges-iMac:/Users/gnachman% echo;echo xxxxxxxxxx",
            "",
            "xxxxxxxxxx",
            "Georges-iMac:/Users/gnachman%"
        ], screen: screen)
        let note = PTYAnnotation()
        screen.addNote(note, in: range1, focus: true, visible: true)
        screen.size = VT100GridSizeMake(141, 8)
        let notes = screen.annotations(in: VT100GridCoordRangeMake(0, 0, 80, 8))!
        XCTAssertEqual(notes.count, 1)
        let restoredNote = notes[0]
        let rangeAfterResize = screen.coordRange(for: restoredNote.entry?.interval)
        XCTAssertTrue(VT100GridCoordRangeEqualsCoordRange(rangeAfterResize, expected))
    }

    // MARK: - VT100ScreenMark dealloc tests

    // Regression test: a mark with an unfulfilled return-code promise (i.e. returnCodePromise
    // was called but setCode: was never called) must not crash on dealloc.
    // This reproduces the crash seen when marks are freed during copySlowStuffFrom: while a
    // command is still running (session closed before the command finished).
    func testMarkDeallocWithUnfulfilledReturnCodePromise() {
        autoreleasepool {
            let mark = VT100ScreenMark()
            _ = mark.returnCodePromise
            // mark deallocates here without setCode: ever being called
        }
        // reaching this line without a crash is the pass condition
    }

    // MARK: - VT100ScreenMark property resize tests

    // Test that VT100ScreenMark's commandRange, promptRange, and outputStart are updated
    // correctly when resizing while in the alt screen. Uses multi-line ranges.
    func testResizeScreenMarkPropertiesInPrimaryWhileInAlt() {
        let screen = self.screen(width: 10, height: 6)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.maxScrollbackLines = 20
        })

        // Create content spanning multiple lines
        appendLinesNoNewline([
            "prompt$ command --with-long-arguments",
            "output line 1",
            "output line 2",
            "next prompt"
        ], screen: screen)

        var screenMark: VT100ScreenMark?

        screen.performBlock(joinedThreads: { _, mutableState, _ in
            // Add a VT100ScreenMark with multi-line commandRange
            let mark = mutableState.addMark(onLine: 0, of: VT100ScreenMark.self) as! VT100ScreenMark
            let absLine = mutableState.cumulativeScrollbackOverflow

            mutableState.mutableIntervalTree().mutate(mark) { obj in
                let m = obj as! VT100ScreenMark
                // commandRange spans from column 8 on line 0 to column 7 on line 3
                // (simulating "command --with-long-arguments" wrapping across lines)
                m.commandRange = VT100GridAbsCoordRangeMake(8, absLine, 7, absLine + 3)
                // promptRange: "prompt$ " from (0,0) to (8,0)
                m.promptRange = VT100GridAbsCoordRangeMake(0, absLine, 8, absLine)
                // outputStart: beginning of output at line 4
                m.outputStart = VT100GridAbsCoordMake(0, absLine + 4)
            }
            screenMark = mark
        })

        // Switch to alt screen - moves primary marks to savedIntervalTree
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.showAltBuffer()
        })

        // Resize from width 10 to width 8 - causes reflow
        screen.size = VT100GridSizeMake(8, 6)

        // Switch back to primary
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.showPrimaryBuffer()
        })

        // Verify the mark's properties were updated
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            let cmdRange = screenMark!.commandRange
            let promptRange = screenMark!.promptRange
            let outStart = screenMark!.outputStart

            // commandRange should have been converted to new coordinates
            // It should still span multiple lines and have valid x coordinates
            if cmdRange.start.x >= 0 {
                XCTAssertLessThan(cmdRange.start.x, 8, "commandRange.start.x should be < new width")
                XCTAssertLessThanOrEqual(cmdRange.end.x, 8, "commandRange.end.x should be <= new width")
                // The range should still span multiple lines after reflow
                XCTAssertGreaterThan(cmdRange.end.y, cmdRange.start.y,
                                     "commandRange should still span multiple lines")
            }

            // promptRange should have valid coordinates
            if promptRange.start.x >= 0 {
                XCTAssertLessThan(promptRange.start.x, 8, "promptRange.start.x should be < new width")
                XCTAssertLessThanOrEqual(promptRange.end.x, 8, "promptRange.end.x should be <= new width")
            }

            // outputStart should have valid x coordinate
            if outStart.x >= 0 {
                XCTAssertLessThan(outStart.x, 8, "outputStart.x should be < new width")
            }
        })
    }

    // Test that safeCoordRange properly clamps start.x when it's >= width
    // This tests the fix for the bug where line 717-718 checked end.x twice instead of start.x
    func testResizeWithOutOfBoundsCommandRangeStartX() {
        let screen = self.screen(width: 5, height: 4)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.maxScrollbackLines = 100
        })
        appendLinesNoNewline(["abcde", "fghij", "klmno"], screen: screen)

        screen.performBlock(joinedThreads: { _, mutableState, _ in
            // Add a mark
            let mark = mutableState.addMark(onLine: 1, of: VT100ScreenMark.self) as! VT100ScreenMark
            let absLine = mutableState.cumulativeScrollbackOverflow + 1

            mutableState.mutableIntervalTree().mutate(mark) { obj in
                let m = obj as! VT100ScreenMark
                // Set commandRange with start.x = width (5), which is out of bounds
                // This simulates cursor at wrap position. Range spans to next line.
                m.commandRange = VT100GridAbsCoordRangeMake(5, absLine, 3, absLine + 1)
            }
        })

        // Resize - this should not crash and should handle the out-of-bounds start.x
        screen.size = VT100GridSizeMake(4, 4)

        // Verify we didn't crash and the mark still exists
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            let marks = mutableState.intervalTree.allObjects().compactMap { $0 as? VT100ScreenMark }
            XCTAssertEqual(marks.count, 1)
        })
    }

    // Test resize of VT100ScreenMark in saved interval tree (primary marks while alt is active)
    // with multi-line ranges and lines being dropped due to reflow
    func testResizeScreenMarkInSavedIntervalTreeWithDroppedLines() {
        let screen = self.screen(width: 20, height: 5)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.maxScrollbackLines = 10
        })

        // Fill screen with content that will reflow significantly
        appendLines([
            "user@host:~$ ls -la /very/long/path/to/directory",
            "total 12345",
            "drwxr-xr-x  5 user group  160 Jan  1 00:00 .",
            "-rw-r--r--  1 user group 1234 Jan  1 00:00 file.txt"
        ], screen: screen)

        screen.performBlock(joinedThreads: { _, mutableState, _ in
            // Add a mark on line 0 (the command line, which wraps)
            let mark = mutableState.addMark(onLine: 0, of: VT100ScreenMark.self) as! VT100ScreenMark
            let absLine = mutableState.cumulativeScrollbackOverflow

            mutableState.mutableIntervalTree().mutate(mark) { obj in
                let m = obj as! VT100ScreenMark
                // Command spans from column 13 ("ls") across the wrap to column 9 on next line
                m.commandRange = VT100GridAbsCoordRangeMake(13, absLine, 9, absLine + 2)
                // Prompt is "user@host:~$ " = 13 chars
                m.promptRange = VT100GridAbsCoordRangeMake(0, absLine, 13, absLine)
                // Output starts at "total 12345" line
                m.outputStart = VT100GridAbsCoordMake(0, absLine + 3)
            }
        })

        // Switch to alt screen - this moves primary marks to savedIntervalTree
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.showAltBuffer()
        })

        // Resize to much narrower width - causes significant reflow
        screen.size = VT100GridSizeMake(10, 5)

        // Switch back to primary
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.showPrimaryBuffer()
        })

        // Verify the mark survived and has valid properties
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            let marks = mutableState.intervalTree.allObjects().compactMap { $0 as? VT100ScreenMark }

            for mark in marks {
                let cmdRange = mark.commandRange
                if cmdRange.start.x >= 0 {
                    // If commandRange is set, it should have valid x coordinates for new width
                    XCTAssertLessThanOrEqual(cmdRange.start.x, 10,
                                             "commandRange.start.x should be <= new width")
                    XCTAssertLessThanOrEqual(cmdRange.end.x, 10,
                                             "commandRange.end.x should be <= new width")
                }

                let promptRange = mark.promptRange
                if promptRange.start.x >= 0 {
                    XCTAssertLessThanOrEqual(promptRange.start.x, 10,
                                             "promptRange.start.x should be <= new width")
                    XCTAssertLessThanOrEqual(promptRange.end.x, 10,
                                             "promptRange.end.x should be <= new width")
                }

                let outStart = mark.outputStart
                if outStart.x >= 0 {
                    XCTAssertLessThan(outStart.x, 10, "outputStart.x should be < new width")
                }
            }
        })
    }

    // Test resize growing width with multi-line VT100ScreenMark ranges
    func testResizeScreenMarkPropertiesGrowingWidth() {
        let screen = self.screen(width: 5, height: 6)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.maxScrollbackLines = 20
        })

        // Content that wraps at width 5
        appendLinesNoNewline([
            "$ cmd",
            "out1",
            "out2"
        ], screen: screen)

        var screenMark: VT100ScreenMark?
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            let mark = mutableState.addMark(onLine: 0, of: VT100ScreenMark.self) as! VT100ScreenMark
            let absLine = mutableState.cumulativeScrollbackOverflow

            mutableState.mutableIntervalTree().mutate(mark) { obj in
                let m = obj as! VT100ScreenMark
                // Command "cmd" at column 2-5 on line 0
                m.commandRange = VT100GridAbsCoordRangeMake(2, absLine, 5, absLine)
                // Prompt "$ " at column 0-2
                m.promptRange = VT100GridAbsCoordRangeMake(0, absLine, 2, absLine)
                // Output starts on line 1
                m.outputStart = VT100GridAbsCoordMake(0, absLine + 1)
            }
            screenMark = mark
        })

        // Switch to alt, resize wider, switch back
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.showAltBuffer()
        })

        screen.size = VT100GridSizeMake(10, 6)

        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.showPrimaryBuffer()
        })

        // Verify properties are valid for new width
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            let cmdRange = screenMark!.commandRange
            let promptRange = screenMark!.promptRange
            let outStart = screenMark!.outputStart

            // All x coordinates should be valid (< 10)
            if cmdRange.start.x >= 0 {
                XCTAssertLessThan(cmdRange.start.x, 10)
                XCTAssertLessThanOrEqual(cmdRange.end.x, 10)
            }
            if promptRange.start.x >= 0 {
                XCTAssertLessThan(promptRange.start.x, 10)
                XCTAssertLessThanOrEqual(promptRange.end.x, 10)
            }
            if outStart.x >= 0 {
                XCTAssertLessThan(outStart.x, 10)
            }
        })
    }

    func testCommandMarkAtReturnsNilWhenLineIsOutOfBounds() {
        let screen = self.screen(width: 10, height: 4)

        screen.performBlock(joinedThreads: { _, mutableState, _ in
            var range = VT100GridWindowedRange()
            let negative = mutableState.commandMark(at: VT100GridCoordMake(0, -1),
                                                    mustHaveCommand: false,
                                                    range: &range)
            XCTAssertNil(negative)

            let tooLargeY = mutableState.numberOfLines
            let tooLarge = mutableState.commandMark(at: VT100GridCoordMake(0, tooLargeY),
                                                    mustHaveCommand: false,
                                                    range: &range)
            XCTAssertNil(tooLarge)
        })
    }

    func testCommandMarkAtReturnsNilWhenNoMarkOnLine() {
        let screen = self.screen(width: 10, height: 4)

        appendLinesNoNewline([
            "https://example.com",
            "next line"
        ], screen: screen)

        screen.performBlock(joinedThreads: { _, mutableState, _ in
            var range = VT100GridWindowedRange()
            let mark = mutableState.commandMark(at: VT100GridCoordMake(0, 0),
                                                mustHaveCommand: false,
                                                range: &range)
            XCTAssertNil(mark)
        })
    }

    func testCommandMarkAtReturnsNilWhenMarkHasNoCommand() {
        let screen = self.screen(width: 10, height: 4)

        appendLinesNoNewline([
            "prompt",
            "next line"
        ], screen: screen)

        screen.performBlock(joinedThreads: { _, mutableState, _ in
            let mark = mutableState.addMark(onLine: 0, of: VT100ScreenMark.self) as! VT100ScreenMark
            let absLine = mutableState.cumulativeScrollbackOverflow
            mutableState.mutableIntervalTree().mutate(mark) { obj in
                let m = obj as! VT100ScreenMark
                m.promptRange = VT100GridAbsCoordRangeMake(0, absLine, 6, absLine)
            }

            var range = VT100GridWindowedRange()
            XCTAssertNotNil(mutableState.commandMark(at: VT100GridCoordMake(0, 0),
                                                     mustHaveCommand: false,
                                                     range: &range))
            XCTAssertNil(mutableState.commandMark(at: VT100GridCoordMake(0, 0),
                                                  mustHaveCommand: true,
                                                  range: &range))
        })
    }

    private func commonNoteResizeRegressionTest(initialRange range1: VT100GridCoordRange,
                                                intermediateRange range2: VT100GridCoordRange) {
        var screen = self.screen(width: 80, height: 25)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.maxScrollbackLines = 1000
        })
        appendLines([
            "",
            "",
            "",
            "Georges-iMac:/Users/gnachman% xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"
        ], screen: screen)
        let note = PTYAnnotation()
        screen.addNote(note, in: range1, focus: true, visible: true)

        let encoder = iTermMutableDictionaryEncoderAdapter.encoder()
        var linesDropped: Int32 = 0
        screen.encodeContents(encoder, linesDropped: &linesDropped, unlimited: true)
        let state = encoder.mutableDictionary

        screen = self.screen(width: 80, height: 25)
        screen.restore(from: (state as? [AnyHashable : Any])!,
                       includeRestorationBanner: false,
                       reattached: true,
                       isArchive: false,
                       largeContentProvider: nil)

        screen.size = VT100GridSizeMake(77, 25)
        var notes = screen.annotations(in: VT100GridCoordRangeMake(0, 0, 80, 25))!
        XCTAssertEqual(notes.count, 1)
        let restoredNote1 = notes[0]
        let rangeAfterResize1 = screen.coordRange(for: restoredNote1.entry!.interval)
        XCTAssertTrue(VT100GridCoordRangeEqualsCoordRange(rangeAfterResize1, range2))

        screen.size = VT100GridSizeMake(80, 25)
        notes = screen.annotations(in: VT100GridCoordRangeMake(0, 0, 80, 25))!
        let restoredNote2 = notes[0]
        let rangeAfterResize2 = screen.coordRange(for: restoredNote2.entry!.interval)
        XCTAssertTrue(VT100GridCoordRangeEqualsCoordRange(rangeAfterResize2, range1))
    }

    func testNoteResizeRegression1() {
        commonNoteResizeRegressionTest(
            initialRange: VT100GridCoordRangeMake(0, 0, 80, 0),
            intermediateRange: VT100GridCoordRangeMake(0, 0, 77, 0)
        )
    }

    func testNoteResizeNoEncodeDecode() {
        // Test annotation resize on an empty line (line 0)
        let screen = self.screen(width: 80, height: 25)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.maxScrollbackLines = 1000
        })
        appendLines([
            "",
            "",
            "",
            "Georges-iMac:/Users/gnachman% xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"
        ], screen: screen)
        let note = PTYAnnotation()
        let range1 = VT100GridCoordRangeMake(0, 0, 80, 0)
        screen.addNote(note, in: range1, focus: true, visible: true)

        screen.size = VT100GridSizeMake(77, 25)

        let notesAfter = screen.annotations(in: VT100GridCoordRangeMake(0, 0, 80, 25))!
        XCTAssertEqual(notesAfter.count, 1)
        let rangeAfter = screen.coordRange(for: notesAfter[0].entry!.interval)

        let expected = VT100GridCoordRangeMake(0, 0, 77, 0)
        XCTAssertTrue(VT100GridCoordRangeEqualsCoordRange(rangeAfter, expected))
    }

    func testNoteResizeNoEncodeDecodeLine1() {
        // Test annotation resize on an empty line (line 1)
        let screen = self.screen(width: 80, height: 25)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.maxScrollbackLines = 1000
        })
        appendLines([
            "",
            "",
            "",
            "Georges-iMac:/Users/gnachman% xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"
        ], screen: screen)
        let note = PTYAnnotation()
        let range1 = VT100GridCoordRangeMake(0, 1, 80, 1)
        screen.addNote(note, in: range1, focus: true, visible: true)

        screen.size = VT100GridSizeMake(77, 25)

        let notesAfter = screen.annotations(in: VT100GridCoordRangeMake(0, 0, 80, 25))!
        XCTAssertEqual(notesAfter.count, 1)
        let rangeAfter = screen.coordRange(for: notesAfter[0].entry!.interval)

        let expected = VT100GridCoordRangeMake(0, 1, 77, 1)
        XCTAssertTrue(VT100GridCoordRangeEqualsCoordRange(rangeAfter, expected))
    }

    func testNoteResizeRegression2() {
        commonNoteResizeRegressionTest(
            initialRange: VT100GridCoordRangeMake(0, 1, 80, 1),
            intermediateRange: VT100GridCoordRangeMake(0, 1, 77, 1)
        )
    }

    func testNoteResizeRegression3() {
        commonNoteResizeRegressionTest(
            initialRange: VT100GridCoordRangeMake(0, 2, 80, 2),
            intermediateRange: VT100GridCoordRangeMake(0, 2, 77, 2)
        )
    }

    func testNoteResizeRegression4() {
        commonNoteResizeRegressionTest(
            initialRange: VT100GridCoordRangeMake(20, 4, 80, 6),
            intermediateRange: VT100GridCoordRangeMake(23, 4, 77, 6)
        )
    }

    func testNoteResizeRegression5() {
        commonNoteResizeRegressionTest(
            initialRange: VT100GridCoordRangeMake(0, 12, 80, 12),
            intermediateRange: VT100GridCoordRangeMake(0, 12, 77, 12)
        )
    }

    // MARK: -

    private func makeMixedToken(_ string: String) -> VT100Token {
        let token = VT100Token()
        token.type = VT100_MIXED_ASCII_CR_LF;
        var data = string.data(using: .utf8)!
        data.withUnsafeMutableBytes { umrbp -> Void in
            let umbp = umrbp.assumingMemoryBound(to: CChar.self)
            token.setAsciiBytes(umbp.baseAddress!,
                                length: Int32(umbp.count))
            token.realizeCRLFs(withCapacity: 10)
            for i in 0..<umbp.count {
                if umbp[i] == 10 || umbp[i] == 13 {
                    token.appendCRLF(Int32(i))
                }
            }
        }
        return token
    }

    private func gangExpected(initialLines: [String], mixedTokens: [String]) -> String {
        let screen = self.screen(width: 10, height: 4)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.maxScrollbackLines = 1000
        })
        appendLines(initialLines, screen: screen)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            for token in mixedTokens {
                var i = token.startIndex
                while i < token.endIndex {
                    let nextNewline = token.range(of: "\r\n", range: i..<token.endIndex)
                    if let nextNewline {
                        let substring = token[i..<nextNewline.lowerBound]
                        mutableState.appendString(atCursor: String(substring))
                        mutableState.appendCarriageReturnLineFeed()
                        i = nextNewline.upperBound
                    } else {
                        let substring = token[i..<token.endIndex]
                        mutableState.appendString(atCursor: String(substring))
                        i = token.endIndex
                    }
                }
            }
        })
        return screen.compactLineDumpWithDividedHistoryAndContinuationMarks()
    }

    @discardableResult
    private func gangTest(initialLines: [String], mixedTokens: [String]) -> Bool {
        let expected = gangExpected(initialLines: initialLines, mixedTokens: mixedTokens)

        let screen = self.screen(width: 10, height: 4)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.maxScrollbackLines = 1000
        })
        appendLines(initialLines, screen: screen)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            let gang = mixedTokens.map {
                makeMixedToken($0)
            }
            mutableState.terminalAppendMixedAsciiGang(gang)
        })
        let actual = screen.compactLineDumpWithDividedHistoryAndContinuationMarks()
        XCTAssertEqual(actual, expected)
        if actual != expected {
            print("Actual:\n\(actual)\n\nExpected:\n\(expected)")
        }
        return actual == expected
    }

    func testGang_basic() {
        gangTest(
            initialLines: [
                "Now is the time for all good men to come to the aid of their party.",
                "",
                "Twas brillig and the slithy toves did gyre and gimbal in the wabe."],
            mixedTokens: [
                "One for the money\r\ntwo for the show\r\n",
                "Three to get ready\r\nFour let's",
                " go"
            ])
    }

    private func performRandomGangTest(prng: inout SeededGenerator) -> Bool {
        let numInitialLines = prng.next(in: 0..<8)
        let initialLines = (0..<numInitialLines).map { i in
            String(repeating: Character(UnicodeScalar(65 + i)!), count: prng.next(in: 0..<80))
        }
        var tokens = [String]()
        var letter = 65 + 32
        let numTokens = prng.next(in: 1..<8)
        for _ in 0..<numTokens {
            let numLines = prng.next(in: 0..<8)
            var token = ""
            for j in 0..<numLines {
                token.append(String(repeating: Character(UnicodeScalar(letter)!),
                                    count: prng.next(in: 0..<80)))
                letter += 1
                if letter == 65 + 32 + 26 {
                    letter = 65 + 32
                }
                if j < numLines - 1 || prng.coinflip(p: 0.5) {
                    token.append("\r\n")
                }
            }
            tokens.append(token)
        }
        return gangTest(initialLines: initialLines, mixedTokens: tokens)
    }

    func testGang_random() {
        var prng = SeededGenerator(seed: 0)
        let iterations = 100
        for i in 0..<iterations {
            var saved = prng
            if !performRandomGangTest(prng: &prng) {
                // Set a breakpoint here to debug test failures.
                NSLog("Random test failed on iteration \(i)")
                _ = performRandomGangTest(prng: &saved)
            } else if i % 100 == 0 {
                NSLog("Iteration \(i) passed")
            }
        }
    }

    // MARK: - Gang slow-path correctness tests

    /// Helper that tests gang output with a state mutation that forces the slow path.
    /// 1. Applies `setup` to force slow path, sends firstTokens, verifies output.
    /// 2. Applies `restore` to re-enable fast path, sends secondTokens, verifies output.
    private func gangTestWithSetup(
        width: Int32 = 10,
        height: Int32 = 4,
        initialLines: [String] = [],
        firstTokens: [String],
        secondTokens: [String],
        setup: @escaping (VT100ScreenMutableState) -> Void,
        restore: @escaping (VT100ScreenMutableState) -> Void,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        // Compute expected output after setup + firstTokens via character-at-a-time
        let expectedAfterSetup: String = {
            let s = self.screen(width: width, height: height)
            s.performBlock(joinedThreads: { _, ms, _ in ms.maxScrollbackLines = 1000 })
            appendLines(initialLines, screen: s)
            s.performBlock(joinedThreads: { _, ms, _ in
                setup(ms)
                for token in firstTokens {
                    var i = token.startIndex
                    while i < token.endIndex {
                        let nl = token.range(of: "\r\n", range: i..<token.endIndex)
                        if let nl {
                            ms.appendString(atCursor: String(token[i..<nl.lowerBound]))
                            ms.appendCarriageReturnLineFeed()
                            i = nl.upperBound
                        } else {
                            ms.appendString(atCursor: String(token[i..<token.endIndex]))
                            i = token.endIndex
                        }
                    }
                }
            })
            return s.compactLineDumpWithDividedHistoryAndContinuationMarks()
        }()

        // Compute expected output after restore + secondTokens via character-at-a-time
        let expectedAfterRestore: String = {
            let s = self.screen(width: width, height: height)
            s.performBlock(joinedThreads: { _, ms, _ in ms.maxScrollbackLines = 1000 })
            appendLines(initialLines, screen: s)
            s.performBlock(joinedThreads: { _, ms, _ in
                setup(ms)
                for token in firstTokens {
                    var i = token.startIndex
                    while i < token.endIndex {
                        let nl = token.range(of: "\r\n", range: i..<token.endIndex)
                        if let nl {
                            ms.appendString(atCursor: String(token[i..<nl.lowerBound]))
                            ms.appendCarriageReturnLineFeed()
                            i = nl.upperBound
                        } else {
                            ms.appendString(atCursor: String(token[i..<token.endIndex]))
                            i = token.endIndex
                        }
                    }
                }
                restore(ms)
                for token in secondTokens {
                    var i = token.startIndex
                    while i < token.endIndex {
                        let nl = token.range(of: "\r\n", range: i..<token.endIndex)
                        if let nl {
                            ms.appendString(atCursor: String(token[i..<nl.lowerBound]))
                            ms.appendCarriageReturnLineFeed()
                            i = nl.upperBound
                        } else {
                            ms.appendString(atCursor: String(token[i..<token.endIndex]))
                            i = token.endIndex
                        }
                    }
                }
            })
            return s.compactLineDumpWithDividedHistoryAndContinuationMarks()
        }()

        // Now test the gang path
        let screen = self.screen(width: width, height: height)
        screen.performBlock(joinedThreads: { _, ms, _ in ms.maxScrollbackLines = 1000 })
        appendLines(initialLines, screen: screen)

        // Phase 1: setup + gang (should take slow path)
        screen.performBlock(joinedThreads: { _, ms, _ in
            setup(ms)
            ms.terminalAppendMixedAsciiGang(firstTokens.map { self.makeMixedToken($0) })
        })
        let actualAfterSetup = screen.compactLineDumpWithDividedHistoryAndContinuationMarks()
        XCTAssertEqual(actualAfterSetup, expectedAfterSetup,
                       "After setup",
                       file: file, line: line)

        // Phase 2: restore + gang (should re-enable fast path)
        screen.performBlock(joinedThreads: { _, ms, _ in
            restore(ms)
            ms.terminalAppendMixedAsciiGang(secondTokens.map { self.makeMixedToken($0) })
        })
        let actualAfterRestore = screen.compactLineDumpWithDividedHistoryAndContinuationMarks()
        XCTAssertEqual(actualAfterRestore, expectedAfterRestore,
                       "After restore",
                       file: file, line: line)
    }

    func testGang_insertMode() {
        gangTestWithSetup(
            firstTokens: ["hello\r\nworld\r\n"],
            secondTokens: ["back\r\n"],
            setup: { $0.insert = true },
            restore: { $0.insert = false }
        )
    }

    func testGang_wraparoundModeOff() {
        gangTestWithSetup(
            firstTokens: ["hello\r\nworld\r\n"],
            secondTokens: ["back\r\n"],
            setup: { $0.wraparoundMode = false },
            restore: { $0.wraparoundMode = true }
        )
    }

    func testGang_ansiMode() {
        gangTestWithSetup(
            firstTokens: ["hello\r\nworld\r\n"],
            secondTokens: ["back\r\n"],
            setup: { $0.ansi = true },
            restore: { $0.ansi = false }
        )
    }

    func testGang_altBuffer() {
        gangTestWithSetup(
            firstTokens: ["hello\r\nworld\r\n"],
            secondTokens: ["back\r\n"],
            setup: { $0.showAltBuffer() },
            restore: { $0.showPrimaryBuffer() }
        )
    }

    func testGang_commandStartCoord() {
        gangTestWithSetup(
            firstTokens: ["hello\r\nworld\r\n"],
            secondTokens: ["back\r\n"],
            setup: { ms in
                ms.setCoordinateOfCommandStart(VT100GridAbsCoord(x: 0, y: 0))
            },
            restore: { ms in
                ms.setCommandStartCoordWithoutSideEffects(VT100GridAbsCoord(x: -1, y: 0))
            }
        )
    }

    func testGang_lineDrawingMode() {
        // Line drawing mode converts ASCII to graphics characters via a different
        // code path than appendString(atCursor:), so we can't use the standard
        // reference-comparison helper. Instead we verify that graphics characters
        // appear correctly and that normal text resumes after leaving line drawing mode.
        let screen = self.screen(width: 10, height: 4)
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.maxScrollbackLines = 1000
        })

        // Enter line drawing mode, send a gang (should take slow path)
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.setCharacterSet(0, usesLineDrawingMode: true)
            ms.terminalAppendMixedAsciiGang(["jklmn\r\n"].map { self.makeMixedToken($0) })
        })
        // j,k,l,m,n in line drawing mode should produce box drawing characters
        let afterSetup = screen.compactLineDumpWithDividedHistoryAndContinuationMarks()
        // These ASCII chars map to specific box drawing chars in line drawing mode
        XCTAssert(!afterSetup.contains("jklmn"),
                  "Line drawing mode should convert characters: \(afterSetup)")

        // Exit line drawing mode, send another gang (should re-enable fast path)
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.setCharacterSet(0, usesLineDrawingMode: false)
            ms.terminalAppendMixedAsciiGang(["back\r\n"].map { self.makeMixedToken($0) })
        })
        // "back" should appear as normal text
        let afterRestore = screen.compactLineDumpWithDividedHistoryAndContinuationMarks()
        XCTAssert(afterRestore.contains("back"),
                  "Expected 'back' on screen after leaving line drawing mode: \(afterRestore)")
    }

    func testGang_loggingEnabled() {
        gangTestWithSetup(
            firstTokens: ["hello\r\nworld\r\n"],
            secondTokens: ["back\r\n"],
            setup: { ms in
                let config = VT100MutableScreenConfiguration()
                config.loggingEnabled = true
                ms.setConfig(config)
            },
            restore: { ms in
                let config = VT100MutableScreenConfiguration()
                config.loggingEnabled = false
                ms.setConfig(config)
            }
        )
    }

    func testGang_publishing() {
        gangTestWithSetup(
            firstTokens: ["hello\r\nworld\r\n"],
            secondTokens: ["back\r\n"],
            setup: { ms in
                let config = VT100MutableScreenConfiguration()
                config.publishing = true
                ms.setConfig(config)
            },
            restore: { ms in
                let config = VT100MutableScreenConfiguration()
                config.publishing = false
                ms.setConfig(config)
            }
        )
    }

    func testGang_expectations() {
        gangTestWithSetup(
            firstTokens: ["hello\r\nworld\r\n"],
            secondTokens: ["back\r\n"],
            setup: { ms in
                let expect = iTermExpect(dry: false)
                _ = expect.expectRegularExpression("never_match_this_xyz",
                                                   after: nil,
                                                   deadline: nil,
                                                   willExpect: nil,
                                                   completion: nil)
                ms.updateExpect(from: expect)
            },
            restore: { ms in
                let expect = iTermExpect(dry: false)
                ms.updateExpect(from: expect)
            }
        )
    }

    func testGang_printBuffer() {
        // Print buffer mode redirects output to a buffer instead of the screen,
        // so we can't use the standard reference-comparison helper. Instead we
        // verify screen output resumes correctly after leaving print buffer mode.
        let screen = self.screen(width: 10, height: 4)
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.maxScrollbackLines = 1000
            // Enable printing so terminalBeginRedirectingToPrintBuffer works
            let config = VT100MutableScreenConfiguration()
            config.printingAllowed = true
            ms.setConfig(config)
        })

        // Enter print buffer mode, send a gang (should take slow path)
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.terminalBeginRedirectingToPrintBuffer()
            ms.terminalAppendMixedAsciiGang(["hello\r\nworld\r\n"].map { self.makeMixedToken($0) })
        })
        // Nothing should appear on screen since output went to print buffer
        let afterPrint = screen.compactLineDumpWithDividedHistoryAndContinuationMarks()
        XCTAssert(!afterPrint.contains("hello"),
                  "Print buffer output should not appear on screen: \(afterPrint)")

        // Exit print buffer mode, send another gang (should re-enable fast path)
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.terminalPrintBuffer()
            ms.terminalAppendMixedAsciiGang(["back\r\n"].map { self.makeMixedToken($0) })
        })
        // "back" should now appear on screen
        let afterRestore = screen.compactLineDumpWithDividedHistoryAndContinuationMarks()
        XCTAssert(afterRestore.contains("back"),
                  "Expected 'back' on screen after leaving print mode: \(afterRestore)")
    }

    func testGang_multipleConditions() {
        gangTestWithSetup(
            firstTokens: ["hello\r\nworld\r\n"],
            secondTokens: ["back\r\n"],
            setup: { ms in
                ms.insert = true
                ms.ansi = true
                let config = VT100MutableScreenConfiguration()
                config.publishing = true
                ms.setConfig(config)
            },
            restore: { ms in
                ms.insert = false
                ms.ansi = false
                let config = VT100MutableScreenConfiguration()
                config.publishing = false
                ms.setConfig(config)
            }
        )
    }

    func testGang_expectationConsumedByMatch() {
        // Tests that when an expectation matches during trigger evaluation,
        // it's removed from the expectations list, and subsequent gangs
        // can take the fast path.
        let screen = self.screen(width: 10, height: 4)
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.maxScrollbackLines = 1000
        })

        // Install an expectation that matches "hello"
        screen.performBlock(joinedThreads: { _, ms, _ in
            let expect = iTermExpect(dry: false)
            _ = expect.expectRegularExpression("hello",
                                               after: nil,
                                               deadline: nil,
                                               willExpect: nil,
                                               completion: nil)
            ms.updateExpect(from: expect)
        })

        // Send text that matches the expectation via the slow path.
        // The slow path evaluates triggers, which matches and consumes the expectation.
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.terminalAppendMixedAsciiGang(["hello\r\n"].map { self.makeMixedToken($0) })
        })

        // Send another gang. Should work correctly now that expectation is consumed.
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.terminalAppendMixedAsciiGang(["world\r\n"].map { self.makeMixedToken($0) })
        })

        let actual = screen.compactLineDumpWithDividedHistoryAndContinuationMarks()
        // Both "hello" and "world" should appear on the grid.
        XCTAssert(actual.contains("hello"), "Expected 'hello' in grid: \(actual)")
        XCTAssert(actual.contains("world"), "Expected 'world' in grid: \(actual)")
    }

    func testExpectationMatchesOutputBelowLineOfPreviousExpectation() {
        let screen = self.screen(width: 20, height: 4)
        let expect = iTermExpect(dry: true)
        let first = expect.expectRegularExpression("never",
                                                   after: nil,
                                                   deadline: nil,
                                                   willExpect: nil,
                                                   completion: nil)
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.updateExpect(from: expect)
        })
        screen.inject(Data("old".utf8))
        screen.waitForQueuedTokensForTesting()

        // With no expectations left, the evaluator doesn't notice the move to a new line.
        expect.cancelExpectation(first)
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.updateExpect(from: expect)
        })
        screen.inject(Data("\r\n".utf8))
        screen.waitForQueuedTokensForTesting()

        // What a shell echoes when it gets a mouse report it didn't ask for.
        let matched = XCTestExpectation(description: "Second expectation matched")
        _ = expect.expectRegularExpression("64;56;31M",
                                           after: nil,
                                           deadline: nil,
                                           willExpect: nil,
                                           completion: { _ in matched.fulfill() })
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.updateExpect(from: expect)
        })
        screen.inject(Data("64;56;31M".utf8))
        screen.waitForQueuedTokensForTesting()
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.performPeriodicTriggerCheck()
        })
        wait(for: [matched], timeout: 10)
    }

    func testGang_expectationExpiredByDeadline() {
        // Tests that when an expectation expires by deadline (not by matching),
        // the gang mechanism still works correctly.
        let screen = self.screen(width: 10, height: 4)
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.maxScrollbackLines = 1000
        })

        // Install an expectation with a deadline in the past
        screen.performBlock(joinedThreads: { _, ms, _ in
            let expect = iTermExpect(dry: false)
            let pastDeadline = Date(timeIntervalSinceNow: -1)
            _ = expect.expectRegularExpression("never_match_xyz",
                                               after: nil,
                                               deadline: pastDeadline,
                                               willExpect: nil,
                                               completion: nil)
            ms.updateExpect(from: expect)
        })

        // The deadline has already passed but expiry hasn't been processed yet.
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.terminalAppendMixedAsciiGang(["hello\r\n"].map { self.makeMixedToken($0) })
        })

        // Send a second gang to confirm processing continues correctly after expiry.
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.terminalAppendMixedAsciiGang(["world\r\n"].map { self.makeMixedToken($0) })
        })

        let actual = screen.compactLineDumpWithDividedHistoryAndContinuationMarks()
        XCTAssert(actual.contains("hello"), "Expected 'hello' in grid: \(actual)")
        XCTAssert(actual.contains("world"), "Expected 'world' in grid: \(actual)")
    }

    func testGang_postTriggerActions() {
        // Tests that _postTriggerActions going non-empty (via a prompt-detecting trigger)
        // and then being drained works correctly with gang processing.
        let screen = self.screen(width: 10, height: 4)
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.maxScrollbackLines = 1000
        })

        // Configure a prompt-detecting trigger that matches "prompt>"
        let triggerDict: [String: Any] = [
            "regex": "prompt>",
            "action": "iTermShellPromptTrigger"
        ]
        screen.performBlock(joinedThreads: { _, ms, _ in
            let config = VT100MutableScreenConfiguration()
            config.triggerProfileDicts = [triggerDict]
            ms.setConfig(config)
        })

        // Send text matching the trigger.
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.terminalAppendMixedAsciiGang(["prompt>\r\n"].map { self.makeMixedToken($0) })
        })

        // Remove triggers so only _postTriggerActions state matters for eligibility.
        screen.performBlock(joinedThreads: { _, ms, _ in
            let config = VT100MutableScreenConfiguration()
            config.triggerProfileDicts = []
            ms.setConfig(config)
        })

        // Send more gangs to verify processing continues correctly.
        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.terminalAppendMixedAsciiGang(["after\r\n"].map { self.makeMixedToken($0) })
        })

        screen.performBlock(joinedThreads: { _, ms, _ in
            ms.terminalAppendMixedAsciiGang(["verify\r\n"].map { self.makeMixedToken($0) })
        })

        let actual = screen.compactLineDumpWithDividedHistoryAndContinuationMarks()
        XCTAssert(actual.contains("after"), "Expected 'after' in output: \(actual)")
        XCTAssert(actual.contains("verify"), "Expected 'verify' in output: \(actual)")
    }

    func testDropFirstBlock() {
        let screen = self.screen(width: 8, height: 8)
        session.configuration.maxScrollbackLines = 6
        session.configuration.isDirty = true
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            do {
                let gang = [String(repeating: "a", count: 10) + "\r\n",
                            String(repeating: "b", count: 10) + "\r\n",
                            String(repeating: "c", count: 10) + "\r\n",
                            String(repeating: "d", count: 10) + "\r\n",
                            String(repeating: "e", count: 10) + "\r\n",
                            String(repeating: "f", count: 10) + "\r\n",
                            String(repeating: "g", count: 10) + "\r\n",
                            String(repeating: "h", count: 10) + "\r\n",
                            String(repeating: "i", count: 10) + "\r\n",
                            String(repeating: "j", count: 10) + "\r\n"]
                mutableState.terminalAppendMixedAsciiGang(gang.map { makeMixedToken($0) })
            }
            XCTAssertEqual(screen.compactLineDumpWithHistory(),
                           "dd......\n" +
                           "eeeeeeee\n" +
                           "ee......\n" +
                           "ffffffff\n" +
                           "ff......\n" +
                           "gggggggg\n" +
                           // grid
                           "gg......\n" +
                           "hhhhhhhh\n" +
                           "hh......\n" +
                           "iiiiiiii\n" +
                           "ii......\n" +
                           "jjjjjjjj\n" +
                           "jj......\n" +
                           "........")
            do {
                let gang = [String(repeating: "k", count: 10) + "\r\n",
                            String(repeating: "l", count: 10) + "\r\n",
                            String(repeating: "m", count: 10) + "\r\n",
                            String(repeating: "n", count: 10) + "\r\n",
                            String(repeating: "o", count: 10) + "\r\n"]
                mutableState.terminalAppendMixedAsciiGang(gang.map { makeMixedToken($0) })
            }
            XCTAssertEqual(screen.compactLineDumpWithHistory(),
                           "ii......\n" +
                           "jjjjjjjj\n" +
                           "jj......\n" +
                           "kkkkkkkk\n" +
                           "kk......\n" +
                           "llllllll\n" +
                           // grid
                           "ll......\n" +
                           "mmmmmmmm\n" +
                           "mm......\n" +
                           "nnnnnnnn\n" +
                           "nn......\n" +
                           "oooooooo\n" +
                           "oo......\n" +
                           "........")
        })
    }

    // MARK: - removeSoftEOLBeforeCursor

    func testEraseLineAfterCursorPreservesSoftEOLWhenPreviousLineIsFull() {
        // When text wraps (setting EOL_SOFT) and then an erase-after-cursor
        // happens at column 0 on the next line (as zsh does when redrawing),
        // the soft wrap should be preserved because the previous line is full.
        let screen = screen(width: 5, height: 4)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            // "abcdefgh" wraps: "abcde" on line 0 (EOL_SOFT), "fgh" on line 1
            mutableState.appendString(atCursor: "abcdefgh")
        })
        // Verify initial state: line 0 has EOL_SOFT
        XCTAssertEqual(screen.immutableState.currentGrid.compactLineDumpWithContinuationMarks(),
                       "abcde+\n" +
                       "fgh..!\n" +
                       ".....!\n" +
                       ".....!")
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            // Simulate zsh redraw: CR to column 0, then erase from cursor to end of line
            mutableState.carriageReturn()
            mutableState.eraseLine(beforeCursor: false, afterCursor: true, decProtect: false)
        })
        // Line 0 should still have EOL_SOFT because it's full to the right edge
        XCTAssertEqual(screen.immutableState.currentGrid.compactLineDumpWithContinuationMarks(),
                       "abcde+\n" +
                       ".....!\n" +
                       ".....!\n" +
                       ".....!")
    }

    func testEraseLineAfterCursorRemovesSoftEOLWhenPreviousLineIsNotFull() {
        // When the previous line is NOT full to the right edge, the soft wrap
        // should be removed because the line didn't genuinely wrap.
        let screen = screen(width: 5, height: 4)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            // Write text that wraps
            mutableState.appendString(atCursor: "abcdefgh")
            // Now erase some characters at the end of line 0 to make it not full.
            // Move cursor to position 4 on line 0 and erase to end of line.
            mutableState.currentGrid.cursorX = 4
            mutableState.currentGrid.cursorY = 0
            mutableState.eraseLine(beforeCursor: false, afterCursor: true, decProtect: false)
        })
        // After erasing end of line 0, it should now have EOL_HARD
        // (setCharsFrom:to:toChar: sets EOL_HARD when erasing to right edge)
        // and "fgh" should still be on line 1.
        XCTAssertEqual(screen.immutableState.currentGrid.compactLineDumpWithContinuationMarks(),
                       "abcd.!\n" +
                       "fgh..!\n" +
                       ".....!\n" +
                       ".....!")
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            // Now set line 0 back to EOL_SOFT artificially (simulating an edge case)
            mutableState.currentGrid.setContinuationMarkOnLine(0, to: unichar(EOL_SOFT))
            // Move cursor to (0, 1) and erase after cursor
            mutableState.currentGrid.cursorX = 0
            mutableState.currentGrid.cursorY = 1
            mutableState.eraseLine(beforeCursor: false, afterCursor: true, decProtect: false)
        })
        // Line 0 should now have EOL_HARD because position 4 is null (line not full)
        XCTAssertEqual(screen.immutableState.currentGrid.compactLineDumpWithContinuationMarks(),
                       "abcd.!\n" +
                       ".....!\n" +
                       ".....!\n" +
                       ".....!")
    }

    func testEraseInDisplayAfterCursorPreservesSoftEOLWhenPreviousLineIsFull() {
        // Same as the EL test but for ED (erase in display).
        let screen = screen(width: 5, height: 4)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.appendString(atCursor: "abcdefgh")
        })
        XCTAssertEqual(screen.immutableState.currentGrid.compactLineDumpWithContinuationMarks(),
                       "abcde+\n" +
                       "fgh..!\n" +
                       ".....!\n" +
                       ".....!")
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            // CR to column 0 on line 1, then erase display from cursor to end
            mutableState.carriageReturn()
            mutableState.eraseInDisplay(beforeCursor: false, afterCursor: true, decProtect: false)
        })
        // Line 0 should still have EOL_SOFT
        XCTAssertEqual(screen.immutableState.currentGrid.compactLineDumpWithContinuationMarks(),
                       "abcde+\n" +
                       ".....!\n" +
                       ".....!\n" +
                       ".....!")
    }

    // MARK: - ConEmu progress protocol (OSC 9;4)

    private func screenProgress(_ screen: VT100Screen) -> Int {
        var result = 0
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            result = mutableState.progress.rawValue
        })
        return result
    }

    // Mirrors kMinimumVisibleProgressPercentage in
    // VT100ScreenMutableState+TerminalDelegate.m.
    private let minimumVisibleProgressPercentage = 10

    // The percentage is optional for the paused state, so pausing without one keeps
    // the percentage that is already showing and only changes its color.
    func testProgressPauseWithoutPercentageKeepsCurrentPercentage() {
        let screen = screen(width: 80, height: 24)
        feed(screen, "\u{1b}]9;4;1;60\u{07}")
        XCTAssertEqual(screenProgress(screen), VT100ScreenProgress.successBase.rawValue + 60)

        feed(screen, "\u{1b}]9;4;4\u{07}")
        XCTAssertEqual(screenProgress(screen), VT100ScreenProgress.warningBase.rawValue + 60)
    }

    // The percentage is preserved no matter which base it was in.
    func testProgressPauseWithoutPercentageKeepsErrorPercentage() {
        let screen = screen(width: 80, height: 24)
        feed(screen, "\u{1b}]9;4;2;25\u{07}")
        XCTAssertEqual(screenProgress(screen), VT100ScreenProgress.errorBase.rawValue + 25)

        feed(screen, "\u{1b}]9;4;4\u{07}")
        XCTAssertEqual(screenProgress(screen), VT100ScreenProgress.warningBase.rawValue + 25)
    }

    // With no percentage to keep, show the minimum visible one rather than 0, which
    // would draw a zero-width bar.
    func testProgressPauseWithoutPercentageAndNothingShowingUsesMinimum() {
        let screen = screen(width: 80, height: 24)
        XCTAssertEqual(screenProgress(screen), VT100ScreenProgress.stopped.rawValue)

        feed(screen, "\u{1b}]9;4;4\u{07}")
        XCTAssertEqual(screenProgress(screen),
                       VT100ScreenProgress.warningBase.rawValue + minimumVisibleProgressPercentage)
    }

    // A spinner has no percentage to keep, so it pauses as a spinner rather than
    // turning into a made-up percentage. Pausing again keeps it there.
    func testProgressPauseWithoutPercentageOverSpinnerPausesSpinner() {
        let screen = screen(width: 80, height: 24)
        feed(screen, "\u{1b}]9;4;3\u{07}")
        XCTAssertEqual(screenProgress(screen), VT100ScreenProgress.indeterminate.rawValue)

        feed(screen, "\u{1b}]9;4;4\u{07}")
        XCTAssertEqual(screenProgress(screen), VT100ScreenProgress.pausedIndeterminate.rawValue)

        feed(screen, "\u{1b}]9;4;4\u{07}")
        XCTAssertEqual(screenProgress(screen), VT100ScreenProgress.pausedIndeterminate.rawValue)

        feed(screen, "\u{1b}]9;4;3\u{07}")
        XCTAssertEqual(screenProgress(screen), VT100ScreenProgress.indeterminate.rawValue)
    }

    // A percentage of 0 is showing but would be invisible, so it gets the minimum too.
    func testProgressPauseWithoutPercentageFromZeroUsesMinimum() {
        let screen = screen(width: 80, height: 24)
        feed(screen, "\u{1b}]9;4;1;0\u{07}")
        XCTAssertEqual(screenProgress(screen), VT100ScreenProgress.successBase.rawValue)

        feed(screen, "\u{1b}]9;4;4\u{07}")
        XCTAssertEqual(screenProgress(screen),
                       VT100ScreenProgress.warningBase.rawValue + minimumVisibleProgressPercentage)
    }

    // An explicitly invalid percentage is ignored: an out-of-range value must not
    // change the state the way an absent one does.
    func testProgressPauseWithInvalidPercentageIsIgnored() {
        let screen = screen(width: 80, height: 24)
        feed(screen, "\u{1b}]9;4;1;60\u{07}")

        feed(screen, "\u{1b}]9;4;4;101\u{07}")
        XCTAssertEqual(screenProgress(screen), VT100ScreenProgress.successBase.rawValue + 60)

        feed(screen, "\u{1b}]9;4;4;-1\u{07}")
        XCTAssertEqual(screenProgress(screen), VT100ScreenProgress.successBase.rawValue + 60)
    }

    // An explicit percentage is always honored, including 0.
    func testProgressPauseWithExplicitPercentage() {
        let screen = screen(width: 80, height: 24)
        feed(screen, "\u{1b}]9;4;1;60\u{07}")

        feed(screen, "\u{1b}]9;4;4;30\u{07}")
        XCTAssertEqual(screenProgress(screen), VT100ScreenProgress.warningBase.rawValue + 30)

        feed(screen, "\u{1b}]9;4;4;0\u{07}")
        XCTAssertEqual(screenProgress(screen), VT100ScreenProgress.warningBase.rawValue)

        feed(screen, "\u{1b}]9;4;4;100\u{07}")
        XCTAssertEqual(screenProgress(screen), VT100ScreenProgress.warningBase.rawValue + 100)
    }

    // The other states are unaffected by how the paused state treats a missing
    // percentage.
    func testProgressOtherStatesAreUnchanged() {
        let screen = screen(width: 80, height: 24)

        feed(screen, "\u{1b}]9;4;1;40\u{07}")
        XCTAssertEqual(screenProgress(screen), VT100ScreenProgress.successBase.rawValue + 40)

        // st=1 requires a percentage and ignores an invalid one.
        feed(screen, "\u{1b}]9;4;1;101\u{07}")
        XCTAssertEqual(screenProgress(screen), VT100ScreenProgress.successBase.rawValue + 40)
        feed(screen, "\u{1b}]9;4;1\u{07}")
        XCTAssertEqual(screenProgress(screen), VT100ScreenProgress.successBase.rawValue + 40)

        // st=2 without a percentage falls back to its own sentinel.
        feed(screen, "\u{1b}]9;4;2\u{07}")
        XCTAssertEqual(screenProgress(screen), VT100ScreenProgress.error.rawValue)

        feed(screen, "\u{1b}]9;4;3\u{07}")
        XCTAssertEqual(screenProgress(screen), VT100ScreenProgress.indeterminate.rawValue)

        feed(screen, "\u{1b}]9;4;0\u{07}")
        XCTAssertEqual(screenProgress(screen), VT100ScreenProgress.stopped.rawValue)
    }

    // MARK: - Expiring a stale OSC 9;4 bar

    private func progressGeneration(_ screen: VT100Screen) -> Int {
        var result = 0
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            result = mutableState.progressGeneration
        })
        return result
    }

    private func expireProgress(_ screen: VT100Screen, _ progress: VT100ScreenProgress, generation: Int) {
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.expireProgress(fromProtocol: progress, generation: generation)
        })
    }

    // A program that exits after reporting 100% without sending 9;4;0 (issue
    // 13166) has its bar taken down when it expires.
    func testExpiringUnchangedProgressStopsIt() {
        let screen = screen(width: 80, height: 24)
        feed(screen, "\u{1b}]9;4;1;100\u{07}")
        let progress = VT100ScreenProgress(rawValue: VT100ScreenProgress.successBase.rawValue + 100)!
        let generation = progressGeneration(screen)

        expireProgress(screen, progress, generation: generation)

        XCTAssertEqual(screenProgress(screen), VT100ScreenProgress.stopped.rawValue)
        XCTAssertGreaterThan(progressGeneration(screen), generation)
    }

    // A later report restarts the clock, so the earlier one's expiration must
    // not take down the bar, even when the value is the same.
    func testExpiringAfterNewerReportDoesNothing() {
        let screen = screen(width: 80, height: 24)
        feed(screen, "\u{1b}]9;4;1;50\u{07}")
        let progress = VT100ScreenProgress(rawValue: VT100ScreenProgress.successBase.rawValue + 50)!
        let generation = progressGeneration(screen)
        feed(screen, "\u{1b}]9;4;1;50\u{07}")

        expireProgress(screen, progress, generation: generation)

        XCTAssertEqual(screenProgress(screen), progress.rawValue)
    }

    // A restored session's bar has nobody left to clear it (issue 13166), so
    // the session hears about it and can expire it like a fresh report.
    func testRestoredProgressCanExpire() {
        let original = screen(width: 80, height: 24)
        feed(original, "\u{1b}]9;4;1;40\u{07}")
        let encoder = iTermMutableDictionaryEncoderAdapter.encoder()
        var linesDropped: Int32 = 0
        original.encodeContents(encoder, linesDropped: &linesDropped, unlimited: false)
        let state = try! XCTUnwrap(encoder.mutableDictionary as? [AnyHashable: Any])

        let restored = screen(width: 80, height: 24)
        session.restoredProgressReports.removeAll()
        restored.restore(from: state,
                         includeRestorationBanner: false,
                         reattached: false,
                         isArchive: false,
                         largeContentProvider: nil)
        let progress = VT100ScreenProgress(rawValue: VT100ScreenProgress.successBase.rawValue + 40)!
        XCTAssertEqual(screenProgress(restored), progress.rawValue)
        let generation = progressGeneration(restored)
        XCTAssertEqual(session.restoredProgressReports.count, 1)
        XCTAssertEqual(session.restoredProgressReports.first?.0, progress)
        XCTAssertEqual(session.restoredProgressReports.first?.1, generation)

        expireProgress(restored, progress, generation: generation)

        XCTAssertEqual(screenProgress(restored), VT100ScreenProgress.stopped.rawValue)
    }

    // OSC 7501 records can change the bar without moving the generation. That
    // bar is theirs, so an expiration for the 9;4 value under it leaves it be.
    func testExpiringProgressSomethingElseChangedDoesNothing() {
        let screen = screen(width: 80, height: 24)
        feed(screen, "\u{1b}]9;4;1;50\u{07}")
        let progress = VT100ScreenProgress(rawValue: VT100ScreenProgress.successBase.rawValue + 50)!
        let generation = progressGeneration(screen)
        let paused = VT100ScreenProgress(rawValue: VT100ScreenProgress.warningBase.rawValue + 50)!
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.progress = paused
        })

        expireProgress(screen, progress, generation: generation)

        XCTAssertEqual(screenProgress(screen), paused.rawValue)
    }

}

// a very simple LCG-based RNG
struct SeededGenerator: RandomNumberGenerator {
    // pick any non‑zero seed
    init(seed: UInt64) { state = seed }
    private var state: UInt64
    mutating func next() -> UInt64 {
        // constants from Numerical Recipes
        state = 6364136223846793005 &* state &+ 1
        return state
    }
    mutating func next(in outputRange: Range<Int>) -> Int {
        let raw = next()
        let temp = Int128(outputRange.lowerBound) + Int128(raw)
        return Int(temp % Int128(outputRange.count))
    }
    mutating func coinflip(p: Double) -> Bool {
        let value = Double(next())
        let threshold = Double(UInt64.max) * p
        return value < threshold
    }
}

class FakeSession: NSObject, VT100ScreenDelegate {
    var keyReportingFlagsAtChange = [VT100TerminalKeyReportingFlags]()
    var tmuxInputHandler: ((VT100Token) -> Void)?
    var screen: VT100Screen?
    var configuration = VT100MutableScreenConfiguration()
    var selection = iTermSelection()

    /// Raw OSC 72 content strings delivered via screenDidReceiveKittyDragAndDrop,
    /// in order. Used by KittyDnDParsingTests.
    var kittyDragAndDropContents = [String]()

    /// Every screenLogWorkingDirectory call, in order: the directory and whether the
    /// report proved it came from this machine.
    var loggedWorkingDirectories = [(directory: String?, locality: VT100ScreenWorkingDirectoryLocality)]()

    /// Number of times screenGetWorkingDirectory(forReportedChange:completion:) was invoked. Used by
    /// the OSC 7 receiver tests to assert a pathless report doesn't poll the local
    /// child process for its cwd.
    var getWorkingDirectoryCallCount = 0

    /// What screenGetWorkingDirectory(forReportedChange:completion:) reports, as if polled.
    var workingDirectoryFromPoll: String?

    /// Set true when screenDidReceiveOSC7WhileDisabled fires, so the acceptOSC7
    /// gate test can assert the warning path was taken.
    var didWarnOSC7Disabled = false

    /// OSC 7501 reports delivered via screenReportProgramStatusReports, in order.
    var programStatusReports = [ProgramStatusReport]()

    /// Times OSC 7501 reports were delivered, however many each delivery held.
    var programStatusDeliveries = 0

    /// OSC 7501 reports and record removals, in the order they arrived.
    var programStatusEvents = [String]()

    /// Times screenRemoveProgramStatusRecords fired (a full reset).
    var removeProgramStatusRecordsCount = 0

    /// The answer to “Allow Terminal-Initiated Download?” and how many times it was asked.
    var allowsDownloads = true
    var downloadConfirmationRequests = 0

    func screenConvertAbsoluteRange(_ range: VT100GridAbsCoordRange, toTextDocumentOfType type: String?, filename: String?, forceWide: Bool) {

    }

    func screenDidReceiveKittyDragAndDrop(_ content: String) {
        kittyDragAndDropContents.append(content)
    }
    
    func screenDidHookSSHConductor(withToken token: String, uniqueID: String, boolArgs: String, sshargs: String, dcsID: String, parentDepth: Int32, savedState: [AnyHashable : Any]) {

    }

    func screenDidFailToParseSSHConductorHook(withToken token: String, uniqueID: String, dcsID: String, parentDepth: Int32, savedState: [AnyHashable : Any]) {

    }
    
    func screenDidReadSSHConductorLine(_ string: String, depth: Int32) {

    }
    
    func screenDidUnhookSSHConductor(withDCSID dcsID: String?, depth: Int32) {

    }
    
    func screenDidBeginSSHConductorCommand(withIdentifier identifier: String, depth: Int32) {

    }
    
    func screenDidEndSSHConductorCommand(withIdentifier identifier: String, type: String, status: UInt8, depth: Int32) {

    }
    
    func screenHandleSSHSideChannelOutput(_ string: String, pid: Int32, channel: UInt8, depth: Int32) {

    }
    
    func screenDidReadSSHPaneOutput(_ data: Data, pid: Int32, depth: Int32) {
    }

    func screenDidReadRawSSHData(_ data: Data) {

    }
    
    func screenDidTerminateSSHProcess(_ pid: Int32, code: Int32, depth: Int32) {

    }

    func screenHandleIT2(_ string: String?, depth: Int32) {

    }

    func screenWillBeginSSHIntegration() {

    }

    func screenDidRefuseSSHIntegrationForLocalIt2ssh() {

    }
    
    func screenBeginSSHIntegration(withToken token: String, nonce: String, uniqueID: String, encodedBA: String,
                                   sshArgs: String, injectShellIntegration: Bool) {

    }
    
    func screenEndSSH(_ uniqueID: String) -> Int {
        return 0
    }
    
    func screenSSHLocation() -> String? {
        return "localhost"
    }
    
    func screenBeginFramerRecovery(_ parentDepth: Int32) -> Bool {
        return true
    }
    
    func screenHandleFramerRecoveryString(_ string: String) -> iTerm2SharedARC.ConductorRecovery? {
        nil
    }
    
    func screenFramerRecoveryDidFinish() {

    }
    
    func screenDidResynchronizeSSH() {

    }
    
    func screenEnsureDefaultMode() {

    }
    
    func screenWillSynchronize() {

    }
    
    func screenDidSynchronize() {

    }
    
    func screenOpen(_ url: URL?, completion: @escaping () -> Void) {
        completion()
    }
    
    func screenReportIconTitle() {

    }
    
    func screenReportWindowTitle() {

    }
    
    func screenSetPointerShape(_ pointerShape: String) {

    }
    
    func screenDidShiftLines(atAbsLine absLine: Int64, by delta: Int64, mark: (any iTermWidthSavingMark)?, reason: iTermLinesShiftedReason, replacedRange: NSRange, converter: @escaping (VT100GridCoord) -> VT100GridCoord) {

    }

    func screenDidClearFromAbsoluteLine(toEnd absY: Int64,
                                        keepingAbsLinesFrom keptFrom: Int64,
                                        through keptThrough: Int64,
                                        movedUpBy: Int64) {

    }

    func screenResizeResilientCoordinates(_ convert: @escaping (VT100GridAbsCoord) -> VT100GridAbsCoord) {

    }

    func screenResizeResilientCoordinates(forSavedTree convert: @escaping (VT100GridAbsCoord) -> VT100GridAbsCoord,
                                          guid savedTreeMainGuid: String) {

    }

    func screenSetTabStatus(_ status: VT100TabStatusUpdate) {

    }

    func screenReportProgramStatusReports(_ reports: [ProgramStatusReport]) {
        programStatusDeliveries += 1
        programStatusReports.append(contentsOf: reports)
        programStatusEvents.append(contentsOf: reports.map { "report \($0.state.rawValue)" })
    }

    func screenDidClearTabStatusForReset() {

    }

    func screenRemoveProgramStatusRecords() {
        removeProgramStatusRecordsCount += 1
        programStatusEvents.append("remove")
    }

    func screenProgressWasReset(withGeneration generation: Int) {

    }

    func screenProgressProtocolDidReport(_ progress: VT100ScreenProgress, generation: Int) {

    }

    /// (progress, generation) for each screenProgressWasRestored call, in order.
    var restoredProgressReports = [(VT100ScreenProgress, Int)]()

    func screenProgressWasRestored(_ progress: VT100ScreenProgress, generation: Int) {
        restoredProgressReports.append((progress, generation))
    }

    func screenStatPath(_ path: String, queue: dispatch_queue_t, completion: @escaping (Int32, UnsafePointer<stat>) -> Void) {
        var s = stat()
        completion(0, &s)
    }
    
    func screenStartWrappedCommand(_ command: String, channel uid: String) {

    }
    
    func screenSync(_ mutableState: VT100ScreenMutableState) {

    }
    
    func screenUpdateCommandUse(withGuid screenmarkGuid: String, onHost lastRemoteHost: (any VT100RemoteHostReading)?, toReferToMark screenMark: any VT100ScreenMarkReading) {

    }
    
    func screenExecutorDidUpdate(_ update: VT100ScreenTokenExecutorUpdate) {

    }
    
    func screenSwitchToSharedState() -> VT100ScreenState {
        screen!.switchToSharedState()
    }
    
    // Like PTYSession. Without this, the screen keeps reading the mutable state through the
    // sanitizing adapter after the first join, racing the mutation queue.
    func screenRestore(_ state: VT100ScreenState?) {
        guard let state else {
            return
        }
        screen?.restore(state)
    }
    
    func screenConfiguration() -> VT100MutableScreenConfiguration {
        configuration
    }
    
    func screenSyncExpect(_ mutableState: VT100ScreenMutableState) {

    }
    
    func screenOfferToDisableTriggersInInteractiveApps() {

    }
    
    func screenDidUpdateReturnCode(forMark mark: any VT100ScreenMarkReading, remoteHost: (any VT100RemoteHostReading)?) {

    }
    
    func screenCopyString(toPasteboard string: String) {

    }
    
    func screenReportPasteboard(_ pasteboard: String, completion: @escaping () -> Void) {
        completion()
    }
    
    func screenPostUserNotification(_ string: String, rich: Bool) {

    }
    
    func screenRestoreColors(from slot: SavedColorsSlot) {
    }
    
    func screenStringForKeypress(withCode keycode: UInt16, flags: NSEvent.ModifierFlags, characters: String, charactersIgnoringModifiers: String) -> String? {
        characters
    }
    
    func screenDidAppendImageData(_ data: Data) {

    }
    
    func screenAppend(_ array: ScreenCharArray, metadata: iTermImmutableMetadata, lineBufferGeneration: Int64) {

    }
    
    func screenApplicationKeypadModeDidChange(_ mode: Bool) {

    }
    
    func screenTerminalAttemptedPasteboardAccess() {

    }
    
    func screenReportFocusWillChange(to reportFocus: Bool) {

    }
    
    func screenReportPasteBracketingWillChange(to bracket: Bool) {

    }
    
    func screenDidReceiveLineFeed(atLineBufferGeneration lineBufferGeneration: Int64) {

    }
    
    func screenSoftAlternateScreenModeDidChange(to enabled: Bool, showingAltScreen showing: Bool) {

    }
    
    func screenReportKeyUpDidChange(_ reportKeyUp: Bool) {

    }
    
    func screenConfirmDownloadNamed(_ name: String, canExceedSize limit: Int) -> Bool {
        true
    }
    
    func screenConfirmDownloadAllowed(_ name: String, size: Int, displayInline: Bool, promptIfBig: UnsafeMutablePointer<ObjCBool>) -> Bool {
        downloadConfirmationRequests += 1
        return allowsDownloads
    }
    
    func screenAskAboutClearingScrollback() {

    }

    func screenDidClearScrollbackWithPermission() {
    }
    
    func screenRangeOfVisibleLines() -> VT100GridRange {
        return VT100GridRangeMake(0, 25)

    }
    
    func screenDidResize() {

    }
    
    func screenSuggestShellIntegrationUpgrade() {

    }
    
    func screenDidDetectShell(_ shell: String) {

    }

    func screenDidReportShellIntegrationVersion(_ version: Int, shell: String?) {
    }
    
    func screenSetBackgroundImageFile(_ filename: String) {

    }
    
    func screenSetBadgeFormat(_ theFormat: String) {

    }
    
    func screenSetUserVar(_ kvp: String) {

    }

    func screenDidReportCloneState(_ payload: String, connectionDepth depth: Int32) {
    }
    
    func screenShouldReduceFlicker() -> Bool {
        false
    }
    
    func screenUnicodeVersion() -> Int {
        9
    }
    
    func screenSetUnicodeVersion(_ unicodeVersion: Int) {

    }
    
    func screenSetLabel(_ label: String, forKey keyName: String, absLineOfCursor: Int64) {

    }
    
    func screenPushKeyLabels(_ value: String) {

    }
    
    func screenPopKeyLabels(_ value: String) {

    }
    
    func screenSendModifiersDidChange() {

    }
    
    func screenDidResetKeyReportingLocally() {

    }

    func screenKeyReportingFlagsDidChange(_ wholeValueReplaced: Bool) {
        keyReportingFlagsAtChange.append(screen!.terminalKeyReportingFlags)
    }
    
    func screenReportVariableNamed(_ name: String) {

    }
    
    func screenReportCapabilities() {

    }
    
    func screenCommandDidChange(to command: String, atPrompt: Bool, hadCommand: Bool, haveCommand: Bool) {

    }
    
    func screenDidExecuteCommand(_ command: String?, range: VT100GridCoordRange, onHost host: (any VT100RemoteHostReading)?, inDirectory directory: String?, mark: (any VT100ScreenMarkReading)?) {

    }
    
    func screenCommandDidExit(withCode code: Int32, keyReportingFlags: VT100TerminalKeyReportingFlags, mark maybeMark: (any VT100ScreenMarkReading)?, output: CommandOutput?) {

    }
    
    func screenCommandDidAbort(with output: CommandOutput?, command: String, mark: any VT100ScreenMarkReading) {

    }
    
    func screenLogWorkingDirectory(onAbsoluteLine absLine: Int64, remoteHost: (any VT100RemoteHostReading)?, withDirectory directory: String?, pushType: VT100ScreenWorkingDirectoryPushType, locality: VT100ScreenWorkingDirectoryLocality, accepted: Bool) {
        loggedWorkingDirectories.append((directory: directory, locality: locality))

    }
    
    func screenDidClearScrollbackBuffer() {

    }
    
    func screenMouseModeDidChange() {

    }
    
    func screenFlashImage(_ identifier: String) {

    }
    
    func screenRequestAttention(_ request: VT100AttentionRequestType) {

    }
    
    func screenDidUseDECRQCRA() {
    }

    func screenDidTryToUseDECRQCRA() {

    }
    
    func screenDisinterSession() {

    }
    
    func screenGetWorkingDirectory(forReportedChange reportedChange: Bool, completion: @escaping (String?) -> Void) {
        getWorkingDirectoryCallCount += 1
        completion(workingDirectoryFromPoll)
    }
    
    func screenSetCursorVisible(_ visible: Bool) {

    }
    
    func screenSetHighlightCursorLine(_ highlight: Bool) {

    }
    
    func screenClearCapturedOutput() {

    }
    
    func screenCursorDidMove(toLine line: Int32) {

    }
    
    func screenHasView() -> Bool {
        true
    }
    
    func screenSaveScrollPosition() {

    }
    
    func screenDidAdd(_ mark: any iTermMarkProtocol, alert: Bool, completion: @escaping () -> Void) {
        completion()
    }
    
    /// Number of screenPromptDidStart(atLine:) calls. Used by the OSC 7 receiver
    /// tests to assert a shell-integration OSC 7 (machineID present) does not
    /// establish the prompt, while a third-party OSC 7 does.
    var promptDidStartCallCount = 0
    func screenPromptDidStart(atLine line: Int32) {
        promptDidStartCallCount += 1
    }

    func screenPromptOfNonInitialKindDidStart(_ kind: VT100PromptKind) {

    }

    func screenPromptDidEnd(withMark mark: any VT100ScreenMarkReading, command: String?, cursor: VT100GridAbsCoord, workingDirectory: String?, encoding: UInt) {

    }
    
    func screenStealFocus() {

    }
    
    func screenSetProfile(toProfileNamed value: String) {

    }
    
    func screenSetPasteboard(_ value: String) {

    }
    
    func screenDidAddNote(_ note: any PTYAnnotationReading, focus: Bool, visible: Bool) {

    }
    
    func screenDidAdd(_ porthole: any iTerm2SharedARC.ObjCPorthole) {

    }
    
    func screenCopyBufferToPasteboard() {

    }
    
    func screenAppendData(toPasteboard data: Data) {

    }
    
    func screenWillReceiveFileNamed(_ name: String, ofSize size: Int, preconfirmed: Bool) {

    }
    
    func screenDidFinishReceivingFile() {

    }
    
    func screenDidFinishReceivingInlineFile() {

    }
    
    func screenDidReceiveBase64FileData(_ data: String, confirm: (String, Int, Int) -> Void) {
        confirm("string", 0, 1)
    }
    
    func screenFileReceiptEndedUnexpectedly() {

    }

    func screenRequestUpload(_ args: String, completion: @escaping () -> Void) {
        completion()
    }

    func screenSetCurrentTabColor(_ color: NSColor?) {

    }
    
    func screenSetTabColorRedComponent(to color: CGFloat) {

    }
    
    func screenSetTabColorGreenComponent(to color: CGFloat) {

    }
    
    func screenSetTabColorBlueComponent(to color: CGFloat) {

    }
    
    // Like PTYSession, which writes the color to the profile and reloads the color map from it.
    func screenSetColor(_ color: NSColor?, profileKey: String?) {
        guard let color, let profileKey, let screen else {
            return
        }
        let keys = iTermColorMap.colormapKeyToProfileKeyDictionary().keys.map { $0.int32Value }
        if let key = keys.first(where: { screen.colorMap.profileKey(forColorMapKey: $0) == profileKey }) {
            screen.setColor(color, forKey: key)
        }
    }

    @objc func screenSetColorBinding(_ expression: String, forProfileKey profileKey: String) {
    }

    func screenResetColor(withColorMapKey key: Int32, profileKey: String, dark: Bool) {
    }

    func screenEscapeSequenceColorSnapshot() -> EscapeSequenceColorSnapshot? {
        nil
    }

    func screenApplyEscapeSequenceColorOperation(_ operation: EscapeSequenceColorOperation) {
    }
    
    func screenSelectColorPresetNamed(_ name: String) {

    }
    
    func screenCurrentHostDidChange(_ host: any VT100RemoteHostReading, pwd workingDirectory: String?, viaSSHIntegration: Bool) {

    }
    
    func screenCurrentDirectoryDidChange(to newPath: String?, remoteHost: (any VT100RemoteHostReading)?) {

    }
    
    func screenDidReceiveCustomEscapeSequence(withParameters parameters: [String : String], payload: String) {

    }
    
    func screenMiniaturizeWindow(_ flag: Bool) {

    }
    
    func screenRaise(_ flag: Bool) {

    }
    
    func screenSetPreferredProxyIcon(_ value: String?) {

    }
    
    func screenWindowIsMiniaturized() -> Bool {
        false
    }
    
    func screenSendReport(_ data: Data) {

    }

    func screenSendTmuxOSC4Report(_ data: Data) {

    }
    
    func screenDidSendAllPendingReports() {

    }
    
    func screenWindowScreenFrame() -> NSRect {
        NSRect(x: 0, y: 0, width: 6000, height: 6000)
    }
    
    func screenWindowFrame() -> NSRect {
        NSRect(x: 0, y: 0, width: 1000, height: 1000)
    }
    
    func screenSize() -> NSSize {
        NSSize(width: 1000, height: 1000)
    }

    @objc(screenPushCurrentTitleForWindow:)
    func screenPushCurrentTitle(forWindow flag: Bool) {

    }

    @objc(screenPopCurrentTitleForWindow:completion:)
    func screenPopCurrentTitle(forWindow flag: Bool, completion: @escaping () -> Void) {
        completion()
    }
    
    func screenNumber() -> Int32 {
        0
    }
    
    func screenWindowIndex() -> Int32 {
        0
    }
    
    func screenTabIndex() -> Int32 {
        0
    }
    
    func screenViewIndex() -> Int32 {
        0
    }
    
    func screenStartTmuxMode(withDCSIdentifier dcsID: String) {

    }
    
    func screenHandleTmuxInput(_ token: VT100Token) {
        tmuxInputHandler?(token)
    }
    
    func screenShouldTreatAmbiguousCharsAsDoubleWidth() -> Bool {
        false
    }
    
    func screenActivateBellAudibly(_ audibleBell: Bool, visibly flashBell: Bool, showIndicator showBellIndicator: Bool, quell: Bool) {

    }
    
    func screenPrintStringIfAllowed(_ printBuffer: String, completion: @escaping () -> Void) {
        completion()
    }
    
    func screenPrintVisibleAreaIfAllowed() {

    }
    
    func screenShouldSendContentsChangedNotification() -> Bool {
        false
    }
    
    func screenRemoveSelection() {

    }
    
    func screenMoveSelectionUp(by n: Int32, inRegion region: VT100GridRect, regionAbsTop: Int64) {

    }
    
    func screenResetTailFind() {

    }
    
    func screenSelection() -> iTermSelection? {
        selection
    }
    
    func screenCellSize() -> NSSize {
        NSSize(width: 10, height: 10)
    }
    
    func screenClearHighlights() {

    }
    
    func screenNeedsRedraw() {

    }
    
    func screenScheduleRedrawSoon() {

    }
    
    func screenUpdateDisplay(_ redraw: Bool) {

    }
    
    func screenRefreshFindOnPageView() {

    }
    
    func screenSizeDidChangeWithNewTopLine(at newTop: Int32) {

    }
    
    func screenDidReset() {

    }

    func screenDidReceiveOSC7WhileDisabled() {
        // The screen has already applied the policy; "presenting" is just a record.
        didWarnOSC7Disabled = true
    }

    func screenAllowTitleSetting() -> Bool {
        false
    }
    
    func screenDidAppendString(toCurrentLine string: String, isPlainText plainText: Bool, foreground fg: screen_char_t, background bg: screen_char_t, atPrompt: Bool, encoding: UInt, colorMap: (any iTermColorMapReading)?) {

    }
    
    func screenDidAppendAsciiData(toCurrentLine asciiData: Data, foreground fg: screen_char_t, background bg: screen_char_t, atPrompt: Bool, colorMap: (any iTermColorMapReading)?) {

    }
    
    func screenRevealComposer(withPrompt prompt: [ScreenCharArray]) {

    }

    func screenRevealComposer(forRedrawnPrompt prompt: [ScreenCharArray]) {

    }
    
    func screenDismissComposer() {

    }
    
    func screenAppendString(toComposer string: String) {

    }
    
    func screenSetCursorBlinking(_ blink: Bool) {

    }
    
    func screenCursorIsBlinking() -> Bool {
        false
    }
    
    func screenSetCursorType(_ type: ITermCursorType) {

    }
    
    func screenGet(_ cursorTypeOut: UnsafeMutablePointer<ITermCursorType>, blinking: UnsafeMutablePointer<ObjCBool>) {

    }
    
    func screenResetCursorTypeAndBlink() {

    }
    
    func screenShouldInitiateWindowResize() -> PTYSessionResizePermission {
        .denied
    }
    
    func screenResize(toWidth width: Int32, height: Int32) {

    }
    
    func screenSetSize(_ proposedSize: VT100GridSize) {

    }
    
    func screenSetPointSize(_ proposedSize: NSSize) {

    }
    
    func screenSetWindowTitle(_ title: String) {

    }
    
    func screenWindowTitle() -> String? {
        "Window Title"
    }
    
    func screenIconTitle() -> String {
        "Icon Title"
    }
    
    func screenSetIconName(_ name: String) {

    }
    
    func screenSetSubtitle(_ subtitle: String) {

    }
    
    func screenName() -> String {
        return "Name"
    }
    
    func screenWindowIsFullscreen() -> Bool {
        false
    }
    
    func screenMoveWindowTopLeftPoint(to point: NSPoint) {

    }

    func screenSetWindowFrame(_ frame: NSRect) {

    }

    let scope = iTermVariableScope()
    func triggerSideEffectVariableScope() -> iTermVariableScope {
        return scope
    }
    
    func triggerSideEffectSetTitle(_ newName: String) {
    }
    
    func triggerSideEffectInvokeFunctionCall(_ invocation: String, withVariables temporaryVariables: [AnyHashable : Any], captures captureStringArray: [String], trigger: Trigger) {
    }
    
    func triggerSideEffectSetValue(_ value: Any?, forVariableNamed name: String) {
    }
    
    func triggerSideEffectCurrentDirectoryDidChange(_ newPath: String) {
    }
    
    func triggerSideEffectShowCapturedOutputTool() {
    }
    
    func triggerWriteTextWithoutBroadcasting(_ text: String) {
    }
    
    func triggerSideEffectShowAlert(withMessage message: String, rateLimit: iTermRateLimitedUpdate, disable: @escaping () -> Void) {
    }
    
    func triggerSideEffectRunBackgroundCommand(_ command: String, pool: iTermBackgroundCommandRunnerPool) {
    }
    
    func triggerSideEffectOpenPasswordManager(toAccountName accountName: String?) {
    }
    
    func triggerSideEffectShowCapturedOutputToolNotVisibleAnnouncementIfNeeded() {

    }

    func triggerSideEffectShowShellIntegrationRequiredAnnouncement() {

    }

    func triggerSideEffectDidCaptureOutput() {

    }

    func triggerSideEffectLaunchCoprocess(withCommand command: String, identifier: String?, silent: Bool, triggerTitle: String) {

    }

    func triggerSideEffectPostUserNotification(withMessage message: String) {

    }

    func triggerSideEffectStopScrolling(atLine absLine: Int64) {

    }

    func triggerSideEffectEnterWorkgroup(withIdentifier workgroupUniqueIdentifier: String) {

    }

    func triggerSideEffectExitWorkgroupLeaderOnly(_ leaderOnly: Bool) {

    }

    func triggerSideEffectSetSessionSpecificProfileBool(_ value: Bool, forKey profileKey: String) {

    }

    private let colorMap = iTermColorMap()

    func immutableColorMap(_ colorMap: (any iTermColorMapReading)!, didChangeColorForKey theKey: iTermColorMapKey, from before: NSColor!, to after: NSColor!) {
    }
    
    func immutableColorMap(_ colorMap: (any iTermColorMapReading)!, dimmingAmountDidChangeTo dimmingAmount: Double) {
    }
    
    func immutableColorMap(_ colorMap: (any iTermColorMapReading)!, mutingAmountDidChangeTo mutingAmount: Double) {
    }
    
    func objectMethodRegistry() -> iTermBuiltInFunctions? {
        return nil
    }
    
    func objectScope() -> iTermVariableScope? {
        return nil
    }

    func screenDidBecomeAutoComposerEligible() {
    }

    func screenDidExecuteCommand(_ command: String?, absRange range: VT100GridAbsCoordRange, onHost host: (any VT100RemoteHostReading)?, inDirectory directory: String?, mark: (any VT100ScreenMarkReading)?, keyReportingFlags: VT100TerminalKeyReportingFlags, paused: Bool) {
    }

    func screenOfferToDisableTriggers(inInteractiveApps stats: String) {
    }

    func screenExecDidFail() {
    }
    func screenSetProfileProperties(_ dict: [AnyHashable : Any]) {
    }

    func triggerSessionSetBufferInput(_ shouldBuffer: Bool) {
    }

    func screenOffscreenCommandLineShouldBeVisibleForCurrentCommand() -> Bool {
        return false
    }

    func screenUpdateBlock(_ blockID: String, action: iTermUpdateBlockAction) {
    }

    func screenPollLocalDirectoryOnly() {
    }
}
