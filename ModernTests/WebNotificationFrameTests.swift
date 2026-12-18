//
//  WebNotificationFrameTests.swift
//  ModernTests
//
//  A web page in a browser may post notifications from an iframe as well as
//  from its main frame. Each frame keeps its own notifications, so the
//  answer to a permission request and a click on a notification must each
//  reach the frame that asked or posted. An iframe from another origin gets
//  no permission. Nothing is put on screen: the browser's web view lives in
//  a window that is never ordered in, and notifications are intercepted
//  before they reach the user notification center. A page that replaces
//  built-in methods must not learn the secret that the app shares with its
//  notification and geolocation scripts in the page.
//

import CoreLocation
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
    // What reached the user notification center, in order: "show ID" for
    // each request and "remove ID" for each identifier removed.
    private var events = [String]()
    // The type of each message from a page that reached the notification
    // handler, in order, for the tests that record them.
    private var messageArrivals = [String]()

    // The origin of the test page, which is loaded from a string with this as
    // its base URL. The .invalid top-level domain never resolves, so any fetch
    // from it fails at once without using the network.
    private static let webPageOrigin = "https://web-notification-frames.invalid"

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
        try await savePermission(.granted)
    }

    // Records `decision` as the in-memory browser user's answer about
    // notifications from the test page's origin, and forgets it when the
    // test ends.
    @MainActor
    private func savePermission(_ decision: BrowserPermissionDecision) async throws {
        try XCTSkipUnless(iTermBrowserGateway.browserAllowed(checkIfNo: true), "Browser plugin not installed")
        await iTermBrowserPermissionManager(user: .devNull).savePermissionDecision(origin: Self.webPageOrigin,
                                                                                   permissionType: .notification,
                                                                                   decision: decision)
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
            self?.events.append("show " + request.identifier)
            self?.expectedRequest?.fulfill()
        }
        iTermBrowserNotificationHandler.notificationRemovalInterceptorForTesting = { [weak self] identifiers in
            self?.removals.append(identifiers)
            self?.events.append(contentsOf: identifiers.map { "remove " + $0 })
            self?.expectedRemoval?.fulfill()
        }
        addTeardownBlock { @MainActor [weak self] in
            // Forget the notifications this test posted, without touching the
            // user notification center, so that no later test sees them.
            iTermBrowserNotificationHandler.notificationRemovalInterceptorForTesting = { _ in }
            iTermBrowserNotificationHandler.removeAllDeliveredWebNotifications()
            iTermBrowserNotificationHandler.notificationRemovalInterceptorForTesting = nil
            iTermBrowserNotificationHandler.frameDecisionRecorderForTesting = nil
            iTermBrowserNotificationHandler.messageArrivalRecorderForTesting = nil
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

    // Loads the test page, or the page named `name` in the same folder, into
    // the browser's web view, replacing what it shows, and waits for it to be
    // ready.
    @MainActor
    private func loadTestPage(named name: String = "web-notification-frames.html",
                              query: String = "",
                              in webView: WKWebView) async throws {
        // The title is changed first so that waiting for the new page's title
        // cannot be satisfied by a page that was already loaded.
        _ = try? await webView.callAsyncJavaScript("document.title = 'reloading';", contentWorld: .page)
        let pageURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/WebNotificationFrames")
            .appendingPathComponent(name)
        let html = try String(contentsOf: pageURL, encoding: .utf8)
        webView.loadHTMLString(html, baseURL: try XCTUnwrap(URL(string: Self.webPageOrigin + "/" + query)))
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
    // answer and posts a notification.
    @MainActor
    func testAnIframeGetsPermissionAndPostsANotification() async throws {
        let manager = try await makeBrowserShowingPageWithFrame()
        _ = try await postFromFrame(manager.webView)
    }

    // A web page's notification belongs to no category, so it uses the
    // default category, which never asks macOS to report the user dismissing
    // it. A category with the custom dismiss action would make macOS launch
    // the app to report the dismissal of a notification that outlived the
    // app, for example after a crash.
    @MainActor
    func testAWebNotificationDoesNotAskForDismissalResponses() async throws {
        let manager = try await makeBrowserShowingPageWithFrame()
        let request = try await postFromFrame(manager.webView)
        XCTAssertEqual(request.content.categoryIdentifier, "")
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

    // An iframe that closes its own notification by calling close() gets the
    // notification's close event, and the notification is removed from
    // Notification Center. The iframe's onclose handler records whether it
    // ran within 25 seconds of posting, so that the test fails if the page
    // script ever closes the notification by itself after a delay instead
    // of when the test asks.
    @MainActor
    func testAnIframeClosingItsNotificationRunsTheIframesCloseHandler() async throws {
        let manager = try await makeBrowserShowingPageWithFrame()
        let request = try await postFromFrame(manager.webView)
        let notificationID = try notificationID(of: request)
        let removed = expectation(description: "The page's close reaches the app")
        expectedRemoval = removed

        _ = try await manager.webView.callAsyncJavaScript("closeNotificationInFrame();", contentWorld: .page)

        await waitForTitle("frame onclose \(notificationID) before auto-close", in: manager.webView)
        await fulfillment(of: [removed], timeout: 30)
        expectedRemoval = nil
        XCTAssertEqual(removals, [[notificationID]])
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

    // A notification that the page closed itself has left Notification
    // Center, so it is not removed again when the app quits.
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

    // A notification stays in Notification Center until the page closes it,
    // the user clicks or clears it, or its page goes away: no timer in the
    // page script closes it. The iframe's page makes every timer that the
    // page script starts run at once, so a timer that would close the
    // notification after a delay closes it before the iframe replies.
    @MainActor
    func testNoTimerClosesANotification() async throws {
        let manager = try await makeBrowserShowingPageWithFrame()
        let posted = expectation(description: "The iframe posts a notification")
        expectedRequest = posted

        let reply = try await manager.webView.callAsyncJavaScript("return await postNotificationAndRunItsTimersFromFrame();",
                                                                  contentWorld: .page)

        await fulfillment(of: [posted], timeout: 30)
        expectedRequest = nil
        let notificationID = try notificationID(of: try XCTUnwrap(requests.last))
        XCTAssertEqual(reply as? String, "\(notificationID) open")
        XCTAssertEqual(removals, [])
    }

    // A page that keeps posting notifications without closing them does not
    // make the app's records grow without limit. Once a page has 100
    // notifications that may still be in Notification Center, posting
    // another removes the oldest from Notification Center, and the page
    // script forgets it too, so that the page closing it later asks the app
    // for nothing.
    @MainActor
    func testPostingMoreThanTheLimitRemovesTheOldestNotification() async throws {
        let limit = 100
        let manager = try await makeBrowserShowingPageWithFrame()
        let posted = expectation(description: "The iframe posts every notification")
        posted.expectedFulfillmentCount = limit + 1
        expectedRequest = posted

        let reply = try await manager.webView.callAsyncJavaScript("return await postNotificationsFromFrame(count);",
                                                                  arguments: ["count": limit + 1],
                                                                  contentWorld: .page)

        await fulfillment(of: [posted], timeout: 60)
        expectedRequest = nil
        let ids = try XCTUnwrap(reply as? String).components(separatedBy: " ")
        XCTAssertEqual(ids.count, limit + 1)
        // The app may finish handling the page's messages in a different
        // order from the one they were sent in.
        XCTAssertEqual(Set(try requests.map { try notificationID(of: $0) }), Set(ids))
        XCTAssertEqual(removals, [[ids[0]]])
        let handler = try XCTUnwrap(manager.notificationHandler)
        XCTAssertEqual(handler.numberOfRecordedPostingFrames, limit)

        // Closing the forgotten notification sends nothing to the app.
        // Closing the newest one does. A close of the oldest would be sent
        // first and take the same path through the app, so it would arrive
        // before the newest one's removal.
        let removed = expectation(description: "The page's close of the newest notification reaches the app")
        expectedRemoval = removed
        _ = try await manager.webView.callAsyncJavaScript("closeNotificationAtIndexInFrame(0); closeNotificationAtIndexInFrame(last);",
                                                          arguments: ["last": limit],
                                                          contentWorld: .page)
        await fulfillment(of: [removed], timeout: 30)
        expectedRemoval = nil
        XCTAssertEqual(removals, [[ids[0]], [ids[limit]]])
        XCTAssertEqual(handler.numberOfRecordedPostingFrames, limit - 1)
    }

    // A page that posts two notifications with the same tag at once sends
    // the app a show for the first, a close for the first and a show for the
    // second, in that order. The app acts on them in that order, so the first
    // is removed after it is shown and only the second is left in
    // Notification Center.
    @MainActor
    func testANotificationReplacedByTagAtOnceIsRemovedAfterItIsShown() async throws {
        let manager = try await makeBrowserShowingPageWithFrame()
        let posted = expectation(description: "The iframe posts both notifications")
        posted.expectedFulfillmentCount = 2
        expectedRequest = posted
        let removed = expectation(description: "The first notification is removed")
        expectedRemoval = removed

        let reply = try await manager.webView.callAsyncJavaScript("return await postTwoNotificationsWithTheSameTagFromFrame();",
                                                                  contentWorld: .page)

        await fulfillment(of: [posted, removed], timeout: 30)
        expectedRequest = nil
        expectedRemoval = nil
        let ids = try XCTUnwrap(reply as? String).components(separatedBy: " ")
        XCTAssertEqual(ids.count, 2)
        XCTAssertEqual(events, ["show \(ids[0])", "remove \(ids[0])", "show \(ids[1])"])
    }

    // A notification whose show message is still waiting to be acted on
    // when its page goes away is not posted, because nothing could handle a
    // click on it. Here the page goes away the moment the show arrives.
    @MainActor
    func testAShowStillWaitingWhenItsPageGoesAwayPostsNothing() async throws {
        let manager = try await makeBrowserShowingPageWithFrame()
        iTermBrowserNotificationHandler.messageArrivalRecorderForTesting = { handler, type in
            if type == "show" {
                handler.forgetPostingFrames()
            }
        }
        let notificationID = try await askFrameToPost(manager.webView)
        XCTAssertTrue(notificationID.hasPrefix("iterm_notification_"), notificationID)
        iTermBrowserNotificationHandler.messageArrivalRecorderForTesting = nil

        // The app acts on the page's close after the show, so once the close
        // has been acted on, the show has been too.
        let removed = expectation(description: "The page's close reaches the app")
        expectedRemoval = removed
        _ = try await manager.webView.callAsyncJavaScript("closeNotificationInFrame();", contentWorld: .page)
        await fulfillment(of: [removed], timeout: 30)
        expectedRemoval = nil

        XCTAssertEqual(requests, [])
        XCTAssertEqual(events, ["remove \(notificationID)"])
        XCTAssertEqual(try XCTUnwrap(manager.notificationHandler).numberOfRecordedPostingFrames, 0)
    }

    // MARK: - Hostile pages

    // What the hostile test page found out after replacing built-in methods
    // and running the app's calls into its scripts.
    private struct HostilePageFindings: Decodable {
        // Whether some captured string, used as the notification script's
        // secret, or some captured function changed Notification.permission.
        var notificationPermissionChanged: Bool
        // The geolocation permission the page saw before trying what it
        // captured.
        var geolocationPermissionBefore: String
        // The same for the geolocation script's permission.
        var geolocationPermissionChanged: Bool
        // How many messages to the notification or geolocation message
        // handler went through the page's replacement for postMessage.
        var bridgeMessagesSeenByReplacedPostMessage: Int
        // How many times an enumerable getter that the page put on
        // Object.prototype ran on an object that holds a secret, as it would
        // if WebKit read inherited properties of a message for the app.
        var probeReadsOfSecretBearingObjects: Int
    }

    @MainActor
    private func hostilePageFindings(in webView: WKWebView) async throws -> HostilePageFindings {
        let json = try await webView.callAsyncJavaScript("return await checkWhatWasCaptured();",
                                                         contentWorld: .page)
        let data = try XCTUnwrap((json as? String)?.data(using: .utf8))
        return try JSONDecoder().decode(HostilePageFindings.self, from: data)
    }

    // The notification script's secret, which the app passes to it when it
    // answers a permission request and when the user clicks a notification,
    // and which goes with every message the script sends to the app, never
    // reaches a page that replaced built-in methods before using
    // notifications. Neither does a function that the secret guards.
    @MainActor
    func testAHostilePageCannotLearnTheNotificationScriptsSecret() async throws {
        try await grantPermission()
        let manager = try makeBrowser()
        try await loadTestPage(named: "hostile-page.html", in: manager.webView)
        let posted = expectation(description: "The page posts a notification")
        expectedRequest = posted
        let reply = try await manager.webView.callAsyncJavaScript("return await requestPermissionAndPost();",
                                                                  contentWorld: .page)
        await fulfillment(of: [posted], timeout: 30)
        expectedRequest = nil
        let postedID = try XCTUnwrap(reply as? String)
        XCTAssertEqual(try notificationID(of: try XCTUnwrap(requests.last)), postedID)
        manager.webNotificationWasClicked(id: postedID)
        await waitForTitle("clicked", in: manager.webView)

        let findings = try await hostilePageFindings(in: manager.webView)

        XCTAssertFalse(findings.notificationPermissionChanged)
        XCTAssertFalse(findings.geolocationPermissionChanged)
        XCTAssertEqual(findings.bridgeMessagesSeenByReplacedPostMessage, 0)
        XCTAssertEqual(findings.probeReadsOfSecretBearingObjects, 0)
    }

    // The geolocation script's secret, which goes with every message the
    // script sends to the app and which the app passes to it when it reports
    // the permission and answers a request, never reaches a page that
    // replaced built-in methods before asking for its position.
    @MainActor
    func testAHostilePageCannotLearnTheGeolocationScriptsSecret() async throws {
        try XCTSkipUnless(iTermBrowserGateway.browserAllowed(checkIfNo: true), "Browser plugin not installed")
        // A decision already made answers the request without asking the
        // user, and Core Location is never started: the test delivers the
        // position itself.
        await iTermBrowserPermissionManager(user: .devNull).savePermissionDecision(origin: Self.webPageOrigin,
                                                                                   permissionType: .geolocation,
                                                                                   decision: .granted)
        iTermBrowserGeolocationHandler.coreLocationIsDetachedForTesting = true
        let handled = expectation(description: "The app acts on the page's request")
        iTermBrowserGeolocationHandler.messageHandledRecorderForTesting = { type in
            if type == "getCurrentPosition" {
                handled.fulfill()
            }
        }
        addTeardownBlock { @MainActor in
            iTermBrowserGeolocationHandler.messageHandledRecorderForTesting = nil
            iTermBrowserGeolocationHandler.coreLocationIsDetachedForTesting = false
            await iTermBrowserPermissionManager(user: .devNull).resetPermission(origin: Self.webPageOrigin,
                                                                                 permissionType: .geolocation)
        }
        let manager = try makeBrowser()
        try await loadTestPage(named: "hostile-page.html", in: manager.webView)
        _ = try await manager.webView.callAsyncJavaScript("startPositionRequest();", contentWorld: .page)
        await fulfillment(of: [handled], timeout: 30)
        let geolocationHandler = try XCTUnwrap(iTermBrowserGeolocationHandler.instance(for: .devNull))
        geolocationHandler.locationManager(CLLocationManager(),
                                           didUpdateLocations: [CLLocation(latitude: 10, longitude: 20)])
        let reply = try await manager.webView.callAsyncJavaScript("return await positionAnswer();",
                                                                  contentWorld: .page)
        XCTAssertEqual(reply as? String, "position")

        let findings = try await hostilePageFindings(in: manager.webView)

        XCTAssertEqual(findings.geolocationPermissionBefore, "granted")
        XCTAssertFalse(findings.geolocationPermissionChanged)
        XCTAssertFalse(findings.notificationPermissionChanged)
        XCTAssertEqual(findings.bridgeMessagesSeenByReplacedPostMessage, 0)
        XCTAssertEqual(findings.probeReadsOfSecretBearingObjects, 0)
    }

    // Replaces built-in methods in a same-origin iframe while the iframe
    // still shows its initial empty document, gives it a document of the
    // page's origin as `how` says (see addFrameReplacingItsBuiltInsEarly in
    // the test page), has that document post a notification, clicks it, and
    // checks that the page learned nothing that only the notification
    // script's secret should give. Returns "kept" if the iframe's document
    // took over the replaced built-ins and "fresh" if it did not.
    @MainActor
    private func replaceAnIframesBuiltInsEarlyAndPost(how: String) async throws -> String? {
        try await grantPermission()
        let manager = try makeBrowser()
        try await loadTestPage(named: "hostile-page.html", in: manager.webView)
        let globals = try await manager.webView.callAsyncJavaScript("return await addFrameReplacingItsBuiltInsEarly(how);",
                                                                    arguments: ["how": how],
                                                                    contentWorld: .page)
        let posted = expectation(description: "The iframe posts a notification")
        expectedRequest = posted
        let reply = try await manager.webView.callAsyncJavaScript("return await frameWindow().requestPermissionAndPostFromFrame();",
                                                                  contentWorld: .page)
        await fulfillment(of: [posted], timeout: 30)
        expectedRequest = nil
        let postedID = try XCTUnwrap(reply as? String)
        XCTAssertEqual(try notificationID(of: try XCTUnwrap(requests.last)), postedID)
        manager.webNotificationWasClicked(id: postedID)
        await waitForTitle("frame clicked", in: manager.webView)

        let findings = try await hostilePageFindings(in: manager.webView)

        XCTAssertFalse(findings.notificationPermissionChanged)
        XCTAssertEqual(findings.bridgeMessagesSeenByReplacedPostMessage, 0)
        XCTAssertEqual(findings.probeReadsOfSecretBearingObjects, 0)
        return globals as? String
    }

    // A page cannot learn the notification script's secret by replacing
    // built-in methods in a same-origin iframe while the iframe still shows
    // its initial empty document and then giving it a document through its
    // srcdoc attribute. That document has globals of its own.
    @MainActor
    func testAPageCannotLearnTheSecretByReplacingAnIframesBuiltInsBeforeItsSrcdocLoads() async throws {
        let globals = try await replaceAnIframesBuiltInsEarlyAndPost(how: "srcdoc")
        XCTAssertEqual(globals, "fresh")
    }

    // The same when the page navigates the iframe from its initial empty
    // document to a real URL of the page's origin, where a browser may let
    // the new document keep the empty document's globals. WebKit gives that
    // document globals of its own too.
    @MainActor
    func testAPageCannotLearnTheSecretByReplacingAnIframesBuiltInsBeforeItNavigates() async throws {
        let globals = try await replaceAnIframesBuiltInsEarlyAndPost(how: "url")
        XCTAssertEqual(globals, "fresh")
    }

    // MARK: - Pages the scripts leave alone

    // The notification and geolocation scripts leave alone a page that
    // looks like a Cloudflare challenge, which any page can do by carrying a
    // __cf_chl_ query key. Such a page can then define the objects through
    // which the app calls those scripts, so the app must not call them with
    // a secret: not when it reports a permission after the page loads, and
    // not for a click on a notification whose frame it no longer knows.
    @MainActor
    func testThePageScriptsSecretsDoNotReachAPageTheyLeftAlone() async throws {
        try await grantPermission()
        let manager = try makeBrowser()
        try await loadTestPage(named: "challenge-lookalike.html", query: "?__cf_chl_tk=1", in: manager.webView)
        let notificationHandler = try XCTUnwrap(manager.notificationHandler)
        let geolocationHandler = try XCTUnwrap(iTermBrowserGeolocationHandler.instance(for: .devNull))

        // These are the calls the app makes when a page finishes loading.
        await notificationHandler.updatePermissionState(for: Self.webPageOrigin, webView: manager.webView)
        await geolocationHandler.updatePermissionState(for: Self.webPageOrigin, webView: manager.webView)
        await notificationHandler.notificationWasClicked(id: "iterm_notification_unknown_1",
                                                         webView: manager.webView).value

        let calls = try await manager.webView.callAsyncJavaScript("return calls();", contentWorld: .page)
        XCTAssertEqual(calls as? String, "")
    }

    // When the main frame commits a document, the app forgets that the
    // scripts installed themselves in the old one, because the new document
    // may be one they leave alone that reports nothing: a page shown again
    // from the back-forward cache runs no scripts. The app then makes no
    // unasked call into the main frame until the new document's scripts
    // report. Here the commit comes without a new report, and a change of
    // permission that the app would otherwise pass on is not passed on.
    @MainActor
    func testACommitWithoutAReportFromTheScriptsStopsUnaskedCalls() async throws {
        try await grantPermission()
        await iTermBrowserPermissionManager(user: .devNull).savePermissionDecision(origin: Self.webPageOrigin,
                                                                                   permissionType: .geolocation,
                                                                                   decision: .granted)
        addTeardownBlock { @MainActor in
            await iTermBrowserPermissionManager(user: .devNull).resetPermission(origin: Self.webPageOrigin,
                                                                                 permissionType: .geolocation)
        }
        let manager = try makeBrowser()
        try await loadTestPage(in: manager.webView)
        let notificationHandler = try XCTUnwrap(manager.notificationHandler)
        let geolocationHandler = try XCTUnwrap(iTermBrowserGeolocationHandler.instance(for: .devNull))
        await notificationHandler.updatePermissionState(for: Self.webPageOrigin, webView: manager.webView)
        await geolocationHandler.updatePermissionState(for: Self.webPageOrigin, webView: manager.webView)
        let permissionsScript = "return Notification.permission + ' ' + (await navigator.permissions.query({ name: 'geolocation' })).state;"
        let before = try await manager.webView.callAsyncJavaScript(permissionsScript, contentWorld: .page)
        XCTAssertEqual(before as? String, "granted granted")
        await iTermBrowserPermissionManager(user: .devNull).savePermissionDecision(origin: Self.webPageOrigin,
                                                                                   permissionType: .notification,
                                                                                   decision: .denied)
        await iTermBrowserPermissionManager(user: .devNull).savePermissionDecision(origin: Self.webPageOrigin,
                                                                                   permissionType: .geolocation,
                                                                                   decision: .denied)

        manager.webView(manager.webView, didCommit: nil)
        await notificationHandler.updatePermissionState(for: Self.webPageOrigin, webView: manager.webView)
        await geolocationHandler.updatePermissionState(for: Self.webPageOrigin, webView: manager.webView)

        let after = try await manager.webView.callAsyncJavaScript(permissionsScript, contentWorld: .page)
        XCTAssertEqual(after as? String, "granted granted")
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
        // The handler's setPermission checks the permission with
        // Array.prototype.includes, which this page replaces with a function
        // that throws, so the call fails.
        let url = try XCTUnwrap(URL(string: Self.webPageOrigin + "/?q=\(marker)"))
        manager.webView.loadHTMLString("<html><head><title>throwing</title><script>Array.prototype.includes = function() { throw new Error('refused'); };</script></head></html>",
                                       baseURL: url)
        await waitForTitle("throwing", in: manager.webView)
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

    // MARK: - The standard API

    // Runs `function`, a function of the standard API test page that posts
    // `count` notifications and returns JSON, waits until all of them have
    // reached the user notification center, so that none arrives during a
    // later test, and returns the decoded JSON.
    @MainActor
    private func callPosting(_ count: Int, _ function: String, in webView: WKWebView) async throws -> NSDictionary {
        let posted = expectation(description: "The page posts \(count) notifications")
        posted.expectedFulfillmentCount = count
        expectedRequest = posted
        let value = try await webView.callAsyncJavaScript("return \(function)();", contentWorld: .page)
        await fulfillment(of: [posted], timeout: 30)
        expectedRequest = nil
        let json = try XCTUnwrap(value as? String)
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? NSDictionary)
    }

    // A browser showing the standard API test page, with `decision` saved
    // as the answer for the page's origin, or with no answer saved if
    // `decision` is nil. The page learns the permission only after it
    // loads, so unless `askFirst` is false it asks for the permission and
    // waits for the answer before it is used. Asking is only allowed when
    // an answer is saved, because otherwise the app would ask the user.
    @MainActor
    private func makeBrowserShowingStandardAPIPage(decision: BrowserPermissionDecision? = .granted,
                                                   askFirst: Bool = true) async throws -> iTermBrowserManager {
        if let decision {
            try await savePermission(decision)
        } else {
            try XCTSkipUnless(iTermBrowserGateway.browserAllowed(checkIfNo: true), "Browser plugin not installed")
        }
        let manager = try makeBrowser()
        try await loadTestPage(named: "standard-api.html", in: manager.webView)
        if askFirst, let decision {
            let permission = try await manager.webView.callAsyncJavaScript("return await Notification.requestPermission();",
                                                                           contentWorld: .page)
            XCTAssertEqual(permission as? String, decision.rawValue)
        }
        return manager
    }

    // The deprecated callback given to Notification.requestPermission runs
    // once with the permission, as the returned promise resolves with it,
    // whether the page asks the app or already knows the answer.
    @MainActor
    func testTheDeprecatedPermissionCallbackRunsOnce() async throws {
        let manager = try await makeBrowserShowingStandardAPIPage(askFirst: false)
        let result = try await manager.webView.callAsyncJavaScript("return await permissionAnswersAndCallbackCalls();",
                                                                   contentWorld: .page)
        XCTAssertEqual(result as? String, "granted, granted, first granted, second granted")
    }

    // A notification's data attribute reads a structured clone of the data
    // option, the same object every time, and null when no data was given.
    // Data that cannot be cloned makes the constructor throw.
    @MainActor
    func testANotificationKeepsItsData() async throws {
        let manager = try await makeBrowserShowingStandardAPIPage()
        let result = try await callPosting(2, "dataAttributes", in: manager.webView)
        let expected: NSDictionary = [
            "data": ["list": [1, 2], "nested": ["word": "value"]],
            "isACopy": true,
            "sameObjectEachTime": true,
            "dataWhenNotGiven": NSNull(),
            "uncloneable": "DataCloneError"
        ]
        XCTAssertEqual(result, expected)
    }

    // A notification's other standard attributes read their defaults when
    // no options are given and the given options otherwise, with image and
    // badge URLs resolved against the page's URL. A notification is an
    // EventTarget.
    @MainActor
    func testANotificationHasTheStandardAttributes() async throws {
        let manager = try await makeBrowserShowingStandardAPIPage()
        let result = try await callPosting(3, "otherAttributes", in: manager.webView)
        let expected: NSDictionary = [
            "plain": [
                "dir": "auto",
                "lang": "",
                "image": "",
                "badge": "",
                "vibrate": [Int](),
                "vibrateIsFrozen": true,
                "timestampIsANumber": true,
                "timestampIsRecent": true,
                "renotify": false,
                "requireInteraction": false,
                "actions": [Int](),
                "actionsIsFrozen": true,
                "isAnEventTarget": true
            ],
            "full": [
                "dir": "rtl",
                "lang": "fr",
                "image": Self.webPageOrigin + "/picture.png",
                "badge": Self.webPageOrigin + "/badge.png",
                "vibrate": [100, 50],
                "vibrateIsFrozen": true,
                "timestampIsANumber": true,
                "renotify": true,
                "requireInteraction": true,
                "actions": [Int](),
                "actionsIsFrozen": true,
                "isAnEventTarget": true
            ],
            "fullTimestamp": 1234,
            "singleVibration": [200],
            "badDirection": "TypeError"
        ]
        XCTAssertEqual(result, expected)
    }

    // The show, click and close events of a notification have the
    // notification as their target and current target, and their handlers
    // and listeners run with the notification as `this`. An on-event
    // handler runs in the place among the listeners where it was first set:
    // before a listener added after it, and after one added before it.
    @MainActor
    func testANotificationIsItsEventsTarget() async throws {
        let manager = try await makeBrowserShowingStandardAPIPage()
        let posted = expectation(description: "The page posts a notification")
        expectedRequest = posted
        let shown = try await manager.webView.callAsyncJavaScript("return await postWatchedNotification();",
                                                                  contentWorld: .page)
        XCTAssertEqual(shown as? String, "shown")
        await fulfillment(of: [posted], timeout: 30)
        expectedRequest = nil
        let request = try XCTUnwrap(requests.last)

        manager.webNotificationWasClicked(id: try notificationID(of: request))
        await waitForTitle("clicked", in: manager.webView)

        let records = try await manager.webView.callAsyncJavaScript("return closeWatchedNotificationAndReportItsEvents();",
                                                                    contentWorld: .page)
        XCTAssertEqual(records as? String,
                       ["onshow", "show", "click", "onclick", "onclose", "close"]
                        .map { $0 + " true true true" }
                        .joined(separator: ", "))
    }

    // Creates a notification without permission in a page whose origin
    // has the answer `decision`, or no answer if it is nil, and checks that
    // the constructor returns a notification that fires one error event,
    // with the notification as its target, and is never posted, and that
    // closing it does nothing.
    @MainActor
    private func checkANotificationWithoutPermission(decision: BrowserPermissionDecision?,
                                                     expectedPermission: String) async throws {
        let manager = try await makeBrowserShowingStandardAPIPage(decision: decision)
        iTermBrowserNotificationHandler.messageArrivalRecorderForTesting = { [weak self] _, type in
            self?.messageArrivals.append(type)
        }
        let value = try await manager.webView.callAsyncJavaScript("return await notificationWithoutPermission(30000);",
                                                                  contentWorld: .page)
        let json = try XCTUnwrap(value as? String)
        let result = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? NSDictionary)
        let expected: NSDictionary = [
            "permission": expectedPermission,
            "isANotification": true,
            "records": ["onerror true true true", "error true true true"]
        ]
        XCTAssertEqual(result, expected)
        // A message that the page script sends reaches the app before the
        // result of the script that made it send the message, because both
        // travel over the same connection from the web content process.
        XCTAssertFalse(messageArrivals.contains("show"), "\(messageArrivals)")
        XCTAssertEqual(requests.count, 0)
    }

    // A page whose origin the user denied notifications can still create a
    // notification. It fires an error event instead of being shown.
    @MainActor
    func testANotificationFromADeniedPageFiresAnErrorEvent() async throws {
        try await checkANotificationWithoutPermission(decision: .denied, expectedPermission: "denied")
    }

    // A page that has not been given notification permission can still
    // create a notification. It fires an error event instead of being
    // shown.
    @MainActor
    func testANotificationFromAPageNotYetAskedFiresAnErrorEvent() async throws {
        try await checkANotificationWithoutPermission(decision: nil, expectedPermission: "default")
    }
}
