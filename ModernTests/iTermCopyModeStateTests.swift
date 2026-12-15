//
//  iTermCopyModeStateTests.swift
//  ModernTests
//
//  Copy mode's cursor and selection state, driven over a real PTYTextView that
//  shows a real VT100Screen inside a scroll view, as in a session.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermCopyModeStateTests: XCTestCase {
    // The screen is 10 columns by 4 rows and holds eight lines, so lines 0 to 3
    // are scrollback and lines 4 to 7 are on the screen. Line 5 starts with two
    // spaces of indentation.
    private static let lines = ["l0 aa", "l1 bb.cc", "l2 cc", "l3 dd", "l4 ee", "  l5 ff", "l6 gg", "l7 hh"]
    private static let width: Int32 = 10
    private static let height: Int32 = 4

    private var session: FakeSession!
    private var screen: VT100Screen!
    private var textView: PTYTextView!
    private var scrollView: NSScrollView!

    override func setUp() {
        super.setUp()
        makeFixture(linesDroppedFromScrollback: 0)
    }

    // Builds the screen, text view and scroll view, with line 4 as the first
    // visible line. When `dropped` is positive, that many extra lines are
    // written before the usual eight and the scrollback holds only four lines,
    // so the extra lines fall off the top of scrollback. The eight usual lines
    // then keep their usual line numbers while totalScrollbackOverflow is
    // `dropped`.
    private func makeFixture(linesDroppedFromScrollback dropped: Int) {
        session = FakeSession()
        if dropped > 0 {
            session.configuration.maxScrollbackLines = numericCast(Self.lines.count) - Self.height
            session.configuration.isDirty = true
        }
        screen = VT100Screen()
        session.screen = screen
        screen.delegate = session
        let droppedLines = (0..<dropped).map { "gone \($0)" }
        screen.performBlock(joinedThreads: { _, m, _ in
            m.terminalEnabled = true
            m.terminal?.termType = "xterm"
            self.screen.destructivelySetScreenWidth(Self.width, height: Self.height, mutableState: m)
            for (i, line) in (droppedLines + Self.lines).enumerated() {
                if i > 0 {
                    m.appendCarriageReturnLineFeed()
                }
                m.appendString(atCursor: line)
            }
            // The screen counts the lines dropped since the text view last
            // refreshed, and the text view's visible range subtracts that count
            // until a refresh clears it. The app clears it after every refresh,
            // so the fixture clears it too.
            m.resetScrollbackOverflow()
        })
        textView = PTYTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        textView.dataSource = screen
        let font = NSFont(name: "Menlo", size: 12) ?? NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        textView.setFontTable(FontTable(ascii: PTYFontInfo(font: font), nonAscii: nil, browserZoom: 1.0),
                              horizontalSpacing: 1,
                              verticalSpacing: 1)
        let lineHeight = CGFloat(textView.lineHeight)
        let margins = CGFloat(iTermPreferences.topBottomMargins()) * 2
        let viewWidth = CGFloat(textView.charWidth) * CGFloat(Self.width) + CGFloat(iTermPreferences.sideMargins()) * 2
        let documentHeight = lineHeight * CGFloat(screen.numberOfLines()) + margins
        let visibleHeight = lineHeight * CGFloat(Self.height) + margins
        textView.frame = NSRect(x: 0, y: 0, width: viewWidth, height: documentHeight)
        scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: viewWidth, height: visibleHeight))
        scrollView.documentView = textView
        scrollView.verticalLineScroll = lineHeight
        // The text view follows the scroll position only after the user scrolled,
        // which its scroller records.
        let scroller = PTYScroller()
        scroller.userScroll = true
        scrollView.verticalScroller = scroller
        scrollToTop(line: 4)
    }

    override func tearDown() {
        scrollView = nil
        textView = nil
        screen = nil
        session = nil
        super.tearDown()
    }

    // Scrolls so that `line` is the first visible line.
    private func scrollToTop(line: Int32) {
        let lineHeight = CGFloat(textView.lineHeight)
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: lineHeight * CGFloat(line)))
    }

    private func makeState(x: Int32, y: Int32) -> iTermCopyModeState {
        let state = iTermCopyModeState()
        state.textView = textView
        state.numberOfLines = screen.numberOfLines()
        state.coord = VT100GridCoordMake(x, y)
        return state
    }

    private func visibleTop() -> Int32 {
        return textView.rangeOfVisibleLines.location
    }

    // Runs `operation` on a state whose cursor is at (x, y) with `top` as the
    // first visible line, and checks what it returned and where the cursor went.
    private func check(_ operation: (iTermCopyModeState) -> Bool,
                       from start: (Int32, Int32),
                       top: Int32 = 4,
                       returns expected: Bool,
                       to end: (Int32, Int32),
                       visibleTop expectedTop: Int32? = nil,
                       file: StaticString = #filePath,
                       line: UInt = #line) {
        scrollToTop(line: top)
        let state = makeState(x: start.0, y: start.1)
        XCTAssertEqual(operation(state), expected, "result", file: file, line: line)
        XCTAssertEqual(state.coord.x, end.0, "x", file: file, line: line)
        XCTAssertEqual(state.coord.y, end.1, "y", file: file, line: line)
        if let expectedTop {
            XCTAssertEqual(visibleTop(), expectedTop, "first visible line", file: file, line: line)
        }
    }

    private var selection: iTermSelection? {
        return textView.selection
    }

    private func onlySubSelection(file: StaticString = #filePath, line: UInt = #line) -> iTermSubSelection? {
        let subs = selection?.allSubSelections ?? []
        XCTAssertEqual(subs.count, 1, "number of sub-selections", file: file, line: line)
        return subs.first
    }

    // MARK: - State

    func testInitialState() {
        let state = iTermCopyModeState()
        XCTAssertEqual(state.mode, .kiTermSelectionModeCharacter)
        XCTAssertFalse(state.selecting)
        XCTAssertEqual(state.coord.x, 0)
        XCTAssertEqual(state.coord.y, 0)
        XCTAssertEqual(state.start.x, 0)
        XCTAssertEqual(state.start.y, 0)
        XCTAssertEqual(state.numberOfLines, 0)
        XCTAssertNil(state.textView)
    }

    func testPropertiesKeepWhatIsSet() {
        let state = makeState(x: 3, y: 1)
        state.start = VT100GridCoordMake(5, 6)
        state.numberOfLines = 42
        XCTAssertEqual(state.start.x, 5)
        XCTAssertEqual(state.start.y, 6)
        XCTAssertEqual(state.numberOfLines, 42)
        XCTAssertTrue(state.textView === textView)
    }

    func testTurningSelectingOnCopiesTheCursorToTheStart() {
        let state = makeState(x: 3, y: 1)
        state.selecting = true
        XCTAssertTrue(state.selecting)
        XCTAssertEqual(state.start.x, 3)
        XCTAssertEqual(state.start.y, 1)
    }

    func testTurningSelectingOnWhenItIsAlreadyOnKeepsTheStart() {
        let state = makeState(x: 3, y: 1)
        state.selecting = true
        state.coord = VT100GridCoordMake(4, 2)
        state.selecting = true
        XCTAssertEqual(state.start.x, 3)
        XCTAssertEqual(state.start.y, 1)
    }

    func testTurningSelectingOffKeepsTheStart() {
        let state = makeState(x: 3, y: 1)
        state.selecting = true
        state.coord = VT100GridCoordMake(4, 2)
        state.selecting = false
        XCTAssertFalse(state.selecting)
        XCTAssertEqual(state.start.x, 3)
        XCTAssertEqual(state.start.y, 1)
    }

    func testSwapExchangesTheCursorAndTheStart() {
        let state = makeState(x: 3, y: 1)
        state.start = VT100GridCoordMake(5, 6)
        state.swap()
        XCTAssertEqual(state.coord.x, 5)
        XCTAssertEqual(state.coord.y, 6)
        XCTAssertEqual(state.start.x, 3)
        XCTAssertEqual(state.start.y, 1)
    }

    // MARK: - Mode

    func testLineModeWhileSelectingSelectsTheLinesFromStartToCursor() {
        let state = makeState(x: 3, y: 1)
        state.selecting = true
        state.coord = VT100GridCoordMake(2, 3)
        state.mode = .kiTermSelectionModeLine
        XCTAssertEqual(state.mode, .kiTermSelectionModeLine)
        let sub = onlySubSelection()
        XCTAssertEqual(sub?.selectionMode, .kiTermSelectionModeLine)
        XCTAssertEqual(sub?.absRange.coordRange.start.x, 0)
        XCTAssertEqual(sub?.absRange.coordRange.start.y, 1)
        XCTAssertEqual(sub?.absRange.coordRange.end.y, 3)
    }

    func testLineModeWhenNotSelectingSelectsNothing() {
        let state = makeState(x: 3, y: 1)
        state.mode = .kiTermSelectionModeLine
        XCTAssertEqual(state.mode, .kiTermSelectionModeLine)
        XCTAssertEqual(selection?.hasSelection, false)
    }

    func testBoxModeWhileSelectingSelectsNothing() {
        let state = makeState(x: 3, y: 1)
        state.selecting = true
        state.coord = VT100GridCoordMake(2, 3)
        state.mode = .kiTermSelectionModeBox
        XCTAssertEqual(state.mode, .kiTermSelectionModeBox)
        XCTAssertEqual(selection?.hasSelection, false)
    }

    // MARK: - Selection while moving

    func testMovingWhileSelectingCharactersSelectsFromStartToCursor() {
        let state = makeState(x: 3, y: 1)
        state.selecting = true
        XCTAssertTrue(state.moveRight())
        XCTAssertTrue(state.moveRight())
        let sub = onlySubSelection()
        XCTAssertEqual(sub?.selectionMode, .kiTermSelectionModeCharacter)
        XCTAssertEqual(sub?.absRange.coordRange.start.x, 3)
        XCTAssertEqual(sub?.absRange.coordRange.start.y, 1)
        XCTAssertEqual(sub?.absRange.coordRange.end.x, 5)
        XCTAssertEqual(sub?.absRange.coordRange.end.y, 1)
    }

    func testMovingWhileSelectingLinesSelectsWholeLines() {
        let state = makeState(x: 3, y: 1)
        state.selecting = true
        state.mode = .kiTermSelectionModeLine
        XCTAssertTrue(state.moveDown())
        let sub = onlySubSelection()
        XCTAssertEqual(sub?.selectionMode, .kiTermSelectionModeLine)
        XCTAssertEqual(sub?.absRange.coordRange.start.x, 0)
        XCTAssertEqual(sub?.absRange.coordRange.start.y, 1)
        XCTAssertEqual(sub?.absRange.coordRange.end.y, 2)
    }

    func testMovingWithoutSelectingSelectsNothing() {
        let state = makeState(x: 3, y: 1)
        XCTAssertTrue(state.moveRight())
        XCTAssertEqual(selection?.hasSelection, false)
    }

    // MARK: - Moving by character and line

    func testMoveLeft() {
        check({ $0.moveLeft() }, from: (3, 1), returns: true, to: (2, 1), visibleTop: 0)
        check({ $0.moveLeft() }, from: (0, 0), returns: false, to: (0, 0))
    }

    func testMoveRight() {
        check({ $0.moveRight() }, from: (3, 1), returns: true, to: (4, 1))
        check({ $0.moveRight() }, from: (1, 6), returns: true, to: (2, 6), visibleTop: 4)
    }

    func testMoveUp() {
        check({ $0.moveUp() }, from: (3, 1), returns: true, to: (3, 0))
        check({ $0.moveUp() }, from: (0, 0), returns: false, to: (0, 0))
    }

    func testMoveDown() {
        check({ $0.moveDown() }, from: (3, 1), returns: true, to: (3, 2))
        check({ $0.moveDown() }, from: (4, 7), returns: false, to: (4, 7))
    }

    func testMoveToStartOfNextLine() {
        check({ $0.moveToStartOfNextLine() }, from: (3, 1), returns: true, to: (0, 2))
        check({ $0.moveToStartOfNextLine() }, from: (4, 7), returns: false, to: (4, 7))
    }

    func testMoveToStartOfLine() {
        check({ $0.moveToStartOfLine() }, from: (3, 1), returns: true, to: (0, 1))
        check({ $0.moveToStartOfLine() }, from: (0, 0), returns: false, to: (0, 0))
    }

    func testMoveToEndOfLine() {
        check({ $0.moveToEndOfLine() }, from: (3, 1), returns: true, to: (8, 1))
        check({ $0.moveToEndOfLine() }, from: (0, 0), returns: true, to: (5, 0))
    }

    func testMoveToStartOfIndentation() {
        check({ $0.moveToStartOfIndentation() }, from: (5, 5), returns: true, to: (2, 5))
        check({ $0.moveToStartOfIndentation() }, from: (0, 0), returns: false, to: (0, 0))
    }

    func testMoveToStart() {
        check({ $0.moveToStart() }, from: (5, 5), returns: true, to: (0, 0), visibleTop: 0)
        check({ $0.moveToStart() }, from: (0, 0), returns: false, to: (0, 0))
    }

    func testMoveToEnd() {
        check({ $0.moveToEnd() }, from: (0, 0), returns: true, to: (9, 7), visibleTop: 4)
    }

    // MARK: - Moving by word

    func testMoveForwardWord() {
        check({ $0.moveForwardWord() }, from: (0, 0), returns: true, to: (2, 0))
        check({ $0.moveForwardWord() }, from: (3, 1), returns: true, to: (8, 1))
    }

    func testMoveBackwardWord() {
        check({ $0.moveBackwardWord() }, from: (3, 1), returns: true, to: (2, 1))
        check({ $0.moveBackwardWord() }, from: (0, 0), returns: false, to: (0, 0))
    }

    func testMoveForwardBigWord() {
        check({ $0.moveForwardBigWord() }, from: (0, 0), returns: true, to: (3, 0))
    }

    func testMoveBackwardBigWord() {
        check({ $0.moveBackwardBigWord() }, from: (3, 1), returns: true, to: (0, 1))
        check({ $0.moveBackwardBigWord() }, from: (0, 0), returns: false, to: (0, 0))
    }

    // MARK: - Marks

    // The screen has no marks, so each goes to the start of the cursor's line.
    func testPreviousMarkWithNoMarks() {
        check({ $0.previousMark() }, from: (3, 1), returns: true, to: (0, 1))
        check({ $0.previousMark() }, from: (0, 0), returns: false, to: (0, 0))
    }

    func testNextMarkWithNoMarks() {
        check({ $0.nextMark() }, from: (5, 5), returns: true, to: (0, 5))
        check({ $0.nextMark() }, from: (0, 0), returns: false, to: (0, 0))
    }

    // MARK: - Pages

    func testPageUp() {
        check({ $0.pageUp() }, from: (5, 5), returns: true, to: (5, 1))
        check({ $0.pageUp() }, from: (0, 0), returns: false, to: (0, 0))
    }

    func testPageDown() {
        check({ $0.pageDown() }, from: (0, 0), returns: true, to: (0, 4))
        check({ $0.pageDown() }, from: (4, 7), returns: false, to: (4, 7))
    }

    func testPageUpHalfScreen() {
        check({ $0.pageUpHalfScreen() }, from: (4, 7), returns: true, to: (4, 5), visibleTop: 3)
        check({ $0.pageUpHalfScreen() }, from: (0, 0), returns: false, to: (0, 0))
    }

    // Moving down half a screen moves two lines on this four-line screen.
    func testPageDownHalfScreen() {
        check({ $0.pageDownHalfScreen() }, from: (0, 0), returns: true, to: (0, 2))
        check({ $0.pageDownHalfScreen() }, from: (4, 7), returns: false, to: (4, 7))
    }

    // With lines 2 to 5 visible and the cursor on line 2, moving down half a
    // screen takes the cursor to line 4 and scrolls the view down one line, so
    // that line 3 becomes the first visible line. Scrolling the view up as the
    // cursor moves would leave an earlier line first.
    func testPageDownHalfScreenScrollsTheViewDown() {
        check({ $0.pageDownHalfScreen() }, from: (0, 2), top: 2, returns: true, to: (0, 4), visibleTop: 3)
    }

    // Two lines have fallen off the top of scrollback, so absolute line numbers
    // differ from the line numbers the cursor uses. Moving down half a screen
    // still moves the cursor two lines and scrolls the view down one line.
    func testPageDownHalfScreenAfterLinesLeftScrollback() {
        makeFixture(linesDroppedFromScrollback: 2)
        XCTAssertEqual(screen.totalScrollbackOverflow(), 2)
        XCTAssertEqual(screen.numberOfLines(), numericCast(Self.lines.count))
        check({ $0.pageDownHalfScreen() }, from: (0, 2), top: 2, returns: true, to: (0, 4), visibleTop: 3)
    }

    // MARK: - Scrolling

    func testScrollUpMovesTheCursorWhenItIsOnTheLastVisibleLine() {
        check({ $0.scrollUp() }, from: (4, 7), returns: true, to: (4, 6), visibleTop: 3)
    }

    func testScrollUpOnlyScrollsWhenTheCursorIsNotOnTheLastVisibleLine() {
        check({ $0.scrollUp() }, from: (3, 1), returns: false, to: (3, 1), visibleTop: 3)
    }

    func testScrollUpAtTheTopDoesNothing() {
        check({ $0.scrollUp() }, from: (3, 1), top: 0, returns: false, to: (3, 1), visibleTop: 0)
    }

    func testScrollDownMovesTheCursorWhenItIsOnTheFirstVisibleLine() {
        check({ $0.scrollDown() }, from: (1, 2), top: 2, returns: true, to: (1, 3), visibleTop: 3)
    }

    func testScrollDownOnlyScrollsWhenTheCursorIsNotOnTheFirstVisibleLine() {
        check({ $0.scrollDown() }, from: (3, 1), top: 2, returns: false, to: (3, 1), visibleTop: 3)
    }

    func testScrollDownAtTheBottomDoesNothing() {
        check({ $0.scrollDown() }, from: (4, 7), returns: false, to: (4, 7), visibleTop: 4)
    }

    // MARK: - The visible area

    func testMoveToTopOfVisibleArea() {
        check({ $0.moveToTopOfVisibleArea() }, from: (4, 7), returns: true, to: (4, 4))
        check({ $0.moveToTopOfVisibleArea() }, from: (2, 4), returns: false, to: (2, 4))
    }

    func testMoveToMiddleOfVisibleArea() {
        check({ $0.moveToMiddleOfVisibleArea() }, from: (0, 0), top: 2, returns: true, to: (0, 4))
        check({ $0.moveToMiddleOfVisibleArea() }, from: (4, 7), returns: true, to: (4, 6))
        check({ $0.moveToMiddleOfVisibleArea() }, from: (1, 6), returns: false, to: (1, 6))
    }

    func testMoveToBottomOfVisibleArea() {
        check({ $0.moveToBottomOfVisibleArea() }, from: (0, 0), top: 2, returns: true, to: (0, 5))
        check({ $0.moveToBottomOfVisibleArea() }, from: (4, 7), returns: false, to: (4, 7))
    }

    // MARK: - No text view

    func testWithoutATextViewMovingGoesToTheOrigin() {
        let state = iTermCopyModeState()
        state.coord = VT100GridCoordMake(3, 1)
        XCTAssertTrue(state.moveRight())
        XCTAssertEqual(state.coord.x, 0)
        XCTAssertEqual(state.coord.y, 0)
        XCTAssertFalse(state.moveLeft())
    }

    func testWithoutATextViewPagingAndScrollingDoNothing() {
        let state = iTermCopyModeState()
        state.coord = VT100GridCoordMake(3, 1)
        XCTAssertFalse(state.pageUp())
        XCTAssertFalse(state.pageDown())
        XCTAssertFalse(state.scrollUp())
        XCTAssertFalse(state.scrollDown())
        XCTAssertFalse(state.moveToBottomOfVisibleArea())
        XCTAssertEqual(state.coord.x, 3)
        XCTAssertEqual(state.coord.y, 1)
    }
}
