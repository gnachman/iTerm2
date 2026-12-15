//
//  WebGeolocationRequestTests.swift
//  ModernTests
//
//  Web pages in browser sessions ask for the position through a script
//  that numbers its requests and watches from 1 in every frame of every
//  page, while one handler in the app serves every browser of a user. A
//  request or watch in one browser or frame must therefore never replace,
//  answer or stop one in another. Nothing is put on screen: each web view
//  lives in a window that is never ordered in, Core Location is never
//  started, and the tests deliver the positions themselves.
//

import CoreLocation
import WebKit
import XCTest
@testable import iTerm2SharedARC

final class WebGeolocationRequestTests: XCTestCase {
    private var managers = [iTermBrowserManager]()
    // Holds each web view so that it has a window, as it does in a session.
    // The windows are never ordered in.
    private var windows = [NSWindow]()
    // Fulfilled once for each message from a page that the handler has
    // finished acting on.
    private var expectedMessages: XCTestExpectation?

    // The origin of the test page, which is loaded from a string with this as
    // its base URL. The .invalid top-level domain never resolves, so any fetch
    // from it fails at once without using the network.
    private static let webPageOrigin = "https://web-geolocation-requests.invalid"

    // A generous bound on how long a page waits for a position that should
    // come. Only a failing test waits this long.
    private static let positionWaitMilliseconds = 10000

    // MARK: - Helpers

    // Waits until the page's title becomes `title`.
    @MainActor
    private func waitForTitle(_ title: String, in webView: WKWebView) async {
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
    }

    // Grants geolocation permission to the test page's origin for the
    // in-memory browser user, keeps Core Location from starting, and undoes
    // both when the test ends.
    @MainActor
    private func prepare() async throws {
        try XCTSkipUnless(iTermBrowserGateway.browserAllowed(checkIfNo: true), "Browser plugin not installed")
        await iTermBrowserPermissionManager(user: .devNull).savePermissionDecision(origin: Self.webPageOrigin,
                                                                                   permissionType: .geolocation,
                                                                                   decision: .granted)
        iTermBrowserGeolocationHandler.coreLocationIsDetachedForTesting = true
        iTermBrowserGeolocationHandler.messageHandledRecorderForTesting = { [weak self] _ in
            self?.expectedMessages?.fulfill()
        }
        addTeardownBlock { @MainActor [weak self] in
            iTermBrowserGeolocationHandler.messageHandledRecorderForTesting = nil
            iTermBrowserGeolocationHandler.coreLocationIsDetachedForTesting = false
            await iTermBrowserPermissionManager(user: .devNull).resetPermission(origin: Self.webPageOrigin,
                                                                                 permissionType: .geolocation)
            // Tear the web views down as a closing session does, so that the
            // shared geolocation handler forgets their watches before the
            // next test.
            for manager in self?.managers ?? [] {
                manager.webViewWillBeTornDown()
            }
            self?.managers.removeAll()
            for window in self?.windows ?? [] {
                window.contentView = nil
            }
            self?.windows.removeAll()
        }
    }

    // A browser with an in-memory user showing the test page, whose web view
    // is in a window that is never ordered in.
    @MainActor
    private func makeBrowserShowingTestPage() async throws -> iTermBrowserManager {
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
        try await loadTestPage(in: manager)
        return manager
    }

    // Loads the test page into the browser's web view, replacing what it
    // shows, and waits for it to be ready.
    @MainActor
    private func loadTestPage(in manager: iTermBrowserManager) async throws {
        // The title is changed first so that waiting for the new page's title
        // cannot be satisfied by a page that was already loaded.
        _ = try? await manager.webView.callAsyncJavaScript("document.title = 'reloading';", contentWorld: .page)
        let pageURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/WebGeolocation/geolocation-requests.html")
        let html = try String(contentsOf: pageURL, encoding: .utf8)
        manager.webView.loadHTMLString(html, baseURL: try XCTUnwrap(URL(string: Self.webPageOrigin + "/")))
        await waitForTitle("waiting", in: manager.webView)
    }

    @MainActor
    private var handler: iTermBrowserGeolocationHandler {
        get throws {
            return try XCTUnwrap(iTermBrowserGeolocationHandler.instance(for: .devNull))
        }
    }

    // Runs `body` as the body of an async function in the page and returns
    // its result.
    @MainActor
    @discardableResult
    private func run(_ body: String,
                     in manager: iTermBrowserManager,
                     arguments: [String: Any] = [:]) async throws -> Any? {
        return try await manager.webView.callAsyncJavaScript(body, arguments: arguments, contentWorld: .page)
    }

    // Runs `body`, which makes pages send `count` messages to the
    // geolocation handler, and waits until the handler has acted on all of
    // them.
    @MainActor
    private func waitForMessages(_ count: Int, sentBy body: @MainActor () async throws -> Void) async throws {
        let handled = expectation(description: "The handler acts on \(count) messages")
        handled.expectedFulfillmentCount = count
        expectedMessages = handled
        try await body()
        await fulfillment(of: [handled], timeout: 30)
        expectedMessages = nil
    }

    // Delivers a position with the latitude `latitude` to the geolocation
    // handler, as Core Location would.
    @MainActor
    private func deliverPosition(latitude: Double) throws {
        let handler = try XCTUnwrap(iTermBrowserGeolocationHandler.instance(for: .devNull))
        handler.locationManager(CLLocationManager(),
                                didUpdateLocations: [CLLocation(latitude: latitude, longitude: 20)])
    }

    @MainActor
    private func nextWatchedPosition(in manager: iTermBrowserManager, frame: Bool = false) async throws -> String? {
        let target = frame ? "frameWindow()." : ""
        return try await run("return await \(target)nextWatchedPosition(milliseconds);",
                             in: manager,
                             arguments: ["milliseconds": Self.positionWaitMilliseconds]) as? String
    }

    // MARK: - Two browsers

    // Two browsers that each watch the position both get every update. Each
    // page's first watch has the ID 1.
    @MainActor
    func testWatchesInTwoBrowsersBothGetUpdates() async throws {
        try await prepare()
        let first = try await makeBrowserShowingTestPage()
        let second = try await makeBrowserShowingTestPage()
        try await waitForMessages(2) {
            let firstID = try await run("return startWatch();", in: first)
            let secondID = try await run("return startWatch();", in: second)
            XCTAssertEqual(firstID as? Int, 1)
            XCTAssertEqual(secondID as? Int, 1)
        }

        try deliverPosition(latitude: 10)

        let firstPosition = try await nextWatchedPosition(in: first)
        let secondPosition = try await nextWatchedPosition(in: second)
        XCTAssertEqual(firstPosition, "10")
        XCTAssertEqual(secondPosition, "10")
    }

    // Two browsers that each ask for the position at the same time both get
    // an answer. Each page's first request has the ID 1.
    @MainActor
    func testRequestsFromTwoBrowsersAtOnceBothGetAnswers() async throws {
        try await prepare()
        let first = try await makeBrowserShowingTestPage()
        let second = try await makeBrowserShowingTestPage()
        let wait = ["milliseconds": Self.positionWaitMilliseconds]
        try await waitForMessages(2) {
            try await run("startRequest(milliseconds);", in: first, arguments: wait)
            try await run("startRequest(milliseconds);", in: second, arguments: wait)
        }

        try deliverPosition(latitude: 11)

        let firstAnswer = try await run("return await answer();", in: first) as? String
        let secondAnswer = try await run("return await answer();", in: second) as? String
        XCTAssertEqual(firstAnswer, "11")
        XCTAssertEqual(secondAnswer, "11")
    }

    // A browser that stops its watch leaves another browser's watch with the
    // same ID running.
    @MainActor
    func testStoppingAWatchInOneBrowserLeavesAnotherBrowsersWatch() async throws {
        try await prepare()
        let first = try await makeBrowserShowingTestPage()
        let second = try await makeBrowserShowingTestPage()
        try await waitForMessages(2) {
            try await run("return startWatch();", in: first)
            try await run("return startWatch();", in: second)
        }
        try await waitForMessages(1) {
            try await run("stopWatch();", in: second)
        }

        try deliverPosition(latitude: 12)

        let firstPosition = try await nextWatchedPosition(in: first)
        XCTAssertEqual(firstPosition, "12")
    }

    // MARK: - Two frames

    // A page and its iframe that each watch the position both get every
    // update.
    @MainActor
    func testWatchesInAPageAndItsIframeBothGetUpdates() async throws {
        try await prepare()
        let manager = try await makeBrowserShowingTestPage()
        let loaded = try await run("return await addFrame();", in: manager)
        XCTAssertEqual(loaded as? String, "loaded")
        try await waitForMessages(2) {
            let pageID = try await run("return startWatch();", in: manager)
            let frameID = try await run("return frameWindow().startWatch();", in: manager)
            XCTAssertEqual(pageID as? Int, 1)
            XCTAssertEqual(frameID as? Int, 1)
        }

        try deliverPosition(latitude: 13)

        let pagePosition = try await nextWatchedPosition(in: manager)
        let framePosition = try await nextWatchedPosition(in: manager, frame: true)
        XCTAssertEqual(pagePosition, "13")
        XCTAssertEqual(framePosition, "13")
    }

    // A page and its iframe that ask for the position at the same time both
    // get an answer.
    @MainActor
    func testRequestsFromAPageAndItsIframeAtOnceBothGetAnswers() async throws {
        try await prepare()
        let manager = try await makeBrowserShowingTestPage()
        let loaded = try await run("return await addFrame();", in: manager)
        XCTAssertEqual(loaded as? String, "loaded")
        let wait = ["milliseconds": Self.positionWaitMilliseconds]
        try await waitForMessages(2) {
            try await run("startRequest(milliseconds);", in: manager, arguments: wait)
            try await run("frameWindow().startRequest(milliseconds);", in: manager, arguments: wait)
        }

        try deliverPosition(latitude: 14)

        let pageAnswer = try await run("return await answer();", in: manager) as? String
        let frameAnswer = try await run("return await frameWindow().answer();", in: manager) as? String
        XCTAssertEqual(pageAnswer, "14")
        XCTAssertEqual(frameAnswer, "14")
    }

    // An iframe that stops its watch leaves the page's watch with the same
    // ID running.
    @MainActor
    func testStoppingAWatchInAnIframeLeavesThePagesWatch() async throws {
        try await prepare()
        let manager = try await makeBrowserShowingTestPage()
        let loaded = try await run("return await addFrame();", in: manager)
        XCTAssertEqual(loaded as? String, "loaded")
        try await waitForMessages(2) {
            try await run("return startWatch();", in: manager)
            try await run("return frameWindow().startWatch();", in: manager)
        }
        try await waitForMessages(1) {
            try await run("frameWindow().stopWatch();", in: manager)
        }

        try deliverPosition(latitude: 15)

        let pagePosition = try await nextWatchedPosition(in: manager)
        XCTAssertEqual(pagePosition, "15")
    }

    // MARK: - Documents that go away

    // A page that watches the position and is reloaded, and watches again,
    // gets each update once: the old document's watch is forgotten when the
    // new document replaces it.
    @MainActor
    func testAReloadedPagesWatchGetsEachUpdateOnce() async throws {
        try await prepare()
        let manager = try await makeBrowserShowingTestPage()
        try await waitForMessages(1) {
            try await run("return startWatch();", in: manager)
        }
        try await loadTestPage(in: manager)
        try await waitForMessages(1) {
            try await run("return startWatch();", in: manager)
        }
        XCTAssertEqual(try handler.numberOfOperations(for: manager.webView), 1)

        try deliverPosition(latitude: 17)
        try deliverPosition(latitude: 18)

        let first = try await nextWatchedPosition(in: manager)
        let second = try await nextWatchedPosition(in: manager)
        XCTAssertEqual(first, "17")
        XCTAssertEqual(second, "18")
    }

    // When a browser's web view is torn down, as when its tab closes, its
    // watches are forgotten and location updates stop.
    @MainActor
    func testTearingDownAWebViewForgetsItsWatches() async throws {
        try await prepare()
        let manager = try await makeBrowserShowingTestPage()
        try await waitForMessages(1) {
            try await run("return startWatch();", in: manager)
        }
        XCTAssertEqual(try handler.numberOfOperations(for: manager.webView), 1)
        XCTAssertTrue(try handler.isUpdatingLocation)

        manager.webViewWillBeTornDown()

        XCTAssertEqual(try handler.numberOfOperations(for: manager.webView), 0)
        XCTAssertFalse(try handler.isUpdatingLocation)
    }

    // An iframe that watches the position, gets a new document, and watches
    // again gets each update once.
    @MainActor
    func testAnIframeThatNavigatesGetsEachUpdateOnce() async throws {
        try await prepare()
        let manager = try await makeBrowserShowingTestPage()
        let loaded = try await run("return await addFrame();", in: manager)
        XCTAssertEqual(loaded as? String, "loaded")
        try await waitForMessages(1) {
            try await run("return frameWindow().startWatch();", in: manager)
        }
        let renavigated = try await run("return await renavigateFrame();", in: manager)
        XCTAssertEqual(renavigated as? String, "loaded")
        try await waitForMessages(1) {
            try await run("return frameWindow().startWatch();", in: manager)
        }

        try deliverPosition(latitude: 19)
        try deliverPosition(latitude: 20)

        let first = try await nextWatchedPosition(in: manager, frame: true)
        let second = try await nextWatchedPosition(in: manager, frame: true)
        XCTAssertEqual(first, "19")
        XCTAssertEqual(second, "20")
    }

    // Location updates stop when the last watch is stopped.
    @MainActor
    func testLocationUpdatesStopWithTheLastWatch() async throws {
        try await prepare()
        let manager = try await makeBrowserShowingTestPage()
        try await waitForMessages(1) {
            try await run("return startWatch();", in: manager)
        }
        XCTAssertTrue(try handler.isUpdatingLocation)

        try await waitForMessages(1) {
            try await run("stopWatch();", in: manager)
        }

        XCTAssertEqual(try handler.numberOfOperations(for: manager.webView), 0)
        XCTAssertFalse(try handler.isUpdatingLocation)
    }

    // A watch that the page stops right after starting it, before the app
    // has acted on either message, is not left running: the app acts on the
    // stop after the start, as the page sent them.
    @MainActor
    func testAWatchStoppedAtOnceIsNotLeftRunning() async throws {
        try await prepare()
        let manager = try await makeBrowserShowingTestPage()

        try await waitForMessages(2) {
            try await run("startAndStopWatch();", in: manager)
        }

        XCTAssertEqual(try handler.numberOfOperations(for: manager.webView), 0)
        XCTAssertFalse(try handler.isUpdatingLocation)
    }

    // A page shown again from the back-forward cache keeps its script and
    // its watches, while the app forgot them when the main frame committed
    // the next page. The script registers its watches again when the page
    // is shown again, so they get updates, each once. The cache restore is
    // stood in for by forgetting the web view's operations, as a commit
    // does, and dispatching the event the page gets when it comes back.
    @MainActor
    func testAWatchComesBackWithAPageRestoredFromTheBackForwardCache() async throws {
        try await prepare()
        let manager = try await makeBrowserShowingTestPage()
        try await waitForMessages(1) {
            try await run("return startWatch();", in: manager)
        }
        try handler.forgetOperations(for: manager.webView)
        XCTAssertEqual(try handler.numberOfOperations(for: manager.webView), 0)

        try await waitForMessages(1) {
            try await run("window.dispatchEvent(new PageTransitionEvent('pageshow', { persisted: true }));",
                          in: manager)
        }
        XCTAssertEqual(try handler.numberOfOperations(for: manager.webView), 1)

        try deliverPosition(latitude: 21)
        try deliverPosition(latitude: 22)

        let first = try await nextWatchedPosition(in: manager)
        let second = try await nextWatchedPosition(in: manager)
        XCTAssertEqual(first, "21")
        XCTAssertEqual(second, "22")
    }

    // MARK: - The standard API

    // The error that a request's error callback gets carries the
    // GeolocationPositionError constants, as does the class that the page
    // script exposes as window.PositionError.
    @MainActor
    func testAPositionErrorHasTheStandardConstants() async throws {
        try await prepare()
        let manager = try await makeBrowserShowingTestPage()
        let constants = try await run("return await errorConstants(milliseconds);",
                                      in: manager,
                                      arguments: ["milliseconds": Self.positionWaitMilliseconds])
        XCTAssertEqual(constants as? String, "1 2 3 1 2 3")
    }
}
