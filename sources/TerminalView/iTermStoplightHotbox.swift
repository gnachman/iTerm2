//
//  iTermStoplightHotbox.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 8/7/18.
//

import AppKit

// The area in the top left corner of a window without a title bar where the
// window's close, minimize and zoom buttons appear when the mouse enters it.
// The delegate decides whether the buttons are revealed. While they are not,
// clicks pass through the hotbox to whatever is beneath it.
@objc(iTermStoplightHotbox)
class iTermStoplightHotbox: NSView {
    @objc weak var delegate: iTermStoplightHotboxDelegate?

    // While revealed, the hotbox claims clicks in its bounds. The delegate may
    // change this while the mouse is inside, e.g., to collapse or expand it.
    @objc var revealed = false

    // How far the hotbox's contents are shifted left, past its leading edge.
    // The frame (and thus the tracking area) stays put so sliding the contents
    // out doesn't move the hotbox out from under the mouse.
    @objc var slideOffset: CGFloat = 0 {
        didSet {
            setBoundsOrigin(NSPoint(x: slideOffset, y: 0))
            needsDisplay = true
        }
    }

    private var trackingArea: NSTrackingArea?

    // The paths are built on the first draw, from the frame's size at that
    // time, and reused for every later draw.
    private var fillPath: NSBezierPath?
    private var strokePath: NSBezierPath?

    // Whether a mouseEntered: has arrived without its mouseExited:. AppKit can
    // send a second mouseEntered: without an exit in between, and that one is
    // ignored.
    private var mouseInside = false

    override func draw(_ dirtyRect: NSRect) {
        let paths = cachedPaths()
        delegate?.stoplightHotboxColor().set()
        paths.fill.fill()

        delegate?.stoplightHotboxOutlineColor().set()
        paths.stroke.stroke()
    }

    // Returns the fill and stroke paths, building them the first time. The
    // fill covers the frame with its bottom right corner rounded. The stroke
    // runs down the right edge, around the corner and along the bottom edge.
    private func cachedPaths() -> (fill: NSBezierPath, stroke: NSBezierPath) {
        if let fillPath, let strokePath {
            return (fillPath, strokePath)
        }
        let fill = NSBezierPath()
        fill.move(to: .zero)
        let maxY = frame.size.height
        let maxX = frame.size.width - 0.5
        let minY: CGFloat = 0.5
        fill.line(to: NSPoint(x: 0, y: maxY))
        fill.line(to: NSPoint(x: maxX, y: maxY))
        let radius: CGFloat = 4
        fill.line(to: NSPoint(x: maxX, y: minY + radius))
        fill.curve(to: NSPoint(x: maxX - radius, y: minY),
                   controlPoint1: NSPoint(x: maxX, y: minY + radius / 2),
                   controlPoint2: NSPoint(x: maxX - radius / 2, y: minY))
        fill.line(to: NSPoint(x: 0, y: minY))

        let stroke = NSBezierPath()
        stroke.move(to: NSPoint(x: maxX, y: maxY))
        stroke.line(to: NSPoint(x: maxX, y: minY + radius))
        stroke.curve(to: NSPoint(x: maxX - radius, y: minY),
                     controlPoint1: NSPoint(x: maxX, y: minY + radius / 2),
                     controlPoint2: NSPoint(x: maxX - radius / 2, y: minY))
        stroke.line(to: NSPoint(x: 0, y: minY))

        fillPath = fill
        strokePath = stroke
        return (fill, stroke)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // The tracking area is created only once. Because it tracks the
        // visible rect, it follows changes to the frame without being
        // replaced, and it ignores the bounds origin, which slideOffset
        // changes. Replacing it while the mouse is inside, as would happen on
        // every frame of a slide, would send a spurious mouseEntered:.
        if trackingArea != nil {
            return
        }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .activeAlways, .cursorUpdate, .inVisibleRect],
                                  owner: self,
                                  userInfo: nil)
        trackingArea = area
        addTrackingArea(area)
    }

    // AppKit doesn't send mouseExited: when the view is hidden or leaves the
    // window with the mouse inside it, so forget the mouse then. Otherwise the
    // next mouseEntered: would be ignored as a duplicate.
    override func viewDidHide() {
        super.viewDidHide()
        forgetMouse()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        forgetMouse()
    }

    @objc private func forgetMouse() {
        mouseInside = false
        revealed = false
    }

    override func cursorUpdate(with event: NSEvent) {
        if revealed {
            NSCursor.arrow.set()
        }
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        if mouseInside {
            return
        }
        mouseInside = true
        // A drag that comes in from outside, with a button held down, does
        // not reveal the hotbox.
        if NSEvent.pressedMouseButtons != 0 {
            return
        }
        revealed = delegate?.stoplightHotboxMouseEnter() ?? false
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if !mouseInside {
            return
        }
        mouseInside = false
        revealed = false
        delegate?.stoplightHotboxMouseExit()
    }

    override var mouseDownCanMoveWindow: Bool {
        return false
    }

    // AppKit sends this private NSView method to a view in the title bar area
    // to learn the rectangle in which a click should not move the window.
    @objc(_opaqueRectForWindowMoveWhenInTitlebar)
    func _opaqueRectForWindowMoveWhenInTitlebar() -> NSRect {
        return bounds
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if revealed {
            return super.hitTest(point)
        }
        return nil
    }

    override func mouseDown(with event: NSEvent) {
        let hitLocation = superview?.superview?.convert(event.locationInWindow, from: nil) ?? .zero
        let hitView = superview?.hitTest(hitLocation)

        let handleDrag = (delegate?.stoplightHotboxCanDrag() ?? false) && hitView === self
        if handleDrag {
            trackClickForWindowMove(event)
            return
        }

        super.mouseDown(with: event)
    }

    @objc private func trackClickForWindowMove(_ event: NSEvent) {
        window?.performDrag(with: event)
    }
}
