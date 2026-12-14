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
    private static let sessionEndedUserInfoKey = "SessionEnded"

    @objc(userInfoForTriggerWithSessionStableID:sessionEnded:)
    static func userInfoForTrigger(sessionStableID: String, sessionEnded: Bool) -> [AnyHashable: Any] {
        var info: [AnyHashable: Any] = [sessionStableIDUserInfoKey: sessionStableID]
        if sessionEnded {
            info[sessionEndedUserInfoKey] = true
        }
        return info
    }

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
    enum RemovalReason {
        case close
        case focus
    }

    static var sessionNotificationRemovalInterceptorForTesting: ((String, RemovalReason) -> Void)?

    // Web pages own their notifications. A Session Ended trigger can be
    // delivered before or after close cleanup, so keep its alert either way.
    static func identifiersOfNotifications(aboutSessionWithStableID stableID: String,
                                           reason: RemovalReason,
                                           among delivered: [(identifier: String, userInfo: [AnyHashable: Any])]) -> [String] {
        return delivered.filter { notification in
            let info = notification.userInfo
            return info[sessionStableIDUserInfoKey] as? String == stableID &&
                info[iTermBrowserNotificationHandler.webNotificationUserInfoKey] as? Bool != true &&
                (reason != .close || info[sessionEndedUserInfoKey] as? Bool != true)
        }.map(\.identifier)
    }

    func removeDeliveredNotifications(aboutSessionWithStableID stableID: String, reason: RemovalReason) {
        if let interceptor = Self.sessionNotificationRemovalInterceptorForTesting {
            it_assert(Thread.isMainThread, "The removal interceptor for testing is read only on the main thread")
            interceptor(stableID, reason)
            return
        }
        // Delayed hard stops can run after a fixture's interceptors are gone.
        guard !TestHostIsolation.isTestHost(environment: ProcessInfo.processInfo.environment) else {
            return
        }
        let center = UNUserNotificationCenter.current()
        center.getDeliveredNotifications { notifications in
            let delivered = notifications.map { notification in
                (identifier: notification.request.identifier,
                 userInfo: notification.request.content.userInfo)
            }
            let identifiers = Self.identifiersOfNotifications(aboutSessionWithStableID: stableID,
                                                              reason: reason,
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
    // A hard stop ends Undo Close. On quit, restored sessions can handle
    // clicks on the same notifications after relaunch.
    @objc func removeNotificationsBecauseSessionClosed() {
        guard iTermAdvancedSettingsModel.removeNotificationsWhenSessionCloses(),
              iTermController.sharedInstance()?.applicationIsQuitting == false else {
            return
        }
        iTermNotificationController.sharedInstance()?.removeDeliveredNotifications(aboutSessionWithStableID: stableID,
                                                                                   reason: .close)
    }

    // Called when the session gains keyboard focus. The user is looking at
    // it, so its notifications are removed if the user turned that on.
    @objc func removeNotificationsBecauseSessionGainedFocus() {
        guard iTermAdvancedSettingsModel.removeNotificationsWhenSessionGainsFocus(),
              iTermController.sharedInstance()?.applicationIsQuitting == false else {
            return
        }
        iTermNotificationController.sharedInstance()?.removeDeliveredNotifications(aboutSessionWithStableID: stableID,
                                                                                   reason: .focus)
    }
}
