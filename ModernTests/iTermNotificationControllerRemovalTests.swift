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
        iTermNotificationController.sessionNotificationRemovalInterceptorForTesting = { [weak self] stableID in
            self?.removedStableIDs.append(stableID)
        }
        let savedOnClose = iTermAdvancedSettingsModel.removeNotificationsWhenSessionCloses()
        let savedOnFocus = iTermAdvancedSettingsModel.removeNotificationsWhenSessionGainsFocus()
        addTeardownBlock {
            iTermAdvancedSettingsModel.setRemoveNotificationsWhenSessionCloses(savedOnClose)
            iTermAdvancedSettingsModel.setRemoveNotificationsWhenSessionGainsFocus(savedOnFocus)
        }
    }

    override func tearDown() {
        iTermNotificationController.sessionNotificationInterceptorForTesting = nil
        iTermNotificationController.sessionNotificationRemovalInterceptorForTesting = nil
        fixture?.close()
        fixture = nil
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
                                                                              among: delivered),
                       ["mine-1", "mine-2"])
    }

    // MARK: - Closing a session

    func testClosingASessionRemovesItsNotifications() {
        iTermAdvancedSettingsModel.setRemoveNotificationsWhenSessionCloses(true)
        let fixture = makeFixture()
        let session = fixture.addTab()
        guard let tab = tab(of: session, in: fixture) else {
            XCTFail("No tab for the session")
            return
        }
        removedStableIDs.removeAll()
        fixture.terminal.close(tab)
        XCTAssertEqual(removedStableIDs, [session.stableID])
    }

    func testClosingASessionKeepsItsNotificationsWhenTurnedOff() {
        iTermAdvancedSettingsModel.setRemoveNotificationsWhenSessionCloses(false)
        let fixture = makeFixture()
        let session = fixture.addTab()
        guard let tab = tab(of: session, in: fixture) else {
            XCTFail("No tab for the session")
            return
        }
        removedStableIDs.removeAll()
        fixture.terminal.close(tab)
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
