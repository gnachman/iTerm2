//
//  TextViewWrapperTests.swift
//  iTerm2 ModernTests
//
//  TextViewWrapper is the document view of each session's scroll view. It holds the session's
//  PTYTextView, placed below a top margin whose height is the Top & bottom margins setting, and
//  draws nothing itself. It stays transparent (alpha 0) unless something it holds must be seen
//  while the Metal renderer draws the terminal: a visible annotation, a content navigation
//  shortcut, or a subview that adopts iTermMetalDisabling (a porthole, for example).
//
//  The tests call the methods AppKit and PTYSession call, and post the notifications the view
//  observes, as the app does.
//

import XCTest
@testable import iTerm2SharedARC

// A text view that records the calls the wrapper makes to it, including each frame it is given.
// Its adjustScroll(_:) moves the proposed rectangle by a fixed amount, so a forwarded result can be
// told from the proposal.
private final class RecordingTextView: PTYTextView {
    var marginColorUpdates = 0
    var adjustScrollProposals: [NSRect] = []
    var frameAssignments: [NSRect] = []

    override var frame: NSRect {
        get {
            return super.frame
        }
        set {
            frameAssignments.append(newValue)
            super.frame = newValue
        }
    }

    override func updateMarginColor() -> Bool {
        marginColorUpdates += 1
        return false
    }

    override func adjustScroll(_ newVisible: NSRect) -> NSRect {
        adjustScrollProposals.append(newVisible)
        var result = newVisible
        result.origin.y += 1000
        return result
    }
}

// A view that, like a porthole, needs the wrapper to be opaque so that it can be seen.
private final class MetalDisablingView: NSView, iTermMetalDisabling {
    func viewDisablesMetal() -> Bool {
        return true
    }
}

final class TextViewWrapperTests: XCTestCase {
    // Every view and window these tests make is kept until the test host exits. Freeing a
    // wrapper in the test host was seen to leave a freed object in AppKit's table of views with a
    // changed alpha (-[NSView _setDrawDelegate:]), and a later view's alpha change or dealloc then
    // crashed the host in -[NSConcreteMapTable rehashAround:].
    private static var keptObjects: [AnyObject] = []

    private var savedTopBottomMargins: Int32 = 0

    override func setUp() {
        super.setUp()
        savedTopBottomMargins = iTermPreferences.int(forKey: kPreferenceKeyTopBottomMargins)
    }

    override func tearDown() {
        iTermPreferences.setInt(savedTopBottomMargins, forKey: kPreferenceKeyTopBottomMargins)
        super.tearDown()
    }

    private func kept<T: AnyObject>(_ object: T) -> T {
        Self.keptObjects.append(object)
        return object
    }

    private func makeWrapper(width: CGFloat = 10, height: CGFloat = 10) -> TextViewWrapper {
        return kept(TextViewWrapper(frame: NSRect(x: 0, y: 0, width: width, height: height)))
    }

    private func makeTextView(width: CGFloat = 100, height: CGFloat = 50) -> RecordingTextView {
        return kept(RecordingTextView(frame: NSRect(x: 3, y: 4, width: width, height: height)))
    }

    private func makeView(_ frame: NSRect = .zero) -> NSView {
        return kept(NSView(frame: frame))
    }

    // Counts a view's requests to be redrawn. A view that is not on screen keeps needsDisplay
    // false whatever it is told, so the value cannot show a request; key-value observing of
    // needsDisplay is told of every call of -setNeedsDisplay:, which is what is counted. The
    // count stops when the returned counter is freed.
    private final class RedrawCounter {
        var count = 0
        var observation: NSKeyValueObservation?
    }

    private func countRedraws(of view: NSView) -> RedrawCounter {
        let counter = RedrawCounter()
        counter.observation = view.observe(\.needsDisplay) { [weak counter] _, _ in
            counter?.count += 1
        }
        return counter
    }

    // The wrapper's alpha is 0 only while no annotation is visible anywhere in the app. Another
    // test that leaves a note visible would make that expectation meaningless, so such tests skip.
    private func skipIfAnyNoteVisible() throws {
        try XCTSkipIf(PTYNoteViewController.anyNoteVisible(),
                      "An annotation is visible somewhere in the test host, so the wrapper is opaque")
    }

    // MARK: - Initialization and alpha

    func testNewWrapperIsTransparent() throws {
        try skipIfAnyNoteVisible()
        let wrapper = makeWrapper()
        XCTAssertEqual(wrapper.alphaValue, 0)
    }

    func testMetalDisablingSubviewMakesWrapperOpaque() throws {
        try skipIfAnyNoteVisible()
        let wrapper = makeWrapper()
        wrapper.addSubview(kept(MetalDisablingView(frame: .zero)))
        XCTAssertEqual(wrapper.alphaValue, 1)
    }

    func testOrdinarySubviewLeavesWrapperTransparent() throws {
        try skipIfAnyNoteVisible()
        let wrapper = makeWrapper()
        wrapper.addSubview(makeView())
        XCTAssertEqual(wrapper.alphaValue, 0)
    }

    // A porthole is a subview of the text view, not of the wrapper. The text view posts
    // iTermPortholesDidChange when it adds one, and the wrapper then looks among the text view's
    // subviews too.
    func testPortholesNotificationFindsMetalDisablingViewInTextView() throws {
        try skipIfAnyNoteVisible()
        let wrapper = makeWrapper()
        let textView = makeTextView()
        wrapper.addSubview(textView)
        XCTAssertEqual(wrapper.alphaValue, 0)
        textView.addSubview(kept(MetalDisablingView(frame: .zero)))
        XCTAssertEqual(wrapper.alphaValue, 0, "Nothing has told the wrapper yet")
        NotificationCenter.default.post(name: .iTermPortholesDidChange, object: nil)
        XCTAssertEqual(wrapper.alphaValue, 1)
    }

    func testAnnotationVisibilityNotificationUpdatesAlpha() throws {
        try skipIfAnyNoteVisible()
        let wrapper = makeWrapper()
        let textView = makeTextView()
        wrapper.addSubview(textView)
        textView.addSubview(kept(MetalDisablingView(frame: .zero)))
        NotificationCenter.default.post(name: NSNotification.Name(iTermAnnotationVisibilityDidChange),
                                        object: nil)
        XCTAssertEqual(wrapper.alphaValue, 1)
    }

    func testContentNavigationShortcutsMakeWrapperOpaque() throws {
        try skipIfAnyNoteVisible()
        let wrapper = makeWrapper()
        let textView = makeTextView()
        wrapper.addSubview(textView)
        XCTAssertEqual(wrapper.alphaValue, 0)
        // Only the number of shortcuts matters to the wrapper.
        textView.contentNavigationShortcuts = NSMutableArray(object: NSObject())
        NotificationCenter.default.post(name: NSNotification.Name(iTermAnnotationVisibilityDidChange),
                                        object: nil)
        XCTAssertEqual(wrapper.alphaValue, 1)
    }

    // The wrapper works out its alpha before the subview leaves, so removing the only view that
    // made it opaque leaves it opaque until the next change.
    func testRemovingMetalDisablingSubviewKeepsAlphaUntilNextChange() throws {
        try skipIfAnyNoteVisible()
        let wrapper = makeWrapper()
        let disabling = kept(MetalDisablingView(frame: .zero))
        wrapper.addSubview(disabling)
        XCTAssertEqual(wrapper.alphaValue, 1)
        disabling.removeFromSuperview()
        XCTAssertEqual(wrapper.alphaValue, 1)
        NotificationCenter.default.post(name: .iTermPortholesDidChange, object: nil)
        XCTAssertEqual(wrapper.alphaValue, 0)
    }

    // MARK: - Adding and removing the text view

    func testAddingTextViewSizesWrapperToIt() {
        iTermPreferences.setInt(7, forKey: kPreferenceKeyTopBottomMargins)
        let wrapper = makeWrapper()
        let textView = makeTextView(width: 100, height: 50)
        wrapper.addSubview(textView)
        XCTAssertEqual(wrapper.frame, NSRect(x: 0, y: 0, width: 100, height: 50))
        // Resizing the wrapper lays the text view out below the margin, and then its origin is
        // moved back to the top.
        XCTAssertEqual(textView.frame, NSRect(x: 0, y: 0, width: 100, height: 43))
        XCTAssertTrue(wrapper.postsFrameChangedNotifications)
        XCTAssertTrue(wrapper.postsBoundsChangedNotifications)
    }

    func testAddingOtherViewLeavesWrapperAlone() {
        let wrapper = makeWrapper()
        wrapper.postsFrameChangedNotifications = false
        wrapper.postsBoundsChangedNotifications = false
        let other = makeView(NSRect(x: 3, y: 4, width: 100, height: 50))
        wrapper.addSubview(other)
        XCTAssertEqual(wrapper.frame, NSRect(x: 0, y: 0, width: 10, height: 10))
        XCTAssertEqual(other.frame, NSRect(x: 3, y: 4, width: 100, height: 50))
        XCTAssertFalse(wrapper.postsFrameChangedNotifications)
        XCTAssertFalse(wrapper.postsBoundsChangedNotifications)
    }

    func testHidingWrapperHidesTextView() {
        let wrapper = makeWrapper()
        let textView = makeTextView()
        wrapper.addSubview(textView)
        wrapper.isHidden = true
        XCTAssertTrue(wrapper.isHidden)
        XCTAssertTrue(textView.isHidden)
        wrapper.isHidden = false
        XCTAssertFalse(wrapper.isHidden)
        XCTAssertFalse(textView.isHidden)
    }

    func testRemovedTextViewIsForgotten() {
        let wrapper = makeWrapper()
        let textView = makeTextView()
        wrapper.addSubview(textView)
        textView.removeFromSuperview()
        wrapper.isHidden = true
        XCTAssertFalse(textView.isHidden, "A removed text view no longer follows the wrapper")
        XCTAssertEqual(wrapper.adjustScroll(NSRect(x: 1, y: 2, width: 3, height: 4)), .zero)
    }

    func testRemovingOtherViewKeepsTextView() {
        let wrapper = makeWrapper()
        let textView = makeTextView()
        wrapper.addSubview(textView)
        let other = makeView()
        wrapper.addSubview(other)
        other.removeFromSuperview()
        wrapper.isHidden = true
        XCTAssertTrue(textView.isHidden)
    }

    // MARK: - Scrolling

    func testAdjustScrollForwardsToTextView() {
        let wrapper = makeWrapper()
        let textView = makeTextView()
        wrapper.addSubview(textView)
        let proposal = NSRect(x: 1, y: 2, width: 3, height: 4)
        XCTAssertEqual(wrapper.adjustScroll(proposal), NSRect(x: 1, y: 1002, width: 3, height: 4))
        XCTAssertEqual(textView.adjustScrollProposals, [proposal])
    }

    func testAdjustScrollWithoutTextViewIsZero() {
        let wrapper = makeWrapper()
        XCTAssertEqual(wrapper.adjustScroll(NSRect(x: 1, y: 2, width: 3, height: 4)), .zero)
    }

    // The clip view posts NSViewBoundsDidChangeNotification as it scrolls. The wrapper answers
    // only its own superview's.
    func testScrollingSuperviewUpdatesMarginColorAndRedraws() {
        let superview = makeView(NSRect(x: 0, y: 0, width: 200, height: 200))
        let wrapper = makeWrapper()
        superview.addSubview(wrapper)
        let textView = makeTextView()
        wrapper.addSubview(textView)
        let redraws = countRedraws(of: wrapper)
        NotificationCenter.default.post(name: NSView.boundsDidChangeNotification, object: superview)
        XCTAssertEqual(textView.marginColorUpdates, 1)
        XCTAssertEqual(redraws.count, 1)
    }

    func testScrollingAnotherViewIsIgnored() {
        let superview = makeView(NSRect(x: 0, y: 0, width: 200, height: 200))
        let wrapper = makeWrapper()
        superview.addSubview(wrapper)
        let textView = makeTextView()
        wrapper.addSubview(textView)
        let redraws = countRedraws(of: wrapper)
        NotificationCenter.default.post(name: NSView.boundsDidChangeNotification,
                                        object: makeView())
        XCTAssertEqual(textView.marginColorUpdates, 0)
        XCTAssertEqual(redraws.count, 0)
    }

    // MARK: - Geometry and drawing

    func testIsFlipped() {
        let wrapper = makeWrapper()
        XCTAssertTrue(wrapper.isFlipped)
    }

    // The text view fills the wrapper below a top margin of the Top & bottom margins setting.
    func testResizeSubviewsPlacesTextViewBelowMargin() {
        let wrapper = makeWrapper()
        let textView = makeTextView(width: 100, height: 50)
        wrapper.addSubview(textView)
        wrapper.autoresizesSubviews = false
        wrapper.setFrameSize(NSSize(width: 300, height: 200))

        iTermPreferences.setInt(5, forKey: kPreferenceKeyTopBottomMargins)
        wrapper.resizeSubviews(withOldSize: NSSize(width: 100, height: 50))
        XCTAssertEqual(textView.frame, NSRect(x: 0, y: 5, width: 300, height: 195))

        iTermPreferences.setInt(12, forKey: kPreferenceKeyTopBottomMargins)
        wrapper.resizeSubviews(withOldSize: NSSize(width: 300, height: 200))
        XCTAssertEqual(textView.frame, NSRect(x: 0, y: 12, width: 300, height: 188))
    }

    // When the wrapper is shorter than the margin, the text view's height goes negative. A frame
    // that covers the same area with a positive height is not taken as already correct: the text
    // view's frame is compared field by field, and the text view is given the new frame.
    func testResizeSubviewsComparesFramesExactly() {
        let wrapper = makeWrapper()
        let textView = makeTextView(width: 100, height: 50)
        wrapper.addSubview(textView)
        wrapper.autoresizesSubviews = false
        wrapper.setFrameSize(NSSize(width: 100, height: 0))
        textView.frame = NSRect(x: 0, y: 0, width: 100, height: 2)
        textView.frameAssignments = []

        iTermPreferences.setInt(2, forKey: kPreferenceKeyTopBottomMargins)
        wrapper.resizeSubviews(withOldSize: NSSize(width: 100, height: 50))
        XCTAssertEqual(textView.frameAssignments.map { [$0.origin.x, $0.origin.y, $0.size.width, $0.size.height] },
                       [[0, 2, 100, -2]])
    }

    // The wrapper draws nothing: the text view and the views behind the scroll view draw the
    // terminal and its background.
    func testDrawsNothing() throws {
        let wrapper = makeWrapper(width: 8, height: 8)
        let rep = try XCTUnwrap(wrapper.bitmapImageRepForCachingDisplay(in: wrapper.bounds))
        wrapper.cacheDisplay(in: wrapper.bounds, to: rep)
        for x in 0..<rep.pixelsWide {
            for y in 0..<rep.pixelsHigh {
                XCTAssertEqual(rep.colorAt(x: x, y: y)?.alphaComponent ?? 0, 0,
                               "pixel \(x), \(y) was drawn")
            }
        }
    }

    // MARK: - useMetal

    func testUseMetalDefaultsToNo() {
        let wrapper = makeWrapper()
        XCTAssertFalse(wrapper.useMetal)
    }

    func testChangingUseMetalRedraws() {
        let wrapper = makeWrapper()
        let redraws = countRedraws(of: wrapper)
        wrapper.useMetal = true
        XCTAssertTrue(wrapper.useMetal)
        XCTAssertEqual(redraws.count, 1)

        wrapper.useMetal = false
        XCTAssertFalse(wrapper.useMetal)
        XCTAssertEqual(redraws.count, 2)
    }

    func testSettingUseMetalToSameValueDoesNotRedraw() {
        let wrapper = makeWrapper()
        wrapper.useMetal = true
        let redraws = countRedraws(of: wrapper)
        wrapper.useMetal = true
        XCTAssertTrue(wrapper.useMetal)
        XCTAssertEqual(redraws.count, 0)
    }
}
