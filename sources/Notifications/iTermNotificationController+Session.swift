//
//  iTermNotificationController+Session.swift
//  iTerm2SharedARC
//
//  How a notification about a session names the session, and how a click on
//  the notification finds it again.
//

import Foundation
import UserNotifications

extension iTermNotificationController {
    // The key in a notification's user info whose value is the stable ID of
    // the session that the notification is about.
    static let sessionStableIDUserInfoKey = "SessionStableID"

    // When this is set, a notification about a session is handed to it
    // instead of being posted. Tests set it so that they can inspect what
    // would be posted without putting anything on screen. Nil by default.
    @objc static var sessionNotificationInterceptorForTesting: ((UNNotificationContent) -> Void)?

    // When this is set, a click on a notification hands the session it found
    // to this closure instead of revealing it, because revealing a session
    // activates the app. Tests set it, and it is read only on the main
    // thread. Nil by default.
    @objc static var sessionRevealerForTesting: ((PTYSession) -> Void)?

    // Reveals the session that a click on a notification found.
    @objc(revealSessionForNotificationClick:)
    func revealSessionForNotificationClick(_ session: PTYSession) {
        if let revealer = Self.sessionRevealerForTesting {
            it_assert(Thread.isMainThread, "The revealer for testing is read only on the main thread")
            revealer(session)
            return
        }
        session.reveal()
    }

    // The user info that a notification about the session at these indexes
    // carries. A notification names its session by stable ID, which stays the
    // same for the life of the session, even when its shell is restarted or
    // it moves to another window. Window and tab indexes shift whenever a
    // window or tab closes or tabs are reordered, so they are resolved to a
    // session when the notification is posted. The result is empty when
    // windowIndex is negative or no session is at the indexes.
    @objc(userInfoForWindowIndex:tabIndex:viewIndex:)
    func userInfo(forWindowIndex windowIndex: Int32,
                  tabIndex: Int32,
                  viewIndex: Int32) -> [AnyHashable: Any] {
        guard windowIndex >= 0, let controller = iTermController.sharedInstance() else {
            return [:]
        }
        guard windowIndex < controller.numberOfTerminals,
              let tabView = controller.terminal(at: windowIndex)?.tabView() else {
            DLog("No window at index \(windowIndex)")
            return [:]
        }
        guard tabIndex >= 0,
              Int(tabIndex) < tabView.numberOfTabViewItems,
              let tab = tabView.tabViewItem(at: Int(tabIndex)).identifier as? PTYTab else {
            DLog("No tab at index \(tabIndex)")
            return [:]
        }
        // -[PTYTab sessions] includes the panes that a maximized pane hides,
        // which can post notifications too.
        guard let session = tab.sessions().first(where: { $0.view?.viewId == viewIndex }) else {
            DLog("No session with view id \(viewIndex) in \(tab)")
            return [:]
        }
        return [Self.sessionStableIDUserInfoKey: session.stableID]
    }

    // If a web page in a browser session posted the notification with this
    // user info, passes the click to the page, which then runs the
    // notification's click handlers. Does nothing for any other notification.
    @MainActor
    @objc(passClickOnWebNotificationWithClickContext:toSession:)
    func passClickOnWebNotification(clickContext: [AnyHashable: Any], to session: PTYSession) {
        guard clickContext[iTermBrowserNotificationHandler.webNotificationUserInfoKey] as? Bool == true,
              let notificationID = clickContext[iTermBrowserNotificationHandler.notificationIDUserInfoKey] as? String else {
            return
        }
        guard let browserViewController = session.view?.browserViewController else {
            DLog("The session for web notification \(notificationID) has no browser")
            return
        }
        browserViewController.webNotificationWasClicked(id: notificationID)
    }

    // The session in a tab of a terminal window that a click on a
    // notification with this user info reveals, or nil if there is none.
    @objc(sessionForClickContext:)
    func session(forClickContext clickContext: [AnyHashable: Any]) -> PTYSession? {
        guard let stableID = clickContext[Self.sessionStableIDUserInfoKey] as? String,
              let terminals = iTermController.sharedInstance()?.terminals() else {
            return nil
        }
        for terminal in terminals {
            if let session = terminal.allSessions().first(where: { $0.stableID == stableID }) {
                return session
            }
        }
        return nil
    }

    // The thread identifier for a notification with this user info, so that
    // Notification Center stacks the notifications about one session
    // together. Nil when the notification is not about a session.
    @objc(threadIdentifierForUserInfo:)
    static func threadIdentifier(forUserInfo userInfo: [AnyHashable: Any]) -> String? {
        return userInfo[sessionStableIDUserInfoKey] as? String
    }
}

// MARK: - Removing notifications about a session

extension iTermNotificationController {
    // When this is set, a request to remove the notifications about a session
    // hands the session's stable ID to it instead of touching Notification
    // Center. Tests set it, and it is read only on the main thread. Nil by
    // default.
    @objc static var sessionNotificationRemovalInterceptorForTesting: ((String) -> Void)?

    // The identifiers of the notifications that iTerm2 posted about the
    // session with this stable ID, among delivered notifications given as
    // identifier and user info. Notifications that a web page in a browser
    // session posted are left out, because the page owns them and closes them
    // itself.
    static func identifiersOfNotifications(aboutSessionWithStableID stableID: String,
                                           among delivered: [(identifier: String, userInfo: [AnyHashable: Any])]) -> [String] {
        return delivered.filter { notification in
            notification.userInfo[sessionStableIDUserInfoKey] as? String == stableID &&
            notification.userInfo[iTermBrowserNotificationHandler.webNotificationUserInfoKey] as? Bool != true
        }.map(\.identifier)
    }

    // Removes from Notification Center the notifications that iTerm2 posted
    // about the session with this stable ID. Notification Center lists them
    // asynchronously, so they are gone shortly after this returns.
    @objc(removeDeliveredNotificationsAboutSessionWithStableID:)
    func removeDeliveredNotifications(aboutSessionWithStableID stableID: String) {
        if let interceptor = Self.sessionNotificationRemovalInterceptorForTesting {
            it_assert(Thread.isMainThread, "The removal interceptor for testing is read only on the main thread")
            interceptor(stableID)
            return
        }
        let center = UNUserNotificationCenter.current()
        center.getDeliveredNotifications { notifications in
            let delivered = notifications.map { notification in
                (identifier: notification.request.identifier,
                 userInfo: notification.request.content.userInfo)
            }
            let identifiers = Self.identifiersOfNotifications(aboutSessionWithStableID: stableID,
                                                              among: delivered)
            guard !identifiers.isEmpty else {
                return
            }
            DLog("Remove \(identifiers.count) notifications about session \(stableID)")
            center.removeDeliveredNotifications(withIdentifiers: identifiers)
        }
    }
}

extension PTYSession {
    // Called when the session closes. Its notifications can no longer lead
    // anywhere, so they are removed unless the user turned that off.
    @objc func removeNotificationsBecauseSessionClosed() {
        guard iTermAdvancedSettingsModel.removeNotificationsWhenSessionCloses() else {
            return
        }
        iTermNotificationController.sharedInstance()?.removeDeliveredNotifications(aboutSessionWithStableID: stableID)
    }

    // Called when the session gains keyboard focus. The user is looking at
    // it, so its notifications are removed if the user turned that on.
    @objc func removeNotificationsBecauseSessionGainedFocus() {
        guard iTermAdvancedSettingsModel.removeNotificationsWhenSessionGainsFocus() else {
            return
        }
        iTermNotificationController.sharedInstance()?.removeDeliveredNotifications(aboutSessionWithStableID: stableID)
    }
}
