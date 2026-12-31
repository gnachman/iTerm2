//
//  PTYSession+Preview.swift
//  iTerm2
//
//  Pictures of a session's contents for the previews in Open Quickly, in AI
//  Chat's session picker, and in the Control-Tab Switcher's tab previews, and
//  for the scripting API's screenshots.
//

import AppKit
import WebKit

extension PTYSession {
    /// The web view that shows a browser session's page, or nil for a
    /// terminal session.
    @objc var previewWebView: WKWebView? {
        guard isBrowserSession() else {
            return nil
        }
        return view?.browserViewController?.webView
    }

    /// Calls `completion` on the main thread with a picture of the session's
    /// contents, or with nil when none can be made. A browser session's page
    /// is drawn by its web view, which the terminal snapshot does not see, so
    /// its picture is taken from the web view and arrives after this method
    /// returns. A terminal session's picture is passed before it returns.
    @objc(requestPreviewSnapshot:)
    func requestPreviewSnapshot(_ completion: @escaping (NSImage?) -> Void) {
        // Its current contents are good enough for a preview.
        requestSnapshot(waitForScreenUpdates: false, completion: completion)
    }

    /// Calls `completion` on the main thread with PNG data for a picture of
    /// the session's visible contents, for the scripting API, or with nil when
    /// none can be made. As with `requestPreviewSnapshot`, a browser session's
    /// picture arrives after this method returns. A script may have just
    /// changed the page, so when the web view is on screen the picture waits
    /// for the page's pending changes to be drawn.
    @objc(requestScreenshotPNGData:)
    func requestScreenshotPNGData(_ completion: @escaping (Data?) -> Void) {
        let wait = previewWebView.map { Self.webViewWillUpdateScreen($0) } ?? false
        requestSnapshot(waitForScreenUpdates: wait) { image in
            completion(image.flatMap { iTermAnnotatedScreenshot.pngData(from: $0) })
        }
    }

    /// Whether `webView` is drawn on screen, so that a snapshot waiting for a
    /// screen update will finish. One in no window, in a window that is not
    /// visible, or in a tab that is not selected may never update.
    static func webViewWillUpdateScreen(_ webView: WKWebView) -> Bool {
        guard let window = webView.window else {
            return false
        }
        return window.isVisible &&
            window.occlusionState.contains(.visible) &&
            !webView.isHiddenOrHasHiddenAncestor
    }

    private func requestSnapshot(waitForScreenUpdates: Bool,
                                 completion: @escaping (NSImage?) -> Void) {
        guard let webView = previewWebView, webView.bounds.width > 0, webView.bounds.height > 0 else {
            completion(terminalContentSnapshot())
            return
        }
        let configuration = WKSnapshotConfiguration()
        configuration.rect = webView.bounds
        // Waiting for a screen update never finishes for a web view that is
        // not on screen, so callers ask for it only when it is.
        configuration.afterScreenUpdates = waitForScreenUpdates
        webView.takeSnapshot(with: configuration) { image, error in
            if image == nil {
                DLog("Snapshot of \(self) failed: \(String(describing: error))")
            }
            completion(image)
        }
    }
}
