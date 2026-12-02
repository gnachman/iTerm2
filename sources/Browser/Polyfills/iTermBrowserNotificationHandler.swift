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

    // When this is set, a notification request that a page would post is
    // handed to it instead of being added to the user notification center.
    // Tests set it so that they can inspect the request without putting
    // anything on screen. It is read only on the main actor. Nil by default.
    static var notificationRequestInterceptorForTesting: ((UNNotificationRequest) -> Void)?
    private let secret: String
    private let user: iTermBrowserUser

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
        let origin = message.frameInfo.securityOrigin
        Task {
            let originString = iTermBrowserPermissionManager.normalizeOrigin(from: origin)
            switch type {
            case "requestPermission":
                await handlePermissionRequest(webView: webView,
                                              messageDict: messageDict,
                                              originString: originString,
                                              sessionSecret: sessionSecret)
            case "show":
                if await !originIsPermitted(originString) {
                    DLog("Permission denied for \(originString)")
                    return
                }
                await handleShowNotification(messageDict,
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

    private func originIsPermitted(_ originString: String) async -> Bool {
        let disposition = await iTermBrowserPermissionManager(user: user).getPermissionDecision(for: .notification, origin: originString)
        return disposition == .granted
    }

    private func handlePermissionRequest(webView: iTermBrowserWebView,
                                         messageDict: [String: Any],
                                         originString: String,
                                         sessionSecret: String) async {
        guard let requestId = messageDict["requestId"] as? Int else {
            RLog("Missing requestId in permission request")
            return
        }
        
        let decision = await iTermBrowserPermissionManager(user: user).requestPermission(
            for: .notification,
            origin: originString
        )
        
        let permissionString = decision == .granted ? "granted" : "denied"
        
        // Send response back to JavaScript with session secret
        let jsCode = "window.iTermNotificationHandler.handlePermissionResponse('\(sessionSecret)', \(requestId), '\(permissionString)');"
        
        do {
            _ = try await webView.safelyEvaluateJavaScript(iife(jsCode), contentWorld: .page)
        } catch {
            RLog("Error sending permission response: \(error)")
        }
    }
    
    private func handleShowNotification(_ messageDict: [String: Any],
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
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [notificationId])
    }

    // MARK: - Notification Display

    private func showNotification(id: String,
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
        
        let request = UNNotificationRequest(
            identifier: id,
            content: content,
            trigger: nil // Show immediately
        )
        
        if let interceptor = Self.notificationRequestInterceptorForTesting {
            interceptor(request)
            return
        }
        let center = UNUserNotificationCenter.current()
        do {
            try await center.add(request)
            DLog("Showed notification for \(origin): \(title)")
        } catch {
            RLog("Failed to show notification: \(error)")
        }
    }
    
    // MARK: - Clicks

    // Tells the page in `webView` that the user clicked the notification
    // whose ID is `notificationID`. The page's script then runs the click
    // listeners and the onclick handler of that notification, if the page
    // still has it. The ID is passed as an argument, not written into the
    // script, because the page chose it.
    func notificationWasClicked(id notificationID: String, webView: iTermBrowserWebView) {
        DLog("Notification click for ID: \(notificationID)")
        webView.safelyCallAsyncJavaScript(
            "window.iTermNotificationHandler.handleNotificationClick(sessionSecret, notificationID);",
            arguments: ["sessionSecret": secret, "notificationID": notificationID],
            contentWorld: .page) { _, error in
                if let error {
                    RLog("Error sending notification click: \(error)")
                }
            }
    }

    // MARK: - Permission State Updates
    
    func updatePermissionState(for origin: String, webView: iTermBrowserWebView) async {
        let decision = await iTermBrowserPermissionManager(user: user).getPermissionDecision(
            for: .notification,
            origin: origin
        )
        
        let permissionString = decision == .granted ? "granted" : (decision == .denied ? "denied" : "default")
        let jsCode = "window.iTermNotificationHandler.setPermission('\(permissionString)');"

        do {
            _ = try await webView.safelyEvaluateJavaScript(iife(jsCode), contentWorld: .page)
        } catch {
            RLog("Error updating permission state: \(error)")
        }
    }
}
