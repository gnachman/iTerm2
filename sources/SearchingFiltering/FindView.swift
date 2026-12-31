//
//  FindView.swift
//  iTerm2
//
//  The root views of the find bar that drops down over a session. FindView is the old-style
//  bar, loaded from FindView.xib; MinimalFindView is the current one, loaded from
//  MinimalFindView.xib. Both nibs name these classes, so their Objective-C names are fixed.
//

import AppKit

@objc(FindView)
class FindView: NSView {
    // Under focus follows mouse, the pointer anywhere over the find bar focuses its search field.
    override var it_focusFollowsMouseResponder: NSView? {
        return it_firstEditableTextDescendant()
    }

    override var isFlipped: Bool {
        return true
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(NSRect(origin: .zero, size: frame.size), cursor: .arrow)
    }

    override var description: String {
        return findViewDescription(self)
    }

    // Draws a tab-like shape that hangs from the top edge, filled the way the window's
    // PseudoTerminal fills its tab bar, or with the window background color when the view is not
    // in a PseudoTerminal's window.
    override func draw(_ dirtyRect: NSRect) {
        let context = NSGraphicsContext.current
        context?.saveGraphicsState()
        context?.shouldAntialias = true
        let path = NSBezierPath.smoothPathAroundBottom(ofFrame: frame)

        if let term = window?.windowController as? PseudoTerminal {
            term.fill(path)
        } else {
            NSColor.windowBackgroundColor.set()
            path.fill()
        }
        context?.restoreGraphicsState()
    }
}

@objc(MinimalFindViewDelegate)
protocol MinimalFindViewDelegate: NSObjectProtocol {
    func minimalFindViewDidLayout()
}

@objc(MinimalFindView)
class MinimalFindView: NSView {
    @IBOutlet var closeButton: NSButton?
    @IBOutlet weak var delegate: MinimalFindViewDelegate?

    // The rounded translucent background behind the controls, made in awakeFromNib.
    private var visualEffectView: NSVisualEffectView?

    // How far the background is inset from each edge of the view.
    private static let backgroundInset: CGFloat = 9

    // The background's frame for the view's current bounds. NSInsetRect gives a rectangle with
    // a negative width or height when the view is smaller than twice the inset, where
    // CGRect.insetBy(dx:dy:) would give the null rectangle.
    private var backgroundFrame: NSRect {
        return NSInsetRect(bounds, Self.backgroundInset, Self.backgroundInset)
    }

    override func awakeFromNib() {
        closeButton?.image?.isTemplate = true
        closeButton?.alternateImage?.isTemplate = true
        let background = NSVisualEffectView(frame: backgroundFrame)
        visualEffectView = background
        background.wantsLayer = true
        background.blendingMode = .withinWindow
        background.material = .sheet
        background.state = .active
        background.layer?.cornerRadius = 6
        background.layer?.borderColor = NSColor.gray.cgColor
        background.layer?.borderWidth = 1
        addSubview(background, positioned: .below, relativeTo: subviews.first)
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        visualEffectView?.frame = backgroundFrame
        delegate?.minimalFindViewDidLayout()
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(NSRect(origin: .zero, size: frame.size), cursor: .arrow)
    }

    override var description: String {
        return findViewDescription(self)
    }

    // The visual effect view supplies the background, so the view itself draws nothing.
    override func draw(_ dirtyRect: NSRect) {
    }

    // Under focus follows mouse, the pointer anywhere over the find bar focuses its search field.
    override var it_focusFollowsMouseResponder: NSView? {
        return it_firstEditableTextDescendant()
    }
}

// The description both find bar views give for logging: the class, the address, the frame,
// whether the view is hidden and its alpha value. The flag and the alpha are formatted as
// NSNumbers, so a Bool prints as 0 or 1 and a whole alpha such as 1 prints without a fractional
// part.
private func findViewDescription(_ view: NSView) -> String {
    return String(format: "<%@: %p frame=%@ isHidden=%@ alpha=%@>",
                  NSStringFromClass(type(of: view)),
                  view,
                  NSStringFromRect(view.frame),
                  NSNumber(value: view.isHidden),
                  NSNumber(value: Double(view.alphaValue)))
}
