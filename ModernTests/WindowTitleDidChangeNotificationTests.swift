//
//  WindowTitleDidChangeNotificationTests.swift
//  ModernTests
//
//  -[PseudoTerminal setWindowTitle:subtitle:] often sets the window's title a moment
//  later rather than at once: right after the window is made, and when titles come
//  quickly. The Cockpit shows the window's title and refreshes when told it changed,
//  so it must be told when the title actually lands, not only when it was asked for.
//

import XCTest
@testable import iTerm2SharedARC

final class WindowTitleDidChangeNotificationTests: XCTestCase {
    private var fixture: TerminalWindowTestFixture!

    override func setUp() {
        super.setUp()
        fixture = TerminalWindowTestFixture()
    }

    override func tearDown() {
        fixture.close()
        fixture = nil
        super.tearDown()
    }

    func testDeferredTitleIsAnnouncedOnceItIsSet() {
        let terminal = fixture.terminal
        var titlesWhenAnnounced = [String]()
        let observer = NotificationCenter.default.addObserver(
            forName: PseudoTerminal.windowTitleDidChangeNotification,
            object: terminal,
            queue: nil) { [weak terminal] _ in
                titlesWhenAnnounced.append(terminal?.window?.title ?? "")
            }
        defer {
            NotificationCenter.default.removeObserver(observer)
        }

        // The second title comes while the first is still pending, so it is
        // deferred whether or not the first was set at once.
        terminal.setWindowTitle("first title", subtitle: "")
        terminal.setWindowTitle("second title", subtitle: "")

        // Wait for the title itself, not the notification, so this stops when the
        // title lands even if nobody is told. The notification is posted in the same
        // turn, right after the title is set. The deadline only keeps a broken test
        // from hanging: the deferred title lands after
        // iTermWindowTitleChangeMinimumInterval.
        let deadline = Date(timeIntervalSinceNow: 10)
        while !fixture.window.title.contains("second title") && Date() < deadline {
            _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
        }
        XCTAssertTrue(fixture.window.title.contains("second title"),
                      "test setup: the deferred title was set")
        XCTAssertTrue(titlesWhenAnnounced.contains(where: { $0.contains("second title") }),
                      "observers must be told after the deferred title is set: \(titlesWhenAnnounced)")
    }
}
