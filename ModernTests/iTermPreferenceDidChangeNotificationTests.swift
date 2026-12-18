//
//  iTermPreferenceDidChangeNotificationTests.swift
//  ModernTests
//
//  Characterization tests for iTermPreferenceDidChangeNotification, a
//  subclass of iTermBaseNotification that iTermPreferences posts when a
//  global setting changes. It carries the setting's key and its new value,
//  which is nil when the setting was removed. Settings panes, tabs, tmux and
//  the status bar subscribe with a block, and PTYTab subscribes with a
//  selector. The base class delivers a post synchronously, on the posting
//  thread, to each subscription made through the posting instance's own
//  class, while the subscription's owner is alive. The class methods are
//  sent by selector through AnyObject, the way Objective-C reaches them.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

// The class methods of the notification's class, sent by name through
// AnyObject. The Swift names are unique to this file so that dynamic lookup
// finds only these declarations.
@objc private protocol PreferenceDidChangeNotificationSelectors {
    @objc(notificationWithKey:value:)
    func preferenceDidChangeTest_make(withKey key: NSString, value: Any?) -> AnyObject

    @objc(subscribe:block:)
    func preferenceDidChangeTest_subscribe(_ owner: NSObject,
                                           block: @escaping (AnyObject) -> Void)
}

// A subclass that adds nothing, used to show that the factory makes an
// instance of the class it is sent to and that posts are delivered by class.
private class PreferenceDidChangeNotificationSubclass: iTermPreferenceDidChangeNotification {}

// An owner that subscribes by selector, as PTYTab does.
private class PreferenceSelectorOwner: NSObject {
    var received = [iTermPreferenceDidChangeNotification]()

    @objc func preferenceDidChange(_ notification: iTermPreferenceDidChangeNotification) {
        received.append(notification)
    }
}

final class iTermPreferenceDidChangeNotificationTests: XCTestCase {
    private let unitClassName = "iTermPreferenceDidChangeNotification"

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

    private func make(_ cls: AnyClass, key: NSString, value: Any?) throws -> iTermPreferenceDidChangeNotification {
        let made = (cls as AnyObject).preferenceDidChangeTest_make?(withKey: key, value: value)
        return try XCTUnwrap(made as? iTermPreferenceDidChangeNotification)
    }

    private func subscribe(_ cls: AnyClass,
                           _ owner: NSObject,
                           _ block: @escaping (iTermPreferenceDidChangeNotification) -> Void) throws {
        let sent: Void? = (cls as AnyObject).preferenceDidChangeTest_subscribe?(owner) { object in
            guard let notification = object as? iTermPreferenceDidChangeNotification else {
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
        XCTAssertEqual(classMethodEncoding(cls, "notificationWithKey:value:"), "@32@0:8@16@24")
        XCTAssertEqual(classMethodEncoding(cls, "subscribe:block:"), "v32@0:8@16@?24")
        XCTAssertEqual(instanceMethodEncoding(cls, "key"), "@16@0:8")
        XCTAssertEqual(instanceMethodEncoding(cls, "value"), "@16@0:8")
    }

    // The header declares both properties readonly, but the class sets them
    // through setters of its own, so the runtime lists them as read-write.
    func testKeyAndValueHaveSettersInTheRuntime() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        XCTAssertEqual(instanceMethodEncoding(cls, "setKey:"), "v24@0:8@16")
        XCTAssertEqual(instanceMethodEncoding(cls, "setValue:"), "v24@0:8@16")
        let key = try attributes(cls, "key")
        XCTAssertEqual(key.first, "T@\"NSString\"")
        XCTAssertFalse(key.contains("R"), "\(key)")
        let value = try attributes(cls, "value")
        XCTAssertEqual(value.first, "T@")
        XCTAssertFalse(value.contains("R"), "\(value)")
        XCTAssertTrue(value.contains("&"), "\(value)")
    }

    // MARK: - The factory

    func testFactoryKeepsTheKeyAndValue() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        let notification = try make(cls, key: "TabViewType", value: NSNumber(value: 3))
        XCTAssertTrue(type(of: notification) == iTermPreferenceDidChangeNotification.self)
        XCTAssertEqual(notification.key, "TabViewType")
        XCTAssertEqual(notification.value as? NSNumber, NSNumber(value: 3))
    }

    // A setting that was removed is posted with a nil value.
    func testFactoryKeepsANilValue() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        let notification = try make(cls, key: "Removed", value: nil)
        XCTAssertEqual(notification.key, "Removed")
        XCTAssertNil(notification.value)
    }

    // The value is the very object that was posted, so a mutable collection
    // stays shared.
    func testValueIsTheSameObject() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        let value = NSMutableArray(array: ["a", "b"])
        let notification = try make(cls, key: "List", value: value)
        let read = try XCTUnwrap(notification.value as? NSMutableArray)
        XCTAssertTrue(read === value)
    }

    func testValueOfAnyClassIsKept() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        let string = try make(cls, key: "S", value: "text" as NSString)
        XCTAssertEqual(string.value as? String, "text")
        let dictionary = try make(cls, key: "D", value: ["k": 1] as NSDictionary)
        XCTAssertEqual(dictionary.value as? NSDictionary, ["k": 1] as NSDictionary)
        let null = try make(cls, key: "N", value: NSNull())
        XCTAssertTrue(null.value is NSNull)
    }

    func testKeyKeepsNonASCIIText() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        let notification = try make(cls, key: "Clé ☃", value: nil)
        XCTAssertEqual(notification.key, "Clé ☃")
    }

    func testFactorySentToASubclassMakesAnInstanceOfTheSubclass() throws {
        let notification = try make(PreferenceDidChangeNotificationSubclass.self, key: "K", value: nil)
        XCTAssertTrue(type(of: notification) == PreferenceDidChangeNotificationSubclass.self)
        XCTAssertEqual(notification.key, "K")
    }

    // MARK: - Subscribing and posting

    func testPostReachesSubscriberSynchronouslyWithThePostedInstance() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        let owner = NSObject()
        var received = [iTermPreferenceDidChangeNotification]()
        try subscribe(cls, owner) { received.append($0) }
        let notification = try make(cls, key: "Key", value: NSNumber(value: true))
        notification.post()
        XCTAssertEqual(received.count, 1)
        XCTAssertTrue(received.first === notification)
        XCTAssertEqual(received.first?.key, "Key")
        withExtendedLifetime(owner) {}
    }

    func testSubscribeBySelectorReachesTheOwner() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        let owner = PreferenceSelectorOwner()
        iTermPreferenceDidChangeNotification.subscribe(owner,
                                                       selector: #selector(PreferenceSelectorOwner.preferenceDidChange(_:)))
        let notification = try make(cls, key: "ByName", value: nil)
        notification.post()
        XCTAssertEqual(owner.received.count, 1)
        XCTAssertTrue(owner.received.first === notification)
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
        try make(cls, key: "Nobody", value: nil).post()
        XCTAssertEqual(calls, 0)
    }

    // Posts are delivered to the blocks subscribed through the posting
    // instance's own class.
    func testSubscriptionsAreByTheReceivingClass() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        let baseOwner = NSObject()
        let subclassOwner = NSObject()
        var heardByBase = [String]()
        var heardBySubclass = [String]()
        try subscribe(cls, baseOwner) { heardByBase.append($0.key) }
        try subscribe(PreferenceDidChangeNotificationSubclass.self, subclassOwner) {
            heardBySubclass.append($0.key)
        }
        try make(cls, key: "base", value: nil).post()
        try make(PreferenceDidChangeNotificationSubclass.self, key: "sub", value: nil).post()
        XCTAssertEqual(heardByBase, ["base"])
        XCTAssertEqual(heardBySubclass, ["sub"])
        withExtendedLifetime([baseOwner, subclassOwner]) {}
    }
}
