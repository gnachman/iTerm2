//
//  iTermWindowOcclusionChangeMonitorTests.swift
//  ModernTests
//
//  Characterization tests for iTermWindowOcclusionChangeMonitor, which records
//  when the occlusion of the app's windows may last have changed and posts
//  iTermWindowOcclusionDidChange, at most about once a second. Windows call
//  -invalidateCachedOcclusion when their order changes, and the monitor also
//  observes window notifications on the default notification center and
//  active-space changes on NSWorkspace.shared.notificationCenter. The tests
//  make their own monitors, apart from the shared one, so that each starts
//  with no recorded change and no pending rate-limited post.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermWindowOcclusionChangeMonitorTests: XCTestCase {
    // The notification name the monitor posts, written out so that a change
    // to the exported constant's value is seen.
    private let didChangeName = Notification.Name("iTermWindowOcclusionDidChange")

    // Window notifications observed on NotificationCenter.default.
    private let observedNames: [Notification.Name] = [
        NSWindow.didMoveNotification,
        NSWindow.didResizeNotification,
        NSWindow.didMiniaturizeNotification,
        NSWindow.didDeminiaturizeNotification,
        NSWindow.willCloseNotification,
        NSWindow.didBecomeKeyNotification,
        NSWindow.didBecomeMainNotification,
    ]

    // Counts the posts of iTermWindowOcclusionDidChange made while `body`
    // runs, and checks that each post has no object.
    private func countDidChangePosts(during body: () -> Void) -> Int {
        var count = 0
        let token = NotificationCenter.default.addObserver(forName: didChangeName,
                                                           object: nil,
                                                           queue: nil) { notification in
            XCTAssertNil(notification.object)
            count += 1
        }
        body()
        NotificationCenter.default.removeObserver(token)
        return count
    }

    // A window that is never shown, used as the object of posted window
    // notifications so that other observers in the test host can tell the
    // notification is not about one of their windows.
    private func makeUnrelatedWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                              styleMask: [.borderless],
                              backing: .buffered,
                              defer: true)
        window.isReleasedWhenClosed = false
        return window
    }

    func testSharedInstanceIsAlwaysTheSameObject() {
        let first: AnyObject = iTermWindowOcclusionChangeMonitor.sharedInstance()
        let second: AnyObject = iTermWindowOcclusionChangeMonitor.sharedInstance()
        XCTAssertTrue(first === second)
        XCTAssertEqual(NSStringFromClass(type(of: first)), "iTermWindowOcclusionChangeMonitor")
    }

    func testNewMonitorHasRecordedNoChange() {
        let monitor = iTermWindowOcclusionChangeMonitor()
        XCTAssertEqual(monitor.timeOfLastOcclusionChange, 0)
    }

    func testInvalidateRecordsTheTimeAndPostsTheNotification() {
        XCTAssertEqual(iTermWindowOcclusionDidChange, "iTermWindowOcclusionDidChange")
        let monitor = iTermWindowOcclusionChangeMonitor()
        let before = Date.timeIntervalSinceReferenceDate
        let posts = countDidChangePosts {
            monitor.invalidateCachedOcclusion()
        }
        let after = Date.timeIntervalSinceReferenceDate
        XCTAssertEqual(posts, 1)
        XCTAssertGreaterThanOrEqual(monitor.timeOfLastOcclusionChange, before)
        XCTAssertLessThanOrEqual(monitor.timeOfLastOcclusionChange, after)
    }

    // The second call comes before the run loop has had a chance to run, so
    // the rate limit's interval cannot have passed: the time is recorded
    // again but the post waits.
    func testSecondInvalidateRightAwayRecordsTheTimeButDefersThePost() {
        let monitor = iTermWindowOcclusionChangeMonitor()
        monitor.invalidateCachedOcclusion()
        let firstTime = monitor.timeOfLastOcclusionChange
        let before = Date.timeIntervalSinceReferenceDate
        let posts = countDidChangePosts {
            monitor.invalidateCachedOcclusion()
        }
        let after = Date.timeIntervalSinceReferenceDate
        XCTAssertEqual(posts, 0)
        XCTAssertGreaterThanOrEqual(monitor.timeOfLastOcclusionChange, firstTime)
        XCTAssertGreaterThanOrEqual(monitor.timeOfLastOcclusionChange, before)
        XCTAssertLessThanOrEqual(monitor.timeOfLastOcclusionChange, after)
    }

    func testEachObservedNotificationOnTheDefaultCenterRecordsTheTime() {
        let window = makeUnrelatedWindow()
        for name in observedNames {
            let monitor = iTermWindowOcclusionChangeMonitor()
            let before = Date.timeIntervalSinceReferenceDate
            NotificationCenter.default.post(name: name, object: window)
            let after = Date.timeIntervalSinceReferenceDate
            XCTAssertGreaterThanOrEqual(monitor.timeOfLastOcclusionChange, before, name.rawValue)
            XCTAssertLessThanOrEqual(monitor.timeOfLastOcclusionChange, after, name.rawValue)
        }
    }

    func testActiveSpaceDidChangeOnWorkspaceCenterRecordsTheTime() {
        let monitor = iTermWindowOcclusionChangeMonitor()
        NotificationCenter.default.post(name: NSWorkspace.activeSpaceDidChangeNotification,
                                        object: nil)
        XCTAssertEqual(monitor.timeOfLastOcclusionChange, 0)

        // Detach the monitor from NotificationCenter.default so incidental
        // NSWindow notifications posted by the test host during a workspace
        // space change cannot mask a missing NSWorkspace.shared.notificationCenter
        // registration.
        NotificationCenter.default.removeObserver(monitor)

        let before = Date.timeIntervalSinceReferenceDate
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification,
                                                   object: nil)
        let after = Date.timeIntervalSinceReferenceDate
        XCTAssertGreaterThanOrEqual(monitor.timeOfLastOcclusionChange, before)
        XCTAssertLessThanOrEqual(monitor.timeOfLastOcclusionChange, after)
    }

    func testAnotherNotificationRecordsNothing() {
        let monitor = iTermWindowOcclusionChangeMonitor()
        NotificationCenter.default.post(name: Notification.Name("iTermWindowOcclusionChangeMonitorTestsUnrelated"),
                                        object: nil)
        XCTAssertEqual(monitor.timeOfLastOcclusionChange, 0)
    }

    // The notification handler is reached by its selector, as the
    // notification center calls it. A nil notification is tolerated.
    func testNotificationHandlerBySelectorRecordsTheTimeAndPosts() {
        let selector = NSSelectorFromString("invalidateCachedOcclusion:")
        for argument in [Notification(name: NSWindow.didMoveNotification) as NSNotification?, nil] {
            let monitor = iTermWindowOcclusionChangeMonitor()
            XCTAssertTrue(monitor.responds(to: selector))
            let before = Date.timeIntervalSinceReferenceDate
            let posts = countDidChangePosts {
                _ = monitor.perform(selector, with: argument)
            }
            let after = Date.timeIntervalSinceReferenceDate
            XCTAssertEqual(posts, 1)
            XCTAssertGreaterThanOrEqual(monitor.timeOfLastOcclusionChange, before)
            XCTAssertLessThanOrEqual(monitor.timeOfLastOcclusionChange, after)
        }
    }

    // A monitor with a post still waiting in its rate limit is freed when
    // its last reference goes, and the observed notifications posted after
    // that reach nothing of it.
    func testMonitorIsFreedAndLaterNotificationsAreHarmless() {
        weak var weakMonitor: iTermWindowOcclusionChangeMonitor?
        autoreleasepool {
            let monitor = iTermWindowOcclusionChangeMonitor()
            monitor.invalidateCachedOcclusion()
            monitor.invalidateCachedOcclusion()
            weakMonitor = monitor
        }
        XCTAssertNil(weakMonitor)
        let window = makeUnrelatedWindow()
        for name in observedNames {
            NotificationCenter.default.post(name: name, object: window)
        }
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification,
                                                   object: nil)
    }
}
