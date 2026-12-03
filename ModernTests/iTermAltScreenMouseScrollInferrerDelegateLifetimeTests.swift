//
//  iTermAltScreenMouseScrollInferrerDelegateLifetimeTests.swift
//  ModernTests
//
//  Lifetime tests for the delegate reference of
//  iTermAltScreenMouseScrollInferrer. The inferrer does not keep its delegate
//  alive: PTYMouseHandler owns the inferrer and is its delegate. The
//  reference is weak, so once the delegate has begun to deallocate the
//  inferrer reads it as nil and sends it nothing, and a delegate that is gone
//  is never messaged through a stale pointer.
//
//  Everything goes through the Objective-C runtime: the class is found by
//  name, made with -init, and its members are sent by selector.
//

import XCTest
import Carbon.HIToolbox
import ObjectiveC

// The inferrer's selectors that these tests send, by name through AnyObject.
@objc private protocol AltScreenMouseScrollInferrerLifetimeSelectors {
    @objc(delegate)
    func delegateBySelector() -> AnyObject?

    @objc(setDelegate:)
    func setDelegateBySelector(_ delegate: AnyObject?)

    @objc(firstResponderDidChange)
    func firstResponderDidChangeBySelector()

    @objc(keyDown:)
    func keyDownBySelector(_ event: NSEvent?)

    @objc(scrollWheel:)
    func scrollWheelBySelector(_ event: NSEvent?)
}

// Collects the delegate calls of one or more delegates, true for “started
// trying” and false for “stopped trying”. It outlives the delegates that
// write to it, so what a delegate heard can be read after it is gone.
private final class AltScreenMouseScrollInferrerCallLog {
    var calls: [Bool] = []
}

// A delegate that records each call in a shared log. Like PTYMouseHandler,
// it may own the inferrer it is the delegate of; when it does, it tells the
// inferrer that the first responder changed while it is being deallocated,
// which makes an inferrer in the trying state report that the user stopped.
private final class AltScreenMouseScrollInferrerLoggingDelegate: NSObject {
    private let log: AltScreenMouseScrollInferrerCallLog
    var ownedInferrer: NSObject?

    init(log: AltScreenMouseScrollInferrerCallLog) {
        self.log = log
    }

    deinit {
        if let ownedInferrer {
            (ownedInferrer as AnyObject).firstResponderDidChangeBySelector()
        }
    }

    @objc(altScreenMouseScrollInferrerDidInferScrollingIntent:)
    func didInferScrollingIntent(_ isTrying: Bool) {
        log.calls.append(isTrying)
    }
}

final class iTermAltScreenMouseScrollInferrerDelegateLifetimeTests: XCTestCase {
    private let unitClassName = "iTermAltScreenMouseScrollInferrer"
    private let delegateProtocolName = "iTermAltScreenMouseScrollInferrerDelegate"

    private func makeInferrer() throws -> NSObject {
        let cls = try XCTUnwrap(NSClassFromString(unitClassName) as? NSObject.Type)
        return cls.init()
    }

    private func setDelegate(_ inferrer: NSObject, _ delegate: AnyObject?) {
        (inferrer as AnyObject).setDelegateBySelector(delegate)
    }

    private func delegate(_ inferrer: NSObject) -> AnyObject? {
        return (inferrer as AnyObject).delegateBySelector()
    }

    private func arrowEvent(_ key: Int, keyCode: Int) throws -> NSEvent {
        let characters = String(utf16CodeUnits: [UInt16(key)], count: 1)
        return try XCTUnwrap(NSEvent.keyEvent(with: .keyDown,
                                              location: .zero,
                                              modifierFlags: [.numericPad],
                                              timestamp: 0,
                                              windowNumber: 0,
                                              context: nil,
                                              characters: characters,
                                              charactersIgnoringModifiers: characters,
                                              isARepeat: false,
                                              keyCode: UInt16(keyCode)))
    }

    private func scrollUpEvent() throws -> NSEvent {
        let cgEvent = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil,
                                            units: .pixel,
                                            wheelCount: 1,
                                            wheel1: 5,
                                            wheel2: 0,
                                            wheel3: 0))
        let event = try XCTUnwrap(NSEvent(cgEvent: cgEvent))
        XCTAssertGreaterThan(event.scrollingDeltaY, 0)
        return event
    }

    // A scroll up followed by an up arrow puts the inferrer in the trying
    // state, which it reports to its delegate.
    private func frustrate(_ inferrer: NSObject) throws {
        (inferrer as AnyObject).scrollWheelBySelector(try scrollUpEvent())
        (inferrer as AnyObject).keyDownBySelector(try arrowEvent(NSUpArrowFunctionKey,
                                                                 keyCode: kVK_UpArrow))
    }

    // The delegate property is nonatomic and weak, typed with the delegate
    // protocol, and neither retained nor copied.
    func testDelegatePropertyIsWeak() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        let property = try XCTUnwrap(class_getProperty(cls, "delegate"))
        let attributes = try XCTUnwrap(property_getAttributes(property))
        let parts = String(cString: attributes).split(separator: ",").map(String.init)
        XCTAssertEqual(parts.first, "T@\"<\(delegateProtocolName)>\"")
        XCTAssertTrue(parts.contains("W"), parts.joined(separator: ","))
        XCTAssertTrue(parts.contains("N"), parts.joined(separator: ","))
        for letter in ["R", "&", "C"] {
            XCTAssertFalse(parts.contains(letter), parts.joined(separator: ","))
        }
    }

    // A delegate that owns the inferrer and makes it report while the
    // delegate is being deallocated hears nothing: by then the inferrer
    // reads its delegate as nil.
    func testDelegateBeingDeallocatedIsNotMessaged() throws {
        let log = AltScreenMouseScrollInferrerCallLog()
        let inferrer = try makeInferrer()
        weak var weakDelegate: AltScreenMouseScrollInferrerLoggingDelegate?
        try autoreleasepool {
            let delegate = AltScreenMouseScrollInferrerLoggingDelegate(log: log)
            weakDelegate = delegate
            delegate.ownedInferrer = inferrer
            setDelegate(inferrer, delegate)
            try frustrate(inferrer)
            XCTAssertEqual(log.calls, [true])
        }
        XCTAssertNil(weakDelegate)
        XCTAssertEqual(log.calls, [true])
    }

    // The inferrer does not keep its delegate alive, and reads it as nil
    // once it is deallocated, so the inferrer can go on receiving events.
    func testDelegateIsNotRetainedAndReadsNilOnceDeallocated() throws {
        let log = AltScreenMouseScrollInferrerCallLog()
        let inferrer = try makeInferrer()
        weak var weakDelegate: AltScreenMouseScrollInferrerLoggingDelegate?
        autoreleasepool {
            let delegate = AltScreenMouseScrollInferrerLoggingDelegate(log: log)
            weakDelegate = delegate
            setDelegate(inferrer, delegate)
            XCTAssertTrue(self.delegate(inferrer) === delegate)
        }
        XCTAssertNil(weakDelegate)
        XCTAssertNil(delegate(inferrer))
        try frustrate(inferrer)
        (inferrer as AnyObject).firstResponderDidChangeBySelector()
        XCTAssertEqual(log.calls, [])
    }
}
