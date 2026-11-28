//
//  iTermUnobtrusiveMessage.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 7/11/20.
//

import AppKit

// A banner made with init(message:) starts transparent and sized to its
// message. animateFromTopRight(completion:) slides the view in from beyond
// the top right corner of its superview, keeps it there for `duration`
// seconds, then slides it back out while fading it, and calls the completion
// block.
@objc(iTermUnobtrusiveMessage)
class iTermUnobtrusiveMessage: NSView {
    // How long, in seconds, the banner stays in place between sliding in and
    // sliding out. A banner made with init(message:) starts at one second; one
    // made any other way starts at zero.
    @objc var duration: TimeInterval = 0

    private var animating = false

    @objc(initWithMessage:)
    init(message: String) {
        super.init(frame: .zero)
        duration = 1

        // The effect view's first frame is the empty bounds inset by 9 points,
        // which has a negative size. Its real frame is set after the view is
        // sized below. insetBy(dx:dy:) would turn that rectangle into the null
        // rectangle, whose origin is infinite.
        let effectView = NSVisualEffectView(frame: NSInsetRect(bounds, 9, 9))
        effectView.wantsLayer = true
        effectView.blendingMode = .withinWindow
        effectView.material = .sheet
        effectView.state = .active
        effectView.layer?.cornerRadius = 6
        effectView.layer?.borderColor = NSColor.gray.cgColor
        effectView.layer?.borderWidth = 1

        let textField = NSTextField.newLabelStyled()
        textField.stringValue = message
        textField.sizeToFit()

        let margin: CGFloat = 8
        let textSize = textField.frame.size
        frame = NSRect(x: 0, y: 0, width: textSize.width + margin * 2, height: textSize.height + margin * 2)
        addSubview(effectView)
        effectView.frame = bounds
        effectView.addSubview(textField)
        textField.frame = NSRect(x: margin, y: margin, width: textSize.width, height: textSize.height)
        alphaValue = 0
    }

    // Callers are expected to use init(message:). A banner made with this
    // initializer, or with init(), is an empty view with a zero duration.
    @available(*, unavailable)
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }

    // A banner decoded from an archive gets only NSView's own setup: no
    // background, no label and a zero duration.
    @available(*, unavailable)
    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    // Does nothing while a previous animation is still in progress.
    @objc(animateFromTopRightWithCompletion:)
    func animateFromTopRight(completion: @escaping () -> Void) {
        guard !animating else {
            return
        }
        animating = true

        let margin: CGFloat = 8
        let superviewBounds = superview?.bounds ?? .zero
        var frame = self.frame
        frame.origin.x = superviewBounds.maxX
        frame.origin.y = superviewBounds.maxY - frame.height - margin

        let outsideFrame = frame
        self.frame = frame
        alphaValue = 1
        var destination = frame
        destination.origin.x -= frame.width + margin
        NSView.it_animate(withDuration: 0.2,
                          animations: {
            self.animator().frame = destination
        }, completion: { _ in
            NSView.animate(withDuration: 0.2,
                           delay: self.duration,
                           animations: {
                self.animator().frame = outsideFrame
                self.animator().alphaValue = 0
            }, completion: { _ in
                self.animating = false
                completion()
            })
        })
    }
}
