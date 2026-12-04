//
//  iTermBrowserNotificationHandler.swift
//  iTerm2
//
//  Created by George Nachman on 6/22/25.
//

import Foundation
import UserNotifications
import Security
import WebKit

@MainActor
class iTermBrowserNotificationHandler {
    static let messageHandlerName = "iTermNotification"

    // The key in a notification's user info whose value is true when a web
    // page posted the notification.
    nonisolated static let webNotificationUserInfoKey = "webNotification"

    // The key in the user info of a notification that a web page posted
    // whose value is the ID that the page's script gave the notification.
    nonisolated static let notificationIDUserInfoKey = "webNotificationID"

    // The identifier of the category that notifications posted by web pages
    // belong to. The category asks the user notification center to report
    // the user dismissing a notification, so that the page can be told.
    nonisolated static let notificationCategoryIdentifier = "iTermWebNotification"

    nonisolated static var notificationCategory: UNNotificationCategory {
        return UNNotificationCategory(identifier: notificationCategoryIdentifier,
                                      actions: [],
                                      intentIdentifiers: [],
                                      options: [.customDismissAction])
    }

    // When this is set, a notification request that a page would post is
    // handed to it instead of being added to the user notification center.
    // Tests set it so that they can inspect the request without putting
    // anything on screen. It is read only on the main actor. Nil by default.
    static var notificationRequestInterceptorForTesting: ((UNNotificationRequest) -> Void)?

    // When this is set, the identifiers of delivered notifications that
    // would be removed from the user notification center are handed to it
    // instead. Tests set it. It is read only on the main actor. Nil by
    // default.
    static var notificationRemovalInterceptorForTesting: (([String]) -> Void)?

    // When this is set, each permission request is reported to it with the
    // origin of the frame that asked and whether that frame may use
    // notifications. Tests set it. It is read only on the main actor. Nil by
    // default.
    static var frameDecisionRecorderForTesting: ((String, Bool) -> Void)?

    // The identifiers of the notifications that web pages posted and that may
    // still be in Notification Center, across every browser. Their category
    // reports dismissals, so one left behind could make macOS launch the app
    // to report its dismissal. An identifier leaves the set when its page
    // closes the notification, when the user clicks or dismisses it, when
    // its page goes away and when the app quits.
    private static var deliveredNotificationIDs = Set<String>()
    private static var terminationObserver: NSObjectProtocol?

    private let secret: String
    private let user: iTermBrowserUser

    // Maps the ID of each notification shown so far to the frame whose
    // script posted it. The script runs in every frame and each frame keeps
    // its own notifications, so a click or a dismissal must be passed to the
    // frame that posted the notification. An entry is removed when the page
    // closes the notification or when the user clicks or dismisses it.
    private var postingFrames = [String: WKFrameInfo]()

    init?(user: iTermBrowserUser) {
        guard let secret = String.makeSecureHexString() else {
            return nil
        }
        self.user = user
        self.secret = secret
    }

    var javascript: String {
        return iTermBrowserTemplateLoader.loadTemplate(named: "notification-bridge",
                                                       type: "js",
                                                       substitutions: [ "SECRET": secret ])

    }

    // `sessionStableID` is the stable ID of the session that shows the web
    // view. A notification that the page posts carries it, so that a click on
    // the notification can find the session.
    func handleMessage(webView: iTermBrowserWebView,
                       message: WKScriptMessage,
                       sessionStableID: String?) {
        guard let messageDict = message.body as? [String: Any],
              let type = messageDict["type"] as? String,
              let sessionSecret = messageDict["sessionSecret"] as? String,
              sessionSecret == secret else {
            RLog("Invalid notification message format")
            return
        }
        let frame = message.frameInfo
        let origin = frame.securityOrigin
        let pageURL = webView.url
        Task {
            let originString = iTermBrowserPermissionManager.normalizeOrigin(from: origin)
            let frameMayUseNotifications = Self.frameMayUseNotifications(frameOrigin: originString,
                                                                         isMainFrame: frame.isMainFrame,
                                                                         pageURL: pageURL)
            switch type {
            case "requestPermission":
                Self.frameDecisionRecorderForTesting?(originString, frameMayUseNotifications)
                await handlePermissionRequest(webView: webView,
                                              frame: frame,
                                              frameMayUseNotifications: frameMayUseNotifications,
                                              messageDict: messageDict,
                                              originString: originString,
                                              sessionSecret: sessionSecret)
            case "show":
                if !frameMayUseNotifications {
                    DLog("Refusing a notification from a frame whose origin differs from the page's")
                    return
                }
                if await !originIsPermitted(originString) {
                    DLog("Permission denied for \(originString)")
                    return
                }
                await handleShowNotification(messageDict,
                                             frame: frame,
                                             originString: originString,
                                             sessionStableID: sessionStableID)
            case "close":
                if await !originIsPermitted(originString) {
                    DLog("Permission denied for \(originString)")
                    return
                }
                await handleCloseNotification(messageDict)
            default:
                RLog("Unknown notification message type: \(type)")
            }
        }
    }

    // Whether a frame whose origin is `frameOrigin` may ask for notification
    // permission and post notifications in a page whose top-level URL is
    // `pageURL`. The main frame always may. An iframe may only if its origin
    // is the top-level page's origin, as in other browsers, so a page cannot
    // lend its permission to content embedded from elsewhere, and embedded
    // content cannot ask for permission in the page's name. Origins are
    // compared as normalizeOrigin gives them, so every file: frame in a file:
    // page counts as same-origin, and a page URL without a host of its own,
    // such as a blob: URL, matches no frame.
    static func frameMayUseNotifications(frameOrigin: String,
                                         isMainFrame: Bool,
                                         pageURL: URL?) -> Bool {
        if isMainFrame {
            return true
        }
        guard let pageURL else {
            return false
        }
        return iTermBrowserPermissionManager.normalizeOrigin(from: pageURL) == frameOrigin
    }

    private func originIsPermitted(_ originString: String) async -> Bool {
        let disposition = await iTermBrowserPermissionManager(user: user).getPermissionDecision(for: .notification, origin: originString)
        return disposition == .granted
    }

    // Asks for permission on behalf of the frame `frame` and sends the answer
    // to that frame's script, which is the one waiting for it. A frame that
    // may not use notifications is answered "denied" without asking the user.
    private func handlePermissionRequest(webView: iTermBrowserWebView,
                                         frame: WKFrameInfo,
                                         frameMayUseNotifications: Bool,
                                         messageDict: [String: Any],
                                         originString: String,
                                         sessionSecret: String) async {
        guard let requestId = messageDict["requestId"] as? Int else {
            RLog("Missing requestId in permission request")
            return
        }
        
        let granted: Bool
        if frameMayUseNotifications {
            let decision = await iTermBrowserPermissionManager(user: user).requestPermission(
                for: .notification,
                origin: originString
            )
            granted = decision == .granted
        } else {
            DLog("Denying notification permission to a frame whose origin differs from the page's")
            granted = false
        }
        let permissionString = granted ? "granted" : "denied"
        
        // Send response back to JavaScript with session secret
        let jsCode = "window.iTermNotificationHandler.handlePermissionResponse('\(sessionSecret)', \(requestId), '\(permissionString)');"
        
        do {
            _ = try await webView.safelyEvaluateJavaScript(iife(jsCode), in: frame, contentWorld: .page)
        } catch {
            // The error's user info can hold the frame's URL.
            RLog("Error sending permission response: \(redacted: error, or: (error as NSError).code)")
        }
    }
    
    private func handleShowNotification(_ messageDict: [String: Any],
                                        frame: WKFrameInfo,
                                        originString: String,
                                        sessionStableID: String?) async {
        guard let notificationId = messageDict["id"] as? String,
              let title = messageDict["title"] as? String else {
            RLog("Missing required fields in show notification message")
            return
        }

        let body = messageDict["body"] as? String ?? ""
        let icon = messageDict["icon"] as? String

        await showNotification(
            id: notificationId,
            frame: frame,
            title: title,
            body: body,
            icon: icon,
            origin: originString,
            sessionStableID: sessionStableID)
    }
    
    private func handleCloseNotification(_ messageDict: [String: Any]) async {
        guard let notificationId = messageDict["id"] as? String else {
            RLog("Missing notification ID in close message")
            return
        }
        
        DLog("Notification close requested for ID: \(notificationId)")
        postingFrames.removeValue(forKey: notificationId)
        Self.deliveredNotificationIDs.remove(notificationId)
        Self.removeDeliveredNotifications(withIdentifiers: [notificationId])
    }

    // MARK: - Notification Display

    private func showNotification(id: String,
                                  frame: WKFrameInfo,
                                  title: String,
                                  body: String,
                                  icon: String?,
                                  origin: String,
                                  sessionStableID: String?) async {
        guard let decision = await iTermBrowserPermissionManager(user: user).getPermissionDecision(for: .notification, origin: origin),
              decision == .granted else {
            DLog("Notifications not allowed for origin: \(origin)")
            return
        }
        
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        
        // The user info marks the notification as a web page's, to tell it
        // apart from iTerm2's own notifications. It names the session that
        // shows the page, so that a click reveals the session, and the page's
        // ID for the notification, so that the click is passed to the page.
        var userInfo: [AnyHashable: Any] = [
            "origin": origin,
            Self.webNotificationUserInfoKey: true,
            Self.notificationIDUserInfoKey: id
        ]
        if let sessionStableID {
            userInfo[iTermNotificationController.sessionStableIDUserInfoKey] = sessionStableID
        }
        content.userInfo = userInfo
        content.categoryIdentifier = Self.notificationCategoryIdentifier
        
        let request = UNNotificationRequest(
            identifier: id,
            content: content,
            trigger: nil // Show immediately
        )
        
        postingFrames[id] = frame
        Self.deliveredNotificationIDs.insert(id)
        Self.removeDeliveredNotificationsWhenTheAppQuits()
        if let interceptor = Self.notificationRequestInterceptorForTesting {
            interceptor(request)
            return
        }
        let center = UNUserNotificationCenter.current()
        do {
            try await center.add(request)
            DLog("Showed notification for \(origin): \(title)")
        } catch {
            postingFrames.removeValue(forKey: id)
            Self.deliveredNotificationIDs.remove(id)
            RLog("Failed to show notification: \(error)")
        }
    }
    
    // MARK: - Clicks

    // Tells the page in `webView` that the user clicked the notification
    // whose ID is `notificationID`. The script of the frame that posted it
    // then runs the click listeners and the onclick handler of that
    // notification, if the frame still has it.
    func notificationWasClicked(id notificationID: String, webView: iTermBrowserWebView) {
        DLog("Notification click for ID: \(notificationID)")
        callScriptHandler("handleNotificationClick", notificationID: notificationID, webView: webView)
    }

    // Tells the page in `webView` that the user dismissed the notification
    // whose ID is `notificationID`. The script of the frame that posted it
    // then closes the notification, which runs its close listeners and its
    // onclose handler, if the frame still has it.
    func notificationWasDismissed(id notificationID: String, webView: iTermBrowserWebView) {
        DLog("Notification dismissal for ID: \(notificationID)")
        callScriptHandler("handleNotificationClose", notificationID: notificationID, webView: webView)
    }

    // Calls the method `method` of the page script's handler object with the
    // notification's ID, in the frame that posted the notification. A
    // notification with no recorded frame goes to the main frame. If the
    // frame that posted it has gone away, the call fails and nothing runs.
    // The ID is passed as an argument, not written into the script, because
    // the page chose it.
    private func callScriptHandler(_ method: String,
                                   notificationID: String,
                                   webView: iTermBrowserWebView) {
        let frame = postingFrames.removeValue(forKey: notificationID)
        // A clicked or dismissed notification has left Notification Center.
        Self.deliveredNotificationIDs.remove(notificationID)
        Task {
            do {
                _ = try await webView.safelyCallAsyncJavaScript(
                    "window.iTermNotificationHandler.\(method)(sessionSecret, notificationID);",
                    arguments: ["sessionSecret": secret, "notificationID": notificationID],
                    in: frame,
                    contentWorld: .page)
            } catch {
                // The error's user info can hold the frame's URL.
                RLog("Error calling \(method) for a web notification: \(redacted: error, or: (error as NSError).code)")
            }
        }
    }

    // Forgets which frames posted the notifications shown so far and removes
    // those notifications from Notification Center. Called when the main
    // frame navigates or the web view is torn down, because every frame of
    // the old page is gone then and nothing could handle a click on them.
    func forgetPostingFrames() {
        let identifiers = postingFrames.keys.sorted()
        postingFrames.removeAll()
        if !identifiers.isEmpty {
            Self.deliveredNotificationIDs.subtract(identifiers)
            Self.removeDeliveredNotifications(withIdentifiers: identifiers)
        }
    }

    // Removes every notification that a web page posted and that may still be
    // in Notification Center.
    static func removeAllDeliveredWebNotifications() {
        let identifiers = deliveredNotificationIDs.sorted()
        deliveredNotificationIDs.removeAll()
        if !identifiers.isEmpty {
            removeDeliveredNotifications(withIdentifiers: identifiers)
        }
    }

    private static func removeDeliveredNotifications(withIdentifiers identifiers: [String]) {
        if let interceptor = notificationRemovalInterceptorForTesting {
            interceptor(identifiers)
            return
        }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    // Arranges, once, for the web page notifications still in Notification
    // Center to be removed when the app quits.
    private static func removeDeliveredNotificationsWhenTheAppQuits() {
        guard terminationObserver == nil else {
            return
        }
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main) { _ in
                MainActor.assumeIsolated {
                    removeAllDeliveredWebNotifications()
                }
            }
    }

    // How many notifications have a recorded posting frame. Tests read it.
    var numberOfRecordedPostingFrames: Int {
        return postingFrames.count
    }

    // MARK: - Permission State Updates
    
    // Tells the main frame's script whether `origin` may post notifications,
    // so that Notification.permission reports a decision already made
    // without the page having to ask again.
    func updatePermissionState(for origin: String, webView: iTermBrowserWebView) async {
        let decision = await iTermBrowserPermissionManager(user: user).getPermissionDecision(
            for: .notification,
            origin: origin
        )
        
        let permissionString = decision == .granted ? "granted" : (decision == .denied ? "denied" : "default")
        // Every method of the page script's handler takes the session secret
        // first and ignores a call without it.
        let jsCode = "window.iTermNotificationHandler.setPermission('\(secret)', '\(permissionString)');"

        do {
            _ = try await webView.safelyEvaluateJavaScript(iife(jsCode), contentWorld: .page)
        } catch {
            // The error's user info can hold the page's URL.
            RLog("Error updating permission state: \(redacted: error, or: (error as NSError).code)")
        }
    }
}
