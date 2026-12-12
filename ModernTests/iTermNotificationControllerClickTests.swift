//
//  iTermNotificationControllerClickTests.swift
//  ModernTests
//
//  A notification about a session must lead back to that session when it is
//  clicked, even if windows or tabs were closed or moved in the meantime, and
//  must lead nowhere when it was posted without a session. A notification
//  that a web page in a browser session posts must lead back to that session
//  and to the page's click handlers.
//

import UserNotifications
import WebKit
import XCTest
@testable import iTerm2SharedARC

final class iTermNotificationControllerClickTests: XCTestCase {
    private var fixture: TerminalWindowTestFixture?
    private var posted = [UNNotificationContent]()
    private var revealed = [PTYSession]()

    override func setUp() {
        super.setUp()
        // Capture notifications about sessions instead of posting them.
        iTermNotificationController.sessionNotificationInterceptorForTesting = { [weak self] request in
            self?.posted.append(request.content)
        }
        // Notifications are removed when their session gains focus or
        // closes. Capture those removals so that the test never touches
        // Notification Center, which a development build shares with the
        // installed app.
        iTermNotificationController.notificationRemoverForTesting = { _ in }
        // Record the session a click would reveal instead of revealing it,
        // because revealing a session activates the app.
        iTermNotificationController.sessionRevealerForTesting = { [weak self] session in
            self?.revealed.append(session)
        }
    }

    override func tearDown() {
        iTermNotificationController.sessionNotificationInterceptorForTesting = nil
        iTermNotificationController.sessionRevealerForTesting = nil
        // Closing the fixture removes its sessions' notifications, so the
        // remover is cleared only afterward.
        fixture?.close()
        fixture = nil
        iTermNotificationController.notificationRemoverForTesting = nil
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

    private func firstSession(_ fixture: TerminalWindowTestFixture) -> PTYSession {
        guard let session = fixture.terminal.currentSession() else {
            it_fatalError("The fixture has no session")
        }
        return session
    }

    // The user info built from the indexes that every caller passes for a
    // session.
    private func userInfo(for session: PTYSession) -> [AnyHashable: Any] {
        return notificationController.userInfo(forWindowIndex: session.screenWindowIndex(),
                                               tabIndex: session.screenTabIndex(),
                                               viewIndex: session.screenViewIndex())
    }

    // The notification is posted for a pane of the third tab that is not the
    // tab's active pane, and the first tab is closed before the click. The
    // click must still find that exact pane.
    func testClickAfterAnEarlierTabClosesFindsTheSameSession() {
        let fixture = makeFixture()
        guard let firstTab = fixture.terminal.currentTab() else {
            XCTFail("No first tab")
            return
        }
        fixture.addTab()
        let third = fixture.addTab()
        let splitPane = fixture.split(third, vertically: true)
        guard let activePane = fixture.terminal.tabs().last?.activeSession else {
            XCTFail("No active pane in the third tab")
            return
        }
        let target = activePane === third ? splitPane : third
        XCTAssertFalse(target === activePane)
        XCTAssertEqual(target.screenTabIndex(), 2)

        let context = userInfo(for: target)
        XCTAssertTrue(notificationController.session(forClickContext: context) === target,
                      "Before anything changes, the click finds the pane it was posted for")

        fixture.terminal.close(firstTab)
        XCTAssertEqual(fixture.terminal.numberOfTabs(), 2)
        XCTAssertEqual(target.screenTabIndex(), 1)

        XCTAssertTrue(notificationController.session(forClickContext: context) === target,
                      "After an earlier tab closes, the click finds the pane it was posted for")
    }

    // The notification is posted for the second tab's session and the tabs
    // are then reordered so that it comes first.
    func testClickAfterTabsAreReorderedFindsTheSameSession() {
        let fixture = makeFixture()
        let second = fixture.addTab()
        XCTAssertEqual(second.screenTabIndex(), 1)
        let context = userInfo(for: second)

        fixture.terminal.moveTab(at: 1, to: 0)
        XCTAssertEqual(second.screenTabIndex(), 0)

        XCTAssertTrue(notificationController.session(forClickContext: context) === second,
                      "After the tabs are reordered, the click finds the session it was posted for")
    }

    // A pane hidden because another pane of its tab is maximized still posts
    // notifications (an idle alert, a bell, a trigger). A click on one must
    // find it.
    func testNotificationAboutAPaneHiddenByAMaximizedPaneFindsIt() {
        let fixture = makeFixture()
        let hidden = firstSession(fixture)
        let shown = fixture.split(hidden, vertically: true)
        guard let tab = fixture.terminal.currentTab() else {
            XCTFail("No tab")
            return
        }
        tab.setActiveSession(shown)
        tab.maximize()
        defer {
            tab.perform(NSSelectorFromString("unmaximize"))
        }
        XCTAssertTrue(tab.hasMaximizedPane())

        let context = userInfo(for: hidden)
        XCTAssertTrue(notificationController.session(forClickContext: context) === hidden,
                      "The click finds the pane that the maximized pane hides")
    }

    // A notification posted with no window (index -1) carries nothing that
    // names a session, so a click finds none.
    // Such a notification must never be matched to some session, for example
    // by reading the missing indexes as 0.
    func testNotificationWithoutAWindowFindsNoSession() {
        _ = makeFixture()
        let context = notificationController.userInfo(forWindowIndex: -1,
                                                      tabIndex: -1,
                                                      viewIndex: -1)
        XCTAssertTrue(context.isEmpty)
        XCTAssertNil(notificationController.session(forClickContext: context))
    }

    // Restarting a session's shell gives the session a new GUID, the way
    // -[PTYSession replaceTerminatedShellWithNewInstance] does. That method
    // needs a shell that has exited, which a test session does not have, so
    // the GUID is assigned here as that method assigns it. A click on a
    // notification posted before the restart must still find the session.
    func testClickAfterTheSessionsShellRestartsFindsTheSameSession() {
        let fixture = makeFixture()
        let session = firstSession(fixture)
        let context = userInfo(for: session)
        let oldGUID = session.guid

        session.setValue(NSString.uuid(), forKey: "guid")
        XCTAssertNotEqual(session.guid, oldGUID)

        XCTAssertTrue(notificationController.session(forClickContext: context) === session,
                      "After a restart, the click finds the session it was posted for")
    }

    // A click on a posted notification reveals its session, found after an
    // earlier tab closed and another tab was selected.
    func testClickingAPostedNotificationRevealsItsSession() {
        let fixture = makeFixture()
        guard let firstTab = fixture.terminal.currentTab() else {
            XCTFail("No first tab")
            return
        }
        let second = fixture.addTab()
        let target = fixture.addTab()
        XCTAssertTrue(notificationController.notify("Title",
                                                    withDescription: "Body",
                                                    windowIndex: target.screenWindowIndex(),
                                                    tabIndex: target.screenTabIndex(),
                                                    viewIndex: target.screenViewIndex()))
        guard let content = posted.first else {
            XCTFail("Nothing was posted")
            return
        }
        fixture.terminal.close(firstTab)
        guard let secondTab = fixture.terminal.tabs().first(where: { $0.sessions().contains(second) }) else {
            XCTFail("No second tab")
            return
        }
        fixture.terminal.tabView()?.selectTabViewItem(secondTab.tabViewItem)
        XCTAssertTrue(fixture.terminal.currentSession() === second)

        _ = notificationController.perform(NSSelectorFromString("notificationWasClicked:"),
                                           with: content.userInfo)

        XCTAssertEqual(revealed.count, 1, "The click reveals one session")
        XCTAssertTrue(revealed.first === target, "The click reveals the session it was posted for")
    }

    // MARK: - What the posting methods attach

    // Posts with `post` for the third tab's session, closes the first tab,
    // and checks that exactly one notification was posted, with the given
    // title, subtitle and body, and that a click on it finds the session.
    private func checkPosting(title: String,
                              subtitle: String,
                              body: String,
                              file: StaticString = #filePath,
                              line: UInt = #line,
                              _ post: (iTermNotificationController, PTYSession) -> Bool) {
        let fixture = makeFixture()
        guard let firstTab = fixture.terminal.currentTab() else {
            XCTFail("No first tab", file: file, line: line)
            return
        }
        fixture.addTab()
        let target = fixture.addTab()

        XCTAssertTrue(post(notificationController, target), file: file, line: line)
        fixture.terminal.close(firstTab)

        XCTAssertEqual(posted.count, 1, "One notification is posted", file: file, line: line)
        guard let content = posted.first else {
            return
        }
        XCTAssertEqual(content.title, title, file: file, line: line)
        XCTAssertEqual(content.subtitle, subtitle, file: file, line: line)
        XCTAssertEqual(content.body, body, file: file, line: line)
        XCTAssertTrue(notificationController.session(forClickContext: content.userInfo) === target,
                      "A click on the posted notification finds its session",
                      file: file, line: line)
    }

    func testNotifyAttachesTheSession() {
        checkPosting(title: "Title", subtitle: "", body: "Body") { controller, session in
            controller.notify("Title",
                              withDescription: "Body",
                              windowIndex: session.screenWindowIndex(),
                              tabIndex: session.screenTabIndex(),
                              viewIndex: session.screenViewIndex())
        }
    }

    func testNotifyStickyAttachesTheSession() {
        checkPosting(title: "Title", subtitle: "", body: "Body") { controller, session in
            controller.notify("Title",
                              withDescription: "Body",
                              windowIndex: session.screenWindowIndex(),
                              tabIndex: session.screenTabIndex(),
                              viewIndex: session.screenViewIndex(),
                              sticky: true)
        }
    }

    func testNotifyRichAttachesTheSession() {
        checkPosting(title: "Title", subtitle: "Subtitle", body: "Body") { controller, session in
            controller.notifyRich("Title",
                                  withSubtitle: "Subtitle",
                                  withDescription: "Body",
                                  withImage: nil,
                                  windowIndex: session.screenWindowIndex(),
                                  tabIndex: session.screenTabIndex(),
                                  viewIndex: session.screenViewIndex())
        }
    }

    // A notification posted without a window carries an empty user info.
    func testNotifyWithoutAWindowAttachesNothing() {
        _ = makeFixture()
        notificationController.notify("Title", withDescription: "Body")
        XCTAssertEqual(posted.count, 1)
        XCTAssertEqual(posted.first?.userInfo.isEmpty, true)
    }

    // A rich notification needs a body; without one nothing is posted.
    func testNotifyRichWithoutABodyPostsNothing() {
        let fixture = makeFixture()
        let session = firstSession(fixture)
        XCTAssertFalse(notificationController.notifyRich("Title",
                                                         withSubtitle: nil,
                                                         withDescription: nil,
                                                         withImage: nil,
                                                         windowIndex: session.screenWindowIndex(),
                                                         tabIndex: session.screenTabIndex(),
                                                         viewIndex: session.screenViewIndex()))
        XCTAssertTrue(posted.isEmpty)
    }

    // MARK: - Notifications posted by a web page

    // The origin of the test page, which is loaded from a string with this as
    // its base URL. The .invalid top-level domain never resolves, so any fetch
    // from it fails at once without using the network.
    private static let webPageOrigin = "https://web-notification-click.invalid"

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

    // A page in a browser session that may post notifications posts one with
    // the web Notification API, and another tab is selected. A click on the
    // notification must reveal the browser session and run, in the page, the
    // click listeners and then the onclick handler of that notification.
    @MainActor
    func testClickingAWebPageNotificationRevealsItsSessionAndRunsThePagesClickHandlers() async throws {
        try XCTSkipUnless(iTermBrowserGateway.browserAllowed(checkIfNo: true), "Browser plugin not installed")
        let permissions = iTermBrowserPermissionManager(user: .devNull)
        await permissions.savePermissionDecision(origin: Self.webPageOrigin,
                                                 permissionType: .notification,
                                                 decision: .granted)
        addTeardownBlock { @MainActor in
            iTermBrowserNotificationHandler.notificationRequestInterceptorForTesting = nil
            await iTermBrowserPermissionManager(user: .devNull).resetPermission(origin: Self.webPageOrigin,
                                                                                 permissionType: .notification)
        }
        var requests = [UNNotificationRequest]()
        let posted = expectation(description: "The page posts a notification")
        iTermBrowserNotificationHandler.notificationRequestInterceptorForTesting = { request in
            requests.append(request)
            posted.fulfill()
        }

        let fixture = makeFixture()
        var profile = fixture.browserProfile
        // A /dev/null browser keeps its permissions and history in memory.
        profile[KEY_BROWSER_DEV_NULL] = true
        profile[KEY_INITIAL_URL] = "about:blank"
        let browser = fixture.addTab(profile: profile)
        // A test session runs no program, so the browser is started the way
        // starting the session's program would start it.
        XCTAssertTrue(browser.becomeBrowser(configuration: WKWebViewConfiguration(), restorableState: nil))
        // The session view starts its initial load in a block on the main
        // queue. A block queued after it runs after it, so the page loaded
        // below replaces the initial page instead of being replaced by it.
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async {
                continuation.resume()
            }
        }
        let webView = try XCTUnwrap(browser.view?.browserViewController?.webView)
        let pageURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/WebNotificationClick/page.html")
        let html = try String(contentsOf: pageURL, encoding: .utf8)
        webView.loadHTMLString(html, baseURL: try XCTUnwrap(URL(string: Self.webPageOrigin + "/")))
        await waitForTitle("waiting", in: webView)

        fixture.addTab()
        XCTAssertFalse(fixture.terminal.currentSession() === browser)

        let result = try await webView.callAsyncJavaScript("return await postTestNotification();",
                                                           contentWorld: .page)
        let notificationID = try XCTUnwrap(result as? String)
        XCTAssertTrue(notificationID.hasPrefix("iterm_notification_"), notificationID)
        await fulfillment(of: [posted], timeout: 30)
        XCTAssertEqual(requests.count, 1, "The page posts one notification")
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.identifier, notificationID)

        _ = notificationController.perform(NSSelectorFromString("notificationWasClicked:"),
                                           with: request.content.userInfo)

        XCTAssertEqual(revealed.count, 1, "The click reveals one session")
        XCTAssertTrue(revealed.first === browser, "The click reveals the browser session that posted it")
        await waitForTitle("listener and onclick \(notificationID)", in: webView)
    }
}

// MARK: - Identifiers of notifications posted by web pages

extension iTermNotificationControllerClickTests {
    // Starts a browser session in a new tab of `fixture` and loads the test
    // page in it. Returns the session's web view.
    @MainActor
    private func makeBrowserSessionShowingTestPage(_ fixture: TerminalWindowTestFixture) async throws -> WKWebView {
        var profile = fixture.browserProfile
        // A /dev/null browser keeps its permissions and history in memory.
        profile[KEY_BROWSER_DEV_NULL] = true
        profile[KEY_INITIAL_URL] = "about:blank"
        let browser = fixture.addTab(profile: profile)
        // A test session runs no program, so the browser is started the way
        // starting the session's program would start it.
        XCTAssertTrue(browser.becomeBrowser(configuration: WKWebViewConfiguration(), restorableState: nil))
        // The session view starts its initial load in a block on the main
        // queue. A block queued after it runs after it, so the page loaded
        // below replaces the initial page instead of being replaced by it.
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async {
                continuation.resume()
            }
        }
        let webView = try XCTUnwrap(browser.view?.browserViewController?.webView)
        try await loadTestPage(in: webView)
        return webView
    }

    // Loads the test page into `webView`, replacing what it shows, and waits
    // for the page to be ready.
    @MainActor
    private func loadTestPage(in webView: WKWebView) async throws {
        // The title is changed first so that waiting for the new page's title
        // cannot be satisfied by the page that was already loaded.
        _ = try await webView.callAsyncJavaScript("document.title = 'reloading';", contentWorld: .page)
        let pageURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/WebNotificationClick/page.html")
        let html = try String(contentsOf: pageURL, encoding: .utf8)
        webView.loadHTMLString(html, baseURL: try XCTUnwrap(URL(string: Self.webPageOrigin + "/")))
        await waitForTitle("waiting", in: webView)
    }

    // The user notification center replaces a delivered notification that has
    // the identifier of a new one and removes every notification with the
    // identifier it is asked to remove. Pages in two browser sessions each
    // post a notification, and then the first page is loaded again and posts
    // another. Each of the three must be posted with its own identifier, so
    // that none replaces or removes another, and a click on a notification
    // from before the reload is not taken for the newer one.
    @MainActor
    func testWebPageNotificationsFromDifferentSessionsAndPageLoadsHaveDistinctIdentifiers() async throws {
        try XCTSkipUnless(iTermBrowserGateway.browserAllowed(checkIfNo: true), "Browser plugin not installed")
        let permissions = iTermBrowserPermissionManager(user: .devNull)
        await permissions.savePermissionDecision(origin: Self.webPageOrigin,
                                                 permissionType: .notification,
                                                 decision: .granted)
        addTeardownBlock { @MainActor in
            iTermBrowserNotificationHandler.notificationRequestInterceptorForTesting = nil
            await iTermBrowserPermissionManager(user: .devNull).resetPermission(origin: Self.webPageOrigin,
                                                                                 permissionType: .notification)
        }
        var requests = [UNNotificationRequest]()
        var expectedRequest: XCTestExpectation?
        iTermBrowserNotificationHandler.notificationRequestInterceptorForTesting = { request in
            requests.append(request)
            expectedRequest?.fulfill()
        }

        // Has the page in `webView` post a notification, waits for the
        // request to reach the user notification center, and returns it.
        func post(from webView: WKWebView) async throws -> UNNotificationRequest {
            let countBefore = requests.count
            let posted = expectation(description: "The page posts a notification")
            expectedRequest = posted
            let result = try await webView.callAsyncJavaScript("return await postTestNotification();",
                                                               contentWorld: .page)
            let notificationID = try XCTUnwrap(result as? String)
            XCTAssertTrue(notificationID.hasPrefix("iterm_notification_"), notificationID)
            await fulfillment(of: [posted], timeout: 30)
            expectedRequest = nil
            XCTAssertEqual(requests.count, countBefore + 1, "The page posts one notification")
            let request = try XCTUnwrap(requests.last)
            XCTAssertEqual(request.content.userInfo[iTermBrowserNotificationHandler.notificationIDUserInfoKey] as? String,
                           notificationID)
            return request
        }

        let fixture = makeFixture()
        let firstWebView = try await makeBrowserSessionShowingTestPage(fixture)
        let secondWebView = try await makeBrowserSessionShowingTestPage(fixture)

        let first = try await post(from: firstWebView)
        let second = try await post(from: secondWebView)
        try await loadTestPage(in: firstWebView)
        let afterReload = try await post(from: firstWebView)

        XCTAssertNotEqual(first.identifier, second.identifier,
                          "Notifications from two sessions have different identifiers")
        XCTAssertNotEqual(first.identifier, afterReload.identifier,
                          "Notifications from two loads of a page have different identifiers")
        XCTAssertNotEqual(second.identifier, afterReload.identifier)
    }
}
