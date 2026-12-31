//
//  iTermStandardWindowButtonsView.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 8/7/18.
//

import AppKit

// Methods that AppKit's window buttons (the private class _NSThemeWidget)
// have on macOS 26 and later. Declaring them here lets Swift send them, after
// checking that the button responds, through dynamic lookup on AnyObject.
@objc private protocol iTermThemeWidgetMethods {
    func mouseEnteredOrExited()
    func startMonitoringFlagsChanged()
    func stopMonitoringFlagsChanged()
}

// AppKit's close button has this method, which shows the dot that marks a
// window whose document has unsaved changes. The other window buttons lack it.
@objc private protocol iTermDocumentEditedSettable {
    @objc(setDocumentEdited:) func setDocumentEdited(_ documentEdited: Bool)
}

// The view that holds a compact window's close, minimize and zoom buttons in
// place of the title bar's. The buttons ask their superview, through a
// private AppKit method, whether the mouse is over the group of buttons, and
// show their icons only while it is. While the option key is held, the zoom
// button zooms the window instead of toggling full screen.
@objc(iTermStandardWindowButtonsView)
class iTermStandardWindowButtonsView: NSView {
    // Whether the mouse is inside this view, which decides whether the
    // buttons show their icons.
    private var isMouseInGroup = false

    // Whether the option key was down at the last modifier change.
    private var optionModifier = false

    // The tracking area that covers the bounds. It is replaced on every
    // update, so that it follows changes to the view's size.
    private var trackingArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        // The buttons draw differently when the app or their window is
        // inactive, so they are redrawn whenever either changes.
        let center = NotificationCenter.default
        center.addObserver(self,
                           selector: #selector(redraw),
                           name: NSApplication.didBecomeActiveNotification,
                           object: nil)
        center.addObserver(self,
                           selector: #selector(redraw),
                           name: NSApplication.didResignActiveNotification,
                           object: nil)
        center.addObserver(self,
                           selector: #selector(redraw),
                           name: NSWindow.didBecomeKeyNotification,
                           object: nil)
        center.addObserver(self,
                           selector: #selector(redraw),
                           name: NSWindow.didResignKeyNotification,
                           object: nil)
        center.addObserver(self,
                           selector: #selector(documentEditedDidChange(_:)),
                           name: NSNotification.Name(iTermWindowDocumentedEditedDidChange),
                           object: nil)
    }

    // A view made from an archive observes nothing, as NSView's own
    // initializer does.
    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    @objc private func redraw() {
        for subview in subviews {
            subview.needsDisplay = true
        }
    }

    // The first subview that can show the edited state, which is the close
    // button. The result is typed as a view because the subview is not
    // required to be a button.
    @objc private func closeButton() -> NSView? {
        return subviews.first { $0.responds(to: #selector(iTermDocumentEditedSettable.setDocumentEdited(_:))) }
    }

    @objc private func documentEditedDidChange(_ notification: Notification?) {
        guard (notification?.object as AnyObject?) === window else {
            return
        }
        (closeButton() as AnyObject?)?.setDocumentEdited?(window?.isDocumentEdited ?? false)
    }

    // Clicks that land on this view between the buttons, and every click
    // while the view is transparent, pass through to what is beneath it.
    override func hitTest(_ point: NSPoint) -> NSView? {
        if alphaValue == 0 {
            return nil
        }
        let view = super.hitTest(point)
        if view === self {
            return nil
        }
        return view
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .activeAlways],
                                  owner: self,
                                  userInfo: nil)
        trackingArea = area
        addTrackingArea(area)
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        setShowIcons(true)
        if #available(macOS 26, *) {
            // On macOS 26 and later the buttons also need to be told that
            // the mouse arrived, and to start watching the option key
            // themselves.
            for subview in subviews {
                (subview as AnyObject).mouseEnteredOrExited?()
                (subview as AnyObject).startMonitoringFlagsChanged?()
            }
        }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        setShowIcons(false)
        if #available(macOS 26, *) {
            for subview in subviews {
                (subview as AnyObject).mouseEnteredOrExited?()
                (subview as AnyObject).stopMonitoringFlagsChanged?()
            }
        }
    }

    @objc private func setShowIcons(_ mouseInGroup: Bool) {
        if isMouseInGroup == mouseInGroup {
            return
        }
        isMouseInGroup = mouseInGroup
        redraw()
    }

    // Overrides a private AppKit method that the window buttons send to their
    // superview. Returning true makes the buttons show their icons.
    @objc(_mouseInGroup:) private func mouseInGroup(_ button: NSButton?) -> Bool {
        return isMouseInGroup
    }

    // MARK: - Option key handling

    @objc func setOptionModifier(_ optionModifier: Bool) {
        if isMouseInGroup && optionModifier != self.optionModifier {
            redraw()
        }
        self.optionModifier = optionModifier
    }

    // The zoom button's action. The window is zoomed when the option key is
    // down and goes into or out of full screen otherwise.
    @objc func zoomButtonEvent() {
        if optionModifier {
            window?.zoom(self)
        } else {
            window?.toggleFullScreen(self)
        }
    }
}
