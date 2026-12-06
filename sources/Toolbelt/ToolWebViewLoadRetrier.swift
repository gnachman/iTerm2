//
//  ToolWebViewLoadRetrier.swift
//  iTerm2
//

import Foundation
import WebKit

// A toolbelt web view usually shows a page served by a script on localhost. When the script
// restarts it registers its tool again, which reloads the page, often before its server is
// listening. That load fails, and without a retry the tool would stay blank until the user hid it
// and showed it again. This keeps retrying a load of the tool's URL that could not reach the
// server, backing off, until one gets through or a new load replaces it. A failed load of any other
// page, such as a link the user followed, is left alone.
@objc(iTermToolWebViewLoadRetrier)
final class ToolWebViewLoadRetrier: NSObject, WKNavigationDelegate {
    private static let initialDelay: TimeInterval = 0.25
    private static let maximumDelay: TimeInterval = 8

    private var delay = ToolWebViewLoadRetrier.initialDelay
    private var pendingRetry: DispatchWorkItem?
    // The navigation that loads the tool's URL, from the latest call to `didStart(_:)`.
    private var toolNavigation: WKNavigation?
    private let reload: () -> Void

    // `reload` loads the tool's URL again and passes the navigation to `didStart(_:)`. It is not
    // called after the retrier is freed.
    @objc
    init(reload: @escaping () -> Void) {
        self.reload = reload
        super.init()
    }

    deinit {
        pendingRetry?.cancel()
    }

    // Call before starting a load that isn't a retry. It cancels any pending retry and starts the
    // backoff over.
    @objc
    func reset() {
        pendingRetry?.cancel()
        pendingRetry = nil
        delay = Self.initialDelay
    }

    // Call with what WKWebView.load(_:) returned for each load of the tool's URL.
    @objc(didStartNavigation:)
    func didStart(_ navigation: WKNavigation?) {
        toolNavigation = navigation
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        delay = Self.initialDelay
    }

    func webView(_ webView: WKWebView,
                 didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        let nsError = error as NSError
        // A cancelled load was replaced by another one, which is the one that matters. Errors from
        // other domains (such as WebKit's own policy errors) won't be cured by trying again.
        guard let navigation, navigation === toolNavigation,
              nsError.domain == NSURLErrorDomain,
              nsError.code != NSURLErrorCancelled else {
            DLog("Not retrying failed navigation \(String(describing: navigation)): \(nsError)")
            return
        }
        scheduleRetry(after: nsError)
    }

    private func scheduleRetry(after error: NSError) {
        pendingRetry?.cancel()
        let retryDelay = delay
        delay = min(delay * 2, Self.maximumDelay)
        DLog("Load failed with \(error). Retry in \(retryDelay)s")
        let item = DispatchWorkItem { [weak self] in
            guard let self else {
                return
            }
            self.pendingRetry = nil
            self.reload()
        }
        pendingRetry = item
        DispatchQueue.main.asyncAfter(deadline: .now() + retryDelay, execute: item)
    }
}
