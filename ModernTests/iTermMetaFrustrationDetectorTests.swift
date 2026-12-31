//
//  iTermMetaFrustrationDetectorTests.swift
//  ModernTests
//

import XCTest
import Carbon
@testable import iTerm2SharedARC

/// Tests for iTermMetaFrustrationDetector, which watches the keys a session sends for a sign that the
/// user expected Option to act as Meta: Option with a letter, then Backspace within 1.5 seconds, then
/// Escape within 3 seconds of the Backspace. It then tells its delegate once, naming the Option key
/// (left or right) that was held for the letter, and never reports again.
final class iTermMetaFrustrationDetectorTests: XCTestCase {
    // MARK: - Helpers

    /// Records each delegate callback in order.
    private final class Recorder: NSObject, iTermMetaFrustrationDetectorProtocol {
        var calls = [String]()

        func metaFrustrationDetectorDidDetectFrustrationForLeftOption() {
            calls.append("left")
        }

        func metaFrustrationDetectorDidDetectFrustrationForRightOption() {
            calls.append("right")
        }
    }

    /// A clock the test sets by hand, so that the time limits are tested without waiting.
    private final class Clock {
        var time: TimeInterval = 1000
    }

    /// The device-dependent bit macOS sets in a key event's modifier flags while the left Option key is down.
    private static let leftOptionDeviceBit = NSEvent.ModifierFlags(rawValue: 0x20)
    /// The device-dependent bit macOS sets in a key event's modifier flags while the right Option key is down.
    private static let rightOptionDeviceBit = NSEvent.ModifierFlags(rawValue: 0x40)

    private static let leftOption: NSEvent.ModifierFlags = [.option, leftOptionDeviceBit]
    private static let rightOption: NSEvent.ModifierFlags = [.option, rightOptionDeviceBit]

    private var clock = Clock()
    private var recorder = Recorder()
    private var detector = iTermMetaFrustrationDetector()

    override func setUp() {
        super.setUp()
        reset()
    }

    /// Starts over with a new detector, clock and delegate, for tests that try several inputs in turn.
    private func reset() {
        clock = Clock()
        recorder = Recorder()
        detector = iTermMetaFrustrationDetector()
        let clock = self.clock
        detector.now = { clock.time }
        detector.delegate = recorder
    }

    private func keyEvent(_ keyCode: Int, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
        guard let event = NSEvent.keyEvent(with: .keyDown,
                                           location: .zero,
                                           modifierFlags: flags,
                                           timestamp: 0,
                                           windowNumber: 0,
                                           context: nil,
                                           characters: "",
                                           charactersIgnoringModifiers: "",
                                           isARepeat: false,
                                           keyCode: numericCast(keyCode)) else {
            XCTFail("Could not make a key event for key code \(keyCode)")
            return NSEvent()
        }
        return event
    }

    private func send(_ keyCode: Int, _ flags: NSEvent.ModifierFlags = []) {
        detector.didSendKeyEvent(keyEvent(keyCode, flags))
    }

    private func sendOptionA(_ flags: NSEvent.ModifierFlags = leftOption) {
        send(kVK_ANSI_A, flags)
    }

    private func sendBackspace() {
        send(kVK_Delete)
    }

    private func sendEsc() {
        send(kVK_Escape)
    }

    // MARK: - The whole sequence

    func testLeftOptionLetterBackspaceEscReportsLeft() {
        sendOptionA(Self.leftOption)
        sendBackspace()
        sendEsc()
        XCTAssertEqual(recorder.calls, ["left"])
    }

    func testRightOptionLetterBackspaceEscReportsRight() {
        sendOptionA(Self.rightOption)
        sendBackspace()
        sendEsc()
        XCTAssertEqual(recorder.calls, ["right"])
    }

    /// Only the left Option key's device bit makes the report name the left key, so an Option flag with
    /// neither device bit is reported as the right key.
    func testOptionWithoutDeviceBitReportsRight() {
        sendOptionA([.option])
        sendBackspace()
        sendEsc()
        XCTAssertEqual(recorder.calls, ["right"])
    }

    func testBothOptionKeysDownReportsLeft() {
        sendOptionA([.option, Self.leftOptionDeviceBit, Self.rightOptionDeviceBit])
        sendBackspace()
        sendEsc()
        XCTAssertEqual(recorder.calls, ["left"])
    }

    /// The Option key of the letter that started the sequence decides the report.
    func testLastCandidateDecidesTheSide() {
        sendOptionA(Self.leftOption)
        send(kVK_ANSI_B)  // Not a backspace: back to the start.
        sendOptionA(Self.rightOption)
        sendBackspace()
        sendEsc()
        XCTAssertEqual(recorder.calls, ["right"])
    }

    func testReportsOnlyOnce() {
        sendOptionA(Self.leftOption)
        sendBackspace()
        sendEsc()
        sendOptionA(Self.rightOption)
        sendBackspace()
        sendEsc()
        sendOptionA(Self.leftOption)
        sendBackspace()
        sendEsc()
        XCTAssertEqual(recorder.calls, ["left"])
    }

    /// With no delegate the detector still reaches its final state, so a delegate set later hears nothing.
    func testNoDelegateStillUsesUpTheDetector() {
        detector.delegate = nil
        sendOptionA()
        sendBackspace()
        sendEsc()
        detector.delegate = recorder
        sendOptionA()
        sendBackspace()
        sendEsc()
        XCTAssertEqual(recorder.calls, [])
    }

    /// Backspace and Escape alone do nothing without an Option-letter first.
    func testNothingWithoutTheSequence() {
        sendBackspace()
        sendBackspace()
        sendEsc()
        XCTAssertEqual(recorder.calls, [])
    }

    // MARK: - The letter

    func testEveryLetterIsACandidate() {
        let letters = [kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F, kVK_ANSI_G,
                       kVK_ANSI_H, kVK_ANSI_I, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L, kVK_ANSI_M, kVK_ANSI_N,
                       kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_Q, kVK_ANSI_R, kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_U,
                       kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X, kVK_ANSI_Y, kVK_ANSI_Z]
        for letter in letters {
            reset()
            send(letter, Self.leftOption)
            sendBackspace()
            sendEsc()
            XCTAssertEqual(recorder.calls, ["left"], "key code \(letter)")
        }
    }

    func testNonLettersAreNotCandidates() {
        let others = [kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_9, kVK_ANSI_Semicolon, kVK_ANSI_Period, kVK_Space,
                      kVK_Return, kVK_Delete, kVK_Escape, kVK_LeftArrow, kVK_F1, kVK_ANSI_Keypad1]
        for other in others {
            reset()
            send(other, Self.leftOption)
            sendBackspace()
            sendEsc()
            XCTAssertEqual(recorder.calls, [], "key code \(other)")
        }
    }

    func testLetterWithoutOptionIsNotACandidate() {
        send(kVK_ANSI_A)
        sendBackspace()
        sendEsc()
        XCTAssertEqual(recorder.calls, [])
    }

    func testLetterWithAnotherModifierIsNotACandidate() {
        let extras: [NSEvent.ModifierFlags] = [.shift, .control, .function, .command]
        for extra in extras {
            reset()
            sendOptionA(Self.leftOption.union(extra))
            sendBackspace()
            sendEsc()
            XCTAssertEqual(recorder.calls, [], "extra modifier \(extra.rawValue)")
        }
    }

    /// Caps Lock and the numeric keypad flag are not among the modifiers that disqualify a letter.
    func testCapsLockAndNumericPadDoNotDisqualifyALetter() {
        sendOptionA(Self.leftOption.union([.capsLock, .numericPad]))
        sendBackspace()
        sendEsc()
        XCTAssertEqual(recorder.calls, ["left"])
    }

    // MARK: - The backspace

    func testControlHCountsAsBackspace() {
        sendOptionA()
        send(kVK_ANSI_H, [.control])
        sendEsc()
        XCTAssertEqual(recorder.calls, ["left"])
    }

    func testBackspaceWithAModifierStartsOver() {
        let modifiers: [NSEvent.ModifierFlags] = [.option, .shift, .control, .function, .command]
        for modifier in modifiers {
            reset()
            sendOptionA()
            send(kVK_Delete, modifier)
            sendEsc()
            XCTAssertEqual(recorder.calls, [], "modifier \(modifier.rawValue)")
        }
    }

    func testControlHWithAnotherModifierStartsOver() {
        sendOptionA()
        send(kVK_ANSI_H, [.control, .shift])
        sendEsc()
        XCTAssertEqual(recorder.calls, [])
    }

    /// Any key other than a backspace after the letter starts over, and that key does not itself begin a new
    /// sequence even when it is an Option letter.
    func testOtherKeyAfterLetterStartsOverWithoutBecomingACandidate() {
        sendOptionA()
        send(kVK_ANSI_B, Self.leftOption)
        sendBackspace()
        sendEsc()
        XCTAssertEqual(recorder.calls, [])
    }

    func testBackspaceJustInsideTheLimit() {
        sendOptionA()
        clock.time += 1.499
        sendBackspace()
        sendEsc()
        XCTAssertEqual(recorder.calls, ["left"])
    }

    func testBackspaceAtTheLimitStartsOver() {
        sendOptionA()
        clock.time += 1.5
        sendBackspace()
        sendEsc()
        XCTAssertEqual(recorder.calls, [])
    }

    /// A backspace that came too late starts over, and the next Option letter begins a fresh sequence.
    func testLateBackspaceThenNewSequence() {
        sendOptionA(Self.rightOption)
        clock.time += 2
        sendBackspace()
        sendOptionA(Self.leftOption)
        sendBackspace()
        sendEsc()
        XCTAssertEqual(recorder.calls, ["left"])
    }

    // MARK: - The escape

    /// While waiting for Escape, other keys are ignored rather than starting over.
    func testOtherKeysWhileWaitingForEscAreIgnored() {
        sendOptionA()
        sendBackspace()
        send(kVK_ANSI_X)
        sendBackspace()
        send(kVK_ANSI_B, Self.rightOption)
        sendEsc()
        XCTAssertEqual(recorder.calls, ["left"])
    }

    func testEscWithAModifierIsIgnored() {
        let modifiers: [NSEvent.ModifierFlags] = [.option, .shift, .control, .function, .command]
        for modifier in modifiers {
            reset()
            sendOptionA()
            sendBackspace()
            send(kVK_Escape, modifier)
            XCTAssertEqual(recorder.calls, [], "modifier \(modifier.rawValue)")
            sendEsc()
            XCTAssertEqual(recorder.calls, ["left"], "modifier \(modifier.rawValue)")
        }
    }

    /// The Escape's limit is measured from the backspace, not from the letter.
    func testEscLimitIsMeasuredFromTheBackspace() {
        sendOptionA()
        clock.time += 1.4
        sendBackspace()
        clock.time += 2.999
        sendEsc()
        XCTAssertEqual(recorder.calls, ["left"])
    }

    func testEscAtTheLimitStartsOver() {
        sendOptionA()
        sendBackspace()
        clock.time += 3
        sendEsc()
        XCTAssertEqual(recorder.calls, [])
    }

    /// A late Escape starts over, so a new sequence can still be reported.
    func testLateEscThenNewSequence() {
        sendOptionA(Self.leftOption)
        sendBackspace()
        clock.time += 5
        sendEsc()
        XCTAssertEqual(recorder.calls, [])
        sendOptionA(Self.rightOption)
        sendBackspace()
        sendEsc()
        XCTAssertEqual(recorder.calls, ["right"])
    }

    // MARK: - The clock and the delegate's lifetime

    /// Without a test clock, the detector reads the time since the reference date.
    func testDefaultClockIsTimeSinceReferenceDate() {
        let fresh = iTermMetaFrustrationDetector()
        let before = Date.timeIntervalSinceReferenceDate
        let reading = fresh.now()
        let after = Date.timeIntervalSinceReferenceDate
        XCTAssertGreaterThanOrEqual(reading, before)
        XCTAssertLessThanOrEqual(reading, after)
    }

    /// The detector does not keep its delegate alive: the session that owns the detector is its delegate.
    func testDelegateIsNotRetained() {
        weak var weakDelegate: Recorder?
        autoreleasepool {
            let delegate = Recorder()
            weakDelegate = delegate
            detector.delegate = delegate
        }
        XCTAssertNil(weakDelegate)
        XCTAssertNil(detector.delegate)
    }
}
