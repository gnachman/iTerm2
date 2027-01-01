//
//  ToolWebViewTests.swift
//  ModernTests
//
//  Characterization tests for ToolWebView, the toolbelt tool that shows a web
//  page a script registered, and for iTermLoggingScriptMessageHandler, which
//  copies the page's console.log output into the retrospective log.
//
//  The toolbelt finds the tool's class by name, asks whether its instances
//  answer -initWithFrame:URL:identifier:, and creates it with that
//  initializer, so the tests do the same through the ToolbeltTool protocol.
//  The web view is the tool's one subview, and its configuration is read from
//  it. Every tool loads about:blank, so nothing touches the network and no
//  test waits for a page to load. Loads are observed through the web view's
//  URL, which is set as soon as a load starts, and through the line the tool
//  writes to the retrospective log for each load.
//

import XCTest
import WebKit
@testable import iTerm2SharedARC

// A script message with a chosen name and body. WebKit creates real ones only
// when a page posts a message, which would need a loaded page.
private final class ToolWebViewFakeScriptMessage: WKScriptMessage {
    private let fakeName: String
    private let fakeBody: Any

    init(name: String, body: Any) {
        fakeName = name
        fakeBody = body
        super.init()
    }

    override var name: String { fakeName }
    override var body: Any { fakeBody }
}

// A message handler that does nothing, used to probe whether a content
// controller already has a handler with a given name.
private final class ToolWebViewProbeHandler: NSObject, WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
    }
}

final class ToolWebViewTests: XCTestCase {
    private let frame = NSRect(x: 0, y: 0, width: 240, height: 320)
    private let url = URL(string: "about:blank")
    private let loggerName = "logger"
    private let registrationNotification =
        Notification.Name("iTermToolbeltDidRegisterDynamicToolNotification")

    // The script the tool adds to every page, as one line of JavaScript.
    private let expectedUserScript = [
        "(function() {",
        "  const oldLog = console.log;",
        "  console.log = function(...args) {",
        "    window.webkit.messageHandlers.logger.postMessage(args.map(String).join(' '));",
        "    oldLog.apply(console, args);",
        "  };",
        "})();",
        "window.onerror = function(message, source, lineno, colno, error) {",
        "    const payload = {",
        "        message: String(message),",
        "        source: String(source),",
        "        lineno: lineno,",
        "        colno: colno,",
        "        stack: error && error.stack ? String(error.stack) : null",
        "    };",
        "    window.webkit.messageHandlers.logger.postMessage(payload);",
        "};"
    ].joined()

    private func unitClass() throws -> ToolbeltTool.Type {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString("ToolWebView"))
        return try XCTUnwrap(cls as? ToolbeltTool.Type)
    }

    // Creates the tool as -[iTermToolbeltView addToolWithName:] does for a
    // dynamic tool.
    private func makeTool(identifier: String = UUID().uuidString) throws -> NSView {
        let cls = try unitClass()
        let tool: ToolbeltTool? = cls.init(frame: frame, url: url, identifier: identifier)
        return try XCTUnwrap(tool as? NSView)
    }

    private func webView(of tool: NSView) throws -> WKWebView {
        XCTAssertEqual(tool.subviews.count, 1)
        return try XCTUnwrap(tool.subviews.first as? WKWebView)
    }

    private func occurrences(of marker: String) -> Int {
        let log = iTermRetrospectiveLogString() ?? ""
        return log.components(separatedBy: marker).count - 1
    }

    private func loadMarker(for tool: NSView) -> String {
        return "\(tool.description): load "
    }

    // True when the content controller refuses another handler with the
    // logger's name, which it does only while one is registered.
    private func loggerHandlerIsRegistered(in controller: WKUserContentController) -> Bool {
        do {
            try ObjCTry {
                controller.add(ToolWebViewProbeHandler(), name: loggerName)
            }
        } catch {
            return true
        }
        controller.removeScriptMessageHandler(forName: loggerName)
        return false
    }

    // MARK: - How the toolbelt reaches the class

    // -[iTermToolbeltView classIsDynamic:] treats a tool class as dynamic
    // when its instances answer -initWithFrame:URL:identifier: and the class
    // does not answer +isDynamic with NO. The toolbelt also compares
    // registered classes with the class object to tell dynamic tools apart.
    func testTheToolbeltTreatsTheClassAsADynamicTool() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString("ToolWebView"))
        let viewClass = try XCTUnwrap(cls as? NSView.Type)
        XCTAssertTrue(class_conformsToProtocol(cls, ToolbeltTool.self))
        XCTAssertTrue(viewClass.instancesRespond(to: NSSelectorFromString("initWithFrame:URL:identifier:")))
        // The class answers +respondsToSelector: from its metaclass's methods.
        let metaclass: AnyClass = try XCTUnwrap(object_getClass(cls))
        XCTAssertFalse(class_respondsToSelector(metaclass, NSSelectorFromString("isDynamic")))
    }

    func testSupportedProfileTypesAreBrowserAndTerminal() throws {
        let cls = try unitClass()
        XCTAssertEqual(cls.supportedProfileTypes.rawValue,
                       ProfileType.browser.rawValue | ProfileType.terminal.rawValue)
    }

    // MARK: - The web view

    func testTheWebViewFillsTheToolAndIsConfiguredForTheToolbelt() throws {
        let tool = try makeTool()
        let webView = try webView(of: tool)
        XCTAssertEqual(webView.frame, tool.bounds)
        XCTAssertEqual(tool.bounds, NSRect(origin: .zero, size: frame.size))

        let configuration = webView.configuration
        XCTAssertEqual(configuration.applicationNameForUserAgent, "iTerm2")
        XCTAssertFalse(configuration.preferences.javaScriptCanOpenWindowsAutomatically)
        XCTAssertTrue(configuration.websiteDataStore === WKWebsiteDataStore.default())
        let developerExtras = try ObjCTry {
            configuration.preferences.value(forKey: "developerExtrasEnabled") as? Bool
        }
        XCTAssertEqual(developerExtras, true)

        let delegate = try XCTUnwrap(webView.navigationDelegate as? NSObject)
        XCTAssertEqual(NSStringFromClass(type(of: delegate)), "iTermToolWebViewLoadRetrier")
    }

    func testTheToolStartsLoadingItsURLAndLogsTheLoad() throws {
        let identifier = UUID().uuidString
        let tool = try makeTool(identifier: identifier)
        let webView = try webView(of: tool)
        XCTAssertEqual(webView.url, url)
        let marker = loadMarker(for: tool)
        let line = marker + (gDebugLogging.boolValue ? (url?.absoluteString ?? "") : "[url]")
        XCTAssertGreaterThanOrEqual(occurrences(of: line), 1)
    }

    func testTheScriptIsAddedToEveryFrameAtDocumentStart() throws {
        let tool = try makeTool()
        let controller = try webView(of: tool).configuration.userContentController
        XCTAssertEqual(controller.userScripts.count, 1)
        let script = try XCTUnwrap(controller.userScripts.first)
        XCTAssertEqual(script.source, expectedUserScript)
        XCTAssertEqual(script.injectionTime, .atDocumentStart)
        XCTAssertFalse(script.isForMainFrameOnly)
    }

    func testTheLoggerHandlerIsRegisteredWhileTheToolExists() throws {
        let tool = try makeTool()
        let controller = try webView(of: tool).configuration.userContentController
        XCTAssertTrue(loggerHandlerIsRegistered(in: controller))
    }

    // MARK: - Layout

    func testMinimumHeightIs15() throws {
        let tool = try makeTool()
        let minimumHeight = try XCTUnwrap(tool as? ToolbeltTool).minimumHeight()
        XCTAssertEqual(minimumHeight, 15)
    }

    func testRelayoutMakesTheWebViewFillTheTool() throws {
        let tool = try makeTool()
        let webView = try webView(of: tool)
        webView.frame = NSRect(x: 3, y: 4, width: 5, height: 6)
        let sent: Void? = try XCTUnwrap(tool as? ToolbeltTool).relayout?()
        XCTAssertNotNil(sent)
        XCTAssertEqual(webView.frame, tool.bounds)
    }

    func testResizingTheToolMakesTheWebViewFillIt() throws {
        let tool = try makeTool()
        let webView = try webView(of: tool)
        webView.frame = NSRect(x: 3, y: 4, width: 5, height: 6)
        tool.setFrameSize(NSSize(width: 100, height: 50))
        XCTAssertEqual(webView.frame, NSRect(x: 0, y: 0, width: 100, height: 50))

        webView.frame = NSRect(x: 3, y: 4, width: 5, height: 6)
        tool.resizeSubviews(withOldSize: NSSize(width: 1, height: 1))
        XCTAssertEqual(webView.frame, tool.bounds)
    }

    // MARK: - Registration notifications

    // The toolbelt posts the notification, by the selector the tool
    // registered, with the identifier of the tool a script registered again.
    // Only the tool with that identifier loads its URL again.
    func testARegistrationOfTheToolsIdentifierReloadsIt() throws {
        let identifier = UUID().uuidString
        let tool = try makeTool(identifier: identifier)
        let marker = loadMarker(for: tool)
        let afterInit = occurrences(of: marker)
        XCTAssertGreaterThanOrEqual(afterInit, 1)

        NotificationCenter.default.post(name: registrationNotification, object: "other-" + identifier)
        XCTAssertEqual(occurrences(of: marker), afterInit)

        NotificationCenter.default.post(name: registrationNotification, object: nil)
        XCTAssertEqual(occurrences(of: marker), afterInit)

        NotificationCenter.default.post(name: registrationNotification, object: identifier)
        XCTAssertEqual(occurrences(of: marker), afterInit + 1)
        XCTAssertEqual(try webView(of: tool).url, url)
    }

    // MARK: - Teardown

    // The content controller keeps its handlers strongly, and the handler does
    // not refer to the tool, so the tool can be freed while the web view's
    // configuration lives on. Freeing the tool removes the logger handler and
    // stops it from observing registrations.
    func testFreeingTheToolRemovesTheLoggerHandlerAndTheObserver() throws {
        let identifier = UUID().uuidString
        weak var weakTool: NSView?
        var controller: WKUserContentController?
        try autoreleasepool {
            let tool = try makeTool(identifier: identifier)
            weakTool = tool
            controller = try webView(of: tool).configuration.userContentController
        }
        XCTAssertNil(weakTool)
        let liveController = try XCTUnwrap(controller)
        XCTAssertFalse(loggerHandlerIsRegistered(in: liveController))

        // NSNotificationCenter stops sending to a freed observer on its own, so no test can see
        // whether deinit removed the observer; this post only shows that nothing crashes.
        NotificationCenter.default.post(name: registrationNotification, object: identifier)
    }

    // MARK: - iTermLoggingScriptMessageHandler

    private func makeHandler(identifier: String) throws -> WKScriptMessageHandler {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString("iTermLoggingScriptMessageHandler"))
        let objectClass = try XCTUnwrap(cls as? NSObject.Type)
        let handler = objectClass.init()
        handler.setValue(identifier, forKey: "identifier")
        XCTAssertEqual(handler.value(forKey: "identifier") as? String, identifier)
        return try XCTUnwrap(handler as? WKScriptMessageHandler)
    }

    func testTheHandlerLogsMessagesSentToTheLogger() throws {
        let identifier = UUID().uuidString
        let handler = try makeHandler(identifier: identifier)
        let marker = "console.log for \(identifier): "
        XCTAssertEqual(occurrences(of: marker), 0)

        handler.userContentController(WKUserContentController(),
                                      didReceive: ToolWebViewFakeScriptMessage(name: loggerName,
                                                                               body: "hello"))
        let expected = marker + (gDebugLogging.boolValue ? "hello" : "[message]")
        XCTAssertEqual(occurrences(of: expected), 1)
    }

    func testTheHandlerIgnoresMessagesSentToOtherNames() throws {
        let identifier = UUID().uuidString
        let handler = try makeHandler(identifier: identifier)
        handler.userContentController(WKUserContentController(),
                                      didReceive: ToolWebViewFakeScriptMessage(name: "Logger",
                                                                               body: "hello"))
        handler.userContentController(WKUserContentController(),
                                      didReceive: ToolWebViewFakeScriptMessage(name: "other",
                                                                               body: "hello"))
        XCTAssertEqual(occurrences(of: "console.log for \(identifier): "), 0)
    }
}
