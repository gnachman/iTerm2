//
//  iTermSearchQueryDidChangeNotificationTests.swift
//  ModernTests
//
//  Characterization tests for iTermSearchQueryDidChangeNotification, a
//  subclass of iTermBaseNotification that iTermFindPasteboard posts when the
//  shared find string may have changed. It carries the object that asked for
//  the post, which is often nil (for example when a window becomes key or the
//  search history is erased), and whether iTerm2 itself made the change
//  rather than another app writing the find pasteboard. A subscriber's block
//  gets those two values rather than the notification.
//  The base class delivers a post synchronously, on the posting thread, to
//  each block subscribed through the posting instance's own class, while the
//  block's owner is alive. The class methods are sent by selector through
//  AnyObject, the way Objective-C reaches them.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

// The class methods of the notification's class, sent by name through
// AnyObject. The Swift names are unique to this file so that dynamic lookup
// finds only these declarations.
@objc private protocol SearchQueryDidChangeNotificationSelectors {
    @objc(notificationWithSender:internallyGenerated:)
    func searchQueryDidChangeTest_make(withSender sender: Any?, internallyGenerated: Bool) -> AnyObject

    @objc(subscribe:block:)
    func searchQueryDidChangeTest_subscribe(_ owner: NSObject,
                                            block: @escaping (Any?, Bool) -> Void)
}

// A subclass that adds nothing, used to show that the factory makes an
// instance of the class it is sent to and that posts are delivered by class.
private class SearchQueryDidChangeNotificationSubclass: iTermSearchQueryDidChangeNotification {}

final class iTermSearchQueryDidChangeNotificationTests: XCTestCase {
    private let unitClassName = "iTermSearchQueryDidChangeNotification"

    private struct Delivery {
        var sender: AnyObject?
        var internallyGenerated: Bool
    }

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

    private func attributes(_ cls: AnyClass, _ name: String) throws -> [String] {
        let property = try XCTUnwrap(class_getProperty(cls, name))
        let attributes = try XCTUnwrap(property_getAttributes(property))
        return String(cString: attributes).split(separator: ",").map(String.init)
    }

    private func make(_ cls: AnyClass,
                      sender: Any?,
                      internallyGenerated: Bool) throws -> iTermSearchQueryDidChangeNotification {
        let made = (cls as AnyObject).searchQueryDidChangeTest_make?(withSender: sender,
                                                                     internallyGenerated: internallyGenerated)
        return try XCTUnwrap(made as? iTermSearchQueryDidChangeNotification)
    }

    private func subscribe(_ cls: AnyClass,
                           _ owner: NSObject,
                           _ block: @escaping (Any?, Bool) -> Void) {
        let sent: Void? = (cls as AnyObject).searchQueryDidChangeTest_subscribe?(owner, block: block)
        XCTAssertNotNil(sent)
    }

    // MARK: - The runtime interface

    func testClassIsFoundByItsRuntimeName() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        XCTAssertTrue(cls.superclass() === iTermBaseNotification.self)
    }

    func testSelectorsAndEncodings() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        XCTAssertEqual(classMethodEncoding(cls, "notificationWithSender:internallyGenerated:"), "@28@0:8@16B24")
        XCTAssertEqual(classMethodEncoding(cls, "subscribe:block:"), "v32@0:8@16@?24")
        XCTAssertEqual(instanceMethodEncoding(cls, "sender"), "@16@0:8")
        XCTAssertEqual(instanceMethodEncoding(cls, "setSender:"), "v24@0:8@16")
        XCTAssertEqual(instanceMethodEncoding(cls, "internallyGenerated"), "B16@0:8")
        XCTAssertEqual(instanceMethodEncoding(cls, "setInternallyGenerated:"), "v20@0:8B16")
    }

    func testPropertyAttributes() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        let sender = try attributes(cls, "sender")
        XCTAssertEqual(sender.first, "T@")
        XCTAssertTrue(sender.contains("&"), "\(sender)")
        XCTAssertFalse(sender.contains("R"), "\(sender)")
        let internallyGenerated = try attributes(cls, "internallyGenerated")
        XCTAssertEqual(internallyGenerated.first, "TB")
        XCTAssertFalse(internallyGenerated.contains("R"), "\(internallyGenerated)")
    }

    // MARK: - The factory and the properties

    func testFactoryKeepsTheSenderAndTheFlag() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        let sender = NSObject()
        let notification = try make(cls, sender: sender, internallyGenerated: true)
        XCTAssertTrue(type(of: notification) == iTermSearchQueryDidChangeNotification.self)
        XCTAssertTrue(notification.sender as? NSObject === sender)
        XCTAssertTrue(notification.internallyGenerated)
    }

    func testFactoryKeepsANilSender() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        let notification = try make(cls, sender: nil, internallyGenerated: false)
        XCTAssertNil(notification.sender)
        XCTAssertFalse(notification.internallyGenerated)
    }

    func testPropertiesCanBeChangedAfterTheFactory() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        let notification = try make(cls, sender: nil, internallyGenerated: false)
        let sender = NSObject()
        notification.sender = sender
        notification.internallyGenerated = true
        XCTAssertTrue(notification.sender as? NSObject === sender)
        XCTAssertTrue(notification.internallyGenerated)
        notification.sender = nil
        XCTAssertNil(notification.sender)
    }

    func testFactorySentToASubclassMakesAnInstanceOfTheSubclass() throws {
        let notification = try make(SearchQueryDidChangeNotificationSubclass.self,
                                    sender: nil,
                                    internallyGenerated: true)
        XCTAssertTrue(type(of: notification) == SearchQueryDidChangeNotificationSubclass.self)
        XCTAssertTrue(notification.internallyGenerated)
    }

    // MARK: - Subscribing and posting

    func testSubscriberGetsTheSenderAndTheFlagSynchronously() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        let owner = NSObject()
        var deliveries = [Delivery]()
        subscribe(cls, owner) { sender, internallyGenerated in
            deliveries.append(Delivery(sender: sender as? NSObject, internallyGenerated: internallyGenerated))
        }
        let sender = NSObject()
        try make(cls, sender: sender, internallyGenerated: true).post()
        try make(cls, sender: nil, internallyGenerated: false).post()
        XCTAssertEqual(deliveries.count, 2)
        XCTAssertTrue(deliveries.first?.sender === sender)
        XCTAssertEqual(deliveries.first?.internallyGenerated, true)
        XCTAssertNil(deliveries.last?.sender)
        XCTAssertEqual(deliveries.last?.internallyGenerated, false)
        withExtendedLifetime(owner) {}
    }

    // The block is given the values the notification holds when it is
    // posted, not when it was made.
    func testSubscriberGetsTheValuesHeldAtPostTime() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        let owner = NSObject()
        var deliveries = [Delivery]()
        subscribe(cls, owner) { sender, internallyGenerated in
            deliveries.append(Delivery(sender: sender as? NSObject, internallyGenerated: internallyGenerated))
        }
        let notification = try make(cls, sender: nil, internallyGenerated: false)
        let later = NSObject()
        notification.sender = later
        notification.internallyGenerated = true
        notification.post()
        XCTAssertEqual(deliveries.count, 1)
        XCTAssertTrue(deliveries.first?.sender === later)
        XCTAssertEqual(deliveries.first?.internallyGenerated, true)
        withExtendedLifetime(owner) {}
    }

    func testSubscriberIsNotCalledAfterItsOwnerIsGone() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        var calls = 0
        weak var weakOwner: NSObject?
        autoreleasepool {
            let owner = NSObject()
            weakOwner = owner
            subscribe(cls, owner) { _, _ in calls += 1 }
        }
        XCTAssertNil(weakOwner)
        try make(cls, sender: nil, internallyGenerated: false).post()
        XCTAssertEqual(calls, 0)
    }

    // Posts are delivered to the blocks subscribed through the posting
    // instance's own class.
    func testSubscriptionsAreByTheReceivingClass() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        let baseOwner = NSObject()
        let subclassOwner = NSObject()
        var heardByBase = [Bool]()
        var heardBySubclass = [Bool]()
        subscribe(cls, baseOwner) { _, flag in heardByBase.append(flag) }
        subscribe(SearchQueryDidChangeNotificationSubclass.self, subclassOwner) { _, flag in
            heardBySubclass.append(flag)
        }
        try make(cls, sender: nil, internallyGenerated: true).post()
        try make(SearchQueryDidChangeNotificationSubclass.self, sender: nil, internallyGenerated: false).post()
        XCTAssertEqual(heardByBase, [true])
        XCTAssertEqual(heardBySubclass, [false])
        withExtendedLifetime([baseOwner, subclassOwner]) {}
    }
}
