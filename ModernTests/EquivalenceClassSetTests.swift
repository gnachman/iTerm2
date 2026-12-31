//
//  EquivalenceClassSetTests.swift
//  iTerm2
//
//  Ported from the legacy iTermEquivalenceClassSetTest.m.
//

import XCTest
@testable import iTerm2SharedARC

final class EquivalenceClassSetTests: XCTestCase {
    private let n1 = NSNumber(value: 10)
    private let n2 = NSNumber(value: 11)
    private let n3 = NSNumber(value: 12)
    private let n4 = NSNumber(value: 13)

    private func assertClass(of value: NSNumber,
                             in set: EquivalenceClassSet,
                             equals expected: Set<NSNumber>,
                             file: StaticString = #filePath,
                             line: UInt = #line) {
        let members = set.valuesEqual(to: value)
        XCTAssertNotNil(members, file: file, line: line)
        let actual = Set((members ?? []).compactMap { $0 as? NSNumber })
        XCTAssertEqual(actual, expected, file: file, line: line)
    }

    func testValuesEqualToEitherMemberReturnsBothMembers() {
        let set = EquivalenceClassSet()
        set.setValue(n1, equalToValue: n2)

        assertClass(of: n1, in: set, equals: [n1, n2])
        assertClass(of: n2, in: set, equals: [n1, n2])
    }

    func testValuesEqualToUnknownValueIsEmpty() {
        let set = EquivalenceClassSet()
        set.setValue(n1, equalToValue: n2)

        XCTAssertEqual(set.valuesEqual(to: n3)?.count ?? 0, 0)
    }

    func testAddingSamePairTwiceDoesNotDuplicate() {
        let set = EquivalenceClassSet()
        set.setValue(n1, equalToValue: n2)
        set.setValue(n1, equalToValue: n2)

        assertClass(of: n1, in: set, equals: [n1, n2])
    }

    func testTwoSeparateClassesStaySeparate() {
        let set = EquivalenceClassSet()
        set.setValue(n1, equalToValue: n2)
        set.setValue(n3, equalToValue: n4)

        assertClass(of: n1, in: set, equals: [n1, n2])
        assertClass(of: n3, in: set, equals: [n3, n4])
    }

    func testMergeClasses() {
        let set = EquivalenceClassSet()
        set.setValue(n1, equalToValue: n2)
        set.setValue(n3, equalToValue: n4)

        set.setValue(n1, equalToValue: n3)
        assertClass(of: n3, in: set, equals: [n1, n2, n3, n4])
        assertClass(of: n1, in: set, equals: [n1, n2, n3, n4])
    }

    func testGrowClass() {
        let set = EquivalenceClassSet()
        set.setValue(n1, equalToValue: n2)
        set.setValue(n1, equalToValue: n3)

        assertClass(of: n1, in: set, equals: [n1, n2, n3])
    }

    func testGrowClassReverseArgs() {
        let set = EquivalenceClassSet()
        set.setValue(n1, equalToValue: n2)
        set.setValue(n3, equalToValue: n1)

        assertClass(of: n1, in: set, equals: [n1, n2, n3])
    }

    func testRemoveValueShrinksClass() {
        let set = EquivalenceClassSet()
        set.setValue(n1, equalToValue: n2)
        set.setValue(n3, equalToValue: n1)
        set.removeValue(n2)

        assertClass(of: n1, in: set, equals: [n1, n3])
    }

    func testRemoveValueErasingSetLeavesNoClass() {
        let set = EquivalenceClassSet()
        set.setValue(n1, equalToValue: n2)
        set.removeValue(n2)

        XCTAssertNil(set.valuesEqual(to: n1))
    }

    func testRemovingUnknownValueChangesNothing() {
        let set = EquivalenceClassSet()
        set.setValue(n1, equalToValue: n2)
        set.removeValue(n3)

        assertClass(of: n1, in: set, equals: [n1, n2])
        XCTAssertNil(set.valuesEqual(to: n3))
    }

    func testValueEqualToItselfMakesAClassOfOne() {
        let set = EquivalenceClassSet()
        set.setValue(n1, equalToValue: n1)

        assertClass(of: n1, in: set, equals: [n1])
        XCTAssertEqual(set.classes.count, 1)
    }

    func testMergeMovesEveryMemberOfTheSecondClass() {
        let set = EquivalenceClassSet()
        let n5 = NSNumber(value: 14)
        set.setValue(n1, equalToValue: n2)
        set.setValue(n3, equalToValue: n4)
        set.setValue(n3, equalToValue: n5)

        set.setValue(n1, equalToValue: n4)

        assertClass(of: n5, in: set, equals: [n1, n2, n3, n4, n5])
        XCTAssertEqual(set.classes.count, 1)
    }

    func testRemovingFromAClassOfThreeKeepsTheOtherTwo() {
        let set = EquivalenceClassSet()
        set.setValue(n1, equalToValue: n2)
        set.setValue(n1, equalToValue: n3)
        set.removeValue(n1)

        assertClass(of: n2, in: set, equals: [n2, n3])
        XCTAssertNil(set.valuesEqual(to: n1))
    }

    func testRemovingDownToOneMemberRemovesTheLastMemberToo() {
        let set = EquivalenceClassSet()
        set.setValue(n1, equalToValue: n2)
        set.setValue(n3, equalToValue: n4)
        set.removeValue(n1)

        XCTAssertNil(set.valuesEqual(to: n2))
        XCTAssertEqual(set.classes.count, 1)
        assertClass(of: n3, in: set, equals: [n3, n4])
    }

    func testValuesAreMatchedByEqualityNotIdentity() {
        let set = EquivalenceClassSet()
        // Mutable strings are never tagged pointers, so these are two distinct objects.
        let first = NSMutableString(string: "@1")
        let sameText = NSMutableString(string: "@1")
        XCTAssertFalse(first === sameText)
        set.setValue(first, equalToValue: NSString(string: "pty-A"))

        XCTAssertEqual(strings(set.valuesEqual(to: sameText)), ["@1", "pty-A"])
    }

    func testClassesListsEachClassOnce() {
        let set = EquivalenceClassSet()
        XCTAssertEqual(set.classes.count, 0)
        set.setValue(n1, equalToValue: n2)
        set.setValue(n3, equalToValue: n4)

        let classes = classList(set).map { numbers($0) }
        XCTAssertEqual(classes.count, 2)
        XCTAssertTrue(classes.contains([n1, n2]))
        XCTAssertTrue(classes.contains([n3, n4]))
    }

    // The classes come back in the order of an NSDictionary keyed by class number. Class numbers
    // are assigned from 0 upward, so class k holds the pair made by the k-th call. TmuxController
    // saves its affinities in this order, so the order must be the same on every launch.
    func testClassesAreInTheOrderOfAnNSDictionaryKeyedByClassNumber() {
        let set = EquivalenceClassSet()
        let reference = NSMutableDictionary()
        for k: Int32 in 0..<12 {
            set.setValue(NSString(string: "a\(k)"), equalToValue: NSString(string: "b\(k)"))
            reference[NSNumber(value: k)] = NSString(string: "a\(k)")
        }
        let expected = reference.allValues.compactMap { $0 as? String }
        let actual = classList(set).map { element -> String in
            strings(element).first { $0.hasPrefix("a") } ?? ""
        }
        XCTAssertEqual(actual, expected)
    }

    // valuesEqualTo: hands out the class's own mutable set, so a set obtained earlier sees later
    // changes to its class. The selector is sent by name because a direct call from Swift may
    // bridge the result to a Swift Set, and bridging copies the set.
    func testValuesEqualToReturnsTheClassesLiveSet() {
        let set = EquivalenceClassSet()
        set.setValue(n1, equalToValue: n2)
        let selector = NSSelectorFromString("valuesEqualTo:")
        let before = set.perform(selector, with: n1)?.takeUnretainedValue() as? NSSet
        set.setValue(n3, equalToValue: n2)
        let after = set.perform(selector, with: n2)?.takeUnretainedValue() as? NSSet

        XCTAssertNotNil(before)
        XCTAssertTrue(before === after)
        XCTAssertEqual(before?.count, 3)
        XCTAssertTrue(before?.contains(n3) ?? false)
    }

    // The classes as a plain array. Swift sees the property as an implicitly unwrapped array of
    // Swift sets while the class is in Objective-C and as an array of NSSet once it is in Swift;
    // this form compiles against both.
    private func classList(_ set: EquivalenceClassSet) -> [Any] {
        return set.classes
    }

    // The members of a set, which may be a Swift Set or an NSSet, that are strings.
    private func strings(_ members: Any?) -> Set<String> {
        Set(((members as? NSSet)?.allObjects ?? []).compactMap { $0 as? String })
    }

    // The members of a set, which may be a Swift Set or an NSSet, that are numbers.
    private func numbers(_ members: Any?) -> Set<NSNumber> {
        Set(((members as? NSSet)?.allObjects ?? []).compactMap { $0 as? NSNumber })
    }
}
