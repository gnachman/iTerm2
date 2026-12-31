//
//  iTermScrollWheelStateMachineTests.swift
//  ModernTests
//
//  Tests for iTermScrollWheelStateMachine, which follows the phase and momentum phase of
//  scroll wheel events through the states of a swipe gesture, and for
//  iTermShortEventPhasesString, which describes a scroll wheel event for the debug log.
//
//  Events are real scroll wheel events made from given values. Each test drives a new
//  state machine from the ground state into the state it needs with events the machine
//  accepts, so no test depends on another.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermScrollWheelStateMachineTests: XCTestCase {
    // MARK: - The initial state

    func testNewMachineIsOnTheGround() {
        XCTAssertEqual(iTermScrollWheelStateMachine().state, .ground)
    }

    // MARK: - Transitions from the ground

    func testGroundBeganStartsDrag() throws {
        try assertTransition(from: .ground, phase: .began, momentum: [], to: .startDrag)
    }

    func testGroundMayBeginIsTouchAndHold() throws {
        try assertTransition(from: .ground, phase: .mayBegin, momentum: [], to: .touchAndHold)
    }

    func testGroundMomentumChangedStaysOnGround() throws {
        try assertTransition(from: .ground, phase: [], momentum: .changed, to: .ground)
    }

    func testGroundMomentumBeganStaysOnGround() throws {
        try assertTransition(from: .ground, phase: [], momentum: .began, to: .ground)
    }

    func testGroundMomentumEndedStaysOnGround() throws {
        try assertTransition(from: .ground, phase: [], momentum: .ended, to: .ground)
    }

    func testGroundChangedStaysOnGround() throws {
        try assertTransition(from: .ground, phase: .changed, momentum: [], to: .ground)
    }

    func testGroundEndedStaysOnGround() throws {
        try assertTransition(from: .ground, phase: .ended, momentum: [], to: .ground)
    }

    // MARK: - Transitions from the start of a drag

    func testStartDragChangedDrags() throws {
        try assertTransition(from: .startDrag, phase: .changed, momentum: [], to: .drag)
    }

    func testStartDragEndedReturnsToGround() throws {
        try assertTransition(from: .startDrag, phase: .ended, momentum: [], to: .ground)
    }

    // MARK: - Transitions from a drag

    func testDragEndedReturnsToGround() throws {
        try assertTransition(from: .drag, phase: .ended, momentum: [], to: .ground)
    }

    func testDragChangedKeepsDragging() throws {
        try assertTransition(from: .drag, phase: .changed, momentum: [], to: .drag)
    }

    func testDragMomentumChangedReturnsToGround() throws {
        try assertTransition(from: .drag, phase: [], momentum: .changed, to: .ground)
    }

    // MARK: - Transitions from touch and hold

    func testTouchAndHoldBeganStartsDrag() throws {
        try assertTransition(from: .touchAndHold, phase: .began, momentum: [], to: .startDrag)
    }

    func testTouchAndHoldCancelledReturnsToGround() throws {
        try assertTransition(from: .touchAndHold, phase: .cancelled, momentum: [], to: .ground)
    }

    // MARK: - Events no transition accepts leave the state alone

    func testUnexpectedEventsOnTheGround() throws {
        // A phase of none matches only a transition that asks for none, so an event with
        // both a phase and a momentum phase matches neither the transitions that ask for
        // the phase nor the ones that ask for the momentum phase.
        try assertUnexpected(in: .ground, [([], []),
                                           (.cancelled, []),
                                           (.began, .changed),
                                           (.mayBegin, .began),
                                           (.changed, .ended)])
    }

    func testUnexpectedEventsAtTheStartOfADrag() throws {
        try assertUnexpected(in: .startDrag, [([], []),
                                              (.began, []),
                                              (.mayBegin, []),
                                              (.cancelled, []),
                                              ([], .changed),
                                              (.changed, .changed)])
    }

    func testUnexpectedEventsDuringADrag() throws {
        try assertUnexpected(in: .drag, [([], []),
                                         (.began, []),
                                         (.mayBegin, []),
                                         (.cancelled, []),
                                         ([], .began),
                                         ([], .ended),
                                         (.ended, .changed)])
    }

    func testUnexpectedEventsDuringTouchAndHold() throws {
        try assertUnexpected(in: .touchAndHold, [([], []),
                                                 (.changed, []),
                                                 (.ended, []),
                                                 (.mayBegin, []),
                                                 ([], .changed),
                                                 (.began, .began)])
    }

    // MARK: - A whole gesture

    func testWholeSwipe() throws {
        let machine = iTermScrollWheelStateMachine()
        var states = [iTermScrollWheelStateMachineState]()
        for (phase, momentum) in [(NSEvent.Phase.mayBegin, NSEvent.Phase()),
                                  (.began, []),
                                  (.changed, []),
                                  (.changed, []),
                                  (.ended, []),
                                  ([], .began),
                                  ([], .changed),
                                  ([], .ended)] {
            machine.handle(try event(phase: phase, momentum: momentum))
            states.append(machine.state)
        }
        XCTAssertEqual(states, [.touchAndHold, .startDrag, .drag, .drag, .ground, .ground, .ground, .ground])
    }

    // MARK: - Descriptions

    func testDescriptionNamesTheClassAddressAndState() throws {
        let expected: [(iTermScrollWheelStateMachineState, String)] = [(.ground, "Ground"),
                                                                       (.startDrag, "StartDrag"),
                                                                       (.drag, "Drag"),
                                                                       (.touchAndHold, "TouchAndHold")]
        for (state, name) in expected {
            let machine = try machine(in: state)
            XCTAssertEqual(machine.description,
                           String(format: "<iTermScrollWheelStateMachine: %p state=%@>", machine, name))
        }
    }

    func testClassNameSeenByObjectiveC() {
        XCTAssertEqual(NSStringFromClass(iTermScrollWheelStateMachine.self), "iTermScrollWheelStateMachine")
        XCTAssertTrue(NSClassFromString("iTermScrollWheelStateMachine") === iTermScrollWheelStateMachine.self)
    }

    func testShortEventPhasesStringNamesEachPhase() throws {
        let cases: [(NSEvent.Phase, NSEvent.Phase, Int, String, String)] = [
            (.began, [], -12, "Began", "None"),
            (.changed, [], 3, "Changed", "None"),
            (.ended, [], 0, "Ended", "None"),
            (.cancelled, [], 0, "Cancelled", "None"),
            (.mayBegin, [], 0, "MayBegin", "None"),
            ([], .began, 7, "None", "Began"),
            ([], .changed, -1, "None", "Changed"),
            ([], .ended, 0, "None", "Ended"),
            (.changed, .ended, 2, "Changed", "Ended")]
        for (phase, momentum, dx, phaseName, momentumName) in cases {
            let event = try event(phase: phase, momentum: momentum, dx: dx)
            let expected = String(format: "<NSEvent: %p phase=%@, momentumPhase=%@, scrollingDeltaX=%f>",
                                  event, phaseName, momentumName, Double(dx))
            XCTAssertEqual(iTermShortEventPhasesString(event), expected)
        }
    }

    // MARK: - Helpers

    private func assertTransition(from initial: iTermScrollWheelStateMachineState,
                                  phase: NSEvent.Phase,
                                  momentum: NSEvent.Phase,
                                  to expected: iTermScrollWheelStateMachineState,
                                  file: StaticString = #filePath,
                                  line: UInt = #line) throws {
        let machine = try machine(in: initial)
        machine.handle(try event(phase: phase, momentum: momentum))
        XCTAssertEqual(machine.state, expected, file: file, line: line)
    }

    private func assertUnexpected(in initial: iTermScrollWheelStateMachineState,
                                  _ phases: [(NSEvent.Phase, NSEvent.Phase)],
                                  file: StaticString = #filePath,
                                  line: UInt = #line) throws {
        for (phase, momentum) in phases {
            let machine = try machine(in: initial)
            machine.handle(try event(phase: phase, momentum: momentum))
            XCTAssertEqual(machine.state, initial,
                           "phase=\(phase.rawValue) momentum=\(momentum.rawValue)",
                           file: file, line: line)
        }
    }

    // Makes a new machine and drives it into the given state with events it accepts.
    private func machine(in state: iTermScrollWheelStateMachineState) throws -> iTermScrollWheelStateMachine {
        let machine = iTermScrollWheelStateMachine()
        let path: [NSEvent.Phase]
        switch state {
        case .ground:
            path = []
        case .startDrag:
            path = [.began]
        case .drag:
            path = [.began, .changed]
        case .touchAndHold:
            path = [.mayBegin]
        @unknown default:
            XCTFail("Unknown state \(state.rawValue)")
            path = []
        }
        for phase in path {
            machine.handle(try event(phase: phase, momentum: []))
        }
        XCTAssertEqual(machine.state, state)
        return machine
    }

    private func event(phase: NSEvent.Phase, momentum: NSEvent.Phase, dx: Int = -12) throws -> NSEvent {
        let cgEvent = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil,
                                            units: .pixel,
                                            wheelCount: 2,
                                            wheel1: 0,
                                            wheel2: numericCast(dx),
                                            wheel3: 0))
        cgEvent.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        cgEvent.setIntegerValueField(.scrollWheelEventScrollPhase, value: try scrollPhase(phase))
        cgEvent.setIntegerValueField(.scrollWheelEventMomentumPhase, value: try momentumPhase(momentum))
        let event = try XCTUnwrap(NSEvent(cgEvent: cgEvent))
        XCTAssertEqual(event.phase, phase)
        XCTAssertEqual(event.momentumPhase, momentum)
        XCTAssertEqual(event.scrollingDeltaX, CGFloat(dx))
        return event
    }

    // The values of CGEvent's scroll phase field that NSEvent reads as each phase.
    private func scrollPhase(_ phase: NSEvent.Phase) throws -> Int64 {
        let values: [NSEvent.Phase.RawValue: Int64] = [0: 0,
                                                       NSEvent.Phase.began.rawValue: 1,
                                                       NSEvent.Phase.changed.rawValue: 2,
                                                       NSEvent.Phase.ended.rawValue: 4,
                                                       NSEvent.Phase.cancelled.rawValue: 8,
                                                       NSEvent.Phase.mayBegin.rawValue: 128]
        return try XCTUnwrap(values[phase.rawValue])
    }

    // The values of CGEvent's momentum phase field that NSEvent reads as each phase.
    private func momentumPhase(_ phase: NSEvent.Phase) throws -> Int64 {
        let values: [NSEvent.Phase.RawValue: Int64] = [0: 0,
                                                       NSEvent.Phase.began.rawValue: 1,
                                                       NSEvent.Phase.changed.rawValue: 2,
                                                       NSEvent.Phase.ended.rawValue: 3]
        return try XCTUnwrap(values[phase.rawValue])
    }
}
