//
//  TerminalWindowTestFixture.swift
//  ModernTests
//
//  Hosts a real terminal window (PseudoTerminal) in the test process with sessions that are set up
//  like ordinary ones but never launch a process. Pair it with MouseEventSynthesizer to drive views
//  with mouse events the way a user would, without a person at the keyboard.
//

import XCTest
@testable import iTerm2SharedARC

final class TerminalWindowTestFixture {
    /// Released by close(), so that a fixture that outlives its window (as
    /// when a test assigns a new fixture to the property holding the closed
    /// one) doesn't keep the window alive.
    private var openTerminal: PseudoTerminal?
    private weak var closedTerminal: PseudoTerminal?
    private let profile: [AnyHashable: Any]
    private var brokenConstraintRecorder: LayoutEngineTestSupport.BrokenConstraintRecorder?

    var terminal: PseudoTerminal {
        guard let terminal = openTerminal ?? closedTerminal else {
            it_fatalError("The fixture's window was closed and freed")
        }
        return terminal
    }

    var window: NSWindow {
        guard let window = terminal.window else {
            it_fatalError("Terminal has no window")
        }
        return window
    }

    var mouse: MouseEventSynthesizer {
        return MouseEventSynthesizer(window: window)
    }

    /// Opens a window with one tab holding one session. With
    /// `engageLayoutEngine`, which defaults to the ITERM2_ENGAGE_LAYOUT_ENGINE
    /// environment variable, the window's layout engine is engaged, and
    /// closing the window fails the test if the engine enforces a minimum size
    /// or had to break constraints. `profile`, which defaults to the default
    /// profile, is used for the window and for every session the fixture
    /// makes unless a method is given another. `windowProfile`, if given, is
    /// the window's instead, and may be empty, as when a window is made for a
    /// revived session.
    init(windowType: iTermWindowType = .WINDOW_TYPE_NORMAL,
         engageLayoutEngine: Bool = LayoutEngineTestSupport.engageInEveryFixtureWindow,
         profile customProfile: [AnyHashable: Any]? = nil,
         windowProfile: [AnyHashable: Any]? = nil) {
        Self.waitForClosedWindowsToBeFreed()
        guard let profile = customProfile ?? ProfileModel.sharedInstance().defaultBookmark(),
              let terminal = PseudoTerminal(smartLayout: false,
                                            windowType: windowType,
                                            savedWindowType: windowType,
                                            percentage: iTermPercentage(width: 0, height: 0),
                                            screen: -1,
                                            profile: windowProfile ?? profile) else {
            it_fatalError("Could not create a terminal window")
        }
        self.profile = profile
        self.openTerminal = terminal
        // Development builds check every layout of a terminal window for a
        // stale frame that would become a minimum window size if the layout
        // engine were engaged. Fail whichever test produced one.
        AutoresizingFloorAuditor.violationHandler = { violation in
            XCTFail("Autoresizing floor: \(violation)")
        }
        iTermController.sharedInstance()?.addTerminalWindow(terminal)
        _ = addTab()
        window.makeKeyAndOrderFront(nil)
        if engageLayoutEngine {
            brokenConstraintRecorder = LayoutEngineTestSupport.BrokenConstraintRecorder()
            LayoutEngineTestSupport.engage(in: window)
        }
    }

    /// Closes the window. Call from tearDown.
    func close() {
        guard openTerminal != nil else {
            return
        }
        if let recorder = brokenConstraintRecorder {
            checkLayoutEngine(recorder)
            recorder.stop()
            brokenConstraintRecorder = nil
        }
        let window = self.window
        Self.noteClosedWindow(window)
        window.close()
        closedTerminal = openTerminal
        openTerminal = nil
        AutoresizingFloorAuditor.violationHandler = nil
    }

    private struct ClosedWindow {
        weak var window: NSWindow?
        /// How many tests had finished when the window was closed.
        var testsFinishedBefore: Int
    }

    /// Windows closed by fixtures that may not have been freed yet.
    private static var closedWindows = [ClosedWindow]()

    /// How many tests have finished, counted by `testFinishCounter`.
    fileprivate static var testsFinished = 0
    private static let testFinishCounter: TestFinishCounter = {
        let counter = TestFinishCounter()
        XCTestObservationCenter.shared.addTestObserver(counter)
        return counter
    }()

    /// Makes the next fixture wait for `window`, which a test closed itself
    /// (a window a test opened through the app rather than a fixture), to be
    /// freed, like the windows fixtures close.
    static func noteClosedWindow(_ window: NSWindow) {
        _ = testFinishCounter
        closedWindows.append(ClosedWindow(window: window, testsFinishedBefore: testsFinished))
    }

    /// A closed window is freed only once the run loop has run, and only if
    /// no newer window has been made first: once one has, the closed window
    /// (with all its views) lives until the test run ends, and every window
    /// made after it is slower to make and lay out than the one before. So
    /// before making a window, run the run loop until the windows closed in
    /// earlier tests are gone. A window closed in the current test can't be
    /// freed until the test ends, because the test's autorelease pool still
    /// holds references to it, so it is left for the next test's first
    /// fixture. One a test still holds on to is given up on after a while
    /// rather than waited for forever.
    ///
    /// This runs as each test starts, before its setUp, as well as before
    /// each fixture is made. A setUp that changes a setting before making its
    /// fixture would otherwise reach a closed window that is not yet freed,
    /// through the notification the change posts, and put it in the new
    /// test's autorelease pool, where it would live until that test ended.
    fileprivate static func waitForClosedWindowsToBeFreed() {
        let finished = testsFinished
        let deadline = Date(timeIntervalSinceNow: 5)
        while closedWindows.contains(where: { $0.testsFinishedBefore < finished && $0.window != nil }) &&
                Date() < deadline {
            autoreleasepool {
                _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
            }
        }
        closedWindows.removeAll { $0.testsFinishedBefore < finished || $0.window == nil }
    }

    private func checkLayoutEngine(_ recorder: LayoutEngineTestSupport.BrokenConstraintRecorder) {
        let minSize = LayoutEngineTestSupport.constrainedMinSize(of: window)
        let maximumHeight = max(40, LayoutEngineTestSupport.titleBarHeight(of: window) + 1)
        if minSize.width > 20 || minSize.height > maximumHeight {
            let culprits = window.contentView.map {
                AutoresizingFloorAuditor.violations(in: $0, threshold: 1).joined(separator: "\n")
            } ?? ""
            XCTFail("With the layout engine engaged the window cannot shrink below \(NSStringFromSize(minSize))\n\(culprits)")
        }
        if !recorder.constraints.isEmpty {
            XCTFail("With the layout engine engaged it broke constraints:\n" + recorder.constraints.joined(separator: "\n"))
        }
    }

    private func makeSession(profile: [AnyHashable: Any]? = nil) -> PTYSession {
        guard let session = PTYSession(synthetic: false) else {
            it_fatalError("Could not create a session")
        }
        session.profile = profile ?? self.profile
        return session
    }

    /// The default profile changed to open a browser instead of a terminal.
    var browserProfile: [AnyHashable: Any] {
        var result = profile
        result[KEY_CUSTOM_COMMAND] = kProfilePreferenceCommandTypeBrowserValue
        return result
    }

    /// Adds a tab with one session and returns the session. Pass `profile` to
    /// use something other than the default profile, such as `browserProfile`.
    @discardableResult
    func addTab(profile: [AnyHashable: Any]? = nil) -> PTYSession {
        let session = makeSession(profile: profile)
        terminal.setupSession(session, with: nil)
        terminal.insert(session, at: Int32(terminal.numberOfTabs()))
        return session
    }

    /// Splits `target` and returns the new session, which goes after (right of or below) it.
    @discardableResult
    func split(_ target: PTYSession, vertically: Bool, profile: [AnyHashable: Any]? = nil) -> PTYSession {
        let session = makeSession(profile: profile)
        terminal.splitVertically(vertically,
                                 before: false,
                                 adding: session,
                                 targetSession: target,
                                 performSetup: true)
        return session
    }

    /// Adds a floating session to the current tab with the given frame in the tab's container,
    /// outline included. The float gets the largest grid that fits in it, keeping its top left.
    /// The active session is unchanged.
    @discardableResult
    func addFloat(frame: NSRect) -> PTYSession {
        guard let tab = terminal.currentTab() else {
            it_fatalError("No tab")
        }
        let session = makeSession()
        terminal.setupSession(session, with: nil)
        guard let pane = tab.installFloatingSession(session, outlineFrame: frame) else {
            it_fatalError("No pane")
        }
        FloatingPaneLayout.fit(pane, session: session, toOutlineFrame: frame)
        tab.didInstallFloatingPane(pane, session: session, activate: false)
        return session
    }

    /// The center of a view, in window coordinates.
    func center(of view: NSView) -> NSPoint {
        return view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
    }
}

/// Counts finished tests, so the fixture can tell a window closed in an
/// earlier test (which should be freed by now) from one closed in the
/// current test (which can't be freed until the test ends).
private final class TestFinishCounter: NSObject, XCTestObservation {
    func testCaseWillStart(_ testCase: XCTestCase) {
        TerminalWindowTestFixture.waitForClosedWindowsToBeFreed()
    }

    func testCaseDidFinish(_ testCase: XCTestCase) {
        TerminalWindowTestFixture.testsFinished += 1
    }
}
