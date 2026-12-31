//
//  FindViewTests.swift
//  iTerm2 ModernTests
//
//  The find bar's two root views. FindView is the old-style bar (FindView.xib): a flipped
//  view that draws a tab-like shape hanging from its top edge. MinimalFindView is the current
//  bar (MinimalFindView.xib): it puts a rounded visual effect view behind its controls and tells
//  its delegate when it lays out its subviews. Both load from their nibs through
//  iTermDropDownFindViewController, the nibs' owner, which is how SessionView loads them.
//  Drawing is checked by rendering into a bitmap at one pixel per point.
//

import XCTest
@testable import iTerm2SharedARC

// Records the cursor rectangles the view adds instead of installing them.
private final class CursorRecordingFindView: FindView {
    var cursorRects: [(NSRect, NSCursor)] = []

    override func addCursorRect(_ rect: NSRect, cursor object: NSCursor) {
        cursorRects.append((rect, object))
    }
}

// Records the cursor rectangles the view adds instead of installing them.
private final class CursorRecordingMinimalFindView: MinimalFindView {
    var cursorRects: [(NSRect, NSCursor)] = []

    override func addCursorRect(_ rect: NSRect, cursor object: NSCursor) {
        cursorRects.append((rect, object))
    }
}

// Counts the layout notifications a MinimalFindView sends.
private final class CountingMinimalFindViewDelegate: NSObject, MinimalFindViewDelegate {
    var count = 0

    func minimalFindViewDidLayout() {
        count += 1
    }
}

// Fills its bounds with the window background color, to give the color that FindView's
// drawing should produce through the same rendering path.
private final class WindowBackgroundFillView: NSView {
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.set()
        bounds.fill()
    }
}

@MainActor
final class FindViewTests: XCTestCase {
    private let ownerClassName = "iTermDropDownFindViewController"

    // MARK: - Helpers

    private func makeBitmap(width: Int, height: Int) throws -> NSBitmapImageRep {
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,
                                                 pixelsWide: width,
                                                 pixelsHigh: height,
                                                 bitsPerSample: 8,
                                                 samplesPerPixel: 4,
                                                 hasAlpha: true,
                                                 isPlanar: false,
                                                 colorSpaceName: .calibratedRGB,
                                                 bytesPerRow: 0,
                                                 bitsPerPixel: 0))
        rep.size = NSSize(width: width, height: height)
        return rep
    }

    // Renders the view the way AppKit caches a view's display, which honors isFlipped.
    private func render(_ view: NSView) throws -> NSBitmapImageRep {
        let width = try XCTUnwrap(Int(exactly: view.bounds.width))
        let height = try XCTUnwrap(Int(exactly: view.bounds.height))
        let rep = try makeBitmap(width: width, height: height)
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }

    // The pixel in column x and row y, where row 0 is the top row of the bitmap.
    private func pixel(_ rep: NSBitmapImageRep, x: Int, y: Int) throws -> NSColor {
        let raw = try XCTUnwrap(rep.colorAt(x: x, y: y))
        return try XCTUnwrap(raw.usingColorSpace(.genericRGB))
    }

    private func assertSameColor(_ actual: NSColor,
                                 _ expected: NSColor,
                                 file: StaticString = #filePath,
                                 line: UInt = #line) {
        let tolerance: CGFloat = 0.03
        let close = abs(actual.redComponent - expected.redComponent) <= tolerance &&
            abs(actual.greenComponent - expected.greenComponent) <= tolerance &&
            abs(actual.blueComponent - expected.blueComponent) <= tolerance &&
            abs(actual.alphaComponent - expected.alphaComponent) <= tolerance
        XCTAssertTrue(close, "pixel is \(actual), expected \(expected)", file: file, line: line)
    }

    // Loads the named nib the way SessionView does: through a new iTermDropDownFindViewController
    // as its owner.
    private func loadThroughOwner(nibName: String) throws -> (NSViewController, NSView) {
        let ownerClass = try XCTUnwrap(NSClassFromString(ownerClassName) as? NSViewController.Type)
        let owner = ownerClass.init(nibName: nibName, bundle: Bundle(for: ownerClass))
        return (owner, owner.view)
    }

    private func firstVisualEffectView(_ view: NSView) throws -> NSVisualEffectView {
        return try XCTUnwrap(view.subviews.first as? NSVisualEffectView)
    }

    // A view of the given class holding a label and then a search field, as the find bars do.
    private func addLabelAndSearchField(to view: NSView) -> NSSearchField {
        let label = NSTextField(labelWithString: "Label")
        let searchField = NSSearchField(frame: NSRect(x: 10, y: 5, width: 100, height: 20))
        view.addSubview(label)
        view.addSubview(searchField)
        return searchField
    }

    private func makeAwakeMinimalFindView(frame: NSRect) -> MinimalFindView {
        let view = MinimalFindView(frame: frame)
        view.awakeFromNib()
        return view
    }

    // MARK: - FindView

    func testFindViewNibMakesAFindViewWhoseResponderIsItsSearchField() throws {
        let (owner, view) = try loadThroughOwner(nibName: "FindView")
        XCTAssertEqual(NSStringFromClass(type(of: view)), "FindView")
        XCTAssertTrue(view is FindView)
        XCTAssertTrue(view.isFlipped)
        let responder = try XCTUnwrap(view.it_focusFollowsMouseResponder as? NSSearchField)
        XCTAssertTrue(responder.superview === view)
        XCTAssertTrue(responder.isEditable)
        // The nib's actions all target the owner.
        for selectorName in ["searchNextPrev:", "closeFindView:", "changeMode:"] {
            XCTAssertTrue(owner.responds(to: NSSelectorFromString(selectorName)), selectorName)
        }
    }

    func testFindViewIsFlipped() {
        let view = FindView(frame: NSRect(x: 0, y: 0, width: 100, height: 28))
        XCTAssertTrue(view.isFlipped)
    }

    func testFindViewFocusFollowsMouseResponderIsItsFirstEditableTextField() {
        let view = FindView(frame: NSRect(x: 0, y: 0, width: 200, height: 30))
        let searchField = addLabelAndSearchField(to: view)
        XCTAssertTrue(view.it_focusFollowsMouseResponder === searchField)
    }

    func testFindViewCursorRectIsTheArrowOverItsWholeSize() {
        let view = CursorRecordingFindView(frame: NSRect(x: 30, y: 40, width: 288, height: 28))
        view.resetCursorRects()
        XCTAssertEqual(view.cursorRects.count, 1)
        XCTAssertEqual(view.cursorRects.first?.0, NSRect(x: 0, y: 0, width: 288, height: 28))
        XCTAssertTrue(view.cursorRects.first?.1 === NSCursor.arrow)
    }

    func testFindViewDescription() {
        let view = FindView(frame: NSRect(x: 1, y: 2, width: 288, height: 28))
        let address = String(format: "%p", view)
        XCTAssertEqual(view.description,
                       "<FindView: \(address) frame={{1, 2}, {288, 28}} isHidden=0 alpha=1>")
        view.isHidden = true
        view.alphaValue = 0.5
        XCTAssertEqual(view.description,
                       "<FindView: \(address) frame={{1, 2}, {288, 28}} isHidden=1 alpha=0.5>")
    }

    // Outside a window there is no PseudoTerminal to draw the shape, so the view fills it with
    // the window background color. The shape hangs from the top edge: it spans the whole width
    // at the top row and has rounded corners at the bottom.
    func testFindViewDrawsItsShapeInTheWindowBackgroundColorOutsideAWindow() throws {
        let frame = NSRect(x: 50, y: 60, width: 100, height: 28)
        let view = FindView(frame: frame)
        let rep = try render(view)
        let reference = WindowBackgroundFillView(frame: frame)
        reference.appearance = view.effectiveAppearance
        let expected = try pixel(try render(reference), x: 50, y: 14)
        XCTAssertGreaterThan(expected.alphaComponent, 0.9)

        assertSameColor(try pixel(rep, x: 50, y: 14), expected)
        assertSameColor(try pixel(rep, x: 5, y: 0), expected)
        // Left of the body, below the top row.
        XCTAssertEqual(try pixel(rep, x: 1, y: 14).alphaComponent, 0, accuracy: 0.03)
        // The rounded bottom left corner.
        XCTAssertEqual(try pixel(rep, x: 5, y: 27).alphaComponent, 0, accuracy: 0.03)
    }

    // The body's left edge lies at x = 4.5, halfway across a pixel, which is half covered only
    // when drawing is antialiased. The view turns antialiasing on even when the context had it
    // off.
    func testFindViewDrawsAntialiasedWhenTheContextIsNot() throws {
        let view = FindView(frame: NSRect(x: 0, y: 0, width: 100, height: 28))
        let rep = try makeBitmap(width: 100, height: 28)
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.shouldAntialias = false
        view.draw(view.bounds)
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()

        let alpha = try pixel(rep, x: 4, y: 14).alphaComponent
        XCTAssertGreaterThan(alpha, 0.25)
        XCTAssertLessThan(alpha, 0.75)
    }

    // Drawing leaves the context's antialiasing setting as it found it.
    func testFindViewDrawingRestoresTheGraphicsState() throws {
        let view = FindView(frame: NSRect(x: 0, y: 0, width: 100, height: 28))
        let rep = try makeBitmap(width: 100, height: 28)
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.shouldAntialias = false
        view.draw(view.bounds)
        let antialiasAfterDrawing = context.shouldAntialias
        NSGraphicsContext.restoreGraphicsState()

        XCTAssertFalse(antialiasAfterDrawing)
    }

    // MARK: - MinimalFindView

    func testMinimalFindViewNibMakesAMinimalFindViewWithItsCloseButtonAndBackground() throws {
        let (owner, view) = try loadThroughOwner(nibName: "MinimalFindView")
        XCTAssertEqual(NSStringFromClass(type(of: view)), "MinimalFindView")
        let findView = try XCTUnwrap(view as? MinimalFindView)

        // The nib's one outlet on this view.
        let closeButton = try XCTUnwrap(findView.closeButton)
        XCTAssertTrue(closeButton.superview === findView)
        XCTAssertTrue(closeButton.target === owner)
        XCTAssertEqual(closeButton.action, NSSelectorFromString("closeFindView:"))
        XCTAssertTrue(owner.responds(to: NSSelectorFromString("closeFindView:")))

        // awakeFromNib ran: the background sits behind every control, inset from the edges.
        let background = try firstVisualEffectView(findView)
        XCTAssertEqual(background.frame, NSRect(x: 9, y: 9, width: 362, height: 77))
        XCTAssertEqual(findView.subviews.filter { $0 is NSVisualEffectView }.count, 1)
        XCTAssertTrue(closeButton.image?.isTemplate ?? false)

        let responder = try XCTUnwrap(findView.it_focusFollowsMouseResponder as? NSSearchField)
        XCTAssertTrue(responder.isEditable)
    }

    func testMinimalFindViewAwakeFromNibMakesTheCloseButtonImagesTemplates() {
        let view = MinimalFindView(frame: NSRect(x: 0, y: 0, width: 380, height: 95))
        let button = NSButton(frame: NSRect(x: 343, y: 62, width: 24, height: 23))
        button.image = NSImage(size: NSSize(width: 16, height: 16))
        button.alternateImage = NSImage(size: NSSize(width: 16, height: 16))
        view.addSubview(button)
        view.closeButton = button
        XCTAssertFalse(button.image?.isTemplate ?? true)
        XCTAssertFalse(button.alternateImage?.isTemplate ?? true)

        view.awakeFromNib()

        XCTAssertTrue(button.image?.isTemplate ?? false)
        XCTAssertTrue(button.alternateImage?.isTemplate ?? false)
    }

    func testMinimalFindViewAwakeFromNibAddsARoundedBackgroundBehindItsSubviews() throws {
        let view = MinimalFindView(frame: NSRect(x: 0, y: 0, width: 380, height: 95))
        let button = NSButton(frame: NSRect(x: 343, y: 62, width: 24, height: 23))
        view.addSubview(button)

        view.awakeFromNib()

        XCTAssertEqual(view.subviews.count, 2)
        XCTAssertTrue(view.subviews.last === button)
        let background = try firstVisualEffectView(view)
        XCTAssertEqual(background.frame, NSRect(x: 9, y: 9, width: 362, height: 77))
        XCTAssertTrue(background.wantsLayer)
        XCTAssertEqual(background.blendingMode, .withinWindow)
        XCTAssertEqual(background.material, .sheet)
        XCTAssertEqual(background.state, .active)
        let layer = try XCTUnwrap(background.layer)
        XCTAssertEqual(layer.cornerRadius, 6)
        XCTAssertEqual(layer.borderWidth, 1)
        let borderColor = try XCTUnwrap(layer.borderColor)
        XCTAssertEqual(borderColor, NSColor.gray.cgColor)
    }

    // A view too small for the 9 point inset gets a background with a negative size, not the
    // null rectangle.
    func testMinimalFindViewBackgroundOfASmallViewHasANegativeSize() throws {
        let view = makeAwakeMinimalFindView(frame: NSRect(x: 0, y: 0, width: 10, height: 12))
        let background = try firstVisualEffectView(view)
        XCTAssertEqual(background.frame, NSRect(x: 9, y: 9, width: -8, height: -6))
    }

    func testMinimalFindViewResizingSubviewsInsetsTheBackgroundAndTellsTheDelegate() throws {
        let view = makeAwakeMinimalFindView(frame: NSRect(x: 0, y: 0, width: 380, height: 95))
        let delegate = CountingMinimalFindViewDelegate()
        view.delegate = delegate
        let oldSize = view.frame.size
        view.setFrameSize(NSSize(width: 400, height: 120))
        delegate.count = 0

        view.resizeSubviews(withOldSize: oldSize)

        XCTAssertEqual(delegate.count, 1)
        let background = try firstVisualEffectView(view)
        XCTAssertEqual(background.frame, NSRect(x: 9, y: 9, width: 382, height: 102))
    }

    func testMinimalFindViewResizingSubviewsShrinksTheBackgroundOfASmallView() throws {
        let view = makeAwakeMinimalFindView(frame: NSRect(x: 0, y: 0, width: 380, height: 95))
        let oldSize = view.frame.size
        view.setFrameSize(NSSize(width: 10, height: 12))

        view.resizeSubviews(withOldSize: oldSize)

        let background = try firstVisualEffectView(view)
        XCTAssertEqual(background.frame, NSRect(x: 9, y: 9, width: -8, height: -6))
    }

    func testMinimalFindViewCursorRectIsTheArrowOverItsWholeSize() {
        let view = CursorRecordingMinimalFindView(frame: NSRect(x: 30, y: 40, width: 380, height: 95))
        view.resetCursorRects()
        XCTAssertEqual(view.cursorRects.count, 1)
        XCTAssertEqual(view.cursorRects.first?.0, NSRect(x: 0, y: 0, width: 380, height: 95))
        XCTAssertTrue(view.cursorRects.first?.1 === NSCursor.arrow)
    }

    func testMinimalFindViewDescription() {
        let view = MinimalFindView(frame: NSRect(x: 3, y: 4, width: 380, height: 95))
        let address = String(format: "%p", view)
        XCTAssertEqual(view.description,
                       "<MinimalFindView: \(address) frame={{3, 4}, {380, 95}} isHidden=0 alpha=1>")
        view.isHidden = true
        view.alphaValue = 0.25
        XCTAssertEqual(view.description,
                       "<MinimalFindView: \(address) frame={{3, 4}, {380, 95}} isHidden=1 alpha=0.25>")
    }

    func testMinimalFindViewDrawsNothing() throws {
        let view = MinimalFindView(frame: NSRect(x: 0, y: 0, width: 40, height: 20))
        let rep = try render(view)
        XCTAssertEqual(try pixel(rep, x: 20, y: 10).alphaComponent, 0, accuracy: 0.03)
    }

    func testMinimalFindViewFocusFollowsMouseResponderIsItsFirstEditableTextField() {
        let view = MinimalFindView(frame: NSRect(x: 0, y: 0, width: 200, height: 30))
        let searchField = addLabelAndSearchField(to: view)
        XCTAssertTrue(view.it_focusFollowsMouseResponder === searchField)
    }
}
