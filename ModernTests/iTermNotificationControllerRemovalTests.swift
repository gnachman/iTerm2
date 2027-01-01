//
//  iTermNotificationControllerRemovalTests.swift
//  ModernTests
//
//  The notifications about a session are stacked together in Notification
//  Center, and are removed when the session closes or gains keyboard focus,
//  as the advanced settings for each say. Notifications that a web page
//  posted, and notifications about other sessions, stay.
//

import UserNotifications
import XCTest
@testable import iTerm2SharedARC

final class iTermNotificationControllerRemovalTests: XCTestCase {
    private var fixture: TerminalWindowTestFixture?
    private var posted = [UNNotificationContent]()
    private var removedStableIDs = [String]()

    override func setUp() {
        super.setUp()
        // Capture notifications about sessions instead of posting them.
        iTermNotificationController.sessionNotificationInterceptorForTesting = { [weak self] content in
            self?.posted.append(content)
        }
        // Record which sessions' notifications would be removed instead of
        // touching Notification Center.
        iTermNotificationController.sessionNotificationRemovalInterceptorForTesting = { [weak self] stableID, _ in
            self?.removedStableIDs.append(stableID)
        }
        let savedOnClose = iTermAdvancedSettingsModel.removeNotificationsWhenSessionCloses()
        let savedOnFocus = iTermAdvancedSettingsModel.removeNotificationsWhenSessionGainsFocus()
        iTermAdvancedSettingsModel.setRemoveNotificationsWhenSessionCloses(false)
        iTermAdvancedSettingsModel.setRemoveNotificationsWhenSessionGainsFocus(false)
        addTeardownBlock {
            iTermAdvancedSettingsModel.setRemoveNotificationsWhenSessionCloses(savedOnClose)
            iTermAdvancedSettingsModel.setRemoveNotificationsWhenSessionGainsFocus(savedOnFocus)
        }
    }

    override func tearDown() {
        fixture?.close()
        fixture = nil
        iTermNotificationController.sessionNotificationInterceptorForTesting = nil
        iTermNotificationController.sessionNotificationRemovalInterceptorForTesting = nil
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

    private func tab(of session: PTYSession, in fixture: TerminalWindowTestFixture) -> PTYTab? {
        return fixture.terminal.tabs().first { $0.sessions().contains(session) }
    }

    // MARK: - Thread identifier

    func testNotificationAboutASessionIsThreadedBySession() {
        let fixture = makeFixture()
        let session = fixture.addTab()
        XCTAssertTrue(notificationController.notify("Title",
                                                    withDescription: "Body",
                                                    windowIndex: session.screenWindowIndex(),
                                                    tabIndex: session.screenTabIndex(),
                                                    viewIndex: session.screenViewIndex()))
        guard let content = posted.first else {
            XCTFail("Nothing was posted")
            return
        }
        XCTAssertEqual(content.threadIdentifier, session.stableID)
    }

    func testThreadIdentifierIsNilWithoutASession() {
        XCTAssertNil(iTermNotificationController.threadIdentifier(forUserInfo: [:]))
    }

    // MARK: - Choosing what to remove

    func testOnlyTheSessionsOwnNotificationsAreChosen() {
        let key = iTermNotificationController.sessionStableIDUserInfoKey
        let webKey = iTermBrowserNotificationHandler.webNotificationUserInfoKey
        let delivered: [(identifier: String, userInfo: [AnyHashable: Any])] = [
            (identifier: "mine-1", userInfo: [key: "A"]),
            (identifier: "other", userInfo: [key: "B"]),
            (identifier: "web", userInfo: [key: "A", webKey: true]),
            (identifier: "no-session", userInfo: [:]),
            (identifier: "mine-2", userInfo: [key: "A"]),
        ]
        XCTAssertEqual(iTermNotificationController.identifiersOfNotifications(aboutSessionWithStableID: "A",
                                                                              reason: .close,
                                                                              among: delivered),
                       ["mine-1", "mine-2"])
    }

    // MARK: - Closing a session

    func testAutoCloseKeepsBothSessionEndedAlerts() throws {
        iTermAdvancedSettingsModel.setRemoveNotificationsWhenSessionCloses(true)
        let fixture = makeFixture()
        var profile = try XCTUnwrap(ProfileModel.sharedInstance().defaultBookmark())
        profile[KEY_UNDO_TIMEOUT] = 0
        profile[KEY_ARCHIVE] = false
        profile[KEY_BOOKMARK_USER_NOTIFICATIONS] = true
        profile[KEY_SEND_SESSION_ENDED_ALERT] = true
        profile[KEY_SESSION_END_ACTION] = iTermSessionEndAction.close.rawValue
        let triggerTitle = UUID().uuidString
        let trigger: [String: Any] = [
            "action": "GrowlTrigger",
            "matchType": iTermTriggerMatchType.eventSessionEnded.rawValue,
            "parameter": triggerTitle,
            "regex": ""
        ]
        profile[KEY_TRIGGERS] = [trigger]
        let session = fixture.addTab(profile: profile)
        // Model an established tab so auto-close doesn't ask about a short-lived command.
        session.setValue(Date.distantPast, forKey: "creationDate")
        fixture.addTab()
        session.sync()
        XCTAssertFalse(fixture.terminal.currentSession() === session)
        XCTAssertTrue(session.shouldPostUserNotification)
        XCTAssertEqual(session.endAction, .close)
        let stableID = session.stableID
        let cleanup = expectation(description: "Auto-close requests cleanup for the background tab")
        iTermNotificationController.sessionNotificationRemovalInterceptorForTesting = { id, reason in
            if id == stableID {
                XCTAssertEqual(reason, .close)
                cleanup.fulfill()
            }
        }
        posted.removeAll()
        // An ordinary trigger with identical text should be removed.
        session.triggerSideEffectPostUserNotification(withMessage: triggerTitle, sessionEnded: false)
        let earlier = try XCTUnwrap(posted.first)
        XCTAssertTrue(notificationController.session(forClickContext: earlier.userInfo) === session)
        posted.removeAll()

        // A fixture has no child process. Enter at the callback for EOF.
        session.perform(NSSelectorFromString("brokenPipe"))
        wait(for: [cleanup], timeout: 5)
        XCTAssertNil(tab(of: session, in: fixture))
        XCTAssertEqual(posted.count, 2)
        let builtIn = try XCTUnwrap(posted.first { $0.title != triggerTitle })
        let triggered = try XCTUnwrap(posted.first { $0.title == triggerTitle })
        let key = iTermNotificationController.sessionStableIDUserInfoKey
        XCTAssertNil(builtIn.userInfo[key])
        XCTAssertEqual(triggered.userInfo[key] as? String, stableID)
        XCTAssertEqual(triggered.threadIdentifier, stableID)

        // Model the two snapshots that getDeliveredNotifications can return.
        let beforeTrigger = [("earlier", earlier.userInfo), ("built-in", builtIn.userInfo)]
        let afterTrigger = beforeTrigger + [("trigger", triggered.userInfo)]
        XCTAssertEqual(iTermNotificationController.identifiersOfNotifications(
            aboutSessionWithStableID: stableID, reason: .close, among: beforeTrigger), ["earlier"])
        XCTAssertEqual(iTermNotificationController.identifiersOfNotifications(
            aboutSessionWithStableID: stableID, reason: .close, among: afterTrigger), ["earlier"])
        XCTAssertEqual(iTermNotificationController.identifiersOfNotifications(
            aboutSessionWithStableID: stableID, reason: .focus, among: afterTrigger), ["earlier", "trigger"])
    }

    private func addSession(in fixture: TerminalWindowTestFixture, undoTimeout: Int) throws -> PTYSession {
        var profile = try XCTUnwrap(ProfileModel.sharedInstance().defaultBookmark())
        profile[KEY_UNDO_TIMEOUT] = undoTimeout
        profile[KEY_ARCHIVE] = false
        return fixture.addTab(profile: profile)
    }

    func testClosingASessionRemovesItsNotificationsAfterUndoExpires() throws {
        iTermAdvancedSettingsModel.setRemoveNotificationsWhenSessionCloses(true)
        let fixture = makeFixture()
        let session = try addSession(in: fixture, undoTimeout: 3600)
        let tab = try XCTUnwrap(tab(of: session, in: fixture))
        let stableID = session.stableID
        let closed = expectation(forNotification: .iTermSessionWillTerminate, object: session)
        let cleanup = expectation(description: "Cleanup when the close becomes permanent")
        iTermNotificationController.sessionNotificationRemovalInterceptorForTesting = { [weak self] id, reason in
            if id == stableID {
                XCTAssertEqual(reason, .close)
                self?.removedStableIDs.append(id)
                cleanup.fulfill()
            }
        }
        fixture.terminal.close(tab)
        wait(for: [closed], timeout: 5)
        XCTAssertTrue(removedStableIDs.isEmpty, "Undo Close can restore this session")
        session.hardStop()
        wait(for: [cleanup], timeout: 5)
        XCTAssertEqual(removedStableIDs, [stableID])
    }

    func testClosingASessionKeepsItsNotificationsWhenTurnedOff() throws {
        iTermAdvancedSettingsModel.setRemoveNotificationsWhenSessionCloses(false)
        let fixture = makeFixture()
        let session = try addSession(in: fixture, undoTimeout: 0)
        let stopped = expectation(forNotification: .PTYSessionTerminated, object: session)
        fixture.terminal.close(try XCTUnwrap(tab(of: session, in: fixture)))
        wait(for: [stopped], timeout: 5)
        XCTAssertFalse(removedStableIDs.contains(session.stableID))
    }

    func testQuittingKeepsNotificationsForRestoredSessions() throws {
        iTermAdvancedSettingsModel.setRemoveNotificationsWhenSessionCloses(true)
        let fixture = makeFixture()
        let session = try addSession(in: fixture, undoTimeout: 0)
        let controller = try XCTUnwrap(iTermController.sharedInstance())
        let wasQuitting = controller.applicationIsQuitting
        defer { controller.applicationIsQuitting = wasQuitting }
        controller.applicationIsQuitting = true
        iTermAdvancedSettingsModel.setRemoveNotificationsWhenSessionGainsFocus(true)
        session.setFocused(false)
        session.setFocused(true)
        let stopped = expectation(forNotification: .PTYSessionTerminated, object: session)
        fixture.terminal.close(try XCTUnwrap(tab(of: session, in: fixture)))
        wait(for: [stopped], timeout: 5)
        XCTAssertFalse(removedStableIDs.contains(session.stableID))
    }

    // MARK: - Focusing a session

    func testGainingFocusRemovesTheSessionsNotifications() {
        iTermAdvancedSettingsModel.setRemoveNotificationsWhenSessionGainsFocus(true)
        let fixture = makeFixture()
        let session = fixture.addTab()
        session.setFocused(false)
        removedStableIDs.removeAll()
        session.setFocused(true)
        XCTAssertEqual(removedStableIDs, [session.stableID])
    }

    func testLosingFocusKeepsTheSessionsNotifications() {
        iTermAdvancedSettingsModel.setRemoveNotificationsWhenSessionGainsFocus(true)
        let fixture = makeFixture()
        let session = fixture.addTab()
        session.setFocused(true)
        removedStableIDs.removeAll()
        session.setFocused(false)
        XCTAssertEqual(removedStableIDs, [])
    }

    func testGainingFocusKeepsTheSessionsNotificationsWhenTurnedOff() {
        iTermAdvancedSettingsModel.setRemoveNotificationsWhenSessionGainsFocus(false)
        let fixture = makeFixture()
        let session = fixture.addTab()
        session.setFocused(false)
        removedStableIDs.removeAll()
        session.setFocused(true)
        XCTAssertEqual(removedStableIDs, [])
    }
}
