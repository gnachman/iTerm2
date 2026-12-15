//
//  iTermGlobalSearchResultTests.swift
//  ModernTests
//
//  Tests of the results that the Find Globally window lists: a match in a terminal's text, a
//  match inside a fold, the group that holds the matches of one fold, and a match in a web page.
//
//  Sessions and screens are real. The text view records what it is asked to select, scroll to,
//  highlight and unfold, and reports a fixed cell size. It is in a window that is never ordered
//  in, so nothing appears on the screen.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

// MARK: - Stand-ins

private enum TextViewEvent: Equatable {
    case select(startX: Int32, startY: Int32, endX: Int32, endY: Int32)
    case scroll(location: Int32, length: Int32)
    case highlight(line: Int32, hasErrorCode: Bool)
}

private final class RecordingTextView: PTYTextView {
    static let cellSize = NSSize(width: 10, height: 20)
    var events = [TextViewEvent]()
    var unfolds = [(mark: FoldMarkReading, completion: ((Bool) -> ())?)]()

    var highlightedLines: [Int32] {
        return events.compactMap {
            if case let .highlight(line: line, hasErrorCode: _) = $0 {
                return line
            }
            return nil
        }
    }

    override func select(_ range: VT100GridCoordRange) {
        events.append(.select(startX: range.start.x, startY: range.start.y, endX: range.end.x, endY: range.end.y))
    }

    override func scrollLineNumberRange(intoView range: VT100GridRange) {
        events.append(.scroll(location: range.location, length: range.length))
    }

    override func highlightMark(onLine line: Int32, hasErrorCode: Bool) {
        events.append(.highlight(line: line, hasErrorCode: hasErrorCode))
    }

    override func frame(for coord: VT100GridCoord) -> NSRect {
        return NSRect(x: CGFloat(max(0, coord.x)) * Self.cellSize.width,
                      y: CGFloat(coord.y) * Self.cellSize.height,
                      width: Self.cellSize.width,
                      height: Self.cellSize.height)
    }

    override func unfold(mark: FoldMarkReading, completion: ((Bool) -> ())?) {
        unfolds.append((mark, completion))
    }
}

private final class RecordingExternalResultsController: NSObject, ExternalSearchResultsController {
    struct Selection {
        var result: ExternalSearchResult
        var multiple: Bool
        var scroll: Bool
    }
    var selections = [Selection]()

    func snippet(from result: ExternalSearchResult,
                 matchAttributes: [NSAttributedString.Key: Any],
                 regularAttributes: [NSAttributedString.Key: Any]) -> NSAttributedString? {
        return nil
    }

    func select(externalSearchResult result: ExternalSearchResult,
                multiple: Bool,
                scroll: Bool) -> VT100GridCoordRange {
        selections.append(Selection(result: result, multiple: multiple, scroll: scroll))
        return VT100GridCoordRange()
    }

    func externalSearchResults(for query: String, mode: iTermFindMode) -> [ExternalSearchResult] {
        return []
    }
}

private final class RecordingSession: PTYSession {
    struct Switch: Equatable {
        var toAlternate: Bool
        var announce: Bool
    }
    var switches = [Switch]()
    var externalResultsController: RecordingExternalResultsController?

    override func setShowAlternateScreen(_ showAlternateScreen: Bool, announce: Bool) {
        switches.append(Switch(toAlternate: showAlternateScreen, announce: announce))
        super.setShowAlternateScreen(showAlternateScreen, announce: announce)
    }

    override var externalSearchResultsController: ExternalSearchResultsController? {
        return externalResultsController
    }
}

private final class RecordingBrowserViewController: iTermBrowserViewController {
    var reveals = [(result: iTermBrowserFindResult, completion: (NSRect) -> ())]()

    override func reveal(findResult: iTermBrowserFindResult,
                         completion: @escaping @MainActor (NSRect) -> ()) {
        reveals.append((findResult, { rect in MainActor.assumeIsolated { completion(rect) } }))
    }
}

private final class BrowserSessionView: SessionView {
    var browser: iTermBrowserViewController?

    override var browserViewController: iTermBrowserViewController? {
        return browser
    }
}

// Collects the rectangles that a completion block is given, so that a test can tell a block that
// was never called from one that was called with an empty rectangle.
private final class Hulls {
    var rects = [NSRect]()

    func add(_ rect: NSRect) {
        rects.append(rect)
    }
}

// MARK: - Tests

final class iTermGlobalSearchResultTests: XCTestCase {
    private static let width: Int32 = 80
    private static let height: Int32 = 24
    private static let windowFrame = NSRect(x: 100, y: 200, width: 800, height: 1000)

    private var session: RecordingSession!
    private var textView: RecordingTextView!
    private var window: NSWindow!
    private var state: NSMutableDictionary!
    private var hulls: Hulls!

    override func setUpWithError() throws {
        try super.setUpWithError()
        session = try makeSession()
        textView = try XCTUnwrap(RecordingTextView(frame: NSRect(origin: .zero, size: Self.windowFrame.size)))
        window = NSWindow(contentRect: Self.windowFrame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(textView)
        session.textview = textView
        state = NSMutableDictionary()
        hulls = Hulls()
    }

    override func tearDown() {
        session.textview = nil
        textView.removeFromSuperview()
        session = nil
        textView = nil
        window = nil
        state = nil
        hulls = nil
        super.tearDown()
    }

    // MARK: Helpers

    /// A session with `lines` lines of text and then a blank one. Only the last 1,000 or so are kept.
    private func makeSession(lines: Int = 50) throws -> RecordingSession {
        let session = try XCTUnwrap(RecordingSession(synthetic: false))
        let screen = session.screen
        screen.delegate = session
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.terminalEnabled = true
            mutableState.terminal?.termType = "xterm"
            screen.destructivelySetScreenWidth(Self.width, height: Self.height, mutableState: mutableState)
            mutableState.maxScrollbackLines = 1000
            for i in 0..<lines {
                mutableState.appendString(atCursor: "line \(i)")
                mutableState.appendCarriageReturnLineFeed()
            }
        })
        return session
    }

    private func coordinate(_ x: Int32, _ absY: Int64, in session: PTYSession? = nil) throws -> ResilientCoordinate {
        let screen = (session ?? self.session).screen
        let dataSource = try XCTUnwrap(screen.resilientCoordinateDataSource as? ResilientCoordinateDataSource)
        return ResilientCoordinate(dataSource: dataSource, absCoord: VT100GridAbsCoord(x: x, y: absY))
    }

    /// Folds lines 5 through 7 and returns a coordinate inside the fold.
    private func coordinateInFold() throws -> ResilientCoordinate {
        session.screen.foldAbsLineRange(NSRange(location: 5, length: 2))
        session.screen.waitForQueuedTokensForTesting()
        let marks = try XCTUnwrap(session.screen.foldMarks(in: VT100GridRange(location: 0, length: 10)))
        let mark = try XCTUnwrap(marks.first as? FoldMark)
        let dataSource = try XCTUnwrap(session.screen.resilientCoordinateDataSource as? ResilientCoordinateDataSource)
        let result = ResilientCoordinate(dataSource: dataSource,
                                         enclosingFold: mark,
                                         coord: VT100GridCoord(x: 3, y: 1))
        XCTAssertEqual(result.status, .inFold)
        return result
    }

    private func internalResult() throws -> SearchResult {
        return try XCTUnwrap(SearchResult(fromX: 0, y: 0, toX: 1, y: 0))
    }

    private func externalResult() throws -> (SearchResult, ExternalSearchResult) {
        let external = ExternalSearchResult(FoldSearchResultOwner(absLine: 3))
        return (try XCTUnwrap(SearchResult(fromExternal: external, index: 0)), external)
    }

    /// A result on the main screen, which is the one showing, so that revealing it does not switch
    /// screens.
    private func makeResult(start: ResilientCoordinate?, end: ResilientCoordinate?) throws -> iTermGlobalSearchResult {
        let result = iTermGlobalSearchResult()
        result.session = session
        result.result = try internalResult()
        result.onMainScreen = true
        result.resilientStart = start
        result.resilientEnd = end
        return result
    }

    private func makeFoldResult(start: ResilientCoordinate?, end: ResilientCoordinate?) -> iTermGlobalFoldSearchResult {
        let result = iTermGlobalFoldSearchResult()
        result.session = session
        result.resilientStart = start
        result.resilientEnd = end
        return result
    }

    private func reveal(_ result: iTermGlobalSearchResultProtocol) {
        result.reveal(withState: state) { [hulls] in hulls?.add($0) }
    }

    /// The screen rectangle that covers the cells from one corner to the other. The text view is
    /// flipped and fills the window.
    private func screenRect(fromX: Int32, y fromY: Int32, throughX toX: Int32, y toY: Int32) -> NSRect {
        let cell = RecordingTextView.cellSize
        let left = CGFloat(min(fromX, toX)) * cell.width
        let right = CGFloat(max(fromX, toX) + 1) * cell.width
        let top = CGFloat(min(fromY, toY)) * cell.height
        let bottom = CGFloat(max(fromY, toY) + 1) * cell.height
        return NSRect(x: Self.windowFrame.minX + left,
                      y: Self.windowFrame.maxY - bottom,
                      width: right - left,
                      height: bottom - top)
    }

    private func propertyAttributes(_ name: String, of cls: AnyClass) throws -> Set<String> {
        // SWIFT-MIGRATION-SHIM: class_getProperty takes the property name as a C string.
        let property = try XCTUnwrap(class_getProperty(cls, name))
        let attributes = try XCTUnwrap(property_getAttributes(property))
        return Set(String(cString: attributes).components(separatedBy: ","))
    }

    // MARK: All kinds of results

    func testClassesAdoptTheProtocolByItsObjectiveCName() throws {
        let proto = try XCTUnwrap(NSProtocolFromString("iTermGlobalSearchResultProtocol"))
        for name in ["iTermGlobalSearchResult", "iTermGlobalFoldSearchResult",
                     "iTermGlobalSearchFoldGroup", "iTermGlobalBrowserSearchResult"] {
            let cls: AnyClass = try XCTUnwrap(NSClassFromString(name))
            XCTAssertTrue(class_conformsToProtocol(cls, proto), name)
            XCTAssertTrue(class_getSuperclass(cls) === NSObject.self, name)
        }
        for selector in ["session", "setSession:", "snippet", "setSnippet:", "revealWithState:completion:"] {
            let description = protocol_getMethodDescription(proto, NSSelectorFromString(selector), true, true)
            XCTAssertNotNil(description.name, selector)
        }
    }

    func testSessionIsWeakAndSnippetIsCopiedInEveryClass() throws {
        for cls: AnyClass in [iTermGlobalSearchResult.self, iTermGlobalFoldSearchResult.self,
                              iTermGlobalSearchFoldGroup.self, iTermGlobalBrowserSearchResult.self] {
            XCTAssertTrue(try propertyAttributes("session", of: cls).contains("W"), "\(cls)")
            XCTAssertTrue(try propertyAttributes("snippet", of: cls).contains("C"), "\(cls)")
        }
    }

    func testSettingASnippetCopiesIt() {
        let results: [iTermGlobalSearchResultProtocol] = [
            iTermGlobalSearchResult(),
            iTermGlobalFoldSearchResult(),
            iTermGlobalSearchFoldGroup(session: session, snippet: NSAttributedString(string: "")),
            iTermGlobalBrowserSearchResult()]
        for result in results {
            let mutable = NSMutableAttributedString(string: "before")
            result.snippet = mutable
            mutable.mutableString.setString("after")
            let snippet: NSAttributedString? = result.snippet
            XCTAssertEqual(snippet?.string, "before", "\(type(of: result))")
        }
    }

    // MARK: iTermGlobalSearchResult

    func testIsExternalFollowsTheSearchResult() throws {
        let result = iTermGlobalSearchResult()
        XCTAssertFalse(result.isExternal)
        result.result = try internalResult()
        XCTAssertFalse(result.isExternal)
        result.result = try externalResult().0
        XCTAssertTrue(result.isExternal)
    }

    func testHighlightLinesHighlightsFromTheFirstThroughTheLast() throws {
        let result = try makeResult(start: coordinate(2, 4), end: coordinate(7, 6))
        result.highlightLines()
        XCTAssertEqual(textView.events, [.highlight(line: 4, hasErrorCode: false),
                                         .highlight(line: 5, hasErrorCode: false),
                                         .highlight(line: 6, hasErrorCode: false)])
    }

    func testHighlightLinesNeedsAValidStart() throws {
        try makeResult(start: nil, end: coordinate(7, 6)).highlightLines()
        try makeResult(start: coordinate(0, 100_000), end: coordinate(7, 6)).highlightLines()
        XCTAssertEqual(textView.events, [])
    }

    func testHighlightLinesIgnoresAnExternalResult() throws {
        let result = try makeResult(start: coordinate(2, 4), end: coordinate(7, 4))
        result.result = try externalResult().0
        result.highlightLines()
        XCTAssertEqual(textView.events, [])
    }

    // A missing end counts as the first cell of the first line, which is before the start.
    func testHighlightLinesWithTheEndBeforeTheStartHighlightsNothing() throws {
        try makeResult(start: coordinate(2, 4), end: nil).highlightLines()
        XCTAssertEqual(textView.events, [])
    }

    func testRevealSelectsScrollsHighlightsAndReportsWhereTheMatchIs() throws {
        reveal(try makeResult(start: coordinate(2, 10), end: coordinate(7, 11)))
        XCTAssertEqual(textView.events, [.select(startX: 2, startY: 10, endX: 8, endY: 11),
                                         .scroll(location: 7, length: 8),
                                         .highlight(line: 10, hasErrorCode: false),
                                         .highlight(line: 11, hasErrorCode: false)])
        XCTAssertEqual(hulls.rects, [screenRect(fromX: 2, y: 10, throughX: 8, y: 11)])
        XCTAssertEqual(state.count, 0)
        XCTAssertEqual(session.switches, [])
    }

    func testRevealNearTheTopDoesNotScrollAboveTheFirstLine() throws {
        reveal(try makeResult(start: coordinate(0, 1), end: coordinate(0, 1)))
        XCTAssertEqual(textView.events, [.select(startX: 0, startY: 1, endX: 1, endY: 1),
                                         .scroll(location: 0, length: 7),
                                         .highlight(line: 1, hasErrorCode: false)])
    }

    // Coordinates count from the first line the session ever had. Lines in the text view count
    // from the first one it still has.
    func testRevealSubtractsLinesLostFromScrollback() throws {
        let longSession = try makeSession(lines: 2000)
        session.textview = nil
        session = longSession
        session.textview = textView
        let overflow = session.screen.totalScrollbackOverflow()
        XCTAssertGreaterThan(overflow, 0)

        reveal(try makeResult(start: coordinate(2, overflow + 5), end: coordinate(7, overflow + 5)))
        XCTAssertEqual(textView.events, [.select(startX: 2, startY: 5, endX: 8, endY: 5),
                                         .scroll(location: 2, length: 7),
                                         .highlight(line: 5, hasErrorCode: false)])
    }

    // The coordinate of an end that is no longer valid has the smallest x and y there are. The
    // row is taken as 0, with and without lines lost from scrollback, and the column is one past
    // the smallest.
    func testRevealWithAnEndThatIsNoLongerValid() throws {
        let expected: [TextViewEvent] = [.select(startX: 2, startY: 5, endX: Int32.min + 1, endY: 0),
                                         .scroll(location: 2, length: 2)]
        reveal(try makeResult(start: coordinate(2, 5), end: coordinate(7, 100_000)))
        XCTAssertEqual(textView.events, expected)

        let longSession = try makeSession(lines: 2000)
        session.textview = nil
        session = longSession
        session.textview = textView
        textView.events = []
        let overflow = session.screen.totalScrollbackOverflow()
        XCTAssertGreaterThan(overflow, 0)
        reveal(try makeResult(start: coordinate(2, overflow + 5), end: coordinate(7, 100_000)))
        XCTAssertEqual(textView.events, expected)
        XCTAssertEqual(hulls.rects.count, 2)
    }

    func testRevealWithoutAValidStartOnlyCallsTheCompletionBlock() throws {
        reveal(try makeResult(start: nil, end: coordinate(7, 6)))
        reveal(try makeResult(start: coordinate(0, 100_000), end: coordinate(7, 6)))
        XCTAssertEqual(textView.events, [])
        XCTAssertEqual(hulls.rects, [.zero, .zero])
    }

    func testRevealInATextViewWithNoWindowReportsAnEmptyRectangle() throws {
        textView.removeFromSuperview()
        reveal(try makeResult(start: coordinate(2, 10), end: coordinate(7, 10)))
        XCTAssertEqual(textView.highlightedLines, [10])
        XCTAssertEqual(hulls.rects, [.zero])
    }

    func testRevealWithNoTextViewReportsAnEmptyRectangle() throws {
        session.textview = nil
        reveal(try makeResult(start: coordinate(2, 10), end: coordinate(7, 10)))
        XCTAssertEqual(hulls.rects, [.zero])
    }

    func testRevealOfAnExternalResultAsksItsControllerToSelectIt() throws {
        let controller = RecordingExternalResultsController()
        session.externalResultsController = controller
        let (searchResult, external) = try externalResult()
        let result = try makeResult(start: coordinate(2, 10), end: coordinate(7, 10))
        result.result = searchResult
        reveal(result)
        XCTAssertEqual(controller.selections.count, 1)
        let selection = try XCTUnwrap(controller.selections.first)
        XCTAssertTrue(selection.result === external)
        XCTAssertFalse(selection.multiple)
        XCTAssertTrue(selection.scroll)
        XCTAssertEqual(textView.events, [])
        XCTAssertEqual(hulls.rects, [.zero])
    }

    func testRevealOfAMainScreenResultWhoseSessionIsGoneReportsAnEmptyRectangle() throws {
        let result = try makeResult(start: coordinate(2, 10), end: coordinate(7, 10))
        result.session = nil
        reveal(result)
        XCTAssertEqual(textView.events, [])
        XCTAssertEqual(hulls.rects, [.zero])
        XCTAssertEqual(state.count, 0)
    }

    // MARK: Alternate screen

    /// The screen that was showing in each session before results were revealed: true for the
    /// alternate screen.
    private func recordedScreens() throws -> [String: Bool] {
        XCTAssertEqual(state.count, 1)
        let changes = try XCTUnwrap(state["session guids with changed screens"] as? NSDictionary)
        return try XCTUnwrap(changes as? [String: NSNumber]).mapValues { $0.boolValue }
    }

    func testRevealSwitchesToTheScreenThatHoldsTheResult() throws {
        let guid = session.guid
        let result = try makeResult(start: coordinate(2, 40), end: coordinate(7, 40))
        result.onMainScreen = false
        reveal(result)
        XCTAssertEqual(session.switches, [.init(toAlternate: true, announce: true)])
        XCTAssertTrue(session.screen.showingAlternateScreen())
        XCTAssertEqual(try recordedScreens(), [guid: false])
        XCTAssertEqual(textView.highlightedLines, [40])

        // The alternate screen is showing now, so there is nothing to switch.
        reveal(result)
        XCTAssertEqual(session.switches.count, 1)
        XCTAssertEqual(try recordedScreens(), [guid: false])

        // Switching back to the screen that was showing first leaves nothing to undo.
        result.onMainScreen = true
        reveal(result)
        XCTAssertEqual(session.switches, [.init(toAlternate: true, announce: true),
                                          .init(toAlternate: false, announce: true)])
        XCTAssertFalse(session.screen.showingAlternateScreen())
        XCTAssertEqual(try recordedScreens(), [:])
    }

    func testRevealInTwoSessionsRecordsBoth() throws {
        let other = try makeSession()
        for session in [try XCTUnwrap(session), other] {
            let result = iTermGlobalSearchResult()
            result.session = session
            result.onMainScreen = false
            reveal(result)
        }
        XCTAssertEqual(try recordedScreens(), [session.guid: false, other.guid: false])
    }

    /// Runs `block` with two sessions that the app can find by GUID, because they are peers in a
    /// workgroup.
    private func withFindableSessions(_ block: (RecordingSession, RecordingSession) throws -> ()) throws {
        let workgroup = WGFix.wgRootWithPeers(n: 2)
        iTermWorkgroupModel.instance.add(workgroup)
        defer { iTermWorkgroupModel.instance.remove(uniqueIdentifier: workgroup.uniqueIdentifier) }
        let leader = try XCTUnwrap(PTYSession(synthetic: false))
        let first = try makeSession()
        let second = try makeSession()
        var unused = [first, second]
        let spawner = FakeWorkgroupSpawner()
        spawner.sessionFactory = { unused.removeFirst() }
        XCTAssertTrue(iTermWorkgroupController.instance.enter(workgroupUniqueIdentifier: workgroup.uniqueIdentifier,
                                                              on: leader,
                                                              spawner: spawner))
        defer { iTermWorkgroupController.instance.exit(on: leader) }
        first.switches = []
        second.switches = []
        try block(first, second)
    }

    func testRevealOfAnAlternateScreenResultWhoseSessionIsGoneReportsAnEmptyRectangle() throws {
        let result = try makeResult(start: coordinate(2, 10), end: coordinate(7, 10))
        result.onMainScreen = false
        result.session = nil
        reveal(result)
        XCTAssertEqual(textView.events, [])
        XCTAssertEqual(hulls.rects, [.zero])
        XCTAssertEqual(state.count, 0)
    }

    func testRestoreShowsTheRecordedScreenInEverySessionAndEmptiesTheState() throws {
        try withFindableSessions { first, second in
            second.setShowAlternateScreen(true, announce: false)
            second.switches = []
            for announce in [true, false] {
                state["session guids with changed screens"] = NSMutableDictionary(dictionary: [
                    first.guid: NSNumber(value: announce),
                    "no session has this GUID": NSNumber(value: true),
                    second.guid: NSNumber(value: !announce)])
                state["something else"] = "value"
                first.switches = []
                second.switches = []

                iTermGlobalSearchResult.restoreAlternateScreens(withAnnouncement: announce, state: state)

                XCTAssertEqual(first.switches, [.init(toAlternate: announce, announce: announce)])
                XCTAssertEqual(second.switches, [.init(toAlternate: !announce, announce: announce)])
                XCTAssertEqual(state.count, 0)
            }
        }
    }

    func testRestoreUndoesAReveal() throws {
        try withFindableSessions { first, _ in
            let result = iTermGlobalSearchResult()
            result.session = first
            result.onMainScreen = false
            reveal(result)
            XCTAssertTrue(first.screen.showingAlternateScreen())
            iTermGlobalSearchResult.restoreAlternateScreens(withAnnouncement: true, state: state)
            XCTAssertFalse(first.screen.showingAlternateScreen())
            XCTAssertEqual(state.count, 0)
        }
    }

    private func revealResult(in session: RecordingSession, onMainScreen: Bool) {
        let result = iTermGlobalSearchResult()
        result.session = session
        result.onMainScreen = onMainScreen
        reveal(result)
        XCTAssertEqual(session.screen.showingAlternateScreen(), !onMainScreen)
    }

    private func restore() {
        iTermGlobalSearchResult.restoreAlternateScreens(withAnnouncement: true, state: state)
    }

    // A session that is running a full-screen program shows the alternate screen.
    func testRestoreAfterRevealingResultsOnBothScreensShowsTheOriginalScreen() throws {
        try withFindableSessions { first, _ in
            for originallyAlternate in [true, false] {
                for numberOfReveals in 1...5 {
                    first.setShowAlternateScreen(originallyAlternate, announce: false)
                    for i in 0..<numberOfReveals {
                        // The first result is on the screen that is not showing.
                        revealResult(in: first, onMainScreen: originallyAlternate == i.isMultiple(of: 2))
                    }
                    restore()
                    XCTAssertEqual(first.screen.showingAlternateScreen(), originallyAlternate,
                                   "\(numberOfReveals) reveals, originally alternate: \(originallyAlternate)")
                }
            }
        }
    }

    // Revealing the second result goes back to the original screen, so there is nothing left to
    // undo. When the full-screen program then exits, the session must stay on the main screen.
    func testRestoreKeepsTheMainScreenOfAProgramThatExitedAfterItsScreenWasShownAgain() throws {
        try withFindableSessions { first, _ in
            first.setShowAlternateScreen(true, announce: false)
            revealResult(in: first, onMainScreen: true)
            revealResult(in: first, onMainScreen: false)
            first.setShowAlternateScreen(false, announce: false)
            restore()
            XCTAssertFalse(first.screen.showingAlternateScreen())
        }
    }

    // The user can go back to the original screen with the menu instead of by revealing a result.
    func testRestoreShowsTheOriginalScreenAfterTheUserSwitchedBackToItBetweenReveals() throws {
        try withFindableSessions { first, _ in
            first.setShowAlternateScreen(true, announce: false)
            revealResult(in: first, onMainScreen: true)
            first.setShowAlternateScreen(true, announce: false)
            revealResult(in: first, onMainScreen: true)
            restore()
            XCTAssertTrue(first.screen.showingAlternateScreen())
        }
    }

    func testRevealingResultsOnBothScreensOfOneSessionLeavesTheOtherToBeRestored() throws {
        try withFindableSessions { first, second in
            for session in [first, second] {
                session.setShowAlternateScreen(true, announce: false)
                revealResult(in: session, onMainScreen: true)
            }
            revealResult(in: first, onMainScreen: false)
            restore()
            XCTAssertTrue(first.screen.showingAlternateScreen())
            XCTAssertTrue(second.screen.showingAlternateScreen())
        }
    }

    /// Sends `string` to the session as if its program had written it, and waits until the
    /// terminal has acted on it.
    private func write(_ string: String, to session: PTYSession) throws {
        session.screen.inject(try XCTUnwrap(string.data(using: .utf8)))
        session.screen.waitForQueuedTokensForTesting()
    }

    private static func enterAlternateScreen(mode: Int = 1049) -> String {
        return "\u{1b}[?\(mode)h"
    }

    private static func leaveAlternateScreen(mode: Int = 1049) -> String {
        return "\u{1b}[?\(mode)l"
    }

    // A full-screen program such as vim is running, a result on the main screen is revealed, and
    // then the program exits. Closing the window must not show the alternate screen, which no
    // program uses any more. Programs leave the alternate screen with any of three modes.
    func testRestoreKeepsTheMainScreenWhenTheProgramLeftTheAlternateScreenWhileItWasHidden() throws {
        try withFindableSessions { first, _ in
            for mode in [47, 1047, 1049] {
                try write(Self.enterAlternateScreen(mode: mode), to: first)
                XCTAssertTrue(first.screen.showingAlternateScreen())
                revealResult(in: first, onMainScreen: true)
                try write(Self.leaveAlternateScreen(mode: mode), to: first)
                XCTAssertFalse(first.screen.showingAlternateScreen())
                restore()
                XCTAssertFalse(first.screen.showingAlternateScreen(), "mode \(mode)")
            }
        }
    }

    // As above, but a reset of the terminal ends the full-screen program instead of the program
    // leaving the alternate screen itself.
    func testRestoreKeepsTheMainScreenWhenTheTerminalWasResetWhileTheAlternateScreenWasHidden() throws {
        try withFindableSessions { first, _ in
            try write(Self.enterAlternateScreen(), to: first)
            revealResult(in: first, onMainScreen: true)
            try write("\u{1b}c", to: first)
            XCTAssertFalse(first.screen.showingAlternateScreen())
            restore()
            XCTAssertFalse(first.screen.showingAlternateScreen())
        }
    }

    // After the program has exited, its old result is still listed. Revealing it shows the
    // alternate screen, and closing the window must go back to the main screen, where the shell is.
    func testRestoreShowsTheMainScreenAfterRevealingTheResultOfAProgramThatExited() throws {
        try withFindableSessions { first, _ in
            try write(Self.enterAlternateScreen(), to: first)
            revealResult(in: first, onMainScreen: true)
            try write(Self.leaveAlternateScreen(), to: first)
            revealResult(in: first, onMainScreen: false)
            restore()
            XCTAssertFalse(first.screen.showingAlternateScreen())
        }
    }

    // While the program is still running, closing the window shows its alternate screen again,
    // however many results were revealed on the main screen.
    func testRestoreShowsTheAlternateScreenOfAProgramThatIsStillRunning() throws {
        try withFindableSessions { first, _ in
            for numberOfReveals in 1...2 {
                try write(Self.enterAlternateScreen(), to: first)
                for _ in 0..<numberOfReveals {
                    revealResult(in: first, onMainScreen: true)
                }
                restore()
                XCTAssertTrue(first.screen.showingAlternateScreen(), "\(numberOfReveals) reveals")
                try write(Self.leaveAlternateScreen(), to: first)
            }
        }
    }

    // The shell is running and an old result on the alternate screen is revealed. If a full-screen
    // program then starts, closing the window must leave its screen showing.
    func testRestoreKeepsTheAlternateScreenOfAProgramThatStartedWhileItWasShown() throws {
        try withFindableSessions { first, _ in
            revealResult(in: first, onMainScreen: false)
            try write(Self.enterAlternateScreen(), to: first)
            restore()
            XCTAssertTrue(first.screen.showingAlternateScreen())
        }
    }

    func testRestoreWithNoRecordedScreensEmptiesTheState() {
        state["something else"] = "value"
        iTermGlobalSearchResult.restoreAlternateScreens(withAnnouncement: true, state: state)
        XCTAssertEqual(state.count, 0)
    }

    // MARK: iTermGlobalFoldSearchResult

    func testRevealOfAFoldResultWhoseSessionIsGoneReportsAnEmptyRectangle() throws {
        let start = try coordinateInFold()
        let result = makeFoldResult(start: start, end: start)
        result.session = nil
        reveal(result)
        XCTAssertEqual(textView.unfolds.count, 0)
        XCTAssertEqual(textView.events, [])
        XCTAssertEqual(hulls.rects, [.zero])
    }

    func testRevealOfAResultWhoseFoldIsAlreadyOpen() throws {
        reveal(makeFoldResult(start: try coordinate(2, 10), end: try coordinate(7, 11)))
        XCTAssertEqual(textView.unfolds.count, 0)
        XCTAssertEqual(textView.events, [.select(startX: 2, startY: 10, endX: 8, endY: 11),
                                         .scroll(location: 7, length: 8),
                                         .highlight(line: 10, hasErrorCode: false),
                                         .highlight(line: 11, hasErrorCode: false)])
        XCTAssertEqual(hulls.rects, [screenRect(fromX: 2, y: 10, throughX: 8, y: 11)])
    }

    func testRevealOfAFoldResultSubtractsLinesLostFromScrollback() throws {
        let longSession = try makeSession(lines: 2000)
        session.textview = nil
        session = longSession
        session.textview = textView
        let overflow = session.screen.totalScrollbackOverflow()
        XCTAssertGreaterThan(overflow, 0)
        reveal(makeFoldResult(start: try coordinate(2, overflow + 1), end: try coordinate(7, overflow + 1)))
        XCTAssertEqual(textView.events, [.select(startX: 2, startY: 1, endX: 8, endY: 1),
                                         .scroll(location: 0, length: 7),
                                         .highlight(line: 1, hasErrorCode: false)])
    }

    func testRevealOfAFoldResultWithAnEndThatIsNoLongerValid() throws {
        reveal(makeFoldResult(start: try coordinate(2, 5), end: try coordinate(7, 100_000)))
        XCTAssertEqual(textView.events, [.select(startX: 2, startY: 5, endX: Int32.min + 1, endY: 0),
                                         .scroll(location: 2, length: 2)])
        XCTAssertEqual(hulls.rects.count, 1)
    }

    // The search leaves both coordinates nil when the fold is gone by the time its matches arrive.
    // The result then reveals the first cell.
    func testRevealOfAFoldResultWithNoCoordinatesRevealsTheFirstCell() {
        reveal(makeFoldResult(start: nil, end: nil))
        XCTAssertEqual(textView.unfolds.count, 0)
        XCTAssertEqual(textView.events, [.select(startX: 0, startY: 0, endX: 1, endY: 0),
                                         .scroll(location: 0, length: 7),
                                         .highlight(line: 0, hasErrorCode: false)])
        XCTAssertEqual(hulls.rects, [screenRect(fromX: 0, y: 0, throughX: 1, y: 0)])
    }

    func testRevealOfAFoldResultWithAnInvalidStartReportsAnEmptyRectangle() throws {
        reveal(makeFoldResult(start: try coordinate(0, 100_000), end: try coordinate(7, 6)))
        XCTAssertEqual(textView.events, [])
        XCTAssertEqual(hulls.rects, [.zero])
    }

    func testRevealInsideAFoldUnfoldsItFirst() throws {
        let start = try coordinateInFold()
        let mark = try XCTUnwrap(start.foldInfo?.mark)
        let end = ResilientCoordinate(dataSource: try XCTUnwrap(session.screen.resilientCoordinateDataSource as? ResilientCoordinateDataSource),
                                      enclosingFold: mark,
                                      coord: VT100GridCoord(x: 6, y: 1))
        reveal(makeFoldResultKeptAlive(start: start, end: end))
        XCTAssertEqual(textView.unfolds.count, 1)
        let unfold = try XCTUnwrap(textView.unfolds.first)
        XCTAssertTrue(unfold.mark === mark)
        XCTAssertEqual(textView.events, [])
        XCTAssertEqual(hulls.rects, [])

        session.screen.removeFolds(in: NSRange(location: 5, length: 1), completion: nil)
        session.screen.waitForQueuedTokensForTesting()
        XCTAssertEqual(start.status, .valid)
        unfold.completion?(true)
        XCTAssertEqual(textView.events, [.select(startX: 3, startY: 6, endX: 7, endY: 6),
                                         .scroll(location: 3, length: 7),
                                         .highlight(line: 6, hasErrorCode: false)])
        XCTAssertEqual(hulls.rects, [screenRect(fromX: 3, y: 6, throughX: 7, y: 6)])
    }

    private var keptAlive = [AnyObject]()

    private func makeFoldResultKeptAlive(start: ResilientCoordinate, end: ResilientCoordinate) -> iTermGlobalFoldSearchResult {
        let result = makeFoldResult(start: start, end: end)
        keptAlive.append(result)
        return result
    }

    // The fold stays closed, so the start is not valid when the text view calls back.
    func testRevealInsideAFoldThatDoesNotOpenReportsAnEmptyRectangle() throws {
        let start = try coordinateInFold()
        reveal(makeFoldResultKeptAlive(start: start, end: start))
        let unfold = try XCTUnwrap(textView.unfolds.first)
        unfold.completion?(false)
        XCTAssertEqual(textView.events, [])
        XCTAssertEqual(hulls.rects, [.zero])
    }

    func testAFoldResultFreedWhileUnfoldingNeverCallsTheCompletionBlock() throws {
        weak var weakResult: iTermGlobalFoldSearchResult?
        try autoreleasepool {
            let start = try coordinateInFold()
            let result = makeFoldResult(start: start, end: start)
            weakResult = result
            reveal(result)
        }
        XCTAssertNil(weakResult)
        let unfold = try XCTUnwrap(textView.unfolds.first)
        unfold.completion?(true)
        XCTAssertEqual(textView.events, [])
        XCTAssertEqual(hulls.rects, [])
    }

    func testRevealInsideAFoldWithNoTextViewNeverCallsTheCompletionBlock() throws {
        let start = try coordinateInFold()
        session.textview = nil
        reveal(makeFoldResult(start: start, end: start))
        XCTAssertEqual(hulls.rects, [])
    }

    // MARK: iTermGlobalSearchFoldGroup

    func testGroupKeepsItsSessionAndACopyOfItsSnippet() {
        let mutable = NSMutableAttributedString(string: "before")
        let group = iTermGlobalSearchFoldGroup(session: session, snippet: mutable)
        mutable.mutableString.setString("after")
        let snippet: NSAttributedString? = group.snippet
        XCTAssertEqual(snippet?.string, "before")
        XCTAssertTrue(group.session === session)
        XCTAssertEqual(group.results.count, 0)
    }

    func testGroupHoldsResultsInTheOrderTheyWereAdded() {
        let group = iTermGlobalSearchFoldGroup(session: session, snippet: NSAttributedString(string: "group"))
        let first = iTermGlobalFoldSearchResult()
        let second = iTermGlobalFoldSearchResult()
        group.addResult(first)
        group.addResult(second)
        XCTAssertEqual(group.results.map { ObjectIdentifier($0) }, [first, second].map { ObjectIdentifier($0) })
    }

    func testRevealOfAGroupRevealsItsFirstResult() throws {
        let group = iTermGlobalSearchFoldGroup(session: session, snippet: NSAttributedString(string: "group"))
        reveal(group)
        XCTAssertEqual(textView.events, [])
        XCTAssertEqual(hulls.rects, [.zero])

        hulls.rects = []
        group.addResult(makeFoldResult(start: try coordinate(2, 10), end: try coordinate(7, 10)))
        group.addResult(makeFoldResult(start: try coordinate(2, 20), end: try coordinate(7, 20)))
        reveal(group)
        XCTAssertEqual(textView.highlightedLines, [10])
        XCTAssertEqual(hulls.rects, [screenRect(fromX: 2, y: 10, throughX: 8, y: 10)])
    }

    // MARK: iTermGlobalBrowserSearchResult

    @MainActor
    private func makeBrowserResult() -> (iTermGlobalBrowserSearchResult, iTermBrowserFindResult) {
        let findResult = iTermBrowserFindResult(index: 0,
                                                matchIdentifier: nil,
                                                matchedText: "match",
                                                contextBefore: nil,
                                                contextAfter: nil)
        let result = iTermGlobalBrowserSearchResult()
        result.session = session
        result.findResult = findResult
        return (result, findResult)
    }

    @MainActor
    func testRevealOfAMatchInAWebPageAsksTheBrowserToRevealIt() throws {
        let model = try XCTUnwrap(ProfileModel.sharedInstance())
        let guid = try XCTUnwrap(model.defaultBookmark()?[KEY_GUID] as? String)
        let browser = RecordingBrowserViewController(
            configuration: nil,
            sessionGuid: session.guid,
            profileObserver: iTermProfilePreferenceObserver(guid: guid, model: model),
            sharedStateProfileObserver: iTermProfilePreferenceObserver(guid: guid, model: model),
            profileMutator: iTermProfilePreferenceMutator(model: model, guid: guid),
            indicatorsHelper: iTermIndicatorsHelper())
        let view = BrowserSessionView(frame: .zero)
        view.browser = browser
        session.view = view
        defer { session.view = nil }

        let (result, findResult) = makeBrowserResult()
        reveal(result)
        XCTAssertEqual(browser.reveals.count, 1)
        let reveal = try XCTUnwrap(browser.reveals.first)
        XCTAssertTrue(reveal.result === findResult)
        XCTAssertEqual(hulls.rects, [])

        let rect = NSRect(x: 1, y: 2, width: 3, height: 4)
        reveal.completion(rect)
        XCTAssertEqual(hulls.rects, [rect])
    }

    @MainActor
    func testRevealOfAMatchInAWebPageWithNoBrowserNeverCallsTheCompletionBlock() {
        let (result, _) = makeBrowserResult()
        reveal(result)
        result.session = nil
        reveal(result)
        XCTAssertEqual(hulls.rects, [])
    }
}
