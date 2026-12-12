//
//  iTermNotificationControllerFocusTests.swift
//  ModernTests
//
//  A notification about a session is of no further use once the user is
//  looking at that session, so it must leave Notification Center when the
//  session gains focus where the user can see it, or closes. Notifications
//  about other sessions, and ones about no session, must stay.
//

import UserNotifications
import XCTest
@testable import iTerm2SharedARC

final class iTermNotificationControllerFocusTests: XCTestCase {
    private var fixture: TerminalWindowTestFixture?
    private var posted = [UNNotificationRequest]()
    // Each element is one call to remove notifications from Notification
    // Center, holding the identifiers it removes.
    private var removals = [Set<String>]()
    // Whether the user can see a session that receives focus. A test window
    // is key only while the test app is active, so the tests decide.
    private var visible = true
    private var sessionsWithNotificationsBefore = 0

    override func setUp() {
        super.setUp()
        sessionsWithNotificationsBefore = iTermNotificationController.numberOfSessionsWithNotificationsForTesting
        // Capture notifications about sessions instead of posting them.
        iTermNotificationController.sessionNotificationInterceptorForTesting = { [weak self] request in
            self?.posted.append(request)
        }
        // Capture removals instead of making them, so that the test never
        // touches Notification Center.
        iTermNotificationController.notificationRemoverForTesting = { [weak self] identifiers in
            self?.removals.append(Set(identifiers))
        }
        iTermNotificationController.sessionVisibilityForTesting = { [weak self] _ in
            self?.visible ?? false
        }
    }

    override func tearDown() {
        // Closing the fixture terminates its sessions, which removes their
        // notifications, so removals must still be captured then.
        fixture?.close()
        fixture = nil
        XCTAssertEqual(iTermNotificationController.numberOfSessionsWithNotificationsForTesting,
                       sessionsWithNotificationsBefore,
                       "Nothing is kept for sessions that are gone")
        iTermNotificationController.sessionNotificationInterceptorForTesting = nil
        iTermNotificationController.notificationRemoverForTesting = nil
        iTermNotificationController.sessionVisibilityForTesting = nil
        super.tearDown()
    }

    private var notificationController: iTermNotificationController {
        guard let controller = iTermNotificationController.sharedInstance() else {
            it_fatalError("No notification controller")
        }
        return controller
    }

    private func makeFixture() -> TerminalWindowTestFixture {
        let fixture = TerminalWindowTestFixture()
        self.fixture = fixture
        return fixture
    }

    // The window's current tab. Call it before adding tabs to get the first
    // tab.
    private func firstTab(_ fixture: TerminalWindowTestFixture) -> PTYTab {
        guard let tab = fixture.terminal.currentTab() else {
            it_fatalError("The fixture has no tab")
        }
        return tab
    }

    // The window's current session. Call it before adding tabs to get the
    // session of the first tab.
    private func firstSession(_ fixture: TerminalWindowTestFixture) -> PTYSession {
        guard let session = fixture.terminal.currentSession() else {
            it_fatalError("The fixture has no session")
        }
        return session
    }

    // The user info that a notification about the session carries.
    private func userInfo(for session: PTYSession) -> [AnyHashable: Any] {
        return notificationController.userInfo(forWindowIndex: session.screenWindowIndex(),
                                               tabIndex: session.screenTabIndex(),
                                               viewIndex: session.screenViewIndex())
    }

    // Posts a notification about the session the way a program in it does
    // and returns the identifier of the request.
    @discardableResult
    private func post(about session: PTYSession,
                      file: StaticString = #filePath,
                      line: UInt = #line) -> String {
        let countBefore = posted.count
        XCTAssertTrue(notificationController.notify("Title",
                                                    withDescription: "Body",
                                                    windowIndex: session.screenWindowIndex(),
                                                    tabIndex: session.screenTabIndex(),
                                                    viewIndex: session.screenViewIndex()),
                      file: file, line: line)
        XCTAssertEqual(posted.count, countBefore + 1, "One notification is posted",
                       file: file, line: line)
        return posted.last?.identifier ?? ""
    }

    // Moves the session out of focus and back, so that it gains focus however
    // it started out.
    private func focus(_ session: PTYSession) {
        session.setFocused(false)
        session.setFocused(true)
    }

    // Runs the test body with the advanced setting that controls removal set
    // to the given value, and restores the setting afterward.
    private func withRemovalSetting(_ enabled: Bool, _ body: () -> Void) {
        withAdvancedSetting("RemoveSessionNotificationsOnFocus", enabled, body)
    }

    // MARK: - Focus

    // Two notifications about one pane and one about another pane of the
    // same tab. Focusing the first pane removes exactly its two.
    func testFocusingASessionRemovesOnlyItsNotifications() {
        let fixture = makeFixture()
        let target = firstSession(fixture)
        let other = fixture.split(target, vertically: true)
        target.setFocused(false)
        let first = post(about: target)
        let second = post(about: target)
        post(about: other)

        target.setFocused(true)

        XCTAssertEqual(removals, [[first, second]],
                       "Focusing the session removes its notifications and no others")
    }

    // Once a session's notifications are removed there is nothing left to
    // remove, so focusing it again does not go to Notification Center.
    func testFocusingASessionAgainRemovesNothingMore() {
        let fixture = makeFixture()
        let session = firstSession(fixture)
        session.setFocused(false)
        let identifier = post(about: session)

        focus(session)
        focus(session)

        XCTAssertEqual(removals, [[identifier]], "Only the first focus removes anything")
    }

    // Focus changes all the time, so focusing a session that posted nothing
    // must not go to Notification Center.
    func testFocusingASessionWithoutNotificationsRemovesNothing() {
        let fixture = makeFixture()
        let first = firstSession(fixture)
        let other = fixture.addTab()
        post(about: other)

        focus(first)

        XCTAssertEqual(removals, [], "Nothing is removed")
    }

    // Losing focus is not a reason to remove anything.
    func testLosingFocusRemovesNothing() {
        let fixture = makeFixture()
        let session = firstSession(fixture)
        session.setFocused(true)
        post(about: session)

        session.setFocused(false)

        XCTAssertEqual(removals, [], "Nothing is removed")
    }

    // Selecting a tab focuses its session the way a click on the tab does,
    // which removes that session's notifications.
    func testSelectingATabRemovesItsSessionsNotifications() {
        let fixture = makeFixture()
        let tab = firstTab(fixture)
        let first = firstSession(fixture)
        let background = fixture.addTab()
        fixture.terminal.tabView()?.selectTabViewItem(tab.tabViewItem)
        XCTAssertTrue(fixture.terminal.currentSession() === first)
        let identifier = post(about: background)
        guard let backgroundTab = fixture.terminal.tabs().first(where: { $0.sessions().contains(background) }) else {
            XCTFail("No background tab")
            return
        }

        fixture.terminal.tabView()?.selectTabViewItem(backgroundTab.tabViewItem)

        XCTAssertTrue(fixture.terminal.currentSession() === background)
        XCTAssertEqual(removals, [[identifier]],
                       "Selecting the tab removes its session’s notification")
    }

    // A session can receive focus where the user cannot see it, as when a
    // script selects its tab in a window that is not key. Its notifications
    // stay until it receives focus again where the user can see it, which
    // happens without its focus changing when the window becomes key.
    func testFocusWhereTheUserCannotSeeTheSessionWaitsUntilTheyCan() {
        let fixture = makeFixture()
        let session = firstSession(fixture)
        session.setFocused(false)
        let identifier = post(about: session)
        visible = false

        session.setFocused(true)
        XCTAssertEqual(removals, [], "Nothing is removed while the user cannot see the session")

        visible = true
        session.setFocused(true)
        XCTAssertEqual(removals, [[identifier]],
                       "The notification is removed once the user can see the session")
    }

    // Without the test's visibility, the window decides. A window that is
    // not on screen is not key, so focus there removes nothing.
    func testFocusInAWindowThatIsNotKeyRemovesNothing() {
        iTermNotificationController.sessionVisibilityForTesting = nil
        let fixture = makeFixture()
        let session = firstSession(fixture)
        session.setFocused(false)
        post(about: session)
        fixture.window.orderOut(nil)
        XCTAssertFalse(fixture.window.isKeyWindow)

        session.setFocused(true)

        XCTAssertEqual(removals, [], "Nothing is removed")
    }

    // With the advanced setting off, focus leaves notifications alone.
    func testFocusingRemovesNothingWhenTheSettingIsOff() {
        withRemovalSetting(false) {
            let fixture = makeFixture()
            let session = firstSession(fixture)
            session.setFocused(false)
            post(about: session)

            session.setFocused(true)

            XCTAssertEqual(removals, [], "Nothing is removed")
        }
    }

    // A notification posted while the setting was off is still removed once
    // the setting is turned on.
    func testTurningTheSettingOnRemovesNotificationsPostedWhileItWasOff() {
        let fixture = makeFixture()
        let session = firstSession(fixture)
        session.setFocused(false)
        var identifier = ""
        withRemovalSetting(false) {
            identifier = post(about: session)
        }

        session.setFocused(true)

        XCTAssertEqual(removals, [[identifier]], "The notification is removed")
    }

    // MARK: - Close

    // Closing a session removes its notifications, because a click on one
    // could no longer find the session. That holds whether or not the user
    // can see the session.
    func testClosingASessionsTabRemovesItsNotifications() {
        let fixture = makeFixture()
        let closing = firstTab(fixture)
        let session = firstSession(fixture)
        let other = fixture.addTab()
        XCTAssertTrue(fixture.terminal.currentSession() === other)
        let identifier = post(about: session)
        post(about: other)
        visible = false

        fixture.terminal.close(closing)

        XCTAssertEqual(removals, [[identifier]],
                       "Closing the tab removes its session’s notification and no others")
    }

    // A notification posted while the session closes, as a Session Ended
    // trigger posts one, is one the user asked for, so it stays. Nothing is
    // kept for the closed session afterward, which tearDown checks.
    func testANotificationPostedAsTheSessionClosesStays() {
        let fixture = makeFixture()
        let closing = firstTab(fixture)
        let session = firstSession(fixture)
        fixture.addTab()
        let earlier = post(about: session)
        var postedAsItCloses = ""
        let observer = NotificationCenter.default.addObserver(forName: NSNotification.Name.iTermSessionWillTerminate,
                                                              object: session,
                                                              queue: nil) { [weak self] _ in
            postedAsItCloses = self?.post(about: session) ?? ""
        }
        defer {
            NotificationCenter.default.removeObserver(observer)
        }

        fixture.terminal.close(closing)

        XCTAssertFalse(postedAsItCloses.isEmpty, "A notification is posted as the session closes")
        XCTAssertEqual(removals, [[earlier]],
                       "Only the notification from before the close is removed")
    }

    // With the setting off, closing removes nothing, and nothing is kept for
    // the closed session, which tearDown checks.
    func testClosingWithTheSettingOffRemovesNothing() {
        withRemovalSetting(false) {
            let fixture = makeFixture()
            let closing = firstTab(fixture)
            let session = firstSession(fixture)
            fixture.addTab()
            post(about: session)

            fixture.terminal.close(closing)

            XCTAssertEqual(removals, [], "Nothing is removed")
        }
    }

    // MARK: - Notifications waiting to be posted

    // Posting waits to learn whether it is allowed. A notification whose
    // session gains focus or closes in the meantime is withdrawn, so that it
    // is never posted about a session the user already sees or that is gone.
    func testANotificationRemovedWhileWaitingToPostIsWithdrawn() {
        let fixture = makeFixture()
        let session = firstSession(fixture)
        session.setFocused(false)
        let identifier = iTermNotificationController.makeNotificationIdentifier()
        notificationController.recordNotification(identifier: identifier, userInfo: userInfo(for: session))

        session.setFocused(true)

        XCTAssertEqual(removals, [[identifier]])
        XCTAssertTrue(notificationController.notificationWasWithdrawn(identifier: identifier),
                      "The notification is withdrawn")
        XCTAssertFalse(notificationController.notificationWasWithdrawn(identifier: identifier),
                       "A withdrawal is reported once")
    }

    // A notification that was already posted when its session gains focus is
    // removed from Notification Center but was not withdrawn.
    func testANotificationPostedBeforeFocusIsNotWithdrawn() {
        let fixture = makeFixture()
        let session = firstSession(fixture)
        session.setFocused(false)
        let identifier = iTermNotificationController.makeNotificationIdentifier()
        notificationController.recordNotification(identifier: identifier, userInfo: userInfo(for: session))
        XCTAssertFalse(notificationController.notificationWasWithdrawn(identifier: identifier),
                       "Nothing has withdrawn the notification when it is posted")

        session.setFocused(true)

        XCTAssertEqual(removals, [[identifier]])
        XCTAssertFalse(notificationController.notificationWasWithdrawn(identifier: identifier),
                       "Removing a posted notification does not withdraw it")
    }

    // Removing one session's notifications must never remove another's, so
    // no two notifications share an identifier, however close together they
    // are posted.
    func testNotificationsPostedTogetherHaveDifferentIdentifiers() {
        let fixture = makeFixture()
        let session = firstSession(fixture)
        let identifiers = (0..<100).map { _ in post(about: session) }
        XCTAssertEqual(Set(identifiers).count, identifiers.count)
    }

    // MARK: - Notifications about no session

    // A notification posted without a window names no session, so neither
    // focus nor close removes it.
    func testNotificationWithoutAWindowIsNeverRemoved() {
        let fixture = makeFixture()
        let closing = firstTab(fixture)
        let session = firstSession(fixture)
        let other = fixture.addTab()
        notificationController.notify("Title", withDescription: "Body")
        XCTAssertEqual(posted.count, 1)

        focus(session)
        focus(other)
        fixture.terminal.close(closing)

        XCTAssertEqual(removals, [], "Nothing is removed")
    }
}
