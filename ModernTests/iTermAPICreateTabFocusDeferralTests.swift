//
//  iTermAPICreateTabFocusDeferralTests.swift
//  ModernTests
//
//  Characterization tests for iTermAPICreateTabFocusDeferral and its token
//  class, reached by their runtime names and sent their methods by selector.
//  APICreateTabFocusDeferralTests.m covers the version gate and the holding
//  and replaying of focus changes; these tests add the runtime interface, the
//  edge inputs (an empty connection, a missing token, a version with more
//  components or with characters outside ASCII), and the class and contents
//  of each replayed notification.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

// The deferral's methods, sent by selector.
@objc private protocol CreateTabFocusDeferralSelectors {
    @objc(libraryVersionIsAffected:)
    func libraryVersionIsAffectedBySelector(_ libraryVersion: NSString?) -> Bool

    @objc(beginCreateTabForConnectionGuid:libraryVersion:)
    func beginBySelector(_ connectionGuid: NSString?, libraryVersion: NSString?) -> NSObject?

    @objc(shouldHoldFocusNotificationForConnectionGuid:)
    func shouldHoldBySelector(_ connectionGuid: NSString?) -> Bool

    @objc(endCreateTabWithToken:selectedTabId:activeSessionId:replay:)
    func endBySelector(_ token: NSObject?,
                       selectedTabId: NSString?,
                       activeSessionId: NSString?,
                       replay: @escaping (NSObject, NSString) -> Void)
}

final class iTermAPICreateTabFocusDeferralTests: XCTestCase {
    private func deferralClass() throws -> AnyClass {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString("iTermAPICreateTabFocusDeferral"))
        return cls
    }

    private func makeDeferral() throws -> AnyObject {
        return try XCTUnwrap(try deferralClass() as? NSObject.Type).init()
    }

    private func isAffected(_ version: String?) throws -> Bool {
        let cls: AnyObject = try deferralClass()
        return try XCTUnwrap(cls.libraryVersionIsAffectedBySelector?(version as NSString?))
    }

    // Ends a create and returns each replayed notification with the
    // connection it was sent to.
    private func end(_ deferral: AnyObject,
                     token: NSObject?,
                     tab: String?,
                     session: String?) -> [(NSObject, String)] {
        var replayed = [(NSObject, String)]()
        deferral.endBySelector?(token,
                                selectedTabId: tab as NSString?,
                                activeSessionId: session as NSString?) { notification, guid in
            replayed.append((notification, guid as String))
        }
        return replayed
    }

    func testClassesAndSelectors() throws {
        let cls: AnyClass = try deferralClass()
        XCTAssertTrue(class_getSuperclass(cls) === NSObject.self)
        let classMethod = try XCTUnwrap(class_getClassMethod(cls, NSSelectorFromString("libraryVersionIsAffected:")))
        XCTAssertEqual(String(cString: try XCTUnwrap(method_getTypeEncoding(classMethod))), "B24@0:8@16")
        let methods = [
            "init": "@16@0:8",
            "beginCreateTabForConnectionGuid:libraryVersion:": "@32@0:8@16@24",
            "shouldHoldFocusNotificationForConnectionGuid:": "B24@0:8@16",
            "endCreateTabWithToken:selectedTabId:activeSessionId:replay:": "v48@0:8@16@24@32@?40",
        ]
        for (name, encoding) in methods {
            let method = try XCTUnwrap(class_getInstanceMethod(cls, NSSelectorFromString(name)), name)
            XCTAssertEqual(String(cString: try XCTUnwrap(method_getTypeEncoding(method), name)), encoding, name)
        }

        let tokenClass: AnyClass = try XCTUnwrap(NSClassFromString("iTermAPICreateTabFocusDeferralToken"))
        XCTAssertTrue(class_getSuperclass(tokenClass) === NSObject.self)
        for (name, encoding) in ["connectionGuid": "@16@0:8", "setConnectionGuid:": "v24@0:8@16"] {
            let method = try XCTUnwrap(class_getInstanceMethod(tokenClass, NSSelectorFromString(name)), name)
            XCTAssertEqual(String(cString: try XCTUnwrap(method_getTypeEncoding(method), name)), encoding, name)
        }
    }

    func testAVersionWithAThirdComponentInTheRangeIsAffected() throws {
        XCTAssertTrue(try isAffected("python 2.22.9"))
        XCTAssertTrue(try isAffected("python 2.21.0"))
        XCTAssertFalse(try isAffected("python 2.23.0"))
        XCTAssertFalse(try isAffected("python 2.20.99"))
    }

    // A component too large for 64 bits still compares numerically.
    func testAVersionComponentTooLargeFor64BitsIsCompared() throws {
        XCTAssertTrue(try isAffected("python 2.18446744073709551637"))
    }

    func testOnlyOneSpaceSeparatesTheNameFromTheVersion() throws {
        XCTAssertFalse(try isAffected("python  2.22"))
        XCTAssertFalse(try isAffected(" python 2.22"))
        XCTAssertFalse(try isAffected("python 2.22 "))
        XCTAssertFalse(try isAffected("python\t2.22"))
        XCTAssertFalse(try isAffected("Python 2.22"))
    }

    func testAnEmptyOrNonASCIIVersionIsNotAffected() throws {
        XCTAssertFalse(try isAffected("python "))
        // Fullwidth digits are digits, but not the ASCII ones the version may hold.
        XCTAssertFalse(try isAffected("python \u{FF12}.22"))
        XCTAssertFalse(try isAffected("python 2.22\u{301}"))
    }

    func testDotsAloneAreAWellFormedVersionBelowTheRange() throws {
        XCTAssertFalse(try isAffected("python ."))
        XCTAssertFalse(try isAffected("python 2..22"))
    }

    func testAnAffectedCreateWithNoConnectionGetsNoToken() throws {
        let deferral = try makeDeferral()
        XCTAssertNil(deferral.beginBySelector?("", libraryVersion: "python 2.22") ?? nil)
        XCTAssertNil(deferral.beginBySelector?(nil, libraryVersion: "python 2.22") ?? nil)
        XCTAssertEqual(deferral.shouldHoldBySelector?(""), false)
        XCTAssertEqual(deferral.shouldHoldBySelector?(nil), false)
    }

    func testTheTokenRemembersItsConnection() throws {
        let deferral = try makeDeferral()
        let guid = NSMutableString(string: "connA")
        let token = try XCTUnwrap(deferral.beginBySelector?(guid, libraryVersion: "python 2.22") ?? nil)
        XCTAssertEqual(NSStringFromClass(type(of: token)), "iTermAPICreateTabFocusDeferralToken")
        guid.append("-changed")
        XCTAssertEqual(token.value(forKey: "connectionGuid") as? String, "connA")
    }

    func testEndingWithNoTokenReplaysNothingAndReleasesNothing() throws {
        let deferral = try makeDeferral()
        _ = deferral.beginBySelector?("connA", libraryVersion: "python 2.22")
        XCTAssertTrue(end(deferral, token: nil, tab: "1", session: "s").isEmpty)
        XCTAssertEqual(deferral.shouldHoldBySelector?("connA"), true)
    }

    func testEndingWithNeitherIdReleasesWithoutReplaying() throws {
        let deferral = try makeDeferral()
        let token = deferral.beginBySelector?("connA", libraryVersion: "python 2.22") ?? nil
        XCTAssertTrue(end(deferral, token: token, tab: nil, session: nil).isEmpty)
        XCTAssertEqual(deferral.shouldHoldBySelector?("connA"), false)
    }

    func testATokenWhoseConnectionWasClearedReplaysToNoConnection() throws {
        let deferral = try makeDeferral()
        let token = try XCTUnwrap(deferral.beginBySelector?("connA", libraryVersion: "python 2.22") ?? nil)
        token.setValue("", forKey: "connectionGuid")
        let replayed = end(deferral, token: token, tab: "1", session: nil)
        XCTAssertEqual(replayed.map { $0.1 }, [""])
        // The connection is still held, since the token no longer names it.
        XCTAssertEqual(deferral.shouldHoldBySelector?("connA"), true)
    }

    func testEachReplayIsAFreshFocusChangedNotificationHoldingOneId() throws {
        let deferral = try makeDeferral()
        let token = deferral.beginBySelector?("connA", libraryVersion: "python 2.21") ?? nil
        let replayed = end(deferral, token: token, tab: "7", session: "sess")
        XCTAssertEqual(replayed.count, 2)
        for (notification, guid) in replayed {
            XCTAssertEqual(NSStringFromClass(type(of: notification)), "ITMFocusChangedNotification")
            XCTAssertEqual(guid, "connA")
        }
        let (tabNotification, _) = replayed[0]
        let (sessionNotification, _) = replayed[1]
        XCTAssertFalse(tabNotification === sessionNotification)
        XCTAssertEqual(tabNotification.value(forKey: "selectedTab") as? String, "7")
        XCTAssertEqual(tabNotification.value(forKey: "session") as? String, "")
        XCTAssertEqual(sessionNotification.value(forKey: "selectedTab") as? String, "")
        XCTAssertEqual(sessionNotification.value(forKey: "session") as? String, "sess")
    }

    func testAnEmptyIdIsStillReplayed() throws {
        let deferral = try makeDeferral()
        let token = deferral.beginBySelector?("connA", libraryVersion: "python 2.22") ?? nil
        let replayed = end(deferral, token: token, tab: "", session: "")
        XCTAssertEqual(replayed.count, 2)
    }

    // Connections are told apart by their UTF-16 units: a decomposed form of
    // a precomposed name is another connection.
    func testConnectionsAreComparedByTheirUnits() throws {
        let deferral = try makeDeferral()
        _ = deferral.beginBySelector?("caf\u{E9}", libraryVersion: "python 2.22")
        XCTAssertEqual(deferral.shouldHoldBySelector?("caf\u{E9}"), true)
        XCTAssertEqual(deferral.shouldHoldBySelector?("cafe\u{301}"), false)
    }
}
