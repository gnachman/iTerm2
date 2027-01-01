//
//  ThreeFingerTapGestureRecognizerTests.swift
//  ModernTests
//
//  Characterization tests for ThreeFingerTapGestureRecognizer, which turns a sequence of
//  trackpad touch events into a "three-finger tap" and reports it to a target view by selector.
//

import AppKit
import XCTest
@testable import iTerm2SharedARC

// A touch event whose touches are described by how many fingers are in each phase. AppKit cannot
// build a real touch event, so the recognizer's only question of an event, how many of its touches
// match a phase mask in a view, is answered from these counts. Each question is recorded so that a
// test can check which phases and which view the recognizer asked about.
private final class FakeTouchEvent: NSEvent {
    struct Query: Equatable {
        var phase: NSTouch.Phase
        var view: NSView?

        static func == (lhs: Query, rhs: Query) -> Bool {
            return lhs.phase == rhs.phase && lhs.view === rhs.view
        }
    }

    private let fingers: [(phase: NSTouch.Phase, count: Int)]
    private(set) var queries: [Query] = []

    init(began: Int = 0, moved: Int = 0, stationary: Int = 0, ended: Int = 0, cancelled: Int = 0) {
        fingers = [(.began, began), (.moved, moved), (.stationary, stationary), (.ended, ended),
                   (.cancelled, cancelled)]
        super.init()
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) is not used by these tests")
    }

    override func touches(matching phase: NSTouch.Phase, in view: NSView?) -> Set<NSTouch> {
        queries.append(Query(phase: phase, view: view))
        let count = fingers.filter { phase.contains($0.phase) }.map(\.count).reduce(0, +)
        return Set((0..<count).map { _ in DistinctTouch() })
    }
}

// A touch that is equal only to itself, so that a set holds one member for each touch created.
// It has no state of its own, so the sendability NSTouch declares holds for it too.
private final class DistinctTouch: NSTouch, @unchecked Sendable {
    override var hash: Int {
        return ObjectIdentifier(self).hashValue
    }

    override func isEqual(_ object: Any?) -> Bool {
        return (object as AnyObject?) === self
    }
}

// The view the recognizer reports taps to. It records the event passed with each report.
private final class TapTarget: NSView {
    private(set) var reportedEvents: [NSEvent] = []

    @objc(reportTap:)
    func reportTap(_ event: NSEvent) {
        reportedEvents.append(event)
    }
}

final class ThreeFingerTapGestureRecognizerTests: XCTestCase {
    private var target: TapTarget!
    private var recognizer: ThreeFingerTapGestureRecognizer!
    // A left mouse event, passed to the mouse methods, which do not look at their event.
    private var click: NSEvent!

    override func setUpWithError() throws {
        try super.setUpWithError()
        click = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown,
                                                 location: .zero,
                                                 modifierFlags: [],
                                                 timestamp: 0,
                                                 windowNumber: 0,
                                                 context: nil,
                                                 eventNumber: 0,
                                                 clickCount: 1,
                                                 pressure: 1))
        target = TapTarget(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        recognizer = ThreeFingerTapGestureRecognizer(target: target,
                                                     selector: #selector(TapTarget.reportTap(_:)))
    }

    override func tearDown() {
        // The recognizer does not retain its target, so it is disconnected before the target goes.
        recognizer?.disconnectTarget()
        recognizer = nil
        target = nil
        click = nil
        super.tearDown()
    }

    // MARK: - Helpers

    // Three fingers land together and lift together. Returns the event of the lift.
    @discardableResult
    private func tapWithThreeFingers() -> FakeTouchEvent {
        recognizer.touchesBegan(with: FakeTouchEvent(began: 3))
        let lift = FakeTouchEvent(ended: 3)
        recognizer.touchesEnded(with: lift)
        return lift
    }

    // The recognizer keeps the time of the first touch of a gesture, in seconds since the
    // reference date, in a private stored variable. A test that needs a gesture to look older than
    // it is moves that time back. The variable is found by name through the Objective-C runtime,
    // which lists the stored variables of an Objective-C class and of a Swift subclass of NSObject
    // alike; either spelling of the name is accepted.
    private func setFirstTouchTime(_ value: TimeInterval) throws {
        let cls: AnyClass = ThreeFingerTapGestureRecognizer.self
        // SWIFT-MIGRATION-UNSAFE(system): no Swift API looks up another class's private stored variable; the Objective-C runtime's lookup is the only way to reach it from a test.
        let ivar = try XCTUnwrap(class_getInstanceVariable(cls, "firstTouchTime_") ??
                                 class_getInstanceVariable(cls, "firstTouchTime"))
        // SWIFT-MIGRATION-UNSAFE(system): the variable is a plain double with no accessor, so it is written at the offset the Objective-C runtime reports for it.
        let base = Unmanaged.passUnretained(recognizer).toOpaque()
        base.storeBytes(of: value, toByteOffset: ivar_getOffset(ivar), as: TimeInterval.self)
    }

    // MARK: - initWithTarget:selector:

    // A three-finger tap performs the selector on the target, passing the event of the last lift.
    func testInitTargetAndSelectorReceiveTheLastLiftEvent() {
        let lift = tapWithThreeFingers()
        XCTAssertEqual(target.reportedEvents.count, 1)
        XCTAssertTrue(target.reportedEvents.first === lift)
    }

    // MARK: - touchesBeganWithEvent:

    // A landing counts the touches that began or stay put, in the target view.
    func testTouchesBeganCountsBeganAndStationaryTouchesInTheTargetView() {
        let event = FakeTouchEvent(began: 1, stationary: 2)
        recognizer.touchesBegan(with: event)
        XCTAssertEqual(event.queries, [.init(phase: [.began, .stationary], view: target)])
    }

    // Fingers that land one at a time still make a tap once three are down.
    func testTouchesBeganFingersLandingOneAtATimeMakeATap() {
        recognizer.touchesBegan(with: FakeTouchEvent(began: 1))
        recognizer.touchesBegan(with: FakeTouchEvent(began: 1, stationary: 1))
        recognizer.touchesBegan(with: FakeTouchEvent(began: 1, stationary: 2))
        recognizer.touchesEnded(with: FakeTouchEvent(ended: 3))
        XCTAssertEqual(target.reportedEvents.count, 1)
    }

    // Two fingers are never a three-finger tap.
    func testTouchesBeganTwoFingersAreNotATap() {
        recognizer.touchesBegan(with: FakeTouchEvent(began: 2))
        recognizer.touchesEnded(with: FakeTouchEvent(ended: 2))
        XCTAssertEqual(target.reportedEvents.count, 0)
    }

    // A fourth finger at any point rules the gesture out, even after it lifts again.
    func testTouchesBeganMoreThanThreeFingersCancelTheTap() {
        recognizer.touchesBegan(with: FakeTouchEvent(began: 3))
        recognizer.touchesBegan(with: FakeTouchEvent(began: 1, stationary: 3))
        recognizer.touchesEnded(with: FakeTouchEvent(ended: 4))
        XCTAssertEqual(target.reportedEvents.count, 0)
    }

    // Three fingers, then one lifts, then a landing with fewer than three down: the count went
    // down and up again, which a tap never does.
    func testTouchesBeganCountFallingAndRisingCancelsTheTap() {
        recognizer.touchesBegan(with: FakeTouchEvent(began: 3))
        recognizer.touchesEnded(with: FakeTouchEvent(stationary: 1, ended: 2))
        recognizer.touchesBegan(with: FakeTouchEvent(began: 1, stationary: 1))
        recognizer.touchesEnded(with: FakeTouchEvent(ended: 2))
        XCTAssertEqual(target.reportedEvents.count, 0)
    }

    // A landing clears the "just tapped" flag that the mouse methods report.
    func testTouchesBeganClearsTheFiredFlag() {
        tapWithThreeFingers()
        recognizer.touchesBegan(with: FakeTouchEvent(began: 1))
        XCTAssertFalse(recognizer.mouseUp(click))
    }

    // The first landing of a gesture forgets that the previous gesture moved.
    func testTouchesBeganFirstLandingForgetsAnEarlierMove() {
        recognizer.touchesBegan(with: FakeTouchEvent(began: 3))
        recognizer.touchesMoved(with: FakeTouchEvent(moved: 3))
        recognizer.touchesEnded(with: FakeTouchEvent(ended: 3))
        XCTAssertEqual(target.reportedEvents.count, 0)
        tapWithThreeFingers()
        XCTAssertEqual(target.reportedEvents.count, 1)
    }

    // MARK: - touchesMovedWithEvent:

    // Fingers that slide make no tap.
    func testTouchesMovedPreventsTheTap() {
        recognizer.touchesBegan(with: FakeTouchEvent(began: 3))
        recognizer.touchesMoved(with: FakeTouchEvent(moved: 1, stationary: 2))
        recognizer.touchesEnded(with: FakeTouchEvent(ended: 3))
        XCTAssertEqual(target.reportedEvents.count, 0)
    }

    // MARK: - touchesEndedWithEvent:

    // A lift counts the touches that stay put, in the target view.
    func testTouchesEndedCountsStationaryTouchesInTheTargetView() {
        recognizer.touchesBegan(with: FakeTouchEvent(began: 3))
        let lift = FakeTouchEvent(stationary: 1, ended: 2)
        recognizer.touchesEnded(with: lift)
        XCTAssertEqual(lift.queries, [.init(phase: .stationary, view: target)])
    }

    // The tap is reported only when the last finger lifts, with that lift's event.
    func testTouchesEndedReportsOnlyWhenTheLastFingerLifts() {
        recognizer.touchesBegan(with: FakeTouchEvent(began: 3))
        recognizer.touchesEnded(with: FakeTouchEvent(stationary: 2, ended: 1))
        recognizer.touchesEnded(with: FakeTouchEvent(stationary: 1, ended: 1))
        XCTAssertEqual(target.reportedEvents.count, 0)
        let last = FakeTouchEvent(ended: 1)
        recognizer.touchesEnded(with: last)
        XCTAssertEqual(target.reportedEvents.count, 1)
        XCTAssertTrue(target.reportedEvents.first === last)
    }

    // A reported tap sets the flag that the next mouse up returns.
    func testTouchesEndedTapSetsTheFiredFlag() {
        XCTAssertFalse(recognizer.mouseUp(click))
        tapWithThreeFingers()
        XCTAssertTrue(recognizer.mouseUp(click))
    }

    // A gesture whose first finger landed a second or more before the last lift is too slow to be
    // a tap. The first touch time is moved 1.5 seconds back instead of waiting.
    func testTouchesEndedGestureOfOneSecondOrMoreIsNotATap() throws {
        recognizer.touchesBegan(with: FakeTouchEvent(began: 3))
        try setFirstTouchTime(Date.timeIntervalSinceReferenceDate - 1.5)
        recognizer.touchesEnded(with: FakeTouchEvent(ended: 3))
        XCTAssertEqual(target.reportedEvents.count, 0)
        XCTAssertFalse(recognizer.mouseUp(click))
    }

    // A gesture of half a second is still a tap.
    func testTouchesEndedGestureUnderOneSecondIsATap() throws {
        recognizer.touchesBegan(with: FakeTouchEvent(began: 3))
        try setFirstTouchTime(Date.timeIntervalSinceReferenceDate - 0.5)
        recognizer.touchesEnded(with: FakeTouchEvent(ended: 3))
        XCTAssertEqual(target.reportedEvents.count, 1)
    }

    // When fingers lift before three were ever down, the gesture's start is forgotten, so three
    // fingers down later in the same contact do not make a tap: the first touch time is set only
    // by a landing from no fingers.
    func testTouchesEndedLiftBeforeThreeFingersForgetsTheStart() {
        recognizer.touchesBegan(with: FakeTouchEvent(began: 2))
        recognizer.touchesEnded(with: FakeTouchEvent(stationary: 1, ended: 1))
        recognizer.touchesBegan(with: FakeTouchEvent(began: 2, stationary: 1))
        recognizer.touchesEnded(with: FakeTouchEvent(ended: 3))
        XCTAssertEqual(target.reportedEvents.count, 0)
    }

    // After a lift of every finger, a new gesture starts from nothing. Were the time of the
    // earlier tap's third finger kept, the next gesture's first landing, with fewer than three
    // fingers, would look like a count that fell and rose, and fingers landing one at a time
    // would never tap again.
    func testTouchesEndedLastLiftLetsTheNextGestureTap() {
        tapWithThreeFingers()
        recognizer.touchesBegan(with: FakeTouchEvent(began: 1))
        recognizer.touchesBegan(with: FakeTouchEvent(began: 1, stationary: 1))
        recognizer.touchesBegan(with: FakeTouchEvent(began: 1, stationary: 2))
        recognizer.touchesEnded(with: FakeTouchEvent(ended: 3))
        XCTAssertEqual(target.reportedEvents.count, 2)
    }

    // MARK: - touchesCancelledWithEvent:

    // A cancelled contact makes no tap when its fingers are later reported lifted.
    func testTouchesCancelledForgetsTheGesture() {
        recognizer.touchesBegan(with: FakeTouchEvent(began: 3))
        recognizer.touchesCancelled(with: FakeTouchEvent(cancelled: 3))
        recognizer.touchesEnded(with: FakeTouchEvent(ended: 3))
        XCTAssertEqual(target.reportedEvents.count, 0)
    }

    // MARK: - mouseDown:

    // Mouse down reports whether a tap was just made, and leaves the flag set.
    func testMouseDownReportsTheFiredFlagWithoutClearingIt() {
        XCTAssertFalse(recognizer.mouseDown(click))
        tapWithThreeFingers()
        XCTAssertTrue(recognizer.mouseDown(click))
        XCTAssertTrue(recognizer.mouseDown(click))
    }

    // A click during the gesture rules out a tap.
    func testMouseDownCancelsATapInProgress() {
        recognizer.touchesBegan(with: FakeTouchEvent(began: 3))
        _ = recognizer.mouseDown(click)
        recognizer.touchesEnded(with: FakeTouchEvent(ended: 3))
        XCTAssertEqual(target.reportedEvents.count, 0)
    }

    // MARK: - mouseUp:

    // Mouse up reports whether a tap was just made and clears the flag.
    func testMouseUpReportsAndClearsTheFiredFlag() {
        tapWithThreeFingers()
        XCTAssertTrue(recognizer.mouseUp(click))
        XCTAssertFalse(recognizer.mouseUp(click))
        XCTAssertFalse(recognizer.mouseDown(click))
    }

    func testMouseUpCancelsATapInProgress() {
        recognizer.touchesBegan(with: FakeTouchEvent(began: 3))
        _ = recognizer.mouseUp(click)
        recognizer.touchesEnded(with: FakeTouchEvent(ended: 3))
        XCTAssertEqual(target.reportedEvents.count, 0)
    }

    // MARK: - rightMouseDown:

    func testRightMouseDownReportsTheFiredFlagWithoutClearingIt() {
        XCTAssertFalse(recognizer.rightMouseDown(click))
        tapWithThreeFingers()
        XCTAssertTrue(recognizer.rightMouseDown(click))
        XCTAssertTrue(recognizer.rightMouseDown(click))
    }

    func testRightMouseDownCancelsATapInProgress() {
        recognizer.touchesBegan(with: FakeTouchEvent(began: 3))
        _ = recognizer.rightMouseDown(click)
        recognizer.touchesEnded(with: FakeTouchEvent(ended: 3))
        XCTAssertEqual(target.reportedEvents.count, 0)
    }

    // MARK: - rightMouseUp:

    func testRightMouseUpReportsAndClearsTheFiredFlag() {
        tapWithThreeFingers()
        XCTAssertTrue(recognizer.rightMouseUp(click))
        XCTAssertFalse(recognizer.rightMouseUp(click))
        XCTAssertFalse(recognizer.rightMouseDown(click))
    }

    func testRightMouseUpCancelsATapInProgress() {
        recognizer.touchesBegan(with: FakeTouchEvent(began: 3))
        _ = recognizer.rightMouseUp(click)
        recognizer.touchesEnded(with: FakeTouchEvent(ended: 3))
        XCTAssertEqual(target.reportedEvents.count, 0)
    }

    // MARK: - mouseDragged

    func testMouseDraggedCancelsATapInProgress() {
        recognizer.touchesBegan(with: FakeTouchEvent(began: 3))
        recognizer.mouseDragged()
        recognizer.touchesEnded(with: FakeTouchEvent(ended: 3))
        XCTAssertEqual(target.reportedEvents.count, 0)
    }

    // MARK: - scrollWheel

    func testScrollWheelCancelsATapInProgress() {
        recognizer.touchesBegan(with: FakeTouchEvent(began: 3))
        recognizer.scrollWheel()
        recognizer.touchesEnded(with: FakeTouchEvent(ended: 3))
        XCTAssertEqual(target.reportedEvents.count, 0)
    }

    // MARK: - disconnectTarget

    // After disconnecting, a tap reports to nobody and touches are counted in no view, but the tap
    // is still recognized: the next mouse up reports it.
    func testDisconnectTargetStopsReportsToTheTarget() {
        recognizer.disconnectTarget()
        let landing = FakeTouchEvent(began: 3)
        recognizer.touchesBegan(with: landing)
        recognizer.touchesEnded(with: FakeTouchEvent(ended: 3))
        XCTAssertEqual(target.reportedEvents.count, 0)
        XCTAssertEqual(landing.queries, [.init(phase: [.began, .stationary], view: nil)])
        XCTAssertTrue(recognizer.mouseUp(click))
    }

    // The recognizer does not keep its target alive: the view is freed while the recognizer still
    // points at it, without disconnectTarget. A recognizer that kept its view would make a cycle
    // with the view that owns it, since owners disconnect only as they are freed. Nothing is sent
    // to the recognizer afterwards, so the stale pointer is never used.
    func testInitDoesNotRetainTheTarget() {
        weak var weakTarget: TapTarget?
        let other: ThreeFingerTapGestureRecognizer = autoreleasepool {
            let view = TapTarget(frame: .zero)
            weakTarget = view
            let made: ThreeFingerTapGestureRecognizer =
                ThreeFingerTapGestureRecognizer(target: view,
                                                selector: #selector(TapTarget.reportTap(_:)))
            return made
        }
        XCTAssertNil(weakTarget)
        withExtendedLifetime(other) {}
    }
}
