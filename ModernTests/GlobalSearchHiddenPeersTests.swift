//
//  GlobalSearchHiddenPeersTests.swift
//  ModernTests
//

import XCTest
@testable import iTerm2SharedARC

// A tab holds only the selected member of a workgroup peer group, so Global Search has to add the
// other members itself.
final class GlobalSearchHiddenPeersTests: XCTestCase {
    private func makeSession() -> PTYSession {
        return PTYSession(synthetic: false)!
    }

    /// Makes a stand-in showing `live`. In the app both sessions of a stand-in pair have a view,
    /// because the stand-in takes the live session's status bar and find driver from its view.
    private func makeStandIn(for live: PTYSession) -> PTYSession {
        live.view = SessionView(frame: .zero)
        let standIn = PTYSession(synthetic: true)!
        standIn.view = SessionView(frame: .zero)
        standIn.live = live
        return standIn
    }

    private func makePort(leader: PTYSession, peer: PTYSession) -> PTYSessionPeerPort {
        return PTYSessionPeerPort(peers: ["ROOT": iTermPromise(value: leader),
                                          "P1": iTermPromise(value: peer)],
                                  activeSessionIdentifier: "ROOT",
                                  leaderIdentifier: "ROOT")
    }

    private func assertSameSessions(_ actual: [PTYSession],
                                    _ expected: [PTYSession],
                                    file: StaticString = #filePath,
                                    line: UInt = #line) {
        XCTAssertEqual(actual.count, expected.count, file: file, line: line)
        XCTAssertEqual(Set(actual.map { ObjectIdentifier($0) }),
                       Set(expected.map { ObjectIdentifier($0) }),
                       file: file,
                       line: line)
    }

    func testSessionsWithoutPeersAreUnchanged() {
        let first = makeSession()
        let second = makeSession()
        let actual = PTYSession.sessionsToSearchGlobally(inTabs: [first, second])
        XCTAssertEqual(actual.map { ObjectIdentifier($0) },
                       [first, second].map { ObjectIdentifier($0) })
    }

    func testHiddenPeerIsIncluded() {
        let leader = makeSession()
        let hidden = makeSession()
        let other = makeSession()
        let port = makePort(leader: leader, peer: hidden)
        withExtendedLifetime(port) {
            assertSameSessions(PTYSession.sessionsToSearchGlobally(inTabs: [leader, other]),
                               [leader, hidden, other])
        }
    }

    // Members of a workgroup on a tmux server can be in tabs at the same time.
    func testPeersThatAreBothInTabsAreIncludedOnce() {
        let leader = makeSession()
        let peer = makeSession()
        let port = makePort(leader: leader, peer: peer)
        withExtendedLifetime(port) {
            assertSameSessions(PTYSession.sessionsToSearchGlobally(inTabs: [leader, peer]),
                               [leader, peer])
        }
    }

    // While a filter or Instant Replay is showing, the tab holds a stand-in. Revealing a peer ends
    // it, so the live session is searched to keep its results usable.
    func testLiveSessionWithPeersIsSearchedInsteadOfStandIn() {
        let leader = makeSession()
        let hidden = makeSession()
        let standIn = makeStandIn(for: leader)
        let port = makePort(leader: leader, peer: hidden)
        withExtendedLifetime(port) {
            assertSameSessions(PTYSession.sessionsToSearchGlobally(inTabs: [standIn]),
                               [leader, hidden])
        }
        standIn.live = nil
    }

    func testStandInWithoutPeersIsSearched() {
        let live = makeSession()
        let standIn = makeStandIn(for: live)
        assertSameSessions(PTYSession.sessionsToSearchGlobally(inTabs: [standIn]), [standIn])
        standIn.live = nil
    }
}
