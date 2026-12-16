//
//  CloneSessionTests.swift
//  iTerm2 ModernTests
//
//  it2 clone's state holds a shell's whole environment, so it must not reach the disk, the
//  always-on log or the Script Console: a session doesn't remember it for a restart or saved
//  state, and an SSH Integration error message leaves it out. Debug logs may hold it, like
//  everything else. It reaches SSH Integration's setenv in base64, which that splits at spaces.
//

import XCTest
@testable import iTerm2SharedARC

final class CloneSessionTests: XCTestCase {
    private let key = CloneSessionBuiltInFunction.environmentVariable

    func testEnvironmentValueIsBase64URLWithoutPadding() {
        // ">>?" encodes to "Pj4/", and "a" to "YQ==".
        XCTAssertEqual(CloneSessionBuiltInFunction.environmentValue(for: ">>?"), "Pj4_")
        XCTAssertEqual(CloneSessionBuiltInFunction.environmentValue(for: "a"), "YQ")
        let value = CloneSessionBuiltInFunction.environmentValue(for: "'/a b' 'X=1\n'")
        XCTAssertNil(value.rangeOfCharacter(from: CharacterSet(charactersIn: "+/= '\n")))
    }

    func testSessionDoesNotRememberTheState() {
        let remembered = PTYSession.environmentToRemember([key: "secret", "A": "1"])
        XCTAssertEqual(remembered as? [String: String], ["A": "1"])
    }

    // A remote clone's shell loads the state through Shell Integration, so its connection must
    // not turn Shell Integration off, as a workgroup peer's does.
    func testRemoteConnectionCanLoadShellIntegration() {
        let host = WorkgroupRemoteHost(hops: [SSHReconnectionInfo(sshargs: "host", initialDirectory: nil, boolargs: "")],
                                       directory: "/srv",
                                       sshConfig: SSHConfiguration().dictionaryValue)
        let plan = host.launchPlan(remoteCommand: "")
        XCTAssertTrue(host.localCommand(for: plan, loadShellIntegration: false).contains("--no-shell-integration"))
        XCTAssertFalse(host.localCommand(for: plan, loadShellIntegration: true).contains("--no-shell-integration"))
    }

    func testSetenvFailureDescriptionLeavesOutTheState() {
        let command = Conductor.Command.setenv(key: key, value: "secret")
        XCTAssertFalse(command.failureDescription.contains("secret"))
        XCTAssertEqual(Conductor.Command.setenv(key: "A", value: "1").failureDescription,
                       Conductor.Command.setenv(key: "A", value: "1").stringValue)
    }
}

final class CloneSessionScriptConsoleTests: XCTestCase {
    /// The Script Console keeps calls it has seen: a clone_session call's state, a whole
    /// environment, is hidden before it's kept.
    func testScriptConsoleDoesNotKeepTheState() throws {
        let message = ITMClientOriginatedMessage()
        message.id_p = 1
        message.invokeFunctionRequest.invocation =
            #"iterm2.clone_session(session_id: "s", placement: "tab", state: "'/d' 'TOKEN=se\"cr\\et'", directory: "/d", remote: false)"#
        let data = try XCTUnwrap(message.data())
        let call = ScriptHistoryCall(data: data, fromClient: true)
        XCTAssertFalse(call.text.contains("TOKEN"), call.text)
        XCTAssertTrue(call.text.contains(#"state: \"[redacted]\""#) || call.text.contains(#"state: "[redacted]""#), call.text)
        XCTAssertTrue(call.text.contains("placement"), call.text)
    }

    func testUnserializableCallDoesNotKeepTheState() {
        let message = ITMClientOriginatedMessage()
        message.invokeFunctionRequest.invocation = #"iterm2.clone_session(state: "'TOKEN=x'", session_id: "s")"#
        let call = ScriptHistoryCall(unserializableMessage: message, fromClient: true)
        XCTAssertFalse(call.text.contains("TOKEN"), call.text)
    }

    func testOtherCallsAreKeptAsTheyAre() throws {
        let message = ITMClientOriginatedMessage()
        message.id_p = 1
        message.invokeFunctionRequest.invocation = #"iterm2.other(state: "kept")"#
        let data = try XCTUnwrap(message.data())
        XCTAssertEqual(ScriptHistoryCall.redacted(data), data)
    }
}
