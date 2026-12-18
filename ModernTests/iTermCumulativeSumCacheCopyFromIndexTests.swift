//
//  iTermCumulativeSumCacheCopyFromIndexTests.swift
//  ModernTests
//
//  -[iTermCumulativeSumCache copyFromIndex:] must match a copy that has had its first values
//  removed one at a time.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermCumulativeSumCacheCopyFromIndexTests: XCTestCase {
    func testCopyFromIndexMatchesCopyThenRemoveFirstValues() {
        let cache = iTermCumulativeSumCache()
        for value in [4, 3, 0, 5, 7, 2] {
            cache.appendValue(value)
        }
        // Give the source an offset, as dropping lines and then a block from the head does.
        cache.setFirstValue(1)
        cache.removeFirstValue()
        XCTAssertEqual(cache.offset, -4)

        let count = cache.count
        XCTAssertEqual(count, 5)
        for start in 0...count {
            let actual = cache.copy(from: start)
            let expected = cache.copy() as! iTermCumulativeSumCache
            for _ in 0..<start {
                expected.removeFirstValue()
            }
            XCTAssertEqual(actual.count, expected.count, "start \(start)")
            XCTAssertEqual(actual.offset, expected.offset, "start \(start)")
            XCTAssertEqual(actual.sumOfAllValues, expected.sumOfAllValues, "start \(start)")
            XCTAssertEqual(actual.description, expected.description, "start \(start)")
            for i in 0..<min(actual.count, expected.count) {
                XCTAssertEqual(actual.value(at: i), expected.value(at: i), "start \(start) index \(i)")
                XCTAssertEqual(actual.sum(at: i), expected.sum(at: i), "start \(start) index \(i)")
                XCTAssertEqual(actual.sumOfValues(in: NSRange(location: 0, length: i + 1)),
                               expected.sumOfValues(in: NSRange(location: 0, length: i + 1)),
                               "start \(start) index \(i)")
            }
            for value in -1...(expected.sumOfAllValues + 1) {
                var actualRoundUp = ObjCBool(true)
                var expectedRoundUp = ObjCBool(true)
                XCTAssertEqual(actual.indexContainingValue(value, roundUp: &actualRoundUp),
                               expected.indexContainingValue(value, roundUp: &expectedRoundUp),
                               "start \(start) value \(value)")
                XCTAssertEqual(actualRoundUp.boolValue, expectedRoundUp.boolValue, "start \(start) value \(value)")
            }
        }
    }

    func testCopyFromIndexWithNoValuesLeftHasNoOffset() {
        let cache = iTermCumulativeSumCache()
        cache.appendValue(7)

        let empty = cache.copy(from: 1)
        XCTAssertEqual(empty.count, 0)
        XCTAssertEqual(empty.offset, 0)

        // The source is unchanged, and the copy starts over like a new cache.
        XCTAssertEqual(cache.count, 1)
        XCTAssertEqual(cache.sumOfAllValues, 7)
        empty.appendValue(3)
        XCTAssertEqual(empty.sumOfAllValues, 3)
        XCTAssertEqual(empty.offset, 0)
    }
}
