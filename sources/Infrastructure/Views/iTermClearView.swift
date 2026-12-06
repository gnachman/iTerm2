//
//  iTermClearView.swift
//  iTerm2
//
//  Created by George Nachman on 7/8/15.
//

import AppKit

// A view that draws nothing and makes the window it moves into transparent.
// The popup windows use it as their content view.
@objc(iTermClearView)
class iTermClearView: SolidColorView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        color = NSColor.clear
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        color = NSColor.clear
    }

    // Swift requires this initializer because SolidColorView declares it in
    // the iTermSolidColorView protocol. It only calls SolidColorView's
    // version. That version calls NSView's -initWithFrame: directly and
    // skips init(frame:) above, so a view made with it keeps the color it
    // is given instead of starting clear.
    required init(frame frameRect: NSRect, color: NSColor?) {
        super.init(frame: frameRect, color: color)
    }

    override func viewDidMoveToWindow() {
        window?.backgroundColor = NSColor.clear
        super.viewDidMoveToWindow()
    }

    override func draw(_ dirtyRect: NSRect) {
    }
}
