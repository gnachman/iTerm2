//
//  EventMonitorViewTests.swift
//  iTerm2 ModernTests
//
//  EventMonitorView is the strip in the pointer binding edit panel (PointerBindingsEditor.xib)
//  that says “Click or Tap Here to Set Input Fields”. Clicking it with a mouse button other than
//  the left one, clicking with three fingers on a trackpad, or pressing hard on a Force Touch
//  trackpad tells its PointerPrefsController which button or gesture, click count and modifiers
//  to put in the panel. A plain left click cannot be customized, so the strip says so for a
//  second.
//
//  The tests send events to the view through the methods AppKit calls. Touch and pressure events
//  cannot be made with NSEvent's factory methods, so a subclass of NSEvent stands in for them.
//

import XCTest
@testable import iTerm2SharedARC

// Records what the view reports to its controller instead of editing a panel.
private final class RecordingPointerPrefs: PointerPrefsController {
    struct ButtonCall: Equatable {
        var button: Int32
        var clicks: Int32
        var modifiers: Int32
    }

    struct GestureCall: Equatable {
        var gesture: String?
        var modifiers: Int32
    }

    var buttonCalls: [ButtonCall] = []
    var gestureCalls: [GestureCall] = []

    override func setButtonNumber(_ buttonNumber: Int32, clickCount: Int32, modifiers modMask: Int32) {
        buttonCalls.append(ButtonCall(button: buttonNumber, clicks: clickCount, modifiers: modMask))
    }

    override func setGesture(_ gesture: String?, modifiers modMask: Int32) {
        gestureCalls.append(GestureCall(gesture: gesture, modifiers: modMask))
    }
}

// Records every value given to the label, including ones set later by a delayed perform.
private final class RecordingTextField: NSTextField {
    var values: [String] = []

    override var stringValue: String {
        didSet {
            values.append(stringValue)
        }
    }
}

// The view's next responder, which records the mouse events passed on to it.
private final class RecordingSuperview: NSView {
    var received: [String] = []

    override func mouseDown(with event: NSEvent) {
        received.append("mouseDown")
    }

    override func rightMouseDown(with event: NSEvent) {
        received.append("rightMouseDown")
    }

    override func mouseUp(with event: NSEvent) {
        received.append("mouseUp")
    }

    override func rightMouseUp(with event: NSEvent) {
        received.append("rightMouseUp")
    }
}

// A touch or pressure event with chosen values. It answers a touch query with `beganOrStationary`
// touches when asked for touches that began or are resting, with `stationary` touches when asked
// for resting touches only, and with none for any other phase.
private final class FakeEvent: NSEvent {
    var fakeType: NSEvent.EventType = .gesture
    var fakeModifiers: NSEvent.ModifierFlags = []
    var fakeStage = 0
    var beganOrStationary = 0
    var stationary = 0
    var queriedViews: [NSView?] = []

    override var type: NSEvent.EventType {
        fakeType
    }

    override var modifierFlags: NSEvent.ModifierFlags {
        fakeModifiers
    }

    override var stage: Int {
        fakeStage
    }

    override func touches(matching phase: NSTouch.Phase, in view: NSView?) -> Set<NSTouch> {
        queriedViews.append(view)
        let count: Int
        if phase == [.began, .stationary] {
            count = beganOrStationary
        } else if phase == .stationary {
            count = stationary
        } else {
            count = 0
        }
        return Set((0..<count).map { _ in NSTouch() })
    }
}

@MainActor
final class EventMonitorViewTests: XCTestCase {
    private let prompt = "Click or Tap Here to Set Input Fields"
    private let cannotCustomize = "You can't customize that button"
    private let commandShift: NSEvent.ModifierFlags = [.command, .shift]
    private let option: NSEvent.ModifierFlags = [.option]

    private struct Fixture {
        var view: EventMonitorView
        var prefs: RecordingPointerPrefs
        var label: RecordingTextField
        var superview: RecordingSuperview
    }

    // A view set up as the nib sets it up: outlets connected, then awakeFromNib. The view is
    // inside a superview so that events it passes on can be seen.
    private func makeFixture() -> Fixture {
        let superview = RecordingSuperview(frame: NSRect(x: 0, y: 0, width: 400, height: 100))
        let view = EventMonitorView(frame: NSRect(x: 10, y: 10, width: 344, height: 29))
        superview.addSubview(view)
        let prefs = RecordingPointerPrefs()
        let label = RecordingTextField(frame: NSRect(x: 0, y: 0, width: 344, height: 17))
        view.setValue(prefs, forKey: "pointerPrefs_")
        view.setValue(label, forKey: "label_")
        view.awakeFromNib()
        return Fixture(view: view, prefs: prefs, label: label, superview: superview)
    }

    private func mouseEvent(_ type: NSEvent.EventType,
                            clickCount: Int = 1,
                            modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        return try XCTUnwrap(NSEvent.mouseEvent(with: type,
                                                location: NSPoint(x: 5, y: 5),
                                                modifierFlags: modifiers,
                                                timestamp: 0,
                                                windowNumber: 0,
                                                context: nil,
                                                eventNumber: 0,
                                                clickCount: clickCount,
                                                pressure: 1))
    }

    // An other-mouse-down event for a numbered button, which NSEvent's factory cannot choose.
    private func otherMouseDown(button: Int64,
                                clickCount: Int64,
                                flags: CGEventFlags) throws -> NSEvent {
        let cgEvent = try XCTUnwrap(CGEvent(mouseEventSource: nil,
                                            mouseType: .otherMouseDown,
                                            mouseCursorPosition: CGPoint(x: 5, y: 5),
                                            mouseButton: .center))
        cgEvent.setIntegerValueField(.mouseEventButtonNumber, value: button)
        cgEvent.setIntegerValueField(.mouseEventClickState, value: clickCount)
        cgEvent.flags = flags
        return try XCTUnwrap(NSEvent(cgEvent: cgEvent))
    }

    private func touchEvent(beganOrStationary: Int = 0, stationary: Int = 0) -> FakeEvent {
        let event = FakeEvent()
        event.fakeType = .gesture
        event.beganOrStationary = beganOrStationary
        event.stationary = stationary
        return event
    }

    private func pressureEvent(stage: Int, modifiers: NSEvent.ModifierFlags) -> FakeEvent {
        let event = FakeEvent()
        event.fakeType = .pressure
        event.fakeStage = stage
        event.fakeModifiers = modifiers
        return event
    }

    private func modifierMask(_ flags: NSEvent.ModifierFlags) -> Int32 {
        return Int32(truncatingIfNeeded: flags.rawValue)
    }

    // MARK: - The nib

    func testNibInstantiatesTheClassWithItsOutletsConnected() throws {
        let controller = PointerPrefsController()
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 400))
        controller.loadEditor(intoContainer: container)
        let topLevelObjects = try XCTUnwrap(controller.value(forKey: "_topLevelObjects") as? [Any])

        func descendants(_ view: NSView) -> [NSView] {
            return [view] + view.subviews.flatMap(descendants)
        }
        let roots: [NSView] = topLevelObjects.compactMap { object in
            if let window = object as? NSWindow {
                return window.contentView
            }
            return object as? NSView
        }
        let monitors = roots.flatMap(descendants).filter { NSStringFromClass(type(of: $0)) == "EventMonitorView" }
        XCTAssertEqual(monitors.count, 1)
        let monitor = try XCTUnwrap(monitors.first)
        XCTAssertTrue(monitor is EventMonitorView)
        XCTAssertTrue(type(of: monitor) === EventMonitorView.self)

        let label = try XCTUnwrap(monitor.value(forKey: "label_") as? NSTextField)
        XCTAssertEqual(label.stringValue, prompt)
        XCTAssertTrue(label.superview === monitor)
        let prefs = try XCTUnwrap(monitor.value(forKey: "pointerPrefs_") as? PointerPrefsController)
        XCTAssertTrue(prefs === controller)

        // awakeFromNib ran: the view takes trackpad touches, including resting ones.
        XCTAssertEqual(monitor.allowedTouchTypes, .indirect)
        XCTAssertTrue(monitor.wantsRestingTouches)
    }

    // MARK: - awakeFromNib

    func testAwakeFromNibAcceptsIndirectAndRestingTouches() {
        let view = EventMonitorView(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
        view.allowedTouchTypes = .direct
        view.wantsRestingTouches = false
        view.awakeFromNib()
        XCTAssertEqual(view.allowedTouchTypes, .indirect)
        XCTAssertTrue(view.wantsRestingTouches)
    }

    // MARK: - Buttons

    func testRightMouseUpReportsButtonOneWithClickCountAndModifiers() throws {
        let fixture = makeFixture()
        fixture.view.rightMouseUp(with: try mouseEvent(.rightMouseUp, clickCount: 2, modifiers: commandShift))
        XCTAssertEqual(fixture.prefs.buttonCalls,
                       [.init(button: 1, clicks: 2, modifiers: modifierMask(commandShift))])
        XCTAssertEqual(fixture.prefs.gestureCalls, [])
        // The event goes on to the next responder as a mouse down.
        XCTAssertEqual(fixture.superview.received, ["mouseDown"])
    }

    func testOtherMouseDownReportsItsButtonNumberClickCountAndModifiers() throws {
        let fixture = makeFixture()
        let event = try otherMouseDown(button: 4, clickCount: 3, flags: .maskAlternate)
        XCTAssertEqual(event.buttonNumber, 4)
        XCTAssertEqual(event.clickCount, 3)
        fixture.view.otherMouseDown(with: event)
        XCTAssertEqual(fixture.prefs.buttonCalls,
                       [.init(button: 4, clicks: 3, modifiers: modifierMask(event.modifierFlags))])
        XCTAssertTrue(event.modifierFlags.contains(.option))
        XCTAssertEqual(fixture.superview.received, ["mouseDown"])
    }

    func testMouseDownPassesTheEventOn() throws {
        let fixture = makeFixture()
        fixture.view.mouseDown(with: try mouseEvent(.leftMouseDown))
        XCTAssertEqual(fixture.superview.received, ["mouseDown"])
        XCTAssertEqual(fixture.prefs.buttonCalls, [])
        XCTAssertEqual(fixture.prefs.gestureCalls, [])
    }

    func testRightMouseDownPassesTheEventOn() throws {
        let fixture = makeFixture()
        fixture.view.rightMouseDown(with: try mouseEvent(.rightMouseDown))
        XCTAssertEqual(fixture.superview.received, ["rightMouseDown"])
        XCTAssertEqual(fixture.prefs.buttonCalls, [])
    }

    // MARK: - Left click

    func testMouseUpWithoutTouchesSaysTheButtonCannotBeCustomizedThenRestoresThePrompt() throws {
        let fixture = makeFixture()
        fixture.view.mouseUp(with: try mouseEvent(.leftMouseUp))
        XCTAssertEqual(fixture.prefs.gestureCalls, [])
        XCTAssertEqual(fixture.prefs.buttonCalls, [])
        XCTAssertEqual(fixture.label.values, [cannotCustomize])
        XCTAssertEqual(fixture.superview.received, [])

        // A second later the prompt comes back.
        let label = fixture.label
        let restored = expectation(for: NSPredicate { _, _ in label.values.count >= 2 }, evaluatedWith: nil)
        wait(for: [restored], timeout: 30)
        XCTAssertEqual(label.values, [cannotCustomize, prompt])
    }

    // MARK: - Touches

    func testMouseUpWithThreeTouchesReportsAThreeFingerClick() throws {
        let fixture = makeFixture()
        fixture.view.touchesBegan(with: touchEvent(beganOrStationary: 3))
        fixture.view.mouseUp(with: try mouseEvent(.leftMouseUp, modifiers: option))
        XCTAssertEqual(fixture.prefs.gestureCalls,
                       [.init(gesture: kThreeFingerClickGesture, modifiers: modifierMask(option))])
        XCTAssertEqual(fixture.label.values, [])
    }

    func testTouchesBeganCountsTouchesThatBeganOrAreRestingInTheView() throws {
        let fixture = makeFixture()
        let event = touchEvent(beganOrStationary: 3)
        fixture.view.touchesBegan(with: event)
        XCTAssertFalse(event.queriedViews.isEmpty)
        XCTAssertTrue(event.queriedViews.allSatisfy { $0 === fixture.view })
        fixture.view.mouseUp(with: try mouseEvent(.leftMouseUp))
        XCTAssertEqual(fixture.prefs.gestureCalls, [.init(gesture: kThreeFingerClickGesture, modifiers: 0)])
    }

    func testTouchesBeganWithTwoTouchesIsNotAThreeFingerClick() throws {
        let fixture = makeFixture()
        fixture.view.touchesBegan(with: touchEvent(beganOrStationary: 2))
        fixture.view.mouseUp(with: try mouseEvent(.leftMouseUp))
        XCTAssertEqual(fixture.prefs.gestureCalls, [])
        XCTAssertEqual(fixture.label.values, [cannotCustomize])
    }

    func testTouchesEndedRecountsTheRestingTouches() throws {
        let fixture = makeFixture()
        fixture.view.touchesBegan(with: touchEvent(beganOrStationary: 1))
        // One finger lifts while three rest: a three-finger click follows.
        let ended = touchEvent(stationary: 3)
        fixture.view.touchesEnded(with: ended)
        XCTAssertTrue(ended.queriedViews.allSatisfy { $0 === fixture.view })
        fixture.view.mouseUp(with: try mouseEvent(.leftMouseUp))
        XCTAssertEqual(fixture.prefs.gestureCalls, [.init(gesture: kThreeFingerClickGesture, modifiers: 0)])

        // All fingers lift: the next click is a plain one.
        fixture.view.touchesEnded(with: touchEvent(stationary: 0))
        fixture.view.mouseUp(with: try mouseEvent(.leftMouseUp))
        XCTAssertEqual(fixture.prefs.gestureCalls.count, 1)
        XCTAssertEqual(fixture.label.values, [cannotCustomize])
    }

    func testTouchesCancelledForgetsTheTouches() throws {
        let fixture = makeFixture()
        fixture.view.touchesBegan(with: touchEvent(beganOrStationary: 3))
        fixture.view.touchesCancelled(with: touchEvent(beganOrStationary: 3, stationary: 3))
        fixture.view.mouseUp(with: try mouseEvent(.leftMouseUp))
        XCTAssertEqual(fixture.prefs.gestureCalls, [])
        XCTAssertEqual(fixture.label.values, [cannotCustomize])
    }

    // The gesture recognizer performs threeFingerTap: on the view by selector when it sees a
    // three-finger tap.
    func testThreeFingerTapSelectorReportsAThreeFingerClick() throws {
        let fixture = makeFixture()
        let event = try mouseEvent(.leftMouseUp, modifiers: commandShift)
        _ = fixture.view.perform(NSSelectorFromString("threeFingerTap:"), with: event)
        XCTAssertEqual(fixture.prefs.gestureCalls,
                       [.init(gesture: kThreeFingerClickGesture, modifiers: modifierMask(commandShift))])
    }

    // MARK: - Force Touch

    func testPressureAtStageTwoReportsAForceTouchClick() {
        let fixture = makeFixture()
        fixture.view.pressureChange(with: pressureEvent(stage: 1, modifiers: option))
        XCTAssertEqual(fixture.prefs.gestureCalls, [])
        fixture.view.pressureChange(with: pressureEvent(stage: 2, modifiers: option))
        XCTAssertEqual(fixture.prefs.gestureCalls,
                       [.init(gesture: kForceTouchSingleClick, modifiers: modifierMask(option))])
    }

    func testMouseUpAfterAForceTouchDoesNotSayTheButtonCannotBeCustomized() throws {
        let fixture = makeFixture()
        fixture.view.pressureChange(with: pressureEvent(stage: 2, modifiers: []))
        fixture.view.pressureChange(with: pressureEvent(stage: 1, modifiers: []))
        fixture.view.mouseUp(with: try mouseEvent(.leftMouseUp))
        XCTAssertEqual(fixture.label.values, [])

        // The deepest stage is forgotten after the mouse up.
        fixture.view.mouseUp(with: try mouseEvent(.leftMouseUp))
        XCTAssertEqual(fixture.label.values, [cannotCustomize])
    }

    // MARK: - Drawing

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

    // Runs the drawing in a bitmap that starts opaque red, in the light appearance, so that
    // a fill that blends instead of replacing shows.
    private func render(width: Int, height: Int, _ draw: () -> Void) throws -> NSBitmapImageRep {
        let rep = try makeBitmap(width: width, height: height)
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
        let appearance = try XCTUnwrap(NSAppearance(named: .aqua))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        appearance.performAsCurrentDrawingAppearance {
            NSColor.red.set()
            NSRect(x: 0, y: 0, width: width, height: height).fill(using: .copy)
            draw()
        }
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    // What a pixel that the color replaced looks like.
    private func replaced(by color: NSColor) throws -> NSColor {
        let rep = try render(width: 1, height: 1) {
            color.set()
            NSRect(x: 0, y: 0, width: 1, height: 1).fill(using: .copy)
        }
        return try pixel(rep, x: 0, y: 0)
    }

    private func pixel(_ rep: NSBitmapImageRep, x: Int, y: Int) throws -> NSColor {
        let raw = try XCTUnwrap(rep.colorAt(x: x, y: rep.pixelsHigh - 1 - y))
        return try XCTUnwrap(raw.usingColorSpace(.genericRGB))
    }

    private func assertClose(_ actual: NSColor,
                             _ expected: NSColor,
                             _ message: String,
                             file: StaticString = #filePath,
                             line: UInt = #line) {
        let tolerance: CGFloat = 0.02
        let close = abs(actual.redComponent - expected.redComponent) <= tolerance &&
            abs(actual.greenComponent - expected.greenComponent) <= tolerance &&
            abs(actual.blueComponent - expected.blueComponent) <= tolerance &&
            abs(actual.alphaComponent - expected.alphaComponent) <= tolerance
        XCTAssertTrue(close, "\(message): \(actual), expected \(expected)", file: file, line: line)
    }

    func testDrawRectFillsWithTheControlBackgroundAndReplacesTheEdgeWithTheSeparatorColor() throws {
        let view = EventMonitorView(frame: NSRect(x: 0, y: 0, width: 20, height: 10))
        let rep = try render(width: 20, height: 10) {
            view.draw(view.bounds)
        }
        let background = try replaced(by: .controlBackgroundColor)
        let separator = try replaced(by: .separatorColor)
        XCTAssertLessThan(NSColor.separatorColor.usingColorSpace(.genericRGB)?.alphaComponent ?? 1, 1,
                          "The separator color is translucent, so replacing and blending differ")
        assertClose(try pixel(rep, x: 10, y: 5), background, "interior")
        assertClose(try pixel(rep, x: 1, y: 1), background, "just inside the edge")
        assertClose(try pixel(rep, x: 0, y: 5), separator, "left edge")
        assertClose(try pixel(rep, x: 19, y: 5), separator, "right edge")
        assertClose(try pixel(rep, x: 10, y: 0), separator, "bottom edge")
        assertClose(try pixel(rep, x: 10, y: 9), separator, "top edge")
    }

    // MARK: - Teardown

    // The view's gesture recognizer keeps an unretained pointer to the view, which the view
    // clears as it is freed. The recognizer is reached through its instance variable, and the
    // pointer is read as a number so that a pointer left behind is never used as an object.
    private func gestureRecognizer(of view: EventMonitorView) throws -> ThreeFingerTapGestureRecognizer {
        // The storage is named _threeFingerTapGestureRecognizer in an Objective-C implementation
        // and threeFingerTapGestureRecognizer in a Swift one, so the test accepts either name.
        // SWIFT-MIGRATION-UNSAFE(system): no Swift API looks up another class's private instance variable; the Objective-C runtime's lookup is the only way to reach it from a test.
        let underscored = class_getInstanceVariable(EventMonitorView.self, "_threeFingerTapGestureRecognizer")
        // SWIFT-MIGRATION-UNSAFE(system): no Swift API looks up another class's private instance variable; the Objective-C runtime's lookup is the only way to reach it from a test.
        let plain = class_getInstanceVariable(EventMonitorView.self, "threeFingerTapGestureRecognizer")
        let ivar = try XCTUnwrap(underscored ?? plain)
        return try XCTUnwrap(object_getIvar(view, ivar) as? ThreeFingerTapGestureRecognizer)
    }

    private func targetAddress(of recognizer: ThreeFingerTapGestureRecognizer) throws -> UInt {
        // SWIFT-MIGRATION-UNSAFE(system): no Swift API looks up another class's private instance variable; the Objective-C runtime's lookup is the only way to reach it from a test.
        let ivar = try XCTUnwrap(class_getInstanceVariable(ThreeFingerTapGestureRecognizer.self, "target_"))
        // SWIFT-MIGRATION-UNSAFE(system): target_ is an unretained pointer in a class compiled without ARC, so it is read through the Objective-C runtime's offset as a number; reading it as an object would retain a view that may already be freed.
        let base = Unmanaged.passUnretained(recognizer).toOpaque()
        return base.load(fromByteOffset: ivar_getOffset(ivar), as: UInt.self)
    }

    func testFreeingTheViewDisconnectsItsGestureRecognizer() throws {
        var recognizer: ThreeFingerTapGestureRecognizer?
        weak var weakView: EventMonitorView?
        try autoreleasepool {
            let view = EventMonitorView(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
            view.awakeFromNib()
            let found = try gestureRecognizer(of: view)
            XCTAssertEqual(try targetAddress(of: found), UInt(bitPattern: ObjectIdentifier(view)))
            recognizer = found
            weakView = view
        }
        XCTAssertNil(weakView)
        XCTAssertEqual(try targetAddress(of: try XCTUnwrap(recognizer)), 0)
    }
}
