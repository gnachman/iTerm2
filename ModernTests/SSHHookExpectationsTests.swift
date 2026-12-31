//
//  SSHHookExpectationsTests.swift
//  iTerm2 ModernTests
//
//  ANT-2026-8TEA19M4: only a hook that conductor.sh printed after this session's SendConductor
//  may start a conductor, and only with the fields iTerm2 sent it.
//

import XCTest
@testable import iTerm2SharedARC

final class SSHHookExpectationsTests: XCTestCase {
    private let dcsID = "123"

    // What conductor.sh prints after DCS 2000p, followed by the DCS ID the parser appends.
    private func parameters(_ nonce: String, _ uniqueID: String = "777", _ ba: String = "YmE=",
                            _ sshArgs: String = "aG9zdA==") -> String {
        return "\(nonce) \(uniqueID) \(ba) - \(sshArgs) \(dcsID)"
    }

    func testTheHookConductorShPrintsIsTaken() {
        let expectations = SSHHookExpectations()
        let nonce = expectations.makeNonce(uniqueID: "777", encodedBooleanArgs: "YmE=", sshArgs: "aG9zdA==")
        XCTAssertTrue(expectations.take(hookParameters: parameters(nonce)))
    }

    func testANonceIsTakenOnce() {
        let expectations = SSHHookExpectations()
        let nonce = expectations.makeNonce(uniqueID: "777", encodedBooleanArgs: "YmE=", sshArgs: "aG9zdA==")
        XCTAssertTrue(expectations.take(hookParameters: parameters(nonce)))
        XCTAssertFalse(expectations.take(hookParameters: parameters(nonce)))
    }

    func testAnUnknownNonceIsRefused() {
        let expectations = SSHHookExpectations()
        _ = expectations.makeNonce(uniqueID: "777", encodedBooleanArgs: "YmE=", sshArgs: "aG9zdA==")
        XCTAssertFalse(expectations.take(hookParameters: parameters("none")))
        XCTAssertFalse(expectations.take(hookParameters: parameters("")))
        XCTAssertFalse(expectations.take(hookParameters: ""))
    }

    func testNothingIsTakenBeforeANonceIsMade() {
        XCTAssertFalse(SSHHookExpectations().take(hookParameters: parameters("none")))
    }

    // A server sees the nonce: it may not change the fields it echoes, and gets no second try.
    func testChangedFieldsAreRefusedAndUseUpTheNonce() {
        for changed in [parameters("N", "778"), parameters("N", "777", "YmI="),
                        parameters("N", "777", "YmE=", "LW9Qcm94eUNvbW1hbmQ9c2g="),
                        parameters("N") + " extra"] {
            let expectations = SSHHookExpectations()
            let nonce = expectations.makeNonce(uniqueID: "777", encodedBooleanArgs: "YmE=", sshArgs: "aG9zdA==")
            XCTAssertFalse(expectations.take(hookParameters: changed.replacingOccurrences(of: "N ", with: nonce + " ")),
                           changed)
            XCTAssertFalse(expectations.take(hookParameters: parameters(nonce)), changed)
        }
    }

    func testEachConductorGetsItsOwnNonce() {
        let expectations = SSHHookExpectations()
        let first = expectations.makeNonce(uniqueID: "1", encodedBooleanArgs: "YmE=", sshArgs: "aG9zdA==")
        let second = expectations.makeNonce(uniqueID: "2", encodedBooleanArgs: "YmE=", sshArgs: "aG9zdA==")
        XCTAssertNotEqual(first, second)
        // The second's nonce doesn't take the first's fields.
        XCTAssertFalse(expectations.take(hookParameters: parameters(second, "1")))
        XCTAssertTrue(expectations.take(hookParameters: parameters(first, "1")))
    }

    func testOnlyTheMostRecentEightAreKept() {
        let expectations = SSHHookExpectations()
        let nonces = (0..<9).map { _ in
            expectations.makeNonce(uniqueID: "777", encodedBooleanArgs: "YmE=", sshArgs: "aG9zdA==")
        }
        XCTAssertFalse(expectations.take(hookParameters: parameters(nonces[0])))
        XCTAssertTrue(expectations.take(hookParameters: parameters(nonces[8])))
    }
}
