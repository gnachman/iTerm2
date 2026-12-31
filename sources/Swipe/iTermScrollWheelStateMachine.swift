//
//  iTermScrollWheelStateMachine.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 4/26/20.
//

import AppKit

// Follows a trackpad gesture through the states of a swipe between tabs by
// reading the phase and the momentum phase of each scroll wheel event. The
// states are declared in iTermScrollWheelStateMachine.h because Objective-C
// code (iTermSwipeState) switches on them.
@objc(iTermScrollWheelStateMachine)
class iTermScrollWheelStateMachine: NSObject {
    // One row of the transition table: in state `fromState`, an event whose
    // phase matches `phase` and whose momentum phase matches `momentumPhase`
    // moves the machine to `toState`. An empty phase in a row matches only an
    // event with no phase; any other phase matches an event that has at least
    // one of its flags.
    private struct Transition {
        let fromState: iTermScrollWheelStateMachineState
        let phase: NSEvent.Phase
        let momentumPhase: NSEvent.Phase
        let toState: iTermScrollWheelStateMachineState
    }

    // The rows are tried in order and the first that matches wins. An event
    // that matches no row leaves the state unchanged and is logged.
    private static let transitions: [Transition] = [
        Transition(fromState: .ground, phase: .began, momentumPhase: [], toState: .startDrag),
        Transition(fromState: .ground, phase: .mayBegin, momentumPhase: [], toState: .touchAndHold),
        Transition(fromState: .ground, phase: [], momentumPhase: .changed, toState: .ground),
        // A momentum phase of began on the ground arrives only sometimes, and
        // it is not known why.
        Transition(fromState: .ground, phase: [], momentumPhase: .began, toState: .ground),
        Transition(fromState: .ground, phase: [], momentumPhase: .ended, toState: .ground),
        Transition(fromState: .ground, phase: .changed, momentumPhase: [], toState: .ground),
        Transition(fromState: .ground, phase: .ended, momentumPhase: [], toState: .ground),

        Transition(fromState: .startDrag, phase: .changed, momentumPhase: [], toState: .drag),
        Transition(fromState: .startDrag, phase: .ended, momentumPhase: [], toState: .ground),

        Transition(fromState: .drag, phase: .ended, momentumPhase: [], toState: .ground),
        Transition(fromState: .drag, phase: .changed, momentumPhase: [], toState: .drag),
        Transition(fromState: .drag, phase: [], momentumPhase: .changed, toState: .ground),

        Transition(fromState: .touchAndHold, phase: .began, momentumPhase: [], toState: .startDrag),
        Transition(fromState: .touchAndHold, phase: .cancelled, momentumPhase: [], toState: .ground),
    ]

    @objc private(set) var state: iTermScrollWheelStateMachineState = .ground {
        willSet {
            DLog("setState \(stateString(state)) -> \(stateString(newValue))")
        }
    }

    override var description: String {
        return String(format: "<%@: %p state=%@>",
                      NSStringFromClass(type(of: self)),
                      self,
                      stateString(state))
    }

    @objc(stateString:)
    private func stateString(_ state: iTermScrollWheelStateMachineState) -> String {
        switch state {
        case .ground:
            return "Ground"
        case .startDrag:
            return "StartDrag"
        case .drag:
            return "Drag"
        case .touchAndHold:
            return "TouchAndHold"
        @unknown default:
            // A value outside the enumeration can only come from Objective-C.
            // The number shown is the machine's current state.
            return String(self.state.rawValue)
        }
    }

    // Whether an event's phase matches a phase in the transition table. An
    // empty phase in the table matches only an event with no phase.
    private static func phase(_ eventPhase: NSEvent.Phase, matches tablePhase: NSEvent.Phase) -> Bool {
        if tablePhase.isEmpty {
            return eventPhase.isEmpty
        }
        return !eventPhase.intersection(tablePhase).isEmpty
    }

    @objc(handleEvent:)
    func handle(_ event: NSEvent) {
        let initialState = state
        let phase = event.phase
        let momentumPhase = event.momentumPhase
        for transition in Self.transitions {
            if initialState != transition.fromState {
                continue
            }
            if !Self.phase(phase, matches: transition.phase) {
                continue
            }
            if !Self.phase(momentumPhase, matches: transition.momentumPhase) {
                continue
            }
            state = transition.toState
            return
        }
        unexpectedEvent(event)
    }

    @objc(unexpectedEvent:)
    private func unexpectedEvent(_ event: NSEvent) {
        DLog("Ignore unexpected event in state \(stateString(state)): \(iTermShortEventPhasesString(event))")
    }
}

// The names of the flags set in an event phase, joined with "|", or "None"
// when no flag is set.
private func iTermStringForEventPhase(_ eventPhase: NSEvent.Phase) -> String {
    let names: [(NSEvent.Phase, String)] = [(.began, "Began"),
                                            (.ended, "Ended"),
                                            (.changed, "Changed"),
                                            (.cancelled, "Cancelled"),
                                            (.stationary, "Stationary"),
                                            (.mayBegin, "MayBegin")]
    let phase = names.filter { eventPhase.contains($0.0) }.map { $0.1 }
    if phase.isEmpty {
        return "None"
    }
    return phase.joined(separator: "|")
}

// A short description of a scroll wheel event for the debug log: its address,
// its phase, its momentum phase and its horizontal scrolling delta.
// Objective-C calls this through the declaration in
// iTermScrollWheelStateMachine.h.
@_cdecl("iTermShortEventPhasesString")
func iTermShortEventPhasesString(_ event: NSEvent) -> String {
    return String(format: "<NSEvent: %p phase=%@, momentumPhase=%@, scrollingDeltaX=%f>",
                  event,
                  iTermStringForEventPhase(event.phase),
                  iTermStringForEventPhase(event.momentumPhase),
                  event.scrollingDeltaX)
}
