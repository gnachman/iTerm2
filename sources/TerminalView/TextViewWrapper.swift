//
//  TextViewWrapper.swift
//  iTerm2
//
//  Created by George Nachman in 2010.
//

import AppKit

// The document view of a session's scroll view. It holds the session's PTYTextView, placed below a
// top margin whose height is the Top & bottom margins setting, and it draws nothing itself. It
// stays transparent (alpha 0) unless something it holds must be seen while the Metal renderer
// draws the terminal: a visible annotation, a content navigation shortcut, or a subview that
// adopts iTermMetalDisabling, such as a porthole.
@objc(TextViewWrapper)
class TextViewWrapper: NSView {
    private var child: PTYTextView?

    // Whether the session draws with Metal. Changing it redraws the wrapper.
    @objc var useMetal = false {
        didSet {
            guard useMetal != oldValue else {
                return
            }
            DLog("Set useMetal to \(useMetal) from \(Thread.callStackSymbols)")
            needsDisplay = true
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(scrollViewDidScroll(_:)),
                                               name: NSView.boundsDidChangeNotification,
                                               object: nil)
        // See the note in PTYTextView's initializer.
        super.alphaValue = desiredAlphaValue()
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(annotationVisibilityDidChange(_:)),
                                               name: NSNotification.Name(iTermAnnotationVisibilityDidChange),
                                               object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(portholesDidChange(_:)),
                                               name: .iTermPortholesDidChange,
                                               object: nil)
    }

    // A wrapper decoded from an archive gets only NSView's own decoding. It observes no
    // notifications.
    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    // Hiding the wrapper hides the text view too, so that the text view cannot become first
    // responder in a session that is not a terminal.
    override var isHidden: Bool {
        get {
            return super.isHidden
        }
        set {
            super.isHidden = newValue
            child?.isHidden = newValue
        }
    }

    @objc(desiredAlphaValue)
    private func desiredAlphaValue() -> CGFloat {
        if PTYNoteViewController.anyNoteVisible() || (child?.contentNavigationShortcuts?.count ?? 0) > 0 {
            return 1
        }
        if haveMetalDisablingChildren() {
            return 1
        }
        return 0
    }

    // Whether the wrapper or the text view has a subview that must be seen while Metal draws.
    @objc(haveMetalDisablingChildren)
    private func haveMetalDisablingChildren() -> Bool {
        return (subviews + (child?.subviews ?? [])).contains { $0 is iTermMetalDisabling }
    }

    @objc(portholesDidChange:)
    private func portholesDidChange(_ notification: Notification) {
        super.alphaValue = desiredAlphaValue()
    }

    @objc(annotationVisibilityDidChange:)
    private func annotationVisibilityDidChange(_ notification: Notification) {
        super.alphaValue = desiredAlphaValue()
    }

    // The wrapper decides its own alpha; no other object may set it.
    override var alphaValue: CGFloat {
        get {
            return super.alphaValue
        }
        set {
            it_fatalError("The alpha value of a TextViewWrapper is set only by the wrapper itself")
        }
    }

    // This is a hack to fix an apparent bug in macOS 10.14 beta 3. I would like to remove it when
    // it's no longer needed.
    // https://openradar.appspot.com/radar?id=6090021505335296
    // rdar://42228044
    @objc(scrollViewDidScroll:)
    private func scrollViewDidScroll(_ notification: Notification) {
        guard (notification.object as AnyObject?) === superview else {
            return
        }
        child?.updateMarginColor()
        needsDisplay = true
    }

    // For some reason this view just doesn't work with layers when using the legacy renderer. When
    // it has a layer it becomes opaque black, as of macOS 11.1.
    override func draw(_ dirtyRect: NSRect) {
    }

    override func addSubview(_ view: NSView) {
        super.addSubview(view)
        if let textView = view as? PTYTextView {
            child = textView
            frame = NSRect(origin: .zero, size: textView.frame.size)
            textView.setFrameOrigin(.zero)
            postsFrameChangedNotifications = true
            postsBoundsChangedNotifications = true
        }
        super.alphaValue = desiredAlphaValue()
    }

    override func willRemoveSubview(_ subview: NSView) {
        if subview === child {
            child = nil
        }
        super.alphaValue = desiredAlphaValue()
        super.willRemoveSubview(subview)
    }

    override func adjustScroll(_ newVisible: NSRect) -> NSRect {
        return child?.adjustScroll(newVisible) ?? .zero
    }

    override var isFlipped: Bool {
        return true
    }

    // The text view fills the wrapper below a top margin.
    override func resizeSubviews(withOldSize oldSize: NSSize) {
        guard let child else {
            return
        }
        let vmargin = CGFloat(iTermPreferences.topBottomMargins())
        var rect = bounds
        rect.size.height -= vmargin
        rect.origin.y = vmargin
        // NSEqualRects compares each field, while CGRect's == compares standardized rectangles.
        // When the wrapper is shorter than the margin the height is negative, and a text view
        // frame covering the same area with a positive height must still be replaced.
        if !NSEqualRects(child.frame, rect) {
            child.frame = rect
            DLog("Set textview's frame to \(NSStringFromRect(rect))")
        }
    }
}
