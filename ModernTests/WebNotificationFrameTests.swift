//
//  WebNotificationFrameTests.swift
//  ModernTests
//
//  A web page in a browser may post notifications from an iframe as well as
//  from its main frame. Each frame keeps its own notifications, so the
//  answer to a permission request, a click on a notification and the user
//  dismissing a notification must each reach the frame that asked or
//  posted. An iframe from another origin gets no permission. Nothing is put
//  on screen: the browser's web view lives in a window that is never ordered
//  in, notifications are intercepted before they reach the user
//  notification center, and the parts of the notification controller that
//  find and reveal a session are tested without a window.
//

import UserNotifications
import WebKit
import XCTest
@testable import iTerm2SharedARC

final class WebNotificationFrameTests: XCTestCase {
    private var managers = [iTermBrowserManager]()
    // Holds the web view so that it has a window, as it does in a session.
    // The window is never ordered in.
    private var windows = [NSWindow]()
    private var requests = [UNNotificationRequest]()
    private var expectedRequest: XCTestExpectation?
    // Each element is one request to remove delivered notifications.
    private var removals = [[String]]()
    private var expectedRemoval: XCTestExpectation?

    // The origin of the test page, which is loaded from a string with this as
    // its base URL. The .invalid top-level domain never resolves, so any fetch
    // from it fails at once without using the network.
    private static let webPageOrigin = "https://web-notification-frames.invalid"

    override func tearDown() {
        iTermNotificationController.dismissalHandlerForTesting = nil
        iTermNotificationController.sessionRevealerForTesting = nil
        super.tearDown()
    }

    // MARK: - Helpers

    // Waits until the page's title becomes `title`.
    @MainActor
    private func waitForTitle(_ title: String,
                              in webView: WKWebView,
                              file: StaticString = #filePath,
                              line: UInt = #line) async {
        let done = expectation(description: "The page's title becomes \(title)")
        var fulfilled = false
        let observation = webView.observe(\.title, options: [.initial, .new]) { webView, _ in
            MainActor.assumeIsolated {
                if !fulfilled && webView.title == title {
                    fulfilled = true
                    done.fulfill()
                }
            }
        }
        await fulfillment(of: [done], timeout: 30)
        observation.invalidate()
        if webView.title != title {
            XCTFail("The page's title is \(webView.title ?? "nil"), not \(title)", file: file, line: line)
        }
    }

    // Grants notification permission to the test page's origin for the
    // in-memory browser user, and takes it back when the test ends.
    @MainActor
    private func grantPermission() async throws {
        try XCTSkipUnless(iTermBrowserGateway.browserAllowed(checkIfNo: true), "Browser plugin not installed")
        await iTermBrowserPermissionManager(user: .devNull).savePermissionDecision(origin: Self.webPageOrigin,
                                                                                   permissionType: .notification,
                                                                                   decision: .granted)
        addTeardownBlock { @MainActor in
            await iTermBrowserPermissionManager(user: .devNull).resetPermission(origin: Self.webPageOrigin,
                                                                                 permissionType: .notification)
        }
    }

    // A browser with an in-memory user, whose web view is in a window that is
    // never ordered in. Notification requests are recorded instead of posted.
    @MainActor
    private func makeBrowser() throws -> iTermBrowserManager {
        iTermBrowserNotificationHandler.notificationRequestInterceptorForTesting = { [weak self] request in
            self?.requests.append(request)
            self?.expectedRequest?.fulfill()
        }
        iTermBrowserNotificationHandler.notificationRemovalInterceptorForTesting = { [weak self] identifiers in
            self?.removals.append(identifiers)
            self?.expectedRemoval?.fulfill()
        }
        addTeardownBlock { @MainActor [weak self] in
            // Forget the notifications this test posted, without touching the
            // user notification center, so that no later test sees them.
            iTermBrowserNotificationHandler.notificationRemovalInterceptorForTesting = { _ in }
            iTermBrowserNotificationHandler.removeAllDeliveredWebNotifications()
            iTermBrowserNotificationHandler.notificationRemovalInterceptorForTesting = nil
            iTermBrowserNotificationHandler.frameDecisionRecorderForTesting = nil
            iTermBrowserNotificationHandler.notificationRequestInterceptorForTesting = nil
            self?.managers.removeAll()
            for window in self?.windows ?? [] {
                window.contentView = nil
            }
            self?.windows.removeAll()
        }
        let user = iTermBrowserUser.devNull
        let navigationState = iTermBrowserNavigationState()
        let sessionGuid = UUID().uuidString
        let model = try XCTUnwrap(ProfileModel.sharedInstance())
        let profileGuid = try XCTUnwrap(model.defaultBookmark()?[KEY_GUID] as? String)
        let manager = iTermBrowserManager(
            user: user,
            configuration: nil,
            sessionGuid: sessionGuid,
            historyController: iTermBrowserHistoryController(user: user,
                                                             sessionGuid: sessionGuid,
                                                             navigationState: navigationState),
            navigationState: navigationState,
            profileObserver: iTermProfilePreferenceObserver(guid: profileGuid, model: model),
            sharedStateProfileObserver: iTermProfilePreferenceObserver(guid: profileGuid, model: model),
            profileMutator: iTermProfilePreferenceMutator(model: model, guid: profileGuid),
            pointerController: PointerController())
        managers.append(manager)
        let frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        let window = NSWindow(contentRect: frame,
                              styleMask: [.borderless],
                              backing: .buffered,
                              defer: false)
        window.isReleasedWhenClosed = false
        manager.webView.frame = frame
        window.contentView = manager.webView
        windows.append(window)
        return manager
    }

    // Loads the test page into the browser's web view, replacing what it
    // shows, and waits for it to be ready.
    @MainActor
    private func loadTestPage(in webView: WKWebView) async throws {
        // The title is changed first so that waiting for the new page's title
        // cannot be satisfied by a page that was already loaded.
        _ = try? await webView.callAsyncJavaScript("document.title = 'reloading';", contentWorld: .page)
        let pageURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/WebNotificationFrames/web-notification-frames.html")
        let html = try String(contentsOf: pageURL, encoding: .utf8)
        webView.loadHTMLString(html, baseURL: try XCTUnwrap(URL(string: Self.webPageOrigin + "/")))
        await waitForTitle("waiting", in: webView)
    }

    // Adds the iframe, sandboxed or not, to the test page.
    @MainActor
    private func addFrame(sandboxed: Bool, to webView: WKWebView) async throws {
        let loaded = try await webView.callAsyncJavaScript("return await addFrame(sandboxed);",
                                                           arguments: ["sandboxed": sandboxed],
                                                           contentWorld: .page)
        XCTAssertEqual(loaded as? String, "loaded")
    }

    // Has the iframe ask for permission and post a notification, and returns
    // its reply: the notification's ID, or the permission if it was not
    // granted. A permission answer that never reaches the iframe would leave
    // it waiting forever, so the wait is bounded by the script.
    @MainActor
    private func askFrameToPost(_ webView: WKWebView) async throws -> String {
        let result = try await webView.callAsyncJavaScript("return await postNotificationFromFrameWithin(30000);",
                                                           contentWorld: .page)
        return try XCTUnwrap(result as? String)
    }

    // Has the iframe post a notification, waits for the request to reach the
    // user notification center, and returns it.
    @MainActor
    private func postFromFrame(_ webView: WKWebView) async throws -> UNNotificationRequest {
        let posted = expectation(description: "The iframe posts a notification")
        expectedRequest = posted
        let notificationID = try await askFrameToPost(webView)
        XCTAssertTrue(notificationID.hasPrefix("iterm_notification_"), notificationID)
        await fulfillment(of: [posted], timeout: 30)
        expectedRequest = nil
        XCTAssertEqual(requests.count, 1, "The iframe posts one notification")
        let request = try XCTUnwrap(requests.last)
        XCTAssertEqual(request.content.userInfo[iTermBrowserNotificationHandler.notificationIDUserInfoKey] as? String,
                       notificationID)
        return request
    }

    // A browser showing the test page with a same-origin iframe, with
    // permission granted to the page's origin.
    @MainActor
    private func makeBrowserShowingPageWithFrame() async throws -> iTermBrowserManager {
        try await grantPermission()
        let manager = try makeBrowser()
        try await loadTestPage(in: manager.webView)
        try await addFrame(sandboxed: false, to: manager.webView)
        return manager
    }

    private func notificationID(of request: UNNotificationRequest) throws -> String {
        return try XCTUnwrap(request.content.userInfo[iTermBrowserNotificationHandler.notificationIDUserInfoKey] as? String)
    }

    // MARK: - Frames

    // A same-origin iframe that asks for notification permission gets the
    // answer and posts a notification, with the category whose dismissals
    // are reported to the app.
    @MainActor
    func testAnIframeGetsPermissionAndPostsANotification() async throws {
        let manager = try await makeBrowserShowingPageWithFrame()
        let request = try await postFromFrame(manager.webView)
        XCTAssertEqual(request.content.categoryIdentifier, "iTermWebNotification")
    }

    // A click on a notification that an iframe posted runs the iframe's
    // onclick handler.
    @MainActor
    func testClickingAnIframesNotificationRunsTheIframesClickHandler() async throws {
        let manager = try await makeBrowserShowingPageWithFrame()
        let request = try await postFromFrame(manager.webView)
        let notificationID = try notificationID(of: request)

        manager.webNotificationWasClicked(id: notificationID)

        await waitForTitle("frame onclick \(notificationID)", in: manager.webView)
    }

    // The user dismissing a notification that an iframe posted runs the
    // iframe's onclose handler. The page also closes each notification by
    // itself 30 seconds after posting it, so the handler marks which of the
    // two closed it.
    @MainActor
    func testDismissingAnIframesNotificationRunsTheIframesCloseHandler() async throws {
        let manager = try await makeBrowserShowingPageWithFrame()
        let request = try await postFromFrame(manager.webView)
        let notificationID = try notificationID(of: request)

        manager.webNotificationWasDismissed(id: notificationID)

        await waitForTitle("frame onclose \(notificationID) before auto-close", in: manager.webView)
    }

    // An iframe whose origin differs from the page's, here a sandboxed frame
    // with an opaque origin, is denied notification permission without the
    // user being asked, and posts nothing.
    @MainActor
    func testACrossOriginIframeIsDeniedPermissionWithoutAsking() async throws {
        try await grantPermission()
        let manager = try makeBrowser()
        var decisions = [(String, Bool)]()
        iTermBrowserNotificationHandler.frameDecisionRecorderForTesting = { origin, mayUse in
            decisions.append((origin, mayUse))
        }
        try await loadTestPage(in: manager.webView)
        try await addFrame(sandboxed: true, to: manager.webView)

        let reply = try await askFrameToPost(manager.webView)

        XCTAssertEqual(reply, "permission denied")
        XCTAssertTrue(requests.isEmpty)
        // The app itself saw the request and refused it; the page script
        // did not merely fail to send it.
        XCTAssertEqual(decisions.count, 1)
        XCTAssertEqual(decisions.first?.1, false)
        XCTAssertNotEqual(decisions.first?.0, Self.webPageOrigin)
    }

    // Only the main frame and iframes with the top-level page's origin may use
    // notifications.
    @MainActor
    func testOnlyFramesWithThePagesOriginMayUseNotifications() throws {
        let pageURL = try XCTUnwrap(URL(string: "https://example.com/page"))
        XCTAssertTrue(iTermBrowserNotificationHandler.frameMayUseNotifications(frameOrigin: "https://other.example",
                                                                                isMainFrame: true,
                                                                                pageURL: pageURL))
        XCTAssertTrue(iTermBrowserNotificationHandler.frameMayUseNotifications(frameOrigin: "https://example.com",
                                                                                isMainFrame: false,
                                                                                pageURL: pageURL))
        XCTAssertFalse(iTermBrowserNotificationHandler.frameMayUseNotifications(frameOrigin: "https://other.example",
                                                                                 isMainFrame: false,
                                                                                 pageURL: pageURL))
        XCTAssertFalse(iTermBrowserNotificationHandler.frameMayUseNotifications(frameOrigin: "http://example.com",
                                                                                 isMainFrame: false,
                                                                                 pageURL: pageURL))
        XCTAssertFalse(iTermBrowserNotificationHandler.frameMayUseNotifications(frameOrigin: "https://example.com",
                                                                                 isMainFrame: false,
                                                                                 pageURL: nil))
        // An opaque origin, as normalizeOrigin gives it for an empty protocol
        // and host, matches no page.
        XCTAssertFalse(iTermBrowserNotificationHandler.frameMayUseNotifications(frameOrigin: "://",
                                                                                 isMainFrame: false,
                                                                                 pageURL: pageURL))
        // A default port written out is the same origin.
        XCTAssertTrue(iTermBrowserNotificationHandler.frameMayUseNotifications(
            frameOrigin: "https://example.com",
            isMainFrame: false,
            pageURL: try XCTUnwrap(URL(string: "https://example.com:443/"))))
        // Every file: frame in a file: page counts as same-origin.
        XCTAssertTrue(iTermBrowserNotificationHandler.frameMayUseNotifications(
            frameOrigin: "file://",
            isMainFrame: false,
            pageURL: try XCTUnwrap(URL(string: "file:///a"))))
        // A blob: page URL has no host of its own and matches no frame.
        XCTAssertFalse(iTermBrowserNotificationHandler.frameMayUseNotifications(
            frameOrigin: "https://example.com",
            isMainFrame: false,
            pageURL: try XCTUnwrap(URL(string: "blob:https://example.com/0d5a3e1c"))))
    }

    // MARK: - Notifications left in Notification Center

    // A notification still in Notification Center when its page navigates
    // away is removed, because nothing could handle a click on it.
    @MainActor
    func testNavigatingAwayRemovesThePagesDeliveredNotifications() async throws {
        let manager = try await makeBrowserShowingPageWithFrame()
        let notificationID = try notificationID(of: try await postFromFrame(manager.webView))
        XCTAssertEqual(removals, [])

        try await loadTestPage(in: manager.webView)

        XCTAssertEqual(removals, [[notificationID]])
    }

    // A notification still in Notification Center when its web view is torn
    // down is removed.
    @MainActor
    func testTearingDownTheWebViewRemovesThePagesDeliveredNotifications() async throws {
        let manager = try await makeBrowserShowingPageWithFrame()
        let notificationID = try notificationID(of: try await postFromFrame(manager.webView))

        manager.webViewWillBeTornDown()

        XCTAssertEqual(removals, [[notificationID]])
    }

    // A notification the user clicked has left Notification Center, so it is
    // not removed again when the web view is torn down.
    @MainActor
    func testAClickedNotificationIsNotRemovedAgain() async throws {
        let manager = try await makeBrowserShowingPageWithFrame()
        let notificationID = try notificationID(of: try await postFromFrame(manager.webView))
        manager.webNotificationWasClicked(id: notificationID)

        manager.webViewWillBeTornDown()

        XCTAssertEqual(removals, [])
    }

    // A notification that the page closed itself, as the page script does
    // for every notification after 30 seconds, has left Notification Center,
    // so it is not removed again when the app quits.
    @MainActor
    func testANotificationThePageClosedIsNotRemovedWhenQuitting() async throws {
        let manager = try await makeBrowserShowingPageWithFrame()
        let notificationID = try notificationID(of: try await postFromFrame(manager.webView))
        let closed = expectation(description: "The page's close reaches the app")
        expectedRemoval = closed
        _ = try await manager.webView.callAsyncJavaScript("closeNotificationInFrame();", contentWorld: .page)
        await fulfillment(of: [closed], timeout: 30)
        expectedRemoval = nil
        XCTAssertEqual(removals, [[notificationID]])

        iTermBrowserNotificationHandler.removeAllDeliveredWebNotifications()

        XCTAssertEqual(removals, [[notificationID]])
    }

    // One browser's main frame navigating removes only its own page's
    // notifications, not another browser's.
    @MainActor
    func testNavigatingOneBrowserLeavesAnotherBrowsersNotificationsAlone() async throws {
        let first = try await makeBrowserShowingPageWithFrame()
        _ = try await postFromFrame(first.webView)
        let second = try makeBrowser()
        try await loadTestPage(in: second.webView)
        try await addFrame(sandboxed: false, to: second.webView)
        requests.removeAll()
        let secondID = try notificationID(of: try await postFromFrame(second.webView))

        try await loadTestPage(in: second.webView)

        XCTAssertEqual(removals, [[secondID]])
    }

    // When the app quits, the web page notifications still in Notification
    // Center are removed, without needing their web views.
    @MainActor
    func testQuittingRemovesDeliveredWebNotifications() async throws {
        let manager = try await makeBrowserShowingPageWithFrame()
        let notificationID = try notificationID(of: try await postFromFrame(manager.webView))

        iTermBrowserNotificationHandler.removeAllDeliveredWebNotifications()

        XCTAssertEqual(removals, [[notificationID]])
    }

    // MARK: - The retrospective log

    // When telling a page its permission fails, the error is logged without
    // its details, which hold the page's URL.
    @MainActor
    func testAFailedPermissionUpdateDoesNotLogThePagesURL() async throws {
        XCTAssertFalse(gDebugLogging.boolValue)
        try await grantPermission()
        let manager = try makeBrowser()
        let marker = "private-\(UUID().uuidString)"
        // The notification script leaves challenge pages alone, so on this
        // page there is no handler to tell and the call fails.
        let url = try XCTUnwrap(URL(string: "https://challenges.cloudflare.com/?q=\(marker)"))
        manager.webView.loadHTMLString("<html><head><title>challenge</title></head></html>", baseURL: url)
        await waitForTitle("challenge", in: manager.webView)
        let handler = try XCTUnwrap(manager.notificationHandler)

        await handler.updatePermissionState(for: Self.webPageOrigin, webView: manager.webView)

        let log = iTermRetrospectiveLogString() ?? ""
        XCTAssertTrue(log.contains("Error updating permission state"), "The failure is still logged")
        XCTAssertFalse(log.contains(marker))
    }

    // When the main frame navigates, the frames of the old page are gone, so
    // the record of which frame posted each notification is dropped.
    @MainActor
    func testNavigatingTheMainFrameForgetsThePostingFrames() async throws {
        let manager = try await makeBrowserShowingPageWithFrame()
        _ = try await postFromFrame(manager.webView)
        let handler = try XCTUnwrap(manager.notificationHandler)
        XCTAssertEqual(handler.numberOfRecordedPostingFrames, 1)

        try await loadTestPage(in: manager.webView)

        XCTAssertEqual(handler.numberOfRecordedPostingFrames, 0)
    }

    // A page loaded from an origin that may already post notifications sees
    // Notification.permission as "granted" without asking again.
    @MainActor
    func testALoadedPageSeesAPermissionAlreadyGranted() async throws {
        try await grantPermission()
        let manager = try makeBrowser()
        try await loadTestPage(in: manager.webView)
        // The app reports the permission after the page finishes loading, so
        // the page waits for it, for at most ten seconds.
        let permission = try await manager.webView.callAsyncJavaScript("return await waitForGrantedPermission(10000);",
                                                                       contentWorld: .page)
        XCTAssertEqual(permission as? String, "granted")
    }

    // MARK: - The notification controller

    private var notificationController: iTermNotificationController {
        guard let controller = iTermNotificationController.sharedInstance() else {
            it_fatalError("No notification controller")
        }
        return controller
    }

    // A user info whose click posts a notification named `name` and whose
    // dismissal does nothing, so that a test can tell the two paths apart.
    private func callbackUserInfo(name: String) -> [AnyHashable: Any] {
        return ["CallbackNotificationName": name, "CallbackUserInfo": [String: Any]()]
    }

    // A dismissal goes to the dismissal path and not to the click path.
    @MainActor
    func testADismissalResponseGoesToTheDismissalPath() {
        let name = "WebNotificationFrameTests.\(UUID().uuidString)"
        var clicks = 0
        let observer = NotificationCenter.default.addObserver(forName: Notification.Name(name),
                                                              object: nil,
                                                              queue: nil) { _ in
            clicks += 1
        }
        defer {
            NotificationCenter.default.removeObserver(observer)
        }
        var dismissed = [[AnyHashable: Any]]()
        iTermNotificationController.dismissalHandlerForTesting = { userInfo in
            dismissed.append(userInfo)
        }

        notificationController.handleResponse(withActionIdentifier: UNNotificationDismissActionIdentifier,
                                              userInfo: callbackUserInfo(name: name))

        XCTAssertEqual(dismissed.count, 1)
        XCTAssertEqual(dismissed.first?["CallbackNotificationName"] as? String, name)
        XCTAssertEqual(clicks, 0)
    }

    // A click, or an action button, goes to the click path and not to the
    // dismissal path.
    @MainActor
    func testOtherResponsesGoToTheClickPath() {
        let name = "WebNotificationFrameTests.\(UUID().uuidString)"
        var clicks = 0
        let observer = NotificationCenter.default.addObserver(forName: Notification.Name(name),
                                                              object: nil,
                                                              queue: nil) { _ in
            clicks += 1
        }
        defer {
            NotificationCenter.default.removeObserver(observer)
        }
        var dismissals = 0
        iTermNotificationController.dismissalHandlerForTesting = { _ in
            dismissals += 1
        }

        notificationController.handleResponse(withActionIdentifier: UNNotificationDefaultActionIdentifier,
                                              userInfo: callbackUserInfo(name: name))
        notificationController.handleResponse(withActionIdentifier: "action",
                                              userInfo: callbackUserInfo(name: name))

        XCTAssertEqual(clicks, 2)
        XCTAssertEqual(dismissals, 0)
    }

    // The category of web page notifications is registered when the
    // notification controller is made, before any page posts, so that the
    // first notification's dismissal is reported too.
    func testTheWebNotificationCategoryIsRegisteredUpFront() {
        _ = notificationController
        XCTAssertTrue(iTermNotificationController.registeredCategoryIdentifiers.contains("iTermWebNotification"))
    }

    // A web page's notification whose session is gone is dismissed without
    // revealing anything.
    @MainActor
    func testDismissingANotificationWhoseSessionIsGoneRevealsNothing() {
        var revealed = [PTYSession]()
        iTermNotificationController.sessionRevealerForTesting = { session in
            revealed.append(session)
        }
        let userInfo: [AnyHashable: Any] = [
            iTermBrowserNotificationHandler.webNotificationUserInfoKey: true,
            iTermBrowserNotificationHandler.notificationIDUserInfoKey: "iterm_notification_test_1",
            iTermNotificationController.sessionStableIDUserInfoKey: UUID().uuidString
        ]
        XCTAssertNil(notificationController.session(forClickContext: userInfo))

        notificationController.handleResponse(withActionIdentifier: UNNotificationDismissActionIdentifier,
                                              userInfo: userInfo)

        XCTAssertTrue(revealed.isEmpty)
    }
}
