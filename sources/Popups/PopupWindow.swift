//
//  PopupWindow.swift
//  iTerm
//
//  Created by George Nachman on 12/27/13.
//
//

import AppKit

// The borderless, transparent panel that holds a popup list (autocomplete,
// command history, pasteboard history and recent directories). The popups'
// nibs name this class as their window's custom class.
@objc(PopupWindow)
class PopupWindow: NSPanel {
    // The terminal window the popup belongs to. It is made key and ordered
    // front after the popup closes, unless the popup was shut down first.
    @objc var owningWindow: NSWindow?

    // When true, closing the popup closes it at once and leaves the window
    // order alone.
    private var isShutDown = false

    // Nib loading creates the window through this initializer too. Whatever
    // style mask is asked for, the popup is borderless.
    override init(contentRect: NSRect,
                  styleMask style: NSWindow.StyleMask,
                  backing backingStoreType: NSWindow.BackingStoreType,
                  defer flag: Bool) {
        super.init(contentRect: contentRect,
                   styleMask: .borderless,
                   backing: backingStoreType,
                   defer: flag)
        collectionBehavior = .moveToActiveSpace
        isOpaque = false
    }

    override var canBecomeKey: Bool {
        return true
    }

    override var canBecomeMain: Bool {
        return true
    }

    // Key events go to the popup's window controller, which handles
    // navigation and typing in the list. With no window controller the event
    // is dropped rather than passed along the responder chain.
    override func keyDown(with event: NSEvent) {
        windowController?.keyDown(with: event)
    }

    // Makes the next close happen at once, without touching the window order.
    @objc func shutdown() {
        it_betaAssert(Thread.isMainThread, "-[PopupWindow shutdown] runs on the main thread only")
        isShutDown = true
    }

    @objc func closeWithoutAdjustingWindowOrder() {
        it_betaAssert(Thread.isMainThread, "-[PopupWindow closeWithoutAdjustingWindowOrder] runs on the main thread only")
        super.close()
    }

    override func close() {
        if isShutDown {
            closeWithoutAdjustingWindowOrder()
        } else {
            // The OS sends a hotkey window to the background if it is open
            // and in all spaces, so the hotkey window is made key before the
            // popup closes. Doing that here confuses the OS into making two
            // windows key, so it is done on the next pass of the run loop.
            // The popup controller cancels this request when it shuts down.
            perform(#selector(twiddleKeyWindow), with: self, afterDelay: 0)
        }
    }

    @objc private func twiddleKeyWindow() {
        it_betaAssert(Thread.isMainThread, "-[PopupWindow twiddleKeyWindow] runs on the main thread only")
        (NSApplication.shared.delegate as? iTermApplicationDelegate)?.makeHotKeyWindowKeyIfOpen()
        super.close()
        owningWindow?.makeKeyAndOrderFront(self)
    }

    // The hotkey window code asks the key window this by selector. A popup
    // over a hotkey window must not make the hotkey window hide.
    @objc func autoHidesHotKeyWindow() -> Bool {
        return false
    }
}
