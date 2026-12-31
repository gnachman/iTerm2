//
//  iTermMouseReportingFrustrationDetector.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 1/19/20.
//

import AppKit

/// Watches mouse and key events while a program has mouse reporting turned on, to notice when the
/// user seems to expect iTerm2 to select text. A reported drag or a reported multi-click, followed
/// by Command-C, means the user tried to select and copy text that the program received as mouse
/// reports instead; the delegate is then told so that it can offer to turn mouse reporting off.
@objc(iTermMouseReportingFrustrationDetector)
class iTermMouseReportingFrustrationDetector: NSObject {
    /// The steps toward a frustrated copy. The raw values are what key-value coding reads and
    /// writes under the key "state".
    private enum State: UInt {
        case ground = 0
        case mouseDown = 1
        case mouseDownMultiple = 2
        case mouseDragged = 3
        case primed = 4
        // The mouse button was released after a multi-click press.
        case primedMultiple = 5
    }

    @objc weak var delegate: iTermMouseReportingFrustrationDetectorDelegate?

    private var currentState = State.ground

    /// The state's raw value, for key-value coding. Nothing in the app reads or writes this; tests
    /// use it to put the detector in a known state and to observe the state it reaches.
    @objc private dynamic var state: UInt {
        get {
            return currentState.rawValue
        }
        set {
            guard let newState = State(rawValue: newValue) else {
                it_betaAssert(false, "Invalid mouse reporting frustration detector state \(newValue)")
                return
            }
            enter(newState)
        }
    }

    private func enter(_ newState: State) {
        if newState == currentState {
            return
        }
        DLog("Enter state \(newState.rawValue)")
        DLog("\(Thread.callStackSymbols)")
        currentState = newState
    }

    @objc(mouseDown:reported:)
    func mouseDown(_ event: NSEvent, reported: Bool) {
        switch currentState {
        case .ground, .mouseDown, .mouseDownMultiple, .primedMultiple:
            if event.clickCount > 0 && reported {
                enter(event.clickCount == 1 ? .mouseDown : .mouseDownMultiple)
            } else {
                enter(.ground)
            }
        case .mouseDragged, .primed:
            enter(.ground)
        }
    }

    @objc(mouseDragged:reported:)
    func mouseDragged(_ event: NSEvent, reported: Bool) {
        switch currentState {
        case .mouseDown, .mouseDownMultiple, .mouseDragged, .primedMultiple:
            enter(reported ? .mouseDragged : .ground)
        case .ground, .primed:
            enter(.ground)
        }
    }

    @objc(mouseUp:reported:)
    func mouseUp(_ event: NSEvent, reported: Bool) {
        switch currentState {
        case .mouseDownMultiple, .primedMultiple:
            enter(reported ? .primedMultiple : .ground)
        case .mouseDragged:
            enter(event.clickCount == 0 && reported ? .primed : .ground)
        case .ground, .primed, .mouseDown:
            enter(.ground)
        }
    }

    @objc(keyDown:)
    func keyDown(_ event: NSEvent) {
        let mask: NSEvent.ModifierFlags = [.command, .shift, .option, .control]
        if event.modifierFlags.intersection(mask) == .command &&
            event.charactersIgnoringModifiers == "c" {
            commandC()
            return
        }
        enter(.ground)
    }

    @objc
    func otherMouseEvent() {
        enter(.ground)
    }

    private func commandC() {
        switch currentState {
        case .primed, .primedMultiple, .mouseDownMultiple, .mouseDragged:
            delegate?.mouseReportingFrustrationDetectorDidDetectFrustration(self)
            enter(.ground)
        case .ground, .mouseDown:
            enter(.ground)
        }
    }

    @objc
    func didCopyToPasteboardWithControlSequence() {
        switch currentState {
        case .primed, .primedMultiple, .mouseDownMultiple, .mouseDragged:
            enter(.ground)
        case .ground, .mouseDown:
            break
        }
    }
}
