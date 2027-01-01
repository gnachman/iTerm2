//
//  iTermGenericStatusBarContainer.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 8/12/18.
//

import AppKit

// What an iTermGenericStatusBarContainer asks of the view that owns it. SessionView and
// iTermRootTerminalView adopt it.
@objc(iTermGenericStatusBarContainer)
protocol iTermGenericStatusBarContainerProtocol: NSObjectProtocol {
    func genericStatusBarContainerBackgroundColor() -> NSColor
    // The pane the status bar belongs to, for focus follows mouse.
    func genericStatusBarContainerFocusFollowsMousePane() -> PaneFocusFollowsMousePane?
}

// The titlebar-material view behind the status bar.
@objc(iTermStatusBarBacking)
private class iTermStatusBarBacking: NSVisualEffectView {
}

// Holds a status bar that is not in a session's title bar: the one at the bottom of a session and
// the window's shared status bar. The status bar's view runs along the bottom edge at the status
// bar's height, over a titlebar-material backing view.
@objc(iTermGenericStatusBarContainer)
class iTermGenericStatusBarContainer: NSView, iTermStatusBarContainer {
    @objc weak var delegate: iTermGenericStatusBarContainerProtocol?

    // Made the first time the container moves to a window.
    private var backing: iTermStatusBarBacking?

    // Setting the view controller moves its view into this container, in front of the others,
    // even when it is the same view controller as before.
    var statusBarViewController: iTermStatusBarViewController? {
        didSet {
            // A view that was moved to another superview since it was set is left where it is.
            if let oldView = oldValue?.view, containsDescendant(oldView) {
                oldView.removeFromSuperview()
            }
            if let statusBarViewController {
                addSubview(statusBarViewController.view)
            }
            layoutStatusBar()
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        addFocusFollowsMouseTrackingArea()
    }

    // A container decoded from an archive gets no layer settings and no tracking area, because
    // only init(frame:) sets them up.
    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        layoutStatusBar()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutStatusBar()
    }

    private func layoutStatusBar() {
        let rect = NSRect(x: 0, y: 0, width: frame.size.width, height: iTermGetStatusBarHeight())
        backing?.frame = rect
        statusBarViewController?.view.frame = rect
    }

    override func draw(_ dirtyRect: NSRect) {
        // NSIntersectionRect gives the zero rectangle where the two do not overlap, where
        // CGRect.intersection(_:) would give the null rectangle.
        let rect = NSIntersectionRect(dirtyRect, bounds)
        delegate?.genericStatusBarContainerBackgroundColor().set()
        // The copy operation replaces the pixels, so a translucent background color stays
        // translucent instead of being blended over what was drawn before.
        rect.fill(using: .copy)
    }

    private func updateBackingVisible() {
        switch iTermPreferencesTabStyle(rawValue: iTermPreferences.int(forKey: kPreferenceKeyTabStyle)) {
        case .TAB_STYLE_MINIMAL:
            backing?.isHidden = true
        case .TAB_STYLE_DARK,
             .TAB_STYLE_LIGHT,
             .TAB_STYLE_AUTOMATIC,
             .TAB_STYLE_COMPACT,
             .TAB_STYLE_DARK_HIGH_CONTRAST,
             .TAB_STYLE_LIGHT_HIGH_CONTRAST:
            backing?.isHidden = false
        default:
            // A value the enumeration does not name leaves the backing as it was.
            break
        }
    }

    override var wantsDefaultClipping: Bool {
        return false
    }

    // NSView's implementation does nothing, so this does not call it.
    override func viewDidMoveToWindow() {
        if backing == nil {
            let backing = iTermStatusBarBacking()
            backing.wantsLayer = true
            backing.layer?.masksToBounds = false
            backing.autoresizesSubviews = false
            backing.blendingMode = .withinWindow
            backing.material = .titlebar
            backing.state = .active
            self.backing = backing
            updateBackingVisible()
            it_insertSubview(backing, at: 0)
            iTermPreferenceDidChangeNotification.subscribe(self) { [weak self] notification in
                if notification.key == kPreferenceKeyTabStyle {
                    self?.updateBackingVisible()
                }
            }
        }
        let center = NotificationCenter.default
        center.removeObserver(self)
        if let window {
            center.addObserver(self,
                               selector: #selector(redraw),
                               name: NSWindow.didBecomeKeyNotification,
                               object: window)
            center.addObserver(self,
                               selector: #selector(redraw),
                               name: NSWindow.didResignKeyNotification,
                               object: window)
        }
        center.addObserver(self,
                           selector: #selector(redraw),
                           name: NSApplication.didBecomeActiveNotification,
                           object: nil)
        center.addObserver(self,
                           selector: #selector(redraw),
                           name: NSApplication.didResignActiveNotification,
                           object: nil)
    }

    @objc private func redraw() {
        needsDisplay = true
    }

    // MARK: - Focus follows mouse

    // The window's status bar is outside every pane, so it belongs to the session it shows.
    override var it_focusFollowsMouseOwningPane: PaneFocusFollowsMousePane? {
        return delegate?.genericStatusBarContainerFocusFollowsMousePane()
    }

    // No pane's tracking area covers the window's status bar, so focus follows mouse needs its
    // own to notice the pointer moving onto or off of it.
    private func addFocusFollowsMouseTrackingArea() {
        let options: NSTrackingArea.Options = [.mouseEnteredAndExited,
                                               .mouseMoved,
                                               .activeAlways,
                                               .enabledDuringMouseDrag,
                                               .inVisibleRect]
        addTrackingArea(NSTrackingArea(rect: .zero, options: options, owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        DLog("mouseEntered \(self)")
        PaneFocusFollowsMouse.shared.pointerMoved()
    }

    override func mouseExited(with event: NSEvent) {
        DLog("mouseExited \(self)")
        PaneFocusFollowsMouse.shared.pointerMoved()
    }

    override func mouseMoved(with event: NSEvent) {
        let focusFollowsMouse = PaneFocusFollowsMouse.shared
        if let pane = it_focusFollowsMouseOwningPane, focusFollowsMouse.wantsPointerMovement(for: pane) {
            // Moving onto the search field happens without an entered event.
            focusFollowsMouse.pointerMoved()
        }
    }
}
