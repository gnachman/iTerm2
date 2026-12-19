//
//  iTermFlexibleView.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 10/2/18.
//

import AppKit

// Every tab's view: it holds the tab's root split view, and later its floating panes.
//
// In a native tab the root fills the container. In a tmux tab the root can be smaller than the
// container, which fills the space around it with `color`. A nil color draws nothing.
@objc(iTermFlexibleView)
class iTermFlexibleView: NSView {
    // The color that fills the space around the root. Setting it asks for a
    // redraw.
    @objc var color: NSColor? {
        didSet {
            needsDisplay = true
        }
    }

    // The tab's root split view. Only its frame is left unpainted.
    @objc weak var rootView: NSView?

    // When true, the root is laid out to fill the bounds whenever the container resizes.
    @objc var rootFillsBounds = false

    // Called after the container's size changes, with the old size.
    @objc var sizeDidChange: ((NSSize) -> Void)?

    private var flippedValue = false

    @objc(initWithFrame:color:)
    init(frame: NSRect, color: NSColor?) {
        // Property observers do not run for assignments in the class's own
        // initializer, so this does not ask for a redraw.
        self.color = color
        super.init(frame: frame)
    }

    // NSView's initializers still make a view with no color.
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    override var description: String {
        return String(format: "<%@: %p frame=%@ isHidden=%@ alphaValue=%@>",
                      NSStringFromClass(type(of: self)),
                      self,
                      NSStringFromRect(frame),
                      NSNumber(value: isHidden),
                      NSNumber(value: Double(alphaValue)))
    }

    override var isFlipped: Bool {
        return flippedValue
    }

    @objc(setFlipped:)
    func setFlipped(_ value: Bool) {
        flippedValue = value
    }

    override func draw(_ insaneRect: NSRect) {
        guard let color else {
            super.draw(insaneRect)
            return
        }
        // NSIntersectionRect gives the zero rectangle for a rectangle with a
        // negative width or height, where CGRect's intersection(_:) would
        // standardize it first and give a rectangle to fill.
        let dirtyRect = NSIntersectionRect(insaneRect, bounds)
        color.setFill()
        // The color can be translucent. Copying replaces the pixels with it,
        // where the default operation would blend it over what is there.
        dirtyRect.fill(using: .copy)

        // Draw around the root.
        if let rootView, rootView.superview === self {
            NSColor.clear.set()
            rootView.frame.fill(using: .copy)
        }

        super.draw(insaneRect)
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        layoutRootIfNeeded()
        if let sizeDidChange, oldSize != bounds.size {
            sizeDidChange(oldSize)
        }
    }

    // With rootFillsBounds, makes the root's frame equal the bounds.
    @objc func layoutRootIfNeeded() {
        guard rootFillsBounds, let rootView, rootView.superview === self else {
            return
        }
        // NSEqualRects compares the four values as they are. CGRect's ==
        // standardizes rectangles with a negative width or height first, so
        // it would find such a frame equal to bounds that cover the same area
        // and leave the frame as it was.
        if !NSEqualRects(rootView.frame, bounds) {
            rootView.frame = bounds
        }
    }

    override func resize(withOldSuperviewSize oldSize: NSSize) {
        DLog("\(self) resized \(NSStringFromSize(oldSize)) -> \(NSStringFromSize(frame.size)):\n\(Thread.callStackSymbols)")
        super.resize(withOldSuperviewSize: oldSize)
    }
}
