//
//  PasteView.swift
//  iTerm
//
//  Created by George Nachman on 3/12/13.
//
//

import AppKit

/// The root view of the old-style drop-down that shows a paste's progress,
/// loaded from PasteView.xib. It is flipped, shows the arrow cursor, and draws
/// a background with rounded bottom corners.
@objc(PasteView)
class PasteView: NSView {
    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }

    override var isFlipped: Bool {
        true
    }

    override func draw(_ dirtyRect: NSRect) {
        // Only the frame's size is used. The path always starts at this
        // view's origin.
        let path = NSBezierPath.smoothPathAroundBottom(ofFrame: frame)
        if let terminal = window?.windowController as? PseudoTerminal {
            // The terminal window chooses the fill: its tab bar's color, or,
            // when the tab bar is hidden outside full screen, the window
            // background color with a dark gray outline.
            terminal.fill(path)
        } else {
            NSColor.windowBackgroundColor.set()
            path.fill()
        }

        super.draw(dirtyRect)
    }
}

/// The root view of the drop-down that shows a paste's progress, loaded from
/// MinimalPasteView.xib. It draws nothing itself: when its nib finishes
/// loading it puts a visual effect view, inset by 9 points, behind its other
/// subviews.
@objc(MinimalPasteView)
class MinimalPasteView: NSView {
    /// The background, made in `awakeFromNib()`. A view not loaded from a nib
    /// has none.
    private var effectView: NSVisualEffectView?

    override func awakeFromNib() {
        // insetBy(dx:dy:) gives the null rectangle for a view less than 18
        // points wide or high. The nib makes this view 323 by 60 points, and
        // nothing in the app makes it smaller.
        let effectView = NSVisualEffectView(frame: bounds.insetBy(dx: 9, dy: 9))
        effectView.wantsLayer = true
        effectView.blendingMode = .withinWindow
        effectView.material = .sheet
        effectView.state = .active
        effectView.layer?.cornerRadius = 6
        effectView.layer?.borderColor = NSColor.gray.cgColor
        effectView.layer?.borderWidth = 1
        self.effectView = effectView
        addSubview(effectView, positioned: .below, relativeTo: subviews.first)
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        effectView?.frame = bounds.insetBy(dx: 9, dy: 9)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }

    override func draw(_ dirtyRect: NSRect) {
        // The effect view is the whole background, so this view draws nothing.
    }
}
