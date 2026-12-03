//
//  iTermStatusIndicatingTextFieldCell.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 5/28/19.
//

import AppKit

// A text field cell that keeps its text clear of a status icon, such as a
// warning sign, drawn at its right edge.
@objc(iTermStatusIndicatingTextFieldCell)
class iTermStatusIndicatingTextFieldCell: NSTextFieldCell {
    // The width kept free at the right edge. A cell starts at 23 points,
    // the width of the warning icon, whether it is made in code or loaded
    // from a nib.
    @objc var rightInset: CGFloat = 23

    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        var result = super.drawingRect(forBounds: rect)
        result.size.width -= rightInset
        return result
    }
}
