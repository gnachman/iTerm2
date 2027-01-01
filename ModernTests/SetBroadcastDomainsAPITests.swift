//
//  SetBroadcastDomainsAPITests.swift
//  ModernTests
//
//  The Python API's set-broadcast-domains request (iterm2.async_set_broadcast_domains) names
//  groups of sessions, each of which then receives the input typed into any of its members.
//  A session may belong to only one group, so a request in which two groups share a session is
//  refused with the BroadcastDomainsNotDisjoint status and leaves the window's broadcast
//  settings as they were. These tests send the request to iTermAPIHelper for the sessions of a
//  real terminal window.
//

import XCTest
@testable import iTerm2SharedARC

final class SetBroadcastDomainsAPITests: XCTestCase {
    private var fixture: TerminalWindowTestFixture?

    override func tearDown() {
        fixture?.close()
        fixture = nil
        super.tearDown()
    }

    /// Opens a window with `count` tabs of one session each and returns the sessions' identifiers.
    private func makeWindow(sessionCount count: Int) throws -> (PseudoTerminal, [String]) {
        let fixture = TerminalWindowTestFixture()
        self.fixture = fixture
        var sessions = [try XCTUnwrap(fixture.terminal.currentSession())]
        while sessions.count < count {
            sessions.append(fixture.addTab())
        }
        return (fixture.terminal, sessions.map { $0.guid })
    }

    /// Sends a set-broadcast-domains request with one domain per element of `domains` and
    /// returns the status of the response, or nil if the handler never answered. An
    /// Objective-C exception raised while handling the request fails the test.
    private func setBroadcastDomains(_ domains: [[String]],
                                     file: StaticString = #filePath,
                                     line: UInt = #line) throws -> ITMSetBroadcastDomainsResponse_Status? {
        let request = ITMSetBroadcastDomainsRequest()
        for sessionIDs in domains {
            let domain = ITMBroadcastDomain()
            for sessionID in sessionIDs {
                domain.sessionIdsArray.add(sessionID)
            }
            request.broadcastDomainsArray.add(domain)
        }
        let helper = try XCTUnwrap(iTermAPIHelper.sharedInstance())
        var status: ITMSetBroadcastDomainsResponse_Status?
        let error = ObjCTryImpl {
            helper.apiServerSetBroadcastDomainsRequest(request) { response in
                status = response?.status
            }
        }
        XCTAssertNil(error, "Setting the broadcast domains raised an exception", file: file, line: line)
        return status
    }

    /// The identifiers of the sessions that receive input typed into the window's current
    /// session.
    private func broadcastSessionIDs(_ terminal: PseudoTerminal) -> Set<String> {
        Set((terminal.broadcastSessions() as? [PTYSession] ?? []).map { $0.guid })
    }

    // Two domains that share the session b are refused, and the window does not start
    // broadcasting.
    func testOverlappingDomainsAreRefused() throws {
        let (terminal, ids) = try makeWindow(sessionCount: 3)
        let (a, b, c) = (ids[0], ids[1], ids[2])

        let status = try setBroadcastDomains([[a, b], [b, c]])

        // Raw values are compared so that a failure prints which status came back.
        XCTAssertEqual(status?.rawValue, ITMSetBroadcastDomainsResponse_Status.broadcastDomainsNotDisjoint.rawValue)
        XCTAssertEqual(terminal.broadcastMode(), .BROADCAST_OFF)
        XCTAssertEqual(broadcastSessionIDs(terminal), [])
    }

    // Two domains with no session in common are accepted, and the window broadcasts within
    // each of them.
    func testDisjointDomainsAreAccepted() throws {
        let (terminal, ids) = try makeWindow(sessionCount: 4)
        let (a, b, c, d) = (ids[0], ids[1], ids[2], ids[3])

        let status = try setBroadcastDomains([[a, b], [c, d]])

        XCTAssertEqual(status?.rawValue, ITMSetBroadcastDomainsResponse_Status.ok.rawValue)
        XCTAssertEqual(terminal.broadcastMode(), .BROADCAST_CUSTOM)
        // Input typed into the window's current session goes to the domain that holds it.
        let current = try XCTUnwrap(terminal.currentSession()?.guid)
        let expected: Set<String> = [a, b].contains(current) ? [a, b] : [c, d]
        XCTAssertEqual(broadcastSessionIDs(terminal), expected)
    }

    // The Python API's BroadcastDomain.add_session appends without checking for duplicates, so
    // a domain can name one session twice. That does not make the domains overlap, and the
    // request is accepted.
    func testSessionRepeatedWithinOneDomainIsAccepted() throws {
        let (terminal, ids) = try makeWindow(sessionCount: 4)
        let (a, b, c, d) = (ids[0], ids[1], ids[2], ids[3])

        let status = try setBroadcastDomains([[a, b, a], [c, d]])

        XCTAssertEqual(status?.rawValue, ITMSetBroadcastDomainsResponse_Status.ok.rawValue)
        XCTAssertEqual(terminal.broadcastMode(), .BROADCAST_CUSTOM)
        let current = try XCTUnwrap(terminal.currentSession()?.guid)
        let expected: Set<String> = [a, b].contains(current) ? [a, b] : [c, d]
        XCTAssertEqual(broadcastSessionIDs(terminal), expected)
    }
}
