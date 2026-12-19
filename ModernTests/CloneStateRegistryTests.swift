//
//  CloneStateRegistryTests.swift
//  ModernTests
//

import XCTest
@testable import iTerm2SharedARC

final class CloneStateRegistryTests: XCTestCase {
    private let keyA = String(repeating: "a", count: 32)
    private let keyB = String(repeating: "b", count: 32)
    private var clock = Date(timeIntervalSinceReferenceDate: 0)
    private lazy var registry = CloneStateRegistry(now: { [unowned self] in self.clock })

    func testRegisterThenUpdateWithKey() {
        let token = registry.issueToken(for: .local)
        XCTAssertEqual(token.count, 32)
        XCTAssertEqual(registry.handleReport("\(token):\(keyA):AAA", from: .local), .registered)
        XCTAssertEqual(registry.state(for: .local), "AAA")
        XCTAssertEqual(registry.handleReport(":\(keyA):BBB", from: .local), .updated)
        XCTAssertEqual(registry.state(for: .local), "BBB")
    }

    func testTokensDiffer() {
        XCTAssertNotEqual(registry.issueToken(for: .local), registry.issueToken(for: .connection(depth: 0)))
    }

    func testWrongTokenOrKeyIsRejected() {
        let token = registry.issueToken(for: .local)
        XCTAssertEqual(registry.handleReport("\(keyB):\(keyA):AAA", from: .local), .rejected("wrong token"))
        XCTAssertEqual(registry.handleReport(":\(keyA):AAA", from: .local), .rejected("unregistered key"))
        XCTAssertEqual(registry.handleReport("\(token):\(keyA):AAA", from: .local), .registered)
        XCTAssertEqual(registry.handleReport(":\(keyB):EVIL", from: .local), .rejected("unregistered key"))
        XCTAssertEqual(registry.state(for: .local), "AAA")
    }

    /// A token given to one shell is no good for another.
    func testTokenIsPerIssuer() {
        let token = registry.issueToken(for: .local)
        _ = registry.issueToken(for: .connection(depth: 0))
        XCTAssertEqual(registry.handleReport("\(token):\(keyA):AAA", from: .connection(depth: 0)),
                       .rejected("wrong token"))
        XCTAssertEqual(registry.handleReport("\(token):\(keyA):AAA", from: .connection(depth: 1)),
                       .rejected("no token was given to connection(depth: 1)"))
        XCTAssertNil(registry.state(for: .connection(depth: 0)))
    }

    /// Two registrations with one token: someone else had it, so neither is trusted.
    func testSecondRegistrationDisables() {
        let token = registry.issueToken(for: .local)
        XCTAssertEqual(registry.handleReport("\(token):\(keyA):AAA", from: .local), .registered)
        XCTAssertEqual(registry.handleReport("\(token):\(keyB):EVIL", from: .local), .disabled)
        XCTAssertNil(registry.state(for: .local))
        XCTAssertEqual(registry.handleReport(":\(keyA):AAA", from: .local), .rejected("disabled"))
        XCTAssertEqual(registry.handleReport(":\(keyB):EVIL", from: .local), .rejected("disabled"))
    }

    func testSameShellRegisteringAgainIsAnUpdate() {
        let token = registry.issueToken(for: .local)
        XCTAssertEqual(registry.handleReport("\(token):\(keyA):AAA", from: .local), .registered)
        XCTAssertEqual(registry.handleReport("\(token):\(keyA):BBB", from: .local), .updated)
        XCTAssertEqual(registry.state(for: .local), "BBB")
    }

    func testExpiredAtFirstPrompt() {
        let token = registry.issueToken(for: .local)
        registry.expireToken(for: .local)
        XCTAssertEqual(registry.handleReport("\(token):\(keyA):AAA", from: .local), .rejected("expired token"))
        XCTAssertNil(registry.state(for: .local))
    }

    func testExpireUnusedTokens() {
        let local = registry.issueToken(for: .local)
        let remote = registry.issueToken(for: .connection(depth: 0))
        XCTAssertEqual(registry.handleReport("\(local):\(keyA):L", from: .local), .registered)
        registry.expireUnusedTokens()
        XCTAssertEqual(registry.handleReport(":\(keyA):L2", from: .local), .updated)
        XCTAssertEqual(registry.handleReport("\(remote):\(keyA):R", from: .connection(depth: 0)),
                       .rejected("expired token"))
    }

    /// The first prompt after registering doesn't undo it.
    func testExpiringAfterRegisteringKeepsTheKey() {
        let token = registry.issueToken(for: .local)
        XCTAssertEqual(registry.handleReport("\(token):\(keyA):AAA", from: .local), .registered)
        registry.expireToken(for: .local)
        XCTAssertEqual(registry.handleReport(":\(keyA):BBB", from: .local), .updated)
        // But a second registration is still caught.
        XCTAssertEqual(registry.handleReport("\(token):\(keyB):EVIL", from: .local), .disabled)
    }

    func testExpiresAfterItsLifetime() {
        let token = registry.issueToken(for: .local)
        clock += CloneStateRegistry.tokenLifetime + 1
        XCTAssertEqual(registry.handleReport("\(token):\(keyA):AAA", from: .local), .rejected("expired token"))
    }

    func testUsableWithinItsLifetime() {
        let token = registry.issueToken(for: .local)
        clock += CloneStateRegistry.tokenLifetime - 1
        XCTAssertEqual(registry.handleReport("\(token):\(keyA):AAA", from: .local), .registered)
    }

    func testMalformed() {
        let token = registry.issueToken(for: .local)
        for payload in ["", "\(token)", "\(token):\(keyA)", "\(token):\(keyA):", "\(token):short:AAA",
                        "\(token):\(keyA):A+A", "\(token):\(keyA):A=", "\(token):\(keyA):AA:A",
                        "\(token):\(String(repeating: "g", count: 32)):AAA"] {
            XCTAssertEqual(registry.handleReport(payload, from: .local), .rejected("malformed"), payload)
        }
        // None of those spent the token.
        XCTAssertEqual(registry.handleReport("\(token):\(keyA):AAA", from: .local), .registered)
    }

    /// A state too long for ITERM2_CLONE_STATE leaves none, rather than an older one.
    func testTooLongStateLeavesNone() {
        let token = registry.issueToken(for: .local)
        let long = String(repeating: "A", count: CloneSessionBuiltInFunction.maximumEncodedLength + 1)
        XCTAssertEqual(registry.handleReport("\(token):\(keyA):\(long)", from: .local), .registered)
        XCTAssertNil(registry.state(for: .local))
        XCTAssertEqual(registry.handleReport(":\(keyA):AAA", from: .local), .updated)
        XCTAssertEqual(registry.state(for: .local), "AAA")
        XCTAssertEqual(registry.handleReport(":\(keyA):\(long)", from: .local), .updated)
        XCTAssertNil(registry.state(for: .local))
    }

    /// What a session server keeps: registered and disabled shells, never tokens.
    func testSavedFormRoundTrip() throws {
        let local = registry.issueToken(for: .local)
        XCTAssertEqual(registry.handleReport("\(local):\(keyA):AAA", from: .local), .registered)
        let remote = registry.issueToken(for: .connection(depth: 0))
        XCTAssertEqual(registry.handleReport("\(remote):\(keyA):RRR", from: .connection(depth: 0)), .registered)
        XCTAssertEqual(registry.handleReport("\(remote):\(keyB):XXX", from: .connection(depth: 0)), .disabled)
        let unused = registry.issueToken(for: .connection(depth: 1))
        let saved = try XCTUnwrap(registry.savedForm)
        XCTAssertFalse(saved.contains(local))
        XCTAssertFalse(saved.contains(remote))
        XCTAssertFalse(saved.contains(unused))

        let restored = CloneStateRegistry(now: { [unowned self] in self.clock })
        restored.restore(savedForm: saved)
        XCTAssertEqual(restored.state(for: .local), "AAA")
        // The key goes on working; tokens don't.
        XCTAssertEqual(restored.handleReport(":\(keyA):BBB", from: .local), .updated)
        XCTAssertEqual(restored.state(for: .local), "BBB")
        XCTAssertEqual(restored.handleReport("\(local):\(keyB):CCC", from: .local), .rejected("wrong token"))
        XCTAssertEqual(restored.handleReport(":\(keyB):CCC", from: .local), .rejected("unregistered key"))
        // Still disabled, and the unused token is gone.
        XCTAssertEqual(restored.handleReport(":\(keyA):RRR", from: .connection(depth: 0)), .rejected("disabled"))
        XCTAssertEqual(restored.handleReport("\(unused):\(keyA):NEW", from: .connection(depth: 1)),
                       .rejected("no token was given to connection(depth: 1)"))
    }

    func testSavedFormIsNilWithNothingRegistered() {
        _ = registry.issueToken(for: .local)
        XCTAssertNil(registry.savedForm)
    }

    /// Anything malformed in a saved form is left out, so it can't plant a bad key or state.
    func testRestoreIgnoresMalformedEntries() {
        let restored = CloneStateRegistry(now: { [unowned self] in self.clock })
        restored.restore(savedForm: "not json")
        XCTAssertNil(restored.state(for: .local))
        restored.restore(savedForm: #"[{"key":"short","state":"AAA","disabled":false},{"depth":0,"key":"\#(keyA)","state":"a b","disabled":false},{"depth":1,"key":"\#(keyA)","state":"OK","disabled":false}]"#)
        XCTAssertNil(restored.state(for: .local))
        XCTAssertNil(restored.state(for: .connection(depth: 0)))
        XCTAssertEqual(restored.state(for: .connection(depth: 1)), "OK")
    }

    func testDidChangeIsCalled() {
        var calls = 0
        registry.didChange = { calls += 1 }
        let token = registry.issueToken(for: .local)
        _ = registry.handleReport("\(token):\(keyA):AAA", from: .local)
        // Nothing changes for these.
        _ = registry.handleReport(":\(keyB):BBB", from: .local)
        registry.expireUnusedTokens()
        registry.revokeAll()
        XCTAssertEqual(calls, 3)
    }

    func testDiscardConnections() {
        let local = registry.issueToken(for: .local)
        let outer = registry.issueToken(for: .connection(depth: 0))
        let inner = registry.issueToken(for: .connection(depth: 1))
        XCTAssertEqual(registry.handleReport("\(local):\(keyA):L", from: .local), .registered)
        XCTAssertEqual(registry.handleReport("\(outer):\(keyA):O", from: .connection(depth: 0)), .registered)
        XCTAssertEqual(registry.handleReport("\(inner):\(keyA):I", from: .connection(depth: 1)), .registered)
        registry.discardConnections(atOrDeeperThan: 1)
        XCTAssertEqual(registry.state(for: .connection(depth: 0)), "O")
        XCTAssertNil(registry.state(for: .connection(depth: 1)))
        registry.discardConnections(atOrDeeperThan: 0)
        XCTAssertNil(registry.state(for: .connection(depth: 0)))
        XCTAssertEqual(registry.state(for: .local), "L")
    }

    func testRevokeAll() {
        let token = registry.issueToken(for: .local)
        XCTAssertEqual(registry.handleReport("\(token):\(keyA):AAA", from: .local), .registered)
        registry.revokeAll()
        XCTAssertNil(registry.state(for: .local))
        XCTAssertEqual(registry.handleReport(":\(keyA):BBB", from: .local), .rejected("no token was given to local"))
    }

    /// A new token replaces the old one, as when a session's shell is restarted.
    func testReissueReplaces() {
        let first = registry.issueToken(for: .local)
        XCTAssertEqual(registry.handleReport("\(first):\(keyA):AAA", from: .local), .registered)
        let second = registry.issueToken(for: .local)
        XCTAssertNil(registry.state(for: .local))
        XCTAssertEqual(registry.handleReport(":\(keyA):BBB", from: .local), .rejected("unregistered key"))
        XCTAssertEqual(registry.handleReport("\(second):\(keyB):CCC", from: .local), .registered)
    }
}
