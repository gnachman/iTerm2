//
//  SessionPreviewBrowserSnapshotTests.swift
//  ModernTests
//
//  The previews in Open Quickly and in AI Chat's session picker show a
//  picture of a session's contents, and a tab's preview shows each of its
//  panes. For a browser session the picture is of its web page. The web page
//  here is a solid red page in a web view in a window that is never ordered
//  in, so nothing is put on screen.
//

import XCTest
import WebKit
@testable import iTerm2SharedARC

// A session whose preview web view is chosen by the test, standing in for a
// browser session, whose web view belongs to its browser view controller.
private final class SessionWithPreviewWebView: PTYSession {
    var webViewForTest: WKWebView?

    override var previewWebView: WKWebView? {
        return webViewForTest
    }
}

private final class NavigationWaiter: NSObject, WKNavigationDelegate {
    var expectation: XCTestExpectation?

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        expectation?.fulfill()
    }
}

final class SessionPreviewBrowserSnapshotTests: XCTestCase {
    private var window: NSWindow?
    private var tabViewItems = [NSTabViewItem]()
    private let waiter = NavigationWaiter()

    override func tearDown() {
        window?.close()
        window = nil
        tabViewItems.removeAll()
        super.tearDown()
    }

    // Loads a page that is red from edge to edge into a web view of the given
    // size, in a window that is never shown.
    private func makeRedWebView(size: NSSize) -> WKWebView {
        let frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: frame,
                              styleMask: [.borderless],
                              backing: .buffered,
                              defer: false)
        window.isReleasedWhenClosed = false
        let webView = WKWebView(frame: frame)
        window.contentView = webView
        self.window = window
        webView.navigationDelegate = waiter
        let loaded = expectation(description: "page loaded")
        waiter.expectation = loaded
        webView.loadHTMLString("<html><body style='margin:0;background:rgb(255,0,0)'></body></html>",
                               baseURL: nil)
        wait(for: [loaded], timeout: 60)
        return webView
    }

    private func makeSession(webView: WKWebView?) -> SessionWithPreviewWebView {
        let session = SessionWithPreviewWebView(synthetic: false)!
        session.view = SessionView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        session.webViewForTest = webView
        return session
    }

    // The color at the middle of `image`, in sRGB.
    private func centerColor(of image: NSImage) throws -> NSColor {
        let width = 8
        let height = 8
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,
                                                 pixelsWide: width,
                                                 pixelsHigh: height,
                                                 bitsPerSample: 8,
                                                 samplesPerPixel: 4,
                                                 hasAlpha: true,
                                                 isPlanar: false,
                                                 colorSpaceName: .deviceRGB,
                                                 bytesPerRow: 0,
                                                 bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: width, height: height),
                   from: .zero,
                   operation: .copy,
                   fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        let color = try XCTUnwrap(rep.colorAt(x: width / 2, y: height / 2))
        return try XCTUnwrap(color.usingColorSpace(.sRGB))
    }

    private func assertRed(_ image: NSImage?,
                           file: StaticString = #filePath,
                           line: UInt = #line) throws {
        let image = try XCTUnwrap(image, "No picture was made", file: file, line: line)
        let color = try centerColor(of: image)
        XCTAssertGreaterThan(color.redComponent, 0.8, "\(color)", file: file, line: line)
        XCTAssertLessThan(color.greenComponent, 0.2, "\(color)", file: file, line: line)
        XCTAssertLessThan(color.blueComponent, 0.2, "\(color)", file: file, line: line)
    }

    func testABrowserSessionsPreviewShowsItsWebPage() throws {
        let session = makeSession(webView: makeRedWebView(size: NSSize(width: 400, height: 300)))
        let done = expectation(description: "picture made")
        var picture: NSImage?
        session.requestPreviewSnapshot { image in
            picture = image
            done.fulfill()
        }
        wait(for: [done], timeout: 60)
        try assertRed(picture)
    }

    // The Control-Tab Switcher previews tabs that are not selected, whose web
    // views are in no window.
    func testABrowserSessionsPreviewShowsItsWebPageWhenItsWebViewIsInNoWindow() throws {
        let webView = makeRedWebView(size: NSSize(width: 400, height: 300))
        webView.removeFromSuperview()
        XCTAssertNil(webView.window)
        let session = makeSession(webView: webView)
        let done = expectation(description: "picture made")
        var picture: NSImage?
        session.requestPreviewSnapshot { image in
            picture = image
            done.fulfill()
        }
        wait(for: [done], timeout: 60)
        try assertRed(picture)
    }

    func testATerminalSessionsPreviewIsMadeBeforeTheRequestReturns() {
        let session = makeSession(webView: nil)
        var called = false
        session.requestPreviewSnapshot { _ in
            called = true
        }
        XCTAssertTrue(called)
    }

    // The scripting API's screenshot of a browser session used to be a picture
    // of the empty terminal behind the page.
    func testABrowserSessionsScreenshotShowsItsWebPage() throws {
        let session = makeSession(webView: makeRedWebView(size: NSSize(width: 400, height: 300)))
        let done = expectation(description: "screenshot made")
        var png: Data?
        session.requestScreenshotPNGData { data in
            png = data
            done.fulfill()
        }
        wait(for: [done], timeout: 60)
        try assertRed(NSImage(data: XCTUnwrap(png)))
    }

    // Waiting for a screen update would hang a screenshot of a web view that
    // is not drawn on screen.
    func testAScreenshotDoesNotWaitForScreenUpdatesOfAWebViewInNoWindow() {
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        XCTAssertFalse(PTYSession.webViewWillUpdateScreen(webView))
    }

    func testAScreenshotDoesNotWaitForScreenUpdatesOfAWebViewInAWindowNotShown() {
        let webView = makeRedWebView(size: NSSize(width: 400, height: 300))
        XCTAssertNotNil(webView.window)
        XCTAssertFalse(PTYSession.webViewWillUpdateScreen(webView))
    }

    func testATerminalSessionsScreenshotIsMadeBeforeTheRequestReturns() {
        let session = makeSession(webView: nil)
        var called = false
        session.requestScreenshotPNGData { _ in
            called = true
        }
        XCTAssertTrue(called)
    }

    func testATabsPreviewShowsTheWebPageOfABrowserPane() throws {
        let session = makeSession(webView: makeRedWebView(size: NSSize(width: 400, height: 300)))
        let tab = try XCTUnwrap(PTYTab(session: session, parentWindow: nil))
        // A tab lays out its panes in its root view, which starts with no size.
        tab.rootView.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        let item = NSTabViewItem(identifier: tab)
        tabViewItems.append(item)
        tab.tabViewItem = item
        let done = expectation(description: "picture made")
        var picture: NSImage?
        tab.requestContentSnapshot { image in
            picture = image
            done.fulfill()
        }
        wait(for: [done], timeout: 60)
        try assertRed(picture)
    }
}
