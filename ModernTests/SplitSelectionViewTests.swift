//
//  SplitSelectionViewTests.swift
//  iTerm2 ModernTests
//
//  SplitSelectionView is the overlay drawn over a session while the user picks a pane: the
//  destination of Move Pane, the pane to swap with, or a pane for the session picker. In the
//  move modes it highlights the half of the pane nearest the pointer, in the other modes the
//  whole pane, and a click reports the session and the chosen half to its delegate.
//
//  Drawing is checked by rendering the view into a bitmap at one pixel per point and reading
//  pixels away from antialiased edges.
//

import XCTest
@testable import iTerm2SharedARC

private final class RecordingSplitSelectionDelegate: NSObject, SplitSelectionViewDelegate {
    var sessions: [PTYSession?] = []
    var halves: [SplitSessionHalf] = []

    func didSelectDestinationSession(_ session: PTYSession?, half: SplitSessionHalf) {
        sessions.append(session)
        halves.append(half)
    }
}

// Counts the requests for display: a view outside a window does not remember that it needs
// display, so the tests count the calls of the setter instead.
private final class DisplayCountingSplitSelectionView: SplitSelectionView {
    var displayRequests = 0

    override var needsDisplay: Bool {
        willSet {
            if newValue {
                displayRequests += 1
            }
        }
    }
}

@MainActor
final class SplitSelectionViewTests: XCTestCase {
    private let side: CGFloat = 100
    private let allModes: [SplitSelectionViewMode] = [.sourceMove, .sourceSwap, .targetMove,
                                                      .targetSwap, .inspect, .select]

    // MARK: - Helpers

    private func makeView(mode: SplitSelectionViewMode,
                          frame: NSRect? = nil,
                          session: PTYSession? = nil,
                          delegate: SplitSelectionViewDelegate? = nil) -> SplitSelectionView {
        return SplitSelectionView(mode: mode,
                                  withFrame: frame ?? NSRect(x: 0, y: 0, width: side, height: side),
                                  session: session,
                                  delegate: delegate)
    }

    private func makeCountingView(mode: SplitSelectionViewMode,
                                  frame: NSRect? = nil) -> DisplayCountingSplitSelectionView {
        return DisplayCountingSplitSelectionView(mode: mode,
                                                 withFrame: frame ?? NSRect(x: 0, y: 0, width: side, height: side),
                                                 session: nil,
                                                 delegate: nil)
    }

    private func move(_ view: SplitSelectionView, to point: NSPoint) throws {
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved,
                                                     location: point,
                                                     modifierFlags: [],
                                                     timestamp: 0,
                                                     windowNumber: view.window?.windowNumber ?? 0,
                                                     context: nil,
                                                     eventNumber: 0,
                                                     clickCount: 0,
                                                     pressure: 0))
        view.mouseMoved(with: event)
    }

    private func enterExitEvent(_ type: NSEvent.EventType, at point: NSPoint) throws -> NSEvent {
        return try XCTUnwrap(NSEvent.enterExitEvent(with: type,
                                                    location: point,
                                                    modifierFlags: [],
                                                    timestamp: 0,
                                                    windowNumber: 0,
                                                    context: nil,
                                                    eventNumber: 0,
                                                    trackingNumber: 0,
                                                    userData: nil))
    }

    private func click(_ view: SplitSelectionView) throws {
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown,
                                                     location: NSPoint(x: 1, y: 1),
                                                     modifierFlags: [],
                                                     timestamp: 0,
                                                     windowNumber: 0,
                                                     context: nil,
                                                     eventNumber: 0,
                                                     clickCount: 1,
                                                     pressure: 1))
        view.mouseDown(with: event)
    }

    // The half chosen in a move mode for a point of a fresh view of the given size.
    private func halfChosen(at point: NSPoint,
                            width: CGFloat = 100,
                            height: CGFloat = 100,
                            mode: SplitSelectionViewMode = .targetMove) -> SplitSessionHalf {
        let view = makeView(mode: mode, frame: NSRect(x: 0, y: 0, width: width, height: height))
        view.update(at: point)
        return view.half()
    }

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

    // A whole number of points as a pixel count or coordinate. Every size and rectangle the
    // tests use is in whole points.
    private func pixels(_ value: CGFloat) throws -> Int {
        return try XCTUnwrap(Int(exactly: value))
    }

    // Renders the whole view the way AppKit caches a view's display.
    private func render(_ view: NSView) throws -> NSBitmapImageRep {
        let rep = try makeBitmap(width: try pixels(view.bounds.width), height: try pixels(view.bounds.height))
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }

    // Calls -drawRect: directly with the given dirty rectangle, drawing into a bitmap the size
    // of the view.
    private func draw(_ view: NSView, dirtyRect: NSRect) throws -> NSBitmapImageRep {
        let rep = try makeBitmap(width: try pixels(view.bounds.width), height: try pixels(view.bounds.height))
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        view.draw(dirtyRect)
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    // The pixel whose square covers the point (x, y) of the view, which is not flipped, so y
    // counts up from the bottom while bitmap rows count down from the top.
    private func pixel(_ rep: NSBitmapImageRep, x: Int, y: Int) throws -> NSColor {
        let raw = try XCTUnwrap(rep.colorAt(x: x, y: rep.pixelsHigh - 1 - y))
        return try XCTUnwrap(raw.usingColorSpace(.genericRGB))
    }

    // What a pixel filled with the color looks like in a bitmap of the format the tests use.
    private func reference(_ color: NSColor) throws -> NSColor {
        let rep = try makeBitmap(width: 1, height: 1)
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        color.set()
        NSRect(x: 0, y: 0, width: 1, height: 1).fill()
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        return try pixel(rep, x: 0, y: 0)
    }

    private func isClose(_ a: NSColor, _ b: NSColor) -> Bool {
        let tolerance: CGFloat = 0.02
        return abs(a.redComponent - b.redComponent) <= tolerance &&
            abs(a.greenComponent - b.greenComponent) <= tolerance &&
            abs(a.blueComponent - b.blueComponent) <= tolerance &&
            abs(a.alphaComponent - b.alphaComponent) <= tolerance
    }

    private func assertPixel(_ rep: NSBitmapImageRep,
                             x: Int,
                             y: Int,
                             is expected: NSColor,
                             file: StaticString = #filePath,
                             line: UInt = #line) throws {
        let actual = try pixel(rep, x: x, y: y)
        let want = try reference(expected)
        XCTAssertTrue(isClose(actual, want),
                      "pixel (\(x), \(y)) is \(actual), expected \(want)", file: file, line: line)
    }

    private func assertClear(_ rep: NSBitmapImageRep,
                             x: Int,
                             y: Int,
                             file: StaticString = #filePath,
                             line: UInt = #line) throws {
        let actual = try pixel(rep, x: x, y: y)
        XCTAssertEqual(actual.alphaComponent, 0, accuracy: 0.02,
                       "pixel (\(x), \(y)) is \(actual), expected transparent", file: file, line: line)
    }

    // The number of pixels in the rectangle (in view coordinates) that are not the given color.
    // The message is drawn in white with a black shadow over the fill, so it shows up here.
    private func pixelsUnlike(_ color: NSColor,
                              in rect: NSRect,
                              of rep: NSBitmapImageRep) throws -> Int {
        let want = try reference(color)
        var count = 0
        for y in try pixels(rect.minY)..<pixels(rect.maxY) {
            for x in try pixels(rect.minX)..<pixels(rect.maxX) where !isClose(try pixel(rep, x: x, y: y), want) {
                count += 1
            }
        }
        return count
    }

    // The default colors of the advanced settings. A color that failed to parse would be clear,
    // which no test expects where the view draws.
    private var targetFill: NSColor { NSColor(fromHexString: "#800000") ?? .clear }
    private var sourceFill: NSColor { NSColor(fromHexString: "#008000") ?? .clear }
    private var inspectFill: NSColor { NSColor(calibratedRed: 0, green: 0.5, blue: 0.25, alpha: 1) }

    // MARK: - Creation

    func testInitWithFrameIsATargetMoveViewWithNoHalfAndNoTrackingArea() {
        let view = SplitSelectionView(frame: NSRect(x: 0, y: 0, width: side, height: side))
        XCTAssertEqual(view.mode, .targetMove)
        XCTAssertEqual(view.half(), .noHalf)
        XCTAssertEqual(view.alphaValue, 0.9, accuracy: 0.0001)
        XCTAssertTrue(view.trackingAreas.isEmpty)
    }

    func testInitWithModeKeepsTheModeAndStartsWithNoHalf() {
        for mode in allModes {
            let view = makeView(mode: mode)
            XCTAssertEqual(view.mode, mode)
            XCTAssertEqual(view.half(), .noHalf)
            XCTAssertEqual(view.alphaValue, 0.9, accuracy: 0.0001)
        }
    }

    func testInitWithModeTracksTheWholeViewForEnterExitAndMoves() throws {
        let view = makeView(mode: .targetMove, frame: NSRect(x: 30, y: 40, width: 120, height: 80))
        XCTAssertEqual(view.trackingAreas.count, 1)
        let area = try XCTUnwrap(view.trackingAreas.first)
        XCTAssertEqual(area.rect, NSRect(x: 0, y: 0, width: 120, height: 80))
        XCTAssertEqual(area.options, [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp])
        XCTAssertTrue(area.owner as AnyObject === view)
        XCTAssertNil(area.userInfo)
    }

    func testSetFrameSizeReplacesTheTrackingAreaWithOneOfTheNewSize() throws {
        let view = makeView(mode: .targetMove)
        let old = try XCTUnwrap(view.trackingAreas.first)
        view.setFrameSize(NSSize(width: 300, height: 50))
        XCTAssertEqual(view.frame.size, NSSize(width: 300, height: 50))
        XCTAssertEqual(view.trackingAreas.count, 1)
        let area = try XCTUnwrap(view.trackingAreas.first)
        XCTAssertFalse(area === old)
        XCTAssertEqual(area.rect, NSRect(x: 0, y: 0, width: 300, height: 50))
        XCTAssertEqual(area.options, [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp])
    }

    func testSetFrameSizeOfAViewWithoutATrackingAreaAddsNone() {
        let view = SplitSelectionView(frame: NSRect(x: 0, y: 0, width: side, height: side))
        view.setFrameSize(NSSize(width: 300, height: 50))
        XCTAssertEqual(view.frame.size, NSSize(width: 300, height: 50))
        XCTAssertTrue(view.trackingAreas.isEmpty)
    }

    func testAcceptsFirstMouse() {
        XCTAssertTrue(makeView(mode: .targetMove).acceptsFirstMouse(for: nil))
    }

    // MARK: - Choosing a half

    func testAPointNearAnEdgeChoosesThatHalf() {
        XCTAssertEqual(halfChosen(at: NSPoint(x: 10, y: 50)), .westHalf)
        XCTAssertEqual(halfChosen(at: NSPoint(x: 90, y: 50)), .eastHalf)
        XCTAssertEqual(halfChosen(at: NSPoint(x: 50, y: 10)), .southHalf)
        XCTAssertEqual(halfChosen(at: NSPoint(x: 50, y: 90)), .northHalf)
    }

    func testAPointOnAnEdgeChoosesThatHalf() {
        XCTAssertEqual(halfChosen(at: NSPoint(x: 0, y: 50)), .westHalf)
        XCTAssertEqual(halfChosen(at: NSPoint(x: 100, y: 50)), .eastHalf)
        XCTAssertEqual(halfChosen(at: NSPoint(x: 50, y: 0)), .southHalf)
        XCTAssertEqual(halfChosen(at: NSPoint(x: 50, y: 100)), .northHalf)
    }

    func testTheExactMiddleChoosesNothing() {
        XCTAssertEqual(halfChosen(at: NSPoint(x: 50, y: 50)), .noHalf)
        XCTAssertEqual(halfChosen(at: NSPoint(x: 100, y: 25), width: 200, height: 50), .noHalf)
    }

    func testAPointFourTenthsOfTheWayInChoosesNothing() {
        XCTAssertEqual(halfChosen(at: NSPoint(x: 40, y: 50)), .noHalf)
        XCTAssertEqual(halfChosen(at: NSPoint(x: 60, y: 50)), .noHalf)
        XCTAssertEqual(halfChosen(at: NSPoint(x: 50, y: 40)), .noHalf)
        XCTAssertEqual(halfChosen(at: NSPoint(x: 50, y: 60)), .noHalf)
        XCTAssertEqual(halfChosen(at: NSPoint(x: 39, y: 50)), .westHalf)
        XCTAssertEqual(halfChosen(at: NSPoint(x: 61, y: 50)), .eastHalf)
        XCTAssertEqual(halfChosen(at: NSPoint(x: 50, y: 39)), .southHalf)
        XCTAssertEqual(halfChosen(at: NSPoint(x: 50, y: 61)), .northHalf)
    }

    func testAPointEquallyNearAVerticalAndAHorizontalEdgeChoosesTheVerticalOne() {
        XCTAssertEqual(halfChosen(at: NSPoint(x: 10, y: 10)), .westHalf)
        XCTAssertEqual(halfChosen(at: NSPoint(x: 90, y: 90)), .eastHalf)
        XCTAssertEqual(halfChosen(at: NSPoint(x: 10, y: 90)), .westHalf)
        XCTAssertEqual(halfChosen(at: NSPoint(x: 90, y: 10)), .eastHalf)
    }

    // The nearest edge is judged as a fraction of the pane's width or height, not in points.
    func testAWidePaneComparesFractionsOfItsSides() {
        // 30 of 200 points is 0.15 of the width; 20 of 100 points is 0.2 of the height.
        XCTAssertEqual(halfChosen(at: NSPoint(x: 30, y: 20), width: 200, height: 100), .westHalf)
        // 50 of 200 is 0.25; 15 of 100 is 0.15.
        XCTAssertEqual(halfChosen(at: NSPoint(x: 50, y: 15), width: 200, height: 100), .southHalf)
        XCTAssertEqual(halfChosen(at: NSPoint(x: 170, y: 80), width: 200, height: 100), .eastHalf)
        XCTAssertEqual(halfChosen(at: NSPoint(x: 150, y: 85), width: 200, height: 100), .northHalf)
    }

    func testATallPaneComparesFractionsOfItsSides() {
        XCTAssertEqual(halfChosen(at: NSPoint(x: 20, y: 30), width: 100, height: 200), .southHalf)
        XCTAssertEqual(halfChosen(at: NSPoint(x: 15, y: 50), width: 100, height: 200), .westHalf)
    }

    func testSourceMoveChoosesHalvesAsTargetMoveDoes() {
        XCTAssertEqual(halfChosen(at: NSPoint(x: 10, y: 50), mode: .sourceMove), .westHalf)
        XCTAssertEqual(halfChosen(at: NSPoint(x: 50, y: 90), mode: .sourceMove), .northHalf)
        XCTAssertEqual(halfChosen(at: NSPoint(x: 50, y: 50), mode: .sourceMove), .noHalf)
    }

    func testTheOtherModesChooseTheWholePaneAnywhere() {
        for mode in [SplitSelectionViewMode.targetSwap, .sourceSwap, .inspect, .select] {
            XCTAssertEqual(halfChosen(at: NSPoint(x: 50, y: 50), mode: mode), .fullPane)
            XCTAssertEqual(halfChosen(at: NSPoint(x: 1, y: 1), mode: mode), .fullPane)
            XCTAssertEqual(halfChosen(at: NSPoint(x: 500, y: -20), mode: mode), .fullPane)
        }
    }

    // Near a diagonal the chosen half changes only once the new edge is nearer by a margin of
    // 5% of the pane's shorter side, and at least 8 points.
    func testTheChosenHalfStaysUntilAnotherEdgeIsNearerByAtLeastEightPoints() {
        let view = makeView(mode: .targetMove)
        view.update(at: NSPoint(x: 10, y: 50))
        XCTAssertEqual(view.half(), .westHalf)
        // The bottom edge is nearer, 13 points against 20, but not by 8 points.
        view.update(at: NSPoint(x: 20, y: 13))
        XCTAssertEqual(view.half(), .westHalf)
        // 11 points against 20 is nearer by more than 8.
        view.update(at: NSPoint(x: 20, y: 11))
        XCTAssertEqual(view.half(), .southHalf)
    }

    func testTheMarginGrowsWithThePane() {
        let view = makeView(mode: .targetMove, frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        view.update(at: NSPoint(x: 10, y: 200))
        XCTAssertEqual(view.half(), .westHalf)
        // The margin is 20 points here: 31 points against 50 is not enough.
        view.update(at: NSPoint(x: 50, y: 31))
        XCTAssertEqual(view.half(), .westHalf)
        view.update(at: NSPoint(x: 50, y: 29))
        XCTAssertEqual(view.half(), .southHalf)
    }

    func testTheMarginIsMeasuredFromTheChosenHalfsOwnEdge() {
        let view = makeView(mode: .targetMove)
        view.update(at: NSPoint(x: 50, y: 90))
        XCTAssertEqual(view.half(), .northHalf)
        // Ten points from the top against 3 from the right: nearer by 7, under the margin.
        view.update(at: NSPoint(x: 97, y: 90))
        XCTAssertEqual(view.half(), .northHalf)
        view.update(at: NSPoint(x: 99, y: 88))
        XCTAssertEqual(view.half(), .eastHalf)
        // The right edge is still the nearest, so the east half stays.
        view.update(at: NSPoint(x: 99, y: 95))
        XCTAssertEqual(view.half(), .eastHalf)
        view.update(at: NSPoint(x: 80, y: 99))
        XCTAssertEqual(view.half(), .northHalf)
    }

    func testMovingToTheMiddleKeepsTheChosenHalf() {
        let view = makeView(mode: .targetMove)
        view.update(at: NSPoint(x: 10, y: 50))
        view.update(at: NSPoint(x: 50, y: 50))
        XCTAssertEqual(view.half(), .westHalf)
    }

    func testChangingTheHalfAsksForDisplay() {
        let view = makeCountingView(mode: .targetMove)
        // Making and setting up the view asks for display too; only later requests count.
        let start = view.displayRequests
        view.update(at: NSPoint(x: 10, y: 50))
        XCTAssertEqual(view.displayRequests, start + 1)
    }

    func testTheSameHalfAgainDoesNotAskForDisplay() {
        let view = makeCountingView(mode: .targetMove)
        // Making and setting up the view asks for display too; only later requests count.
        let start = view.displayRequests
        view.update(at: NSPoint(x: 10, y: 50))
        view.update(at: NSPoint(x: 5, y: 40))
        XCTAssertEqual(view.half(), .westHalf)
        XCTAssertEqual(view.displayRequests, start + 1)
    }

    func testTheWholePaneAsksForDisplayEveryTime() {
        let view = makeCountingView(mode: .targetSwap)
        // Making and setting up the view asks for display too; only later requests count.
        let start = view.displayRequests
        view.update(at: NSPoint(x: 10, y: 50))
        view.update(at: NSPoint(x: 10, y: 50))
        XCTAssertEqual(view.displayRequests, start + 2)
    }

    // MARK: - Mouse events

    func testMouseMovedChoosesTheHalfUnderThePointer() throws {
        let view = makeView(mode: .targetMove)
        try move(view, to: NSPoint(x: 50, y: 92))
        XCTAssertEqual(view.half(), .northHalf)
        try move(view, to: NSPoint(x: 50, y: 3))
        XCTAssertEqual(view.half(), .southHalf)
    }

    func testMouseEnteredChoosesTheHalfUnderThePointer() throws {
        let view = makeView(mode: .targetMove)
        view.mouseEntered(with: try enterExitEvent(.mouseEntered, at: NSPoint(x: 95, y: 50)))
        XCTAssertEqual(view.half(), .eastHalf)
    }

    func testMouseExitedClearsTheHalf() throws {
        let view = makeCountingView(mode: .targetSwap)
        // Making and setting up the view asks for display too; only later requests count.
        let start = view.displayRequests
        view.update(at: NSPoint(x: 10, y: 50))
        XCTAssertEqual(view.half(), .fullPane)
        view.mouseExited(with: try enterExitEvent(.mouseExited, at: NSPoint(x: 200, y: 50)))
        XCTAssertEqual(view.half(), .noHalf)
        XCTAssertEqual(view.displayRequests, start + 2)
    }

    // A pane under a floating pane gets the pointer's moves although the float is on top; there
    // the float is the target, so the pane under it chooses nothing.
    func testAPointUnderAFloatingPaneChoosesNothing() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
                              styleMask: .borderless,
                              backing: .buffered,
                              defer: true)
        window.isReleasedWhenClosed = false
        defer {
            window.close()
        }
        let contentView = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        window.contentView = contentView
        let picker = makeCountingView(mode: .targetSwap, frame: contentView.bounds)
        contentView.addSubview(picker)
        let float = iTermFloatingPaneView(outlineFrame: NSRect(x: 150, y: 50, width: 120, height: 100),
                                          splitView: PTYSplitView(frame: .zero))
        contentView.addSubview(float)
        let overFloat = NSPoint(x: 210, y: 100)
        let elsewhere = NSPoint(x: 50, y: 100)

        try move(picker, to: overFloat)
        XCTAssertEqual(picker.half(), .noHalf)
        try move(picker, to: elsewhere)
        XCTAssertEqual(picker.half(), .fullPane)
        let requests = picker.displayRequests
        try move(picker, to: overFloat)
        XCTAssertEqual(picker.half(), .noHalf)
        XCTAssertEqual(picker.displayRequests, requests + 1)
        // Moving again over the float, with no half chosen, asks for nothing.
        try move(picker, to: overFloat)
        XCTAssertEqual(picker.displayRequests, requests + 1)

        // A picker inside the float itself is the target there.
        let inner = makeView(mode: .targetSwap, frame: float.bounds)
        float.addSubview(inner)
        try move(inner, to: overFloat)
        XCTAssertEqual(inner.half(), .fullPane)
    }

    func testAClickTellsTheDelegateTheSessionAndTheChosenHalf() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        let delegate = RecordingSplitSelectionDelegate()
        let view = makeView(mode: .targetMove, session: session, delegate: delegate)
        view.update(at: NSPoint(x: 10, y: 50))
        try click(view)
        XCTAssertEqual(delegate.halves, [.westHalf])
        XCTAssertEqual(delegate.sessions.count, 1)
        XCTAssertTrue(delegate.sessions.first ?? nil === session)
    }

    // Clicking where no half is chosen, or in a source pane, still reports, with no half: the
    // delegate takes that as a cancel.
    func testAClickWithNoHalfChosenTellsTheDelegateNoHalf() throws {
        let delegate = RecordingSplitSelectionDelegate()
        let view = makeView(mode: .sourceMove, delegate: delegate)
        try click(view)
        view.update(at: NSPoint(x: 50, y: 50))
        try click(view)
        XCTAssertEqual(delegate.halves, [.noHalf, .noHalf])
        XCTAssertEqual(delegate.sessions.count, 2)
        XCTAssertNil(delegate.sessions[0])
    }

    func testAClickInAWholePaneModeReportsTheWholePane() throws {
        let delegate = RecordingSplitSelectionDelegate()
        let view = makeView(mode: .inspect, delegate: delegate)
        view.update(at: NSPoint(x: 70, y: 70))
        try click(view)
        XCTAssertEqual(delegate.halves, [.fullPane])
    }

    // The view keeps its delegate alive: the delegate it was given still hears the click after
    // every other reference to it is gone.
    func testTheViewKeepsItsDelegate() throws {
        weak var weakDelegate: RecordingSplitSelectionDelegate?
        var view: SplitSelectionView?
        autoreleasepool {
            let delegate = RecordingSplitSelectionDelegate()
            weakDelegate = delegate
            view = makeView(mode: .targetSwap, delegate: delegate)
        }
        let delegate = try XCTUnwrap(weakDelegate)
        view?.update(at: NSPoint(x: 1, y: 1))
        try click(try XCTUnwrap(view))
        XCTAssertEqual(delegate.halves, [.fullPane])
    }

    // MARK: - Drawing

    func testTargetMoveDrawsNothingWithNoHalf() throws {
        let rep = try render(makeView(mode: .targetMove, delegate: RecordingSplitSelectionDelegate()))
        for y in stride(from: 0, to: 100, by: 7) {
            for x in stride(from: 0, to: 100, by: 7) {
                try assertClear(rep, x: x, y: y)
            }
        }
    }

    func testTargetMoveFillsTheWestHalfWithBorders() throws {
        let view = makeView(mode: .targetMove)
        view.update(at: NSPoint(x: 10, y: 50))
        let rep = try render(view)
        try assertPixel(rep, x: 25, y: 30, is: targetFill)
        try assertPixel(rep, x: 0, y: 30, is: .white)
        try assertPixel(rep, x: 1, y: 30, is: .black)
        try assertPixel(rep, x: 49, y: 30, is: .white)
        try assertPixel(rep, x: 48, y: 30, is: .black)
        try assertPixel(rep, x: 25, y: 99, is: .white)
        try assertPixel(rep, x: 25, y: 0, is: .white)
        try assertClear(rep, x: 50, y: 30)
        try assertClear(rep, x: 75, y: 30)
    }

    func testTargetMoveFillsTheEastHalf() throws {
        let view = makeView(mode: .targetMove)
        view.update(at: NSPoint(x: 90, y: 50))
        let rep = try render(view)
        try assertPixel(rep, x: 75, y: 30, is: targetFill)
        try assertPixel(rep, x: 50, y: 30, is: .white)
        try assertPixel(rep, x: 51, y: 30, is: .black)
        try assertClear(rep, x: 25, y: 30)
    }

    func testTargetMoveFillsTheSouthHalf() throws {
        let view = makeView(mode: .targetMove)
        view.update(at: NSPoint(x: 50, y: 10))
        let rep = try render(view)
        try assertPixel(rep, x: 30, y: 25, is: targetFill)
        try assertPixel(rep, x: 30, y: 49, is: .white)
        try assertPixel(rep, x: 30, y: 48, is: .black)
        try assertClear(rep, x: 30, y: 75)
    }

    func testTargetMoveFillsTheNorthHalf() throws {
        let view = makeView(mode: .targetMove)
        view.update(at: NSPoint(x: 50, y: 90))
        let rep = try render(view)
        try assertPixel(rep, x: 30, y: 60, is: targetFill)
        try assertPixel(rep, x: 30, y: 50, is: .white)
        try assertPixel(rep, x: 30, y: 51, is: .black)
        try assertClear(rep, x: 30, y: 25)
    }

    func testTargetSwapFillsTheWholePane() throws {
        let view = makeView(mode: .targetSwap)
        view.update(at: NSPoint(x: 50, y: 50))
        let rep = try render(view)
        try assertPixel(rep, x: 30, y: 30, is: targetFill)
        try assertPixel(rep, x: 70, y: 20, is: targetFill)
        try assertPixel(rep, x: 0, y: 50, is: .white)
        try assertPixel(rep, x: 1, y: 50, is: .black)
        try assertPixel(rep, x: 99, y: 50, is: .white)
        try assertPixel(rep, x: 98, y: 50, is: .black)
    }

    // The highlighted half is computed from the view's frame, not its bounds, so a view whose
    // frame is not at its superview's origin draws it offset by that origin.
    func testTargetHighlightIsPlacedByTheFrame() throws {
        let view = makeView(mode: .targetMove, frame: NSRect(x: 20, y: 0, width: 100, height: 100))
        view.update(at: NSPoint(x: 10, y: 50))
        XCTAssertEqual(view.half(), .westHalf)
        let rep = try render(view)
        try assertClear(rep, x: 10, y: 30)
        try assertPixel(rep, x: 20, y: 30, is: .white)
        try assertPixel(rep, x: 40, y: 30, is: targetFill)
        try assertPixel(rep, x: 60, y: 30, is: targetFill)
        try assertClear(rep, x: 80, y: 30)
    }

    // The message goes in the highlighted half only when the view has a delegate.
    func testTargetMessageIsDrawnOnlyWithADelegate() throws {
        let interior = NSRect(x: 2, y: 2, width: 46, height: 96)

        let withoutDelegate = makeView(mode: .targetMove)
        withoutDelegate.update(at: NSPoint(x: 10, y: 50))
        XCTAssertEqual(try pixelsUnlike(targetFill, in: interior, of: try render(withoutDelegate)), 0)

        let withDelegate = makeView(mode: .targetMove, delegate: RecordingSplitSelectionDelegate())
        withDelegate.update(at: NSPoint(x: 10, y: 50))
        let rep = try render(withDelegate)
        // The message starts two thirds of the way up the highlighted half.
        XCTAssertGreaterThan(try pixelsUnlike(targetFill,
                                              in: NSRect(x: 2, y: 67, width: 46, height: 31),
                                              of: rep), 0)
        XCTAssertEqual(try pixelsUnlike(targetFill, in: NSRect(x: 2, y: 2, width: 46, height: 55), of: rep), 0)
    }

    func testTargetSwapShowsItsMessageInTheWholePaneWithADelegate() throws {
        let view = makeView(mode: .targetSwap, delegate: RecordingSplitSelectionDelegate())
        view.update(at: NSPoint(x: 10, y: 50))
        let rep = try render(view)
        XCTAssertGreaterThan(try pixelsUnlike(targetFill, in: NSRect(x: 2, y: 67, width: 96, height: 31), of: rep), 0)
        XCTAssertEqual(try pixelsUnlike(targetFill, in: NSRect(x: 2, y: 2, width: 96, height: 55), of: rep), 0)
    }

    func testSourceModesFillTheDirtyRectAndFrameTheViewWithAMessage() throws {
        for mode in [SplitSelectionViewMode.sourceMove, .sourceSwap] {
            let rep = try render(makeView(mode: mode))
            try assertPixel(rep, x: 50, y: 10, is: sourceFill)
            try assertPixel(rep, x: 0, y: 50, is: .white)
            try assertPixel(rep, x: 1, y: 50, is: .black)
            try assertPixel(rep, x: 99, y: 50, is: .white)
            try assertPixel(rep, x: 50, y: 98, is: .black)
            XCTAssertGreaterThan(try pixelsUnlike(sourceFill,
                                                  in: NSRect(x: 2, y: 67, width: 96, height: 31),
                                                  of: rep), 0)
            XCTAssertEqual(try pixelsUnlike(sourceFill, in: NSRect(x: 2, y: 2, width: 96, height: 55), of: rep), 0)
        }
    }

    func testSourceFillCoversOnlyTheDirtyRect() throws {
        let view = makeView(mode: .sourceMove)
        let rep = try draw(view, dirtyRect: NSRect(x: 0, y: 0, width: 50, height: 100))
        try assertPixel(rep, x: 25, y: 10, is: sourceFill)
        try assertClear(rep, x: 75, y: 10)
        // The borders are drawn around the whole view whatever the dirty rect.
        try assertPixel(rep, x: 99, y: 50, is: .white)
    }

    func testSourceBorderIsPlacedByTheFrame() throws {
        let view = makeView(mode: .sourceMove, frame: NSRect(x: 20, y: 0, width: 100, height: 100))
        let rep = try render(view)
        try assertPixel(rep, x: 0, y: 30, is: sourceFill)
        try assertPixel(rep, x: 20, y: 30, is: .white)
        try assertPixel(rep, x: 21, y: 30, is: .black)
    }

    func testSourceMoveAndSourceSwapShowDifferentMessages() throws {
        let moveRep = try render(makeView(mode: .sourceMove))
        let swapRep = try render(makeView(mode: .sourceSwap))
        var differences = 0
        for y in 60..<100 {
            for x in 0..<100
            where !isClose(try pixel(moveRep, x: x, y: y), try pixel(swapRep, x: x, y: y)) {
                differences += 1
            }
        }
        XCTAssertGreaterThan(differences, 0)
    }

    func testInspectAndSelectFillTheDirtyRectWithAMessageAndNoBorder() throws {
        for mode in [SplitSelectionViewMode.inspect, .select] {
            let rep = try render(makeView(mode: mode))
            try assertPixel(rep, x: 50, y: 10, is: inspectFill)
            try assertPixel(rep, x: 0, y: 50, is: inspectFill)
            try assertPixel(rep, x: 99, y: 10, is: inspectFill)
            XCTAssertGreaterThan(try pixelsUnlike(inspectFill,
                                                  in: NSRect(x: 0, y: 67, width: 100, height: 33),
                                                  of: rep), 0)
            XCTAssertEqual(try pixelsUnlike(inspectFill, in: NSRect(x: 0, y: 0, width: 100, height: 57), of: rep), 0)
        }
    }

    func testInspectFillCoversOnlyTheDirtyRect() throws {
        let view = makeView(mode: .select)
        let rep = try draw(view, dirtyRect: NSRect(x: 50, y: 0, width: 50, height: 100))
        try assertClear(rep, x: 25, y: 10)
        try assertPixel(rep, x: 75, y: 10, is: inspectFill)
    }

    func testInspectAndSelectShowDifferentMessages() throws {
        let inspectRep = try render(makeView(mode: .inspect))
        let selectRep = try render(makeView(mode: .select))
        var differences = 0
        for y in 60..<100 {
            for x in 0..<100 where !isClose(try pixel(inspectRep, x: x, y: y), try pixel(selectRep, x: x, y: y)) {
                differences += 1
            }
        }
        XCTAssertGreaterThan(differences, 0)
    }
}
