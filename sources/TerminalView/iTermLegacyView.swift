//
//  iTermLegacyView.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 2/5/21.
//

import AppKit

// The view a session draws its text into when the GPU renderer is not in use.
// It draws nothing itself: its delegate draws the session's contents into it.
@objc(iTermLegacyView)
class iTermLegacyView: NSView {
    @objc weak var delegate: iTermLegacyViewDelegate?

    override func draw(_ dirtyRect: NSRect) {
        // NSIntersectionRect gives NSZeroRect when the rectangles do not
        // overlap or only share an edge, where CGRect's intersection(_:)
        // gives the null rectangle or an empty one on the shared edge. The
        // delegate is given the zero rectangle in those cases.
        let clipped = NSIntersectionRect(dirtyRect, bounds)
        delegate?.legacyView(self, draw: clipped)
    }

    override var isFlipped: Bool {
        return true
    }

    // This view draws only until the GPU renderer has a frame to show, but its
    // layer would keep the drawing (which AppKit records as a display list with
    // many small allocations) for as long as the session lives. Hiding the view
    // frees that drawing, and showing it again asks for a fresh one.
    override var isHidden: Bool {
        get {
            return super.isHidden
        }
        set {
            let changed = newValue != isHidden
            super.isHidden = newValue
            guard changed else {
                return
            }
            if newValue {
                layer?.contents = nil
            } else {
                needsDisplay = true
            }
        }
    }

    // Both accessors forward to NSView unchanged. The override gives this
    // class its own -setNeedsDisplay:, where a breakpoint stops only for
    // requests to redraw this view.
    override var needsDisplay: Bool {
        get {
            return super.needsDisplay
        }
        set {
            super.needsDisplay = newValue
        }
    }
}
