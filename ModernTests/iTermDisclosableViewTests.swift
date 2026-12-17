//
//  iTermDisclosableViewTests.swift
//  ModernTests
//
//  Characterization tests for the views in iTermDisclosableView.swift.
//
//  iTermDisclosableView is an alert accessory made of a disclosure triangle,
//  a prompt beside it, and a message in a text view below them that is hidden
//  until the triangle is opened. Pressing the triangle shows or hides the
//  message and calls the view's requestLayout block so that the owner can
//  resize the alert. iTermScrollingDisclosableView puts the message in a
//  scroll view instead and limits the height it asks for when open.
//  iTermAccessoryViewUnfucker wraps an accessory view so that NSAlert sees a
//  view without Auto Layout: its layout method sizes it to the accessory's
//  intrinsic size, or to the accessory's frame when it has none.
//
//  Nothing is put on screen. Only the alert test puts a view in a window,
//  the alert's own, and that window is never shown. Private methods are
//  sent by selector through the DisclosableViewSelectors protocol.
//

import AppKit
import ObjectiveC
import XCTest
@testable import iTerm2SharedARC

// This protocol declares the private selectors of iTermDisclosableView so that
// the tests can send them by name through AnyObject.
@objc private protocol DisclosableViewSelectors {
    @objc(disclosureButton)
    func disclosureButtonBySelector() -> NSButton?

    @objc(scrollView)
    func scrollViewBySelector() -> NSScrollView?

    @objc(heightWhenOpen)
    func heightWhenOpenBySelector() -> CGFloat

    @objc(heightWhenClosed)
    func heightWhenClosedBySelector() -> CGFloat

    @objc(callRequestLayout)
    func callRequestLayoutBySelector()
}

// The largest Float value converted to CGFloat, which the views use for an
// unlimited text size. It is much smaller than CGFloat.greatestFiniteMagnitude.
private let floatMax = CGFloat(Float.greatestFiniteMagnitude)

// The width the views give the message's text view.
private let textViewWidth: CGFloat = 300

private let shortPrompt = "Show details"

// A prompt wider than the text view in the small system font.
private let longPrompt = "A prompt that is long enough to be wider than three hundred points in the small system font"

// A message long enough to wrap at the text view's width, so its measured
// height is several lines.
private let message = "The first line of the message.\nThe second line of the message, which is long enough that it wraps when the text view is three hundred points wide."

private func disclosureButton(_ view: iTermDisclosableView) throws -> NSButton {
    return try XCTUnwrap((view as AnyObject).disclosureButtonBySelector())
}

private func privateScrollView(_ view: iTermDisclosableView) -> NSScrollView? {
    return (view as AnyObject).scrollViewBySelector()
}

private func heightWhenOpen(_ view: iTermDisclosableView) -> CGFloat {
    return (view as AnyObject).heightWhenOpenBySelector()
}

private func heightWhenClosed(_ view: iTermDisclosableView) -> CGFloat {
    return (view as AnyObject).heightWhenClosedBySelector()
}

private func callRequestLayout(_ view: iTermDisclosableView) {
    (view as AnyObject).callRequestLayoutBySelector()
}

// Presses the button the way AppKit does after a click changes its state:
// by sending its action to its target.
private func sendAction(of button: NSButton, state: NSControl.StateValue) {
    button.state = state
    button.sendAction(button.action, to: button.target)
}

// Whether the constraints hold an active one of the form
// first.firstAttribute == second.secondAttribute + constant.
private func hasActiveConstraint(_ constraints: [NSLayoutConstraint],
                                 _ first: AnyObject,
                                 _ firstAttribute: NSLayoutConstraint.Attribute,
                                 _ second: AnyObject?,
                                 _ secondAttribute: NSLayoutConstraint.Attribute,
                                 constant: CGFloat) -> Bool {
    return constraints.contains { constraint in
        constraint.isActive &&
        constraint.relation == .equal &&
        constraint.multiplier == 1 &&
        constraint.firstItem === first &&
        constraint.firstAttribute == firstAttribute &&
        constraint.secondItem === second &&
        constraint.secondAttribute == secondAttribute &&
        constraint.constant == constant
    }
}

// The constraint that pins the bottom of the base view's text view to the
// bottom of the view, if it is active. It is active only while the view is
// open.
private func bottomConstraintIsActive(_ view: iTermDisclosableView) -> Bool {
    return hasActiveConstraint(view.constraints, view.textView, .bottom, view, .bottom, constant: 0)
}

final class iTermDisclosableViewTests: XCTestCase {
    private func makeView(prompt: String = shortPrompt) -> iTermDisclosableView {
        return iTermDisclosableView(frame: NSRect(x: 0, y: 0, width: 400, height: 100),
                                    prompt: prompt,
                                    message: message)
    }

    // MARK: - Construction

    func testSubviewsAreTheButtonThenThePromptThenTheTextView() throws {
        let view = makeView()
        let button = try disclosureButton(view)

        XCTAssertEqual(view.subviews.count, 3)
        XCTAssertTrue(view.subviews.first === button)
        XCTAssertTrue(view.subviews.dropFirst().first is NSTextField)
        XCTAssertTrue(view.subviews.last === view.textView)
        XCTAssertNil(privateScrollView(view))
    }

    func testDisclosureButtonIsASmallClosedTriangleThatTargetsTheView() throws {
        let view = makeView()
        let button = try disclosureButton(view)

        XCTAssertEqual(button.bezelStyle, .disclosure)
        XCTAssertEqual(button.imagePosition, .imageOnly)
        XCTAssertEqual(button.controlSize, .small)
        XCTAssertEqual(button.state, .off)
        XCTAssertTrue(button.target === view)
        XCTAssertEqual(button.action, NSSelectorFromString("disclosureButtonPressed:"))
        XCTAssertEqual(button.frame.origin, NSPoint(x: 0, y: 2))
        XCTAssertFalse(button.translatesAutoresizingMaskIntoConstraints)

        // The button was sized to fit its bezel, so sizing it again changes
        // nothing.
        let fitted = button.frame
        button.sizeToFit()
        XCTAssertEqual(button.frame, fitted)
    }

    func testPromptIsAPlainLabelInTheSmallSystemFontBesideTheButton() throws {
        let view = makeView()
        let button = try disclosureButton(view)
        let label = try XCTUnwrap(view.subviews.dropFirst().first as? NSTextField)

        XCTAssertEqual(label.stringValue, shortPrompt)
        XCTAssertEqual(label.font, NSFont.systemFont(ofSize: NSFont.smallSystemFontSize))
        XCTAssertEqual(label.textColor, NSColor.headerTextColor)
        XCTAssertEqual(label.alignment, .left)
        XCTAssertFalse(label.drawsBackground)
        XCTAssertFalse(label.isBordered)
        XCTAssertFalse(label.isEditable)
        XCTAssertFalse(label.isSelectable)
        XCTAssertFalse(label.translatesAutoresizingMaskIntoConstraints)
        XCTAssertEqual(label.frame.minX, button.frame.maxX)
        XCTAssertEqual(label.frame.minY, 0)
    }

    // The text view's frame is read first, before anything lays out its
    // text, because laying out a resizable text view can resize it.
    func testTextViewHoldsTheMessageHiddenAtAFixedWidthAndItsMeasuredHeight() throws {
        let view = makeView()
        let textView: NSTextView = view.textView
        let frame = textView.frame
        let button = try disclosureButton(view)

        XCTAssertEqual(frame.origin, NSPoint(x: 8, y: button.frame.maxY + 3))
        XCTAssertEqual(frame.width, textViewWidth)
        XCTAssertEqual(frame.height, textView.attributedString().height(forWidth: textViewWidth))
        XCTAssertGreaterThan(frame.height, 0)

        XCTAssertTrue(textView.isHidden)
        XCTAssertEqual(textView.string, message)
        XCTAssertEqual(textView.font, NSFont.systemFont(ofSize: NSFont.smallSystemFontSize))
        XCTAssertFalse(textView.drawsBackground)
        XCTAssertFalse(textView.isSelectable)
        XCTAssertFalse(textView.isEditable)
        XCTAssertEqual(textView.minSize, NSSize(width: 0, height: 0))
        XCTAssertEqual(textView.maxSize, NSSize(width: floatMax, height: floatMax))
        XCTAssertTrue(textView.isHorizontallyResizable)
        XCTAssertTrue(textView.isVerticallyResizable)
        XCTAssertEqual(textView.textContainer?.containerSize.height, floatMax)
        XCTAssertEqual(textView.textContainer?.widthTracksTextView, true)
        XCTAssertFalse(textView.translatesAutoresizingMaskIntoConstraints)
        XCTAssertEqual(textView.contentCompressionResistancePriority(for: .vertical), .required)
    }

    func testMessageWrapsAtWordBoundaries() throws {
        let storage = try XCTUnwrap(makeView().textView.textStorage)
        let whole = NSRange(location: 0, length: storage.length)
        var effectiveRange = NSRange(location: 0, length: 0)

        let style = storage.attribute(.paragraphStyle,
                                      at: 0,
                                      longestEffectiveRange: &effectiveRange,
                                      in: whole) as? NSParagraphStyle

        XCTAssertEqual(style?.lineBreakMode, .byWordWrapping)
        XCTAssertEqual(effectiveRange, whole)
    }

    func testConstraintsPlaceTheButtonThePromptAndTheTextView() throws {
        let view = makeView()
        let button = try disclosureButton(view)
        let label = try XCTUnwrap(view.subviews.dropFirst().first)
        let textView: NSTextView = view.textView
        let constraints = view.constraints

        XCTAssertTrue(hasActiveConstraint(constraints, button, .leading, view, .leading, constant: 0))
        XCTAssertTrue(hasActiveConstraint(constraints, button, .centerY, label, .centerY, constant: 0))
        XCTAssertTrue(hasActiveConstraint(constraints, label, .leading, button, .trailing, constant: 4))
        XCTAssertTrue(hasActiveConstraint(constraints, label, .top, view, .top, constant: 0))
        XCTAssertTrue(hasActiveConstraint(constraints, textView, .leading, view, .leading, constant: 8))
        XCTAssertTrue(hasActiveConstraint(constraints, textView, .top, button, .bottom, constant: 3))
        XCTAssertTrue(hasActiveConstraint(textView.constraints, textView, .width, nil, .notAnAttribute,
                                          constant: textViewWidth))
        XCTAssertEqual(constraints.count, 6)
        XCTAssertFalse(bottomConstraintIsActive(view))
    }

    // MARK: - Geometry

    func testIsFlipped() {
        XCTAssertTrue(makeView().isFlipped)
    }

    func testClosedSizeIsThePromptBesideTheButton() throws {
        let view = makeView()
        let button = try disclosureButton(view)
        let label = try XCTUnwrap(view.subviews.dropFirst().first)

        XCTAssertEqual(heightWhenClosed(view), button.frame.maxY)
        XCTAssertEqual(view.intrinsicContentSize,
                       NSSize(width: label.frame.width + button.frame.width,
                              height: button.frame.maxY))
    }

    // When open, the view is at least as wide as the text view plus the
    // button, and reaches the bottom of the text measured at the text view's
    // width.
    func testOpenSizeWithAShortPromptReachesTheBottomOfTheText() throws {
        let view = makeView()
        let button = try disclosureButton(view)
        let label = try XCTUnwrap(view.subviews.dropFirst().first)
        XCTAssertLessThan(label.frame.width, textViewWidth)

        button.state = .on
        let size = view.intrinsicContentSize
        let textView: NSTextView = view.textView
        let expectedHeight = textView.frame.minY + textView.desiredHeight(forWidth: textView.frame.width)

        XCTAssertEqual(heightWhenOpen(view), expectedHeight)
        XCTAssertEqual(size, NSSize(width: textViewWidth + button.frame.width, height: expectedHeight))
        XCTAssertGreaterThan(size.height, heightWhenClosed(view))
    }

    func testOpenAndClosedWidthsWithALongPromptAreThePromptBesideTheButton() throws {
        let view = makeView(prompt: longPrompt)
        let button = try disclosureButton(view)
        let label = try XCTUnwrap(view.subviews.dropFirst().first)
        XCTAssertGreaterThan(label.frame.width, textViewWidth)
        let expectedWidth = label.frame.width + button.frame.width

        XCTAssertEqual(view.intrinsicContentSize.width, expectedWidth)
        button.state = .on
        XCTAssertEqual(view.intrinsicContentSize.width, expectedWidth)
    }

    // MARK: - The disclosure button

    func testOpeningShowsTheTextActivatesTheBottomConstraintAndRequestsLayout() throws {
        let view = makeView()
        let button = try disclosureButton(view)
        var calls = 0
        view.requestLayout = { calls += 1 }

        sendAction(of: button, state: .on)

        XCTAssertFalse(view.textView.isHidden)
        XCTAssertTrue(bottomConstraintIsActive(view))
        XCTAssertEqual(calls, 1)

        sendAction(of: button, state: .off)

        XCTAssertTrue(view.textView.isHidden)
        XCTAssertFalse(bottomConstraintIsActive(view))
        XCTAssertEqual(calls, 2)
    }

    // A click turns the disclosure triangle on and sends its action to the
    // view, which opens.
    func testClickingTheButtonOpensTheView() throws {
        let view = makeView()
        let button = try disclosureButton(view)
        var calls = 0
        view.requestLayout = { calls += 1 }

        button.performClick(nil)

        XCTAssertEqual(button.state, .on)
        XCTAssertFalse(view.textView.isHidden)
        XCTAssertEqual(calls, 1)
    }

    func testCallRequestLayoutCallsTheBlockOnceAndLeavesTheTextViewAlone() {
        let view = makeView()
        var calls = 0
        view.requestLayout = { calls += 1 }
        var frame = view.textView.frame
        frame.size.height = 777
        view.textView.frame = frame

        callRequestLayout(view)

        XCTAssertEqual(calls, 1)
        XCTAssertEqual(view.textView.frame.height, 777)
    }

    // MARK: - In an alert

    // iTermWarning wraps its accessory in an iTermAccessoryViewUnfucker and,
    // for a disclosable view, sets the requestLayout block that the view
    // calls without checking for nil. Opening the view then resizes the
    // wrapper to the open view's size. The block also lays out the alert,
    // which can lay out the text again and change the view's intrinsic
    // height a little afterwards, so the open height is compared with the
    // closed one rather than with the view's final intrinsic size.
    @MainActor
    func testAWarningSetsTheBlockAndOpeningResizesTheWrapper() throws {
        let view = makeView()
        let button = try disclosureButton(view)
        let closedSize = view.intrinsicContentSize
        let warning = iTermWarning()
        warning.heading = "Heading"
        warning.title = "The main text."
        warning.warningActions = [iTermWarningAction(label: "OK", block: nil)]
        warning.warningType = .kiTermWarningTypePersistent
        warning.accessory = view

        let alert = warning.makeAlertForRemoteAnswer()
        let wrapper = try XCTUnwrap(alert.accessoryView as? iTermAccessoryViewUnfucker)

        XCTAssertTrue(wrapper.contentView === view)
        XCTAssertEqual(wrapper.frame.size, closedSize)
        guard view.requestLayout != nil else {
            XCTFail("The warning did not set requestLayout")
            return
        }

        button.performClick(nil)

        XCTAssertFalse(view.textView.isHidden)
        XCTAssertEqual(wrapper.frame.width, textViewWidth + button.frame.width)
        XCTAssertGreaterThan(wrapper.frame.height, closedSize.height)
        XCTAssertEqual(view.frame, wrapper.bounds)
    }
}

final class iTermScrollingDisclosableViewTests: XCTestCase {
    private func makeView(maximumHeight: CGFloat = 1000) -> iTermScrollingDisclosableView {
        return iTermScrollingDisclosableView(frame: NSRect(x: 0, y: 0, width: 400, height: 100),
                                             prompt: shortPrompt,
                                             message: message,
                                             maximumHeight: maximumHeight)
    }

    // The height of the message in the text view's font at the text view's
    // width, as the scrolling view measures it.
    private func measuredHeight(_ view: iTermDisclosableView) throws -> CGFloat {
        let textView: NSTextView = view.textView
        let font = try XCTUnwrap(textView.font)
        let string = NSAttributedString(string: textView.string, attributes: [.font: font])
        return string.height(forWidth: textView.frame.width)
    }

    // MARK: - Construction

    func testTextViewIsTheDocumentOfAHiddenScrollViewThatTakesItsPlace() throws {
        let view = makeView()
        let button = try disclosureButton(view)
        let scrollView = try XCTUnwrap(privateScrollView(view))

        XCTAssertEqual(view.subviews.count, 3)
        XCTAssertTrue(view.subviews.first === button)
        XCTAssertTrue(view.subviews.dropFirst().first is NSTextField)
        XCTAssertTrue(view.subviews.last === scrollView)
        XCTAssertTrue(scrollView.documentView === view.textView)
        XCTAssertTrue(scrollView.isHidden)
        XCTAssertTrue(view.textView.isHidden)
    }

    func testScrollViewScrollsOnlyVerticallyWithNoBorderOrBackground() throws {
        let scrollView = try XCTUnwrap(privateScrollView(makeView()))

        XCTAssertEqual(scrollView.borderType, .noBorder)
        XCTAssertTrue(scrollView.hasVerticalScroller)
        XCTAssertFalse(scrollView.hasHorizontalScroller)
        XCTAssertFalse(scrollView.drawsBackground)
        XCTAssertEqual(scrollView.autoresizingMask, [.width, .height])
        XCTAssertFalse(scrollView.translatesAutoresizingMaskIntoConstraints)
    }

    // The text view's frame is read first, before anything lays out its
    // text, because laying out a resizable text view can resize it.
    func testTextViewGrowsOnlyVerticallyAndTracksTheScrollViewsWidth() throws {
        let view = makeView()
        let textView: NSTextView = view.textView
        let frame = textView.frame

        XCTAssertEqual(frame.origin, NSPoint(x: 0, y: 0))
        XCTAssertEqual(frame.width, textViewWidth)
        XCTAssertEqual(frame.height, textView.attributedString().height(forWidth: textViewWidth))

        XCTAssertEqual(textView.string, message)
        XCTAssertEqual(textView.font, NSFont.systemFont(ofSize: NSFont.smallSystemFontSize))
        XCTAssertFalse(textView.drawsBackground)
        XCTAssertFalse(textView.isSelectable)
        XCTAssertFalse(textView.isEditable)
        XCTAssertEqual(textView.minSize, NSSize(width: 0, height: 0))
        XCTAssertEqual(textView.maxSize, NSSize(width: floatMax, height: floatMax))
        XCTAssertFalse(textView.isHorizontallyResizable)
        XCTAssertTrue(textView.isVerticallyResizable)
        XCTAssertEqual(textView.autoresizingMask, [.width])
        XCTAssertTrue(textView.translatesAutoresizingMaskIntoConstraints)
        XCTAssertEqual(textView.textContainer?.containerSize.height, floatMax)
        XCTAssertEqual(textView.textContainer?.widthTracksTextView, true)
    }

    func testConstraintsGiveTheScrollViewAFixedSizeBelowTheButton() throws {
        let view = makeView()
        let button = try disclosureButton(view)
        let scrollView = try XCTUnwrap(privateScrollView(view))

        XCTAssertTrue(hasActiveConstraint(view.constraints, scrollView, .leading, view, .leading, constant: 8))
        XCTAssertTrue(hasActiveConstraint(view.constraints, scrollView, .top, button, .bottom, constant: 3))
        XCTAssertTrue(hasActiveConstraint(scrollView.constraints, scrollView, .width, nil, .notAnAttribute,
                                          constant: textViewWidth))
        XCTAssertTrue(hasActiveConstraint(scrollView.constraints, scrollView, .height, nil, .notAnAttribute,
                                          constant: 100))
        XCTAssertEqual(view.constraints.count, 6)
        XCTAssertTrue(view.textView.constraints.isEmpty)
    }

    // MARK: - Geometry

    func testHeightWhenOpenIsTheMeasuredHeightWhenBelowTheMaximum() throws {
        let view = makeView(maximumHeight: 1000)
        let measured = try measuredHeight(view)
        XCTAssertGreaterThan(measured, 5)
        XCTAssertLessThan(measured, 1000)

        XCTAssertEqual(heightWhenOpen(view), measured)
    }

    func testHeightWhenOpenIsTheMaximumWhenTheTextIsTaller() throws {
        let view = makeView(maximumHeight: 5)
        XCTAssertGreaterThan(try measuredHeight(view), 5)

        XCTAssertEqual(heightWhenOpen(view), 5)
    }

    // Unlike the base view, the open height is the height of the text alone,
    // not counting the button above it.
    func testOpenSizeIsTheTextWidthBesideTheButtonAndTheLimitedHeight() throws {
        let view = makeView(maximumHeight: 5)
        let button = try disclosureButton(view)
        let label = try XCTUnwrap(view.subviews.dropFirst().first)

        XCTAssertEqual(view.intrinsicContentSize,
                       NSSize(width: label.frame.width + button.frame.width, height: button.frame.maxY))
        button.state = .on
        XCTAssertEqual(view.intrinsicContentSize, NSSize(width: textViewWidth + button.frame.width, height: 5))
    }

    // The scroll view goes 8 points in from the left and 3 points below the
    // button, as wide as the whole view and as tall as what is left below it.
    func testResizeSubviewsPlacesTheScrollViewBelowTheButton() throws {
        let view = makeView()
        let button = try disclosureButton(view)
        let scrollView = try XCTUnwrap(privateScrollView(view))
        view.frame = NSRect(x: 0, y: 0, width: 400, height: 200)

        view.resizeSubviews(withOldSize: .zero)

        let top = button.frame.maxY + 3
        XCTAssertEqual(scrollView.frame, NSRect(x: 8, y: top, width: 400, height: 200 - top))
    }

    // MARK: - The disclosure button

    func testPressingTheButtonShowsAndHidesTheScrollView() throws {
        let view = makeView()
        let button = try disclosureButton(view)
        let scrollView = try XCTUnwrap(privateScrollView(view))
        var calls = 0
        view.requestLayout = { calls += 1 }

        sendAction(of: button, state: .on)

        XCTAssertFalse(scrollView.isHidden)
        XCTAssertFalse(view.textView.isHidden)
        XCTAssertEqual(view.constraints.count, 6)
        XCTAssertEqual(calls, 1)

        sendAction(of: button, state: .off)

        XCTAssertTrue(scrollView.isHidden)
        XCTAssertTrue(view.textView.isHidden)
        XCTAssertEqual(calls, 2)
    }

    // The text view is given a height that does not fit its text. After the
    // call its height is the one sizeToFit gives, which a second sizeToFit
    // leaves unchanged. The test does not compare that height with the
    // message's measured height, because in the test host, with the text
    // view in no window, sizeToFit gives a different height than
    // heightForWidth: does. The block records the height it sees, to show
    // that the text view is sized before the block is called.
    func testCallRequestLayoutSizesTheTextViewToFitAndCallsTheBlock() throws {
        let view = makeView()
        let textView: NSTextView = view.textView
        var calls = 0
        var heightSeenByTheBlock: CGFloat?
        view.requestLayout = {
            calls += 1
            heightSeenByTheBlock = textView.frame.height
        }
        var frame = textView.frame
        frame.size.height = 777
        textView.frame = frame

        callRequestLayout(view)

        XCTAssertEqual(calls, 1)
        let height = textView.frame.height
        XCTAssertNotEqual(height, 777)
        XCTAssertEqual(heightSeenByTheBlock, height)
        textView.sizeToFit()
        XCTAssertEqual(textView.frame.height, height)
    }
}

final class iTermAccessoryViewUnfuckerTests: XCTestCase {
    // A view whose intrinsic content size is fixed by the test.
    private final class FixedIntrinsicSizeView: NSView {
        var fixedSize = NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)

        override var intrinsicContentSize: NSSize {
            return fixedSize
        }
    }

    private func makeContent(intrinsicSize: NSSize) -> FixedIntrinsicSizeView {
        let content = FixedIntrinsicSizeView(frame: NSRect(x: 3, y: 4, width: 70, height: 80))
        content.fixedSize = intrinsicSize
        return content
    }

    // The wrapper is placed away from the origin so that a test can see that
    // layout keeps its origin.
    private func makeWrapper(_ content: NSView) -> iTermAccessoryViewUnfucker {
        let wrapper: iTermAccessoryViewUnfucker = iTermAccessoryViewUnfucker(view: content)
        wrapper.setFrameOrigin(NSPoint(x: 7, y: 9))
        return wrapper
    }

    // MARK: - initWithView:

    // The content's bounds are given a size other than its frame's, so the
    // test can tell which one sizes the wrapper.
    func testInitSizesTheWrapperToTheContentsBoundsAndAddsTheContent() {
        let content = NSView(frame: NSRect(x: 10, y: 20, width: 30, height: 40))
        content.setBoundsSize(NSSize(width: 60, height: 80))
        XCTAssertNotEqual(content.bounds.size, content.frame.size)

        let wrapper: iTermAccessoryViewUnfucker = iTermAccessoryViewUnfucker(view: content)

        XCTAssertEqual(wrapper.frame, NSRect(origin: .zero, size: content.bounds.size))
        XCTAssertTrue(wrapper.contentView === content)
        XCTAssertEqual(wrapper.subviews.count, 1)
        XCTAssertTrue(wrapper.subviews.first === content)
        XCTAssertEqual(content.frame, NSRect(x: 10, y: 20, width: 30, height: 40))
    }

    // MARK: - layout

    func testLayoutTakesTheContentsIntrinsicSizeAndKeepsTheOrigin() {
        let content = makeContent(intrinsicSize: NSSize(width: 120, height: 45))
        let wrapper = makeWrapper(content)

        wrapper.layout()

        XCTAssertEqual(wrapper.frame, NSRect(x: 7, y: 9, width: 120, height: 45))
        XCTAssertEqual(content.frame, NSRect(x: 0, y: 0, width: 120, height: 45))
    }

    // Zero is a size, not the absence of one.
    func testLayoutTakesAZeroIntrinsicSize() {
        let content = makeContent(intrinsicSize: NSSize(width: 0, height: 0))
        let wrapper = makeWrapper(content)

        wrapper.layout()

        XCTAssertEqual(wrapper.frame, NSRect(x: 7, y: 9, width: 0, height: 0))
        XCTAssertEqual(content.frame, NSRect(x: 0, y: 0, width: 0, height: 0))
    }

    func testLayoutTakesTheContentsFrameSizeWhenItHasNoIntrinsicWidth() {
        let content = makeContent(intrinsicSize: NSSize(width: NSView.noIntrinsicMetric, height: 5))
        let wrapper = makeWrapper(content)

        wrapper.layout()

        XCTAssertEqual(wrapper.frame, NSRect(x: 7, y: 9, width: 70, height: 80))
        XCTAssertEqual(content.frame, NSRect(x: 0, y: 0, width: 70, height: 80))
    }

    func testLayoutTakesTheContentsFrameSizeWhenItHasNoIntrinsicHeight() {
        let content = makeContent(intrinsicSize: NSSize(width: 5, height: NSView.noIntrinsicMetric))
        let wrapper = makeWrapper(content)

        wrapper.layout()

        XCTAssertEqual(wrapper.frame, NSRect(x: 7, y: 9, width: 70, height: 80))
        XCTAssertEqual(content.frame, NSRect(x: 0, y: 0, width: 70, height: 80))
    }

    func testLayoutTakesTheContentsFrameSizeWhenItHasNoIntrinsicSize() {
        let content = makeContent(intrinsicSize: NSSize(width: NSView.noIntrinsicMetric,
                                                        height: NSView.noIntrinsicMetric))
        let wrapper = makeWrapper(content)

        wrapper.layout()

        XCTAssertEqual(wrapper.frame, NSRect(x: 7, y: 9, width: 70, height: 80))
        XCTAssertEqual(content.frame, NSRect(x: 0, y: 0, width: 70, height: 80))
    }

    // The wrapper's layout replaces NSView's: it never lets Auto Layout place
    // the content. While the test runs, NSView's -layout is replaced by one
    // that counts calls made for the wrapper, and the original is put back
    // afterwards.
    func testLayoutDoesNotCallNSViewsLayout() throws {
        let content = makeContent(intrinsicSize: NSSize(width: 120, height: 45))
        let wrapper = makeWrapper(content)
        let method = try XCTUnwrap(class_getInstanceMethod(NSView.self, #selector(NSView.layout)))
        var superCalls = 0
        let counter: @convention(block) (NSView) -> Void = { receiver in
            if receiver === wrapper {
                superCalls += 1
            }
        }
        let counterIMP = imp_implementationWithBlock(counter)
        let original = method_setImplementation(method, counterIMP)
        defer {
            method_setImplementation(method, original)
            imp_removeBlock(counterIMP)
        }

        wrapper.layout()

        XCTAssertEqual(superCalls, 0)
        XCTAssertEqual(wrapper.frame.size, NSSize(width: 120, height: 45))
    }
}
