//
//  iTermMetaFrustrationDetector.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 8/23/18.
//

import AppKit
import Carbon

/// The delegate of iTermMetaFrustrationDetector. Objective-C knows it by the same name as the class.
@objc(iTermMetaFrustrationDetector)
protocol iTermMetaFrustrationDetectorProtocol: NSObjectProtocol {
    func metaFrustrationDetectorDidDetectFrustrationForLeftOption()
    func metaFrustrationDetectorDidDetectFrustrationForRightOption()
}

/// Watches the key events a session sends for a sign that the user expected Option to act as Meta: an
/// Option-letter, then Backspace (or Control-H) within 1.5 seconds, then Escape within 3 seconds of the
/// Backspace. That looks like someone who typed Option-letter hoping for Meta-letter, deleted the character
/// it produced, and tried Escape-letter instead. The detector tells its delegate once, naming the Option
/// key that was held for the letter, and then never reports again.
@objc(iTermMetaFrustrationDetector)
class iTermMetaFrustrationDetector: NSObject {
    /// The detector's progress through the sequence. It is an Objective-C enum with unsigned raw values so
    /// that setState(_:) can be an Objective-C method taking an NSUInteger.
    @objc private enum State: UInt {
        case ready
        case waitingForBackspace
        case waitingForEsc
        case triggered

        var name: String {
            switch self {
            case .waitingForEsc:
                return "waiting-for-esc"
            case .triggered:
                return "triggered"
            case .ready:
                return "ready"
            case .waitingForBackspace:
                return "waiting-for-backspace"
            }
        }
    }

    /// The modifiers whose presence or absence decides whether a key counts as an Option-letter, a
    /// Backspace or an Escape. Other flags, such as Caps Lock, are ignored.
    private static let relevantModifiers: NSEvent.ModifierFlags = [.option, .shift, .control, .function, .command]

    /// Option together with the device-dependent bit (NX_DEVICELALTKEYMASK, 0x20) that macOS sets in a key
    /// event's modifier flags while the left Option key is down.
    private static let leftOptionMask: NSEvent.ModifierFlags = [.option, NSEvent.ModifierFlags(rawValue: 0x20)]

    /// The key codes of the letters A to Z on an ANSI keyboard, which are not in alphabetical order.
    private static let alphabeticKeyCodes: Set<Int> = [
        kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F, kVK_ANSI_G,
        kVK_ANSI_H, kVK_ANSI_I, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L, kVK_ANSI_M, kVK_ANSI_N,
        kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_Q, kVK_ANSI_R, kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_U,
        kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X, kVK_ANSI_Y, kVK_ANSI_Z
    ]

    /// The longest a Backspace may follow the Option-letter, in seconds.
    private static let backspaceTimeLimit: TimeInterval = 1.5

    /// The longest an Escape may follow the Backspace, in seconds.
    private static let escTimeLimit: TimeInterval = 3

    @objc weak var delegate: iTermMetaFrustrationDetectorProtocol?

    /// Returns the current time in seconds since the reference date. Tests replace it with a clock they
    /// control so that the time limits can be checked without waiting.
    var now: () -> TimeInterval = { Date.timeIntervalSinceReferenceDate }

    /// When the last step of the sequence (the Option-letter, then the Backspace) was seen.
    private var lastTime: TimeInterval = 0

    /// Whether the left Option key was down for the Option-letter that began the sequence.
    private var lastWasLeft = false

    private var state = State.ready

    @objc(didSendKeyEvent:)
    func didSendKeyEvent(_ event: NSEvent) {
        switch state {
        case .triggered:
            break

        case .ready:
            if eventIsCandidate(event) {
                lastTime = now()
                lastWasLeft = event.it_modifierFlags.intersection(Self.leftOptionMask) == Self.leftOptionMask
                setState(.waitingForBackspace)
            }

        case .waitingForBackspace:
            if eventIsBackspace(event) {
                let time = now()
                if time - lastTime < Self.backspaceTimeLimit {
                    lastTime = time
                    setState(.waitingForEsc)
                } else {
                    setState(.ready)
                }
            } else {
                setState(.ready)
            }

        case .waitingForEsc:
            // Keys other than Escape are ignored here, so typing between the Backspace and the Escape does
            // not start over.
            if eventIsEsc(event) {
                if now() - lastTime < Self.escTimeLimit {
                    if lastWasLeft {
                        delegate?.metaFrustrationDetectorDidDetectFrustrationForLeftOption()
                    } else {
                        delegate?.metaFrustrationDetectorDidDetectFrustrationForRightOption()
                    }
                    setState(.triggered)
                } else {
                    setState(.ready)
                }
            }
        }
    }

    // MARK: - Private

    /// Moves to a new state, logging the change.
    @objc(setState:)
    private func setState(_ newState: State) {
        DLog("\(state.name) -> \(newState.name)")
        state = newState
    }

    /// Option, and none of the other relevant modifiers, with a letter key.
    @objc(eventIsCandidate:)
    private func eventIsCandidate(_ event: NSEvent) -> Bool {
        guard event.it_modifierFlags.intersection(Self.relevantModifiers) == .option else {
            return false
        }
        return Self.alphabeticKeyCodes.contains(numericCast(event.keyCode))
    }

    /// Delete with no relevant modifier, or Control-H.
    @objc(eventIsBackspace:)
    private func eventIsBackspace(_ event: NSEvent) -> Bool {
        let modifiers = event.it_modifierFlags.intersection(Self.relevantModifiers)
        let keyCode: Int = numericCast(event.keyCode)
        if modifiers.isEmpty && keyCode == kVK_Delete {
            return true
        }
        if modifiers == .control && keyCode == kVK_ANSI_H {
            return true
        }
        return false
    }

    /// Escape with no relevant modifier.
    @objc(eventIsEsc:)
    private func eventIsEsc(_ event: NSEvent) -> Bool {
        let keyCode: Int = numericCast(event.keyCode)
        return event.it_modifierFlags.intersection(Self.relevantModifiers).isEmpty && keyCode == kVK_Escape
    }
}
