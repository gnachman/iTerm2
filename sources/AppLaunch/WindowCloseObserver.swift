//
//  WindowCloseObserver.swift
//  iTerm2SharedARC
//

import AppKit

// Calls a handler once when a window closes. It keeps itself alive until then
// or until it's invalidated.
//
// AppKit doesn't call a sheet's completion handler if the window it's attached
// to closes, so anything that must happen when a sheet goes away needs this too.
final class WindowCloseObserver: NSObject {
    private var handler: (() -> Void)?
    private var keepAlive: WindowCloseObserver?

    init(window: NSWindow, handler: @escaping () -> Void) {
        self.handler = handler
        super.init()
        keepAlive = self
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(windowWillClose(_:)),
                                               name: NSWindow.willCloseNotification,
                                               object: window)
    }

    func invalidate() {
        NotificationCenter.default.removeObserver(self)
        handler = nil
        keepAlive = nil
    }

    @objc private func windowWillClose(_ notification: Notification) {
        let handler = self.handler
        invalidate()
        handler?()
    }
}
