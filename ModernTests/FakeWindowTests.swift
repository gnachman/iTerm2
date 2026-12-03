//
//  FakeWindowTests.swift
//  ModernTests
//
//  Characterization tests for FakeWindow, the window controller a tab has
//  while one of its sessions is replaced by a synthetic session (instant
//  replay or a filter). It holds the session the tab will show again, or
//  none if it was made with init(). It copies a few facts about the real
//  window when it is made, answers the session's window questions from that
//  copy, records the changes the session asks for (blur, size, fitting the
//  window to the tab, the title, closing), and replays the recorded changes
//  on a window controller when the tab rejoins it.
//
//  The real window controller is a stub that answers only the messages
//  FakeWindow sends and records them. It is given the iTermWindowController
//  protocol at run time, so that it can be passed where the initializer
//  expects a window controller; FakeWindow never sends it anything else.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

// A window whose miniaturized state and screen the test chooses.
private final class FakeWindowTestsWindow: NSWindow {
    var stubMiniaturized = false
    var stubScreen: NSScreen?

    override var isMiniaturized: Bool { stubMiniaturized }
    override var screen: NSScreen? { stubScreen }
}

// A window controller that records each message FakeWindow sends it.
private class FakeWindowTestsRealWindow: NSWindowController {
    var stubFullScreen = false
    var stubLionFullScreen = false
    var stubScrollbarShouldBeVisible = false
    var stubTab: AnyObject?
    var calls = [String]()
    var resizedSession: PTYSession?
    var tabAskedFor: PTYSession?
    var fittedTab: AnyObject?

    @objc func fullScreen() -> Bool {
        calls.append("fullScreen")
        return stubFullScreen
    }

    @objc func lionFullScreen() -> Bool {
        calls.append("lionFullScreen")
        return stubLionFullScreen
    }

    @objc func scrollbarShouldBeVisible() -> Bool {
        calls.append("scrollbarShouldBeVisible")
        return stubScrollbarShouldBeVisible
    }

    @objc(enableBlur:) func enableBlurForTest(_ radius: Double) {
        calls.append("enableBlur:\(radius)")
    }

    @objc(disableBlur) func disableBlurForTest() {
        calls.append("disableBlur")
    }

    @objc(sessionInitiatedResize:width:height:)
    func sessionInitiatedResizeForTest(_ session: PTYSession?, width: Int32, height: Int32) -> Bool {
        calls.append("sessionInitiatedResize:\(width)x\(height)")
        resizedSession = session
        return true
    }

    @objc(tabForSession:) func tabForSessionForTest(_ session: PTYSession?) -> AnyObject? {
        calls.append("tabForSession:")
        tabAskedFor = session
        return stubTab
    }

    @objc(fitWindowToTab:) func fitWindowToTabForTest(_ tab: AnyObject?) {
        calls.append("fitWindowToTab:")
        fittedTab = tab
    }

    @objc(setWindowTitle) func setWindowTitleForTest() {
        calls.append("setWindowTitle")
    }

    @objc(updateTabColors) func updateTabColorsForTest() {
        calls.append("updateTabColors")
    }
}

final class FakeWindowTests: XCTestCase {
    private var session: PTYSession?

    override func setUpWithError() throws {
        try super.setUpWithError()
        let proto = try XCTUnwrap(NSProtocolFromString("iTermWindowController"))
        // Adding a protocol a class already has does nothing, so this is
        // safe to repeat for every test.
        class_addProtocol(FakeWindowTestsRealWindow.self, proto)
        session = PTYSession(synthetic: false)
        XCTAssertNotNil(session)
    }

    override func tearDown() {
        session = nil
        super.tearDown()
    }

    private func makeWindow(frame: NSRect = NSRect(x: 10, y: 20, width: 300, height: 200)) -> FakeWindowTestsWindow {
        return FakeWindowTestsWindow(contentRect: frame,
                                     styleMask: .borderless,
                                     backing: .buffered,
                                     defer: true)
    }

    private func makeRealWindow(window: NSWindow? = nil) -> FakeWindowTestsRealWindow {
        return FakeWindowTestsRealWindow(window: window ?? makeWindow())
    }

    private func controller(_ real: FakeWindowTestsRealWindow) throws -> NSWindowController & iTermWindowController {
        return try XCTUnwrap(real as? NSWindowController & iTermWindowController)
    }

    private func makeFakeWindow(_ real: FakeWindowTestsRealWindow) throws -> FakeWindow {
        let fake: FakeWindow = FakeWindow(fromRealWindow: try controller(real), session: session)
        real.calls.removeAll()
        return fake
    }

    // MARK: - The class seen through the runtime

    func testClassSelectorsAndProtocol() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString("FakeWindow"))
        XCTAssertTrue(class_getSuperclass(cls) == NSObject.self)
        let proto = try XCTUnwrap(NSProtocolFromString("WindowControllerInterface"))
        XCTAssertTrue(class_conformsToProtocol(cls, proto))
        let selectors = [
            "initFromRealWindow:session:", "rejoin:", "init",
            "sessionInitiatedResize:width:height:", "fullScreen", "anyFullScreen",
            "movesWhenDraggedOntoSelf", "closeSession:", "softCloseSession:",
            "nextTab:", "previousTab:", "createDuplicateOfTab:", "updateTabColors",
            "enableBlur:", "disableBlur", "fitWindowToTab:", "tabView",
            "currentSession", "setWindowTitle", "currentTab", "closeTab:",
            "windowSetFrameTopLeftPoint:", "windowSetFrame:",
            "windowPerformMiniaturize:", "windowDeminiaturize:", "windowOrderFront:",
            "windowOrderBack:", "windowIsMiniaturized", "windowFrame", "windowScreen",
            "scrollbarShouldBeVisible", "scrollerStyle",
        ]
        for name in selectors {
            XCTAssertTrue(class_respondsToSelector(cls, NSSelectorFromString(name)), name)
        }
        XCTAssertFalse(class_respondsToSelector(cls, NSSelectorFromString("lionFullScreen")))
    }

    // MARK: - What the initializer copies

    func testTheInitializerCopiesTheRealWindowsState() throws {
        let window = makeWindow(frame: NSRect(x: 5, y: 6, width: 70, height: 80))
        window.stubMiniaturized = true
        window.stubScreen = NSScreen.screens.first
        let real = makeRealWindow(window: window)
        real.stubFullScreen = true
        real.stubScrollbarShouldBeVisible = true
        let fake: FakeWindow = FakeWindow(fromRealWindow: try controller(real), session: session)
        XCTAssertEqual(real.calls, ["fullScreen", "lionFullScreen", "scrollbarShouldBeVisible"])
        XCTAssertTrue(fake.fullScreen())
        XCTAssertTrue(fake.anyFullScreen())
        XCTAssertTrue(fake.windowIsMiniaturized())
        XCTAssertEqual(fake.windowFrame(), NSRect(x: 5, y: 6, width: 70, height: 80))
        XCTAssertTrue(fake.windowScreen() === NSScreen.screens.first)
        XCTAssertTrue(fake.scrollbarShouldBeVisible())
        XCTAssertTrue(fake.currentSession() === session)
    }

    func testLaterChangesToTheRealWindowAreNotSeen() throws {
        let window = makeWindow()
        let real = makeRealWindow(window: window)
        let fake = try makeFakeWindow(real)
        real.stubFullScreen = true
        real.stubScrollbarShouldBeVisible = true
        window.stubMiniaturized = true
        window.setFrame(NSRect(x: 1, y: 2, width: 3, height: 4), display: false)
        XCTAssertFalse(fake.fullScreen())
        XCTAssertFalse(fake.scrollbarShouldBeVisible())
        XCTAssertFalse(fake.windowIsMiniaturized())
        XCTAssertEqual(fake.windowFrame(), NSRect(x: 10, y: 20, width: 300, height: 200))
    }

    func testLionFullScreenAloneIsAnyFullScreenButNotFullScreen() throws {
        let real = makeRealWindow()
        real.stubLionFullScreen = true
        let fake = try makeFakeWindow(real)
        XCTAssertFalse(fake.fullScreen())
        XCTAssertTrue(fake.anyFullScreen())
        XCTAssertEqual(fake.scrollerStyle(), .overlay)
    }

    func testTraditionalFullScreenUsesOverlayScrollers() throws {
        let real = makeRealWindow()
        real.stubFullScreen = true
        let fake = try makeFakeWindow(real)
        XCTAssertEqual(fake.scrollerStyle(), .overlay)
    }

    func testOutsideFullScreenTheScrollerStyleIsTheSystemsPreference() throws {
        let fake = try makeFakeWindow(makeRealWindow())
        XCTAssertFalse(fake.anyFullScreen())
        XCTAssertEqual(fake.scrollerStyle(), NSScroller.preferredScrollerStyle)
    }

    func testARealWindowControllerWithNoWindowGivesAZeroFrameAndNoScreen() throws {
        let real = FakeWindowTestsRealWindow(window: nil)
        let fake: FakeWindow = FakeWindow(fromRealWindow: try controller(real), session: nil)
        XCTAssertFalse(fake.windowIsMiniaturized())
        XCTAssertEqual(fake.windowFrame(), .zero)
        XCTAssertNil(fake.windowScreen())
        XCTAssertNil(fake.currentSession())
    }

    func testANilRealWindowGivesAnEmptyStandIn() {
        let fake: FakeWindow = FakeWindow(fromRealWindow: nil, session: nil)
        XCTAssertFalse(fake.fullScreen())
        XCTAssertFalse(fake.anyFullScreen())
        XCTAssertFalse(fake.windowIsMiniaturized())
        XCTAssertEqual(fake.windowFrame(), .zero)
        XCTAssertNil(fake.windowScreen())
        XCTAssertFalse(fake.scrollbarShouldBeVisible())
        XCTAssertNil(fake.currentSession())
    }

    func testPlainInitGivesAnEmptyStandIn() {
        let fake = FakeWindow()
        XCTAssertFalse(fake.fullScreen())
        XCTAssertFalse(fake.anyFullScreen())
        XCTAssertFalse(fake.windowIsMiniaturized())
        XCTAssertEqual(fake.windowFrame(), .zero)
        XCTAssertNil(fake.windowScreen())
        XCTAssertNil(fake.currentSession())
        XCTAssertEqual(fake.scrollerStyle(), NSScroller.preferredScrollerStyle)
    }

    func testTheStandInKeepsTheRealWindowAndTheSessionAlive() throws {
        weak var weakReal: FakeWindowTestsRealWindow?
        weak var weakSession: PTYSession?
        var fake: FakeWindow?
        try autoreleasepool {
            let real = makeRealWindow()
            weakReal = real
            weakSession = session
            fake = FakeWindow(fromRealWindow: try controller(real), session: session)
            session = nil
        }
        XCTAssertNotNil(weakReal)
        XCTAssertNotNil(weakSession)
        XCTAssertNotNil(fake)
    }

    // MARK: - Answers that never change

    func testFixedAnswersAndNoOps() throws {
        let real = makeRealWindow()
        let fake = try makeFakeWindow(real)
        XCTAssertNil(fake.tabView())
        XCTAssertNil(fake.currentTab())
        XCTAssertFalse(fake.movesWhenDraggedOntoSelf())
        fake.nextTab(nil)
        fake.previousTab(nil)
        fake.windowSetFrameTopLeftPoint(NSPoint(x: 1, y: 1))
        fake.windowSetFrame(NSRect(x: 1, y: 1, width: 1, height: 1))
        fake.windowPerformMiniaturize(nil)
        fake.windowDeminiaturize(nil)
        fake.windowOrderFront(nil)
        fake.windowOrderBack(nil)
        fake.createDuplicate(of: nil)
        fake.updateTabColors()
        XCTAssertEqual(fake.windowFrame(), NSRect(x: 10, y: 20, width: 300, height: 200))
        XCTAssertFalse(fake.windowIsMiniaturized())
        XCTAssertEqual(real.calls, [])
        fake.rejoin(try controller(real))
        XCTAssertEqual(real.calls, ["updateTabColors"], "none of these is replayed")
    }

    // MARK: - Recording and replaying changes

    func testRequestsAreRecordedNotForwarded() throws {
        let real = makeRealWindow()
        let fake = try makeFakeWindow(real)
        XCTAssertTrue(fake.sessionInitiatedResize(session, width: 80, height: 25))
        fake.enableBlur(2)
        fake.fitWindow(to: nil)
        fake.setWindowTitle()
        XCTAssertEqual(real.calls, [])
    }

    func testRejoiningWithNothingPendingOnlyUpdatesTabColors() throws {
        let real = makeRealWindow()
        let fake = try makeFakeWindow(real)
        fake.rejoin(try controller(real))
        XCTAssertEqual(real.calls, ["updateTabColors"])
    }

    func testEnablingBlurIsReplayedWithItsRadius() throws {
        let real = makeRealWindow()
        let fake = try makeFakeWindow(real)
        fake.enableBlur(3.5)
        fake.rejoin(try controller(real))
        XCTAssertEqual(real.calls, ["enableBlur:3.5", "updateTabColors"])
    }

    func testTheLastBlurRequestWins() throws {
        let real = makeRealWindow()
        let fake = try makeFakeWindow(real)
        fake.enableBlur(3.5)
        fake.disableBlur()
        fake.rejoin(try controller(real))
        XCTAssertEqual(real.calls, ["disableBlur", "updateTabColors"])

        let real2 = makeRealWindow()
        let fake2 = try makeFakeWindow(real2)
        fake2.disableBlur()
        fake2.enableBlur(7)
        fake2.enableBlur(1.25)
        fake2.rejoin(try controller(real2))
        XCTAssertEqual(real2.calls, ["enableBlur:1.25", "updateTabColors"])
    }

    func testTheLastResizeIsReplayedForTheStandInsSession() throws {
        let real = makeRealWindow()
        let fake = try makeFakeWindow(real)
        _ = fake.sessionInitiatedResize(nil, width: 10, height: 20)
        _ = fake.sessionInitiatedResize(nil, width: 132, height: 43)
        fake.rejoin(try controller(real))
        XCTAssertEqual(real.calls, ["sessionInitiatedResize:132x43", "updateTabColors"])
        XCTAssertTrue(real.resizedSession === session, "the session given to the initializer, not the argument")
    }

    func testFittingIsReplayedWithTheRealWindowsTabForTheSession() throws {
        let real = makeRealWindow()
        let tab = NSObject()
        real.stubTab = tab
        let fake = try makeFakeWindow(real)
        fake.fitWindow(to: nil)
        fake.rejoin(try controller(real))
        XCTAssertEqual(real.calls, ["tabForSession:", "fitWindowToTab:", "updateTabColors"])
        XCTAssertTrue(real.tabAskedFor === session)
        XCTAssertTrue(real.fittedTab === tab)
    }

    func testEveryPendingChangeIsReplayedInAFixedOrder() throws {
        let real = makeRealWindow()
        let fake = try makeFakeWindow(real)
        fake.setWindowTitle()
        fake.fitWindow(to: nil)
        _ = fake.sessionInitiatedResize(nil, width: 1, height: 2)
        fake.disableBlur()
        fake.rejoin(try controller(real))
        XCTAssertEqual(real.calls, ["disableBlur", "sessionInitiatedResize:1x2", "tabForSession:",
                                    "fitWindowToTab:", "setWindowTitle", "updateTabColors"])
    }

    func testChangesAreReplayedOnTheWindowGivenToRejoin() throws {
        let real = makeRealWindow()
        let other = makeRealWindow()
        let fake = try makeFakeWindow(real)
        fake.setWindowTitle()
        fake.rejoin(try controller(other))
        XCTAssertEqual(real.calls, [])
        XCTAssertEqual(other.calls, ["setWindowTitle", "updateTabColors"])
    }

    func testRejoiningTwiceReplaysAgain() throws {
        let real = makeRealWindow()
        let fake = try makeFakeWindow(real)
        fake.setWindowTitle()
        fake.rejoin(try controller(real))
        fake.rejoin(try controller(real))
        XCTAssertEqual(real.calls, ["setWindowTitle", "updateTabColors", "setWindowTitle", "updateTabColors"])
    }

    func testAPendingCloseOfASessionReplaysNothing() throws {
        let real = makeRealWindow()
        let fake = try makeFakeWindow(real)
        fake.setWindowTitle()
        fake.enableBlur(1)
        fake.close(session)
        fake.rejoin(try controller(real))
        XCTAssertEqual(real.calls, [])
    }

    func testAPendingSoftCloseReplaysNothing() throws {
        let real = makeRealWindow()
        let fake = try makeFakeWindow(real)
        fake.setWindowTitle()
        fake.softClose(session)
        fake.rejoin(try controller(real))
        XCTAssertEqual(real.calls, [])
    }

    func testAPendingCloseOfATabReplaysNothing() throws {
        let real = makeRealWindow()
        let fake = try makeFakeWindow(real)
        _ = fake.sessionInitiatedResize(nil, width: 1, height: 2)
        let tab: PTYTab? = nil
        fake.close(tab)
        fake.rejoin(try controller(real))
        XCTAssertEqual(real.calls, [])
    }
}
