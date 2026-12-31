//
//  SSHIntegrationOffAnnouncementTests.swift
//  iTerm2
//

import XCTest
@testable import iTerm2SharedARC

/// F-vm2-02: with SSH Integration off, a session started from an SSH profile was told to run
/// it2ssh again, though the user never ran it2ssh.
final class SSHIntegrationOffAnnouncementTests: XCTestCase {
    func testTypedIt2sshIsToldToRunIt2sshAgain() {
        let message = PTYSession.sshIntegrationOffForIt2sshMessage(launchedBySSHProfile: false)
        XCTAssertTrue(message.contains("run it2ssh again"), message)
        XCTAssertFalse(message.contains("profile"), message)
    }

    func testSSHProfileIsToldToOpenTheProfileAgain() {
        let message = PTYSession.sshIntegrationOffForIt2sshMessage(launchedBySSHProfile: true)
        XCTAssertFalse(message.contains("it2ssh"), message)
        XCTAssertTrue(message.contains("open the profile again"), message)
    }
}
