//
//  iTermStoplightHotboxTests.swift
//  ModernTests
//
//  Characterization tests for iTermStoplightHotbox, the small view in the
//  top left corner of a window without a title bar that reveals the window's
//  close, minimize and zoom buttons when the mouse enters it. While it is not
//  revealed it lets clicks through. It asks its delegate whether to reveal
//  itself when the mouse enters, tells the delegate when the mouse leaves,
//  draws a rounded tab in the delegate's colors, and starts a window drag on
//  a click when the delegate allows dragging. The windows these tests make
//  are never put on screen, and drawing goes into a bitmap.
//

import XCTest
@testable import iTerm2SharedARC

// A delegate that records every call and answers with values a test sets.
private final class FakeStoplightHotboxDelegate: NSObject, iTermStoplightHotboxDelegate {
    var revealOnEnter = true
    var canDrag = false
    var fillColor = NSColor(calibratedRed: 1, green: 0, blue: 0, alpha: 1)
    var outlineColor = NSColor(calibratedRed: 0, green: 1, blue: 0, alpha: 1)
    private(set) var enterCount = 0
    private(set) var exitCount = 0

    func stoplightHotboxMouseEnter() -> Bool {
        enterCount += 1
        return revealOnEnter
    }

    func stoplightHotboxMouseExit() {
        exitCount += 1
    }

    func stoplightHotboxColor() -> NSColor {
        return fillColor
    }

    func stoplightHotboxOutlineColor() -> NSColor {
        return outlineColor
    }

    func stoplightHotboxCanDrag() -> Bool {
        return canDrag
    }
}

// A window that records the events it is asked to start a window drag with,
// instead of starting one.
private final class DragRecordingWindow: NSWindow {
    private(set) var dragEvents: [NSEvent] = []

    override func performDrag(with event: NSEvent) {
        dragEvents.append(event)
    }
}

// A view that records the mouse-down events that reach it, which is where a
// click the hotbox passes to its superclass ends up, since NSView sends an
// unhandled mouseDown: on to its next responder, the superview.
private final class MouseDownRecordingView: NSView {
    private(set) var mouseDownCount = 0

    override func mouseDown(with event: NSEvent) {
        mouseDownCount += 1
    }
}

// A hotbox that records each request to redraw. A view outside a window
// does not keep needsDisplay set, so the request itself is what is observed.
private final class DisplayRecordingHotbox: iTermStoplightHotbox {
    private(set) var needsDisplayRequests: [Bool] = []

    override var needsDisplay: Bool {
        get {
            return super.needsDisplay
        }
        set {
            needsDisplayRequests.append(newValue)
            super.needsDisplay = newValue
        }
    }
}

final class iTermStoplightHotboxTests: XCTestCase {
    // MARK: - Helpers

    // The bitmap that drawing tests draw into is this many points on a side,
    // one pixel per point, with its origin at the bottom left. The hotbox in
    // drawing tests has the same size.
    private let canvasSize = 20

    // An opaque color that drawing tests paint the bitmap with first, so that
    // a pixel the hotbox left alone can be told from one it painted. The
    // delegate's colors are red and green, so they differ from it.
    private let background = NSColor(calibratedRed: 0, green: 0, blue: 1, alpha: 1)

    private func makeHotbox(frame: NSRect = NSRect(x: 0, y: 0, width: 40, height: 20)) -> iTermStoplightHotbox {
        return iTermStoplightHotbox(frame: frame)
    }

    private func enteredEvent() throws -> NSEvent {
        return try XCTUnwrap(NSEvent.enterExitEvent(with: .mouseEntered,
                                                    location: .zero,
                                                    modifierFlags: [],
                                                    timestamp: 0,
                                                    windowNumber: 0,
                                                    context: nil,
                                                    eventNumber: 0,
                                                    trackingNumber: 0,
                                                    userData: nil))
    }

    private func exitedEvent() throws -> NSEvent {
        return try XCTUnwrap(NSEvent.enterExitEvent(with: .mouseExited,
                                                    location: .zero,
                                                    modifierFlags: [],
                                                    timestamp: 0,
                                                    windowNumber: 0,
                                                    context: nil,
                                                    eventNumber: 0,
                                                    trackingNumber: 0,
                                                    userData: nil))
    }

    private func mouseDownEvent(at location: NSPoint, in window: NSWindow) throws -> NSEvent {
        return try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown,
                                                location: location,
                                                modifierFlags: [],
                                                timestamp: 0,
                                                windowNumber: window.windowNumber,
                                                context: nil,
                                                eventNumber: 0,
                                                clickCount: 1,
                                                pressure: 1))
    }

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

    // Asserts that the pixel whose bottom left corner is at (x, y), with y
    // growing upward, is close to `expected`. Edges are antialiased, so each
    // component may differ by a little.
    private func assertPixel(_ rep: NSBitmapImageRep,
                             x: Int,
                             y: Int,
                             is expected: NSColor,
                             _ message: String,
                             file: StaticString = #filePath,
                             line: UInt = #line) throws {
        let actual = try XCTUnwrap(rep.colorAt(x: x, y: canvasSize - 1 - y), file: file, line: line)
        let tolerance: CGFloat = 0.25
        XCTAssertEqual(actual.redComponent, expected.redComponent, accuracy: tolerance, message, file: file, line: line)
        XCTAssertEqual(actual.greenComponent, expected.greenComponent, accuracy: tolerance, message, file: file, line: line)
        XCTAssertEqual(actual.blueComponent, expected.blueComponent, accuracy: tolerance, message, file: file, line: line)
    }

    // MARK: - Properties

    func testRevealedStartsFalseAndCanBeSet() {
        let hotbox = makeHotbox()
        XCTAssertFalse(hotbox.revealed)
        hotbox.revealed = true
        XCTAssertTrue(hotbox.revealed)
    }

    func testDelegateIsWeak() {
        let hotbox = makeHotbox()
        autoreleasepool {
            let delegate = FakeStoplightHotboxDelegate()
            hotbox.delegate = delegate
            XCTAssertTrue(hotbox.delegate === delegate)
        }
        XCTAssertNil(hotbox.delegate)
    }

    func testSlideOffsetMovesBoundsOriginButNotFrame() {
        let frame = NSRect(x: 5, y: 6, width: 40, height: 20)
        let hotbox = DisplayRecordingHotbox(frame: frame)
        hotbox.slideOffset = 12
        XCTAssertEqual(hotbox.slideOffset, 12)
        XCTAssertEqual(hotbox.bounds.origin, NSPoint(x: 12, y: 0))
        XCTAssertEqual(hotbox.bounds.size, frame.size)
        XCTAssertEqual(hotbox.frame, frame)
        XCTAssertEqual(hotbox.needsDisplayRequests.last, true)
    }

    // MARK: - Window dragging

    func testMouseDownCannotMoveWindow() {
        XCTAssertFalse(makeHotbox().mouseDownCanMoveWindow)
    }

    // AppKit sends this private selector to a view in the title bar area to
    // learn the rectangle in which it should not move the window on a click,
    // leaving the click to the view.
    func testOpaqueRectForWindowMoveIsBounds() throws {
        let hotbox = makeHotbox()
        hotbox.slideOffset = 7
        let value = try XCTUnwrap(hotbox.value(forKey: "_opaqueRectForWindowMoveWhenInTitlebar") as? NSValue)
        XCTAssertEqual(value.rectValue, NSRect(x: 7, y: 0, width: 40, height: 20))
    }

    // MARK: - Hit testing

    func testHitTestPassesClicksThroughWhileNotRevealed() {
        let hotbox = makeHotbox()
        XCTAssertNil(hotbox.hitTest(NSPoint(x: 10, y: 10)))
    }

    func testHitTestClaimsClicksWhileRevealed() {
        let hotbox = makeHotbox()
        hotbox.revealed = true
        XCTAssertTrue(hotbox.hitTest(NSPoint(x: 10, y: 10)) === hotbox)
        XCTAssertNil(hotbox.hitTest(NSPoint(x: 50, y: 10)))
    }

    // MARK: - Tracking area

    func testTrackingAreaIsMadeOnceAndTracksTheVisibleRect() throws {
        let hotbox = makeHotbox()
        hotbox.updateTrackingAreas()
        XCTAssertEqual(hotbox.trackingAreas.count, 1)
        let area = try XCTUnwrap(hotbox.trackingAreas.first)
        XCTAssertTrue(area.owner === hotbox)
        XCTAssertEqual(area.rect, .zero)
        XCTAssertEqual(area.options, [.mouseEnteredAndExited, .activeAlways, .cursorUpdate, .inVisibleRect])

        hotbox.slideOffset = 5
        hotbox.updateTrackingAreas()
        XCTAssertEqual(hotbox.trackingAreas.count, 1)
        XCTAssertTrue(hotbox.trackingAreas.first === area)
    }

    // MARK: - Mouse entering and leaving

    func testMouseEnteredRevealsWhenTheDelegateSaysSo() throws {
        let hotbox = makeHotbox()
        let delegate = FakeStoplightHotboxDelegate()
        hotbox.delegate = delegate
        delegate.revealOnEnter = true
        hotbox.mouseEntered(with: try enteredEvent())
        XCTAssertEqual(delegate.enterCount, 1)
        XCTAssertTrue(hotbox.revealed)
    }

    func testMouseEnteredStaysConcealedWhenTheDelegateSaysSo() throws {
        let hotbox = makeHotbox()
        let delegate = FakeStoplightHotboxDelegate()
        hotbox.delegate = delegate
        delegate.revealOnEnter = false
        hotbox.revealed = true
        hotbox.mouseEntered(with: try enteredEvent())
        XCTAssertEqual(delegate.enterCount, 1)
        XCTAssertFalse(hotbox.revealed)
    }

    func testSecondMouseEnteredWithoutExitIsIgnored() throws {
        let hotbox = makeHotbox()
        let delegate = FakeStoplightHotboxDelegate()
        hotbox.delegate = delegate
        hotbox.mouseEntered(with: try enteredEvent())
        delegate.revealOnEnter = false
        hotbox.mouseEntered(with: try enteredEvent())
        XCTAssertEqual(delegate.enterCount, 1)
        XCTAssertTrue(hotbox.revealed)
    }

    func testMouseExitedConcealsAndTellsTheDelegate() throws {
        let hotbox = makeHotbox()
        let delegate = FakeStoplightHotboxDelegate()
        hotbox.delegate = delegate
        hotbox.mouseEntered(with: try enteredEvent())
        hotbox.mouseExited(with: try exitedEvent())
        XCTAssertEqual(delegate.exitCount, 1)
        XCTAssertFalse(hotbox.revealed)

        // After leaving, the next entry is a real one again.
        hotbox.mouseEntered(with: try enteredEvent())
        XCTAssertEqual(delegate.enterCount, 2)
    }

    func testMouseExitedWithoutEnteredIsIgnored() throws {
        let hotbox = makeHotbox()
        let delegate = FakeStoplightHotboxDelegate()
        hotbox.delegate = delegate
        hotbox.revealed = true
        hotbox.mouseExited(with: try exitedEvent())
        XCTAssertEqual(delegate.exitCount, 0)
        XCTAssertTrue(hotbox.revealed)
    }

    func testHidingForgetsTheMouse() throws {
        let hotbox = makeHotbox()
        let delegate = FakeStoplightHotboxDelegate()
        hotbox.delegate = delegate
        hotbox.mouseEntered(with: try enteredEvent())
        XCTAssertTrue(hotbox.revealed)

        hotbox.isHidden = true
        XCTAssertFalse(hotbox.revealed)
        XCTAssertEqual(delegate.exitCount, 0)

        hotbox.isHidden = false
        hotbox.mouseEntered(with: try enteredEvent())
        XCTAssertEqual(delegate.enterCount, 2)
        XCTAssertTrue(hotbox.revealed)
    }

    func testMovingToAWindowForgetsTheMouse() throws {
        let hotbox = makeHotbox()
        let delegate = FakeStoplightHotboxDelegate()
        hotbox.delegate = delegate
        hotbox.mouseEntered(with: try enteredEvent())
        XCTAssertTrue(hotbox.revealed)

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                              styleMask: [.borderless],
                              backing: .buffered,
                              defer: true)
        window.isReleasedWhenClosed = false
        let contentView = try XCTUnwrap(window.contentView)
        contentView.addSubview(hotbox)
        XCTAssertFalse(hotbox.revealed)
        XCTAssertEqual(delegate.exitCount, 0)

        hotbox.mouseEntered(with: try enteredEvent())
        XCTAssertEqual(delegate.enterCount, 2)
        XCTAssertTrue(hotbox.revealed)
    }

    // MARK: - Cursor

    func testCursorUpdateSetsTheArrowWhileRevealed() throws {
        let hotbox = makeHotbox()
        let event = try enteredEvent()
        NSCursor.iBeam.set()
        defer {
            NSCursor.arrow.set()
        }
        hotbox.cursorUpdate(with: event)
        XCTAssertTrue(NSCursor.current === NSCursor.iBeam, "While concealed the cursor is left alone")

        hotbox.revealed = true
        hotbox.cursorUpdate(with: event)
        XCTAssertTrue(NSCursor.current === NSCursor.arrow, "While revealed the cursor is the arrow")
    }

    // MARK: - Clicks

    // A window holding a container view as its content view, a recording view
    // inside that, and the hotbox at the bottom left of the recording view.
    // Clicks at (10, 10) in the window fall on the hotbox; clicks at (60, 60)
    // fall beside it.
    private func makeClickFixture() throws -> (DragRecordingWindow, MouseDownRecordingView, iTermStoplightHotbox, FakeStoplightHotboxDelegate) {
        let window = DragRecordingWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                                         styleMask: [.borderless],
                                         backing: .buffered,
                                         defer: true)
        window.isReleasedWhenClosed = false
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        window.contentView = container
        let superview = MouseDownRecordingView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        container.addSubview(superview)
        let hotbox = makeHotbox()
        superview.addSubview(hotbox)
        let delegate = FakeStoplightHotboxDelegate()
        hotbox.delegate = delegate
        return (window, superview, hotbox, delegate)
    }

    func testMouseDownDragsTheWindowWhenAllowedAndOnTheHotbox() throws {
        let (window, superview, hotbox, delegate) = try makeClickFixture()
        delegate.canDrag = true
        hotbox.revealed = true
        let event = try mouseDownEvent(at: NSPoint(x: 10, y: 10), in: window)
        hotbox.mouseDown(with: event)
        XCTAssertEqual(window.dragEvents.count, 1)
        XCTAssertTrue(window.dragEvents.first === event)
        XCTAssertEqual(superview.mouseDownCount, 0)
    }

    func testMouseDownPassesOnWhenTheDelegateForbidsDragging() throws {
        let (window, superview, hotbox, delegate) = try makeClickFixture()
        delegate.canDrag = false
        hotbox.revealed = true
        hotbox.mouseDown(with: try mouseDownEvent(at: NSPoint(x: 10, y: 10), in: window))
        XCTAssertEqual(window.dragEvents.count, 0)
        XCTAssertEqual(superview.mouseDownCount, 1)
    }

    func testMouseDownPassesOnWhenTheClickIsNotOnTheHotbox() throws {
        let (window, superview, hotbox, delegate) = try makeClickFixture()
        delegate.canDrag = true
        hotbox.revealed = true
        hotbox.mouseDown(with: try mouseDownEvent(at: NSPoint(x: 60, y: 60), in: window))
        XCTAssertEqual(window.dragEvents.count, 0)
        XCTAssertEqual(superview.mouseDownCount, 1)
    }

    func testMouseDownPassesOnWhileConcealed() throws {
        let (window, superview, hotbox, delegate) = try makeClickFixture()
        delegate.canDrag = true
        hotbox.mouseDown(with: try mouseDownEvent(at: NSPoint(x: 10, y: 10), in: window))
        XCTAssertEqual(window.dragEvents.count, 0)
        XCTAssertEqual(superview.mouseDownCount, 1)
    }

    // MARK: - Drawing

    // The hotbox fills a rectangle whose bottom right corner is rounded, in
    // the delegate's fill color, and strokes its right and bottom edges in the
    // delegate's outline color. The top and left edges are not stroked.
    func testDrawFillsAndOutlinesInTheDelegatesColors() throws {
        let hotbox = makeHotbox(frame: NSRect(x: 0, y: 0, width: canvasSize, height: canvasSize))
        let delegate = FakeStoplightHotboxDelegate()
        hotbox.delegate = delegate
        let rep = try drawIntoCanvas {
            hotbox.draw(hotbox.bounds)
        }
        try assertPixel(rep, x: 10, y: 10, is: delegate.fillColor, "interior")
        try assertPixel(rep, x: 0, y: 19, is: delegate.fillColor, "top left corner")
        try assertPixel(rep, x: 19, y: 10, is: delegate.outlineColor, "right edge")
        try assertPixel(rep, x: 8, y: 0, is: delegate.outlineColor, "bottom edge")
        try assertPixel(rep, x: 19, y: 0, is: background, "rounded bottom right corner")
    }

    // The outline is built once, from the size the hotbox had when it first
    // drew, and kept, so a later change of size does not move it.
    func testDrawKeepsThePathsFromTheFirstDraw() throws {
        let hotbox = makeHotbox(frame: NSRect(x: 0, y: 0, width: canvasSize, height: canvasSize))
        let delegate = FakeStoplightHotboxDelegate()
        hotbox.delegate = delegate
        _ = try drawIntoCanvas {
            hotbox.draw(hotbox.bounds)
        }
        hotbox.setFrameSize(NSSize(width: 10, height: 10))
        let rep = try drawIntoCanvas {
            hotbox.draw(NSRect(x: 0, y: 0, width: canvasSize, height: canvasSize))
        }
        try assertPixel(rep, x: 19, y: 10, is: delegate.outlineColor, "right edge of the first size")
        try assertPixel(rep, x: 15, y: 15, is: delegate.fillColor, "interior of the first size")
    }
}
