//
//  iTermBackgroundColorView.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 2/24/20.
//

import AppKit

// A view that paints its layer with a background color. The color's alpha is
// computed from the view's transparency and blend (how much a background
// image below it should show through), so that the view and an image view
// under it together give the transparency and blend the user chose. In a
// full screen window the transparency is ignored, and with no blend the color
// is opaque there. The view does not make its own layer; its owner gives it
// one.
@objc(iTermBackgroundColorView)
class iTermBackgroundColorView: NSView {
    @objc var backgroundColor: NSColor? {
        didSet {
            updateBackgroundColor()
        }
    }

    // How much an image below this view should show through it, from 0 (none)
    // to 1 (only the image).
    @objc var blend: CGFloat = 0 {
        didSet {
            updateBackgroundColor()
        }
    }

    // The target transparency of this view and the image below it together,
    // from 0 (opaque) to 1 (transparent).
    @objc var transparency: CGFloat = 0 {
        didSet {
            updateBackgroundColor()
        }
    }

    // Only a view made with -init follows full screen transitions; one made
    // with -initWithFrame: or from a coder does not observe them.
    @objc convenience init() {
        self.init(frame: .zero)
        // Every window's transitions are observed, not only those of the
        // window this view is in.
        let center = NotificationCenter.default
        center.addObserver(self,
                           selector: #selector(fullScreenDidChange(_:)),
                           name: NSWindow.didEnterFullScreenNotification,
                           object: nil)
        center.addObserver(self,
                           selector: #selector(fullScreenDidChange(_:)),
                           name: NSWindow.didExitFullScreenNotification,
                           object: nil)
    }

    override var description: String {
        let color = backgroundColor.map { String(describing: $0) } ?? "(null)"
        return String(format: "<%@: %p frame=%@ hidden=%@ alpha=%@ backgroundColor=%@>",
                      NSStringFromClass(type(of: self)),
                      self,
                      NSStringFromRect(frame),
                      isHidden ? "YES" : "no",
                      NSNumber(value: Double(alphaValue)),
                      color)
    }

    @objc(fullScreenDidChange:)
    func fullScreenDidChange(_ notification: Notification?) {
        updateBackgroundColor()
    }

    @objc func inFullScreenWindow() -> Bool {
        return window?.styleMask.contains(.fullScreen) ?? false
    }

    override func viewDidMoveToWindow() {
        updateBackgroundColor()
    }

    // The alpha for the background color. Subclasses may override this, and
    // updateBackgroundColor uses whatever the view's class returns.
    @objc func desiredAlphaValue() -> CGFloat {
        let fullScreen = inFullScreenWindow()
        if fullScreen && blend == 0 {
            // A full screen window without a background image is opaque.
            return 1
        }
        return iTermAlphaValueForTopView(fullScreen ? 0 : transparency, blend)
    }

    @objc func updateBackgroundColor() {
        // The alpha is computed even when there is no color, so that a
        // subclass's override runs on every update.
        let alpha = desiredAlphaValue()
        let color = backgroundColor?.withAlphaComponent(alpha)
        DLog("Set background color to \(color.map { String(describing: $0) } ?? "(null)")")
        layer?.backgroundColor = color?.cgColor
    }
}

// The background color view behind a session's terminal content.
@objc(iTermSessionBackgroundColorView)
class iTermSessionBackgroundColorView: iTermBackgroundColorView {
    override func desiredAlphaValue() -> CGFloat {
        let a = super.desiredAlphaValue()
        DLog("\(self) alpha=\(NSNumber(value: Double(a))), transparency=\(NSNumber(value: Double(transparency))), blend=\(NSNumber(value: Double(blend))), fullscreen=\(NSNumber(value: inFullScreenWindow()))")
        return a
    }
}

// The background color view drawn behind legacy scrollers.
@objc(iTermScrollerBackgroundColorView)
class iTermScrollerBackgroundColorView: iTermBackgroundColorView {
}
