//
//  iTermMouseReportingFrustrationDetectorTests.swift
//  ModernTests
//

import XCTest
@testable import iTerm2SharedARC

/// Tests for iTermMouseReportingFrustrationDetector, which watches mouse and key events while a
/// program has mouse reporting turned on. When the user drags or multi-clicks (which the program
/// receives instead of iTerm2 making a selection) and then presses Command-C, the detector concludes
/// that the user expected to select and copy text, and tells its delegate.
///
/// The detector is a small state machine. Its state is not part of its header, but it is reachable
/// through key-value coding under the key "state" (another test uses that key to prime it), so these
/// tests set and read the state that way and then drive the public methods with synthesized events.
final class iTermMouseReportingFrustrationDetectorTests: XCTestCase {
    // MARK: - Helpers

    /// The detector's states, with the raw values that key-value coding reads and writes.
    private enum State: UInt, CaseIterable {
        case ground = 0
        case mouseDown = 1
        case mouseDownMultiple = 2
        case mouseDragged = 3
        case primed = 4
        case primedMultiple = 5
    }

    /// Records each call of the delegate method, keeping the sender it was given.
    private final class Recorder: NSObject, iTermMouseReportingFrustrationDetectorDelegate {
        var senders = [iTermMouseReportingFrustrationDetector]()

        func mouseReportingFrustrationDetectorDidDetectFrustration(_ sender: iTermMouseReportingFrustrationDetector) {
            senders.append(sender)
        }
    }

    private var detector = iTermMouseReportingFrustrationDetector()
    private var recorder = Recorder()

    override func setUp() {
        super.setUp()
        detector = iTermMouseReportingFrustrationDetector()
        recorder = Recorder()
        detector.delegate = recorder
    }

    private func setState(_ state: State) {
        detector.setValue(NSNumber(value: state.rawValue), forKey: "state")
    }

    private func currentState(file: StaticString = #filePath, line: UInt = #line) throws -> State {
        let number = try XCTUnwrap(detector.value(forKey: "state") as? NSNumber, file: file, line: line)
        return try XCTUnwrap(State(rawValue: number.uintValue), file: file, line: line)
    }

    private func mouseEvent(_ type: NSEvent.EventType, clickCount: Int) throws -> NSEvent {
        return try XCTUnwrap(NSEvent.mouseEvent(with: type,
                                                location: .zero,
                                                modifierFlags: [],
                                                timestamp: 0,
                                                windowNumber: 0,
                                                context: nil,
                                                eventNumber: 0,
                                                clickCount: clickCount,
                                                pressure: 0))
    }

    private func keyEvent(_ characters: String, modifiers: NSEvent.ModifierFlags) throws -> NSEvent {
        return try XCTUnwrap(NSEvent.keyEvent(with: .keyDown,
                                              location: .zero,
                                              modifierFlags: modifiers,
                                              timestamp: 0,
                                              windowNumber: 0,
                                              context: nil,
                                              characters: characters,
                                              charactersIgnoringModifiers: characters,
                                              isARepeat: false,
                                              keyCode: 8))
    }

    private func commandC() throws -> NSEvent {
        return try keyEvent("c", modifiers: [.command])
    }

    // MARK: - Key-value coding of the state

    func testStateKeyRoundTripsEveryState() throws {
        for state in State.allCases {
            setState(state)
            XCTAssertEqual(try currentState(), state, "\(state)")
        }
    }

    func testNewDetectorStartsInGroundState() throws {
        XCTAssertEqual(try currentState(), .ground)
    }

    // MARK: - mouseDown:reported:

    func testMouseDownFromEveryState() throws {
        for start in State.allCases {
            for clickCount in [0, 1, 2, 3] {
                for reported in [false, true] {
                    let expected: State
                    switch start {
                    case .ground, .mouseDown, .mouseDownMultiple, .primedMultiple:
                        if clickCount > 0 && reported {
                            expected = clickCount == 1 ? .mouseDown : .mouseDownMultiple
                        } else {
                            expected = .ground
                        }
                    case .mouseDragged, .primed:
                        expected = .ground
                    }
                    setState(start)
                    detector.mouseDown(try mouseEvent(.leftMouseDown, clickCount: clickCount), reported: reported)
                    XCTAssertEqual(try currentState(), expected,
                                   "start=\(start) clickCount=\(clickCount) reported=\(reported)")
                }
            }
        }
        XCTAssertEqual(recorder.senders.count, 0)
    }

    // MARK: - mouseDragged:reported:

    func testMouseDraggedFromEveryState() throws {
        for start in State.allCases {
            for clickCount in [0, 1] {
                for reported in [false, true] {
                    let expected: State
                    switch start {
                    case .mouseDown, .mouseDownMultiple, .mouseDragged, .primedMultiple:
                        expected = reported ? .mouseDragged : .ground
                    case .ground, .primed:
                        expected = .ground
                    }
                    setState(start)
                    detector.mouseDragged(try mouseEvent(.leftMouseDragged, clickCount: clickCount), reported: reported)
                    XCTAssertEqual(try currentState(), expected,
                                   "start=\(start) clickCount=\(clickCount) reported=\(reported)")
                }
            }
        }
        XCTAssertEqual(recorder.senders.count, 0)
    }

    // MARK: - mouseUp:reported:

    func testMouseUpFromEveryState() throws {
        for start in State.allCases {
            for clickCount in [0, 1, 2] {
                for reported in [false, true] {
                    let expected: State
                    switch start {
                    case .mouseDownMultiple, .primedMultiple:
                        expected = reported ? .primedMultiple : .ground
                    case .mouseDragged:
                        expected = (clickCount == 0 && reported) ? .primed : .ground
                    case .ground, .primed, .mouseDown:
                        expected = .ground
                    }
                    setState(start)
                    detector.mouseUp(try mouseEvent(.leftMouseUp, clickCount: clickCount), reported: reported)
                    XCTAssertEqual(try currentState(), expected,
                                   "start=\(start) clickCount=\(clickCount) reported=\(reported)")
                }
            }
        }
        XCTAssertEqual(recorder.senders.count, 0)
    }

    // MARK: - keyDown: and Command-C

    func testCommandCFromEveryState() throws {
        for start in State.allCases {
            let tellsDelegate: Bool
            switch start {
            case .primed, .primedMultiple, .mouseDownMultiple, .mouseDragged:
                tellsDelegate = true
            case .ground, .mouseDown:
                tellsDelegate = false
            }
            recorder.senders = []
            setState(start)
            detector.keyDown(try commandC())
            XCTAssertEqual(recorder.senders.count, tellsDelegate ? 1 : 0, "start=\(start)")
            XCTAssertTrue(recorder.senders.allSatisfy { $0 === detector }, "start=\(start)")
            XCTAssertEqual(try currentState(), .ground, "start=\(start)")
        }
    }

    func testCommandCWithoutDelegateReturnsToGround() throws {
        detector.delegate = nil
        setState(.primed)
        detector.keyDown(try commandC())
        XCTAssertEqual(try currentState(), .ground)
    }

    func testKeyDownOtherThanCommandCReturnsToGroundWithoutTellingDelegate() throws {
        let keys: [(String, NSEvent.ModifierFlags)] = [
            ("c", []),
            ("C", [.command]),
            ("x", [.command]),
            ("c", [.command, .shift]),
            ("c", [.command, .option]),
            ("c", [.command, .control]),
            ("c", [.option]),
        ]
        for (characters, modifiers) in keys {
            for start in State.allCases {
                setState(start)
                detector.keyDown(try keyEvent(characters, modifiers: modifiers))
                XCTAssertEqual(try currentState(), .ground,
                               "start=\(start) key=\(characters) modifiers=\(modifiers.rawValue)")
            }
        }
        XCTAssertEqual(recorder.senders.count, 0)
    }

    func testKeyDownIgnoresModifiersOutsideCommandShiftOptionControl() throws {
        // Caps Lock and the function key flag are not part of the mask, so Command-C with either
        // held is still Command-C.
        for extra in [NSEvent.ModifierFlags.capsLock, .function, .numericPad] {
            recorder.senders = []
            setState(.primed)
            detector.keyDown(try keyEvent("c", modifiers: [.command, extra]))
            XCTAssertEqual(recorder.senders.count, 1, "extra=\(extra.rawValue)")
            XCTAssertEqual(try currentState(), .ground)
        }
    }

    // MARK: - otherMouseEvent

    func testOtherMouseEventReturnsToGroundFromEveryState() throws {
        for start in State.allCases {
            setState(start)
            detector.otherMouseEvent()
            XCTAssertEqual(try currentState(), .ground, "start=\(start)")
        }
        XCTAssertEqual(recorder.senders.count, 0)
    }

    // MARK: - didCopyToPasteboardWithControlSequence

    func testDidCopyToPasteboardWithControlSequence() throws {
        for start in State.allCases {
            let expected: State
            switch start {
            case .primed, .primedMultiple, .mouseDownMultiple, .mouseDragged, .ground:
                expected = .ground
            case .mouseDown:
                expected = .mouseDown
            }
            setState(start)
            detector.didCopyToPasteboardWithControlSequence()
            XCTAssertEqual(try currentState(), expected, "start=\(start)")
        }
        XCTAssertEqual(recorder.senders.count, 0)
    }

    // MARK: - Whole gestures

    func testReportedDragThenCommandCTellsDelegateOnce() throws {
        detector.mouseDown(try mouseEvent(.leftMouseDown, clickCount: 1), reported: true)
        detector.mouseDragged(try mouseEvent(.leftMouseDragged, clickCount: 1), reported: true)
        detector.mouseDragged(try mouseEvent(.leftMouseDragged, clickCount: 1), reported: true)
        detector.mouseUp(try mouseEvent(.leftMouseUp, clickCount: 0), reported: true)
        XCTAssertEqual(try currentState(), .primed)
        detector.keyDown(try commandC())
        XCTAssertEqual(recorder.senders.count, 1)
        detector.keyDown(try commandC())
        XCTAssertEqual(recorder.senders.count, 1)
    }

    func testReportedDoubleClickThenCommandCTellsDelegate() throws {
        detector.mouseDown(try mouseEvent(.leftMouseDown, clickCount: 1), reported: true)
        detector.mouseUp(try mouseEvent(.leftMouseUp, clickCount: 1), reported: true)
        detector.mouseDown(try mouseEvent(.leftMouseDown, clickCount: 2), reported: true)
        detector.mouseUp(try mouseEvent(.leftMouseUp, clickCount: 2), reported: true)
        XCTAssertEqual(try currentState(), .primedMultiple)
        detector.keyDown(try commandC())
        XCTAssertEqual(recorder.senders.count, 1)
    }

    func testSingleReportedClickThenCommandCDoesNotTellDelegate() throws {
        detector.mouseDown(try mouseEvent(.leftMouseDown, clickCount: 1), reported: true)
        detector.mouseUp(try mouseEvent(.leftMouseUp, clickCount: 1), reported: true)
        detector.keyDown(try commandC())
        XCTAssertEqual(recorder.senders.count, 0)
    }

    func testCopyByControlSequenceAfterDragPreventsTellingDelegate() throws {
        detector.mouseDown(try mouseEvent(.leftMouseDown, clickCount: 1), reported: true)
        detector.mouseDragged(try mouseEvent(.leftMouseDragged, clickCount: 1), reported: true)
        detector.mouseUp(try mouseEvent(.leftMouseUp, clickCount: 0), reported: true)
        detector.didCopyToPasteboardWithControlSequence()
        detector.keyDown(try commandC())
        XCTAssertEqual(recorder.senders.count, 0)
    }

    // MARK: - delegate

    func testDelegateIsHeldWeakly() {
        weak var weakRecorder: Recorder?
        autoreleasepool {
            let temporary = Recorder()
            weakRecorder = temporary
            detector.delegate = temporary
            XCTAssertTrue(detector.delegate === temporary)
        }
        XCTAssertNil(weakRecorder)
        XCTAssertNil(detector.delegate)
    }
}
