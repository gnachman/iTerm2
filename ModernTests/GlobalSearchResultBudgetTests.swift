//
//  GlobalSearchResultBudgetTests.swift
//  ModernTests
//
//  Tests of the per-session limit on how many matches the Find Globally window keeps.
//

import XCTest
@testable import iTerm2SharedARC

final class GlobalSearchResultBudgetTests: XCTestCase {
    private func results(_ count: Int) -> [iTermGlobalSearchResultProtocol] {
        return (0..<count).map { _ in iTermGlobalSearchResult() }
    }

    private func foldGroup(matches: Int) -> iTermGlobalSearchFoldGroup {
        let group = iTermGlobalSearchFoldGroup(session: nil, snippet: nil)
        for _ in 0..<matches {
            group.addResult(iTermGlobalFoldSearchResult())
        }
        return group
    }

    func testAdmitsEverythingUnderTheLimit() {
        let budget = GlobalSearchResultBudget(limitPerSession: 10)
        XCTAssertEqual(budget.admit(results(4), sessionGUID: "a").count, 4)
        XCTAssertEqual(budget.admit(results(6), sessionGUID: "a").count, 6)
        XCTAssertFalse(budget.isTruncated(sessionGUID: "a"))
    }

    func testReachingTheLimitExactlyIsNotTruncation() {
        let budget = GlobalSearchResultBudget(limitPerSession: 10)
        XCTAssertEqual(budget.admit(results(10), sessionGUID: "a").count, 10)
        XCTAssertFalse(budget.isTruncated(sessionGUID: "a"))
        // A cursor may still produce one more, which would show that the session has more.
        XCTAssertEqual(budget.maxResultsToProduce(sessionGUID: "a"), 1)
    }

    func testGoingOverTheLimitKeepsTheLeadingResultsAndTruncates() {
        let budget = GlobalSearchResultBudget(limitPerSession: 10)
        let batch = results(15)
        let admitted = budget.admit(batch, sessionGUID: "a")
        XCTAssertEqual(admitted.count, 10)
        XCTAssertTrue(zip(admitted, batch).allSatisfy { $0 === $1 })
        XCTAssertTrue(budget.isTruncated(sessionGUID: "a"))
        XCTAssertEqual(budget.admit(results(1), sessionGUID: "a").count, 0)
    }

    func testMaxResultsToProduceIsOneMoreThanTheRoomLeft() {
        let budget = GlobalSearchResultBudget(limitPerSession: 10)
        XCTAssertEqual(budget.maxResultsToProduce(sessionGUID: "a"), 11)
        _ = budget.admit(results(7), sessionGUID: "a")
        XCTAssertEqual(budget.maxResultsToProduce(sessionGUID: "a"), 4)
    }

    func testSessionsHaveSeparateLimits() {
        let budget = GlobalSearchResultBudget(limitPerSession: 10)
        _ = budget.admit(results(11), sessionGUID: "a")
        XCTAssertTrue(budget.isTruncated(sessionGUID: "a"))
        XCTAssertFalse(budget.isTruncated(sessionGUID: "b"))
        XCTAssertEqual(budget.admit(results(10), sessionGUID: "b").count, 10)
        XCTAssertFalse(budget.isTruncated(sessionGUID: "b"))
    }

    func testAFoldGroupCountsEachOfItsMatches() {
        let budget = GlobalSearchResultBudget(limitPerSession: 10)
        XCTAssertEqual(budget.admit([foldGroup(matches: 8)], sessionGUID: "a").count, 1)
        XCTAssertEqual(budget.maxResultsToProduce(sessionGUID: "a"), 3)
    }

    func testAFoldGroupThatDoesNotFitIsTrimmedToTheRoomLeft() throws {
        let budget = GlobalSearchResultBudget(limitPerSession: 10)
        _ = budget.admit(results(7), sessionGUID: "a")
        let group = foldGroup(matches: 5)
        let admitted = budget.admit([group], sessionGUID: "a")
        XCTAssertEqual(admitted.count, 1)
        let trimmed = try XCTUnwrap(admitted.first as? iTermGlobalSearchFoldGroup)
        XCTAssertEqual(trimmed.results.count, 3)
        XCTAssertTrue(zip(trimmed.results, group.results).allSatisfy { $0 === $1 })
        XCTAssertTrue(budget.isTruncated(sessionGUID: "a"))
    }

    func testAFoldGroupLargerThanTheLimitStillShowsTheSession() {
        let budget = GlobalSearchResultBudget(limitPerSession: 10)
        let admitted = budget.admit([foldGroup(matches: 50)], sessionGUID: "a")
        XCTAssertEqual((admitted.first as? iTermGlobalSearchFoldGroup)?.results.count, 10)
        XCTAssertTrue(budget.isTruncated(sessionGUID: "a"))
    }

    func testATruncatedSessionProducesNothingMore() {
        let budget = GlobalSearchResultBudget(limitPerSession: 10)
        _ = budget.admit(results(11), sessionGUID: "a")
        XCTAssertEqual(budget.maxResultsToProduce(sessionGUID: "a"), 0)
    }

    func testTheDefaultLimitIsTenThousand() {
        XCTAssertEqual(GlobalSearchResultBudget.defaultLimitPerSession, 10_000)
    }

    // The notice writes the limit the way the user's locale writes numbers, such as 10,000.
    func testTheTruncationNoticeGroupsDigits() {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        let expected = formatter.string(from: NSNumber(value: 10_000))!
        let text = GlobalSearchTruncationNotice(limit: 10_000).text
        XCTAssertTrue(text.contains(expected), "\(text) does not contain \(expected)")
    }
}
