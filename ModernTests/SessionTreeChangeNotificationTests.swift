//
//  SessionTreeChangeNotificationTests.swift
//  ModernTests
//
//  The Cockpit and the phone's session tree show tab titles and session subtitles, and
//  refresh when told they changed. A session no longer republishes its name when the
//  name is unchanged, so a tab title or subtitle that changes on its own must be
//  announced on its own.
//

import XCTest
@testable import iTerm2SharedARC

final class SessionTreeChangeNotificationTests: XCTestCase {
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

    /// Records the value `read` returns each time `name` is posted for `object`,
    /// runs `change`, and waits for `isApplied`. The deadline only keeps a broken
    /// test from hanging.
    private func valuesWhenAnnounced(_ name: Notification.Name,
                                     object: AnyObject,
                                     read: @escaping () -> String?,
                                     change: () -> Void,
                                     isApplied: () -> Bool) -> [String?] {
        var values = [String?]()
        let observer = NotificationCenter.default.addObserver(forName: name,
                                                              object: object,
                                                              queue: nil) { _ in
            values.append(read())
        }
        defer {
            NotificationCenter.default.removeObserver(observer)
        }
        change()
        let deadline = Date(timeIntervalSinceNow: 10)
        while !isApplied() && Date() < deadline {
            _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
        }
        XCTAssertTrue(isApplied(), "test setup: the change was applied")
        return values
    }

    func testTabTitleChangeIsAnnounced() {
        guard let tab = fixture.terminal.currentTab() else {
            XCTFail("no tab")
            return
        }
        let values = valuesWhenAnnounced(PTYTab.titleDidChangeNotification,
                                         object: tab,
                                         read: { tab.title },
                                         change: { tab.titleOverride = "renamed tab" },
                                         isApplied: { tab.title == "renamed tab" })
        XCTAssertTrue(values.contains("renamed tab"), "\(values)")
    }

    func testSubtitleChangeIsAnnounced() {
        guard let session = fixture.terminal.currentSession() else {
            XCTFail("no session")
            return
        }
        let values = valuesWhenAnnounced(PTYSession.subtitleDidChangeNotification,
                                         object: session,
                                         read: { session.subtitle },
                                         change: {
                                             session.perform(NSSelectorFromString("setSubtitleFormat:"),
                                                             with: "a new subtitle")
                                         },
                                         isApplied: { session.subtitle == "a new subtitle" })
        XCTAssertTrue(values.contains("a new subtitle"), "\(values)")
    }
}
