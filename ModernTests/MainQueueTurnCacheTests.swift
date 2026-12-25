//
//  MainQueueTurnCacheTests.swift
//  ModernTests
//

import XCTest
@testable import iTerm2SharedARC

final class MainQueueTurnCacheTests: XCTestCase {
    // Saving restorable state asks for every window's Space in one turn of the main queue; the
    // window server's list of desktops is fetched once for all of them.
    func testComputesOncePerTurn() {
        var endOfTurn = [() -> Void]()
        let cache = MainQueueTurnCache<[Int]?>(afterThisTurn: { endOfTurn.append($0) })
        var computed = 0
        let compute: () -> [Int]? = {
            computed += 1
            return [computed]
        }
        XCTAssertEqual(cache.value(compute), [1])
        XCTAssertEqual(cache.value(compute), [1])
        XCTAssertEqual(computed, 1)

        endOfTurn.forEach { $0() }
        endOfTurn.removeAll()
        XCTAssertEqual(cache.value(compute), [2])
        XCTAssertEqual(computed, 2)
    }

    // When the private function is missing the value is nil, and that is kept for the turn too.
    func testKeepsNilForTheTurn() {
        let cache = MainQueueTurnCache<[Int]?>(afterThisTurn: { _ in })
        var computed = 0
        XCTAssertNil(cache.value { computed += 1; return nil })
        XCTAssertNil(cache.value { computed += 1; return nil })
        XCTAssertEqual(computed, 1)
    }

    func testRealMainQueueEndsTheTurn() {
        let cache = MainQueueTurnCache<Int>()
        var computed = 0
        XCTAssertEqual(cache.value { computed += 1; return computed }, 1)
        let nextTurn = expectation(description: "next turn")
        DispatchQueue.main.async {
            XCTAssertEqual(cache.value { computed += 1; return computed }, 2)
            nextTurn.fulfill()
        }
        wait(for: [nextTurn], timeout: 10)
    }
}
