//
//  iTermSwipeTrackerTests.swift
//  ModernTests
//
//  Tests for iTermSwipeTracker, which turns horizontal scroll wheel gestures
//  into swipes between tabs. The tracker decides which gesture starts a swipe,
//  asks its delegate for the state of the new swipe, runs a nested event loop
//  that feeds scroll wheel events to that state while the fingers are down,
//  and then updates the state from a timer while the tabs glide into place.
//
//  Events are real scroll wheel events made from given values, aimed at a
//  window that is never shown. The system setting for swiping, the advanced
//  setting, the event queue, the clock and the timer's schedule are replaced
//  for the length of each test, so nothing depends on this Mac's settings or
//  on how fast it is.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermSwipeTrackerTests: XCTestCase {
    private var environment: SwipeEnvironment!
    private var window: NSWindow!
    private var handler: RecordingSwipeHandler!
    private var delegate: SwipeTrackerTestDelegate!
    private var tracker: iTermSwipeTracker!

    override func setUpWithError() throws {
        try super.setUpWithError()
        environment = try SwipeEnvironment()
        // A window made with defer: false has a window number, which is how an event finds its
        // window, although it is not on screen.
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                          styleMask: [.titled],
                          backing: .buffered,
                          defer: false)
        window.isReleasedWhenClosed = false
        handler = RecordingSwipeHandler()
        delegate = SwipeTrackerTestDelegate()
        tracker = iTermSwipeTracker()
        tracker.delegate = delegate
    }

    override func tearDown() {
        environment.restore()
        tracker = nil
        delegate = nil
        handler = nil
        window.close()
        window = nil
        environment = nil
        super.tearDown()
    }

    // MARK: - Whether swiping is enabled

    func testSwipingNeedsBothTheSystemAndTheAdvancedSetting() {
        for (system, app, disabled) in [(true, true, false),
                                        (true, false, true),
                                        (false, true, true),
                                        (false, false, true)] {
            environment.systemAllowsSwipes = system
            environment.appAllowsSwipes = app
            XCTAssertEqual(iTermSwipeTracker.isSwipeTrackingDisabled(), disabled,
                           "system=\(system) app=\(app)")
        }
    }

    func testDisabledTrackerDoesNotLookAtTheEvent() throws {
        let state = delegate.vendState(handler)
        environment.systemAllowsSwipes = false
        XCTAssertFalse(tracker.handle(try event(dx: -12, phase: .began)))
        XCTAssertEqual(delegate.calls, [])

        // Had the state machine seen the first event, this one would not start from the ground.
        environment.systemAllowsSwipes = true
        environment.script([])
        XCTAssertFalse(tracker.handle(try event(dx: -12, phase: .began)))
        XCTAssertEqual(state.transitions, [Transition(.ground, .startDrag)])
    }

    // MARK: - Which events start a swipe

    func testEventWithoutAWindowIsIgnored() throws {
        let event = try event(dx: -12, phase: .began, windowNumber: 0)
        XCTAssertNil(event.window)
        XCTAssertFalse(tracker.handle(event))
        XCTAssertEqual(delegate.calls, [])
    }

    func testNilEventIsIgnored() {
        XCTAssertEqual((tracker as AnyObject).handleEventBySelector?(nil), false)
        XCTAssertEqual(delegate.calls, [])
    }

    func testMostlyVerticalScrollDoesNotStartASwipe() throws {
        for (dx, dy) in [(3, 12), (-3, 12), (3, -12), (-3, -12), (0, 1)] {
            let tracker = iTermSwipeTracker()
            tracker.delegate = delegate
            XCTAssertFalse(tracker.handle(try event(dx: dx, dy: dy, phase: .began)))
            XCTAssertEqual(delegate.calls, [], "dx=\(dx) dy=\(dy)")
        }
    }

    func testHorizontalOrDiagonalScrollStartsASwipe() throws {
        for (dx, dy) in [(12, 3), (-12, 3), (12, -3), (-12, -3), (3, 3), (-3, 3), (0, 0)] {
            let tracker = iTermSwipeTracker()
            let delegate = SwipeTrackerTestDelegate()
            tracker.delegate = delegate
            let state = delegate.vendState(handler)
            state.keepsTracking = false
            _ = tracker.handle(try event(dx: dx, dy: dy, phase: .began))
            XCTAssertEqual(delegate.calls, [.shouldBegin, .willBegin], "dx=\(dx) dy=\(dy)")
        }
    }

    func testGestureThatBeganVerticallyDoesNotBecomeASwipe() throws {
        XCTAssertFalse(tracker.handle(try event(dx: 0, dy: 12, phase: .began)))
        XCTAssertFalse(tracker.handle(try event(dx: -12, phase: .changed)))
        XCTAssertEqual(delegate.calls, [])
    }

    func testDelegateMayDeclineASwipe() throws {
        delegate.shouldBegin = false
        delegate.vendState(handler)
        XCTAssertFalse(tracker.handle(try event(dx: -12, phase: .began)))
        XCTAssertEqual(delegate.calls, [.shouldBegin])
        XCTAssertEqual(environment.requests.count, 0)
    }

    func testTrackerWithoutADelegateIgnoresEvents() throws {
        tracker.delegate = nil
        XCTAssertFalse(tracker.handle(try event(dx: -12, phase: .began)))
        XCTAssertEqual(environment.requests.count, 0)
    }

    // These events leave the state machine on the ground, so no gesture is under way.
    func testEventThatStartsNoGestureMakesNoState() throws {
        delegate.vendState(handler)
        for (phase, momentum) in [(NSEvent.Phase.changed, NSEvent.Phase()),
                                  (.ended, []),
                                  ([], .began),
                                  ([], .changed),
                                  ([], [])] {
            delegate.calls = []
            XCTAssertFalse(tracker.handle(try event(dx: -12, phase: phase, momentum: momentum)))
            XCTAssertEqual(delegate.calls, [.shouldBegin], "phase=\(phase) momentum=\(momentum)")
        }
        XCTAssertEqual(environment.requests.count, 0)
    }

    func testFingersRestingOnTheTrackpadStartASwipe() throws {
        let state = delegate.vendState(handler)
        state.keepsTracking = false
        _ = tracker.handle(try event(dx: 0, phase: .mayBegin))
        XCTAssertEqual(delegate.calls, [.shouldBegin, .willBegin])
        XCTAssertEqual(state.transitions, [Transition(.ground, .touchAndHold)])
    }

    func testDelegateMayReturnNoState() throws {
        XCTAssertFalse(tracker.handle(try event(dx: -12, phase: .began)))
        XCTAssertEqual(delegate.calls, [.shouldBegin, .willBegin])
        XCTAssertEqual(environment.requests.count, 0)
        XCTAssertEqual(environment.timers.count, 0)
    }

    // MARK: - Events after a swipe has started

    func testLaterEventsGoToTheSameStateWhateverTheirDirection() throws {
        let state = delegate.vendState(handler)
        state.keepsTracking = false
        let events = [try event(dx: -12, phase: .began),
                      try event(dx: 0, dy: 12, phase: .changed),
                      try event(dx: -12, phase: .changed),
                      try event(dx: 0, phase: .ended)]
        for event in events {
            XCTAssertFalse(tracker.handle(event))
        }
        XCTAssertEqual(delegate.calls, [.shouldBegin, .willBegin])
        assertIdentical(state.events, events)
        XCTAssertEqual(state.transitions, [Transition(.ground, .startDrag),
                                           Transition(.startDrag, .drag),
                                           Transition(.drag, .drag),
                                           Transition(.drag, .ground)])
        XCTAssertEqual(environment.requests.count, 0)
    }

    func testRetiredStateIsReplacedByTheNextGesture() throws {
        let first = delegate.vendState(handler)
        first.keepsTracking = false
        _ = tracker.handle(try event(dx: -12, phase: .began))
        _ = tracker.handle(try event(dx: 0, phase: .ended))
        first.retired = true

        let second = delegate.vendState(handler)
        second.keepsTracking = false
        _ = tracker.handle(try event(dx: -12, phase: .began))
        XCTAssertEqual(delegate.calls, [.shouldBegin, .willBegin, .shouldBegin, .willBegin])
        XCTAssertEqual(first.events.count, 2)
        XCTAssertEqual(second.transitions, [Transition(.ground, .startDrag)])
    }

    // When the state does not use an event, the tracker does not go on to ask whether to track.
    func testEventTheStateDoesNotUseStartsNoTrackingLoop() throws {
        let state = delegate.vendState(handler)
        state.keepsTracking = false
        _ = tracker.handle(try event(dx: -12, phase: .began))
        state.keepsTracking = true
        state.usesEvents = false
        XCTAssertFalse(tracker.handle(try event(dx: -12, phase: .changed)))
        XCTAssertEqual(state.events.count, 2)
        XCTAssertEqual(environment.requests.count, 0)
    }

    // MARK: - The tracking loop

    func testTrackingGivesUpWhenNoEventFollowsTheFirst() throws {
        let state = delegate.vendState(handler)
        environment.script([nil])
        XCTAssertFalse(tracker.handle(try event(dx: -12, phase: .began)))
        XCTAssertEqual(state.events.count, 1)
        XCTAssertEqual(state.retireCount, 0)
        XCTAssertEqual(environment.requests.count, 1)
    }

    func testTrackingWaitsATenthOfASecondAndThenASixtieth() throws {
        let state = delegate.vendState(handler)
        state.onEvent = { state.keepsTracking = state.events.count < 3 }
        environment.script([try event(dx: -5, phase: .changed), try event(dx: -5, phase: .changed)])
        let start = Date()
        XCTAssertTrue(tracker.handle(try event(dx: -12, phase: .began)))

        let requests = environment.requests
        XCTAssertEqual(requests.count, 2)
        for request in requests {
            XCTAssertEqual(request.mask, .scrollWheel)
            XCTAssertEqual(request.mode, .eventTracking)
            XCTAssertTrue(request.dequeue)
        }
        // The deadline was computed after the previous known moment and before the request, so these
        // bounds hold however slow the machine is. The slack allows for rounding.
        let slack = 0.000_01
        XCTAssertGreaterThanOrEqual(requests[0].deadline.timeIntervalSince(start), 0.1 - slack)
        XCTAssertLessThanOrEqual(requests[0].deadline.timeIntervalSince(requests[0].time), 0.1 + slack)
        XCTAssertGreaterThanOrEqual(requests[1].deadline.timeIntervalSince(requests[0].time),
                                    1.0 / 60.0 - slack)
        XCTAssertLessThanOrEqual(requests[1].deadline.timeIntervalSince(requests[1].time),
                                 1.0 / 60.0 + slack)
    }

    func testTrackingDeliversEachEventUntilTheStateIsDone() throws {
        let state = delegate.vendState(handler)
        let first = try event(dx: -12, phase: .began)
        let second = try event(dx: -5, phase: .changed)
        let third = try event(dx: -6, phase: .changed)
        let last = try event(dx: 0, phase: .ended)
        state.onEvent = { state.keepsTracking = state.events.last !== last }
        environment.script([second, nil, nil, third, last, try event(dx: -7, phase: .began)])
        XCTAssertTrue(tracker.handle(first))
        assertIdentical(state.events, [first, second, third, last])
        XCTAssertEqual(state.transitions, [Transition(.ground, .startDrag),
                                           Transition(.startDrag, .drag),
                                           Transition(.drag, .drag),
                                           Transition(.drag, .ground)])
        XCTAssertEqual(environment.requests.count, 5)
        XCTAssertEqual(state.retireCount, 0)
    }

    func testTrackingStopsWhenSwipingBecomesDisabled() throws {
        let state = delegate.vendState(handler)
        let second = try event(dx: -5, phase: .changed)
        let third = try event(dx: -6, phase: .changed)
        environment.onNextEvent = { [environment] in
            if environment?.requests.count == 1 {
                return second
            }
            environment?.systemAllowsSwipes = false
            return third
        }
        let first = try event(dx: -12, phase: .began)
        XCTAssertTrue(tracker.handle(first))
        XCTAssertEqual(environment.requests.count, 2)
        assertIdentical(state.events, [first, second])
        XCTAssertEqual(state.retireCount, 1)
    }

    func testStoppingDoesNotRetireAStateTwice() throws {
        let state = delegate.vendState(handler)
        environment.script([try event(dx: -5, phase: .changed)]) { [environment] in
            environment?.systemAllowsSwipes = false
            state.retired = true
            return nil
        }
        XCTAssertTrue(tracker.handle(try event(dx: -12, phase: .began)))
        XCTAssertEqual(environment.requests.count, 2)
        XCTAssertEqual(state.retireCount, 0)
    }

    func testTrackingIsAbortedAfterMoreThanFiveSecondsWithoutAnEvent() throws {
        let state = delegate.vendState(handler)
        let environment = try XCTUnwrap(self.environment)
        // The time since the last event at each request: 0, 4, 0, 4, 5, 5.5.
        let steps: [(TimeInterval, NSEvent?)] = [(0, try event(dx: -5, phase: .changed)),
                                                 (4, nil),
                                                 (4, try event(dx: -6, phase: .changed)),
                                                 (4, nil),
                                                 (1, nil),
                                                 (0.5, nil)]
        var remaining = steps
        environment.onNextEvent = {
            guard !remaining.isEmpty else {
                return nil
            }
            XCTAssertEqual(state.retireCount, 0)
            let (elapsed, event) = remaining.removeFirst()
            environment.now += elapsed
            return event
        }
        XCTAssertTrue(tracker.handle(try event(dx: -12, phase: .began)))
        XCTAssertEqual(environment.requests.count, steps.count)
        XCTAssertEqual(state.events.count, 3)
        XCTAssertEqual(state.retireCount, 1)

        // The header of a debug log lists the events that led to this. The first one is the event
        // that follows the gesture's first, and the request that gave up is not listed.
        let lines = [state.events[1].description,
                     "1004.000000: (null)",
                     "1008.000000: \(state.events[2].description)",
                     "1012.000000: (null)",
                     "1013.000000: (null)"]
        let header = iTermDebugLogHeaderString() ?? ""
        XCTAssertTrue(header.contains("[SwipeTracker]: " + lines.joined(separator: "\n") + "\n"))
    }

    // Objects made while handling one event are gone before the next one is handled.
    func testEachTurnOfTheLoopHasItsOwnAutoreleasePool() throws {
        let state = delegate.vendState(handler)
        weak var temporary: NSObject?
        var survived: [Bool] = []
        state.onEvent = {
            if state.events.count > 2 {
                survived.append(temporary != nil)
            }
            let object = NSObject()
            temporary = object
            // SWIFT-MIGRATION-SHIM: Swift can put an object in the autorelease pool only through Unmanaged.
            _ = Unmanaged.passRetained(object).autorelease()
            state.keepsTracking = state.events.count < 4
        }
        environment.script([try event(dx: -5, phase: .changed),
                            try event(dx: -6, phase: .changed),
                            try event(dx: -7, phase: .changed)])
        XCTAssertTrue(tracker.handle(try event(dx: -12, phase: .began)))
        XCTAssertEqual(survived, [false, false])
    }

    // MARK: - The timer

    func testNoTimerRunsWhileTheFingersAreDown() throws {
        let state = delegate.vendState(handler)
        state.onEvent = { state.keepsTracking = state.events.count < 2 }
        environment.script([try event(dx: -5, phase: .changed)])
        XCTAssertTrue(tracker.handle(try event(dx: -12, phase: .began)))
        XCTAssertEqual(environment.timers.count, 0)
    }

    func testOneTimerRunsWhileTheSwipeHasMomentum() throws {
        let state = delegate.vendState(handler)
        state.onEvent = { state.keepsTracking = state.events.count < 3 }
        state.stage = iTermSwipeStateMomentumStagePositive
        environment.script([try event(dx: -5, phase: .changed), try event(dx: -5, phase: .changed)])
        XCTAssertTrue(tracker.handle(try event(dx: -12, phase: .began)))

        XCTAssertEqual(environment.timers.count, 1)
        let timer = try XCTUnwrap(environment.timers.first)
        XCTAssertEqual(timer.value(forKey: "interval") as? TimeInterval, 1.0 / 60.0)
        XCTAssertTrue(environment.isValid(timer))
    }

    func testTimerStartsInTheLoopAndStopsWhenMomentumEnds() throws {
        let state = delegate.vendState(handler)
        let environment = try XCTUnwrap(self.environment)
        var validity: [[Bool]] = []
        state.onEvent = {
            validity.append(environment.timers.map { environment.isValid($0) })
            switch state.events.count {
            case 2, 4:
                state.stage = iTermSwipeStateMomentumStageNegative
            case 5:
                state.keepsTracking = false
            default:
                state.stage = iTermSwipeStateMomentumStageNone
            }
        }
        environment.script(try (0..<4).map { _ in try event(dx: -5, phase: .changed) })
        XCTAssertTrue(tracker.handle(try event(dx: -12, phase: .began)))
        XCTAssertEqual(validity, [[], [], [true], [false], [false, true]])
    }

    // An event that arrives outside the loop goes to the state, but the timer is looked at only when
    // a swipe starts, in the loop, and when the timer fires.
    func testEventOutsideTheLoopDoesNotStartTheTimer() throws {
        let state = delegate.vendState(handler)
        state.keepsTracking = false
        _ = tracker.handle(try event(dx: -12, phase: .began))
        state.stage = iTermSwipeStateMomentumStagePositive
        _ = tracker.handle(try event(dx: 0, phase: .changed))
        XCTAssertEqual(state.events.count, 2)
        XCTAssertEqual(environment.timers.count, 0)
    }

    func testTimerUpdatesTheStateWithTheTimeThatPassed() throws {
        let (state, timer) = try startSwipeWithMomentum()
        environment.fire(timer)
        XCTAssertEqual(state.updates, [timer.actualInterval])
        XCTAssertTrue(environment.isValid(timer))
        environment.fire(timer)
        XCTAssertEqual(state.updates.count, 2)
        XCTAssertEqual(state.updates.last, timer.actualInterval)
        XCTAssertEqual(environment.timers.count, 1)
    }

    func testTimerStopsWhenAnUpdateEndsTheMomentum() throws {
        let (state, timer) = try startSwipeWithMomentum()
        state.onUpdate = { state.stage = iTermSwipeStateMomentumStageNone }
        environment.fire(timer)
        XCTAssertEqual(state.updates.count, 1)
        XCTAssertFalse(environment.isValid(timer))
        XCTAssertEqual(environment.timers.count, 1)
    }

    func testTimerDropsARetiredStateWithoutUpdatingIt() throws {
        weak var weakState: SwipeTestState?
        var timer: iTermGCDTimer?
        var updateCount: Int?
        try autoreleasepool {
            let (state, stateTimer) = try startSwipeWithMomentum()
            weakState = state
            timer = stateTimer
            // The stage stays positive, so only the missing state can stop the timer.
            state.retired = true
            environment.fire(stateTimer)
            updateCount = state.updates.count
            delegate.state = nil
        }
        XCTAssertEqual(updateCount, 0)
        XCTAssertNil(weakState)
        XCTAssertFalse(environment.isValid(try XCTUnwrap(timer)))
    }

    // MARK: - Lifetimes

    func testTrackerDoesNotKeepItsDelegateAlive() {
        weak var weakDelegate: SwipeTrackerTestDelegate?
        autoreleasepool {
            let delegate = SwipeTrackerTestDelegate()
            weakDelegate = delegate
            tracker.delegate = delegate
            XCTAssertTrue(tracker.delegate === delegate)
        }
        XCTAssertNil(weakDelegate)
        XCTAssertNil(tracker.delegate)
    }

    func testTimerDoesNotKeepTheTrackerAlive() throws {
        weak var weakTracker: iTermSwipeTracker?
        var timer: iTermGCDTimer?
        try autoreleasepool {
            let (_, stateTimer) = try startSwipeWithMomentum()
            timer = stateTimer
            weakTracker = tracker
            XCTAssertNotNil(weakTracker)
            tracker = nil
        }
        XCTAssertNotNil(timer)
        XCTAssertNil(weakTracker)
    }

    // MARK: - With the real swipe state

    func testSwipeMovesToTheNextTab() throws {
        let state = iTermSwipeState(swipeHandler: handler)
        delegate.state = state
        let environment = try XCTUnwrap(self.environment)
        environment.script([try event(dx: -20, phase: .changed), try event(dx: 0, phase: .ended)]) {
            for timer in environment.timers where environment.isValid(timer) {
                environment.fire(timer)
            }
            return nil
        }
        XCTAssertTrue(tracker.handle(try event(dx: -12, phase: .began)))
        XCTAssertEqual(handler.startOffsets, [-100])
        XCTAssertEqual(handler.endIndexes, [2])
        XCTAssertEqual(Array(handler.offsets.prefix(2)), [-112, -132])
        XCTAssertEqual(handler.offsets.last, -200)
        XCTAssertEqual(environment.timers.count, 1)
        XCTAssertFalse(environment.isValid(try XCTUnwrap(environment.timers.first)))
    }

    func testCancelNotificationEndsTheSwipe() throws {
        XCTAssertEqual(iTermSwipeHandlerCancelSwipe, "iTermSwipeHandlerCancelSwipe")
        delegate.state = iTermSwipeState(swipeHandler: handler)
        let handler = try XCTUnwrap(self.handler)
        environment.script([try event(dx: -20, phase: .changed)]) {
            NotificationCenter.default.post(name: NSNotification.Name(iTermSwipeHandlerCancelSwipe),
                                            object: handler.identifier)
            return nil
        }
        XCTAssertTrue(tracker.handle(try event(dx: -12, phase: .began)))
        XCTAssertEqual(environment.requests.count, 2)
        XCTAssertEqual(handler.endIndexes, [NSNotFound])
    }

    // MARK: - Helpers

    // Two scroll wheel events with different deltas can be equal, so events are compared by identity.
    private func assertIdentical(_ actual: [NSEvent],
                                 _ expected: [NSEvent],
                                 file: StaticString = #filePath,
                                 line: UInt = #line) {
        XCTAssertEqual(actual.map { ObjectIdentifier($0) },
                       expected.map { ObjectIdentifier($0) },
                       file: file,
                       line: line)
    }

    /// Starts a swipe that has momentum and is past its tracking loop, and returns its state and the
    /// timer the tracker made for it.
    private func startSwipeWithMomentum() throws -> (SwipeTestState, iTermGCDTimer) {
        let state = delegate.vendState(handler)
        state.keepsTracking = false
        state.stage = iTermSwipeStateMomentumStagePositive
        _ = tracker.handle(try event(dx: -12, phase: .began))
        XCTAssertEqual(environment.timers.count, 1)
        return (state, try XCTUnwrap(environment.timers.first))
    }

    private func event(dx: Int,
                       dy: Int = 0,
                       phase: NSEvent.Phase,
                       momentum: NSEvent.Phase = [],
                       windowNumber: Int? = nil) throws -> NSEvent {
        let cgEvent = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil,
                                            units: .pixel,
                                            wheelCount: 2,
                                            wheel1: numericCast(dy),
                                            wheel2: numericCast(dx),
                                            wheel3: 0))
        // CGEventTypes.h does not name the field that holds an event's window number.
        let windowNumberField = try XCTUnwrap(CGEventField(rawValue: 51))
        cgEvent.setIntegerValueField(windowNumberField, value: numericCast(windowNumber ?? window.windowNumber))
        cgEvent.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        cgEvent.setIntegerValueField(.scrollWheelEventScrollPhase, value: try scrollPhase(phase))
        cgEvent.setIntegerValueField(.scrollWheelEventMomentumPhase, value: try momentumPhase(momentum))
        let event = try XCTUnwrap(NSEvent(cgEvent: cgEvent))
        XCTAssertEqual(event.phase, phase)
        XCTAssertEqual(event.momentumPhase, momentum)
        XCTAssertEqual(event.scrollingDeltaX, CGFloat(dx))
        XCTAssertEqual(event.scrollingDeltaY, CGFloat(dy))
        if windowNumber == nil {
            XCTAssertTrue(event.window === window)
        }
        return event
    }

    private func scrollPhase(_ phase: NSEvent.Phase) throws -> Int64 {
        let values: [NSEvent.Phase.RawValue: Int64] = [0: 0,
                                                       NSEvent.Phase.began.rawValue: 1,
                                                       NSEvent.Phase.changed.rawValue: 2,
                                                       NSEvent.Phase.ended.rawValue: 4,
                                                       NSEvent.Phase.cancelled.rawValue: 8,
                                                       NSEvent.Phase.mayBegin.rawValue: 128]
        return try XCTUnwrap(values[phase.rawValue])
    }

    private func momentumPhase(_ phase: NSEvent.Phase) throws -> Int64 {
        let values: [NSEvent.Phase.RawValue: Int64] = [0: 0,
                                                       NSEvent.Phase.began.rawValue: 1,
                                                       NSEvent.Phase.changed.rawValue: 2,
                                                       NSEvent.Phase.ended.rawValue: 3]
        return try XCTUnwrap(values[phase.rawValue])
    }
}

// MARK: - Test doubles

// Lets a test pass nil where the declaration does not allow it, as Objective-C callers can.
@objc private protocol SwipeTrackerSelectors {
    @objc(handleEvent:)
    optional func handleEventBySelector(_ event: NSEvent?) -> Bool
}

private struct Transition: Equatable {
    let before: iTermScrollWheelStateMachineState
    let after: iTermScrollWheelStateMachineState

    init(_ before: iTermScrollWheelStateMachineState, _ after: iTermScrollWheelStateMachineState) {
        self.before = before
        self.after = after
    }
}

private final class SwipeTrackerTestDelegate: NSObject, iTermSwipeTrackerDelegate {
    enum Call {
        case shouldBegin
        case willBegin
    }

    var calls: [Call] = []
    var shouldBegin = true
    var state: iTermSwipeState?

    /// Makes the state that the next new swipe will get.
    @discardableResult
    func vendState(_ handler: iTermSwipeHandler) -> SwipeTestState {
        let state = SwipeTestState(swipeHandler: handler)
        self.state = state
        return state
    }

    func swipeTrackerShouldBeginNewSwipe(_ tracker: iTermSwipeTracker) -> Bool {
        calls.append(.shouldBegin)
        return shouldBegin
    }

    func swipeTrackerWillBeginNewSwipe(_ tracker: iTermSwipeTracker) -> iTermSwipeState? {
        calls.append(.willBegin)
        return state
    }
}

/// A swipe state that records what the tracker sends it and answers as the test says.
private final class SwipeTestState: iTermSwipeState {
    var usesEvents = true
    var keepsTracking = true
    var retired = false
    var stage = iTermSwipeStateMomentumStageNone
    var onEvent: () -> Void = {}
    var onUpdate: () -> Void = {}

    private(set) var events: [NSEvent] = []
    private(set) var transitions: [Transition] = []
    private(set) var updates: [TimeInterval] = []
    private(set) var retireCount = 0

    override var shouldTrack: Bool { keepsTracking }
    override var isRetired: Bool { retired }
    override var momentumStage: iTermSwipeStateMomentumStage { stage }

    override func handle(_ event: NSEvent,
                         transition: iTermScrollWheelStateMachineStateTransition) -> Bool {
        events.append(event)
        transitions.append(Transition(transition.before, transition.after))
        onEvent()
        return usesEvents
    }

    override func update(_ elapsedTime: TimeInterval) {
        updates.append(elapsedTime)
        onUpdate()
    }

    override func retire() {
        retireCount += 1
        retired = true
    }
}

/// Stands in for a window with three tabs, each 100 points wide, showing the middle one.
private final class RecordingSwipeHandler: NSObject, iTermSwipeHandler {
    private(set) var identifier: Any?
    private(set) var startOffsets: [CGFloat] = []
    private(set) var offsets: [CGFloat] = []
    private(set) var endIndexes: [Int] = []

    func swipeHandlerParameters() -> iTermSwipeHandlerParameters {
        return iTermSwipeHandlerParameters(count: 3, currentIndex: 1, width: 100)
    }

    func swipeHandlerBeginSession(atOffset offset: CGFloat, identifier: Any) -> Any {
        startOffsets.append(offset)
        self.identifier = identifier
        return "session"
    }

    func swipeHandlerSetOffset(_ offset: CGFloat, forSession session: Any) {
        offsets.append(offset)
    }

    func swipeHandlerEndSession(_ session: Any, at index: Int) {
        endIndexes.append(index)
    }

    func swipeHandlerShouldBeginNewSwipe() -> Bool {
        return true
    }
}

/// Replaces, until restore() is called, the parts of the outside world that the tracker uses: the
/// two settings that allow swiping, the app's event queue, the clock and the timer's schedule.
private final class SwipeEnvironment {
    struct Request {
        let mask: NSEvent.EventTypeMask
        let deadline: Date
        let mode: RunLoop.Mode
        let dequeue: Bool
        let time: Date
    }

    var systemAllowsSwipes = true
    var appAllowsSwipes = true
    var now: TimeInterval = 1000
    /// Answers each request for the next scroll wheel event.
    var onNextEvent: () -> NSEvent? = { nil }
    private(set) var requests: [Request] = []
    /// Every timer made for a swipe tracker. They fire only when fire() is called.
    private(set) var timers: [iTermGCDTimer] = []

    private var restorers: [() -> Void] = []

    init() throws {
        // Every replacement block in this class holds this object weakly. The
        // test's tearDown calls restore(), which puts the original
        // implementations back, before it releases this object, so no
        // replacement runs without it.
        let allowedBySystem: @convention(block) (AnyObject) -> ObjCBool = { [weak self] _ in
            ObjCBool(self?.systemAllowsSwipes ?? false)
        }
        try replace(class_getClassMethod(NSEvent.self, NSSelectorFromString("isSwipeTrackingFromScrollEventsEnabled")),
                    with: allowedBySystem)

        let allowedByApp: @convention(block) (AnyObject) -> ObjCBool = { [weak self] _ in
            ObjCBool(self?.appAllowsSwipes ?? false)
        }
        try replace(class_getClassMethod(iTermAdvancedSettingsModel.self,
                                         NSSelectorFromString("allowInteractiveSwipeBetweenTabs")),
                    with: allowedByApp)

        try replaceClock()
        try replaceEventQueue()
        try replaceTimerSchedule()
    }

    func restore() {
        for restorer in restorers.reversed() {
            restorer()
        }
        restorers = []
    }

    /// Answers requests for events with `events` in order and then with the result of `then`.
    func script(_ events: [NSEvent?], then: @escaping () -> NSEvent? = { nil }) {
        var remaining = events
        onNextEvent = {
            return remaining.isEmpty ? then() : remaining.removeFirst()
        }
    }

    /// Does what happens when a timer's interval has passed. An invalidated timer does nothing.
    func fire(_ timer: iTermGCDTimer) {
        timer.setValue(CACurrentMediaTime(), forKey: "scheduledTime")
        timer.perform(NSSelectorFromString("didFire"))
    }

    func isValid(_ timer: iTermGCDTimer) -> Bool {
        return timer.value(forKey: "valid") as? Bool ?? false
    }

    @discardableResult
    private func replace(_ method: Method?, with block: Any) throws -> IMP {
        let method = try XCTUnwrap(method)
        let replacement = imp_implementationWithBlock(block)
        let original = method_setImplementation(method, replacement)
        restorers.append {
            method_setImplementation(method, original)
        }
        return original
    }

    // Other threads keep the real clock.
    private func replaceClock() throws {
        typealias Function = @convention(c) (AnyObject, Selector) -> TimeInterval
        let selector = NSSelectorFromString("it_timeSinceBoot")
        let method = try XCTUnwrap(class_getClassMethod(NSDate.self, selector))
        // SWIFT-MIGRATION-SHIM: the replaced method's original implementation is called through its IMP.
        let original = unsafeBitCast(method_getImplementation(method), to: Function.self)
        let replacement: @convention(block) (AnyObject) -> TimeInterval = { [weak self] receiver in
            guard let self, Thread.isMainThread else {
                return original(receiver, selector)
            }
            return now
        }
        try replace(method, with: replacement)
    }

    private func replaceEventQueue() throws {
        let selector = NSSelectorFromString("nextEventMatchingMask:untilDate:inMode:dequeue:")
        let method = try XCTUnwrap(class_getInstanceMethod(type(of: NSApplication.shared), selector))
        let replacement: @convention(block) (AnyObject, UInt64, NSDate, NSString, ObjCBool) -> NSEvent? = {
            [weak self] _, mask, deadline, mode, dequeue in
            guard let self else {
                return nil
            }
            requests.append(Request(mask: NSEvent.EventTypeMask(rawValue: mask),
                                    deadline: deadline as Date,
                                    mode: RunLoop.Mode(mode as String),
                                    dequeue: dequeue.boolValue,
                                    time: Date()))
            guard requests.count <= 500 else {
                if requests.count == 501 {
                    XCTFail("The tracking loop did not end")
                }
                // Gives the loop every reason to end, so that the test fails instead of hanging.
                systemAllowsSwipes = false
                appAllowsSwipes = false
                now += 10
                return nil
            }
            return onNextEvent()
        }
        try replace(method, with: replacement)
    }

    // Timers with other targets are scheduled as usual.
    private func replaceTimerSchedule() throws {
        typealias Function = @convention(c) (AnyObject, Selector) -> Void
        let selector = NSSelectorFromString("schedule")
        let method = try XCTUnwrap(class_getInstanceMethod(iTermGCDTimer.self, selector))
        // SWIFT-MIGRATION-SHIM: the replaced method's original implementation is called through its IMP.
        let original = unsafeBitCast(method_getImplementation(method), to: Function.self)
        let replacement: @convention(block) (iTermGCDTimer) -> Void = { [weak self] timer in
            guard let self, Thread.isMainThread, timer.value(forKey: "target") is iTermSwipeTracker else {
                original(timer, selector)
                return
            }
            if !timers.contains(where: { $0 === timer }) {
                timers.append(timer)
            }
        }
        try replace(method, with: replacement)
    }
}
