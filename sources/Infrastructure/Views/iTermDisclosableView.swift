//
//  iTermDisclosableView.swift
//  iTerm2
//
//  Created by George Nachman on 11/29/16.
//

import AppKit

private enum DisclosableViewMetrics {
    // The width of the text view that shows the message.
    static let textViewWidth: CGFloat = 300

    // The largest Float, used as an unlimited text size. It is much smaller
    // than CGFloat.greatestFiniteMagnitude.
    static let unlimitedTextSize = CGFloat(Float.greatestFiniteMagnitude)
}

// An alert accessory made of a disclosure triangle, a prompt beside it, and a
// message below them that is hidden until the triangle is opened. Pressing the
// triangle shows or hides the message and calls requestLayout so that the
// owner can resize the alert.
@objc(iTermDisclosableView)
class iTermDisclosableView: NSView {
    // Called whenever the view's size changes because the triangle was
    // pressed. The owner must set it before the triangle can be pressed.
    @objc var requestLayout: (() -> Void)?

    // The text view that shows the message.
    @objc let textView: NSTextView

    @objc fileprivate var disclosureButton: NSButton

    // The scroll view that holds the text view, or nil when the text view is a
    // direct subview of this view.
    @objc fileprivate var scrollView: NSScrollView?

    private let labelField: NSTextField

    // The width of the prompt after it was sized to fit its text.
    private let headerWidth: CGFloat

    // Pins the text view's bottom to this view's bottom while the view is
    // open. It exists only when the text view is a direct subview.
    private var bottomConstraint: NSLayoutConstraint?

    // The frame of the window this view was last moved into. Nothing reads it.
    private var originalWindowFrame = NSRect.zero

    // Makes the text view that shows the message, and the scroll view that
    // holds it if this class uses one.
    fileprivate class func makeTextView(frame: NSRect) -> (textView: NSTextView, scrollView: NSScrollView?) {
        let textView = NSTextView(frame: frame)
        textView.translatesAutoresizingMaskIntoConstraints = false
        textView.textContainer?.containerSize = NSSize(width: DisclosableViewMetrics.unlimitedTextSize,
                                                       height: DisclosableViewMetrics.unlimitedTextSize)
        textView.maxSize = NSSize(width: DisclosableViewMetrics.unlimitedTextSize,
                                  height: DisclosableViewMetrics.unlimitedTextSize)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = true
        textView.textContainer?.widthTracksTextView = true
        return (textView, nil)
    }

    // The prompt and the message are optional only because Objective-C callers
    // can pass nil; a nil is a programming error.
    @objc(initWithFrame:prompt:message:)
    init(frame frameRect: NSRect, prompt: String?, message: String?) {
        it_betaAssert(Thread.isMainThread, "-[iTermDisclosableView initWithFrame:prompt:message:] runs on the main thread only")
        guard let prompt else {
            it_fatalError("-[iTermDisclosableView initWithFrame:prompt:message:] was given a nil prompt")
        }
        guard let message else {
            it_fatalError("-[iTermDisclosableView initWithFrame:prompt:message:] was given a nil message")
        }

        let button = NSButton(frame: NSRect(x: 0, y: 2, width: 24, height: 24))
        button.controlSize = .small
        button.setButtonType(.onOff)
        button.bezelStyle = .disclosure
        button.imagePosition = .imageOnly
        button.state = .off
        button.sizeToFit()
        button.translatesAutoresizingMaskIntoConstraints = false
        let buttonFrame = button.frame
        let buttonMaxX = buttonFrame.origin.x + buttonFrame.size.width
        let buttonMaxY = buttonFrame.origin.y + buttonFrame.size.height

        let font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        let label = NSTextField(frame: NSRect(x: buttonMaxX,
                                              y: 0,
                                              width: frameRect.size.width - buttonMaxX,
                                              height: 18))
        label.font = font
        label.drawsBackground = false
        label.isBordered = false
        label.isEditable = false
        label.isSelectable = false
        label.stringValue = prompt
        label.alignment = .left
        label.textColor = .headerTextColor
        label.translatesAutoresizingMaskIntoConstraints = false
        label.sizeToFit()

        // Self is the class being initialized, so a subclass supplies its own
        // text view and scroll view.
        let (textView, scrollView) = Self.makeTextView(frame: NSRect(x: 8, y: buttonMaxY + 3, width: 100, height: 100))
        if scrollView != nil {
            textView.translatesAutoresizingMaskIntoConstraints = true
        }
        scrollView?.translatesAutoresizingMaskIntoConstraints = false

        textView.drawsBackground = false
        textView.isSelectable = false
        textView.isEditable = false
        textView.minSize = NSSize(width: 0, height: 0)
        textView.string = message
        textView.font = font
        textView.sizeToFit()

        if let storage = textView.textStorage {
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byWordWrapping
            storage.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: storage.length))
        }

        let height = textView.attributedString().height(forWidth: DisclosableViewMetrics.textViewWidth)
        var textFrame = textView.frame
        textFrame.size.width = DisclosableViewMetrics.textViewWidth
        textFrame.size.height = height
        textView.frame = textFrame

        scrollView?.isHidden = true
        textView.isHidden = true

        disclosureButton = button
        labelField = label
        headerWidth = label.frame.size.width
        self.textView = textView
        self.scrollView = scrollView

        super.init(frame: frameRect)

        button.target = self
        button.action = #selector(disclosureButtonPressed(_:))

        addSubview(button)
        addSubview(label)
        if let scrollView {
            addSubview(scrollView)
        } else {
            addSubview(textView)
        }

        button.leadingAnchor.constraint(equalTo: leadingAnchor).isActive = true
        button.centerYAnchor.constraint(equalTo: label.centerYAnchor).isActive = true
        label.leadingAnchor.constraint(equalTo: button.trailingAnchor, constant: 4).isActive = true
        label.topAnchor.constraint(equalTo: topAnchor).isActive = true
        if let scrollView {
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8).isActive = true
            scrollView.topAnchor.constraint(equalTo: button.bottomAnchor, constant: 3).isActive = true
            scrollView.widthAnchor.constraint(equalToConstant: DisclosableViewMetrics.textViewWidth).isActive = true
            scrollView.heightAnchor.constraint(equalToConstant: 100).isActive = true
        } else {
            textView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8).isActive = true
            textView.topAnchor.constraint(equalTo: button.bottomAnchor, constant: 3).isActive = true
            textView.widthAnchor.constraint(equalToConstant: DisclosableViewMetrics.textViewWidth).isActive = true
            let bottom = textView.bottomAnchor.constraint(equalTo: bottomAnchor)
            bottom.isActive = false
            bottomConstraint = bottom
            textView.setContentCompressionResistancePriority(.required, for: .vertical)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) is not supported")
    }

    override var isFlipped: Bool {
        true
    }

    // The height of this view when the message is shown.
    @objc fileprivate func heightWhenOpen() -> CGFloat {
        let textFrame = textView.frame
        let height = textView.desiredHeight(forWidth: textFrame.size.width)
        return textFrame.origin.y + height
    }

    // The height of this view when the message is hidden.
    @objc fileprivate func heightWhenClosed() -> CGFloat {
        let buttonFrame = disclosureButton.frame
        return buttonFrame.origin.y + buttonFrame.size.height
    }

    override var intrinsicContentSize: NSSize {
        let isOpen = disclosureButton.state == .on
        var size = NSSize(width: isOpen ? max(headerWidth, DisclosableViewMetrics.textViewWidth) : headerWidth,
                          height: isOpen ? heightWhenOpen() : heightWhenClosed())
        size.width += disclosureButton.frame.size.width
        return size
    }

    @objc(disclosureButtonPressed:)
    fileprivate func disclosureButtonPressed(_ sender: Any?) {
        it_betaAssert(Thread.isMainThread, "-[iTermDisclosableView disclosureButtonPressed:] runs on the main thread only")
        let isOpen = disclosureButton.state == .on
        bottomConstraint?.isActive = isOpen
        scrollView?.isHidden = !isOpen
        textView.isHidden = !isOpen
        guard let requestLayout else {
            it_fatalError("iTermDisclosableView's requestLayout must be set before its button is pressed")
        }
        requestLayout()
    }

    @objc fileprivate func callRequestLayout() {
        guard let requestLayout else {
            it_fatalError("iTermDisclosableView's requestLayout must be set before callRequestLayout")
        }
        requestLayout()
    }

    override func viewDidMoveToWindow() {
        originalWindowFrame = window?.frame ?? .zero
    }
}

// A disclosable view whose message is in a scroll view, and whose height when
// open is limited to a maximum.
@objc(iTermScrollingDisclosableView)
class iTermScrollingDisclosableView: iTermDisclosableView {
    private let maximumHeight: CGFloat

    fileprivate override class func makeTextView(frame: NSRect) -> (textView: NSTextView, scrollView: NSScrollView?) {
        let scrollView = NSScrollView(frame: frame)
        let contentSize = scrollView.contentSize

        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autoresizingMask = [.width, .height]
        scrollView.drawsBackground = false

        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: contentSize.width, height: contentSize.height))
        textView.minSize = NSSize(width: 0, height: contentSize.height)
        textView.maxSize = NSSize(width: DisclosableViewMetrics.unlimitedTextSize,
                                  height: DisclosableViewMetrics.unlimitedTextSize)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]

        textView.textContainer?.containerSize = NSSize(width: contentSize.width,
                                                       height: DisclosableViewMetrics.unlimitedTextSize)
        textView.textContainer?.widthTracksTextView = true

        scrollView.documentView = textView
        return (textView, scrollView)
    }

    // The prompt and the message are optional only because Objective-C callers
    // can pass nil; the superclass's initializer stops on a nil.
    @objc(initWithFrame:prompt:message:maximumHeight:)
    init(frame frameRect: NSRect, prompt: String?, message: String?, maximumHeight: CGFloat) {
        self.maximumHeight = maximumHeight
        super.init(frame: frameRect, prompt: prompt, message: message)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) is not supported")
    }

    // The height of the message at the text view's width, limited to the
    // maximum height.
    fileprivate override func heightWhenOpen() -> CGFloat {
        guard let font = textView.font else {
            it_fatalError("iTermScrollingDisclosableView's text view has no font")
        }
        let attributedString = NSAttributedString(string: textView.string, attributes: [.font: font])
        let height = attributedString.height(forWidth: textView.frame.size.width)
        return min(maximumHeight, height)
    }

    fileprivate override func callRequestLayout() {
        textView.sizeToFit()
        super.callRequestLayout()
    }

    // The frame for the scroll view: below the disclosure button and as wide
    // as this view.
    @objc fileprivate func desiredContentFrame() -> NSRect {
        let size = bounds.size
        let buttonFrame = disclosureButton.frame
        let y = buttonFrame.origin.y + buttonFrame.size.height + 3
        return NSRect(x: 8, y: y, width: size.width, height: size.height - y)
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        scrollView?.frame = desiredContentFrame()
    }
}

// Hides auto layout from NSAlert. NSAlert sizes its accessory view by its
// frame, so this view wraps an accessory and sizes itself to the accessory's
// intrinsic size whenever it is laid out.
@objc(iTermAccessoryViewUnfucker)
class iTermAccessoryViewUnfucker: NSView {
    @objc let contentView: NSView

    // The view is optional only because Objective-C callers can pass nil; a
    // nil is a programming error.
    @objc(initWithView:)
    init(view contentView: NSView?) {
        it_betaAssert(Thread.isMainThread, "-[iTermAccessoryViewUnfucker initWithView:] runs on the main thread only")
        guard let contentView else {
            it_fatalError("-[iTermAccessoryViewUnfucker initWithView:] was given a nil view")
        }
        self.contentView = contentView
        super.init(frame: NSRect(origin: .zero, size: contentView.bounds.size))
        addSubview(contentView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) is not supported")
    }

    // Sizes this view to the content's intrinsic size, or to the content's
    // frame when the content has no intrinsic width or height, and makes the
    // content fill this view. NSView's own layout is deliberately not called,
    // so that auto layout never runs for this view.
    override func layout() {
        var frame = self.frame
        let intrinsicSize = contentView.intrinsicContentSize
        if intrinsicSize.width >= 0 && intrinsicSize.height >= 0 {
            // The intrinsic size is read again because a content view's
            // intrinsicContentSize may return a different value each time.
            frame.size = contentView.intrinsicContentSize
        } else {
            frame.size = contentView.frame.size
        }
        self.frame = frame
        contentView.frame = bounds
    }
}
