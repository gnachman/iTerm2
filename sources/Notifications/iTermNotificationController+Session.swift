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

    // Every notification category the app has registered, by identifier.
    // Guarded by categoriesLock.
    private static var registeredCategories = [String: UNNotificationCategory]()
    private static let categoriesLock = NSLock()

    // Registers `category` with the user notification center, replacing a
    // registered category with the same identifier. The center's
    // setNotificationCategories replaces the whole set, so each registration
    // passes every category registered so far. May be called on any thread.
    @objc(registerNotificationCategory:)
    static func register(_ category: UNNotificationCategory) {
        categoriesLock.lock()
        defer {
            categoriesLock.unlock()
        }
        registeredCategories[category.identifier] = category
        UNUserNotificationCenter.current().setNotificationCategories(Set(registeredCategories.values))
    }

    // Registers the category that notifications posted by web pages belong
    // to, whose dismissals the user notification center reports.
    @objc
    static func registerWebNotificationCategory() {
        register(iTermBrowserNotificationHandler.notificationCategory)
    }

    // The identifiers of the registered categories. Tests read it.
    static var registeredCategoryIdentifiers: Set<String> {
        categoriesLock.lock()
        defer {
            categoriesLock.unlock()
        }
        return Set(registeredCategories.keys)
    }

    // When this is set, a dismissal of a notification hands the
    // notification's user info to it instead of telling a web page. Tests
    // set it, and it is read only on the main thread. Nil by default.
    @objc static var dismissalHandlerForTesting: (([AnyHashable: Any]) -> Void)?

    // Handles the user's response to a notification: a dismissal, which only
    // a category with the custom dismiss action reports, or a click or an
    // action button.
    @MainActor
    @objc(handleResponseWithActionIdentifier:userInfo:)
    func handleResponse(withActionIdentifier actionIdentifier: String,
                        userInfo: [AnyHashable: Any]) {
        if actionIdentifier == UNNotificationDismissActionIdentifier {
            notificationWasDismissed(userInfo)
        } else {
            notificationWasClicked(userInfo)
        }
    }

    // If a web page in a browser session posted the notification with this
    // user info, tells the page that the user dismissed it, so that the page
    // runs the notification's close handlers. Does nothing for any other
    // notification. A dismissal reveals no session.
    @MainActor
    @objc(notificationWasDismissed:)
    func notificationWasDismissed(_ userInfo: [AnyHashable: Any]) {
        if let handler = Self.dismissalHandlerForTesting {
            handler(userInfo)
            return
        }
        guard userInfo[iTermBrowserNotificationHandler.webNotificationUserInfoKey] as? Bool == true,
              let notificationID = userInfo[iTermBrowserNotificationHandler.notificationIDUserInfoKey] as? String else {
            return
        }
        guard let browserViewController = session(forClickContext: userInfo)?.view?.browserViewController else {
            DLog("No browser session for dismissed web notification \(notificationID)")
            return
        }
        browserViewController.webNotificationWasDismissed(id: notificationID)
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
