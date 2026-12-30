//
//  GlobalSearchEngineLimitTests.swift
//  ModernTests
//
//  Tests that Find Globally's search engine stops keeping a session's matches at the limit.
//  Sessions and screens are real.
//

import XCTest
@testable import iTerm2SharedARC

final class GlobalSearchEngineLimitTests: XCTestCase {
    private struct Outcome {
        var resultCount = 0
        var truncated = false
    }

    // A session with `lines` lines of text, each containing “line”.
    private func makeSession(lines: Int) throws -> PTYSession {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        let screen = session.screen
        screen.delegate = session
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.terminalEnabled = true
            mutableState.terminal?.termType = "xterm"
            screen.destructivelySetScreenWidth(80, height: 24, mutableState: mutableState)
            mutableState.maxScrollbackLines = 1000
            for i in 0..<lines {
                mutableState.appendString(atCursor: "line \(i)")
                mutableState.appendCarriageReturnLineFeed()
            }
        })
        return session
    }

    // Runs a search to completion and reports what the engine passed on for `session`.
    private func search(_ sessions: [PTYSession], limit: Int) -> (engine: iTermGlobalSearchEngine,
                                                                  outcomes: [String: Outcome]) {
        var outcomes = [String: Outcome]()
        let finished = expectation(description: "search finished")
        var engine: iTermGlobalSearchEngine?
        engine = iTermGlobalSearchEngine(query: "line",
                                         sessions: sessions,
                                         mode: .caseSensitiveSubstring,
                                         limitPerSession: limit) { session, results, _ in
            guard let session else {
                finished.fulfill()
                return
            }
            outcomes[session.guid, default: Outcome()].resultCount += results?.count ?? 0
        }
        // The engine stops a search once, when its last cursor is done.
        wait(for: [finished], timeout: 60)
        let result = engine!
        for session in sessions {
            outcomes[session.guid, default: Outcome()].truncated = result.resultsWereTruncated(for: session)
        }
        return (result, outcomes)
    }

    func testASessionOverTheLimitKeepsExactlyTheLimit() throws {
        let session = try makeSession(lines: 50)
        let (engine, outcomes) = search([session], limit: 10)
        XCTAssertEqual(engine.limitPerSession, 10)
        XCTAssertEqual(outcomes[session.guid]?.resultCount, 10)
        XCTAssertEqual(outcomes[session.guid]?.truncated, true)
    }

    func testASessionUnderTheLimitKeepsEverything() throws {
        let session = try makeSession(lines: 50)
        let (_, outcomes) = search([session], limit: 100)
        XCTAssertEqual(outcomes[session.guid]?.resultCount, 50)
        XCTAssertEqual(outcomes[session.guid]?.truncated, false)
    }

    func testOneSessionReachingTheLimitDoesNotStopAnother() throws {
        let big = try makeSession(lines: 50)
        let small = try makeSession(lines: 5)
        let (_, outcomes) = search([big, small], limit: 10)
        XCTAssertEqual(outcomes[big.guid]?.resultCount, 10)
        XCTAssertEqual(outcomes[big.guid]?.truncated, true)
        XCTAssertEqual(outcomes[small.guid]?.resultCount, 5)
        XCTAssertEqual(outcomes[small.guid]?.truncated, false)
    }

    // Creates a fold cursor over lines 5 through 45 (41 matches of “line”), lets `adjust` change
    // it before results arrive, and returns the groups it produces.
    private func foldGroups(maxResults: UInt,
                            adjust: (iTermGlobalSearchEngineFoldCursor) -> Void = { _ in }) throws -> [iTermGlobalSearchFoldGroup] {
        let session = try makeSession(lines: 50)
        session.screen.foldAbsLineRange(NSRange(location: 5, length: 40))
        session.screen.waitForQueuedTokensForTesting()
        let cursor = iTermGlobalSearchEngineFoldCursor(query: "line",
                                                       mode: .caseSensitiveSubstring,
                                                       session: session,
                                                       maxResults: maxResults)
        // Results arrive on the main queue later, so this runs before any of them.
        adjust(cursor)
        var groups = [iTermGlobalSearchFoldGroup]()
        let finished = expectation(description: "fold search finished")
        // Consume from the main queue, where results arrive, until the search is done.
        func consume() {
            let more = cursor.consumeAvailable { results, _ in
                groups += results.compactMap { $0 as? iTermGlobalSearchFoldGroup }
            }
            if more {
                DispatchQueue.main.async(execute: consume)
            } else {
                finished.fulfill()
            }
        }
        DispatchQueue.main.async(execute: consume)
        wait(for: [finished], timeout: 60)
        return groups
    }

    // Building a fold match is costly (a snippet and two resilient coordinates), so the fold
    // cursor builds no more than it is allowed, even when a fold holds many more matches.
    func testTheFoldCursorBuildsNoMoreThanItIsAllowed() throws {
        let groups = try foldGroups(maxResults: 3)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups.first?.results.count, 3)
        // The label counts every match in the fold, not just the results that were built.
        XCTAssertEqual(groups.first?.snippet?.string.contains("41"), true)
    }

    // The session's room shrinks as other results come in, after the fold search has started
    // with a larger allowance. The cursor builds only what is allowed when results arrive.
    func testTheFoldCursorHonorsAnAllowanceThatShrinksAfterTheSearchStarts() throws {
        let groups = try foldGroups(maxResults: 10) { $0.maxResults = 3 }
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups.first?.results.count, 3)
    }
}
