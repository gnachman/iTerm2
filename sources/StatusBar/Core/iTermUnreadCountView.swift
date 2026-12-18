//
//  iTermUnreadCountView.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 8/6/19.
//

import AppKit
import QuartzCore

// A red badge showing a nonnegative count. A nonzero count replaces the
// badge's content with a new bubble holding the formatted number, and the
// badge takes the bubble's size. A count of zero hides the badge and leaves
// the last bubble in place.
@objc(iTermUnreadCountView)
class iTermUnreadCountView: NSView {
    private var bubbleView: NSView?
    private var textField: NSTextField?
    private var countStorage = 0

    @objc convenience init() {
        self.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    // The bubble's shadow extends past the badge's bounds, so the badge must
    // not clip its drawing to them.
    override var wantsDefaultClipping: Bool {
        return false
    }

    @objc var count: Int {
        get {
            return countStorage
        }
        set {
            it_assert(newValue >= 0)
            if newValue == countStorage {
                return
            }
            countStorage = newValue
            isHidden = (newValue == 0)
            if newValue == 0 {
                return
            }
            bubbleView?.removeFromSuperview()
            textField?.removeFromSuperview()

            let textField = NSTextField.newLabelStyled()
            textField.font = NSFont.systemFont(ofSize: 11)
            textField.textColor = NSColor.white
            textField.drawsBackground = false
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            // A decimal formatter always formats an integer, so the empty
            // fallback is never used.
            textField.stringValue = formatter.string(from: NSNumber(value: newValue)) ?? ""
            textField.sizeToFit()
            self.textField = textField

            let bubbleView = newBubbleView(textField: textField)
            self.bubbleView = bubbleView
            addSubview(bubbleView)

            var frame = self.frame
            frame.size = bubbleView.frame.size
            self.frame = frame
        }
    }

    // Makes a view whose layer fills a rounded rectangle, a little larger
    // than the text field and at least as wide as it is tall, with the text
    // field centered in it.
    @objc(newBubbleViewWithTextField:)
    private func newBubbleView(textField: NSTextField) -> NSView {
        let topBottomMargin: CGFloat = 2
        let height = textField.frame.height + topBottomMargin
        let sideMargin: CGFloat = 2
        let width = max(height, textField.frame.width + sideMargin)
        let view = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        view.wantsLayer = true

        let shapeLayer = CAShapeLayer()
        let radius = height / 2.0
        let path = NSBezierPath(roundedRect: view.bounds, xRadius: radius, yRadius: radius)
        shapeLayer.path = path.iterm_CGPath()
        shapeLayer.fillColor = NSColor(srgbRed: 0.976, green: 0.243, blue: 0.223, alpha: 0.92).cgColor
        shapeLayer.shadowRadius = 1
        shapeLayer.shadowColor = NSColor.black.cgColor
        shapeLayer.shadowOpacity = 0.25
        shapeLayer.shadowOffset = .zero
        view.layer = shapeLayer
        shapeLayer.masksToBounds = false

        view.addSubview(textField)
        textField.frame = NSRect(x: (view.frame.width - textField.frame.width) / 2.0,
                                 y: (view.frame.height - textField.frame.height) / 2.0,
                                 width: textField.frame.width,
                                 height: textField.frame.height)
        return view
    }
}
