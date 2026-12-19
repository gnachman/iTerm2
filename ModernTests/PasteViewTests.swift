//
//  PasteViewTests.swift
//  ModernTests
//
//  PasteView and MinimalPasteView are the root views of the drop-down that
//  shows a paste's progress. PasteViewController loads one of two nibs:
//  PasteView.xib when the advanced setting “Use old-style find and paste
//  progress indicator views” is on, and MinimalPasteView.xib otherwise.
//
//  PasteView is flipped, shows the arrow cursor over its bounds, and draws a
//  path with rounded bottom corners sized from its frame: a terminal window's
//  controller fills the path, and with any other window controller, or no
//  window, the view fills it with the window background color.
//
//  MinimalPasteView is not flipped, shows the arrow cursor over its bounds,
//  draws nothing itself, and when its nib finishes loading adds a visual
//  effect view behind its other subviews, inset by 9 points on every side,
//  which it keeps inset when it is resized.
//

import XCTest
@testable import iTerm2SharedARC

/// Records the cursor rectangles that `resetCursorRects()` adds.
private final class CursorRecordingPasteView: PasteView {
    var cursorRects: [(rect: NSRect, cursor: NSCursor)] = []

    override func addCursorRect(_ rect: NSRect, cursor object: NSCursor) {
        cursorRects.append((rect, object))
    }
}

/// Records the cursor rectangles that `resetCursorRects()` adds.
private final class CursorRecordingMinimalPasteView: MinimalPasteView {
    var cursorRects: [(rect: NSRect, cursor: NSCursor)] = []

    override func addCursorRect(_ rect: NSRect, cursor object: NSCursor) {
        cursorRects.append((rect, object))
    }
}

/// A terminal window controller that records the paths it is asked to fill
/// instead of drawing them.
private final class FillRecordingTerminal: PseudoTerminal {
    var filledPaths: [NSBezierPath] = []

    override func fill(_ path: NSBezierPath?) {
        if let path {
            filledPaths.append(path)
        }
    }
}

/// Fills its bounds with the window background color, to give the color a
/// filled pixel has in the current appearance.
private final class WindowBackgroundView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.set()
        bounds.fill()
    }
}

final class PasteViewTests: XCTestCase {
    // MARK: - Helpers

    /// Draws `view` the way AppKit does for display and returns the pixels.
    private func render(_ view: NSView) throws -> NSBitmapImageRep {
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }

    private func srgbComponents(_ color: NSColor?, _ label: String) throws -> [CGFloat] {
        let converted = try XCTUnwrap(color?.usingColorSpace(.sRGB), label)
        return [converted.redComponent, converted.greenComponent, converted.blueComponent, converted.alphaComponent]
    }

    private func assertSameColor(_ actual: NSColor?, _ expected: NSColor?, _ label: String,
                                 file: StaticString = #filePath, line: UInt = #line) throws {
        let a = try srgbComponents(actual, label)
        let e = try srgbComponents(expected, label)
        for i in 0..<4 {
            XCTAssertEqual(a[i], e[i], accuracy: 1.0 / 255.0, "\(label): component \(i) of \(a) against \(e)",
                           file: file, line: line)
        }
    }

    /// The pixel coordinates of a pixel of `rep` that lies wholly outside
    /// `path`, for a flipped view whose bounds start at the origin.
    private func pixelOutside(_ path: NSBezierPath, rep: NSBitmapImageRep, bounds: NSRect) -> (Int, Int)? {
        let scale = CGFloat(rep.pixelsWide) / bounds.width
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                let corners = [(0.0, 0.0), (1.0, 0.0), (0.0, 1.0), (1.0, 1.0)].map {
                    NSPoint(x: (CGFloat(x) + $0.0) / scale, y: (CGFloat(y) + $0.1) / scale)
                }
                if corners.allSatisfy({ !path.contains($0) }) {
                    return (x, y)
                }
            }
        }
        return nil
    }

    /// Every element of a path, with its points, so two paths can be compared.
    private func elements(of path: NSBezierPath) -> [String] {
        var points = [NSPoint](repeating: .zero, count: 3)
        return (0..<path.elementCount).map { index in
            // SWIFT-MIGRATION-UNSAFE(system): NSBezierPath's element(at:associatedPoints:) fills a C array of points, and AppKit on macOS 13 has no other way to read a path's points.
            let kind = path.element(at: index, associatedPoints: &points)
            return "\(kind.rawValue) \(points.map { "(\($0.x), \($0.y))" }.joined(separator: " "))"
        }
    }

    private func makeWindow(contentSize: NSSize) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: contentSize),
                              styleMask: [.titled],
                              backing: .buffered,
                              defer: true)
        window.isReleasedWhenClosed = false
        return window
    }

    private func effectViews(in view: NSView) -> [NSVisualEffectView] {
        return view.subviews.compactMap { $0 as? NSVisualEffectView }
    }

    // MARK: - PasteView

    func testPasteViewIsFlipped() {
        XCTAssertTrue(PasteView(frame: NSRect(x: 0, y: 0, width: 334, height: 29)).isFlipped)
    }

    func testPasteViewShowsTheArrowCursorOverItsBounds() {
        let view = CursorRecordingPasteView(frame: NSRect(x: 10, y: 20, width: 100, height: 30))
        view.resetCursorRects()
        XCTAssertEqual(view.cursorRects.count, 1)
        XCTAssertEqual(view.cursorRects.first?.rect, NSRect(x: 0, y: 0, width: 100, height: 30))
        XCTAssertTrue(view.cursorRects.first?.cursor === NSCursor.arrow, "the cursor is the arrow")
    }

    // A terminal window's controller is asked to fill the path, which is sized
    // from the view's frame, not its bounds.
    func testPasteViewInATerminalWindowAsksTheTerminalToFillThePath() throws {
        let frame = NSRect(x: 12, y: 3, width: 334, height: 29)
        let window = makeWindow(contentSize: NSSize(width: 400, height: 100))
        let terminal = FillRecordingTerminal(window: window)
        XCTAssertTrue(window.windowController === terminal, "precondition")
        let view = PasteView(frame: frame)
        view.setBoundsSize(NSSize(width: 167, height: 14.5))
        window.contentView?.addSubview(view)

        _ = try render(view)

        // AppKit may draw the view more than once; each drawing fills the
        // same path.
        XCTAssertFalse(terminal.filledPaths.isEmpty, "the terminal fills the path")
        let expected = elements(of: NSBezierPath.smoothPathAroundBottom(ofFrame: frame))
        for path in terminal.filledPaths {
            XCTAssertEqual(elements(of: path), expected, "the path around the bottom of the frame")
        }
    }

    // With no terminal controller the view fills the path itself with the
    // window background color and leaves the rest of its bounds clear.
    func testPasteViewOutsideATerminalWindowFillsThePathWithTheWindowBackgroundColor() throws {
        // Every view draws in the light appearance, whatever the window's or
        // the app's appearance is, so that the colors can be compared.
        let frame = NSRect(x: 0, y: 0, width: 334, height: 29)
        let light = NSAppearance(named: .aqua)
        let referenceView = WindowBackgroundView(frame: frame)
        referenceView.appearance = light
        let reference = try render(referenceView)
        let expectedColor = reference.colorAt(x: reference.pixelsWide / 2, y: reference.pixelsHigh / 2)

        let windowless = PasteView(frame: frame)
        let window = makeWindow(contentSize: NSSize(width: 400, height: 100))
        let controller = NSWindowController(window: window)
        XCTAssertTrue(window.windowController === controller, "precondition")
        let inPlainWindow = PasteView(frame: frame)
        window.contentView?.addSubview(inPlainWindow)

        for (label, view) in [("no window", windowless), ("a window that is not a terminal's", inPlainWindow)] {
            view.appearance = light
            let rep = try render(view)
            try assertSameColor(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2), expectedColor,
                                "\(label): the middle of the view")
            let path = NSBezierPath.smoothPathAroundBottom(ofFrame: frame)
            let (x, y) = try XCTUnwrap(pixelOutside(path, rep: rep, bounds: view.bounds), label)
            XCTAssertEqual(rep.colorAt(x: x, y: y)?.alphaComponent ?? -1, 0,
                           "\(label): pixel (\(x), \(y)) outside the path stays clear")
        }
    }

    // MARK: - MinimalPasteView

    func testMinimalPasteViewIsNotFlipped() {
        XCTAssertFalse(MinimalPasteView(frame: NSRect(x: 0, y: 0, width: 323, height: 60)).isFlipped)
    }

    func testMinimalPasteViewShowsTheArrowCursorOverItsBounds() {
        let view = CursorRecordingMinimalPasteView(frame: NSRect(x: 10, y: 20, width: 100, height: 30))
        view.resetCursorRects()
        XCTAssertEqual(view.cursorRects.count, 1)
        XCTAssertEqual(view.cursorRects.first?.rect, NSRect(x: 0, y: 0, width: 100, height: 30))
        XCTAssertTrue(view.cursorRects.first?.cursor === NSCursor.arrow, "the cursor is the arrow")
    }

    func testMinimalPasteViewDrawsNothing() throws {
        let rep = try render(MinimalPasteView(frame: NSRect(x: 0, y: 0, width: 40, height: 20)))
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                XCTAssertEqual(rep.colorAt(x: x, y: y)?.alphaComponent ?? -1, 0, "pixel (\(x), \(y)) stays clear")
                if rep.colorAt(x: x, y: y)?.alphaComponent != 0 {
                    return
                }
            }
        }
    }

    func testMinimalPasteViewAwakeFromNibAddsAnInsetEffectView() throws {
        let view = MinimalPasteView(frame: NSRect(x: 4, y: 5, width: 323, height: 60))
        view.awakeFromNib()

        XCTAssertEqual(view.subviews.count, 1)
        let effectView = try XCTUnwrap(view.subviews.first as? NSVisualEffectView)
        XCTAssertEqual(effectView.frame, NSRect(x: 9, y: 9, width: 305, height: 42))
        XCTAssertTrue(effectView.wantsLayer)
        XCTAssertEqual(effectView.blendingMode, .withinWindow)
        XCTAssertEqual(effectView.material, .sheet)
        XCTAssertEqual(effectView.state, .active)
        let layer = try XCTUnwrap(effectView.layer)
        XCTAssertEqual(layer.cornerRadius, 6)
        XCTAssertEqual(layer.borderWidth, 1)
        XCTAssertEqual(layer.borderColor, NSColor.gray.cgColor)
    }

    func testMinimalPasteViewAwakeFromNibPutsTheEffectViewBehindTheOtherSubviews() throws {
        let view = MinimalPasteView(frame: NSRect(x: 0, y: 0, width: 323, height: 60))
        let first = NSView(frame: NSRect(x: 1, y: 1, width: 10, height: 10))
        let second = NSView(frame: NSRect(x: 20, y: 1, width: 10, height: 10))
        view.addSubview(first)
        view.addSubview(second)

        view.awakeFromNib()

        XCTAssertEqual(view.subviews.count, 3)
        XCTAssertTrue(view.subviews.first is NSVisualEffectView, "the effect view is at the back")
        XCTAssertTrue(view.subviews.dropFirst().first === first)
        XCTAssertTrue(view.subviews.last === second)
    }

    func testMinimalPasteViewKeepsTheEffectViewInsetWhenResized() throws {
        let view = MinimalPasteView(frame: NSRect(x: 0, y: 0, width: 323, height: 60))
        view.awakeFromNib()
        view.setFrameSize(NSSize(width: 400, height: 80))
        let effectView = try XCTUnwrap(effectViews(in: view).first)
        XCTAssertEqual(effectView.frame, NSRect(x: 9, y: 9, width: 382, height: 62))
    }

    // Resizing still lets AppKit resize the other subviews by their
    // autoresizing masks.
    func testMinimalPasteViewResizesItsOtherSubviews() {
        let view = MinimalPasteView(frame: NSRect(x: 0, y: 0, width: 323, height: 60))
        let sizable = NSView(frame: NSRect(x: 10, y: 10, width: 100, height: 20))
        sizable.autoresizingMask = [.width]
        view.addSubview(sizable)
        view.awakeFromNib()

        view.setFrameSize(NSSize(width: 423, height: 60))

        XCTAssertEqual(sizable.frame, NSRect(x: 10, y: 10, width: 200, height: 20))
    }

    // Before its nib finishes loading the view has no effect view, and a
    // resize adds none.
    func testMinimalPasteViewResizedBeforeAwakeFromNibAddsNoEffectView() {
        let view = MinimalPasteView(frame: NSRect(x: 0, y: 0, width: 323, height: 60))
        view.setFrameSize(NSSize(width: 400, height: 80))
        XCTAssertEqual(view.subviews.count, 0)
    }

    // MARK: - The nibs

    /// Checks the owner's outlets and the Cancel button's action, which every
    /// paste view nib connects.
    private func checkOwnerConnections(_ controller: PasteViewController, _ label: String) throws {
        XCTAssertNotNil(controller.value(forKey: "_label") as? NSTextField, "\(label): _label")
        XCTAssertNotNil(controller.value(forKey: "progressIndicator_") as? NSProgressIndicator,
                        "\(label): progressIndicator_")
        let cancelSelector = #selector(PasteViewController.cancel(_:))
        let cancel = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? NSButton }.first {
            $0.action == cancelSelector
        }, "\(label): the Cancel button")
        let target = try XCTUnwrap(cancel.target as? NSObject, "\(label): the Cancel button's target")
        XCTAssertTrue(target.responds(to: cancelSelector), "\(label): the target answers cancel:")
    }

    func testOldStyleNibMakesAPasteView() throws {
        try withAdvancedSetting("UseOldStyleDropDownViews", true) {
            let controller = try XCTUnwrap(PasteViewController(context: PasteContext(), length: 100, mini: false))
            let view = controller.view
            XCTAssertTrue(view is PasteView)
            XCTAssertEqual(NSStringFromClass(type(of: view)), "PasteView")
            try checkOwnerConnections(controller, "PasteView.xib")
            // The nib places the label 7 points above the bottom of the 29
            // point view. The controller moves the subviews of a flipped view
            // so that they keep their places, which puts the label 8 points
            // below the top.
            let label = try XCTUnwrap(controller.value(forKey: "_label") as? NSTextField)
            XCTAssertEqual(label.frame.origin.y, 8, "the label's place in the flipped view")
        }
    }

    func testMinimalNibMakesAMinimalPasteView() throws {
        try withAdvancedSetting("UseOldStyleDropDownViews", false) {
            let controller = try XCTUnwrap(PasteViewController(context: PasteContext(), length: 100, mini: false))
            let view = controller.view
            XCTAssertTrue(view is MinimalPasteView)
            XCTAssertEqual(NSStringFromClass(type(of: view)), "MinimalPasteView")
            try checkOwnerConnections(controller, "MinimalPasteView.xib")
            // The view is not flipped, so the label keeps the place the nib
            // gives it.
            let label = try XCTUnwrap(controller.value(forKey: "_label") as? NSTextField)
            XCTAssertEqual(label.frame.origin.y, 22, "the label's place in the view")
            // Loading the nib added the effect view behind everything else.
            let effectView = try XCTUnwrap(view.subviews.first as? NSVisualEffectView)
            XCTAssertEqual(effectViews(in: view).count, 1)
            XCTAssertEqual(effectView.frame, NSRect(x: 9, y: 9, width: 305, height: 42))
            XCTAssertEqual(effectView.material, .sheet)
        }
    }
}
