//
//  iTermCapturedOutputMarkTests.swift
//  ModernTests
//
//  Characterization tests for iTermCapturedOutputMark, the invisible mark
//  that a Capture Output trigger puts on the line whose text it captured.
//  The class adds nothing to iTermMark but its identity: saved session
//  state and window arrangements record each interval tree object's class
//  name and look the class up by that name when restoring, and the screen
//  finds these marks among the others by their class. The tests look the
//  class and its reading protocol, iTermCapturedOutputMarkReading, up by
//  their runtime names, because saved state names them that way.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

final class iTermCapturedOutputMarkTests: XCTestCase {
    private let unitClassName = "iTermCapturedOutputMark"
    private let readingProtocolName = "iTermCapturedOutputMarkReading"

    private func markClass() throws -> iTermMark.Type {
        return try XCTUnwrap(NSClassFromString(unitClassName) as? iTermMark.Type)
    }

    private func protocolNames(adoptedBy proto: Protocol) -> Set<String> {
        var count: UInt32 = 0
        guard let list = protocol_copyProtocolList(proto, &count) else {
            return []
        }
        return Set((0..<Int(count)).map { NSStringFromProtocol(list[$0]) })
    }

    private func protocolNames(adoptedBy cls: AnyClass) -> Set<String> {
        var count: UInt32 = 0
        guard let list = class_copyProtocolList(cls, &count) else {
            return []
        }
        return Set((0..<Int(count)).map { NSStringFromProtocol(list[$0]) })
    }

    private func ownMethodNames(_ cls: AnyClass) -> [String] {
        var count: UInt32 = 0
        guard let methods = class_copyMethodList(cls, &count) else {
            return []
        }
        defer { free(methods) }
        return (0..<Int(count)).map { NSStringFromSelector(method_getName(methods[$0])) }
    }

    // MARK: - The runtime interface

    func testClassIsFoundByItsRuntimeNameAndIsAnITermMarkSubclass() throws {
        let cls: AnyClass = try markClass()
        XCTAssertTrue(class_getSuperclass(cls) === iTermMark.self)
        XCTAssertEqual(NSStringFromClass(cls), unitClassName)
    }

    // The class implements nothing of its own: every behavior is iTermMark's.
    // Initializers that an implementation inherits unchanged may be listed,
    // but no other method.
    func testClassAddsNoBehaviorOfItsOwn() throws {
        let cls: AnyClass = try markClass()
        let own = Set(ownMethodNames(cls)).subtracting(["init", "initWithDictionary:", ".cxx_destruct"])
        XCTAssertEqual(own, [])
        var ivarCount: UInt32 = 0
        free(class_copyIvarList(cls, &ivarCount))
        XCTAssertEqual(ivarCount, 0)
    }

    func testReadingProtocolExistsAndAdoptsNSObjectAndITermMark() throws {
        let proto = try XCTUnwrap(NSProtocolFromString(readingProtocolName))
        XCTAssertEqual(protocolNames(adoptedBy: proto), ["NSObject", "iTermMark"])
    }

    func testClassConformsToTheReadingProtocolAndToTheIntervalTreeProtocols() throws {
        let cls: AnyClass = try markClass()
        XCTAssertTrue(protocolNames(adoptedBy: cls).contains(readingProtocolName))
        for name in [readingProtocolName, "iTermMark", "IntervalTreeObject", "IntervalTreeImmutableObject", "NSCopying"] {
            let proto = try XCTUnwrap(NSProtocolFromString(name), name)
            XCTAssertTrue(class_conformsToProtocol(cls, proto) || (cls as? NSObject.Type)?.conforms(to: proto) == true, name)
        }
    }

    // MARK: - Identity through copies and saved state

    func testFreshMarkHasAGuidAndIsNotADoppelganger() throws {
        let mark = try markClass().init()
        XCTAssertFalse(mark.guid.isEmpty)
        XCTAssertFalse(mark.isDoppelganger)
    }

    func testCopyAndDoppelgangerKeepTheClassAndGuid() throws {
        let mark = try markClass().init()
        let copy = try XCTUnwrap((mark as NSObject).copy() as? iTermMark)
        XCTAssertEqual(NSStringFromClass(type(of: copy)), unitClassName)
        XCTAssertEqual(copy.guid, mark.guid)
        let doppelganger = try XCTUnwrap(mark.doppelganger() as? iTermMark)
        XCTAssertEqual(NSStringFromClass(type(of: doppelganger)), unitClassName)
        XCTAssertTrue(doppelganger.isDoppelganger)
        XCTAssertEqual(doppelganger.guid, mark.guid)
    }

    func testDictionaryWithTypeInformationNamesTheClass() throws {
        let mark = try markClass().init()
        let dictionary = mark.dictionaryValueWithTypeInformation()
        XCTAssertEqual(dictionary["class"] as? String, unitClassName)
        XCTAssertEqual((dictionary["value"] as? [AnyHashable: Any])?["Guid"] as? String, mark.guid)
    }

    // A dictionary in the form the app has always saved restores to this
    // class with the saved guid.
    func testSavedDictionaryRestoresToThisClass() throws {
        let saved: [AnyHashable: Any] = [
            "class": "iTermCapturedOutputMark",
            "value": ["Guid": "5F0C1E1A-2B3C-4D5E-8F90-A1B2C3D4E5F6"],
        ]
        let restored = try XCTUnwrap(iTermMark.intervalTreeObjectWithDictionary(withTypeInformation: saved) as? iTermMark)
        XCTAssertEqual(NSStringFromClass(type(of: restored)), unitClassName)
        XCTAssertEqual(restored.guid, "5F0C1E1A-2B3C-4D5E-8F90-A1B2C3D4E5F6")
    }

    func testIntervalTreeRoundTripKeepsTheClassAndGuid() throws {
        let mark = try markClass().init()
        let tree = IntervalTree()
        tree.add(mark, with: Interval(location: 3, length: 1))
        let dictionary = tree.dictionaryValue(withOffset: 0)
        let entries = try XCTUnwrap(dictionary["Entries"] as? [[AnyHashable: Any]])
        XCTAssertEqual(entries.first?["Class"] as? String, unitClassName)
        let restoredTree = IntervalTree(dictionary: dictionary)
        let restored = try XCTUnwrap(restoredTree.perform(NSSelectorFromString("allObjects"))?.takeUnretainedValue() as? NSArray)
        XCTAssertEqual(restored.count, 1)
        let first = try XCTUnwrap(restored.firstObject as? iTermMark)
        XCTAssertEqual(NSStringFromClass(type(of: first)), unitClassName)
        XCTAssertEqual(first.guid, mark.guid)
    }

    // The screen tells these marks apart from other marks by class.
    func testOtherMarksAreNotOfThisClass() throws {
        let cls: AnyClass = try markClass()
        XCTAssertFalse(iTermMark().isKind(of: cls))
        XCTAssertFalse(VT100ScreenMark().isKind(of: cls))
        XCTAssertTrue(try markClass().init().isKind(of: cls))
    }
}
