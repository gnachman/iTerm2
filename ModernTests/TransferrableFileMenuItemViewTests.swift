//
//  TransferrableFileMenuItemViewTests.swift
//  iTerm2 ModernTests
//
//  TransferrableFileMenuItemView is the view of one file in the Downloads or Uploads menu. It
//  draws the file name, a subheading, a status on the left of the bottom row and “<transferred>
//  of <size>” on its right, holds the progress bar, and shows the controller's selection
//  background (an NSVisualEffectView it does not own) while its menu item is highlighted. It
//  also asks sibling views that were last drawn highlighted to draw again, because AppKit can
//  leave a stale highlight behind when a menu is reopened. These tests drive it the way
//  TransferrableFileMenuItemViewController does, through its Objective-C interface.
//

import XCTest
@testable import iTerm2SharedARC

// A menu item that always reports itself highlighted, as AppKit does for the item under the
// pointer while the menu is tracking.
private final class HighlightedMenuItem: NSMenuItem {
    override var isHighlighted: Bool {
        return true
    }
}

// A view whose drawing is given by a closure, used to draw what the menu item view is expected
// to draw through the same rendering path.
private final class ReferenceView: NSView {
    var drawing: ((NSRect) -> Void)?

    override func draw(_ dirtyRect: NSRect) {
        drawing?(bounds)
    }
}

// Counts the requests to draw again that the view under test sends to its siblings. A view in no
// window does not keep needsDisplay, so the request itself is recorded.
private final class RecordingMenuItemView: TransferrableFileMenuItemView {
    var displayRequests = 0

    override var needsDisplay: Bool {
        get {
            return super.needsDisplay
        }
        set {
            if newValue {
                displayRequests += 1
            }
            super.needsDisplay = newValue
        }
    }
}

@MainActor
final class TransferrableFileMenuItemViewTests: XCTestCase {
    // The controller makes the view 300 by 63 points.
    private let frame = NSRect(x: 0, y: 0, width: 300, height: 63)
    private let margin: CGFloat = 14

    // MARK: - Helpers

    private func makeView(effectView: NSVisualEffectView? = nil) -> TransferrableFileMenuItemView {
        let view: TransferrableFileMenuItemView = TransferrableFileMenuItemView(frame: frame, effectView: effectView)
        view.appearance = NSAppearance(named: .aqua)
        return view
    }

    private func render(_ view: NSView) throws -> Data {
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    // Draws what the menu item view draws for the given values, following its layout: the name
    // at the top in 14 point text, the subheading under it and the bottom row in 10 point text,
    // all inset by 14 points on each side, with the bottom row split by
    // TransferrableFileStatusRowLayout.
    private func drawExpected(bounds: NSRect,
                              highlighted: Bool,
                              filename: String?,
                              subheading: String?,
                              statusMessage: String?,
                              size: Int64,
                              bytesTransferred: Int64) {
        let textColor: NSColor
        let grayColor: NSColor
        if highlighted {
            textColor = .selectedMenuItemTextColor
            grayColor = .alternateSelectedControlTextColor
        } else {
            textColor = .textColor
            grayColor = NSColor.textColor.withAlphaComponent(0.8)
        }
        let left = NSMutableParagraphStyle()
        left.alignment = .left
        left.lineBreakMode = .byTruncatingTail
        let right = NSMutableParagraphStyle()
        right.alignment = .right
        right.lineBreakMode = .byTruncatingTail
        let nameAttributes: [NSAttributedString.Key: Any] = [.paragraphStyle: left,
                                                             .font: NSFont.systemFont(ofSize: 14),
                                                             .foregroundColor: textColor]
        let sizeAttributes: [NSAttributedString.Key: Any] = [.paragraphStyle: right,
                                                             .font: NSFont.systemFont(ofSize: 10),
                                                             .foregroundColor: grayColor]
        let smallAttributes: [NSAttributedString.Key: Any] = [.foregroundColor: grayColor,
                                                              .paragraphStyle: left,
                                                              .font: NSFont.systemFont(ofSize: 10)]
        let textHeight = filename.map { ($0 as NSString).size(withAttributes: nameAttributes).height } ?? 0
        let sizeString: String
        if size >= 0 {
            let format = Bundle.main.localizedString(forKey: "TransferrableFileMenuItemView.SizeProgress",
                                                     value: "%1$@ of %2$@",
                                                     table: nil)
            sizeString = String(format: format,
                                NSString.it_formatBytes(Double(bytesTransferred)),
                                NSString.it_formatBytes(Double(size)))
        } else {
            sizeString = ""
        }
        let smallHeight = (sizeString as NSString).size(withAttributes: sizeAttributes).height
        let width = bounds.width - 2 * margin
        let topY = bounds.height - textHeight - 3
        (filename as NSString?)?.draw(in: NSRect(x: margin, y: topY, width: width, height: textHeight),
                                      withAttributes: nameAttributes)
        (subheading as NSString?)?.draw(in: NSRect(x: margin,
                                                   y: topY - smallHeight - 1,
                                                   width: width,
                                                   height: smallHeight),
                                        withAttributes: smallAttributes)
        let statusWidth = statusMessage.map { ($0 as NSString).size(withAttributes: smallAttributes).width } ?? 0
        let layout = TransferrableFileStatusRowLayout(
            rowRect: NSRect(x: margin, y: 3, width: width, height: smallHeight),
            statusWidth: statusWidth,
            sizeWidth: (sizeString as NSString).size(withAttributes: sizeAttributes).width)
        (statusMessage as NSString?)?.draw(in: layout.statusRect, withAttributes: smallAttributes)
        (sizeString as NSString).draw(in: layout.sizeRect, withAttributes: sizeAttributes)
    }

    private func expectedRendering(highlighted: Bool,
                                   filename: String?,
                                   subheading: String?,
                                   statusMessage: String?,
                                   size: Int64,
                                   bytesTransferred: Int64) throws -> Data {
        let reference = ReferenceView(frame: frame)
        reference.appearance = NSAppearance(named: .aqua)
        reference.drawing = { bounds in
            self.drawExpected(bounds: bounds,
                         highlighted: highlighted,
                         filename: filename,
                         subheading: subheading,
                         statusMessage: statusMessage,
                         size: size,
                         bytesTransferred: bytesTransferred)
        }
        return try render(reference)
    }

    private func configure(_ view: TransferrableFileMenuItemView,
                           filename: String?,
                           subheading: String?,
                           statusMessage: String?,
                           size: Int64,
                           bytesTransferred: Int64) {
        view.filename = filename
        view.subheading = subheading
        view.statusMessage = statusMessage
        view.size = size
        view.bytesTransferred = bytesTransferred
        // The progress bar draws itself; these tests check only what the menu item view draws.
        view.progressIndicator?.isHidden = true
    }

    // Puts the view in a container that is the view of a menu item, as the controller does.
    private func install(_ view: NSView, in item: NSMenuItem) {
        let container = NSView(frame: frame)
        container.addSubview(view)
        item.view = container
    }

    // MARK: - Initialization

    func testInitAddsProgressIndicatorAcrossTheMarginsAndLeavesValuesEmpty() throws {
        let view = makeView()
        let indicator = try XCTUnwrap(view.progressIndicator)
        XCTAssertTrue(indicator.superview === view)
        XCTAssertEqual(indicator.frame, NSRect(x: 14, y: 17, width: 272, height: 6))
        XCTAssertEqual(indicator.fraction, 0)
        XCTAssertEqual(view.subviews.count, 1)
        XCTAssertNil(view.filename)
        XCTAssertNil(view.subheading)
        XCTAssertNil(view.statusMessage)
        XCTAssertEqual(view.size, 0)
        XCTAssertEqual(view.bytesTransferred, 0)
        XCTAssertFalse(view.lastDrawnHighlighted)
    }

    func testInitSizesProgressIndicatorFromTheGivenWidth() throws {
        let view: TransferrableFileMenuItemView = TransferrableFileMenuItemView(
            frame: NSRect(x: 5, y: 7, width: 100, height: 40),
            effectView: nil)
        let indicator = try XCTUnwrap(view.progressIndicator)
        XCTAssertEqual(indicator.frame, NSRect(x: 14, y: 17, width: 72, height: 6))
    }

    // The view refers to the controller's selection background without keeping it alive.
    func testDoesNotKeepTheEffectViewAlive() {
        weak var weakEffectView: NSVisualEffectView?
        var view: TransferrableFileMenuItemView?
        autoreleasepool {
            let effectView = NSVisualEffectView(frame: frame)
            weakEffectView = effectView
            view = makeView(effectView: effectView)
        }
        XCTAssertNil(weakEffectView)
        XCTAssertNotNil(view)
    }

    // MARK: - Drawing state

    func testDrawingWhileNotHighlightedHidesTheSelectionBackground() throws {
        let effectView = NSVisualEffectView(frame: frame)
        effectView.state = .active
        effectView.isHidden = false
        let view = makeView(effectView: effectView)
        view.lastDrawnHighlighted = true
        _ = try render(view)
        XCTAssertFalse(view.lastDrawnHighlighted)
        XCTAssertEqual(effectView.state, .inactive)
        XCTAssertTrue(effectView.isHidden)
    }

    func testDrawingWhileHighlightedShowsTheSelectionBackground() throws {
        let effectView = NSVisualEffectView(frame: frame)
        effectView.state = .inactive
        effectView.isHidden = true
        let view = makeView(effectView: effectView)
        let item = HighlightedMenuItem(title: "", action: nil, keyEquivalent: "")
        install(view, in: item)
        XCTAssertTrue(view.enclosingMenuItem === item)
        _ = try render(view)
        XCTAssertTrue(view.lastDrawnHighlighted)
        XCTAssertEqual(effectView.state, .active)
        XCTAssertFalse(effectView.isHidden)
    }

    func testDrawingWithNoEffectViewStillRecordsTheHighlight() throws {
        let view = makeView()
        let item = HighlightedMenuItem(title: "", action: nil, keyEquivalent: "")
        install(view, in: item)
        _ = try render(view)
        XCTAssertTrue(view.lastDrawnHighlighted)
    }

    // MARK: - Rendering

    private func assertRendersAsExpected(highlighted: Bool,
                                         filename: String?,
                                         subheading: String?,
                                         statusMessage: String?,
                                         size: Int64,
                                         bytesTransferred: Int64,
                                         file: StaticString = #filePath,
                                         line: UInt = #line) throws {
        let view = makeView()
        configure(view,
                  filename: filename,
                  subheading: subheading,
                  statusMessage: statusMessage,
                  size: size,
                  bytesTransferred: bytesTransferred)
        // A view refers to its menu item weakly, so the item is kept here until the view has
        // drawn.
        let item = HighlightedMenuItem(title: "", action: nil, keyEquivalent: "")
        if highlighted {
            install(view, in: item)
        }
        let actual = try withExtendedLifetime(item) {
            try render(view)
        }
        let expected = try expectedRendering(highlighted: highlighted,
                                             filename: filename,
                                             subheading: subheading,
                                             statusMessage: statusMessage,
                                             size: size,
                                             bytesTransferred: bytesTransferred)
        XCTAssertEqual(actual, expected, "The view did not draw what was expected", file: file, line: line)
        // Guards against a comparison of two empty drawings.
        let blank = try render(ReferenceView(frame: frame))
        XCTAssertNotEqual(actual, blank, "The view drew nothing", file: file, line: line)
    }

    func testRendersNameSubheadingStatusAndSize() throws {
        try assertRendersAsExpected(highlighted: false,
                                    filename: "archive.tar.gz",
                                    subheading: "user@example.com:/tmp",
                                    statusMessage: "Downloading…",
                                    size: 20_000_000,
                                    bytesTransferred: 1_234_567)
    }

    func testRendersEmptySizeWhenTheSizeIsUnknown() throws {
        try assertRendersAsExpected(highlighted: false,
                                    filename: "stream.log",
                                    subheading: "host",
                                    statusMessage: "Starting…",
                                    size: -1,
                                    bytesTransferred: 512)
    }

    func testRendersWithNothingSetButTheSize() throws {
        try assertRendersAsExpected(highlighted: false,
                                    filename: nil,
                                    subheading: nil,
                                    statusMessage: nil,
                                    size: 0,
                                    bytesTransferred: 0)
    }

    func testRendersLongStatusBesideTheSize() throws {
        try assertRendersAsExpected(highlighted: false,
                                    filename: "a very long file name that will not fit in the menu item at all.txt",
                                    subheading: "a subheading that is also far too long to fit in the menu item",
                                    statusMessage: "Abgeschlossen, einige Objekte ausgelassen",
                                    size: 223,
                                    bytesTransferred: 223)
    }

    func testRendersHighlightedColors() throws {
        try assertRendersAsExpected(highlighted: true,
                                    filename: "photo.jpg",
                                    subheading: "host",
                                    statusMessage: "Finished",
                                    size: 5_500_000_000,
                                    bytesTransferred: 5_500_000_000)
    }

    // MARK: - Stale highlights on sibling items

    private struct Siblings {
        let menu: NSMenu
        let drawn: TransferrableFileMenuItemView
        let stale: RecordingMenuItemView
        let current: RecordingMenuItemView
        let plain: NSView
    }

    private func makeRecordingView() -> RecordingMenuItemView {
        let view: RecordingMenuItemView = RecordingMenuItemView(frame: frame, effectView: nil)
        view.appearance = NSAppearance(named: .aqua)
        return view
    }

    // A menu whose items' views are, in order: the view that draws, a view last drawn
    // highlighted whose item is no longer highlighted, a view last drawn highlighted whose item
    // is still highlighted, and a view of another class.
    private func makeSiblings() -> Siblings {
        let menu = NSMenu()
        let drawn = makeView()
        let stale = makeRecordingView()
        let current = makeRecordingView()
        let plain = NSView(frame: frame)
        let items = [NSMenuItem(title: "", action: nil, keyEquivalent: ""),
                     NSMenuItem(title: "", action: nil, keyEquivalent: ""),
                     HighlightedMenuItem(title: "", action: nil, keyEquivalent: ""),
                     NSMenuItem(title: "", action: nil, keyEquivalent: "")]
        for (item, itemView) in zip(items, [drawn, stale, current, plain] as [NSView]) {
            item.view = itemView
            menu.addItem(item)
        }
        stale.lastDrawnHighlighted = true
        current.lastDrawnHighlighted = true
        return Siblings(menu: menu, drawn: drawn, stale: stale, current: current, plain: plain)
    }

    // Renders the view that draws and returns how many requests to draw again the stale sibling
    // and the still highlighted sibling received meanwhile. AppKit itself also sets needsDisplay
    // on a view, so only the change across the drawing is counted.
    private func requestsWhileDrawing(_ siblings: Siblings) throws -> (stale: Int, current: Int) {
        let staleBefore = siblings.stale.displayRequests
        let currentBefore = siblings.current.displayRequests
        _ = try render(siblings.drawn)
        return (siblings.stale.displayRequests - staleBefore,
                siblings.current.displayRequests - currentBefore)
    }

    func testDrawingAsksAStaleHighlightedSiblingToDrawAgain() throws {
        let siblings = makeSiblings()
        XCTAssertTrue(siblings.drawn.enclosingMenuItem?.menu === siblings.menu)
        let requests = try requestsWhileDrawing(siblings)
        XCTAssertEqual(requests.stale, 1)
        XCTAssertEqual(requests.current, 0)
    }

    func testAStaleSiblingIsAskedOnceUntilItDraws() throws {
        let siblings = makeSiblings()
        XCTAssertEqual(try requestsWhileDrawing(siblings).stale, 1)

        // Its redraw is still pending, so it is not asked again.
        XCTAssertEqual(try requestsWhileDrawing(siblings).stale, 0)

        // Once it has drawn, unhighlighted, it is no longer stale.
        _ = try render(siblings.stale)
        XCTAssertFalse(siblings.stale.lastDrawnHighlighted)
        XCTAssertEqual(try requestsWhileDrawing(siblings).stale, 0)

        // A sibling that draws highlighted and then loses the highlight is asked again.
        siblings.stale.lastDrawnHighlighted = true
        XCTAssertEqual(try requestsWhileDrawing(siblings).stale, 1)
    }
}
