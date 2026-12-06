//
//  iTermAltScreenMouseScrollInferrer.swift
//  iTerm2
//
//  Created by George Nachman on 3/9/16.
//

import AppKit

@objc(iTermAltScreenMouseScrollInferrerDelegate)
protocol iTermAltScreenMouseScrollInferrerDelegate: NSObjectProtocol {
    @objc(altScreenMouseScrollInferrerDidInferScrollingIntent:)
    func altScreenMouseScrollInferrerDidInferScrollingIntent(_ isTrying: Bool)
}

// Tries to guess when the user is frustratingly scrolling with the mouse
// wheel in alternate screen mode: a vertical scroll followed by an arrow key
// in the same direction (or either vertical arrow after scrolling down). The
// delegate hears when the user starts trying, at most once in the inferrer's
// life, and when the user stops.
@objc(iTermAltScreenMouseScrollInferrer)
class iTermAltScreenMouseScrollInferrer: NSObject {
    @objc private enum State: Int {
        case initial
        case scrolledUp
        case scrolledDown
        case frustration
    }

    @objc weak var delegate: iTermAltScreenMouseScrollInferrerDelegate?

    private var state = State.initial
    private var haveInferred = false

    @objc func firstResponderDidChange() {
        reset()
    }

    // Forgets a scroll in progress and, if the user was trying to scroll,
    // tells the delegate that the user stopped. Called when the first
    // responder changes, and when the terminal leaves the alternate screen,
    // since scrolls on the main screen never reach the inferrer and an arrow
    // key there is not an attempt to scroll.
    @objc func reset() {
        setState(.initial)
    }

    // Returns the one character of a key event that has the numeric keypad
    // modifier flag and produces exactly one character, as arrow keys do, or
    // 0 for any other event. Callers compare the result with the arrow keys'
    // function-key characters.
    @objc(arrowKeyInEvent:)
    private func arrowKey(in event: NSEvent?) -> unichar {
        guard let event,
              event.it_modifierFlags.contains(.numericPad),
              let characters = event.charactersIgnoringModifiers?.utf16,
              characters.count == 1,
              let character = characters.first else {
            return 0
        }
        return character
    }

    @objc(keyDown:)
    func keyDown(_ event: NSEvent?) {
        switch state {
        case .frustration:
            let arrowKey = Int(arrowKey(in: event))
            if arrowKey != NSDownArrowFunctionKey && arrowKey != NSUpArrowFunctionKey {
                setState(.initial)
            }

        case .initial:
            break

        case .scrolledDown:
            let arrowKey = Int(arrowKey(in: event))
            if arrowKey == NSDownArrowFunctionKey || arrowKey == NSUpArrowFunctionKey {
                // The user may have scrolled down and then pressed down
                // arrow, or scrolled up, been annoyed, scrolled back down
                // and pressed an arrow key.
                setState(.frustration)
            } else {
                setState(.initial)
            }

        case .scrolledUp:
            if Int(arrowKey(in: event)) == NSUpArrowFunctionKey {
                // The user scrolled up, was frustrated, and pressed up arrow.
                setState(.frustration)
            } else {
                setState(.initial)
            }
        }
    }

    @objc(nonScrollWheelEvent:)
    func nonScrollWheelEvent(_ event: NSEvent?) {
        setState(.initial)
    }

    @objc(scrollWheel:)
    func scrollWheel(_ event: NSEvent?) {
        guard state != .frustration else {
            return
        }
        let deltaY = event?.scrollingDeltaY ?? 0
        if deltaY > 0 {
            setState(.scrolledUp)
        } else if deltaY < 0 {
            setState(.scrolledDown)
        } else if (event?.scrollingDeltaX ?? 0) != 0 {
            setState(.initial)
        }
    }

    @objc(setState:)
    private func setState(_ newState: State) {
        if newState == state {
            return
        }
        if state == .frustration {
            // Tell the delegate that the user stopped trying.
            delegate?.altScreenMouseScrollInferrerDidInferScrollingIntent(false)
        }
        if newState == .frustration {
            if haveInferred {
                // Entering the frustrated state more than once would cause
                // extra cancellations, so the state stays as it is.
                return
            }
            haveInferred = true
            delegate?.altScreenMouseScrollInferrerDidInferScrollingIntent(true)
        }
        state = newState
    }
}
