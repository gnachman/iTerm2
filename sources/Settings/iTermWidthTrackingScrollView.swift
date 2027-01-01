//
//  iTermWidthTrackingScrollView.swift
//  iTerm2
//

import AppKit

// A vertically scrolling view whose document view is always exactly as wide as
// the clip view. Whenever the scroll view retiles (it was resized, or the
// scroller style changed because a mouse was plugged in or the Show scroll bars
// setting changed), the document view's width follows. That way a legacy
// scroller never leaves the document wider than what shows, which would let a
// sideways swipe shift it, and switching back never leaves it narrower.
@objc(iTermWidthTrackingScrollView)
class WidthTrackingScrollView: NSScrollView {
    override func tile() {
        super.tile()
        guard let documentView else {
            return
        }
        let width = contentView.bounds.width
        if documentView.frame.width != width {
            documentView.setFrameSize(NSSize(width: width, height: documentView.frame.height))
        }
    }
}
