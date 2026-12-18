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

    // When this is set, it is called with the handler and the type of each
    // message from a page as soon as the message arrives, before the handler
    // acts on it. Tests set it. It is read only on the main actor. Nil by
    // default.
    static var messageArrivalRecorderForTesting: ((iTermBrowserNotificationHandler, String) -> Void)?

    // The most notifications that one handler keeps a record of. When a page
    // posts one more, the oldest that the handler recorded is removed from
    // Notification Center and forgotten, so that a long-lived page that posts
    // many notifications does not make the records grow without limit. The
    // page script keeps the same limit for each frame.
    static let maximumNumberOfRecordedNotifications = 100

    // The identifiers of the notifications that web pages posted and that may
    // still be in Notification Center, across every browser. They are
    // removed when the app quits, so that a click on one cannot reach a page
    // in the next run of the app. An identifier leaves the set when its page
    // closes the notification, when the user clicks it, when its page goes
    // away, when its handler forgets it for having too many, and when the
    // app quits. A notification that the user clears in Notification Center
    // is not reported, so its identifier stays until one of those happens.
    // Every identifier in the set is also recorded by the handler of the
    // page that posted it, so the set holds at most
    // maximumNumberOfRecordedNotifications identifiers for each handler.
    private static var deliveredNotificationIDs = Set<String>()
    private static var terminationObserver: NSObjectProtocol?

    private let secret: String
    private let user: iTermBrowserUser

    // A notification that a page posted, as this handler records it.
    private struct PostedNotification {
        // The frame whose script posted the notification.
        var frame: WKFrameInfo
        // The position of the page's message among the show messages this
        // handler received. A smaller number means an older notification.
        var sequenceNumber: Int
    }

    // Maps the ID of each notification shown so far to the frame whose
    // script posted it. The script runs in every frame and each frame keeps
    // its own notifications, so a click must be passed to the frame that
    // posted the notification. An entry is removed when the page closes the
    // notification, when the user clicks it, when the page goes away, and
    // when it is the oldest of more than
    // maximumNumberOfRecordedNotifications.
    private var postingFrames = [String: PostedNotification]()

    // The sequence number that the next show message gets. Messages are
    // numbered as they arrive, because the work that each one starts can
    // finish in a different order.
    private var nextSequenceNumber = 0

    // The work started for the last show or close message. The work for the
    // next one waits for it to finish, so that the page's shows and closes
    // take effect in the order the page sent them, although each waits for
    // permission lookups that can finish in any order. Without this, a close
    // that the page sends right after a show could be acted on first and
    // leave the notification in Notification Center. Permission requests are
    // not ordered with them, because one can wait for the user to answer.
    private var lastShowOrCloseWork: Task<Void, Never>?

    // Counts the times forgetPostingFrames ran, that is, the pages that went
    // away. A show remembers the count when its message arrives and posts
    // nothing if the count has changed by the time it is acted on, because
    // its page is gone and nothing could handle a click on it.
    private var pagesGone = 0

    // Whether the page script reported that it installed itself in the main
    // frame's current document. The script leaves alone a page that looks
    // like a challenge, and such a page could define
    // window.iTermNotificationHandler itself, so the app passes the secret
    // to the main frame without being asked only when this is true. It is
    // cleared when the main frame commits a document, and the script of a
    // newly loaded document reports after that. A document shown again from
    // the back-forward cache runs no script and so leaves it false.
    private var mainFrameScriptInstalled = false

    init?(user: iTermBrowserUser) {
        guard let secret = String.makeSecureHexString() else {
            return nil
        }
        self.user = user
        self.secret = secret
    }

    var javascript: String {
        return iTermBrowserTemplateLoader.loadTemplate(
            named: "notification-bridge",
            type: "js",
            substitutions: [
                "SECRET": secret,
                "MAXIMUM_NOTIFICATIONS": String(Self.maximumNumberOfRecordedNotifications)
            ])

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
        if type == "scriptLoaded" {
            if message.frameInfo.isMainFrame {
                mainFrameScriptInstalled = messageDict["installed"] as? Bool == true
            }
            return
        }
        let frame = message.frameInfo
        let origin = frame.securityOrigin
        let pageURL = webView.url
        let sequenceNumber = nextSequenceNumber
        nextSequenceNumber += 1
        let pagesGoneWhenTheMessageArrived = pagesGone
        let isShowOrClose = type == "show" || type == "close"
        let previousWork = isShowOrClose ? lastShowOrCloseWork : nil
        let work = Task {
            await previousWork?.value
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
                                             sequenceNumber: sequenceNumber,
                                             pagesGone: pagesGoneWhenTheMessageArrived,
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
        if isShowOrClose {
            lastShowOrCloseWork = work
        }
        Self.messageArrivalRecorderForTesting?(self, type)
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
                                        sequenceNumber: Int,
                                        pagesGone: Int,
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
            sequenceNumber: sequenceNumber,
            pagesGone: pagesGone,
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

    // `pagesGone` is the value of the property of that name when the page's
    // message arrived.
    private func showNotification(id: String,
                                  frame: WKFrameInfo,
                                  sequenceNumber: Int,
                                  pagesGone: Int,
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
        
        if pagesGone != self.pagesGone {
            DLog("Not showing notification \(id) because its page went away")
            return
        }
        postingFrames[id] = PostedNotification(frame: frame, sequenceNumber: sequenceNumber)
        Self.deliveredNotificationIDs.insert(id)
        Self.removeDeliveredNotificationsWhenTheAppQuits()
        forgetOldestNotificationsBeyondTheLimit()
        if postingFrames[id] == nil {
            // This notification's message arrived before those of every
            // other notification still recorded, so it was the oldest and
            // has just been forgotten. Showing it now would leave in
            // Notification Center a notification that nothing records.
            DLog("Not showing notification \(id) because newer ones replaced it")
            return
        }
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
    // notification, if the frame still has it. A notification with no
    // recorded frame goes to the main frame. If the frame that posted it has
    // gone away, the call fails and nothing runs. The ID is passed as an
    // argument, not written into the script, because the page chose it.
    // The returned task finishes once the page has been told.
    @discardableResult
    func notificationWasClicked(id notificationID: String, webView: iTermBrowserWebView) -> Task<Void, Never> {
        DLog("Notification click for ID: \(notificationID)")
        let frame = postingFrames.removeValue(forKey: notificationID)?.frame
        // A clicked notification has left Notification Center.
        Self.deliveredNotificationIDs.remove(notificationID)
        if frame == nil && !mainFrameScriptInstalled {
            DLog("Not passing the click to a main frame where the page script did not install itself")
            return Task {}
        }
        return Task {
            do {
                _ = try await webView.safelyCallAsyncJavaScript(
                    "window.iTermNotificationHandler.handleNotificationClick(sessionSecret, notificationID);",
                    arguments: ["sessionSecret": secret, "notificationID": notificationID],
                    in: frame,
                    contentWorld: .page)
            } catch {
                // The error's user info can hold the frame's URL.
                RLog("Error sending a web notification click: \(redacted: error, or: (error as NSError).code)")
            }
        }
    }

    // While more than maximumNumberOfRecordedNotifications notifications are
    // recorded, removes the oldest from Notification Center and forgets it.
    private func forgetOldestNotificationsBeyondTheLimit() {
        while postingFrames.count > Self.maximumNumberOfRecordedNotifications {
            guard let oldest = postingFrames.min(by: { $0.value.sequenceNumber < $1.value.sequenceNumber })?.key else {
                return
            }
            DLog("Forgetting notification \(oldest) because its page posted too many")
            postingFrames.removeValue(forKey: oldest)
            Self.deliveredNotificationIDs.remove(oldest)
            Self.removeDeliveredNotifications(withIdentifiers: [oldest])
        }
    }

    // Forgets which frames posted the notifications shown so far and removes
    // those notifications from Notification Center. Called when the main
    // frame navigates or the web view is torn down, because every frame of
    // the old page is gone then and nothing could handle a click on them.
    // Forgets whether the page script installed itself in the main frame.
    // Called when the main frame commits a document.
    func forgetMainFrameScript() {
        mainFrameScriptInstalled = false
    }

    func forgetPostingFrames() {
        pagesGone += 1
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
        guard mainFrameScriptInstalled else {
            DLog("Not reporting the permission to a main frame where the page script did not install itself")
            return
        }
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
