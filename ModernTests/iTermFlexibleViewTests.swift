//
//  iTermFlexibleViewTests.swift
//  ModernTests
//
//  Characterization tests for iTermFlexibleView, the view that holds a tab's
//  root split view and its floating panes. In a tmux tab the root can be
//  smaller than the container, and the container fills the space around the
//  root with its color, replacing whatever pixels were there, while the
//  root's own frame is made transparent. With no color it draws nothing.
//  When asked to, it keeps the root's frame equal to its bounds, and it
//  reports a change of its size to a block. Nothing is put on screen: the
//  views are never added to a window, and drawing goes into a bitmap.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermFlexibleViewTests: XCTestCase {
    // MARK: - Helpers

    // The bitmap that drawing tests draw into is this many pixels on a side,
    // one pixel per point, with its origin at the bottom left.
    private let canvasSize = 20

    // An opaque color that every drawing test paints the bitmap with first,
    // so that a pixel the view left alone can be told from one it painted.
    // The colors are in the bitmap's own color space, so that the pixels
    // read back hold the same components.
    private let background = NSColor(calibratedRed: 0, green: 0, blue: 1, alpha: 1)

    // Makes a bitmap filled with the background color, sets it as the current
    // graphics context, runs `body`, and returns the bitmap.
    private func drawIntoCanvas(_ body: () -> Void) throws -> NSBitmapImageRep {
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,
                                   pixelsWide: canvasSize,
                                   pixelsHigh: canvasSize,
                                   bitsPerSample: 8,
                                   samplesPerPixel: 4,
                                   hasAlpha: true,
                                   isPlanar: false,
                                   colorSpaceName: .calibratedRGB,
                                   bytesPerRow: 0,
                                   bitsPerPixel: 0))
        rep.size = NSSize(width: canvasSize, height: canvasSize)
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        background.setFill()
        NSRect(x: 0, y: 0, width: canvasSize, height: canvasSize).fill(using: .copy)
        body()
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    // The color of the pixel whose bottom left corner is at (x, y) in the
    // drawing's coordinates, where y grows upward. NSBitmapImageRep counts
    // rows from the top.
    private func pixel(_ rep: NSBitmapImageRep, x: Int, y: Int) throws -> NSColor {
        return try XCTUnwrap(rep.colorAt(x: x, y: canvasSize - 1 - y))
    }

    private func assertIsBackground(_ color: NSColor,
                                    file: StaticString = #filePath,
                                    line: UInt = #line) {
        XCTAssertEqual(color.redComponent, 0, accuracy: 0.02, file: file, line: line)
        XCTAssertEqual(color.greenComponent, 0, accuracy: 0.02, file: file, line: line)
        XCTAssertEqual(color.blueComponent, 1, accuracy: 0.02, file: file, line: line)
        XCTAssertEqual(color.alphaComponent, 1, accuracy: 0.02, file: file, line: line)
    }

    // Half-transparent red. Copied into the bitmap it leaves alpha at one
    // half; blended over the opaque background it would leave alpha at one.
    private let translucentRed = NSColor(calibratedRed: 1, green: 0, blue: 0, alpha: 0.5)

    private func assertIsTranslucentRed(_ color: NSColor,
                                        file: StaticString = #filePath,
                                        line: UInt = #line) {
        XCTAssertEqual(color.alphaComponent, 0.5, accuracy: 0.02, file: file, line: line)
        XCTAssertEqual(color.redComponent, 1, accuracy: 0.05, file: file, line: line)
        XCTAssertEqual(color.blueComponent, 0, accuracy: 0.05, file: file, line: line)
    }

    // Records each value the view's own code gives to needsDisplay. A view
    // outside a window does not keep a request to redraw, so the property
    // cannot be read back.
    private final class RedrawRecordingView: iTermFlexibleView {
        var needsDisplayValues: [Bool] = []

        override var needsDisplay: Bool {
            get {
                return super.needsDisplay
            }
            set {
                needsDisplayValues.append(newValue)
                super.needsDisplay = newValue
            }
        }
    }

    // MARK: - Initializers

    func testInitWithFrameAndColorKeepsBoth() {
        let color = NSColor(srgbRed: 0.25, green: 0.5, blue: 0.75, alpha: 1)
        let view = iTermFlexibleView(frame: NSRect(x: 1, y: 2, width: 30, height: 40), color: color)

        XCTAssertEqual(view.frame, NSRect(x: 1, y: 2, width: 30, height: 40))
        XCTAssertTrue(view.color === color)
        XCTAssertFalse(view.rootFillsBounds)
        XCTAssertNil(view.rootView)
        XCTAssertNil(view.sizeDidChange)
    }

    func testInitWithFrameAndNilColorHasNoColor() {
        let view = iTermFlexibleView(frame: NSRect(x: 0, y: 0, width: 10, height: 10), color: nil)
        XCTAssertNil(view.color)
    }

    // NSView's own initializer still makes a working view, with no color.
    func testInitWithFrameAloneHasNoColor() {
        let view = iTermFlexibleView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        XCTAssertEqual(view.frame, NSRect(x: 0, y: 0, width: 10, height: 10))
        XCTAssertNil(view.color)
        XCTAssertFalse(view.isFlipped)
    }

    // MARK: - description

    func testDescriptionNamesClassAddressFrameHiddenAndAlpha() {
        let view = iTermFlexibleView(frame: NSRect(x: 1, y: 2, width: 3, height: 4), color: nil)
        let expected = String(format: "<iTermFlexibleView: %p frame={{1, 2}, {3, 4}} isHidden=0 alphaValue=1>", view)
        XCTAssertEqual(view.description, expected)

        view.isHidden = true
        view.alphaValue = 0.5
        let hidden = String(format: "<iTermFlexibleView: %p frame={{1, 2}, {3, 4}} isHidden=1 alphaValue=0.5>", view)
        XCTAssertEqual(view.description, hidden)
    }

    // MARK: - color

    func testSetColorStoresTheColorAndAsksForRedraw() {
        let view = RedrawRecordingView(frame: NSRect(x: 0, y: 0, width: 10, height: 10), color: nil)
        XCTAssertEqual(view.needsDisplayValues, [])

        let color = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        view.color = color

        XCTAssertTrue(view.color === color)
        XCTAssertEqual(view.needsDisplayValues, [true])
    }

    func testSetColorToNilAsksForRedraw() {
        let view = RedrawRecordingView(frame: NSRect(x: 0, y: 0, width: 10, height: 10),
                                       color: NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        XCTAssertEqual(view.needsDisplayValues, [])

        view.color = nil

        XCTAssertNil(view.color)
        XCTAssertEqual(view.needsDisplayValues, [true])
    }

    // MARK: - isFlipped and setFlipped:

    func testNotFlippedUntilSetFlipped() {
        let view = iTermFlexibleView(frame: NSRect(x: 0, y: 0, width: 10, height: 10), color: nil)
        XCTAssertFalse(view.isFlipped)

        view.setFlipped(true)
        XCTAssertTrue(view.isFlipped)

        view.setFlipped(false)
        XCTAssertFalse(view.isFlipped)
    }

    // MARK: - drawRect:

    func testDrawWithoutColorLeavesEveryPixelAlone() throws {
        let view = iTermFlexibleView(frame: NSRect(x: 0, y: 0, width: 10, height: 10), color: nil)
        let rep = try drawIntoCanvas {
            view.draw(NSRect(x: 0, y: 0, width: canvasSize, height: canvasSize))
        }
        for (x, y) in [(0, 0), (5, 5), (9, 9), (15, 15)] {
            assertIsBackground(try pixel(rep, x: x, y: y))
        }
    }

    // The fill replaces the pixels with the color, alpha included, rather than
    // blending the color over them, and stops at the bounds even when the
    // dirty rectangle is larger.
    func testDrawReplacesPixelsInsideTheBoundsOnly() throws {
        let view = iTermFlexibleView(frame: NSRect(x: 0, y: 0, width: 10, height: 10), color: translucentRed)
        let rep = try drawIntoCanvas {
            view.draw(NSRect(x: 0, y: 0, width: canvasSize, height: canvasSize))
        }
        for (x, y) in [(0, 0), (5, 5), (9, 9)] {
            assertIsTranslucentRed(try pixel(rep, x: x, y: y))
        }
        for (x, y) in [(10, 0), (0, 10), (15, 15), (19, 19)] {
            assertIsBackground(try pixel(rep, x: x, y: y))
        }
    }

    func testDrawFillsOnlyTheDirtyRect() throws {
        let view = iTermFlexibleView(frame: NSRect(x: 0, y: 0, width: 10, height: 10), color: translucentRed)
        let rep = try drawIntoCanvas {
            view.draw(NSRect(x: 0, y: 0, width: 5, height: 5))
        }
        assertIsTranslucentRed(try pixel(rep, x: 2, y: 2))
        assertIsBackground(try pixel(rep, x: 7, y: 7))
    }

    // The root's frame is made fully transparent, so that the root, which is
    // a subview, is not drawn over the container's color.
    func testDrawClearsTheRootsFrameWhenTheRootIsASubview() throws {
        let view = iTermFlexibleView(frame: NSRect(x: 0, y: 0, width: 10, height: 10), color: translucentRed)
        let root = NSView(frame: NSRect(x: 2, y: 2, width: 4, height: 4))
        view.addSubview(root)
        view.rootView = root

        let rep = try drawIntoCanvas {
            view.draw(NSRect(x: 0, y: 0, width: canvasSize, height: canvasSize))
        }

        for (x, y) in [(2, 2), (4, 4), (5, 5)] {
            XCTAssertEqual(try pixel(rep, x: x, y: y).alphaComponent, 0, accuracy: 0.01)
        }
        for (x, y) in [(1, 1), (6, 6), (9, 2)] {
            assertIsTranslucentRed(try pixel(rep, x: x, y: y))
        }
    }

    func testDrawFillsOverTheRootWhenTheRootIsNotASubview() throws {
        let view = iTermFlexibleView(frame: NSRect(x: 0, y: 0, width: 10, height: 10), color: translucentRed)
        let root = NSView(frame: NSRect(x: 2, y: 2, width: 4, height: 4))
        view.rootView = root

        let rep = try drawIntoCanvas {
            view.draw(NSRect(x: 0, y: 0, width: canvasSize, height: canvasSize))
        }

        assertIsTranslucentRed(try pixel(rep, x: 4, y: 4))
        withExtendedLifetime(root) {}
    }

    // MARK: - layoutRootIfNeeded

    private func makeViewWithRoot(fillsBounds: Bool, addRoot: Bool) -> (iTermFlexibleView, NSView) {
        let view = iTermFlexibleView(frame: NSRect(x: 0, y: 0, width: 100, height: 50), color: nil)
        view.autoresizesSubviews = false
        let root = NSView(frame: NSRect(x: 1, y: 2, width: 3, height: 4))
        if addRoot {
            view.addSubview(root)
        }
        view.rootView = root
        view.rootFillsBounds = fillsBounds
        return (view, root)
    }

    func testLayoutRootIfNeededMakesTheRootFillTheBounds() {
        let (view, root) = makeViewWithRoot(fillsBounds: true, addRoot: true)
        view.layoutRootIfNeeded()
        XCTAssertEqual(root.frame, NSRect(x: 0, y: 0, width: 100, height: 50))
    }

    func testLayoutRootIfNeededDoesNothingWhenRootNeedNotFillTheBounds() {
        let (view, root) = makeViewWithRoot(fillsBounds: false, addRoot: true)
        view.layoutRootIfNeeded()
        XCTAssertEqual(root.frame, NSRect(x: 1, y: 2, width: 3, height: 4))
    }

    func testLayoutRootIfNeededDoesNothingWhenTheRootIsNotASubview() {
        let (view, root) = makeViewWithRoot(fillsBounds: true, addRoot: false)
        view.layoutRootIfNeeded()
        XCTAssertEqual(root.frame, NSRect(x: 1, y: 2, width: 3, height: 4))
    }

    func testLayoutRootIfNeededWithoutARootDoesNothing() {
        let view = iTermFlexibleView(frame: NSRect(x: 0, y: 0, width: 100, height: 50), color: nil)
        view.rootFillsBounds = true
        view.layoutRootIfNeeded()
        XCTAssertNil(view.rootView)
    }

    // MARK: - resizeSubviewsWithOldSize:

    func testResizeSubviewsReportsTheOldSizeWhenTheSizeChanged() {
        let view = iTermFlexibleView(frame: NSRect(x: 0, y: 0, width: 100, height: 50), color: nil)
        var reported: [NSSize] = []
        view.sizeDidChange = { reported.append($0) }

        view.resizeSubviews(withOldSize: NSSize(width: 80, height: 40))

        XCTAssertEqual(reported, [NSSize(width: 80, height: 40)])
    }

    func testResizeSubviewsDoesNotReportAnUnchangedSize() {
        let view = iTermFlexibleView(frame: NSRect(x: 0, y: 0, width: 100, height: 50), color: nil)
        var reported: [NSSize] = []
        view.sizeDidChange = { reported.append($0) }

        view.resizeSubviews(withOldSize: NSSize(width: 100, height: 50))

        XCTAssertEqual(reported, [])
    }

    func testResizeSubviewsWithoutABlockDoesNothingMore() {
        let view = iTermFlexibleView(frame: NSRect(x: 0, y: 0, width: 100, height: 50), color: nil)
        view.resizeSubviews(withOldSize: NSSize(width: 80, height: 40))
        XCTAssertNil(view.sizeDidChange)
    }

    func testResizeSubviewsLaysOutTheRoot() {
        let (view, root) = makeViewWithRoot(fillsBounds: true, addRoot: true)
        view.resizeSubviews(withOldSize: NSSize(width: 80, height: 40))
        XCTAssertEqual(root.frame, NSRect(x: 0, y: 0, width: 100, height: 50))
    }

    // A resize through NSView's own path: the block sees the size before the
    // change, after the root has been laid out.
    func testSetFrameSizeLaysOutTheRootThenReportsTheOldSize() {
        let view = iTermFlexibleView(frame: NSRect(x: 0, y: 0, width: 100, height: 50), color: nil)
        view.autoresizesSubviews = true
        let root = NSView(frame: NSRect(x: 1, y: 2, width: 3, height: 4))
        view.addSubview(root)
        view.rootView = root
        view.rootFillsBounds = true
        var reported: [(old: NSSize, rootFrame: NSRect)] = []
        view.sizeDidChange = { reported.append(($0, root.frame)) }

        view.setFrameSize(NSSize(width: 120, height: 60))

        XCTAssertEqual(reported.map(\.old), [NSSize(width: 100, height: 50)])
        XCTAssertEqual(reported.map(\.rootFrame), [NSRect(x: 0, y: 0, width: 120, height: 60)])
    }

    // MARK: - resizeWithOldSuperviewSize:

    func testResizeWithOldSuperviewSizeFollowsTheAutoresizingMask() {
        let parent = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        parent.autoresizesSubviews = false
        let view = iTermFlexibleView(frame: NSRect(x: 0, y: 0, width: 100, height: 100), color: nil)
        view.autoresizingMask = [.width, .height]
        parent.addSubview(view)
        parent.setFrameSize(NSSize(width: 200, height: 150))
        XCTAssertEqual(view.frame.size, NSSize(width: 100, height: 100))

        view.resize(withOldSuperviewSize: NSSize(width: 100, height: 100))

        XCTAssertEqual(view.frame, NSRect(x: 0, y: 0, width: 200, height: 150))
    }
}
