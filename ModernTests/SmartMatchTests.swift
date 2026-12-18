//
//  SmartMatchTests.swift
//  ModernTests
//
//  Characterization tests for SmartMatch, one candidate found by smart
//  selection: the rule that matched, its score, where the match starts and
//  ends (x as a column, y as an absolute line number), and the regex capture
//  components. iTermTextExtractor sorts candidates with
//  sortedArrayUsingSelector:@selector(compare:) and takes the last, so
//  -compare: orders matches by ascending score.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

final class SmartMatchTests: XCTestCase {
    private let unitClassName = "SmartMatch"

    private func instanceMethodEncoding(_ cls: AnyClass, _ name: String) -> String? {
        guard let method = class_getInstanceMethod(cls, NSSelectorFromString(name)),
              let encoding = method_getTypeEncoding(method) else {
            return nil
        }
        return String(cString: encoding)
    }

    private func propertyAttributes(_ cls: AnyClass, _ name: String) -> [String] {
        guard let property = class_getProperty(cls, name),
              let attributes = property_getAttributes(property) else {
            return []
        }
        return String(cString: attributes).split(separator: ",").map(String.init)
    }

    private func match(score: Double) -> SmartMatch {
        let match = SmartMatch()
        match.score = score
        return match
    }

    // MARK: - The runtime interface

    func testClassIsFoundByItsRuntimeName() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        XCTAssertTrue(cls.superclass() === NSObject.self)
    }

    func testSelectorsAndEncodings() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        let expected: [(String, String)] = [
            ("score", "d16@0:8"),
            ("setScore:", "v24@0:8d16"),
            ("startX", "i16@0:8"),
            ("setStartX:", "v20@0:8i16"),
            ("absStartY", "q16@0:8"),
            ("setAbsStartY:", "v24@0:8q16"),
            ("endX", "i16@0:8"),
            ("setEndX:", "v20@0:8i16"),
            ("absEndY", "q16@0:8"),
            ("setAbsEndY:", "v24@0:8q16"),
            ("rule", "@16@0:8"),
            ("setRule:", "v24@0:8@16"),
            ("components", "@16@0:8"),
            ("setComponents:", "v24@0:8@16"),
            ("compare:", "q24@0:8@16"),
        ]
        for (selector, encoding) in expected {
            XCTAssertEqual(instanceMethodEncoding(cls, selector), encoding, selector)
        }
    }

    func testPropertyTypesAndAttributes() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        XCTAssertEqual(propertyAttributes(cls, "score").first, "Td")
        XCTAssertEqual(propertyAttributes(cls, "startX").first, "Ti")
        XCTAssertEqual(propertyAttributes(cls, "absStartY").first, "Tq")
        XCTAssertEqual(propertyAttributes(cls, "endX").first, "Ti")
        XCTAssertEqual(propertyAttributes(cls, "absEndY").first, "Tq")
        XCTAssertEqual(propertyAttributes(cls, "rule").first, "T@\"NSDictionary\"")
        XCTAssertEqual(propertyAttributes(cls, "components").first, "T@\"NSArray\"")
        for name in ["score", "startX", "absStartY", "endX", "absEndY", "rule", "components"] {
            XCTAssertFalse(propertyAttributes(cls, name).contains("R"), name)
        }
        // The two object properties hold what they are given, without a copy.
        XCTAssertTrue(propertyAttributes(cls, "rule").contains("&"))
        XCTAssertTrue(propertyAttributes(cls, "components").contains("&"))
    }

    // MARK: - Properties

    func testFreshMatchIsZeroAndNil() {
        let match = SmartMatch()
        XCTAssertEqual(match.score, 0)
        XCTAssertEqual(match.startX, 0)
        XCTAssertEqual(match.absStartY, 0)
        XCTAssertEqual(match.endX, 0)
        XCTAssertEqual(match.absEndY, 0)
        XCTAssertNil(match.value(forKey: "rule"))
        XCTAssertNil(match.value(forKey: "components"))
    }

    func testScalarPropertiesKeepWhatWasSet() {
        let match = SmartMatch()
        match.score = 12.5
        match.startX = 3
        match.absStartY = 5_000_000_000
        match.endX = Int32.max
        match.absEndY = Int64.min
        XCTAssertEqual(match.score, 12.5)
        XCTAssertEqual(match.startX, 3)
        XCTAssertEqual(match.absStartY, 5_000_000_000)
        XCTAssertEqual(match.endX, Int32.max)
        XCTAssertEqual(match.absEndY, Int64.min)
    }

    // The rule and the components are kept by reference: a mutable
    // collection set from Objective-C is the same object when read back, and
    // later changes to it show through.
    func testRuleAndComponentsAreHeldByReference() throws {
        let match = SmartMatch()
        let rule = NSMutableDictionary(dictionary: ["regex": "x+"])
        let components = NSMutableArray(array: ["xx"])
        match.setValue(rule, forKey: "rule")
        match.setValue(components, forKey: "components")
        let readRule = try XCTUnwrap(match.value(forKey: "rule") as? NSMutableDictionary)
        let readComponents = try XCTUnwrap(match.value(forKey: "components") as? NSMutableArray)
        XCTAssertTrue(readRule === rule)
        XCTAssertTrue(readComponents === components)
        rule["precision"] = "high"
        components.add("x")
        XCTAssertEqual((match.value(forKey: "rule") as? NSDictionary)?.count, 2)
        XCTAssertEqual((match.value(forKey: "components") as? NSArray)?.count, 2)
    }

    func testRuleAndComponentsCanBeClearedToNil() {
        let match = SmartMatch()
        match.setValue(["a": 1] as NSDictionary, forKey: "rule")
        match.setValue(["a"] as NSArray, forKey: "components")
        match.setValue(nil, forKey: "rule")
        match.setValue(nil, forKey: "components")
        XCTAssertNil(match.value(forKey: "rule"))
        XCTAssertNil(match.value(forKey: "components"))
    }

    // MARK: - compare:

    func testCompareOrdersByScore() {
        XCTAssertEqual(match(score: 1).compare(match(score: 2)), .orderedAscending)
        XCTAssertEqual(match(score: 2).compare(match(score: 1)), .orderedDescending)
        XCTAssertEqual(match(score: 3).compare(match(score: 3)), .orderedSame)
    }

    func testCompareLooksOnlyAtTheScore() {
        let a = match(score: 4)
        a.startX = 100
        a.absEndY = 9
        let b = match(score: 4)
        XCTAssertEqual(a.compare(b), .orderedSame)
    }

    func testCompareWithFractionalAndNegativeScores() {
        XCTAssertEqual(match(score: 0.25).compare(match(score: 0.5)), .orderedAscending)
        XCTAssertEqual(match(score: -1).compare(match(score: 0)), .orderedAscending)
        XCTAssertEqual(match(score: 1e300).compare(match(score: 1e299)), .orderedDescending)
    }

    // A nil argument is read as a score of zero.
    func testCompareWithNilTreatsItsScoreAsZero() {
        let none: SmartMatch? = nil
        XCTAssertEqual(match(score: 1).compare(none), .orderedDescending)
        XCTAssertEqual(match(score: -1).compare(none), .orderedAscending)
        XCTAssertEqual(match(score: 0).compare(none), .orderedSame)
    }

    // This is how iTermTextExtractor picks the best match: the last element
    // after sorting with the selector.
    func testSortingWithTheSelectorPutsTheHighestScoreLast() throws {
        let matches = [match(score: 5), match(score: 50), match(score: 0.5), match(score: 20)]
        let sorted = (matches as NSArray).sortedArray(using: NSSelectorFromString("compare:"))
        let scores = try sorted.map { try XCTUnwrap($0 as? SmartMatch).score }
        XCTAssertEqual(scores, [0.5, 5, 20, 50])
    }
}
