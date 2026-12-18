//
//  iTermAPIConnectionIdentifierControllerTests.swift
//  ModernTests
//
//  Characterization tests for iTermAPIConnectionIdentifierController, which
//  hands out the identifiers that the script console uses for API
//  connections. A key (a connection's x-iterm2-key header, or a fresh UUID
//  for a launched script or the REPL) is given the decimal string of a
//  counter that starts at 0 and goes up by one for each new key; a key seen
//  before gets the identifier it got the first time. Callers run on the
//  main thread, the API server's queue and the queue of it2 over ssh, so
//  the method takes a lock on the controller.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

final class iTermAPIConnectionIdentifierControllerTests: XCTestCase {
    private let unitClassName = "iTermAPIConnectionIdentifierController"

    private func instanceMethodEncoding(_ cls: AnyClass, _ name: String) -> String? {
        guard let method = class_getInstanceMethod(cls, NSSelectorFromString(name)),
              let encoding = method_getTypeEncoding(method) else {
            return nil
        }
        return String(cString: encoding)
    }

    private func classMethodEncoding(_ cls: AnyClass, _ name: String) -> String? {
        guard let method = class_getClassMethod(cls, NSSelectorFromString(name)),
              let encoding = method_getTypeEncoding(method) else {
            return nil
        }
        return String(cString: encoding)
    }

    private func identifier(_ controller: iTermAPIConnectionIdentifierController, _ key: String) -> String? {
        return controller.identifier(forKey: key) as? String
    }

    // MARK: - The runtime interface

    func testClassIsFoundByItsRuntimeNameWithItsSuperclass() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        XCTAssertTrue(cls === iTermAPIConnectionIdentifierController.self)
        XCTAssertTrue(class_getSuperclass(cls) === NSObject.self)
    }

    func testSelectorsAndEncodings() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        XCTAssertEqual(classMethodEncoding(cls, "sharedInstance"), "@16@0:8")
        XCTAssertEqual(instanceMethodEncoding(cls, "identifierForKey:"), "@24@0:8@16")
        XCTAssertEqual(instanceMethodEncoding(cls, "init"), "@16@0:8")
    }

    // MARK: - sharedInstance

    func testSharedInstanceIsOneObject() {
        let first: iTermAPIConnectionIdentifierController = iTermAPIConnectionIdentifierController.sharedInstance()
        let second: iTermAPIConnectionIdentifierController = iTermAPIConnectionIdentifierController.sharedInstance()
        XCTAssertTrue(first === second)
        XCTAssertTrue(type(of: first) == iTermAPIConnectionIdentifierController.self)
    }

    // The shared instance hands out the same kind of identifiers.
    func testSharedInstanceGivesStableNumericIdentifiers() throws {
        let shared: iTermAPIConnectionIdentifierController = iTermAPIConnectionIdentifierController.sharedInstance()
        let key = UUID().uuidString
        let first = try XCTUnwrap(identifier(shared, key))
        XCTAssertNotNil(Int(first))
        XCTAssertEqual(identifier(shared, key), first)
        let other = try XCTUnwrap(identifier(shared, UUID().uuidString))
        XCTAssertEqual(Int(other), try XCTUnwrap(Int(first)) + 1)
    }

    // MARK: - identifierForKey:

    func testNewKeysGetConsecutiveDecimalIdentifiersFromZero() {
        let controller = iTermAPIConnectionIdentifierController()
        XCTAssertEqual(identifier(controller, "a"), "0")
        XCTAssertEqual(identifier(controller, "b"), "1")
        XCTAssertEqual(identifier(controller, "c"), "2")
    }

    func testAKeySeenBeforeGetsItsFirstIdentifier() {
        let controller = iTermAPIConnectionIdentifierController()
        XCTAssertEqual(identifier(controller, "first"), "0")
        XCTAssertEqual(identifier(controller, "second"), "1")
        XCTAssertEqual(identifier(controller, "first"), "0")
        XCTAssertEqual(identifier(controller, "second"), "1")
        XCTAssertEqual(identifier(controller, "third"), "2")
    }

    // The result is a string, the same object each time for the same key.
    func testTheIdentifierIsTheSameStringObjectEachTime() throws {
        let controller = iTermAPIConnectionIdentifierController()
        let first = try XCTUnwrap(controller.identifier(forKey: "k") as? NSString)
        let second = try XCTUnwrap(controller.identifier(forKey: "k") as? NSString)
        XCTAssertTrue(first === second)
    }

    // Separate controllers count separately.
    func testControllersAreIndependent() {
        let one = iTermAPIConnectionIdentifierController()
        let two = iTermAPIConnectionIdentifierController()
        XCTAssertEqual(identifier(one, "x"), "0")
        XCTAssertEqual(identifier(one, "y"), "1")
        XCTAssertEqual(identifier(two, "y"), "0")
    }

    // Keys are compared code unit by code unit: a precomposed é and an e
    // followed by a combining acute accent are different keys.
    func testCanonicallyEquivalentKeysAreDifferentKeys() {
        let controller = iTermAPIConnectionIdentifierController()
        XCTAssertEqual(identifier(controller, "caf\u{E9}"), "0")
        XCTAssertEqual(identifier(controller, "cafe\u{301}"), "1")
        XCTAssertEqual(identifier(controller, "caf\u{E9}"), "0")
    }

    func testEmptyAndNonASCIIKeys() {
        let controller = iTermAPIConnectionIdentifierController()
        XCTAssertEqual(identifier(controller, ""), "0")
        XCTAssertEqual(identifier(controller, "日本語 ☃"), "1")
        XCTAssertEqual(identifier(controller, ""), "0")
    }

    // Many threads asking at once for overlapping keys still give every key
    // exactly one identifier, and the identifiers are 0 to n - 1.
    func testConcurrentCallersGetOneIdentifierPerKey() {
        let controller = iTermAPIConnectionIdentifierController()
        let keyCount = 200
        let rounds = 8
        let results = NSMutableArray()
        let resultsLock = NSLock()
        DispatchQueue.concurrentPerform(iterations: keyCount * rounds) { i in
            let key = "key-\(i % keyCount)"
            let value = controller.identifier(forKey: key) as? String ?? "missing"
            resultsLock.lock()
            results.add([key, value])
            resultsLock.unlock()
        }
        var byKey = [String: Set<String>]()
        for case let pair as [String] in results where pair.count == 2 {
            byKey[pair[0], default: []].insert(pair[1])
        }
        XCTAssertEqual(byKey.count, keyCount)
        XCTAssertTrue(byKey.values.allSatisfy { $0.count == 1 })
        let all = Set(byKey.values.compactMap { $0.first })
        XCTAssertEqual(all, Set((0..<keyCount).map { String($0) }))
    }
}
