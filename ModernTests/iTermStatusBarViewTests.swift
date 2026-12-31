//
//  iTermStatusBarViewTests.swift
//  iTerm2 ModernTests
//
//  The status bar's background view: what it draws (a background color, colored
//  ranges, separators between components) and the 1pt edge separator it can place
//  along the edge that abuts the terminal, which follows the status bar position
//  setting. Drawing is checked by rendering the view into a bitmap at one pixel per
//  point and reading pixels away from every edge, so no antialiasing is involved.
//

import XCTest
@testable import iTerm2SharedARC

@MainActor
final class iTermStatusBarViewTests: XCTestCase {
    // The view's size in points, and the bitmap's in pixels at one pixel per point.
    private let width: CGFloat = 200
    private let height: CGFloat = 20
    private let pixelsWide = 200
    private let pixelsHigh = 20
    private var savedPosition: Any?

    override func setUp() {
        super.setUp()
        // The raw stored value, nil when the setting is unset, so that tearDown removes the
        // key rather than writing the default into the defaults domain.
        savedPosition = iTermUserDefaults.userDefaults().object(forKey: kPreferenceKeyStatusBarPosition)
    }

    override func tearDown() {
        iTermPreferences.setObject(savedPosition, forKey: kPreferenceKeyStatusBarPosition)
        super.tearDown()
    }

    // MARK: - Helpers

    private func makeView() -> iTermStatusBarView {
        return iTermStatusBarView(frame: NSRect(x: 0, y: 0, width: width, height: height))
    }

    private func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
        return NSColor(calibratedRed: r, green: g, blue: b, alpha: a)
    }

    private func makeBitmap() throws -> NSBitmapImageRep {
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,
                                                 pixelsWide: pixelsWide,
                                                 pixelsHigh: pixelsHigh,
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

    // Renders the whole view the way AppKit caches a view's display.
    private func render(_ view: NSView) throws -> NSBitmapImageRep {
        let rep = try makeBitmap()
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }

    // Calls -drawRect: directly with the given dirty rectangle, drawing into a bitmap the
    // size of the view.
    private func draw(_ view: NSView, dirtyRect: NSRect) throws -> NSBitmapImageRep {
        let rep = try makeBitmap()
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        view.draw(dirtyRect)
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    // The pixel whose square covers the point (x, y) of the view, which is not flipped,
    // so y counts up from the bottom while bitmap rows count down from the top.
    private func pixel(_ rep: NSBitmapImageRep, x: Int, y: Int) throws -> NSColor {
        let raw = try XCTUnwrap(rep.colorAt(x: x, y: pixelsHigh - 1 - y))
        return try XCTUnwrap(raw.usingColorSpace(.genericRGB))
    }

    private func assertPixel(_ rep: NSBitmapImageRep,
                             x: Int,
                             y: Int,
                             is expected: NSColor,
                             file: StaticString = #filePath,
                             line: UInt = #line) throws {
        let actual = try pixel(rep, x: x, y: y)
        let want = try XCTUnwrap(expected.usingColorSpace(.genericRGB))
        let tolerance: CGFloat = 0.03
        let close = abs(actual.redComponent - want.redComponent) <= tolerance &&
            abs(actual.greenComponent - want.greenComponent) <= tolerance &&
            abs(actual.blueComponent - want.blueComponent) <= tolerance &&
            abs(actual.alphaComponent - want.alphaComponent) <= tolerance
        XCTAssertTrue(close, "pixel (\(x), \(y)) is \(actual), expected \(want)", file: file, line: line)
    }

    private func assertClear(_ rep: NSBitmapImageRep,
                             x: Int,
                             y: Int,
                             file: StaticString = #filePath,
                             line: UInt = #line) throws {
        let actual = try pixel(rep, x: x, y: y)
        XCTAssertEqual(actual.alphaComponent, 0, accuracy: 0.03,
                       "pixel (\(x), \(y)) is \(actual), expected transparent", file: file, line: line)
    }

    private func edgeSeparator(_ view: NSView) throws -> NSBox {
        let boxes = view.subviews.compactMap { $0 as? NSBox }
        XCTAssertEqual(boxes.count, 1)
        return try XCTUnwrap(boxes.first)
    }

    private func setPosition(_ position: iTermStatusBarPosition) {
        iTermPreferences.setUnsignedInteger(position.rawValue, forKey: kPreferenceKeyStatusBarPosition)
    }

    private func tuple(_ color: NSColor?, _ offset: Double) -> iTermTuple<NSColor, NSNumber> {
        return iTermTuple<NSColor, NSNumber>(object: color, andObject: NSNumber(value: offset))
    }

    private var red: NSColor { color(1, 0, 0) }
    private var green: NSColor { color(0, 1, 0) }
    private var blue: NSColor { color(0, 0, 1) }
    private var white: NSColor { color(1, 1, 1) }
    private var black: NSColor { color(0, 0, 0) }

    // MARK: - Initial state and properties

    func testInitKeepsFrameAndStartsEmpty() {
        let view = makeView()
        XCTAssertEqual(view.frame, NSRect(x: 0, y: 0, width: width, height: height))
        XCTAssertNil(view.separatorOffsets)
        XCTAssertNil(view.backgroundColors)
        XCTAssertNil(view.separatorColor)
        XCTAssertNil(view.backgroundColor)
        XCTAssertEqual(view.verticalOffset, 0)
        XCTAssertFalse(view.drawsSeparatorBetweenStatusBarAndTerminal)
        XCTAssertNil(view.edgeSeparatorColor)
        XCTAssertTrue(view.subviews.isEmpty)
    }

    func testPropertiesKeepWhatWasSet() throws {
        let view = makeView()
        let entry = tuple(red, 5)
        view.separatorOffsets = [3, 4]
        view.backgroundColors = [entry]
        view.separatorColor = green
        view.backgroundColor = blue
        view.verticalOffset = 2.5
        view.edgeSeparatorColor = white
        view.drawsSeparatorBetweenStatusBarAndTerminal = true

        XCTAssertEqual(try XCTUnwrap(view.separatorOffsets), [3, 4])
        let colors = try XCTUnwrap(view.backgroundColors)
        XCTAssertEqual(colors.count, 1)
        XCTAssertTrue(colors.first === entry)
        XCTAssertEqual(view.separatorColor, green)
        XCTAssertEqual(view.backgroundColor, blue)
        XCTAssertEqual(view.verticalOffset, 2.5)
        XCTAssertEqual(view.edgeSeparatorColor, white)
        XCTAssertTrue(view.drawsSeparatorBetweenStatusBarAndTerminal)

        view.edgeSeparatorColor = nil
        XCTAssertNil(view.edgeSeparatorColor)
    }

    // The array properties copy what they are given, so a mutable array changed after
    // it was set does not change the view. Key-value coding passes the mutable array to
    // the setter unbridged.
    func testArrayPropertiesCopyTheirValue() throws {
        let view = makeView()
        let offsets = NSMutableArray(array: [NSNumber(value: 10)])
        view.setValue(offsets, forKey: "separatorOffsets")
        offsets.add(NSNumber(value: 20))
        XCTAssertEqual(try XCTUnwrap(view.separatorOffsets).count, 1)

        let colors = NSMutableArray(array: [tuple(red, 5)])
        view.setValue(colors, forKey: "backgroundColors")
        colors.add(tuple(blue, 6))
        XCTAssertEqual(try XCTUnwrap(view.backgroundColors).count, 1)
    }

    // MARK: - Drawing the background

    func testNothingIsDrawnWithoutColors() throws {
        let view = makeView()
        view.separatorOffsets = [40]
        let rep = try render(view)
        try assertClear(rep, x: 100, y: 10)
        try assertClear(rep, x: 40, y: 10)
    }

    func testBackgroundColorFillsTheView() throws {
        let view = makeView()
        view.backgroundColor = red
        let rep = try render(view)
        try assertPixel(rep, x: 0, y: 0, is: red)
        try assertPixel(rep, x: 100, y: 10, is: red)
        try assertPixel(rep, x: 199, y: 19, is: red)
    }

    // Each color covers the range from the previous entry's offset to its own; the last
    // one reaches the right edge whatever its own offset says.
    func testBackgroundColorsFillTheirRanges() throws {
        let view = makeView()
        view.backgroundColor = red
        view.backgroundColors = [tuple(green, 50),
                                 tuple(blue, 120),
                                 tuple(white, 130)]
        let rep = try render(view)
        try assertPixel(rep, x: 25, y: 10, is: green)
        try assertPixel(rep, x: 49, y: 10, is: green)
        try assertPixel(rep, x: 50, y: 10, is: blue)
        try assertPixel(rep, x: 119, y: 10, is: blue)
        try assertPixel(rep, x: 120, y: 10, is: white)
        try assertPixel(rep, x: 180, y: 10, is: white)
        try assertPixel(rep, x: 199, y: 10, is: white)
    }

    // An entry with no color paints nothing, but the next range still starts at its offset.
    func testBackgroundColorEntryWithoutAColorLeavesItsRangeUnpainted() throws {
        let view = makeView()
        view.backgroundColor = red
        view.backgroundColors = [tuple(nil, 50),
                                 tuple(blue, 200)]
        let rep = try render(view)
        try assertPixel(rep, x: 25, y: 10, is: red)
        try assertPixel(rep, x: 49, y: 10, is: red)
        try assertPixel(rep, x: 50, y: 10, is: blue)
    }

    // The colored ranges start at the vertical offset and reach the top of the view; the
    // plain background color still fills below the offset.
    func testBackgroundColorsStartAtTheVerticalOffset() throws {
        let view = makeView()
        view.backgroundColor = red
        view.verticalOffset = 5
        view.backgroundColors = [tuple(blue, 200)]
        let rep = try render(view)
        try assertPixel(rep, x: 100, y: 2, is: red)
        try assertPixel(rep, x: 100, y: 4, is: red)
        try assertPixel(rep, x: 100, y: 5, is: blue)
        try assertPixel(rep, x: 100, y: 19, is: blue)
    }

    // The colored ranges replace the pixels under them rather than blending, so a
    // translucent range leaves a translucent pixel over an opaque background.
    func testBackgroundColorsReplaceThePixelsUnderThem() throws {
        let view = makeView()
        view.backgroundColor = red
        view.backgroundColors = [tuple(color(0, 0, 1, 0.5), 200)]
        let rep = try render(view)
        let actual = try pixel(rep, x: 100, y: 10)
        XCTAssertEqual(actual.alphaComponent, 0.5, accuracy: 0.03)
    }

    // The background color also replaces pixels: a clear background erases what the
    // bitmap held before the view drew.
    func testBackgroundColorReplacesThePixelsUnderIt() throws {
        let view = makeView()
        view.backgroundColor = color(0, 0, 0, 0)
        let rep = try makeBitmap()
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        red.set()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        view.draw(view.bounds)
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        try assertClear(rep, x: 100, y: 10)
    }

    // MARK: - Drawing the separators

    // Each separator is one point wide at its offset and inset three points from the top
    // and the bottom.
    func testSeparatorsAreDrawnAtEachOffsetInsetFromTheEdges() throws {
        let view = makeView()
        view.backgroundColor = white
        view.separatorColor = black
        view.separatorOffsets = [40, 100]
        let rep = try render(view)
        try assertPixel(rep, x: 40, y: 10, is: black)
        try assertPixel(rep, x: 100, y: 10, is: black)
        try assertPixel(rep, x: 39, y: 10, is: white)
        try assertPixel(rep, x: 41, y: 10, is: white)
        try assertPixel(rep, x: 70, y: 10, is: white)
        try assertPixel(rep, x: 40, y: 3, is: black)
        try assertPixel(rep, x: 40, y: 16, is: black)
        try assertPixel(rep, x: 40, y: 2, is: white)
        try assertPixel(rep, x: 40, y: 17, is: white)
    }

    func testSeparatorsAreNotDrawnWithoutASeparatorColor() throws {
        let view = makeView()
        view.backgroundColor = white
        view.separatorOffsets = [40]
        let rep = try render(view)
        try assertPixel(rep, x: 40, y: 10, is: white)
    }

    // Separators blend over what is under them.
    func testSeparatorsBlendOverTheBackground() throws {
        let view = makeView()
        view.backgroundColor = white
        view.separatorColor = color(0, 0, 0, 0.5)
        view.separatorOffsets = [40]
        let rep = try render(view)
        let actual = try pixel(rep, x: 40, y: 10)
        XCTAssertEqual(actual.alphaComponent, 1, accuracy: 0.03)
        XCTAssertEqual(actual.redComponent, 0.5, accuracy: 0.1)
    }

    // The background color goes first, then the colored ranges, then the separators.
    func testSeparatorsAreDrawnOverTheColoredRanges() throws {
        let view = makeView()
        view.backgroundColor = red
        view.backgroundColors = [tuple(green, 200)]
        view.separatorColor = black
        view.separatorOffsets = [40]
        let rep = try render(view)
        try assertPixel(rep, x: 40, y: 10, is: black)
        try assertPixel(rep, x: 100, y: 10, is: green)
    }

    // The separators' height comes from the dirty rectangle, after it is clipped to the
    // bounds. A dirty rectangle taller than the view must not make them reach the top.
    func testDirtyRectIsClippedToTheBounds() throws {
        let view = makeView()
        view.separatorColor = black
        view.separatorOffsets = [40]
        let rep = try draw(view, dirtyRect: NSRect(x: 0, y: 0, width: width, height: 2 * height))
        try assertPixel(rep, x: 40, y: 16, is: black)
        try assertClear(rep, x: 40, y: 18)
    }

    // A dirty rectangle shorter than the view gives shorter separators and fills only
    // the dirty part with the background color.
    func testDrawingCoversOnlyTheDirtyRect() throws {
        let view = makeView()
        view.backgroundColor = white
        view.separatorColor = black
        view.separatorOffsets = [40]
        let rep = try draw(view, dirtyRect: NSRect(x: 0, y: 0, width: width, height: 10))
        try assertPixel(rep, x: 40, y: 5, is: black)
        try assertPixel(rep, x: 40, y: 8, is: white)
        try assertClear(rep, x: 100, y: 15)
    }

    // MARK: - The edge separator

    func testEdgeSeparatorIsCreatedWhenEnabled() throws {
        let view = makeView()
        view.layout()
        XCTAssertTrue(view.subviews.isEmpty)
        view.drawsSeparatorBetweenStatusBarAndTerminal = true
        let box = try edgeSeparator(view)
        XCTAssertFalse(box.isHidden)
        XCTAssertEqual(box.boxType, .separator)
    }

    func testDisablingHidesTheEdgeSeparatorAndEnablingReusesIt() throws {
        let view = makeView()
        view.drawsSeparatorBetweenStatusBarAndTerminal = true
        let box = try edgeSeparator(view)
        view.drawsSeparatorBetweenStatusBarAndTerminal = false
        XCTAssertFalse(view.drawsSeparatorBetweenStatusBarAndTerminal)
        XCTAssertTrue(box.isHidden)
        XCTAssertTrue(try edgeSeparator(view) === box)
        view.drawsSeparatorBetweenStatusBarAndTerminal = true
        XCTAssertFalse(box.isHidden)
        XCTAssertTrue(try edgeSeparator(view) === box)
    }

    func testDisablingBeforeEnablingCreatesNoEdgeSeparator() {
        let view = makeView()
        view.drawsSeparatorBetweenStatusBarAndTerminal = false
        XCTAssertTrue(view.subviews.isEmpty)
    }

    // Setting the value again changes no subview, so the only request for layout is the
    // setter's own.
    func testChangingTheEdgeSeparatorSettingRequestsLayout() {
        let view = LayoutCountingStatusBarView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        view.drawsSeparatorBetweenStatusBarAndTerminal = true
        var before = view.layoutRequests
        view.drawsSeparatorBetweenStatusBarAndTerminal = true
        XCTAssertGreaterThan(view.layoutRequests, before)

        view.drawsSeparatorBetweenStatusBarAndTerminal = false
        before = view.layoutRequests
        view.drawsSeparatorBetweenStatusBarAndTerminal = false
        XCTAssertGreaterThan(view.layoutRequests, before)
    }

    // A color set before the separator exists is applied when it is created.
    func testEdgeSeparatorColorSetBeforeEnablingMakesACustomBox() throws {
        let view = makeView()
        view.edgeSeparatorColor = red
        view.drawsSeparatorBetweenStatusBarAndTerminal = true
        let box = try edgeSeparator(view)
        XCTAssertEqual(box.boxType, .custom)
        XCTAssertEqual(box.titlePosition, .noTitle)
        XCTAssertEqual(box.borderWidth, 0)
        XCTAssertEqual(box.borderColor, NSColor.clear)
        XCTAssertEqual(box.fillColor, red)
    }

    // A color set after the separator exists is applied at once, and removing it goes
    // back to the system separator.
    func testEdgeSeparatorColorChangesUpdateTheBox() throws {
        let view = makeView()
        view.drawsSeparatorBetweenStatusBarAndTerminal = true
        let box = try edgeSeparator(view)
        XCTAssertEqual(box.boxType, .separator)
        view.edgeSeparatorColor = blue
        XCTAssertEqual(box.boxType, .custom)
        XCTAssertEqual(box.titlePosition, .noTitle)
        XCTAssertEqual(box.borderWidth, 0)
        XCTAssertEqual(box.borderColor, NSColor.clear)
        XCTAssertEqual(box.fillColor, blue)
        view.edgeSeparatorColor = nil
        XCTAssertEqual(box.boxType, .separator)
    }

    // With the status bar at the top, the terminal is below it, so the separator is
    // centered on the bottom edge.
    func testEdgeSeparatorHugsTheBottomEdgeWhenTheStatusBarIsOnTop() throws {
        setPosition(.top)
        let view = makeView()
        view.drawsSeparatorBetweenStatusBarAndTerminal = true
        view.layout()
        let box = try edgeSeparator(view)
        XCTAssertEqual(box.frame, NSRect(x: 0, y: -0.5, width: width, height: 1))
    }

    // With the status bar at the bottom, the terminal is above it, so the separator is
    // centered on the top edge.
    func testEdgeSeparatorHugsTheTopEdgeWhenTheStatusBarIsOnTheBottom() throws {
        setPosition(.bottom)
        let view = makeView()
        view.drawsSeparatorBetweenStatusBarAndTerminal = true
        view.layout()
        let box = try edgeSeparator(view)
        XCTAssertEqual(box.frame, NSRect(x: 0, y: height - 0.5, width: width, height: 1))
    }

    // Changing the status bar position moves the separator without a layout pass.
    func testChangingThePositionSettingMovesTheEdgeSeparator() throws {
        setPosition(.top)
        let view = makeView()
        view.drawsSeparatorBetweenStatusBarAndTerminal = true
        view.layout()
        let box = try edgeSeparator(view)
        XCTAssertEqual(box.frame.origin.y, -0.5)
        setPosition(.bottom)
        XCTAssertEqual(box.frame, NSRect(x: 0, y: height - 0.5, width: width, height: 1))
        setPosition(.top)
        XCTAssertEqual(box.frame, NSRect(x: 0, y: -0.5, width: width, height: 1))
    }

    // A change to another setting leaves the separator where it is.
    func testChangingAnotherSettingDoesNotMoveTheEdgeSeparator() throws {
        setPosition(.top)
        let view = makeView()
        view.drawsSeparatorBetweenStatusBarAndTerminal = true
        view.layout()
        let box = try edgeSeparator(view)
        let elsewhere = NSRect(x: 7, y: 8, width: 9, height: 10)
        box.frame = elsewhere
        iTermPreferenceDidChangeNotification.notification(key: "iTermStatusBarViewTestsOtherKey",
                                                          value: nil).post()
        XCTAssertEqual(box.frame, elsewhere)
        iTermPreferenceDidChangeNotification.notification(key: kPreferenceKeyStatusBarPosition,
                                                          value: nil).post()
        XCTAssertEqual(box.frame, NSRect(x: 0, y: -0.5, width: width, height: 1))
    }

    // A hidden separator is left alone by layout.
    func testHiddenEdgeSeparatorIsNotRepositioned() throws {
        setPosition(.top)
        let view = makeView()
        view.drawsSeparatorBetweenStatusBarAndTerminal = true
        view.layout()
        let box = try edgeSeparator(view)
        view.drawsSeparatorBetweenStatusBarAndTerminal = false
        setPosition(.bottom)
        view.layout()
        XCTAssertEqual(box.frame, NSRect(x: 0, y: -0.5, width: width, height: 1))
    }

    // Layout keeps the separator in front of subviews added after it.
    func testLayoutBringsTheEdgeSeparatorToTheFront() throws {
        let view = makeView()
        view.drawsSeparatorBetweenStatusBarAndTerminal = true
        let box = try edgeSeparator(view)
        let other = NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        view.addSubview(other)
        XCTAssertTrue(view.subviews.last === other)
        view.layout()
        XCTAssertTrue(view.subviews.last === box)
        XCTAssertEqual(view.subviews.count, 2)
    }

    // Moving to another superview asks for layout so the separator can move to the
    // edge that now abuts the terminal.
    func testMovingToASuperviewRequestsLayout() {
        let view = LayoutCountingStatusBarView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        let before = view.layoutRequests
        view.viewDidMoveToSuperview()
        XCTAssertGreaterThan(view.layoutRequests, before)
    }
}

// Counts every request to lay the view out, so a test can see a request even when AppKit
// already considers the view in need of layout.
private final class LayoutCountingStatusBarView: iTermStatusBarView {
    var layoutRequests = 0

    override var needsLayout: Bool {
        get {
            return super.needsLayout
        }
        set {
            if newValue {
                layoutRequests += 1
            }
            super.needsLayout = newValue
        }
    }
}
