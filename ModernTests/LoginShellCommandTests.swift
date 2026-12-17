//
//  LoginShellCommandTests.swift
//  ModernTests
//

import XCTest
@testable import iTerm2SharedARC

final class LoginShellCommandTests: XCTestCase {
    /// nushell and xonsh take a quoted string at the start of a command line as a value, so a
    /// path that needs no quoting goes bare.
    func testPlainPathIsBare() {
        XCTAssertEqual(ITAddressBookMgr.programWordForLoginShell("/Applications/iTerm.app/Contents/Resources/utilities/it2ssh"),
                       "/Applications/iTerm.app/Contents/Resources/utilities/it2ssh")
    }

    func testPathWithASpaceIsQuoted() {
        XCTAssertEqual(ITAddressBookMgr.programWordForLoginShell("/Applications/iTerm 2.app/it2ssh"),
                       "'/Applications/iTerm 2.app/it2ssh'")
    }

    /// An SSH profile with SSH Integration runs it2ssh through the login shell, whatever shell
    /// that is.
    func testSSHProfileRunsIt2sshByItsBarePath() throws {
        // SSH Integration is on by default.
        let config = SSHConfiguration()
        let profile: [AnyHashable: Any] = [KEY_CUSTOM_COMMAND: kProfilePreferenceCommandTypeSSHValue,
                                           KEY_SSH_CONFIG: config.dictionaryValue,
                                           KEY_LOAD_SHELL_INTEGRATION_AUTOMATICALLY: true]
        let command = try XCTUnwrap(ITAddressBookMgr.command(byWrappingCommandLine: "example.com", forProfile: profile))
        let it2ssh = try XCTUnwrap(iTermPathToSSH())
        XCTAssertEqual(ITAddressBookMgr.programWordForLoginShell(it2ssh), it2ssh,
                       "this test needs an it2ssh path with nothing to quote")
        let escaped = try XCTUnwrap(((it2ssh + " example.com") as NSString).withBackslashEscapedShellCharacters(includingNewlines: true))
        XCTAssertTrue(command.hasSuffix(" -c " + escaped),
                      command)
    }
}
