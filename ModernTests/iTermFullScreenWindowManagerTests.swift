//
//  iTermFullScreenWindowManagerTests.swift
//  iTerm2 ModernTests
//
//  iTermFullScreenWindowManager lets only one window at a time enter or exit full screen, because
//  AppKit misbehaves when several transitions run at once. It counts the transitions in progress
//  from the will and did full screen notifications AppKit posts, queues each request made while
//  one is running, and starts the next queued request, by sending toggleFullScreen: to its window,
//  when the last running transition finishes.
//
//  The tests use windows whose toggleFullScreen: records the call instead of starting a
//  transition, and whose style mask can claim full screen, so no window ever really enters full
//  screen and none is ever shown. They post the notifications AppKit would post, with the test
//  window as the object, always as many "did" notifications as "will" notifications, because the
//  app's own shared manager observes them too. Each test makes its own manager, except the test of
//  the shared instance.
//

import XCTest
@testable import iTerm2SharedARC

// Records the names of the windows sent toggleFullScreen:, in order.
private final class ToggleLog {
    var names: [String] = []
}

// A window that records toggleFullScreen: instead of starting a transition, and whose style mask
// includes the full screen flag while pretendsToBeFullScreen is true.
//
// toggleFullScreen: is added at run time, with its sender taken as a raw pointer that is never
// read, so that these tests could also run against the earlier Objective-C version of the manager.
// That version sent the message with a sender that was not an object, and a Swift override would
// have retained it and crashed.
private final class RecordingWindow: NSWindow {
    var name = ""
    var log: ToggleLog?
    var pretendsToBeFullScreen = false

    // Adds the recording toggleFullScreen: to this class once per process.
    static let installToggleRecorder: Void = {
        // SWIFT-MIGRATION-UNSAFE(system): the sender may not be an object, so it is taken as a raw pointer and never read.
        let block: @convention(block) (RecordingWindow, UnsafeRawPointer?) -> Void = { window, _ in
            window.log?.names.append(window.name)
        }
        let added = class_addMethod(RecordingWindow.self,
                                    #selector(NSWindow.toggleFullScreen(_:)),
                                    imp_implementationWithBlock(block),
                                    // SWIFT-MIGRATION-UNSAFE(system): class_addMethod takes the method's type encoding as a C string.
                                    "v@:@")
        it_assert(added, "RecordingWindow already implements toggleFullScreen:")
    }()

    override var styleMask: NSWindow.StyleMask {
        get {
            return pretendsToBeFullScreen ? super.styleMask.union(.fullScreen) : super.styleMask
        }
        set {
            super.styleMask = newValue
        }
    }
}

final class iTermFullScreenWindowManagerTests: XCTestCase {
    private var log = ToggleLog()
    private var windows: [RecordingWindow] = []

    override func setUp() {
        super.setUp()
        log = ToggleLog()
        windows = []
    }

    override func tearDown() {
        for window in windows {
            window.pretendsToBeFullScreen = false
            window.close()
        }
        windows = []
        super.tearDown()
    }

    // Makes a window that is never shown and is not released when closed. The test keeps it until
    // tearDown unless `keep` is false.
    private func makeWindow(_ name: String, fullScreen: Bool = false, keep: Bool = true) -> RecordingWindow {
        RecordingWindow.installToggleRecorder
        let window = RecordingWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                                     styleMask: [.titled],
                                     backing: .buffered,
                                     defer: true)
        window.isReleasedWhenClosed = false
        window.name = name
        window.log = log
        window.pretendsToBeFullScreen = fullScreen
        if keep {
            windows.append(window)
        }
        return window
    }

    private func post(_ name: Notification.Name, _ window: NSWindow) {
        NotificationCenter.default.post(name: name, object: window)
    }

    private func willEnter(_ window: NSWindow) {
        post(NSWindow.willEnterFullScreenNotification, window)
    }

    private func didEnter(_ window: NSWindow) {
        post(NSWindow.didEnterFullScreenNotification, window)
    }

    func testSharedInstanceIsOneObject() {
        let first: iTermFullScreenWindowManager = iTermFullScreenWindowManager.sharedInstance()
        let second: iTermFullScreenWindowManager = iTermFullScreenWindowManager.sharedInstance()
        XCTAssertTrue(first === second)
        XCTAssertTrue(first.isMember(of: iTermFullScreenWindowManager.self))
    }

    func testEnterStartsAtOnceWhenNothingIsTransitioning() {
        let manager = iTermFullScreenWindowManager()
        let a = makeWindow("a")
        manager.makeWindowEnterFullScreen(a)
        XCTAssertEqual(log.names, ["a"])
        XCTAssertEqual(manager.numberOfQueuedTransitions, 0)
    }

    func testExitStartsAtOnceForFullScreenWindow() {
        let manager = iTermFullScreenWindowManager()
        let a = makeWindow("a", fullScreen: true)
        manager.makeWindowExitFullScreen(a)
        XCTAssertEqual(log.names, ["a"])
        XCTAssertEqual(manager.numberOfQueuedTransitions, 0)
    }

    func testEnterOfWindowAlreadyInFullScreenQueuesNothing() {
        let manager = iTermFullScreenWindowManager()
        let running = makeWindow("running")
        let a = makeWindow("a", fullScreen: true)
        willEnter(running)
        manager.makeWindowEnterFullScreen(a)
        XCTAssertEqual(manager.numberOfQueuedTransitions, 0)
        didEnter(running)
        XCTAssertEqual(log.names, [])
    }

    func testExitOfWindowNotInFullScreenQueuesNothing() {
        let manager = iTermFullScreenWindowManager()
        let running = makeWindow("running")
        let a = makeWindow("a")
        willEnter(running)
        manager.makeWindowExitFullScreen(a)
        XCTAssertEqual(manager.numberOfQueuedTransitions, 0)
        didEnter(running)
        XCTAssertEqual(log.names, [])
    }

    func testWillNotificationHoldsRequestsUntilDidNotification() {
        let manager = iTermFullScreenWindowManager()
        let running = makeWindow("running")
        let a = makeWindow("a")
        willEnter(running)
        manager.makeWindowEnterFullScreen(a)
        XCTAssertEqual(log.names, [])
        XCTAssertEqual(manager.numberOfQueuedTransitions, 1)
        didEnter(running)
        XCTAssertEqual(log.names, ["a"])
        XCTAssertEqual(manager.numberOfQueuedTransitions, 0)
    }

    func testExitNotificationsAlsoHoldTheQueue() {
        let manager = iTermFullScreenWindowManager()
        let running = makeWindow("running", fullScreen: true)
        let a = makeWindow("a")
        post(NSWindow.willExitFullScreenNotification, running)
        manager.makeWindowEnterFullScreen(a)
        XCTAssertEqual(log.names, [])
        post(NSWindow.didExitFullScreenNotification, running)
        XCTAssertEqual(log.names, ["a"])
    }

    func testQueuedWindowsStartInRequestOrderOneAtATime() {
        let manager = iTermFullScreenWindowManager()
        let running = makeWindow("running")
        let a = makeWindow("a")
        let b = makeWindow("b", fullScreen: true)
        willEnter(running)
        manager.makeWindowEnterFullScreen(a)
        manager.makeWindowExitFullScreen(b)
        XCTAssertEqual(manager.numberOfQueuedTransitions, 2)
        didEnter(running)
        XCTAssertEqual(log.names, ["a"])
        XCTAssertEqual(manager.numberOfQueuedTransitions, 1)
        // AppKit would now run a's transition.
        willEnter(a)
        a.pretendsToBeFullScreen = true
        didEnter(a)
        XCTAssertEqual(log.names, ["a", "b"])
        XCTAssertEqual(manager.numberOfQueuedTransitions, 0)
    }

    func testTransitionWaitsForEveryRunningTransition() {
        let manager = iTermFullScreenWindowManager()
        let x = makeWindow("x")
        let y = makeWindow("y")
        let a = makeWindow("a")
        willEnter(x)
        willEnter(y)
        manager.makeWindowEnterFullScreen(a)
        didEnter(x)
        XCTAssertEqual(log.names, [])
        XCTAssertEqual(manager.numberOfQueuedTransitions, 1)
        didEnter(y)
        XCTAssertEqual(log.names, ["a"])
    }

    func testQueuedWindowAlreadyInRequestedStateIsSkipped() {
        let manager = iTermFullScreenWindowManager()
        let running = makeWindow("running")
        let a = makeWindow("a")
        let b = makeWindow("b")
        willEnter(running)
        manager.makeWindowEnterFullScreen(a)
        manager.makeWindowEnterFullScreen(b)
        // a reaches full screen some other way while its request waits.
        a.pretendsToBeFullScreen = true
        didEnter(running)
        XCTAssertEqual(log.names, ["b"])
        XCTAssertEqual(manager.numberOfQueuedTransitions, 0)
    }

    func testFreedWindowIsSkipped() {
        let manager = iTermFullScreenWindowManager()
        let running = makeWindow("running")
        let b = makeWindow("b")
        weak var weakA: RecordingWindow?
        willEnter(running)
        autoreleasepool {
            let a = makeWindow("a", keep: false)
            weakA = a
            manager.makeWindowEnterFullScreen(a)
        }
        manager.makeWindowEnterFullScreen(b)
        XCTAssertEqual(manager.numberOfQueuedTransitions, 2)
        didEnter(running)
        XCTAssertEqual(log.names, ["b"])
        XCTAssertEqual(manager.numberOfQueuedTransitions, 0)
        XCTAssertNil(weakA)
    }

    func testClosedWindowStillQueuedIsStillToggled() {
        let manager = iTermFullScreenWindowManager()
        let running = makeWindow("running")
        let a = makeWindow("a")
        willEnter(running)
        manager.makeWindowEnterFullScreen(a)
        // The manager does not observe windows closing, so a closed window that is still alive
        // keeps its place in the queue.
        a.close()
        didEnter(running)
        XCTAssertEqual(log.names, ["a"])
    }

    func testRepeatedRequestsForQueuedWindow() {
        let manager = iTermFullScreenWindowManager()
        let running = makeWindow("running")
        let a = makeWindow("a")
        willEnter(running)
        manager.makeWindowEnterFullScreen(a)
        XCTAssertEqual(manager.numberOfQueuedTransitions, 1)
        // A request to exit while a request to enter is queued leaves the queue as it is.
        manager.makeWindowExitFullScreen(a)
        XCTAssertEqual(manager.numberOfQueuedTransitions, 1)
        // A second request to enter removes the queued request to enter.
        manager.makeWindowEnterFullScreen(a)
        XCTAssertEqual(manager.numberOfQueuedTransitions, 0)
        didEnter(running)
        XCTAssertEqual(log.names, [])
    }

    func testRepeatedExitRequestRemovesQueuedExit() {
        let manager = iTermFullScreenWindowManager()
        let running = makeWindow("running")
        let a = makeWindow("a", fullScreen: true)
        willEnter(running)
        manager.makeWindowExitFullScreen(a)
        XCTAssertEqual(manager.numberOfQueuedTransitions, 1)
        // A request to enter while a request to exit is queued leaves the queue as it is.
        manager.makeWindowEnterFullScreen(a)
        XCTAssertEqual(manager.numberOfQueuedTransitions, 1)
        manager.makeWindowExitFullScreen(a)
        XCTAssertEqual(manager.numberOfQueuedTransitions, 0)
        didEnter(running)
        XCTAssertEqual(log.names, [])
    }

    func testNumberOfQueuedTransitionsCountsWaitingRequests() {
        let manager = iTermFullScreenWindowManager()
        let running = makeWindow("running")
        XCTAssertEqual(manager.numberOfQueuedTransitions, 0)
        willEnter(running)
        manager.makeWindowEnterFullScreen(makeWindow("a"))
        manager.makeWindowEnterFullScreen(makeWindow("b"))
        manager.makeWindowEnterFullScreen(makeWindow("c"))
        XCTAssertEqual(manager.numberOfQueuedTransitions, 3)
        // The first request starts and leaves the queue; the other two wait for its transition.
        didEnter(running)
        XCTAssertEqual(log.names, ["a"])
        XCTAssertEqual(manager.numberOfQueuedTransitions, 2)
    }

    func testRequestWithNilWindowIsQueuedAndDropped() {
        let manager = iTermFullScreenWindowManager()
        let running = makeWindow("running")
        willEnter(running)
        manager.makeWindowEnterFullScreen(nil)
        XCTAssertEqual(manager.numberOfQueuedTransitions, 1)
        didEnter(running)
        XCTAssertEqual(manager.numberOfQueuedTransitions, 0)
        XCTAssertEqual(log.names, [])
        // A request to exit with a nil window queues nothing, because nil is not in full screen.
        manager.makeWindowExitFullScreen(nil)
        XCTAssertEqual(manager.numberOfQueuedTransitions, 0)
    }
}
