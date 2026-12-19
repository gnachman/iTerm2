//
//  TmuxScrolledLinesTests.swift
//  ModernTests
//
//  When a tmux pane grows taller, tmux brings back from history only the lines that scrolled
//  off since the screen was last cleared, and leaves the rest of the new rows blank. A tmux
//  integration pane has to do the same, or its cursor ends up on a different row than tmux's
//  (issue 13300).
//

import XCTest
@testable import iTerm2SharedARC

final class TmuxScrolledLinesTests: XCTestCase {
    private static let width: Int32 = 10
    private static let height: Int32 = 4

    private var session = FakeSession()

    private func makeScreen(tmux: Bool = true,
                            clearScrollbackAllowed: Bool = true,
                            height: Int32 = TmuxScrolledLinesTests.height,
                            saveToScrollbackInAlternateScreen: Bool = true,
                            tabsWriteCells: Bool = false) -> VT100Screen {
        session = FakeSession()
        session.configuration.saveToScrollbackInAlternateScreen = saveToScrollbackInAlternateScreen
        session.configuration.unicodeVersion = 9
        session.configuration.maxScrollbackLines = 1000
        session.configuration.isTmuxClient = tmux
        session.configuration.tmuxTabsWriteCells = tabsWriteCells
        session.configuration.clearScrollbackAllowed = clearScrollbackAllowed
        session.configuration.isDirty = true
        let screen = VT100Screen()
        session.screen = screen
        screen.delegate = session
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.terminalEnabled = true
            mutableState.terminal?.termType = "xterm"
            mutableState.terminal?.encoding = String.Encoding.utf8.rawValue
            screen.destructivelySetScreenWidth(Self.width,
                                               height: height,
                                               mutableState: mutableState)
        })
        return screen
    }

    private func feed(_ screen: VT100Screen, _ string: String) {
        screen.inject(Data(string.utf8))
        screen.waitForQueuedTokensForTesting()
    }

    private func resize(_ screen: VT100Screen, width: Int32 = TmuxScrolledLinesTests.width, height: Int32) {
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.setSize(VT100GridSizeMake(width, height), delegate: screen.delegate!)
        })
    }

    private func rows(_ screen: VT100Screen) -> [String] {
        return screen.compactLineDump().components(separatedBy: "\n").map {
            $0.replacingOccurrences(of: ".", with: "")
        }
    }

    // Prints 1 through 8, so 1 through 4 scroll into history and 5 through 8 are on the screen.
    private func fillWithHistory(_ screen: VT100Screen) {
        feed(screen, (1...8).map(String.init).joined(separator: "\r\n"))
    }

    // MARK: - Screen

    func testGrowAfterClearBringsBackOnlyLinesScrolledSinceTheClear() {
        let screen = makeScreen()
        fillWithHistory(screen)
        feed(screen, "\u{1b}[H\u{1b}[2J")
        // a scrolls off; it's the only line that did since the clear.
        feed(screen, "a\r\nb\r\nc\r\nd\r\ne")
        resize(screen, height: 8)
        XCTAssertEqual(rows(screen), ["a", "b", "c", "d", "e", "", "", ""])
        XCTAssertEqual(screen.cursorY(), 5)
        XCTAssertEqual(screen.cursorX(), 2)
    }

    func testGrowRightAfterClearBringsBackNothing() {
        let screen = makeScreen()
        fillWithHistory(screen)
        feed(screen, "\u{1b}[H\u{1b}[2Jx")
        resize(screen, height: 8)
        XCTAssertEqual(rows(screen), ["x", "", "", "", "", "", "", ""])
        XCTAssertEqual(screen.cursorY(), 1)
    }

    func testClearAtTopLeftWithED0AlsoResets() {
        let screen = makeScreen()
        fillWithHistory(screen)
        feed(screen, "\u{1b}[H\u{1b}[Jx")
        resize(screen, height: 8)
        XCTAssertEqual(rows(screen), ["x", "", "", "", "", "", "", ""])
    }

    func testClearingAnEmptyScreenDoesNotReset() {
        let screen = makeScreen()
        fillWithHistory(screen)
        scrollOneLineThenBlankTheScreen(screen)
        XCTAssertTrue(clearAndGrowBringsBackA(screen))
    }

    // After a clear, scrolls a off (the count becomes 1), then blanks the screen and homes the
    // cursor, so whether the next clear resets the count depends only on what's written next.
    private func scrollOneLineThenBlankTheScreen(_ screen: VT100Screen) {
        feed(screen, "\u{1b}[H\u{1b}[2J")
        feed(screen, "a\r\nb\r\nc\r\nd\r\n\u{1b}[2K\u{1b}[A\u{1b}[2K\u{1b}[A\u{1b}[2K\u{1b}[A\u{1b}[2K")
    }

    // Clears the screen, writes x, grows to 8 rows, and says whether a came back, as it does when
    // the clear didn't reset the count.
    private func clearAndGrowBringsBackA(_ screen: VT100Screen) -> Bool {
        feed(screen, "\u{1b}[H\u{1b}[2Jx")
        resize(screen, height: 8)
        let result = rows(screen)
        XCTAssertTrue(result == ["a", "x", "", "", "", "", "", ""] || result == ["x", "", "", "", "", "", "", ""],
                      "\(result)")
        return result.first == "a"
    }

    private func row0(_ screen: VT100Screen) -> [screen_char_t] {
        var result = [screen_char_t]()
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            let grid = mutableState.currentGrid
            if let line = grid.immutableScreenChars(atLineNumber: 0) {
                result = Array(UnsafeBufferPointer(start: line, count: Int(grid.size.width)))
            }
        })
        return result
    }

    // Before tmux 3.6 a tab only moves the cursor and writes no cell, so a screen holding nothing
    // but a tab is empty to tmux and clearing it doesn't reset the count. iTerm2 fills the skipped
    // cells with tab fillers, which must not count as content then.
    func testBeforeTmux36ClearingAScreenWithOnlyATabDoesNotReset() {
        let screen = makeScreen(tabsWriteCells: false)
        fillWithHistory(screen)
        scrollOneLineThenBlankTheScreen(screen)
        feed(screen, "\t")
        XCTAssertTrue(row0(screen).contains { ScreenCharIsTAB_FILLER($0) }, "the tab should leave fillers")
        XCTAssertTrue(clearAndGrowBringsBackA(screen))
    }

    func testBeforeTmux36ClearingAScreenWithOnlyAColoredTabDoesNotReset() {
        let screen = makeScreen(tabsWriteCells: false)
        fillWithHistory(screen)
        scrollOneLineThenBlankTheScreen(screen)
        feed(screen, "\u{1b}[41m\t\u{1b}[m")
        XCTAssertTrue(row0(screen).contains { ScreenCharIsTAB_FILLER($0) }, "the tab should leave fillers")
        XCTAssertTrue(clearAndGrowBringsBackA(screen))
    }

    // From tmux 3.6 a tab over blank cells writes a tab cell, so the screen has content.
    func testFromTmux36ClearingAScreenWithOnlyATabResets() {
        let screen = makeScreen(tabsWriteCells: true)
        fillWithHistory(screen)
        scrollOneLineThenBlankTheScreen(screen)
        feed(screen, "\t")
        XCTAssertTrue(row0(screen).contains { ScreenCharIsTAB_FILLER($0) }, "the tab should leave fillers")
        XCTAssertFalse(clearAndGrowBringsBackA(screen))
    }

    func testClearingAScreenWithTextBeforeATabResets() {
        let screen = makeScreen(tabsWriteCells: false)
        fillWithHistory(screen)
        scrollOneLineThenBlankTheScreen(screen)
        feed(screen, "b\t")
        XCTAssertFalse(clearAndGrowBringsBackA(screen))
    }

    // A kitty image placeholder is text the program wrote, so tmux has a cell for it, even though
    // iTerm2 marks the cell as an image.
    func testClearingAScreenWithOnlyAKittyPlaceholderResets() {
        let screen = makeScreen()
        fillWithHistory(screen)
        scrollOneLineThenBlankTheScreen(screen)
        feed(screen, "\u{10EEEE}")
        XCTAssertTrue(row0(screen).contains { $0.image != 0 && $0.virtualPlaceholder != 0 },
                      "the placeholder should be an image cell")
        XCTAssertFalse(clearAndGrowBringsBackA(screen))
    }

    // A space is a written cell, so tmux counts it as content.
    func testClearingAScreenWithOnlyASpaceResets() {
        let screen = makeScreen()
        fillWithHistory(screen)
        scrollOneLineThenBlankTheScreen(screen)
        feed(screen, " ")
        XCTAssertFalse(clearAndGrowBringsBackA(screen))
    }

    // tmux ignores DECDWL, and erasing the row leaves only iTerm2's spacers behind.
    func testClearingAScreenWithOnlyAnErasedDoubleWidthLineDoesNotReset() {
        let screen = makeScreen()
        fillWithHistory(screen)
        scrollOneLineThenBlankTheScreen(screen)
        feed(screen, "\u{1b}#6hi\r\u{1b}[2K")
        XCTAssertTrue(row0(screen).contains { ScreenCharIsDWL_SPACER($0) }, "the erase should leave spacers")
        XCTAssertTrue(clearAndGrowBringsBackA(screen))
    }

    func testShrinkThenGrowAfterClearRestoresTheScreen() {
        let screen = makeScreen()
        fillWithHistory(screen)
        feed(screen, "\u{1b}[H\u{1b}[2J")
        feed(screen, "a\r\nb\r\nc\r\nd")
        resize(screen, height: 2)
        resize(screen, height: 4)
        XCTAssertEqual(rows(screen), ["a", "b", "c", "d"])
        XCTAssertEqual(screen.cursorY(), 4)
    }

    func testClearingHistoryResets() {
        // With clearing not allowed, iTerm2 keeps its history, but tmux has cleared its own.
        let screen = makeScreen(clearScrollbackAllowed: false)
        fillWithHistory(screen)
        feed(screen, "\u{1b}[3J")
        feed(screen, "\r\n9\r\n10")
        resize(screen, height: 8)
        XCTAssertEqual(rows(screen), ["5", "6", "7", "8", "9", "10", "", ""])
        XCTAssertEqual(screen.cursorY(), 6)
    }

    func testGrowWithoutClearBringsBackAllTheHistoryThatFits() {
        // Without a clear, the count is unknown, so nothing is limited.
        let screen = makeScreen()
        fillWithHistory(screen)
        resize(screen, height: 8)
        XCTAssertEqual(rows(screen), ["1", "2", "3", "4", "5", "6", "7", "8"])
        XCTAssertEqual(screen.cursorY(), 8)
    }

    func testScrollOnClearOffDoesNotReset() {
        let screen = makeScreen(clearScrollbackAllowed: false)
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.setTmux([
                kStateDictCursorX: 0,
                kStateDictCursorY: 0,
                kStateDictScrollRegionUpper: 0,
                kStateDictScrollRegionLower: Self.height - 1,
                kStateDictScrollOnClear: "0"
            ])
        })
        fillWithHistory(screen)
        // Make the count known: 0 after clearing history, then 4 more lines scroll off.
        feed(screen, "\u{1b}[3J\r\n9\r\n10\r\n11\r\n12")
        feed(screen, "\u{1b}[H\u{1b}[2Jx")
        resize(screen, height: 8)
        // tmux erased the screen in place, so 4 lines still come back. tmux's are 5 through 8.
        // iTerm2 moved the erased screen into history, so its last 4 history lines are the
        // erased ones, but the cursor lands on the same row as in tmux.
        XCTAssertEqual(rows(screen), ["9", "10", "11", "12", "x", "", "", ""])
        XCTAssertEqual(screen.cursorY(), 5)
    }

    func testWideningAfterClearKeepsTheBottomOfTheScreenInPlace() {
        // tmux keeps its content at the bottom of the screen when rewrapping, so a line that joins
        // up makes room for a history line at the top, whatever the count is.
        let screen = makeScreen()
        fillWithHistory(screen)
        feed(screen, "\u{1b}[H\u{1b}[2J")
        feed(screen, "aaaaaaaaaaaa\r\n$")
        resize(screen, width: 20, height: 4)
        XCTAssertEqual(rows(screen), ["8", "aaaaaaaaaaaa", "$", ""])
        XCTAssertEqual(screen.cursorY(), 3)
    }

    func testScrollingInTheAlternateScreenIsNotCounted() {
        // iTerm2 saves lines that scroll off the alternate screen, but tmux has no history there.
        let screen = makeScreen()
        fillWithHistory(screen)
        feed(screen, "\u{1b}[H\u{1b}[2Jx")
        feed(screen, "\u{1b}[?1049h" + (1...20).map(String.init).joined(separator: "\r\n"))
        feed(screen, "\u{1b}[?1049l")
        resize(screen, height: 8)
        XCTAssertEqual(rows(screen), ["x", "", "", "", "", "", "", ""])
        XCTAssertEqual(screen.cursorY(), 1)
    }

    func testTmuxHistoryClearedResetsAStaleCount() {
        // The screen's top falls when scrollback is cleared, so the count must start over from
        // there rather than wait for the screen top to pass where it was.
        let screen = makeScreen()
        fillWithHistory(screen)
        feed(screen, "\u{1b}[H\u{1b}[2J")
        feed(screen, "a\r\nb\r\nc\r\nd\r\ne\r\nf\r\ng\r\nh")
        // What PTYSession's Clear Scrollback does to the screen of a tmux pane.
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.clearScrollbackBuffer()
            mutableState.tmuxHistoryCleared()
        })
        feed(screen, "\r\ni\r\nj")
        resize(screen, height: 8)
        XCTAssertEqual(rows(screen), ["e", "f", "g", "h", "i", "j", "", ""])
        XCTAssertEqual(screen.cursorY(), 6)
    }

    func testShrinkDeletesBlankRowsBelowTheCursorInsteadOfPullingHistory() {
        // With the count unknown (nothing was cleared), tmux deletes rows below the cursor when
        // shrinking and brings nothing back from history.
        let screen = makeScreen(height: 8)
        feed(screen, (1...20).map(String.init).joined(separator: "\r\n"))
        // Erase from the third row down, leaving 13 and 14 above the cursor.
        feed(screen, "\u{1b}[3;1H\u{1b}[Jz")
        resize(screen, height: 7)
        XCTAssertEqual(rows(screen), ["13", "14", "z", "", "", "", ""])
        XCTAssertEqual(screen.cursorY(), 3)
    }

    func testRISResetsLikeAClear() {
        let screen = makeScreen()
        fillWithHistory(screen)
        feed(screen, "\u{1b}[H\u{1b}[2J")
        feed(screen, "a\r\nb\r\nc\r\nd\r\ne\r\nf")
        feed(screen, "\u{1b}cx")
        resize(screen, height: 8)
        XCTAssertEqual(rows(screen), ["x", "", "", "", "", "", "", ""])
        XCTAssertEqual(screen.cursorY(), 1)
    }

    func testNonTmuxPaneIsUnaffected() {
        let screen = makeScreen(tmux: false)
        fillWithHistory(screen)
        feed(screen, "\u{1b}[H\u{1b}[2J")
        feed(screen, "a\r\nb\r\nc\r\nd\r\ne")
        resize(screen, height: 8)
        XCTAssertEqual(rows(screen).last, "e")
        XCTAssertEqual(screen.cursorY(), 8)
    }

    // MARK: - Tracker

    private typealias Row = TmuxScrolledLinesTracker.Row

    private func resize(_ tracker: TmuxScrolledLinesTracker,
                        screenTop: Int64,
                        from old: (Int32, Int32),
                        to new: (Int32, Int32),
                        cursorY: Int32,
                        rows: [Row]) -> Int64 {
        let historyRows = Int32(rows.count) - old.1
        return tracker.resize(screenTop: screenTop,
                              fromWidth: old.0,
                              height: old.1,
                              toWidth: new.0,
                              height: new.1,
                              cursorY: cursorY,
                              historyRows: historyRows,
                              historyRowsAtNewWidth: historyRows,
                              row: { i, used, wrapped in
            guard Int(i) < rows.count else {
                return false
            }
            used.pointee = Int32(rows[Int(i)].used)
            wrapped.pointee = ObjCBool(rows[Int(i)].wrapped)
            return true
        })
    }

    private func plainRows(_ n: Int) -> [Row] {
        return Array(repeating: Row(used: 2, wrapped: false), count: n)
    }

    func testTrackerUnknownCountLimitsNothing() {
        let tracker = TmuxScrolledLinesTracker()
        XCTAssertEqual(resize(tracker, screenTop: 10, from: (80, 4), to: (80, 8), cursorY: 3,
                              rows: plainRows(14)), -1)
    }

    // tmux with the history_scrolled format reports its count when attaching. Lines that scroll
    // afterwards are added to it.
    func testTrackerTakesTheCountTmuxReports() {
        let tracker = TmuxScrolledLinesTracker()
        tracker.setCount(fromFormatValue: "3", screenTop: 50, loadedSize: VT100GridSizeMake(80, 4),
                         tmuxSize: VT100GridSizeMake(80, 4), zoomed: false)
        XCTAssertEqual(tracker.count, 3)
        // 2 more lines scroll off, then the pane grows by 8.
        XCTAssertEqual(resize(tracker, screenTop: 52, from: (80, 4), to: (80, 12), cursorY: 3,
                              rows: plainRows(56)), 5)
        XCTAssertEqual(tracker.count, 0)
    }

    // tmux versions without the format give an empty string, which makes the count unknown even
    // if one was known before.
    func testTrackerMakesTheCountUnknownForAMissingOrMalformedValue() {
        let tracker = TmuxScrolledLinesTracker()
        for value in [nil, "", "x", "-1"] as [String?] {
            tracker.historyCleared(screenTop: 50, width: 80)
            XCTAssertEqual(tracker.count, 0)
            tracker.setCount(fromFormatValue: value, screenTop: 50, loadedSize: VT100GridSizeMake(80, 4),
                             tmuxSize: VT100GridSizeMake(80, 4), zoomed: false)
            XCTAssertNil(tracker.count, "\(value ?? "nil")")
        }
    }

    // Sets tmux's count of 7 for a zoomed 80x40 pane that iTerm2 loaded at `loaded`.
    private func trackerWithCountForZoomedPane(loaded: VT100GridSize = VT100GridSizeMake(80, 20),
                                               zoomed: Bool = true) -> TmuxScrolledLinesTracker {
        let tracker = TmuxScrolledLinesTracker()
        tracker.setCount(fromFormatValue: "7", screenTop: 50, loadedSize: loaded,
                         tmuxSize: VT100GridSizeMake(80, 40), zoomed: zoomed)
        return tracker
    }

    // A zoomed pane is loaded at its unzoomed size with tmux's count for the zoomed size. Growing
    // to that size brings back as many lines as fit, and then the count is tmux's.
    func testTrackerTakesACountForAZoomedPaneAfterResizingToItsSize() {
        let tracker = trackerWithCountForZoomedPane()
        XCTAssertNil(tracker.count)
        XCTAssertEqual(resize(tracker, screenTop: 50, from: (80, 20), to: (80, 40), cursorY: 19,
                              rows: plainRows(70)), -1)
        tracker.finishResize(screenTop: 30, width: 80)
        XCTAssertEqual(tracker.count, 7)
        // A later grow brings back only those lines.
        XCTAssertEqual(resize(tracker, screenTop: 30, from: (80, 40), to: (80, 50), cursorY: 39,
                              rows: plainRows(70)), 7)
    }

    // The count is for one size and one screen, so it is dropped when the pane is first resized
    // to another size, or lines scroll or the alternate screen shows before the resize.
    func testTrackerDropsACountForAZoomedPaneAfterAnythingElse() {
        var tracker = trackerWithCountForZoomedPane()
        _ = resize(tracker, screenTop: 50, from: (80, 20), to: (80, 30), cursorY: 19, rows: plainRows(70))
        tracker.finishResize(screenTop: 40, width: 80)
        _ = resize(tracker, screenTop: 40, from: (80, 30), to: (80, 40), cursorY: 29, rows: plainRows(70))
        tracker.finishResize(screenTop: 30, width: 80)
        XCTAssertNil(tracker.count, "another height first")

        tracker = trackerWithCountForZoomedPane()
        _ = resize(tracker, screenTop: 50, from: (80, 20), to: (100, 40), cursorY: 19, rows: plainRows(70))
        tracker.finishResize(screenTop: 30, width: 100)
        XCTAssertNil(tracker.count, "another width")

        tracker = trackerWithCountForZoomedPane()
        _ = resize(tracker, screenTop: 51, from: (80, 20), to: (80, 40), cursorY: 19, rows: plainRows(71))
        tracker.finishResize(screenTop: 31, width: 80)
        XCTAssertNil(tracker.count, "scrolled first")

        tracker = trackerWithCountForZoomedPane()
        tracker.alternateScreenWillShow(screenTop: 50, width: 80)
        tracker.primaryScreenDidShow(screenTop: 50, width: 80)
        _ = resize(tracker, screenTop: 50, from: (80, 20), to: (80, 40), cursorY: 19, rows: plainRows(70))
        tracker.finishResize(screenTop: 30, width: 80)
        XCTAssertNil(tracker.count, "alternate screen first")

        tracker = trackerWithCountForZoomedPane()
        tracker.forget()
        _ = resize(tracker, screenTop: 50, from: (80, 20), to: (80, 40), cursorY: 19, rows: plainRows(70))
        tracker.finishResize(screenTop: 30, width: 80)
        XCTAssertNil(tracker.count, "reloaded first")

        // tmux resets its count when the screen is cleared, so the count is 0, not tmux's 7.
        tracker = trackerWithCountForZoomedPane()
        tracker.screenCleared(hadContent: true, screenTopBefore: 50, screenTopAfter: 70, width: 80)
        _ = resize(tracker, screenTop: 70, from: (80, 20), to: (80, 40), cursorY: 0, rows: plainRows(90))
        tracker.finishResize(screenTop: 70, width: 80)
        XCTAssertEqual(tracker.count, 0, "cleared first")
    }

    // Only a zoomed pane that tmux has larger than iTerm2 keeps tmux's count for later. When
    // iTerm2's pane is larger, tmux can scroll lines that iTerm2 doesn't, so the screen top
    // wouldn't show the count went stale.
    func testTrackerKeepsACountForAnotherSizeOnlyForALargerZoomedPane() {
        for (loaded, zoomed, label) in [(VT100GridSizeMake(80, 60), true, "taller"),
                                        (VT100GridSizeMake(100, 20), true, "wider"),
                                        (VT100GridSizeMake(80, 20), false, "not zoomed")] {
            let tracker = trackerWithCountForZoomedPane(loaded: loaded, zoomed: zoomed)
            _ = resize(tracker, screenTop: 50, from: (loaded.width, loaded.height), to: (80, 40),
                       cursorY: 0, rows: plainRows(110))
            tracker.finishResize(screenTop: 50, width: 80)
            XCTAssertNil(tracker.count, label)
        }
    }

    func testTrackerCountsScrollingOnlyAtOneWidth() {
        let tracker = TmuxScrolledLinesTracker()
        tracker.historyCleared(screenTop: 10, width: 80)
        tracker.catchUp(screenTop: 13, width: 80)
        XCTAssertEqual(tracker.count, 3)
        // A width change outside a resize adds nothing.
        tracker.catchUp(screenTop: 20, width: 40)
        XCTAssertEqual(tracker.count, 3)
        tracker.forget()
        XCTAssertNil(tracker.count)
    }

    func testTrackerGrowPullsAtMostTheCount() {
        let tracker = TmuxScrolledLinesTracker()
        tracker.historyCleared(screenTop: 10, width: 80)
        // 2 lines scroll off.
        XCTAssertEqual(resize(tracker, screenTop: 12, from: (80, 4), to: (80, 8), cursorY: 3,
                              rows: plainRows(16)), 2)
        XCTAssertEqual(tracker.count, 0)
    }

    func testTrackerShrinkDeletesRowsBelowTheCursorFirst() {
        let tracker = TmuxScrolledLinesTracker()
        tracker.historyCleared(screenTop: 10, width: 80)
        // Shrinking by 5 with 2 rows below the cursor pushes 3 rows into history.
        XCTAssertEqual(resize(tracker, screenTop: 10, from: (80, 10), to: (80, 5), cursorY: 7,
                              rows: plainRows(20)), 0)
        XCTAssertEqual(tracker.count, 3)
    }

    func testTrackerScrollOnClear() {
        let tracker = TmuxScrolledLinesTracker()
        tracker.historyCleared(screenTop: 0, width: 80)
        tracker.catchUp(screenTop: 5, width: 80)
        tracker.setScrollOnClear(fromFormatValue: "0")
        tracker.screenCleared(hadContent: true, screenTopBefore: 6, screenTopAfter: 30, width: 80)
        XCTAssertEqual(tracker.count, 6)
        tracker.setScrollOnClear(fromFormatValue: "")
        tracker.screenCleared(hadContent: false, screenTopBefore: 31, screenTopAfter: 31, width: 80)
        XCTAssertEqual(tracker.count, 7)
        tracker.screenCleared(hadContent: true, screenTopBefore: 31, screenTopAfter: 35, width: 80)
        tracker.catchUp(screenTop: 36, width: 80)
        XCTAssertEqual(tracker.count, 1)
    }

    // From tmux 3.8: the oldest line of history is a 104 column command wrapped at 59 columns.
    // Narrowing to 48 columns splits its first row, which is row 0, so a count of 0 becomes 1.
    func testReflowSplittingTheFirstRowAddsToTheCount() {
        let rows = [Row(used: 59, wrapped: true), Row(used: 45, wrapped: false)] + plainRows(30)
        XCTAssertEqual(TmuxScrolledLinesTracker.countAfterReflow(0, width: 48, row: {
            $0 < rows.count ? rows[$0] : nil
        }), 1)
    }

    func testReflowJoiningRowsLowersTheCount() {
        // Rows 0 and 1 join at 80 columns. A count of 3 drops by the 1 row consumed.
        let rows = [Row(used: 40, wrapped: true), Row(used: 10, wrapped: false)] + plainRows(30)
        XCTAssertEqual(TmuxScrolledLinesTracker.countAfterReflow(3, width: 80, row: {
            $0 < rows.count ? rows[$0] : nil
        }), 2)
    }

    func testLargeCountSkipsTheWalkButIsLimitedToHistory() {
        let tracker = TmuxScrolledLinesTracker()
        tracker.historyCleared(screenTop: 0, width: 80)
        tracker.catchUp(screenTop: 5000, width: 80)
        var rowsRead = 0
        _ = tracker.resize(screenTop: 5000, fromWidth: 80, height: 4, toWidth: 40, height: 4,
                           cursorY: 3, historyRows: 5000, historyRowsAtNewWidth: 3000,
                           row: { _, used, wrapped in
            rowsRead += 1
            used.pointee = 2
            wrapped.pointee = false
            return true
        })
        XCTAssertEqual(rowsRead, 0)
        XCTAssertEqual(tracker.count, 3000)
    }

    func testSplitsThatKeepRaisingTheCountStopAtTheLimit() {
        // Every row is wider than the new width, so each split raises the count past the next row.
        var rowsRead = 0
        let limit = TmuxScrolledLinesTracker.reflowWalkLimit
        let count = TmuxScrolledLinesTracker.countAfterReflow(5, width: 80, row: { i in
            rowsRead += 1
            return i < 200_000 ? Row(used: 150, wrapped: false) : nil
        })
        XCTAssertGreaterThan(count, limit)
        XCTAssertLessThanOrEqual(rowsRead, limit + 2)
    }

    func testReflowOfRowsPastTheCountChangesNothing() {
        let rows = plainRows(5) + [Row(used: 100, wrapped: false)] + plainRows(30)
        XCTAssertEqual(TmuxScrolledLinesTracker.countAfterReflow(2, width: 48, row: {
            $0 < rows.count ? rows[$0] : nil
        }), 2)
    }
}
