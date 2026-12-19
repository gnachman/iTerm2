//
//  iTermTextPopoverViewController.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 1/21/19.
//

import AppKit

// The controller of a popover that shows read-only text, loaded from
// iTermTextPopoverViewController.xib, which names this class as File's Owner.
// Callers load the view, set the text view's font, append text, size the view
// to fit it and show the popover. A click on a link in the text goes to the
// app delegate's handler for iTerm2's own URLs.
@objc(iTermTextPopoverViewController)
class iTermTextPopoverViewController: NSViewController, NSTextViewDelegate {
    @IBOutlet var popover: NSPopover?

    // The text view. The xib connects it through key-value coding under the
    // key `_textView`, so the stored property has that name and `textView`
    // gives callers access to it.
    @IBOutlet var _textView: NSTextView?

    @objc var textView: NSTextView? {
        get {
            return _textView
        }
        set {
            _textView = newValue
        }
    }

    // Whether a click on a link closes the popover.
    @objc var closeOnLinkClick = false

    // The tallest that sizeToFit makes the view. Zero means no limit.
    @objc var maxHeight: CGFloat = 0

    override func viewDidLoad() {
        it_betaAssert(Thread.isMainThread, "The text popover's view loads on the main thread only")
        super.viewDidLoad()
        // When shown in a popover, the clip view adopts 6pt top and bottom content insets (macOS 27).
        // Since -sizeToFit makes the view exactly as tall as the text, that clips the last line and
        // lets the text scroll even when it fits.
        let clipView = textView?.enclosingScrollView?.contentView
        clipView?.automaticallyAdjustsContentInsets = false
        clipView?.contentInsets = NSEdgeInsetsZero
    }

    // Appends the text in the text view's font and color. Nil and the empty
    // string append nothing.
    @objc(appendString:)
    func append(_ string: String?) {
        it_betaAssert(Thread.isMainThread, "The text popover's text changes on the main thread only")
        guard let string, !string.isEmpty else {
            return
        }
        let attributes = defaultAttributes
        textView?.textStorage?.append(NSAttributedString(string: string, attributes: attributes))
    }

    // The text view's font and its text color, or the system's text color
    // when the text view has none.
    @objc var defaultAttributes: [NSAttributedString.Key: Any] {
        guard let font = textView?.font else {
            it_fatalError("The text popover's text view has no font")
        }
        return [.font: font,
                .foregroundColor: textView?.textColor ?? NSColor.textColor]
    }

    // Appends the text with its own attributes.
    @objc(appendAttributedString:)
    func append(_ string: NSAttributedString?) {
        it_betaAssert(Thread.isMainThread, "The text popover's text changes on the main thread only")
        guard let string else {
            return
        }
        textView?.textStorage?.append(string)
    }

    // The room around the text inside the view: the distance from each edge
    // of the view to the scroll view, plus whatever part of the scroll view's
    // frame its content area does not take, such as a legacy scroller.
    private func marginSize() -> NSSize {
        let scrollView = textView?.enclosingScrollView
        let scrollViewFrame = scrollView?.frame ?? .zero
        var size = NSSize(width: scrollViewFrame.minX + (view.bounds.width - scrollViewFrame.maxX),
                          height: scrollViewFrame.minY + (view.bounds.height - scrollViewFrame.maxY))

        let contentSize = NSScrollView.contentSize(forFrameSize: scrollViewFrame.size,
                                                   horizontalScrollerClass: nil,
                                                   verticalScrollerClass: scrollView?.verticalScroller.map { type(of: $0) },
                                                   borderType: scrollView?.borderType ?? .noBorder,
                                                   controlSize: .regular,
                                                   scrollerStyle: scrollView?.scrollerStyle ?? .legacy)
        let scrollViewBounds = scrollView?.bounds ?? .zero
        size.width += scrollViewBounds.width - contentSize.width
        size.height += scrollViewBounds.height - contentSize.height
        return size
    }

    // Makes the view as large as its text plus the margins around it, but no
    // taller than maxHeight when that is positive. The view keeps its origin.
    @objc
    func sizeToFit() {
        it_betaAssert(Thread.isMainThread, "The text popover lays out its text on the main thread only")
        if let layoutManager = textView?.layoutManager,
           let textContainer = textView?.textContainer {
            layoutManager.ensureLayout(for: textContainer)
        }

        // I wish I could get the size with -[NSLayoutManager usedRectForTextContainer:] but it seems to
        // be buggy and gives giant widths that I never see when looking at each line fragment.

        var width: CGFloat = 0
        var height: CGFloat = 0
        if let layoutManager = textView?.layoutManager {
            var glyphIndex = 0
            var effectiveRange = NSRange(location: 0, length: 0)
            while glyphIndex < layoutManager.numberOfGlyphs {
                // SWIFT-MIGRATION-UNSAFE(system): NSLayoutManager's lineFragmentUsedRect(forGlyphAt:effectiveRange:withoutAdditionalLayout:) reports the line's glyph range only through a pointer, and AppKit has no other form of this call.
                let lineRect = layoutManager.lineFragmentUsedRect(forGlyphAt: glyphIndex, effectiveRange: &effectiveRange, withoutAdditionalLayout: false)
                width = max(width, lineRect.maxX)
                height = max(height, lineRect.maxY)
                glyphIndex = NSMaxRange(effectiveRange)
            }
        }

        var size = NSSize(width: width, height: height)
        let margins = marginSize()
        size.width += margins.width
        size.height += margins.height
        let clipped = maxHeight > 0 && size.height > maxHeight
        if clipped {
            size.height = maxHeight
        }
        // When all the text fits there is nothing to scroll, so don't let it rubber-band.
        textView?.enclosingScrollView?.verticalScrollElasticity = clipped ? .automatic : .none
        var frame = view.frame
        frame.size = size
        view.frame = frame
    }

    // MARK: - NSTextViewDelegate

    // A link that is a string or a URL goes to the app delegate, which
    // handles iTerm2's own URLs and says whether it did. Any other link is not
    // handled.
    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        it_betaAssert(Thread.isMainThread, "The text popover handles link clicks on the main thread only")
        RLog("Click on \(redacted: link, or: "[url]")")
        let url: NSURL?
        if let string = link as? String {
            url = NSURL(string: string)
        } else if let linkURL = link as? NSURL {
            url = linkURL
        } else {
            url = nil
        }
        guard let url else {
            return false
        }
        if closeOnLinkClick {
            popover?.close()
        }
        let appDelegate = NSApplication.shared.delegate as? iTermApplicationDelegateProtocol
        return appDelegate?.handleInternalURL(url as URL) ?? false
    }
}
