//
//  iTermTextPopoverViewControllerTests.swift
//  ModernTests
//
//  Characterization tests for iTermTextPopoverViewController, the controller
//  of a popover that shows read-only text in a text view, loaded from
//  iTermTextPopoverViewController.xib. The tests make the controller as every
//  caller in the app does, with -initWithNibName:bundle: naming the xib, and
//  reach the link handler through the text view's delegate, as AppKit does
//  when the user clicks a link.
//

import XCTest
@testable import iTerm2SharedARC

// A popover that counts the calls to -close instead of closing.
private final class TextPopoverTestRecordingPopover: NSPopover {
    var closeCount = 0

    override func close() {
        closeCount += 1
    }
}

final class iTermTextPopoverViewControllerTests: XCTestCase {
    private let unitClassName = "iTermTextPopoverViewController"

    // The controller as its callers make it, before its view is loaded.
    private func makeController() -> iTermTextPopoverViewController {
        return iTermTextPopoverViewController(nibName: "iTermTextPopoverViewController",
                                              bundle: Bundle(for: iTermTextPopoverViewController.self))
    }

    // The controller with its view loaded, as every caller loads it before
    // using the text view.
    private func loadedController() -> iTermTextPopoverViewController {
        let controller = makeController()
        _ = controller.view
        return controller
    }

    private func loadedTextView(_ controller: iTermTextPopoverViewController) throws -> NSTextView {
        return try XCTUnwrap(controller.textView)
    }

    // Sends the link click to the text view's delegate, the way AppKit does.
    private func clickLink(_ link: Any, in controller: iTermTextPopoverViewController) throws -> Bool {
        let textView = try loadedTextView(controller)
        let delegate = try XCTUnwrap(textView.delegate)
        return try XCTUnwrap(delegate.textView?(textView, clickedOnLink: link, at: 0))
    }

    // The width and height of the laid-out text, measured line by line.
    private func usedTextSize(_ textView: NSTextView) throws -> NSSize {
        let layoutManager = try XCTUnwrap(textView.layoutManager)
        let container = try XCTUnwrap(textView.textContainer)
        layoutManager.ensureLayout(for: container)
        var size = NSSize.zero
        layoutManager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layoutManager.numberOfGlyphs)) { _, usedRect, _, _, _ in
            size.width = max(size.width, usedRect.maxX)
            size.height = max(size.height, usedRect.maxY)
        }
        return size
    }

    // The room the view gives the text beyond its used size: the scroll
    // view's distance from each edge of the view, plus whatever the scroll
    // view's frame holds that its content area does not.
    private func margins(_ controller: iTermTextPopoverViewController) throws -> NSSize {
        let scrollView = try XCTUnwrap(loadedTextView(controller).enclosingScrollView)
        let bounds = controller.view.bounds
        let frame = scrollView.frame
        let contentSize = NSScrollView.contentSize(forFrameSize: frame.size,
                                                   horizontalScrollerClass: nil,
                                                   verticalScrollerClass: scrollView.verticalScroller.map { type(of: $0) },
                                                   borderType: scrollView.borderType,
                                                   controlSize: .regular,
                                                   scrollerStyle: scrollView.scrollerStyle)
        return NSSize(width: frame.minX + (bounds.width - frame.maxX) + scrollView.bounds.width - contentSize.width,
                      height: frame.minY + (bounds.height - frame.maxY) + scrollView.bounds.height - contentSize.height)
    }

    // MARK: - The xib

    func testNibLoadsWithTheUnitAsFilesOwnerAndConnectsEveryOutlet() throws {
        let controller = loadedController()
        XCTAssertTrue(controller.isKind(of: try XCTUnwrap(NSClassFromString(unitClassName))))
        XCTAssertEqual(NSStringFromClass(type(of: controller)), unitClassName)

        // The xib connects the text view under the key `_textView`, the
        // popover under `popover`, and the view under `view`.
        let textView = try loadedTextView(controller)
        let popover = try XCTUnwrap(controller.popover)
        XCTAssertTrue((controller.value(forKey: "_textView") as? NSTextView) === textView)
        XCTAssertNotNil(controller.view)
        XCTAssertTrue(textView.enclosingScrollView?.superview === controller.view)

        // The text view's delegate is File's Owner, and the popover shows
        // File's Owner.
        XCTAssertTrue(textView.delegate === controller)
        XCTAssertTrue(popover.contentViewController === controller)
        XCTAssertTrue(controller.conforms(to: NSTextViewDelegate.self))
    }

    func testPropertiesStartUnset() {
        let controller = makeController()
        XCTAssertFalse(controller.closeOnLinkClick)
        XCTAssertEqual(controller.maxHeight, 0)
    }

    func testPropertiesKeepWhatIsSet() throws {
        let controller = loadedController()
        controller.closeOnLinkClick = true
        controller.maxHeight = 500
        XCTAssertTrue(controller.closeOnLinkClick)
        XCTAssertEqual(controller.maxHeight, 500)

        let otherTextView = NSTextView()
        controller.textView = otherTextView
        XCTAssertTrue(controller.textView === otherTextView)
        let otherPopover = NSPopover()
        controller.popover = otherPopover
        XCTAssertTrue(controller.popover === otherPopover)
    }

    // MARK: - viewDidLoad

    func testLoadingTheViewTurnsOffTheClipViewsContentInsets() throws {
        let controller = loadedController()
        let clipView = try XCTUnwrap(loadedTextView(controller).enclosingScrollView?.contentView)
        XCTAssertFalse(clipView.automaticallyAdjustsContentInsets)
        XCTAssertEqual(clipView.contentInsets.top, 0)
        XCTAssertEqual(clipView.contentInsets.left, 0)
        XCTAssertEqual(clipView.contentInsets.bottom, 0)
        XCTAssertEqual(clipView.contentInsets.right, 0)
    }

    // MARK: - defaultAttributes

    func testDefaultAttributesAreTheTextViewsFontAndColor() throws {
        let controller = loadedController()
        let textView = try loadedTextView(controller)
        let font = NSFont.systemFont(ofSize: 17)
        textView.font = font
        textView.textColor = NSColor.systemRed

        let attributes = controller.defaultAttributes
        XCTAssertEqual(attributes.count, 2)
        XCTAssertEqual(attributes[NSAttributedString.Key.font] as? NSFont, font)
        XCTAssertEqual(attributes[NSAttributedString.Key.foregroundColor] as? NSColor, NSColor.systemRed)
    }

    func testDefaultAttributesUseTheSystemTextColorWhenTheTextViewHasNone() throws {
        let controller = loadedController()
        let textView = try loadedTextView(controller)
        textView.textColor = nil
        XCTAssertNil(textView.textColor)

        let attributes = controller.defaultAttributes
        XCTAssertEqual(attributes[NSAttributedString.Key.foregroundColor] as? NSColor, NSColor.textColor)
        XCTAssertNotNil(attributes[NSAttributedString.Key.font] as? NSFont)
    }

    // MARK: - appendString:

    func testAppendStringAddsTheTextWithTheDefaultAttributes() throws {
        let controller = loadedController()
        let textView = try loadedTextView(controller)
        let font = NSFont.systemFont(ofSize: 15)
        textView.font = font
        textView.textColor = NSColor.systemBlue

        controller.append("abc")
        controller.append("def")

        let storage = try XCTUnwrap(textView.textStorage)
        XCTAssertEqual(storage.string, "abcdef")
        let attributes = storage.attributes(at: 4, effectiveRange: nil)
        XCTAssertEqual(attributes[.font] as? NSFont, font)
        XCTAssertEqual(attributes[.foregroundColor] as? NSColor, NSColor.systemBlue)
    }

    func testAppendStringIgnoresAnEmptyString() throws {
        let controller = loadedController()
        let textView = try loadedTextView(controller)
        controller.append("x")
        controller.append("")
        XCTAssertEqual(textView.textStorage?.string, "x")
    }

    // The status bar's git component passes the result of decoding command
    // output as UTF-8, which is nil for bytes that are not UTF-8.
    func testAppendStringIgnoresNil() throws {
        let controller = loadedController()
        let textView = try loadedTextView(controller)
        controller.append("x")
        _ = controller.perform(NSSelectorFromString("appendString:"), with: nil)
        XCTAssertEqual(textView.textStorage?.string, "x")
    }

    // A string from Objective-C holding a lone surrogate reaches the text
    // storage unchanged.
    func testAppendStringKeepsALoneSurrogate() throws {
        let controller = loadedController()
        let textView = try loadedTextView(controller)
        var units: [unichar] = [0x61, 0xD800, 0x62]
        // SWIFT-MIGRATION-UNSAFE(system): NSString(characters:length:) takes the UTF-16 units by pointer, and a Swift String cannot hold a lone surrogate to make the NSString any other way.
        let string = NSString(characters: &units, length: units.count)
        _ = controller.perform(NSSelectorFromString("appendString:"), with: string)

        let stored = try XCTUnwrap(textView.textStorage?.string as NSString?)
        XCTAssertEqual(stored.length, 3)
        XCTAssertEqual(stored.character(at: 1), 0xD800)
    }

    // MARK: - appendAttributedString:

    func testAppendAttributedStringKeepsItsOwnAttributes() throws {
        let controller = loadedController()
        let textView = try loadedTextView(controller)
        textView.font = NSFont.systemFont(ofSize: 12)
        controller.append("a")

        let font = NSFont.boldSystemFont(ofSize: 20)
        controller.append(NSAttributedString(string: "bc",
                                                             attributes: [.font: font,
                                                                          .link: "https://example.com/"]))
        let storage = try XCTUnwrap(textView.textStorage)
        XCTAssertEqual(storage.string, "abc")
        let attributes = storage.attributes(at: 2, effectiveRange: nil)
        XCTAssertEqual(attributes[.font] as? NSFont, font)
        XCTAssertEqual(attributes[.link] as? String, "https://example.com/")
        XCTAssertNil(attributes[.foregroundColor])
    }

    // MARK: - sizeToFit

    func testSizeToFitMakesTheViewAsLargeAsTheTextPlusMargins() throws {
        let controller = loadedController()
        let textView = try loadedTextView(controller)
        textView.font = NSFont.systemFont(ofSize: 13)
        controller.append("Short line\nA somewhat longer second line\nThird")

        let margins = try margins(controller)
        let originBefore = controller.view.frame.origin
        // The text is measured at the width it has before the view changes
        // size, which is the width sizeToFit measures it at.
        let textSize = try usedTextSize(textView)
        controller.sizeToFit()

        XCTAssertGreaterThan(textSize.width, 0)
        XCTAssertGreaterThan(textSize.height, 0)
        XCTAssertEqual(controller.view.frame.size.width, textSize.width + margins.width, accuracy: 0.001)
        XCTAssertEqual(controller.view.frame.size.height, textSize.height + margins.height, accuracy: 0.001)
        XCTAssertEqual(controller.view.frame.origin, originBefore)
        XCTAssertEqual(textView.enclosingScrollView?.verticalScrollElasticity, NSScrollView.Elasticity.none)
    }

    // The xib puts the scroll view 4 points inside each edge of the view.
    func testSizeToFitMarginsIncludeTheScrollViewsInset() throws {
        let controller = loadedController()
        let textView = try loadedTextView(controller)
        controller.append("x")
        // The text is measured at the width it has before the view changes
        // size, which is the width sizeToFit measures it at.
        let textSize = try usedTextSize(textView)
        controller.sizeToFit()

        XCTAssertGreaterThanOrEqual(controller.view.frame.size.width - textSize.width, 8)
        XCTAssertGreaterThanOrEqual(controller.view.frame.size.height - textSize.height, 8)
    }

    func testSizeToFitWithNoTextLeavesOnlyTheMargins() throws {
        let controller = loadedController()
        let margins = try margins(controller)
        controller.sizeToFit()
        XCTAssertEqual(controller.view.frame.size.width, margins.width, accuracy: 0.001)
        XCTAssertEqual(controller.view.frame.size.height, margins.height, accuracy: 0.001)
    }

    func testSizeToFitClipsTheHeightToMaxHeightAndLetsTheTextScroll() throws {
        let controller = loadedController()
        let textView = try loadedTextView(controller)
        controller.maxHeight = 40
        controller.append((1...30).map { "Line \($0)" }.joined(separator: "\n"))

        let margins = try margins(controller)
        // The text is measured at the width it has before the view changes
        // size, which is the width sizeToFit measures it at.
        let textSize = try usedTextSize(textView)
        controller.sizeToFit()

        XCTAssertGreaterThan(textSize.height + margins.height, 40)
        XCTAssertEqual(controller.view.frame.size.height, 40)
        XCTAssertEqual(controller.view.frame.size.width, textSize.width + margins.width, accuracy: 0.001)
        XCTAssertEqual(textView.enclosingScrollView?.verticalScrollElasticity, NSScrollView.Elasticity.automatic)
    }

    func testSizeToFitDoesNotClipTextThatFitsUnderMaxHeight() throws {
        let controller = loadedController()
        let textView = try loadedTextView(controller)
        controller.maxHeight = 10_000
        controller.append("One\nTwo")

        let margins = try margins(controller)
        // The text is measured at the width it has before the view changes
        // size, which is the width sizeToFit measures it at.
        let textSize = try usedTextSize(textView)
        controller.sizeToFit()

        XCTAssertEqual(controller.view.frame.size.height, textSize.height + margins.height, accuracy: 0.001)
        XCTAssertEqual(textView.enclosingScrollView?.verticalScrollElasticity, NSScrollView.Elasticity.none)
    }

    func testSizeToFitIgnoresAMaxHeightOfZero() throws {
        let controller = loadedController()
        let textView = try loadedTextView(controller)
        controller.append((1...30).map { "Line \($0)" }.joined(separator: "\n"))

        let margins = try margins(controller)
        // The text is measured at the width it has before the view changes
        // size, which is the width sizeToFit measures it at.
        let textSize = try usedTextSize(textView)
        controller.sizeToFit()

        XCTAssertEqual(controller.view.frame.size.height, textSize.height + margins.height, accuracy: 0.001)
        XCTAssertEqual(textView.enclosingScrollView?.verticalScrollElasticity, NSScrollView.Elasticity.none)
    }

    // MARK: - textView:clickedOnLink:atIndex:

    // A link that is neither a string nor a URL is not handled.
    func testClickingALinkThatIsNotAStringOrURLIsNotHandled() throws {
        let controller = loadedController()
        let popover = TextPopoverTestRecordingPopover()
        controller.popover = popover
        controller.closeOnLinkClick = true

        XCTAssertFalse(try clickLink(NSNumber(value: 1), in: controller))
        XCTAssertEqual(popover.closeCount, 0)
    }

    // The app delegate handles an iterm2: URL whose path is `reveal`; with
    // no session ID in it, nothing else happens.
    func testClickingAStringLinkPassesItToTheAppDelegate() throws {
        let controller = loadedController()
        XCTAssertTrue(try clickLink("iterm2:reveal", in: controller))
        XCTAssertFalse(try clickLink("https://example.com/not-internal", in: controller))
    }

    func testClickingAURLLinkPassesItToTheAppDelegate() throws {
        let controller = loadedController()
        XCTAssertTrue(try clickLink(try XCTUnwrap(NSURL(string: "iterm2:reveal")), in: controller))
        XCTAssertFalse(try clickLink(try XCTUnwrap(NSURL(string: "https://example.com/not-internal")), in: controller))
    }

    func testClickingALinkClosesThePopoverOnlyWhenAsked() throws {
        let controller = loadedController()
        let popover = TextPopoverTestRecordingPopover()
        controller.popover = popover

        _ = try clickLink("https://example.com/not-internal", in: controller)
        XCTAssertEqual(popover.closeCount, 0)

        controller.closeOnLinkClick = true
        _ = try clickLink("https://example.com/not-internal", in: controller)
        XCTAssertEqual(popover.closeCount, 1)
        _ = try clickLink(try XCTUnwrap(NSURL(string: "iterm2:reveal")), in: controller)
        XCTAssertEqual(popover.closeCount, 2)
    }
}
