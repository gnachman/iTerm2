//
//  iTermNotificationController+Session.swift
//  iTerm2SharedARC
//
//  How a notification about a session names the session, how a click on
//  the notification finds it again, and how the session's notifications
//  leave Notification Center once it gains focus or closes.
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
    @objc static var sessionNotificationInterceptorForTesting: ((UNNotificationRequest) -> Void)?

    // When this is set, the identifiers of notifications to remove from
    // Notification Center are handed to it instead. Tests set it so that
    // they never touch Notification Center, which a development build shares
    // with the installed app. It is read only on the main thread. Nil by
    // default.
    @objc static var notificationRemoverForTesting: (([String]) -> Void)?

    // When this is set, it decides whether the user can see a session that
    // received focus, in place of -[PTYSession isVisibleToUser]. Tests set
    // it because whether a test window is key depends on whether the test
    // app is active. It is read only on the main thread. Nil by default.
    @objc static var sessionVisibilityForTesting: ((PTYSession) -> Bool)?

    // The identifiers of the notifications posted about each session that
    // may still be in Notification Center, keyed by the session's stable ID.
    // Identifiers are kept in memory rather than found by asking
    // Notification Center, because focus changes often and the question
    // would cost a round trip to another process each time. A notification
    // that the user dismissed stays here until its session gains focus or
    // closes, and removing it then does nothing. Used only on the main
    // thread.
    private static var identifiersByStableID = [String: Set<String>]()

    // The notifications that are waiting to learn whether posting is
    // allowed, which takes a round trip to another process. The value is
    // whether the notification was removed while it waited, in which case it
    // is not posted at all.
    private static var withdrawnByIdentifierAwaitingPost = [String: Bool]()

    // A new identifier for a notification request. Notification Center
    // replaces a notification that has the same identifier as a new one,
    // and removing one session's notifications must not remove another's,
    // so identifiers must never repeat.
    @objc static func makeNotificationIdentifier() -> String {
        return "iterm-notification-\(UUID().uuidString)"
    }

    // Remembers that a notification with this identifier and user info is
    // about to be posted, so that it can be removed when its session gains
    // focus or closes, including while it still waits to be posted. A
    // notification whose user info names no session is not remembered. Call
    // -notificationWithIdentifierWasWithdrawn: when it is ready to post.
    @objc(recordNotificationWithIdentifier:userInfo:)
    func recordNotification(identifier: String,
                            userInfo: [AnyHashable: Any]) {
        it_assert(Thread.isMainThread, "Notifications are recorded only on the main thread")
        guard let stableID = userInfo[Self.sessionStableIDUserInfoKey] as? String else {
            return
        }
        Self.identifiersByStableID[stableID, default: []].insert(identifier)
        Self.withdrawnByIdentifierAwaitingPost[identifier] = false
    }

    // Returns whether the notification with this identifier was removed
    // while it waited to be posted, in which case it must not be posted.
    // Call it exactly once for each recorded notification, when it is ready
    // to post or when it will not be posted after all.
    @objc(notificationWithIdentifierWasWithdrawn:)
    func notificationWasWithdrawn(identifier: String) -> Bool {
        it_assert(Thread.isMainThread, "Notifications are posted only on the main thread")
        return Self.withdrawnByIdentifierAwaitingPost.removeValue(forKey: identifier) ?? false
    }

    // Called each time the session receives focus, which can happen more
    // than once in a row: for example, a tab selected while its window is
    // not key receives focus again when the window becomes key. The
    // session's notifications are removed only when the user can see the
    // session, because a session can receive focus in a window the user is
    // not looking at, such as when a script selects its tab.
    @objc(sessionDidReceiveFocus:)
    func sessionDidReceiveFocus(_ session: PTYSession) {
        it_assert(Thread.isMainThread, "Focus is received only on the main thread")
        // Most sessions have no notifications, so check that before asking
        // whether the user can see the session.
        guard Self.identifiersByStableID[session.stableID] != nil else {
            return
        }
        let visible = Self.sessionVisibilityForTesting?(session) ?? session.isVisibleToUser
        guard visible else {
            return
        }
        removeNotifications(about: session)
    }

    // Called when the session starts to close, before anything it does as
    // it closes (such as a Session Ended trigger) can post. Its earlier
    // notifications are removed, because a click on one could no longer
    // find the session.
    @objc(sessionWillClose:)
    func sessionWillClose(_ session: PTYSession) {
        it_assert(Thread.isMainThread, "Sessions close only on the main thread")
        removeNotifications(about: session)
    }

    // Called when the session has closed. A notification posted as it
    // closed, which the user asked for with a trigger, stays in Notification
    // Center. The session's notifications are forgotten either way, so that
    // nothing is kept for a session that is gone.
    @objc(sessionDidClose:)
    func sessionDidClose(_ session: PTYSession) {
        it_assert(Thread.isMainThread, "Sessions close only on the main thread")
        Self.identifiersByStableID.removeValue(forKey: session.stableID)
    }

    // The number of sessions whose notifications are remembered. Tests use
    // it to check that nothing is kept for sessions that are gone.
    static var numberOfSessionsWithNotificationsForTesting: Int {
        return Self.identifiersByStableID.count
    }

    // Removes the notifications posted about the session from Notification
    // Center, and withdraws those still waiting to be posted. It does
    // nothing when no notification about the session was posted. Removal can
    // be turned off with an advanced setting, in which case the session's
    // notifications are still remembered, so that turning removal back on
    // removes them too.
    private func removeNotifications(about session: PTYSession) {
        guard iTermAdvancedSettingsModel.removeSessionNotificationsOnFocus() else {
            return
        }
        guard let identifiers = Self.identifiersByStableID.removeValue(forKey: session.stableID) else {
            return
        }
        DLog("Remove \(identifiers.count) notification(s) about \(session)")
        for identifier in identifiers where Self.withdrawnByIdentifierAwaitingPost[identifier] != nil {
            Self.withdrawnByIdentifierAwaitingPost[identifier] = true
        }
        let list = Array(identifiers)
        if let remover = Self.notificationRemoverForTesting {
            remover(list)
            return
        }
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: list)
        // A notification that is still being added is pending rather than
        // delivered.
        center.removePendingNotificationRequests(withIdentifiers: list)
    }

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
}
