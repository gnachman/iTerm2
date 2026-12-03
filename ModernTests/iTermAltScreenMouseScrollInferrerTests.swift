//
//  iTermAltScreenMouseScrollInferrerTests.swift
//  ModernTests
//
//  Characterization tests for iTermAltScreenMouseScrollInferrer, which
//  guesses that a user in the alternate screen is trying to scroll with the
//  mouse wheel and failing: a wheel scroll that the app does not translate,
//  followed by an arrow key in the same direction (or either vertical arrow
//  after scrolling down). PTYMouseHandler feeds it every key-down, every
//  scroll wheel event it passes on unchanged, every other mouse event, and
//  first responder changes, and tells its own delegate when the inferrer
//  says the user started or stopped trying. The inferrer reports starting at
//  most once in its life, and reports stopping when the user does anything
//  but press a vertical arrow key.
//
//  Everything goes through the Objective-C runtime: the class is found by
//  name, made with -init, and every member is sent by its selector, as
//  PTYMouseHandler reaches them. The delegate is an object that records the
//  calls it gets. Events are real NSEvents made from given values, so
//  nothing depends on the machine's settings. The delegate reference's
//  lifetime is tested in iTermAltScreenMouseScrollInferrerDelegateLifetimeTests.
//

import XCTest
import Carbon.HIToolbox
import ObjectiveC

// The inferrer's selectors, sent by name through AnyObject.
@objc private protocol AltScreenMouseScrollInferrerSelectors {
    @objc(delegate)
    func delegateBySelector() -> AnyObject?

    @objc(setDelegate:)
    func setDelegateBySelector(_ delegate: AnyObject?)

    @objc(firstResponderDidChange)
    func firstResponderDidChangeBySelector()

    @objc(keyDown:)
    func keyDownBySelector(_ event: NSEvent?)

    @objc(nonScrollWheelEvent:)
    func nonScrollWheelEventBySelector(_ event: NSEvent?)

    @objc(scrollWheel:)
    func scrollWheelBySelector(_ event: NSEvent?)
}

// A delegate that records each call, true for “started trying” and false
// for “stopped trying”.
private final class AltScreenMouseScrollInferrerRecorder: NSObject {
    var calls: [Bool] = []

    @objc(altScreenMouseScrollInferrerDidInferScrollingIntent:)
    func didInferScrollingIntent(_ isTrying: Bool) {
        calls.append(isTrying)
    }
}

final class iTermAltScreenMouseScrollInferrerTests: XCTestCase {
    private let unitClassName = "iTermAltScreenMouseScrollInferrer"
    private let delegateProtocolName = "iTermAltScreenMouseScrollInferrerDelegate"

    private var recorder = AltScreenMouseScrollInferrerRecorder()

    private func inferrerClass() throws -> NSObject.Type {
        return try XCTUnwrap(NSClassFromString(unitClassName) as? NSObject.Type)
    }

    // An inferrer whose delegate is the test's recorder.
    private func makeInferrer() throws -> NSObject {
        let inferrer = try inferrerClass().init()
        setDelegate(inferrer, recorder)
        return inferrer
    }

    private func setDelegate(_ inferrer: NSObject, _ delegate: AnyObject?) {
        (inferrer as AnyObject).setDelegateBySelector?(delegate)
    }

    private func delegate(_ inferrer: NSObject) -> AnyObject? {
        return (inferrer as AnyObject).delegateBySelector?() ?? nil
    }

    private func instanceMethodEncoding(_ cls: AnyClass, _ name: String) -> String? {
        guard let method = class_getInstanceMethod(cls, NSSelectorFromString(name)),
              let encoding = method_getTypeEncoding(method) else {
            return nil
        }
        return String(cString: encoding)
    }

    // MARK: - Events

    private func keyEvent(_ characters: String,
                          numericPad: Bool = true,
                          keyCode: Int) throws -> NSEvent {
        return try XCTUnwrap(NSEvent.keyEvent(with: .keyDown,
                                              location: .zero,
                                              modifierFlags: numericPad ? [.numericPad] : [],
                                              timestamp: 0,
                                              windowNumber: 0,
                                              context: nil,
                                              characters: characters,
                                              charactersIgnoringModifiers: characters,
                                              isARepeat: false,
                                              keyCode: UInt16(keyCode)))
    }

    // Arrow keys arrive with the numeric keypad flag set.
    private func upArrow() throws -> NSEvent {
        return try keyEvent(String(utf16CodeUnits: [UInt16(NSUpArrowFunctionKey)], count: 1),
                            keyCode: kVK_UpArrow)
    }

    private func downArrow() throws -> NSEvent {
        return try keyEvent(String(utf16CodeUnits: [UInt16(NSDownArrowFunctionKey)], count: 1),
                            keyCode: kVK_DownArrow)
    }

    private func leftArrow() throws -> NSEvent {
        return try keyEvent(String(utf16CodeUnits: [UInt16(NSLeftArrowFunctionKey)], count: 1),
                            keyCode: kVK_LeftArrow)
    }

    private func letterKey() throws -> NSEvent {
        return try keyEvent("a", numericPad: false, keyCode: kVK_ANSI_A)
    }

    // A scroll wheel event with the given vertical and horizontal deltas in
    // pixels. A positive vertical delta scrolls up.
    private func scroll(dy: Int32, dx: Int32 = 0) throws -> NSEvent {
        let cgEvent = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil,
                                            units: .pixel,
                                            wheelCount: 2,
                                            wheel1: dy,
                                            wheel2: dx,
                                            wheel3: 0))
        let event = try XCTUnwrap(NSEvent(cgEvent: cgEvent))
        XCTAssertEqual(event.scrollingDeltaY, CGFloat(dy))
        XCTAssertEqual(event.scrollingDeltaX, CGFloat(dx))
        return event
    }

    private func scrollUp() throws -> NSEvent { return try scroll(dy: 5) }
    private func scrollDown() throws -> NSEvent { return try scroll(dy: -5) }

    private func mouseDown() throws -> NSEvent {
        return try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown,
                                                location: .zero,
                                                modifierFlags: [],
                                                timestamp: 0,
                                                windowNumber: 0,
                                                context: nil,
                                                eventNumber: 0,
                                                clickCount: 1,
                                                pressure: 1))
    }

    private func key(_ inferrer: NSObject, _ event: NSEvent?) {
        (inferrer as AnyObject).keyDownBySelector?(event)
    }

    private func wheel(_ inferrer: NSObject, _ event: NSEvent?) {
        (inferrer as AnyObject).scrollWheelBySelector?(event)
    }

    private func otherMouseEvent(_ inferrer: NSObject, _ event: NSEvent?) {
        (inferrer as AnyObject).nonScrollWheelEventBySelector?(event)
    }

    private func firstResponderChanged(_ inferrer: NSObject) {
        (inferrer as AnyObject).firstResponderDidChangeBySelector?()
    }

    // Puts the inferrer into the frustrated state with a scroll up and an up
    // arrow, and checks that the delegate heard about it.
    private func frustrate(_ inferrer: NSObject) throws {
        wheel(inferrer, try scrollUp())
        key(inferrer, try upArrow())
        XCTAssertEqual(recorder.calls, [true])
    }

    // MARK: - The runtime interface

    func testClassIsFoundByItsRuntimeNameWithItsSuperclass() throws {
        let cls = try inferrerClass()
        XCTAssertTrue(class_getSuperclass(cls) === NSObject.self)
    }

    func testSelectorsAndEncodings() throws {
        let cls = try inferrerClass()
        XCTAssertEqual(instanceMethodEncoding(cls, "init"), "@16@0:8")
        XCTAssertEqual(instanceMethodEncoding(cls, "delegate"), "@16@0:8")
        XCTAssertEqual(instanceMethodEncoding(cls, "setDelegate:"), "v24@0:8@16")
        XCTAssertEqual(instanceMethodEncoding(cls, "firstResponderDidChange"), "v16@0:8")
        XCTAssertEqual(instanceMethodEncoding(cls, "keyDown:"), "v24@0:8@16")
        XCTAssertEqual(instanceMethodEncoding(cls, "nonScrollWheelEvent:"), "v24@0:8@16")
        XCTAssertEqual(instanceMethodEncoding(cls, "scrollWheel:"), "v24@0:8@16")
    }

    // The delegate protocol has one required instance method taking a BOOL,
    // and PTYMouseHandler adopts it.
    func testDelegateProtocol() throws {
        let proto = try XCTUnwrap(objc_getProtocol(delegateProtocolName))
        let description = protocol_getMethodDescription(
            proto,
            NSSelectorFromString("altScreenMouseScrollInferrerDidInferScrollingIntent:"),
            true,
            true)
        let types = try XCTUnwrap(description.types)
        XCTAssertEqual(String(cString: types), "v20@0:8B16")
        let nsObjectProtocol = try XCTUnwrap(objc_getProtocol("NSObject"))
        XCTAssertTrue(protocol_conformsToProtocol(proto, nsObjectProtocol))
        let mouseHandler: AnyClass = try XCTUnwrap(NSClassFromString("PTYMouseHandler"))
        XCTAssertTrue(class_conformsToProtocol(mouseHandler, proto))
    }

    // MARK: - The delegate

    func testDelegateIsNilInitiallyAndRoundTrips() throws {
        let inferrer = try inferrerClass().init()
        XCTAssertNil(delegate(inferrer))
        setDelegate(inferrer, recorder)
        XCTAssertTrue(delegate(inferrer) === recorder)
        setDelegate(inferrer, nil)
        XCTAssertNil(delegate(inferrer))
    }

    // MARK: - Starting to try

    func testScrollUpThenUpArrowStartsTrying() throws {
        let inferrer = try makeInferrer()
        wheel(inferrer, try scrollUp())
        XCTAssertEqual(recorder.calls, [])
        key(inferrer, try upArrow())
        XCTAssertEqual(recorder.calls, [true])
    }

    func testScrollDownThenDownArrowStartsTrying() throws {
        let inferrer = try makeInferrer()
        wheel(inferrer, try scrollDown())
        key(inferrer, try downArrow())
        XCTAssertEqual(recorder.calls, [true])
    }

    // After scrolling down, an up arrow counts too: the user may have
    // scrolled up, scrolled back down, and then pressed an arrow.
    func testScrollDownThenUpArrowStartsTrying() throws {
        let inferrer = try makeInferrer()
        wheel(inferrer, try scrollDown())
        key(inferrer, try upArrow())
        XCTAssertEqual(recorder.calls, [true])
    }

    // After scrolling up, only an up arrow counts. Any other key returns to
    // the initial state, where arrows mean nothing.
    func testScrollUpThenDownArrowDoesNotStartTrying() throws {
        let inferrer = try makeInferrer()
        wheel(inferrer, try scrollUp())
        key(inferrer, try downArrow())
        key(inferrer, try upArrow())
        XCTAssertEqual(recorder.calls, [])
    }

    func testScrollDownThenLeftArrowReturnsToTheStart() throws {
        let inferrer = try makeInferrer()
        wheel(inferrer, try scrollDown())
        key(inferrer, try leftArrow())
        key(inferrer, try downArrow())
        XCTAssertEqual(recorder.calls, [])
    }

    func testScrollThenLetterKeyReturnsToTheStart() throws {
        let inferrer = try makeInferrer()
        wheel(inferrer, try scrollUp())
        key(inferrer, try letterKey())
        key(inferrer, try upArrow())
        wheel(inferrer, try scrollDown())
        key(inferrer, try letterKey())
        key(inferrer, try downArrow())
        XCTAssertEqual(recorder.calls, [])
    }

    // Arrow keys without a scroll first mean nothing.
    func testArrowKeysAloneDoNothing() throws {
        let inferrer = try makeInferrer()
        key(inferrer, try upArrow())
        key(inferrer, try downArrow())
        key(inferrer, try letterKey())
        XCTAssertEqual(recorder.calls, [])
    }

    // An arrow key counts only when the event has the numeric keypad flag,
    // which macOS sets on arrow keys.
    func testArrowWithoutTheNumericPadFlagIsNotAnArrow() throws {
        let inferrer = try makeInferrer()
        wheel(inferrer, try scrollUp())
        key(inferrer, try keyEvent(String(utf16CodeUnits: [UInt16(NSUpArrowFunctionKey)], count: 1),
                                   numericPad: false,
                                   keyCode: kVK_UpArrow))
        key(inferrer, try upArrow())
        XCTAssertEqual(recorder.calls, [])
    }

    // An arrow key counts only when it produces exactly one character.
    func testArrowWithMoreThanOneCharacterIsNotAnArrow() throws {
        let up = String(utf16CodeUnits: [UInt16(NSUpArrowFunctionKey)], count: 1)
        let inferrer = try makeInferrer()
        wheel(inferrer, try scrollUp())
        key(inferrer, try keyEvent(up + up, keyCode: kVK_UpArrow))
        key(inferrer, try upArrow())
        XCTAssertEqual(recorder.calls, [])
    }

    // The latest vertical scroll decides the direction.
    func testTheLastScrollDirectionWins() throws {
        let inferrer = try makeInferrer()
        wheel(inferrer, try scrollDown())
        wheel(inferrer, try scrollUp())
        key(inferrer, try downArrow())
        XCTAssertEqual(recorder.calls, [])

        let other = try makeInferrer()
        wheel(other, try scrollUp())
        wheel(other, try scrollDown())
        key(other, try downArrow())
        XCTAssertEqual(recorder.calls, [true])
    }

    // A purely horizontal scroll returns to the initial state.
    func testHorizontalScrollReturnsToTheStart() throws {
        let inferrer = try makeInferrer()
        wheel(inferrer, try scrollUp())
        wheel(inferrer, try scroll(dy: 0, dx: 3))
        key(inferrer, try upArrow())
        XCTAssertEqual(recorder.calls, [])
    }

    // A scroll with no movement changes nothing.
    func testScrollWithoutMovementChangesNothing() throws {
        let inferrer = try makeInferrer()
        wheel(inferrer, try scrollUp())
        wheel(inferrer, try scroll(dy: 0, dx: 0))
        key(inferrer, try upArrow())
        XCTAssertEqual(recorder.calls, [true])
    }

    // A vertical scroll that also moves sideways still counts as vertical.
    func testDiagonalScrollCountsAsVertical() throws {
        let inferrer = try makeInferrer()
        wheel(inferrer, try scroll(dy: 4, dx: 9))
        key(inferrer, try upArrow())
        XCTAssertEqual(recorder.calls, [true])
    }

    func testOtherMouseEventReturnsToTheStart() throws {
        let inferrer = try makeInferrer()
        wheel(inferrer, try scrollUp())
        otherMouseEvent(inferrer, try mouseDown())
        key(inferrer, try upArrow())
        XCTAssertEqual(recorder.calls, [])
    }

    func testFirstResponderChangeReturnsToTheStart() throws {
        let inferrer = try makeInferrer()
        wheel(inferrer, try scrollDown())
        firstResponderChanged(inferrer)
        key(inferrer, try downArrow())
        XCTAssertEqual(recorder.calls, [])
    }

    // MARK: - While trying

    // Vertical arrows keep the user in the trying state, and scrolling is
    // ignored there; the next other key ends it.
    func testVerticalArrowsAndScrollsKeepTrying() throws {
        let inferrer = try makeInferrer()
        try frustrate(inferrer)
        key(inferrer, try upArrow())
        key(inferrer, try downArrow())
        wheel(inferrer, try scrollDown())
        wheel(inferrer, try scroll(dy: 0, dx: 3))
        wheel(inferrer, try scrollUp())
        XCTAssertEqual(recorder.calls, [true])
        key(inferrer, try letterKey())
        XCTAssertEqual(recorder.calls, [true, false])
    }

    func testLeftArrowStopsTrying() throws {
        let inferrer = try makeInferrer()
        try frustrate(inferrer)
        key(inferrer, try leftArrow())
        XCTAssertEqual(recorder.calls, [true, false])
    }

    func testOtherMouseEventStopsTrying() throws {
        let inferrer = try makeInferrer()
        try frustrate(inferrer)
        otherMouseEvent(inferrer, try mouseDown())
        XCTAssertEqual(recorder.calls, [true, false])
        otherMouseEvent(inferrer, try mouseDown())
        XCTAssertEqual(recorder.calls, [true, false])
    }

    func testFirstResponderChangeStopsTrying() throws {
        let inferrer = try makeInferrer()
        try frustrate(inferrer)
        firstResponderChanged(inferrer)
        firstResponderChanged(inferrer)
        XCTAssertEqual(recorder.calls, [true, false])
    }

    // A nil key event is not an arrow, so it ends the trying state; a nil
    // scroll event moves nowhere.
    func testNilEventsAreTolerated() throws {
        let inferrer = try makeInferrer()
        wheel(inferrer, nil)
        key(inferrer, nil)
        otherMouseEvent(inferrer, nil)
        XCTAssertEqual(recorder.calls, [])
        wheel(inferrer, try scrollUp())
        wheel(inferrer, nil)
        key(inferrer, try upArrow())
        XCTAssertEqual(recorder.calls, [true])
        key(inferrer, nil)
        XCTAssertEqual(recorder.calls, [true, false])
    }

    // MARK: - Only once

    // The inferrer reports that the user started trying at most once, so
    // that the app does not keep cancelling what it does about it.
    func testStartsTryingOnlyOnce() throws {
        let inferrer = try makeInferrer()
        try frustrate(inferrer)
        key(inferrer, try letterKey())
        XCTAssertEqual(recorder.calls, [true, false])
        wheel(inferrer, try scrollUp())
        key(inferrer, try upArrow())
        wheel(inferrer, try scrollDown())
        key(inferrer, try downArrow())
        key(inferrer, try letterKey())
        otherMouseEvent(inferrer, try mouseDown())
        firstResponderChanged(inferrer)
        XCTAssertEqual(recorder.calls, [true, false])
    }

    // Each inferrer has its own memory of having reported.
    func testEachInferrerReportsOnce() throws {
        let one = try makeInferrer()
        try frustrate(one)
        let two = try makeInferrer()
        wheel(two, try scrollDown())
        key(two, try upArrow())
        XCTAssertEqual(recorder.calls, [true, true])
    }

    // With no delegate the inferrer still enters the trying state and
    // remembers that it did: a delegate set afterwards hears only that the
    // user stopped, and never that a user started again.
    func testWithoutADelegateTheStateStillChanges() throws {
        let inferrer = try inferrerClass().init()
        wheel(inferrer, try scrollUp())
        key(inferrer, try upArrow())
        setDelegate(inferrer, recorder)
        key(inferrer, try letterKey())
        XCTAssertEqual(recorder.calls, [false])
        wheel(inferrer, try scrollUp())
        key(inferrer, try upArrow())
        XCTAssertEqual(recorder.calls, [false])
    }
}
