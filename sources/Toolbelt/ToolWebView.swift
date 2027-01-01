//
//  ToolWebView.swift
//  iTerm2
//
//  Created by George Nachman on 11/9/16.
//
//

import AppKit
import WebKit

// Copies the console.log output and uncaught errors of a toolbelt web page into the retrospective
// log. WKUserContentController keeps its script message handlers strongly, so this is an object
// of its own that does not refer to the tool: were the tool the handler, the web view's
// configuration would keep the tool alive and the tool would never be freed.
@objc(iTermLoggingScriptMessageHandler)
class iTermLoggingScriptMessageHandler: NSObject, WKScriptMessageHandler {
    @objc var identifier: String?

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        if message.name == ToolWebView.loggerName {
            // The body is formatted as an Objective-C object, so a dictionary, which
            // window.onerror posts, is written with NSDictionary's description and not Swift's
            // dictionary description.
            RLog("console.log for \(identifier ?? "(null)"): \(redacted: message.body as AnyObject, or: "[message]")")
        }
    }
}

// A dynamic toolbelt tool: it shows the web page at the URL a script registered. The toolbelt
// creates it with init(frame:url:identifier:), and it loads its URL again whenever the script
// registers the tool with the same identifier.
@objc(ToolWebView)
class ToolWebView: NSView, ToolbeltTool {
    // The name of the script message handler the injected script posts to.
    static let loggerName = "logger"

    // Replaces console.log with one that also posts its arguments, joined by spaces, to the
    // logger handler, and posts each uncaught error to it.
    private static let loggingScript = [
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

    private let webView: WKWebView
    private let url: URL?
    // The identifier the script registered the tool with.
    private let toolIdentifier: String?
    private let messageHandler = iTermLoggingScriptMessageHandler()
    private let contentController: WKUserContentController

    // The web view keeps its navigation delegate weakly, so this property is what keeps the
    // retrier alive. The retrier's reload closure holds the tool weakly, so the two do not keep
    // each other alive.
    private lazy var loadRetrier = ToolWebViewLoadRetrier { [weak self] in
        self?.startLoad()
    }

    @objc static var supportedProfileTypes: ProfileType {
        return [.browser, .terminal]
    }

    required init(frame: NSRect, url: URL?, identifier: String?) {
        let configuration = WKWebViewConfiguration()
        configuration.applicationNameForUserAgent = "iTerm2"
        let prefs = WKPreferences()
        prefs.javaScriptCanOpenWindowsAutomatically = false
        configuration.preferences = prefs
        configuration.userContentController = WKUserContentController()
        configuration.websiteDataStore = WKWebsiteDataStore.default()

        // developerExtrasEnabled is not public API, so key-value coding raises if WebKit ever
        // stops answering the key.
        do {
            try ObjCTry {
                prefs.setValue(true, forKey: "developerExtrasEnabled")
            }
        } catch {
            let exception = (error as NSError).userInfo[NSUnderlyingErrorKey] ?? error
            RLog("When setting developerExtrasEnabled: \(exception)")
        }

        // The web view is made before super.init, when the tool's bounds cannot be read yet.
        // They will have a zero origin and the frame's size, so the web view starts out filling
        // the tool.
        webView = WKWebView(frame: NSRect(origin: .zero, size: frame.size),
                            configuration: configuration)
        contentController = configuration.userContentController
        self.url = url
        toolIdentifier = identifier
        super.init(frame: frame)

        messageHandler.identifier = description
        contentController.add(messageHandler, name: Self.loggerName)
        contentController.addUserScript(WKUserScript(source: Self.loggingScript,
                                                     injectionTime: .atDocumentStart,
                                                     forMainFrameOnly: false))

        addSubview(webView)

        NotificationCenter.default.addObserver(self,
                                               selector: #selector(didRegister(_:)),
                                               name: .iTermToolbeltDidRegisterDynamicTool,
                                               object: nil)

        webView.navigationDelegate = loadRetrier
        loadURL()
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    deinit {
        contentController.removeScriptMessageHandler(forName: Self.loggerName)
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func loadURL() {
        loadRetrier.reset()
        RLog("\(self): load \(redacted: url.map(String.init(describing:)) ?? "(null)", or: "[url]")")
        startLoad()
    }

    // The retrier calls this directly so that its backoff carries on.
    @objc private func startLoad() {
        // With no URL, the tool loads an empty request. It has no URL, as a request made from a
        // nil URL has none.
        let request = url.map { URLRequest(url: $0) } ?? (NSURLRequest() as URLRequest)
        loadRetrier.didStart(webView.load(request))
    }

    func minimumHeight() -> CGFloat {
        return 15
    }

    @objc func relayout() {
        webView.frame = bounds
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        webView.frame = bounds
    }

    @objc private func didRegister(_ notification: Notification) {
        // Compared as NSString, so the identifier must match the registered one in its exact
        // UTF-16 units, not merely be canonically equivalent to it.
        if NSObject.object(notification.object as? NSObject, isEqualTo: toolIdentifier as NSString?) {
            loadURL()
        }
    }
}
