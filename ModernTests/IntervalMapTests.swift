//
//  IntervalMapTests.swift
//  ModernTests
//
//  Characterization tests for IntRange, a half-open range of ints, and
//  IntervalMap, which maps ranges to objects and adds to numbers over a
//  range. The tmux tab uses the map to find the largest number of cells
//  along any line through its split panes.
//
//  The classes are found by their runtime names and sent their methods by
//  selector. The ranges are read through their descriptions, "[min,limit)",
//  and the map through its description, its elements in order, each
//  "range=value " .
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

// IntRange's class methods, sent to the class object by selector.
@objc private protocol IntRangeClassSelectors {
    @objc(rangeWithMin:limit:)
    func rangeWithMinBySelector(_ min: Int32, limit: Int32) -> NSObject

    @objc(rangeWithMin:size:)
    func rangeWithMinBySelector(_ min: Int32, size: Int32) -> NSObject
}

// IntRange's instance methods, sent by selector.
@objc private protocol IntRangeSelectors {
    @objc(isEqualToIntRange:)
    func isEqualToIntRangeBySelector(_ other: NSObject?) -> Bool

    @objc(intersectsRange:)
    func intersectsRangeBySelector(_ other: NSObject?) -> Bool

    @objc(intersectionWithRange:)
    func intersectionWithRangeBySelector(_ other: NSObject?) -> NSObject

    @objc(limit)
    func limitBySelector() -> Int32

    @objc(rangesAfterSubtractingRange:)
    func rangesAfterSubtractingRangeBySelector(_ other: NSObject?) -> [NSObject]
}

// IntervalMap's methods, sent by selector.
@objc private protocol IntervalMapSelectors {
    @objc(setObject:forRange:)
    func setObjectBySelector(_ object: Any?, forRange range: NSObject?)

    @objc(incrementNumbersBy:inRange:)
    func incrementNumbersBySelector(_ amount: Int32, inRange range: NSObject?)

    @objc(allValues)
    func allValuesBySelector() -> [Any]
}

final class IntervalMapTests: XCTestCase {
    private func rangeClass() throws -> AnyObject {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString("IntRange"))
        return cls as AnyObject
    }

    private func range(_ min: Int32, limit: Int32) throws -> NSObject {
        return try XCTUnwrap(rangeClass().rangeWithMinBySelector?(min, limit: limit))
    }

    private func range(_ min: Int32, size: Int32) throws -> NSObject {
        return try XCTUnwrap(rangeClass().rangeWithMinBySelector?(min, size: size))
    }

    private func newMap() throws -> NSObject {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString("IntervalMap"))
        let type = try XCTUnwrap(cls as? NSObject.Type)
        return type.init()
    }

    private func subtract(_ other: NSObject?, from range: NSObject) throws -> [String] {
        let fragments = try XCTUnwrap((range as AnyObject).rangesAfterSubtractingRangeBySelector?(other))
        return fragments.map { $0.description }
    }

    private func values(_ map: NSObject) throws -> [String] {
        let all = try XCTUnwrap((map as AnyObject).allValuesBySelector?())
        return all.map { "\($0)" }
    }

    // MARK: - Runtime interface

    func testClassesAndSelectors() throws {
        let rangeCls: AnyClass = try XCTUnwrap(NSClassFromString("IntRange"))
        let mapCls: AnyClass = try XCTUnwrap(NSClassFromString("IntervalMap"))
        let elementCls: AnyClass = try XCTUnwrap(NSClassFromString("IntervalMapElement"))
        for cls in [rangeCls, mapCls, elementCls] {
            XCTAssertTrue(class_getSuperclass(cls) == NSObject.self)
        }
        let rangeMeta: AnyClass = try XCTUnwrap(object_getClass(rangeCls))
        XCTAssertTrue(rangeMeta.instancesRespond(to: NSSelectorFromString("rangeWithMin:limit:")))
        XCTAssertTrue(rangeMeta.instancesRespond(to: NSSelectorFromString("rangeWithMin:size:")))
        for name in ["isEqualToIntRange:", "intersectsRange:", "intersectionWithRange:", "limit",
                     "rangesAfterSubtractingRange:"] {
            XCTAssertTrue(rangeCls.instancesRespond(to: NSSelectorFromString(name)), name)
        }
        for name in ["setObject:forRange:", "incrementNumbersBy:inRange:", "allValues",
                     "elementsInRange:", "insertElement:", "ranges:bySubtractingRange:"] {
            XCTAssertTrue(mapCls.instancesRespond(to: NSSelectorFromString(name)), name)
        }
        let elementMeta: AnyClass = try XCTUnwrap(object_getClass(elementCls))
        XCTAssertTrue(elementMeta.instancesRespond(to: NSSelectorFromString("elementWithRange:value:")))
        for name in ["range", "setRange:", "value", "setValue:", "compare:"] {
            XCTAssertTrue(elementCls.instancesRespond(to: NSSelectorFromString(name)), name)
        }
    }

    // MARK: - IntRange

    func testARangeMadeFromASizeEndsAtMinPlusSize() throws {
        let r = try range(3, size: 5)
        XCTAssertEqual(r.description, "[3,8)")
        XCTAssertEqual((r as AnyObject).limitBySelector?(), 8)
        XCTAssertEqual(try range(-4, size: 2).description, "[-4,-2)")
    }

    func testANegativeSizeOrALimitBelowTheMinGivesAnEmptyRange() throws {
        XCTAssertEqual(try range(5, size: -2).description, "[5,5)")
        XCTAssertEqual(try range(5, limit: 1).description, "[5,5)")
        XCTAssertEqual(try range(5, limit: 9).description, "[5,9)")
    }

    func testEqualityComparesMinAndSize() throws {
        let r = try range(2, limit: 6)
        XCTAssertEqual((r as AnyObject).isEqualToIntRangeBySelector?(try range(2, size: 4)), true)
        XCTAssertEqual((r as AnyObject).isEqualToIntRangeBySelector?(try range(3, limit: 6)), false)
        XCTAssertEqual((r as AnyObject).isEqualToIntRangeBySelector?(try range(2, limit: 7)), false)
        let empty = try range(1, limit: 1)
        XCTAssertEqual((empty as AnyObject).isEqualToIntRangeBySelector?(try range(4, limit: 4)), false)
    }

    func testRangesIntersectWhenTheyShareAnInteger() throws {
        let r = try range(2, limit: 6)
        XCTAssertEqual((r as AnyObject).intersectsRangeBySelector?(try range(5, limit: 9)), true)
        XCTAssertEqual((r as AnyObject).intersectsRangeBySelector?(try range(0, limit: 3)), true)
        XCTAssertEqual((r as AnyObject).intersectsRangeBySelector?(try range(3, limit: 4)), true)
        XCTAssertEqual((r as AnyObject).intersectsRangeBySelector?(try range(0, limit: 10)), true)
        XCTAssertEqual((r as AnyObject).intersectsRangeBySelector?(try range(6, limit: 9)), false)
        XCTAssertEqual((r as AnyObject).intersectsRangeBySelector?(try range(0, limit: 2)), false)
    }

    // The test is min < other's limit and limit > other's min, so an empty
    // range strictly inside another intersects it, and one at its start
    // does not.
    func testAnEmptyRangeInsideAnotherIntersectsIt() throws {
        let r = try range(2, limit: 6)
        XCTAssertEqual((r as AnyObject).intersectsRangeBySelector?(try range(4, limit: 4)), true)
        XCTAssertEqual((try range(4, limit: 4) as AnyObject).intersectsRangeBySelector?(r), true)
        XCTAssertEqual((r as AnyObject).intersectsRangeBySelector?(try range(2, limit: 2)), false)
    }

    // A missing range has a limit of zero, so a range that does not start
    // below zero does not intersect it.
    func testARangeAtOrAboveZeroDoesNotIntersectAMissingRange() throws {
        XCTAssertEqual((try range(0, limit: 6) as AnyObject).intersectsRangeBySelector?(nil), false)
        XCTAssertEqual((try range(3, limit: 6) as AnyObject).intersectsRangeBySelector?(nil), false)
    }

    func testTheIntersectionRunsFromTheLaterMinToTheEarlierLimit() throws {
        let r = try range(2, limit: 6)
        let overlap = try XCTUnwrap((r as AnyObject).intersectionWithRangeBySelector?(try range(4, limit: 9)))
        XCTAssertEqual(overlap.description, "[4,6)")
        let inside = try XCTUnwrap((r as AnyObject).intersectionWithRangeBySelector?(try range(3, limit: 4)))
        XCTAssertEqual(inside.description, "[3,4)")
        let disjoint = try XCTUnwrap((r as AnyObject).intersectionWithRangeBySelector?(try range(8, limit: 9)))
        XCTAssertEqual(disjoint.description, "[8,8)")
    }

    // MARK: - Subtracting ranges

    // When the subtracted range is strictly inside, the two pieces returned
    // are [min, other's min) and [other's limit, limit), which leave out the
    // subtracted range.
    func testSubtractingARangeStrictlyInside() throws {
        XCTAssertEqual(try subtract(try range(3, limit: 5), from: try range(0, limit: 10)),
                       ["[0,3)", "[5,10)"])
        XCTAssertEqual(try subtract(try range(1, limit: 9), from: try range(0, limit: 10)),
                       ["[0,1)", "[9,10)"])
    }

    // An empty range strictly inside self splits self at the empty range's
    // position into two pieces that together cover all of self.
    func testSubtractingAnEmptyRangeStrictlyInsideSplitsSelf() throws {
        XCTAssertEqual(try subtract(try range(4, limit: 4), from: try range(0, limit: 10)),
                       ["[0,4)", "[4,10)"])
    }

    // An empty range at either end of self, or anywhere outside it, leaves
    // self whole.
    func testSubtractingAnEmptyRangeAtAnEndLeavesSelf() throws {
        XCTAssertEqual(try subtract(try range(0, limit: 0), from: try range(0, limit: 10)), ["[0,10)"])
        XCTAssertEqual(try subtract(try range(10, limit: 10), from: try range(0, limit: 10)), ["[0,10)"])
    }

    // Subtracting from an empty range leaves nothing when the other range
    // covers its position and leaves the empty range otherwise.
    func testSubtractingFromAnEmptyRange() throws {
        XCTAssertEqual(try subtract(try range(0, limit: 10), from: try range(4, limit: 4)), [])
        XCTAssertEqual(try subtract(try range(6, limit: 9), from: try range(4, limit: 4)), ["[4,4)"])
    }

    func testSubtractingARangeThatCoversSelfLeavesNothing() throws {
        XCTAssertEqual(try subtract(try range(0, limit: 10), from: try range(2, limit: 6)), [])
        XCTAssertEqual(try subtract(try range(2, limit: 6), from: try range(2, limit: 6)), [])
    }

    func testSubtractingADisjointRangeLeavesSelf() throws {
        XCTAssertEqual(try subtract(try range(6, limit: 9), from: try range(2, limit: 6)), ["[2,6)"])
        XCTAssertEqual(try subtract(try range(0, limit: 2), from: try range(2, limit: 6)), ["[2,6)"])
    }

    func testSubtractingARangeThatOverlapsTheStart() throws {
        XCTAssertEqual(try subtract(try range(0, limit: 4), from: try range(2, limit: 6)), ["[4,6)"])
        XCTAssertEqual(try subtract(try range(2, limit: 4), from: try range(2, limit: 6)), ["[4,6)"])
    }

    func testSubtractingARangeThatOverlapsTheEnd() throws {
        XCTAssertEqual(try subtract(try range(4, limit: 9), from: try range(2, limit: 6)), ["[2,4)"])
        XCTAssertEqual(try subtract(try range(4, limit: 6), from: try range(2, limit: 6)), ["[2,4)"])
    }

    // MARK: - IntervalMap

    func testANewMapIsEmpty() throws {
        let map = try newMap()
        XCTAssertEqual(try values(map), [])
        XCTAssertEqual(map.description, "")
    }

    // Setting a value removes each overlapping element and appends the
    // pieces left after subtracting the new range, keeping their values,
    // then appends the new value.
    func testSettingAValueSplitsTheElementsItOverlaps() throws {
        let map = try newMap()
        (map as AnyObject).setObjectBySelector?("A", forRange: try range(0, limit: 10))
        (map as AnyObject).setObjectBySelector?("B", forRange: try range(8, limit: 14))
        XCTAssertEqual(map.description, "[0,8)=A [8,14)=B ")
        (map as AnyObject).setObjectBySelector?("C", forRange: try range(3, limit: 5))
        XCTAssertEqual(map.description, "[8,14)=B [0,3)=A [5,8)=A [3,5)=C ")
        XCTAssertEqual(try values(map), ["B", "A", "A", "C"])
    }

    func testIncrementingAnEmptyMapSetsTheAmount() throws {
        let map = try newMap()
        (map as AnyObject).incrementNumbersBySelector?(4, inRange: try range(2, limit: 7))
        XCTAssertEqual(map.description, "[2,7)=4 ")
        XCTAssertEqual(try values(map), ["4"])
    }

    func testIncrementingAddsWhereThereAreNumbersAndSetsElsewhere() throws {
        let map = try newMap()
        (map as AnyObject).incrementNumbersBySelector?(2, inRange: try range(0, limit: 10))
        (map as AnyObject).incrementNumbersBySelector?(3, inRange: try range(5, limit: 15))
        XCTAssertEqual(map.description, "[0,5)=2 [5,10)=5 [10,15)=3 ")
        XCTAssertEqual(try values(map), ["2", "5", "3"])
    }

    func testIncrementingInsideARangeAddsToThePiecesTheSubtractionLeaves() throws {
        let map = try newMap()
        (map as AnyObject).incrementNumbersBySelector?(1, inRange: try range(0, limit: 10))
        (map as AnyObject).incrementNumbersBySelector?(5, inRange: try range(3, limit: 5))
        XCTAssertEqual(map.description, "[0,3)=1 [5,10)=1 [3,5)=6 ")
    }

    // Setting a value strictly inside an element leaves the element's value
    // on exactly the two pieces outside the new range, so no two elements
    // overlap.
    func testSettingAValueStrictlyInsideLeavesNoOverlaps() throws {
        let map = try newMap()
        (map as AnyObject).setObjectBySelector?("A", forRange: try range(0, limit: 10))
        (map as AnyObject).setObjectBySelector?("C", forRange: try range(3, limit: 5))
        XCTAssertEqual(map.description, "[0,3)=A [5,10)=A [3,5)=C ")
        XCTAssertEqual(try values(map), ["A", "A", "C"])
    }

    // Incrementing over a range that covers a smaller element adds to that
    // element and sets the amount on the parts of the range outside it. A
    // subtraction that kept the smaller element's part in the leftover
    // pieces would overwrite the sum with the bare amount.
    func testIncrementingOverASmallerElementKeepsItsSum() throws {
        let map = try newMap()
        (map as AnyObject).incrementNumbersBySelector?(4, inRange: try range(7, limit: 8))
        (map as AnyObject).incrementNumbersBySelector?(4, inRange: try range(4, limit: 13))
        XCTAssertEqual(map.description, "[7,8)=8 [4,7)=4 [8,13)=4 ")
    }

    // The value is sent intValue, so a string holding a number counts as
    // that number, and a missing value counts as zero.
    func testIncrementingReadsAnyValueWithIntValue() throws {
        let map = try newMap()
        (map as AnyObject).setObjectBySelector?("40", forRange: try range(0, limit: 4))
        (map as AnyObject).setObjectBySelector?(nil, forRange: try range(4, limit: 8))
        (map as AnyObject).incrementNumbersBySelector?(2, inRange: try range(0, limit: 8))
        XCTAssertEqual(map.description, "[0,4)=42 [4,8)=2 ")
    }

    // An element stored with no range never intersects any range, so it is
    // never split or replaced.
    func testAValueSetForAMissingRangeIsKept() throws {
        let map = try newMap()
        (map as AnyObject).setObjectBySelector?("x", forRange: nil)
        (map as AnyObject).incrementNumbersBySelector?(1, inRange: try range(0, limit: 3))
        XCTAssertEqual(map.description, "(null)=x [0,3)=1 ")
        XCTAssertEqual(try values(map), ["x", "1"])
    }
}
