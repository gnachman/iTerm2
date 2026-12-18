//
//  iTermProgressIndicatorTests.swift
//  ModernTests
//
//  Tests for iTermProgressIndicator, the small rounded progress bar that a
//  file transfer's menu item shows. It fills a gray rounded track, paints the
//  part given by its fraction in blue, and in the light appearance outlines
//  the track. Its colors depend on whether the view's appearance is closer to
//  Aqua or to Dark Aqua.
//
//  The view's private methods (lightMode, gray, fullPath and the others) are
//  read through key-value coding, which calls them by selector, so the tests
//  pin both their results and their selectors.
//
//  Drawing is checked by drawing the view into a bitmap of its own size at
//  one pixel per point and reading individual pixels.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermProgressIndicatorTests: XCTestCase {
    private static let width = 100
    private static let height = 20

    private func makeIndicator(appearance: NSAppearance.Name = .aqua,
                               fraction: Double = 0) -> iTermProgressIndicator {
        let view = iTermProgressIndicator(frame: NSRect(x: 0,
                                                        y: 0,
                                                        width: Self.width,
                                                        height: Self.height))
        view.appearance = NSAppearance(named: appearance)
        view.fraction = fraction
        return view
    }

    // Returns the color's components in sRGB, so that colors made in
    // different color spaces can be compared.
    private func components(_ color: NSColor?,
                            file: StaticString = #filePath,
                            line: UInt = #line) -> [CGFloat] {
        guard let srgb = color?.usingColorSpace(.sRGB) else {
            XCTFail("No color, or a color that cannot be converted to sRGB", file: file, line: line)
            return []
        }
        return [srgb.redComponent, srgb.greenComponent, srgb.blueComponent, srgb.alphaComponent]
    }

    private func assertComponents(_ actual: [CGFloat],
                                  _ expected: [CGFloat],
                                  accuracy: CGFloat,
                                  _ message: String,
                                  file: StaticString = #filePath,
                                  line: UInt = #line) {
        XCTAssertEqual(actual.count, expected.count, message, file: file, line: line)
        for (a, e) in zip(actual, expected) {
            XCTAssertEqual(a, e, accuracy: accuracy, "\(message): got \(actual), expected \(expected)",
                           file: file, line: line)
        }
    }

    private func srgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> [CGFloat] {
        [red / 255, green / 255, blue / 255, 1]
    }

    // Draws the view into a bitmap that has first been painted opaque red, so
    // that a pixel the view erases to transparent can be told from one it
    // leaves alone.
    private func render(_ view: NSView) throws -> NSBitmapImageRep {
        try render { view.draw(view.bounds) }
    }

    // The pixel that filling a bitmap made the same way with the color gives.
    // Drawing converts colors to the bitmap's color space, so pixels are
    // compared with this and not with the color's own components.
    private func reference(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) throws -> [CGFloat] {
        let rep = try render {
            NSColor(srgbRed: red / 255, green: green / 255, blue: blue / 255, alpha: 1).set()
            NSRect(x: 0, y: 0, width: Self.width, height: Self.height).fill(using: .copy)
        }
        return pixel(rep, x: 50, y: 10)
    }

    private func render(_ draw: () -> Void) throws -> NSBitmapImageRep {
        let untagged = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,
                                                      pixelsWide: Self.width,
                                                      pixelsHigh: Self.height,
                                                      bitsPerSample: 8,
                                                      samplesPerPixel: 4,
                                                      hasAlpha: true,
                                                      isPlanar: false,
                                                      colorSpaceName: .deviceRGB,
                                                      bytesPerRow: 0,
                                                      bitsPerPixel: 0))
        let rep = try XCTUnwrap(untagged.retagging(with: .sRGB))
        rep.size = NSSize(width: Self.width, height: Self.height)
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState()
        defer {
            NSGraphicsContext.restoreGraphicsState()
        }
        NSGraphicsContext.current = context
        NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1).set()
        NSRect(x: 0, y: 0, width: Self.width, height: Self.height).fill(using: .copy)
        draw()
        context.flushGraphics()
        return rep
    }

    // A pixel of the bitmap, counted from the top left as NSBitmapImageRep
    // counts them.
    private func pixel(_ rep: NSBitmapImageRep, x: Int, y: Int) -> [CGFloat] {
        components(rep.colorAt(x: x, y: y))
    }

    // MARK: - The class

    func testClassNameAndSuperclass() {
        let view = makeIndicator()
        XCTAssertEqual(NSStringFromClass(type(of: view)), "iTermProgressIndicator")
        XCTAssertTrue(type(of: view).superclass() == NSView.self)
        XCTAssertNotNil(NSClassFromString("iTermProgressIndicator"))
    }

    func testIsNotOpaque() {
        XCTAssertFalse(makeIndicator().isOpaque)
    }

    // MARK: - fraction

    func testFractionStartsAtZero() {
        let view = iTermProgressIndicator(frame: NSRect(x: 0, y: 0, width: 10, height: 2))
        XCTAssertEqual(view.fraction, 0)
    }

    func testFractionIsStoredAsGivenEvenOutsideZeroToOne() {
        let view = makeIndicator()
        for value in [0.25, 1.0, 1.5, -0.5, 0.0] {
            view.fraction = value
            XCTAssertEqual(view.fraction, value)
        }
    }

    func testFractionThroughKeyValueCoding() {
        let view = makeIndicator()
        view.setValue(0.75, forKey: "fraction")
        XCTAssertEqual(view.fraction, 0.75)
        XCTAssertEqual((view.value(forKey: "fraction") as? NSNumber)?.doubleValue, 0.75)
    }

    // MARK: - Appearance

    private func bool(_ view: NSView, _ key: String) -> Bool? {
        (view.value(forKey: key) as? NSNumber)?.boolValue
    }

    func testAquaIsLightModeAndOutlined() {
        let view = makeIndicator(appearance: .aqua)
        XCTAssertEqual(bool(view, "lightMode"), true)
        XCTAssertEqual(bool(view, "darkMode"), false)
        XCTAssertEqual(bool(view, "shouldOutline"), true)
    }

    func testDarkAquaIsDarkModeAndNotOutlined() {
        let view = makeIndicator(appearance: .darkAqua)
        XCTAssertEqual(bool(view, "lightMode"), false)
        XCTAssertEqual(bool(view, "darkMode"), true)
        XCTAssertEqual(bool(view, "shouldOutline"), false)
    }

    func testVibrantDarkCountsAsDarkMode() {
        let view = makeIndicator(appearance: .vibrantDark)
        XCTAssertEqual(bool(view, "lightMode"), false)
        XCTAssertEqual(bool(view, "darkMode"), true)
    }

    func testAppearanceOfTheSuperviewIsUsed() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 50))
        container.appearance = NSAppearance(named: .darkAqua)
        let view = iTermProgressIndicator(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
        container.addSubview(view)
        XCTAssertEqual(bool(view, "lightMode"), false)
        container.appearance = NSAppearance(named: .aqua)
        XCTAssertEqual(bool(view, "lightMode"), true)
    }

    // MARK: - Colors

    func testLightColors() {
        let view = makeIndicator(appearance: .aqua)
        let gray = view.value(forKey: "gray") as? NSColor
        let blue = view.value(forKey: "blue") as? NSColor
        XCTAssertEqual(gray?.colorSpace, NSColorSpace.sRGB)
        XCTAssertEqual(blue?.colorSpace, NSColorSpace.sRGB)
        assertComponents(components(gray), srgb(221, 221, 221), accuracy: 0.0001, "light gray")
        assertComponents(components(blue), srgb(59, 136, 253), accuracy: 0.0001, "light blue")
    }

    func testDarkColors() {
        let view = makeIndicator(appearance: .darkAqua)
        let gray = view.value(forKey: "gray") as? NSColor
        let blue = view.value(forKey: "blue") as? NSColor
        XCTAssertEqual(gray?.colorSpace, NSColorSpace.sRGB)
        XCTAssertEqual(blue?.colorSpace, NSColorSpace.sRGB)
        assertComponents(components(gray), srgb(78, 80, 82), accuracy: 0.0001, "dark gray")
        assertComponents(components(blue), srgb(23, 105, 230), accuracy: 0.0001, "dark blue")
    }

    // MARK: - Paths

    func testFullPathIsARoundedRectangleOverTheBoundsSize() throws {
        let view = makeIndicator()
        let path = try XCTUnwrap(view.value(forKey: "fullPath") as? NSBezierPath)
        XCTAssertEqual(path.bounds, NSRect(x: 0, y: 0, width: 100, height: 20))
        // The corner radius is half the height, so the ends are semicircles:
        // a point just inside a corner of the rectangle is outside the path.
        XCTAssertFalse(path.contains(NSPoint(x: 1, y: 1)))
        XCTAssertFalse(path.contains(NSPoint(x: 99, y: 19)))
        XCTAssertTrue(path.contains(NSPoint(x: 1, y: 10)))
        XCTAssertTrue(path.contains(NSPoint(x: 10, y: 1)))
        XCTAssertTrue(path.contains(NSPoint(x: 50, y: 19.5)))
    }

    func testFullPathStartsAtZeroWhateverTheBoundsOrigin() throws {
        let view = makeIndicator()
        view.setBoundsOrigin(NSPoint(x: 5, y: 7))
        let path = try XCTUnwrap(view.value(forKey: "fullPath") as? NSBezierPath)
        XCTAssertEqual(path.bounds, NSRect(x: 0, y: 0, width: 100, height: 20))
    }

    func testFractionPathCoversTheFractionOfTheWidth() throws {
        let view = makeIndicator(fraction: 0.25)
        let path = try XCTUnwrap(view.value(forKey: "fractionPath") as? NSBezierPath)
        XCTAssertEqual(path.bounds, NSRect(x: 0, y: 0, width: 25, height: 20))
        // A plain rectangle: its corner is inside it.
        XCTAssertTrue(path.contains(NSPoint(x: 0.5, y: 0.5)))
    }

    func testFractionPathIsEmptyAtZeroAndUnclampedAboveOne() throws {
        let view = makeIndicator(fraction: 0)
        let empty = try XCTUnwrap(view.value(forKey: "fractionPath") as? NSBezierPath)
        XCTAssertEqual(empty.bounds.width, 0)
        view.fraction = 1.5
        let wide = try XCTUnwrap(view.value(forKey: "fractionPath") as? NSBezierPath)
        XCTAssertEqual(wide.bounds, NSRect(x: 0, y: 0, width: 150, height: 20))
    }

    // MARK: - Drawing

    func testDrawingFillsTheFractionBlueAndTheRestGray() throws {
        let rep = try render(makeIndicator(appearance: .aqua, fraction: 0.5))
        assertComponents(pixel(rep, x: 25, y: 10), try reference(59, 136, 253), accuracy: 0.01, "filled part")
        assertComponents(pixel(rep, x: 75, y: 10), try reference(221, 221, 221), accuracy: 0.01, "unfilled part")
    }

    func testDrawingInDarkModeUsesTheDarkColors() throws {
        let rep = try render(makeIndicator(appearance: .darkAqua, fraction: 0.5))
        assertComponents(pixel(rep, x: 25, y: 10), try reference(23, 105, 230), accuracy: 0.01, "filled part")
        assertComponents(pixel(rep, x: 75, y: 10), try reference(78, 80, 82), accuracy: 0.01, "unfilled part")
    }

    func testDrawingAtZeroIsAllGrayAndAtOneAllBlue() throws {
        let empty = try render(makeIndicator(appearance: .darkAqua, fraction: 0))
        assertComponents(pixel(empty, x: 15, y: 10), try reference(78, 80, 82), accuracy: 0.01, "empty")
        let full = try render(makeIndicator(appearance: .darkAqua, fraction: 1))
        assertComponents(pixel(full, x: 85, y: 10), try reference(23, 105, 230), accuracy: 0.01, "full")
    }

    func testDrawingErasesTheCornersOutsideTheRoundedTrack() throws {
        // The bitmap starts opaque red. The view erases its whole bounds to
        // transparent before it clips to the rounded track, so the corners,
        // which the track does not cover, end up transparent and not red.
        let rep = try render(makeIndicator(appearance: .aqua, fraction: 1))
        for (x, y) in [(0, 0), (99, 0), (0, 19), (99, 19)] {
            let color = pixel(rep, x: x, y: y)
            XCTAssertEqual(color.last ?? -1, 0, accuracy: 0.02, "corner (\(x), \(y)) is \(color)")
        }
    }

    func testDrawingClipsTheBlueToTheRoundedTrack() throws {
        // At 1.5 the blue rectangle reaches past the view; the clip keeps it
        // inside the track, so the right end is rounded and its corner is
        // transparent.
        let rep = try render(makeIndicator(appearance: .darkAqua, fraction: 1.5))
        assertComponents(pixel(rep, x: 90, y: 10), try reference(23, 105, 230), accuracy: 0.01, "inside")
        XCTAssertEqual(pixel(rep, x: 99, y: 0).last ?? -1, 0, accuracy: 0.02)
    }

    func testLightModeOutlinesTheTrack() throws {
        // The outline is black at 12% opacity, stroked along the track's edge
        // and clipped to the track, so the top row of the gray part is
        // darker than the gray inside.
        let rep = try render(makeIndicator(appearance: .aqua, fraction: 0))
        let inside = pixel(rep, x: 50, y: 10)
        let edge = pixel(rep, x: 50, y: 0)
        assertComponents(inside, try reference(221, 221, 221), accuracy: 0.01, "inside")
        XCTAssertLessThan(edge[0], inside[0] - 0.03, "edge \(edge), inside \(inside)")
        XCTAssertGreaterThan(edge[0], inside[0] - 0.12, "edge \(edge), inside \(inside)")
    }

    func testDarkModeDoesNotOutlineTheTrack() throws {
        let rep = try render(makeIndicator(appearance: .darkAqua, fraction: 0))
        let inside = pixel(rep, x: 50, y: 10)
        let edge = pixel(rep, x: 50, y: 0)
        assertComponents(edge, inside, accuracy: 0.01, "edge against inside")
    }
}
