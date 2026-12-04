//
//  StatusItemPopoverPresenter.swift
//  iTerm2SharedARC
//

import AppKit

// Shows a popover below a status item that was just added to the menu bar.
//
// The system places a new status item some time after the item is created, and may move the item's
// window more than once on the way: first with zero height, then off screen or partway down,
// before the window reaches the menu bar. NSPopover declines to show relative to a view in a window
// of zero height, and an open popover does not follow its view's window when the window moves.
// So the presenter waits until the window has a nonzero height and overlaps a screen before
// showing the popover, and shows it again each time the window moves, until `invalidate()` is
// called. While the window is off every screen (for example, while a menu bar that hides itself is
// hidden) the popover is closed, and it comes back when the window returns.
@objc(iTermStatusItemPopoverPresenter)
class StatusItemPopoverPresenter: NSObject {
    private let popover: NSPopover
    private let statusItem: NSStatusItem
    private var observers = [NSObjectProtocol]()

    @objc(initWithPopover:statusItem:)
    init(popover: NSPopover, statusItem: NSStatusItem) {
        self.popover = popover
        self.statusItem = statusItem
        super.init()
        if let window = statusItem.button?.window {
            for name in [NSWindow.didResizeNotification, NSWindow.didMoveNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name,
                                                                        object: window,
                                                                        queue: nil) { [weak self] _ in
                    self?.showIfPlaced()
                })
            }
        } else {
            DLog("The status item has no button or no window, so the popover will never be shown")
        }
        showIfPlaced()
    }

    deinit {
        removeObservers()
    }

    // Stops following the status item's window and closes the popover.
    @objc
    func invalidate() {
        removeObservers()
        popover.close()
    }

    private func removeObservers() {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
    }

    // Shows the popover, or moves it if it is already open, provided the status item's window has
    // been placed on a screen. Closes the popover while the window is off every screen.
    private func showIfPlaced() {
        guard let button = statusItem.button, let window = button.window else {
            DLog("The status item has no button or no window")
            return
        }
        let frame = window.frame
        DLog("Status item window frame=\(frame) screens=\(NSScreen.screens.map { $0.frame }) popoverShown=\(popover.isShown)")
        guard frame.height > 0 else {
            DLog("The status item window has zero height, so it has not been placed yet")
            return
        }
        guard NSScreen.screens.contains(where: { $0.frame.intersects(frame) }) else {
            DLog("The status item window is off every screen")
            if popover.isShown {
                popover.close()
            }
            return
        }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }
}
