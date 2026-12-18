//
//  iTermSetCurrentTerminalHelperTests.swift
//  ModernTests
//
//  Characterization tests for iTermSetCurrentTerminalHelper, which
//  iTermController uses to make a terminal current. The helper forwards
//  -setCurrentTerminal: to its weak delegate's -reallySetCurrentTerminal:
//  at once, except for a restoring, miniaturized window while the Dock's
//  “minimize windows into application icon” setting is on. Such a call is
//  retried on each later turn of the main queue until the window is no
//  longer miniaturized, the terminal is gone, or a newer call has been made.
//  The tests go through the Objective-C runtime, so they run unchanged
//  against a Swift class with the same runtime name. The terminals are
//  stand-ins that answer the two PseudoTerminal messages the helper sends,
//  restoringWindow and window.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

// Records each terminal it is asked to make current. It conforms to the
// delegate protocol at run time (see setUp), since the protocol is declared
// in a header that is not visible to Swift.
private final class RecordingSetCurrentTerminalDelegate: NSObject {
    var received: [AnyObject?] = []

    @objc(reallySetCurrentTerminal:)
    func reallySetCurrentTerminal(_ terminal: AnyObject?) {
        received.append(terminal)
    }
}

// Answers the messages the helper sends to a PseudoTerminal.
private final class FakeTerminal: NSObject {
    @objc var restoringWindow = false
    @objc var window: NSWindow?
}

// A window whose miniaturized state the test sets, without the window ever
// being put on screen.
private final class MiniaturizableWindow: NSWindow {
    var reportsMiniaturized = true

    override var isMiniaturized: Bool {
        return reportsMiniaturized
    }
}

final class iTermSetCurrentTerminalHelperTests: XCTestCase {
    private let unitClassName = "iTermSetCurrentTerminalHelper"
    private let protocolName = "iTermSetCurrentTerminalHelperDelegate"

    // The key the helper reads from the com.apple.dock defaults domain. It
    // holds the Dock's “Minimize windows into application icon” setting.
    private let dockSuiteName = "com.apple.dock"
    private let minimizeToApplicationKey = "minimize-to-application"

    override func setUp() {
        super.setUp()
        if let proto = NSProtocolFromString(protocolName) {
            class_addProtocol(RecordingSetCurrentTerminalDelegate.self, proto)
        }
    }

    override func tearDown() {
        // The registration domain lives only in this process. A registered
        // false reads the same as a key that was never set.
        UserDefaults(suiteName: dockSuiteName)?.register(defaults: [minimizeToApplicationKey: false])
        super.tearDown()
    }

    private func unitClass() throws -> AnyClass {
        return try XCTUnwrap(NSClassFromString(unitClassName))
    }

    private func makeHelper() throws -> NSObject {
        let cls = try XCTUnwrap(unitClass() as? NSObject.Type)
        return cls.init()
    }

    // The helper's header is not visible to Swift, so its methods are
    // reached by selector and its delegate property by key-value coding.
    private func makeCurrent(_ terminal: AnyObject?, with helper: NSObject) {
        _ = helper.perform(NSSelectorFromString("setCurrentTerminal:"), with: terminal)
    }

    private func setDelegate(_ delegate: AnyObject?, of helper: NSObject) {
        helper.setValue(delegate, forKey: "delegate")
    }

    private func currentDelegate(of helper: NSObject) -> AnyObject? {
        return helper.value(forKey: "delegate") as AnyObject?
    }

    private func encoding(_ cls: AnyClass, _ name: String) -> String? {
        guard let method = class_getInstanceMethod(cls, NSSelectorFromString(name)),
              let types = method_getTypeEncoding(method) else {
            return nil
        }
        return String(cString: types)
    }

    private func makeWindow() -> MiniaturizableWindow {
        return MiniaturizableWindow(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                                    styleMask: [.titled],
                                    backing: .buffered,
                                    defer: true)
    }

    // Sets the Dock setting as the helper sees it, through the registration
    // domain, which is in memory only and never written to disk. A value
    // stored in the Dock's own preferences takes precedence over it, so the
    // test is skipped on a machine where the setting has been stored with
    // the other value.
    private func setDockMinimizesToApplicationIcon(_ value: Bool) throws {
        let dock = try XCTUnwrap(UserDefaults(suiteName: dockSuiteName))
        dock.register(defaults: [minimizeToApplicationKey: value])
        try XCTSkipUnless(dock.bool(forKey: minimizeToApplicationKey) == value,
                          "The Dock's \(minimizeToApplicationKey) setting is stored on this machine and overrides the registered value")
    }

    // Runs every block already queued on the main queue. The main queue runs
    // blocks in the order they were added, so the block added here runs after
    // every block that was waiting before it.
    private func drainMainQueue() {
        let drained = expectation(description: "The main queue ran the blocks queued before this one")
        DispatchQueue.main.async {
            drained.fulfill()
        }
        wait(for: [drained], timeout: 60)
    }

    // MARK: - The runtime interface

    func testClassIsFoundByItsRuntimeNameWithItsSuperclass() throws {
        let cls: AnyClass = try unitClass()
        XCTAssertTrue(class_getSuperclass(cls) === NSObject.self)
    }

    func testSelectorsAndEncodings() throws {
        let cls: AnyClass = try unitClass()
        XCTAssertEqual(encoding(cls, "setCurrentTerminal:"), "v24@0:8@16")
        XCTAssertEqual(encoding(cls, "delegate"), "@16@0:8")
        XCTAssertEqual(encoding(cls, "setDelegate:"), "v24@0:8@16")
    }

    func testDelegatePropertyIsWeakAndNonatomic() throws {
        let cls: AnyClass = try unitClass()
        let property = try XCTUnwrap(class_getProperty(cls, "delegate"))
        let attributes = property_getAttributes(property).map { String(cString: $0) } ?? ""
        let parts = attributes.split(separator: ",").map(String.init)
        XCTAssertEqual(parts.first, "T@\"<iTermSetCurrentTerminalHelperDelegate>\"")
        XCTAssertTrue(parts.contains("W"), attributes)
        XCTAssertTrue(parts.contains("N"), attributes)
        XCTAssertFalse(parts.contains("R"), attributes)
    }

    // The protocol keeps its runtime name and its one required method, so
    // that iTermController can adopt it.
    func testDelegateProtocol() throws {
        let proto = try XCTUnwrap(NSProtocolFromString(protocolName))
        XCTAssertTrue(protocol_conformsToProtocol(proto, NSProtocolFromString("NSObject")))
        let selector = NSSelectorFromString("reallySetCurrentTerminal:")
        let description = protocol_getMethodDescription(proto, selector, true, true)
        XCTAssertEqual(description.name, selector)
        XCTAssertEqual(description.types.map { String(cString: $0) }, "v24@0:8@16")
    }

    func testControllerAdoptsTheDelegateProtocol() throws {
        let proto = try XCTUnwrap(NSProtocolFromString(protocolName))
        XCTAssertTrue(class_conformsToProtocol(iTermController.self, proto))
    }

    // MARK: - The delegate

    func testDelegateIsNotRetained() throws {
        let helper = try makeHelper()
        weak var weakDelegate: RecordingSetCurrentTerminalDelegate?
        try autoreleasepool {
            let delegate = RecordingSetCurrentTerminalDelegate()
            weakDelegate = delegate
            setDelegate(delegate, of: helper)
            let stored = try XCTUnwrap(currentDelegate(of: helper))
            XCTAssertTrue(stored === delegate)
        }
        XCTAssertNil(weakDelegate)
        XCTAssertNil(currentDelegate(of: helper))
    }

    // MARK: - Forwarding at once

    func testNilTerminalIsForwardedAtOnce() throws {
        let helper = try makeHelper()
        let delegate = RecordingSetCurrentTerminalDelegate()
        setDelegate(delegate, of: helper)
        makeCurrent(nil, with: helper)
        XCTAssertEqual(delegate.received.count, 1)
        XCTAssertNil(delegate.received.first ?? nil)
    }

    // A terminal that is not restoring is forwarded at once even when its
    // window is miniaturized and the Dock setting is on.
    func testTerminalThatIsNotRestoringIsForwardedAtOnce() throws {
        try setDockMinimizesToApplicationIcon(true)
        let helper = try makeHelper()
        let delegate = RecordingSetCurrentTerminalDelegate()
        setDelegate(delegate, of: helper)
        let terminal = FakeTerminal()
        terminal.window = makeWindow()
        makeCurrent(terminal, with: helper)
        XCTAssertEqual(delegate.received.count, 1)
        XCTAssertTrue((delegate.received.first ?? nil) === terminal)
    }

    // A restoring terminal is deferred only when its window is miniaturized.
    func testRestoringTerminalWithAWindowThatIsNotMiniaturizedIsForwardedAtOnce() throws {
        try setDockMinimizesToApplicationIcon(true)
        let helper = try makeHelper()
        let delegate = RecordingSetCurrentTerminalDelegate()
        setDelegate(delegate, of: helper)
        let terminal = FakeTerminal()
        terminal.restoringWindow = true
        let window = makeWindow()
        window.reportsMiniaturized = false
        terminal.window = window
        makeCurrent(terminal, with: helper)
        XCTAssertEqual(delegate.received.count, 1)
        XCTAssertTrue((delegate.received.first ?? nil) === terminal)
    }

    // A restoring terminal with no window is not miniaturized.
    func testRestoringTerminalWithNoWindowIsForwardedAtOnce() throws {
        try setDockMinimizesToApplicationIcon(true)
        let helper = try makeHelper()
        let delegate = RecordingSetCurrentTerminalDelegate()
        setDelegate(delegate, of: helper)
        let terminal = FakeTerminal()
        terminal.restoringWindow = true
        makeCurrent(terminal, with: helper)
        XCTAssertEqual(delegate.received.count, 1)
        XCTAssertTrue((delegate.received.first ?? nil) === terminal)
    }

    // With the Dock setting off, a restoring terminal whose window is
    // miniaturized is forwarded at once.
    func testRestoringMiniaturizedTerminalIsForwardedAtOnceWhenTheDockSettingIsOff() throws {
        try setDockMinimizesToApplicationIcon(false)
        let helper = try makeHelper()
        let delegate = RecordingSetCurrentTerminalDelegate()
        setDelegate(delegate, of: helper)
        let terminal = FakeTerminal()
        terminal.restoringWindow = true
        terminal.window = makeWindow()
        makeCurrent(terminal, with: helper)
        XCTAssertEqual(delegate.received.count, 1)
        XCTAssertTrue((delegate.received.first ?? nil) === terminal)
    }

    func testEachCallIsForwardedInOrder() throws {
        let helper = try makeHelper()
        let delegate = RecordingSetCurrentTerminalDelegate()
        setDelegate(delegate, of: helper)
        let first = FakeTerminal()
        let second = FakeTerminal()
        makeCurrent(first, with: helper)
        makeCurrent(nil, with: helper)
        makeCurrent(second, with: helper)
        XCTAssertEqual(delegate.received.count, 3)
        guard delegate.received.count == 3 else {
            return
        }
        XCTAssertTrue(delegate.received[0] === first)
        XCTAssertNil(delegate.received[1])
        XCTAssertTrue(delegate.received[2] === second)
    }

    // With no delegate, a call is dropped without a crash, both at once and
    // on a retry. The message has to go to an optional delegate.
    func testNoDelegateDoesNothing() throws {
        try setDockMinimizesToApplicationIcon(true)
        let helper = try makeHelper()
        makeCurrent(FakeTerminal(), with: helper)
        makeCurrent(nil, with: helper)

        let deferred = FakeTerminal()
        deferred.restoringWindow = true
        let window = makeWindow()
        deferred.window = window
        makeCurrent(deferred, with: helper)
        window.reportsMiniaturized = false
        drainMainQueue()
        XCTAssertNil(currentDelegate(of: helper))
    }

    // MARK: - Deferring and retrying

    // A restoring terminal whose window is miniaturized, with the Dock
    // setting on, is not forwarded while the window stays miniaturized, and
    // is forwarded on the first retry after the window is restored.
    func testRestoringMiniaturizedTerminalIsDeferredUntilItsWindowIsRestored() throws {
        try setDockMinimizesToApplicationIcon(true)
        let helper = try makeHelper()
        let delegate = RecordingSetCurrentTerminalDelegate()
        setDelegate(delegate, of: helper)
        let terminal = FakeTerminal()
        terminal.restoringWindow = true
        let window = makeWindow()
        terminal.window = window

        makeCurrent(terminal, with: helper)
        XCTAssertTrue(delegate.received.isEmpty)

        // Each retry that finds the window still miniaturized queues another.
        drainMainQueue()
        drainMainQueue()
        XCTAssertTrue(delegate.received.isEmpty)

        window.reportsMiniaturized = false
        drainMainQueue()
        XCTAssertEqual(delegate.received.count, 1)
        XCTAssertTrue((delegate.received.first ?? nil) === terminal)

        // Nothing more is queued once the terminal has been forwarded.
        drainMainQueue()
        XCTAssertEqual(delegate.received.count, 1)
    }

    // A newer call cancels the retry of a deferred one: the deferred
    // terminal is never forwarded, even after its window is restored.
    func testNewerCallCancelsTheRetryOfADeferredTerminal() throws {
        try setDockMinimizesToApplicationIcon(true)
        let helper = try makeHelper()
        let delegate = RecordingSetCurrentTerminalDelegate()
        setDelegate(delegate, of: helper)
        let deferred = FakeTerminal()
        deferred.restoringWindow = true
        let window = makeWindow()
        deferred.window = window
        let newer = FakeTerminal()

        makeCurrent(deferred, with: helper)
        makeCurrent(newer, with: helper)
        XCTAssertEqual(delegate.received.count, 1)
        XCTAssertTrue((delegate.received.first ?? nil) === newer)

        window.reportsMiniaturized = false
        drainMainQueue()
        drainMainQueue()
        XCTAssertEqual(delegate.received.count, 1)
        XCTAssertTrue((delegate.received.first ?? nil) === newer)
    }

    // A newer call with nil also cancels the retry.
    func testNewerCallWithNilCancelsTheRetryOfADeferredTerminal() throws {
        try setDockMinimizesToApplicationIcon(true)
        let helper = try makeHelper()
        let delegate = RecordingSetCurrentTerminalDelegate()
        setDelegate(delegate, of: helper)
        let deferred = FakeTerminal()
        deferred.restoringWindow = true
        let window = makeWindow()
        deferred.window = window

        makeCurrent(deferred, with: helper)
        makeCurrent(nil, with: helper)
        XCTAssertEqual(delegate.received.count, 1)
        XCTAssertNil(delegate.received.first ?? nil)

        window.reportsMiniaturized = false
        drainMainQueue()
        drainMainQueue()
        XCTAssertEqual(delegate.received.count, 1)
        XCTAssertNil(delegate.received.first ?? nil)
    }

    // The newer of two deferred terminals is the one forwarded when both
    // windows are restored.
    func testOnlyTheNewestDeferredTerminalIsForwarded() throws {
        try setDockMinimizesToApplicationIcon(true)
        let helper = try makeHelper()
        let delegate = RecordingSetCurrentTerminalDelegate()
        setDelegate(delegate, of: helper)
        let first = FakeTerminal()
        first.restoringWindow = true
        let firstWindow = makeWindow()
        first.window = firstWindow
        let second = FakeTerminal()
        second.restoringWindow = true
        let secondWindow = makeWindow()
        second.window = secondWindow

        makeCurrent(first, with: helper)
        makeCurrent(second, with: helper)
        XCTAssertTrue(delegate.received.isEmpty)

        firstWindow.reportsMiniaturized = false
        secondWindow.reportsMiniaturized = false
        drainMainQueue()
        drainMainQueue()
        XCTAssertEqual(delegate.received.count, 1)
        XCTAssertTrue((delegate.received.first ?? nil) === second)
    }

    // The retry holds the deferred terminal weakly. A terminal released
    // before its retry runs is not forwarded, not even as nil.
    func testRetryOfAReleasedTerminalForwardsNothing() throws {
        try setDockMinimizesToApplicationIcon(true)
        let helper = try makeHelper()
        let delegate = RecordingSetCurrentTerminalDelegate()
        setDelegate(delegate, of: helper)
        weak var weakTerminal: FakeTerminal?
        autoreleasepool {
            let terminal = FakeTerminal()
            terminal.restoringWindow = true
            terminal.window = makeWindow()
            weakTerminal = terminal
            makeCurrent(terminal, with: helper)
        }
        XCTAssertNil(weakTerminal)
        XCTAssertTrue(delegate.received.isEmpty)

        drainMainQueue()
        drainMainQueue()
        XCTAssertTrue(delegate.received.isEmpty)
    }

    // The retry holds the helper weakly. A helper released before its retry
    // runs forwards nothing to its former delegate.
    func testRetryAfterTheHelperIsReleasedForwardsNothing() throws {
        try setDockMinimizesToApplicationIcon(true)
        let delegate = RecordingSetCurrentTerminalDelegate()
        let terminal = FakeTerminal()
        terminal.restoringWindow = true
        let window = makeWindow()
        terminal.window = window
        weak var weakHelper: AnyObject?
        try autoreleasepool {
            let helper = try makeHelper()
            weakHelper = helper
            setDelegate(delegate, of: helper)
            makeCurrent(terminal, with: helper)
        }
        XCTAssertNil(weakHelper)
        XCTAssertTrue(delegate.received.isEmpty)

        window.reportsMiniaturized = false
        drainMainQueue()
        drainMainQueue()
        XCTAssertTrue(delegate.received.isEmpty)
    }

    // The retry forwards to the delegate the helper has when the retry
    // runs, not to the one it had when the call was deferred.
    func testRetryForwardsToTheDelegateCurrentWhenItRuns() throws {
        try setDockMinimizesToApplicationIcon(true)
        let helper = try makeHelper()
        let original = RecordingSetCurrentTerminalDelegate()
        let replacement = RecordingSetCurrentTerminalDelegate()
        setDelegate(original, of: helper)
        let terminal = FakeTerminal()
        terminal.restoringWindow = true
        let window = makeWindow()
        terminal.window = window

        makeCurrent(terminal, with: helper)
        setDelegate(replacement, of: helper)
        window.reportsMiniaturized = false
        drainMainQueue()
        XCTAssertTrue(original.received.isEmpty)
        XCTAssertEqual(replacement.received.count, 1)
        XCTAssertTrue((replacement.received.first ?? nil) === terminal)
    }
}
