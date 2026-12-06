//
//  iTermFlagsChangedNotificationTests.swift
//  ModernTests
//
//  Characterization tests for iTermFlagsChangedNotification, a subclass of
//  iTermBaseNotification that carries the flags-changed event iTermApplication
//  receives when a modifier key goes up or down. The event tap and two
//  settings windows subscribe to it. The base class delivers a post
//  synchronously, on the posting thread, to each block subscribed through the
//  posting instance's own class, while the block's owner is alive. The class
//  methods are sent by selector through AnyObject, the way Objective-C
//  reaches them.
//

import AppKit
import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

// The class methods of the notification's class, sent by name through
// AnyObject. The Swift names are unique to this file so that dynamic lookup
// finds only these declarations.
@objc private protocol FlagsChangedNotificationSelectors {
    @objc(notificationWithEvent:)
    func flagsChangedNotificationTest_make(withEvent event: NSEvent) -> AnyObject

    @objc(subscribe:block:)
    func flagsChangedNotificationTest_subscribe(_ owner: NSObject,
                                                block: @escaping (AnyObject) -> Void)
}

// A subclass that adds nothing, used to show that the factory makes an
// instance of the class it is sent to and that posts are delivered by class.
private class FlagsChangedNotificationSubclass: iTermFlagsChangedNotification {}

final class iTermFlagsChangedNotificationTests: XCTestCase {
    private let unitClassName = "iTermFlagsChangedNotification"

    private func classMethodEncoding(_ cls: AnyClass, _ name: String) -> String? {
        guard let method = class_getClassMethod(cls, NSSelectorFromString(name)),
              let encoding = method_getTypeEncoding(method) else {
            return nil
        }
        return String(cString: encoding)
    }

    private func instanceMethodEncoding(_ cls: AnyClass, _ name: String) -> String? {
        guard let method = class_getInstanceMethod(cls, NSSelectorFromString(name)),
              let encoding = method_getTypeEncoding(method) else {
            return nil
        }
        return String(cString: encoding)
    }

    private func flagsChangedEvent(_ flags: NSEvent.ModifierFlags, keyCode: UInt16 = 56) throws -> NSEvent {
        return try XCTUnwrap(NSEvent.keyEvent(with: .flagsChanged,
                                              location: .zero,
                                              modifierFlags: flags,
                                              timestamp: 0,
                                              windowNumber: 0,
                                              context: nil,
                                              characters: "",
                                              charactersIgnoringModifiers: "",
                                              isARepeat: false,
                                              keyCode: keyCode))
    }

    private func make(_ cls: AnyClass, event: NSEvent) throws -> iTermFlagsChangedNotification {
        let made = (cls as AnyObject).flagsChangedNotificationTest_make?(withEvent: event)
        return try XCTUnwrap(made as? iTermFlagsChangedNotification)
    }

    private func subscribe(_ cls: AnyClass,
                           _ owner: NSObject,
                           _ block: @escaping (iTermFlagsChangedNotification) -> Void) throws {
        let sent: Void? = (cls as AnyObject).flagsChangedNotificationTest_subscribe?(owner) { object in
            guard let notification = object as? iTermFlagsChangedNotification else {
                XCTFail("Delivered \(object)")
                return
            }
            block(notification)
        }
        XCTAssertNotNil(sent)
    }

    // MARK: - The runtime interface

    func testClassIsFoundByItsRuntimeName() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        XCTAssertTrue(cls.superclass() === iTermBaseNotification.self)
    }

    func testSelectorsAndEncodings() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        XCTAssertEqual(classMethodEncoding(cls, "notificationWithEvent:"), "@24@0:8@16")
        XCTAssertEqual(classMethodEncoding(cls, "subscribe:block:"), "v32@0:8@16@?24")
        XCTAssertEqual(instanceMethodEncoding(cls, "event"), "@16@0:8")
    }

    // The header declares the event readonly, but the class sets it through
    // a setter of its own, so the runtime lists it as a strong read-write
    // property.
    func testEventHasASetterInTheRuntime() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        XCTAssertEqual(instanceMethodEncoding(cls, "setEvent:"), "v24@0:8@16")
        let property = try XCTUnwrap(class_getProperty(cls, "event"))
        let attributes = try XCTUnwrap(property_getAttributes(property))
        let parts = String(cString: attributes).split(separator: ",").map(String.init)
        XCTAssertEqual(parts.first, "T@\"NSEvent\"")
        XCTAssertFalse(parts.contains("R"), "\(parts)")
        XCTAssertTrue(parts.contains("&"), "\(parts)")
    }

    // MARK: - The factory

    func testFactoryKeepsTheEvent() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        let event = try flagsChangedEvent([.shift])
        let notification = try make(cls, event: event)
        XCTAssertTrue(type(of: notification) == iTermFlagsChangedNotification.self)
        XCTAssertTrue(notification.event === event)
        XCTAssertEqual(notification.event.modifierFlags.intersection(.deviceIndependentFlagsMask), [.shift])
    }

    func testEachFactoryCallMakesANewInstance() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        let event = try flagsChangedEvent([.command])
        let first = try make(cls, event: event)
        let second = try make(cls, event: event)
        XCTAssertFalse(first === second)
    }

    func testFactorySentToASubclassMakesAnInstanceOfTheSubclass() throws {
        let event = try flagsChangedEvent([.option])
        let notification = try make(FlagsChangedNotificationSubclass.self, event: event)
        XCTAssertTrue(type(of: notification) == FlagsChangedNotificationSubclass.self)
        XCTAssertTrue(notification.event === event)
    }

    // MARK: - Subscribing and posting

    func testPostReachesSubscriberSynchronouslyWithThePostedInstance() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        let owner = NSObject()
        var received = [iTermFlagsChangedNotification]()
        try subscribe(cls, owner) { received.append($0) }
        let event = try flagsChangedEvent([.control])
        let notification = try make(cls, event: event)
        notification.post()
        XCTAssertEqual(received.count, 1)
        XCTAssertTrue(received.first === notification)
        XCTAssertTrue(received.first?.event === event)
        withExtendedLifetime(owner) {}
    }

    func testEverySubscriberHearsEveryPostInOrder() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        let firstOwner = NSObject()
        let secondOwner = NSObject()
        var heardByFirst = [UInt16]()
        var heardBySecond = [UInt16]()
        try subscribe(cls, firstOwner) { heardByFirst.append($0.event.keyCode) }
        try subscribe(cls, secondOwner) { heardBySecond.append($0.event.keyCode) }
        try make(cls, event: flagsChangedEvent([.shift], keyCode: 56)).post()
        try make(cls, event: flagsChangedEvent([], keyCode: 60)).post()
        XCTAssertEqual(heardByFirst, [56, 60])
        XCTAssertEqual(heardBySecond, [56, 60])
        withExtendedLifetime([firstOwner, secondOwner]) {}
    }

    func testSubscriberIsNotCalledAfterItsOwnerIsGone() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        var calls = 0
        weak var weakOwner: NSObject?
        try autoreleasepool {
            let owner = NSObject()
            weakOwner = owner
            try subscribe(cls, owner) { _ in calls += 1 }
        }
        XCTAssertNil(weakOwner)
        try make(cls, event: flagsChangedEvent([])).post()
        XCTAssertEqual(calls, 0)
    }

    // Posts are delivered to the blocks subscribed through the posting
    // instance's own class.
    func testSubscriptionsAreByTheReceivingClass() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        let baseOwner = NSObject()
        let subclassOwner = NSObject()
        var heardByBase = [UInt16]()
        var heardBySubclass = [UInt16]()
        try subscribe(cls, baseOwner) { heardByBase.append($0.event.keyCode) }
        try subscribe(FlagsChangedNotificationSubclass.self, subclassOwner) {
            heardBySubclass.append($0.event.keyCode)
            XCTAssertTrue(type(of: $0) == FlagsChangedNotificationSubclass.self)
        }
        try make(cls, event: flagsChangedEvent([], keyCode: 1)).post()
        try make(FlagsChangedNotificationSubclass.self, event: flagsChangedEvent([], keyCode: 2)).post()
        XCTAssertEqual(heardByBase, [1])
        XCTAssertEqual(heardBySubclass, [2])
        withExtendedLifetime([baseOwner, subclassOwner]) {}
    }
}
