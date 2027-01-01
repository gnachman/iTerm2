//
//  TransferrableFileMenuItemView.swift
//  iTerm
//
//  Created by George Nachman on 12/23/13.
//

import AppKit

// The view of one file in the Downloads or Uploads menu. It draws the file name, a subheading,
// a status on the left of the bottom row and “<transferred> of <size>” on its right, and holds
// the progress bar. While its menu item is highlighted it shows the selection background, an
// NSVisualEffectView that its controller owns and places behind it.
@objc(TransferrableFileMenuItemView)
class TransferrableFileMenuItemView: NSView {
    private static let progressIndicatorHeight: CGFloat = 6
    private static let leftMargin: CGFloat = 14
    private static let rightMargin: CGFloat = 14

    @objc var filename: String?
    @objc var subheading: String?
    // The file's size in bytes, or a negative number when it is not known.
    @objc var size: Int64 = 0
    @objc var bytesTransferred: Int64 = 0
    @objc var statusMessage: String?
    @objc var progressIndicator: iTermProgressIndicator?
    @objc var lastDrawnHighlighted = false

    // Set when this view was asked to draw again by a sibling's check for stale highlights and
    // has not drawn since, so that it is not asked more than once.
    private var drawPending = false

    // The controller owns the selection background; this view only shows and hides it.
    private weak var effectView: NSVisualEffectView?

    @objc(initWithFrame:effectView:)
    init(frame frameRect: NSRect, effectView: NSVisualEffectView?) {
        self.effectView = effectView
        super.init(frame: frameRect)
        let indicator = iTermProgressIndicator(
            frame: NSRect(x: Self.leftMargin,
                          y: 17,
                          width: frameRect.width - Self.leftMargin - Self.rightMargin,
                          height: Self.progressIndicatorHeight))
        progressIndicator = indicator
        addSubview(indicator)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) is not supported")
    }

    // Works around an OS bug. If the menu is closed with an item selected and then reopened, the
    // item remains selected. If you then select a different item, the originally selected item
    // won't get redrawn!
    private func sanityCheckSiblings() {
        for item in enclosingMenuItem?.menu?.items ?? [] {
            if item.view === self {
                continue
            }
            guard let view = item.view as? TransferrableFileMenuItemView else {
                continue
            }
            if !view.drawPending &&
                view.lastDrawnHighlighted &&
                view.enclosingMenuItem?.isHighlighted != true {
                view.drawPending = true
                view.needsDisplay = true
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        sanityCheckSiblings()
        drawPending = false

        let textColor: NSColor
        let grayColor: NSColor
        if enclosingMenuItem?.isHighlighted == true {
            lastDrawnHighlighted = true
            textColor = .selectedMenuItemTextColor
            grayColor = .alternateSelectedControlTextColor
            effectView?.state = .active
            effectView?.isHidden = false
        } else {
            lastDrawnHighlighted = false
            textColor = .textColor
            grayColor = NSColor.textColor.withAlphaComponent(0.8)
            NSColor.clear.set()
            effectView?.state = .inactive
            effectView?.isHidden = true
        }

        let leftAlignStyle = NSMutableParagraphStyle()
        leftAlignStyle.alignment = .left
        leftAlignStyle.lineBreakMode = .byTruncatingTail

        let rightAlignStyle = NSMutableParagraphStyle()
        rightAlignStyle.alignment = .right
        rightAlignStyle.lineBreakMode = .byTruncatingTail

        let theFont = NSFont.systemFont(ofSize: 14)
        let smallFont = NSFont.systemFont(ofSize: 10)
        let filenameAttributes: [NSAttributedString.Key: Any] = [.paragraphStyle: leftAlignStyle,
                                                                 .font: theFont,
                                                                 .foregroundColor: textColor]
        let sizeAttributes: [NSAttributedString.Key: Any] = [.paragraphStyle: rightAlignStyle,
                                                             .font: smallFont,
                                                             .foregroundColor: grayColor]
        let smallGrayAttributes: [NSAttributedString.Key: Any] = [.foregroundColor: grayColor,
                                                                  .paragraphStyle: leftAlignStyle,
                                                                  .font: smallFont]
        let textHeight = filename?.size(withAttributes: filenameAttributes).height ?? 0
        let sizeString: String
        if size >= 0 {
            sizeString = String(
                format: NSLocalizedString("TransferrableFileMenuItemView.SizeProgress",
                                          tableName: nil,
                                          bundle: .main,
                                          value: "%1$@ of %2$@",
                                          comment: "Size column of a file in the Downloads or Uploads menu; the first argument is how many bytes have been transferred (for example “1.2 MB”) and the second is the size of the file"),
                NSString.it_formatBytes(Double(bytesTransferred)),
                NSString.it_formatBytes(Double(size)))
        } else {
            sizeString = ""
        }
        let smallTextHeight = sizeString.size(withAttributes: sizeAttributes).height

        textColor.set()

        let topMargin: CGFloat = 3
        let topY = bounds.height - textHeight - topMargin
        let bottomY: CGFloat = 3
        let textWidth = bounds.width - Self.leftMargin - Self.rightMargin

        // Draw file name
        let filenameRect = NSRect(x: Self.leftMargin, y: topY, width: textWidth, height: textHeight)
        filename?.draw(in: filenameRect, withAttributes: filenameAttributes)

        // Draw subheading
        let subheadingRect = NSRect(x: Self.leftMargin,
                                    y: topY - smallTextHeight - 1,
                                    width: textWidth,
                                    height: smallTextHeight)
        subheading?.draw(in: subheadingRect, withAttributes: smallGrayAttributes)

        // The status and the size share the bottom row. Give each its own part of it so a long
        // status truncates instead of running into the size (F-723).
        let bottomRowRect = NSRect(x: Self.leftMargin,
                                   y: bottomY,
                                   width: textWidth,
                                   height: smallTextHeight)
        let statusWidth = statusMessage?.size(withAttributes: smallGrayAttributes).width ?? 0
        let sizeWidth = sizeString.size(withAttributes: sizeAttributes).width
        let bottomRowLayout = TransferrableFileStatusRowLayout(rowRect: bottomRowRect,
                                                               statusWidth: statusWidth,
                                                               sizeWidth: sizeWidth)

        // Draw status label
        statusMessage?.draw(in: bottomRowLayout.statusRect, withAttributes: smallGrayAttributes)

        // Draw size
        sizeString.draw(in: bottomRowLayout.sizeRect, withAttributes: sizeAttributes)
    }
}
