//
//  iTermBorderlessSearchFieldCell.swift
//  iTerm2
//
//  The cell of an iTermSearchField (iTermSearchFieldCell is the find bar’s). It can leave out the
//  bezel, for a field drawn on something else, like glass. The field stays bezeled so AppKit lays
//  it out as usual: unbezeled, it edits text across the whole field, over the magnifying glass and
//  the clear button. It also scrolls to follow typing, which a search field made in code
//  doesn’t do.
//

import AppKit

@objc(iTermBorderlessSearchFieldCell)
final class iTermBorderlessSearchFieldCell: NSSearchFieldCell {
    @objc var drawsBezel = true {
        didSet {
            controlView?.needsDisplay = true
        }
    }

    override init(textCell string: String) {
        super.init(textCell: string)
        // One line that scrolls to follow typing. A search field made in code doesn't, so long
        // text ran past the visible part of the field.
        isScrollable = true
    }

    required init(coder: NSCoder) {
        super.init(coder: coder)
    }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        if drawsBezel {
            super.draw(withFrame: cellFrame, in: controlView)
        } else {
            drawInterior(withFrame: cellFrame, in: controlView)
        }
    }
}

extension iTermSearchField {
    // NSControl.init(frame:) builds its cell from cellClass.
    override open class var cellClass: AnyClass? {
        get { iTermBorderlessSearchFieldCell.self }
        set { _ = newValue }
    }
}
