//
//  SecretServerTests.swift
//  ModernTests
//

import XCTest
@testable import iTerm2SharedARC

final class SecretServerTests: XCTestCase {
    private var server: SecretServer!

    override func setUp() {
        super.setUp()
        server = SecretServer(socketURL: URL(fileURLWithPath: "/nonexistent/secrets"))
    }

    private func issue() -> String {
        let secret = UUID().uuidString
        server.addSecretForTesting(secret)
        return secret
    }

    private func issueKey() -> String {
        let key = UUID().uuidString
        server.addBindKeyForTesting(key)
        return key
    }

    func testClaimWithTheBoundArguments() {
        let secret = issue()
        XCTAssertTrue(server.bind(secret, key: issueKey(), arguments: "1 ba args"))
        XCTAssertEqual(server.claim(secret, arguments: "1 ba args"), .claimedWithBoundArguments)
    }

    func testClaimWithOtherArguments() {
        let secret = issue()
        XCTAssertTrue(server.bind(secret, key: issueKey(), arguments: "1 ba args"))
        XCTAssertEqual(server.claim(secret, arguments: "1 ba evil"), .claimed)
    }

    func testClaimWithoutBinding() {
        let secret = issue()
        XCTAssertEqual(server.claim(secret, arguments: "1 ba args"), .claimed)
    }

    func testSecretIsClaimedOnce() {
        let secret = issue()
        XCTAssertTrue(server.bind(secret, key: issueKey(), arguments: "1 ba args"))
        XCTAssertEqual(server.claim(secret, arguments: "1 ba args"), .claimedWithBoundArguments)
        XCTAssertEqual(server.claim(secret, arguments: "1 ba args"), .invalid)
    }

    // The host learns the secret only after it2ssh bound it, so a second binding is the host's.
    func testOnlyTheFirstBindingCounts() {
        let secret = issue()
        XCTAssertTrue(server.bind(secret, key: issueKey(), arguments: "1 ba args"))
        XCTAssertFalse(server.bind(secret, key: issueKey(), arguments: "1 ba evil"))
        XCTAssertEqual(server.claim(secret, arguments: "1 ba evil"), .claimed)
    }

    // The host is sent the secret, so it could print a binding for it. Without a key, which it2ssh
    // keeps on this Mac, the binding is refused.
    func testBindingNeedsAKey() {
        let secret = issue()
        XCTAssertFalse(server.bind(secret, key: secret, arguments: "1 ba evil"))
        XCTAssertFalse(server.bind(secret, key: "guessed", arguments: "1 ba evil"))
        XCTAssertEqual(server.claim(secret, arguments: "1 ba evil"), .claimed)
    }

    // An older it2ssh never binds. Its host may hold back another token it was sent, never
    // claiming it, but no token is a key, so its binding is refused and the claim isn't local.
    func testHostCantBindTheSecretOfAnIt2sshThatDoesntBind() {
        let heldBack = issue()
        let secret = issue()
        XCTAssertFalse(server.bind(secret, key: heldBack, arguments: "1 ba evil"))
        XCTAssertEqual(server.claim(secret, arguments: "1 ba evil"), .claimed)
    }

    // Nor is a key a token.
    func testKeyCantBeClaimed() {
        let key = issueKey()
        XCTAssertEqual(server.claim(key, arguments: "1 ba args"), .invalid)
    }

    // A key binds once.
    func testKeyIsUsedUp() {
        let key = issueKey()
        let first = issue()
        let second = issue()
        XCTAssertTrue(server.bind(first, key: key, arguments: "1 ba args"))
        XCTAssertFalse(server.bind(second, key: key, arguments: "1 ba args"))
    }

    func testUnknownSecretCantBeBound() {
        XCTAssertFalse(server.bind("unknown", key: issueKey(), arguments: "1 ba args"))
        XCTAssertEqual(server.claim("unknown", arguments: "1 ba args"), .invalid)
    }

    func testClaimedSecretCantBeBound() {
        let secret = issue()
        XCTAssertEqual(server.claim(secret, arguments: "1 ba args"), .claimed)
        XCTAssertFalse(server.bind(secret, key: issueKey(), arguments: "1 ba args"))
    }
    // F-vm2-02: with SSH Integration off, it2ssh's binding proves it ran on this Mac, so iTerm2 can
    // say why the connection won't finish. Only a key and secret given out here, unused, prove it.
    func testForgoNeedsAKeyAndSecretGivenOutHere() {
        let secret = issue()
        XCTAssertFalse(server.forgo(secret, key: secret))
        XCTAssertFalse(server.forgo(secret, key: "guessed"))
        XCTAssertFalse(server.forgo("unknown", key: issueKey()))
        XCTAssertTrue(server.forgo(secret, key: issueKey()))
    }

    // Both are used up, so printed text can't repeat them.
    func testForgoUsesUpTheKeyAndSecret() {
        let secret = issue()
        let key = issueKey()
        XCTAssertTrue(server.forgo(secret, key: key))
        XCTAssertFalse(server.forgo(secret, key: key))
        XCTAssertEqual(server.claim(secret, arguments: "1 ba args"), .invalid)
        XCTAssertFalse(server.bind(issue(), key: key, arguments: "1 ba args"))
    }

    // A refused attempt uses up neither.
    func testFailedForgoUsesUpNothing() {
        let secret = issue()
        let key = issueKey()
        XCTAssertFalse(server.forgo("unknown", key: key))
        XCTAssertFalse(server.forgo(secret, key: "guessed"))
        XCTAssertTrue(server.forgo(secret, key: key))
    }
}
