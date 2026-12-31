//
//  CompanionWatchedSessionsTests.swift
//  ModernTests
//
//  A session the phone is streaming counts as seen, which is what lets a hidden
//  workgroup Diff member launch while it is watched from the phone.
//

import XCTest
@testable import iTerm2SharedARC

@MainActor
final class CompanionWatchedSessionsTests: XCTestCase {
    func testWatchedSessionIsVisibleForDeferredDiff() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        // No delegate, as for a buried peer.
        XCTAssertFalse(session.isVisibleForDeferredDiff)
        CompanionWatchedSessions.add(session)
        XCTAssertTrue(session.isVisibleForDeferredDiff)
        CompanionWatchedSessions.remove(guid: session.guid)
        XCTAssertFalse(session.isVisibleForDeferredDiff)
    }

    /// The cadence controller reads this to keep a streamed session updating quickly.
    func testIsStreamingToCompanionFollowsTheRegistry() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        XCTAssertFalse(session.isStreamingToCompanion)
        CompanionWatchedSessions.add(session)
        XCTAssertTrue(session.isStreamingToCompanion)
        CompanionWatchedSessions.remove(guid: session.guid)
        XCTAssertFalse(session.isStreamingToCompanion)
    }

    /// Two phones can watch one session. It stays watched until both stop.
    func testWatchedUntilEveryStreamEnds() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        CompanionWatchedSessions.add(session)
        CompanionWatchedSessions.add(session)
        CompanionWatchedSessions.remove(guid: session.guid)
        XCTAssertTrue(CompanionWatchedSessions.contains(session))
        CompanionWatchedSessions.remove(guid: session.guid)
        XCTAssertFalse(CompanionWatchedSessions.contains(session))
        // An extra remove is harmless.
        CompanionWatchedSessions.remove(guid: session.guid)
        XCTAssertFalse(CompanionWatchedSessions.contains(session))
    }
}
