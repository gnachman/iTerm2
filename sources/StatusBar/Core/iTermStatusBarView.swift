//
//  iTermStatusBarView.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 6/28/18.
//

import AppKit

// The status bar's own view. It draws a background color, colored ranges behind
// the components and one-point separators between them, and it can show a line
// along the edge that abuts the terminal.
@objc(iTermStatusBarView)
class iTermStatusBarView: NSView {
    // The x offset of each separator, in points.
    @objc var separatorOffsets: [NSNumber]?

    // Colored ranges, each a color and the x offset where its range ends. A range
    // starts where the previous one ended, and the last one reaches the right edge
    // whatever its own offset says.
    @objc var backgroundColors: [iTermTuple<NSColor, NSNumber>]?

    @objc var separatorColor: NSColor?
    @objc var backgroundColor: NSColor?

    // The colored ranges start this far above the bottom edge.
    @objc var verticalOffset: CGFloat = 0

    // When true, draws a 1pt separator line along the edge of the status bar that
    // abuts the terminal content (bottom edge when the status bar is on top, top
    // edge when it is on the bottom). The line is drawn inside the existing bounds
    // so it does not increase the status bar's height.
    @objc var drawsSeparatorBetweenStatusBarAndTerminal = false {
        didSet {
            let value = drawsSeparatorBetweenStatusBarAndTerminal
            if value && edgeSeparator == nil {
                let box = NSBox(frame: .zero)
                edgeSeparator = box
                addSubview(box)
                updateEdgeSeparatorColor()
            }
            edgeSeparator?.isHidden = !value
            needsLayout = true
        }
    }

    // Color of the edge separator. When nil, the system separator color is used
    // (matching the workgroup toolbar in non-minimal themes).
    @objc var edgeSeparatorColor: NSColor? {
        didSet {
            updateEdgeSeparatorColor()
        }
    }

    // A 1pt NSBox separator hugging the edge that abuts the terminal content.
    // Using NSBox (rather than drawing a color in draw(_:)) guarantees the line
    // matches the workgroup toolbar's separators in every theme. It is created the
    // first time the separator is turned on and only hidden afterward.
    private var edgeSeparator: NSBox?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        // The status bar position setting decides which edge the separator hugs.
        // The hosting container is reused (only repositioned) when the position
        // changes, so a layout pass is not guaranteed; react to the change here.
        iTermPreferenceDidChangeNotification.subscribe(self) { [weak self] notification in
            if notification.key == kPreferenceKeyStatusBarPosition {
                self?.positionEdgeSeparator()
            }
        }
    }

    // A view decoded from an archive does not follow the position setting, because
    // only init(frame:) subscribes to its changes.
    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    // Draws a separator at each offset and returns one point past the last one, or
    // 1 when none was drawn.
    @objc(drawSeparatorsInRect:)
    @discardableResult
    private func drawSeparators(in dirtyRect: NSRect) -> CGFloat {
        var x: CGFloat = 1
        let separatorTopBottomInset: CGFloat = 3

        guard let separatorColor else {
            return x
        }
        separatorColor.set()
        for offsetNumber in separatorOffsets ?? [] {
            let offset = CGFloat(offsetNumber.doubleValue)
            let rect = NSRect(x: offset,
                              y: separatorTopBottomInset,
                              width: 1,
                              height: dirtyRect.size.height - separatorTopBottomInset * 2)
            rect.fill(using: .sourceOver)
            x = offset + 1
        }
        return x
    }

    @objc(drawBackgroundColorsInRect:)
    private func drawBackgroundColors(in dirtyRect: NSRect) {
        guard let backgroundColors else {
            return
        }
        var lastX: CGFloat = 0
        for tuple in backgroundColors {
            // The last entry is found by identity, so the same tuple object listed
            // earlier also counts as the last.
            let x = tuple === backgroundColors.last
                ? bounds.size.width
                : CGFloat(tuple.secondObject?.doubleValue ?? 0)
            if let color = tuple.firstObject {
                color.set()
                // The copy operation replaces the pixels under the range instead of
                // blending with them, so a translucent color stays translucent over
                // the background color.
                NSRect(x: lastX,
                       y: verticalOffset,
                       width: x - lastX,
                       height: dirtyRect.size.height - verticalOffset).fill(using: .copy)
            }
            lastX = x
        }
    }

    @objc
    private func updateEdgeSeparatorColor() {
        guard let edgeSeparator else {
            return
        }
        if let edgeSeparatorColor {
            // The minimal theme's separator color is not the system separator
            // color, so fill a custom box rather than using NSBox.BoxType.separator.
            edgeSeparator.boxType = .custom
            edgeSeparator.titlePosition = .noTitle
            edgeSeparator.borderWidth = 0
            edgeSeparator.borderColor = .clear
            edgeSeparator.fillColor = edgeSeparatorColor
        } else {
            // A separator box renders the system separator color, which matches
            // the workgroup toolbar's dividers in the non-minimal themes.
            edgeSeparator.boxType = .separator
        }
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        // The single status bar view controller is reparented between the top and
        // bottom containers when the status bar position changes. Re-lay out so the
        // separator moves to the edge that now abuts the terminal content.
        needsLayout = true
    }

    override func layout() {
        super.layout()
        positionEdgeSeparator()
    }

    @objc
    private func positionEdgeSeparator() {
        guard let edgeSeparator, !edgeSeparator.isHidden else {
            return
        }
        // Keep the separator in front of the component views so it is never covered.
        if subviews.last !== edgeSeparator {
            addSubview(edgeSeparator, positioned: .above, relativeTo: nil)
        }

        let thickness: CGFloat = 1
        // The separator hugs the edge that abuts the terminal content. The view is
        // not flipped, so y=0 is the bottom edge. When the status bar is on top the
        // terminal is below it (bottom edge); when on the bottom the terminal is
        // above it (top edge). A stored value that names neither position leaves
        // the boundary at the bottom edge.
        var boundary: CGFloat = 0
        let position = iTermPreferences.unsignedInteger(forKey: kPreferenceKeyStatusBarPosition)
        switch iTermStatusBarPosition(rawValue: position) {
        case .top:
            boundary = 0
        case .bottom:
            boundary = bounds.size.height
        default:
            break
        }
        // A separator box draws its line at the box's vertical center, so center the
        // box on the boundary. This puts the line exactly on the status bar/terminal
        // edge instead of inset into the bar (which would leave a half-point gap),
        // without changing the status bar's height.
        edgeSeparator.frame = NSRect(x: 0,
                                     y: boundary - thickness / 2.0,
                                     width: bounds.size.width,
                                     height: thickness)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        // NSIntersectionRect gives NSZeroRect when the rectangles do not overlap or
        // only share an edge, where CGRect's intersection(_:) gives the null
        // rectangle or an empty one on the shared edge. The drawing below reads only
        // the clipped height, so the zero rectangle draws nothing in those cases.
        let clipped = NSIntersectionRect(dirtyRect, bounds)

        if let backgroundColor {
            backgroundColor.set()
            // The copy operation replaces the pixels, so a clear background color
            // erases whatever was there.
            clipped.fill(using: .copy)
        }

        drawBackgroundColors(in: clipped)
        drawSeparators(in: clipped)
    }
}
