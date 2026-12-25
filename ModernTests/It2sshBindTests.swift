//
//  It2sshBindTests.swift
//  iTerm2 ModernTests
//
//  The host it2ssh connects to sees its secret, so it2ssh first binds its arguments to the secret
//  on this Mac. This runs the it2ssh the app ships against a real secret server and checks that
//  the binding it prints matches what its it2ssh= reports, so the claim counts as local.
//

import XCTest
@testable import iTerm2SharedARC

final class It2sshBindTests: XCTestCase {
    private var root: URL!
    private var server: SecretServer!
    private static let sshRanMarker = "FAKE-SSH-RAN"

    override func setUpWithError() throws {
        // A unix socket's path is limited to about 104 bytes, too short for NSTemporaryDirectory.
        root = URL(fileURLWithPath: "/tmp/i2b-\(UUID().uuidString.prefix(8))")
        let sockets = root.appendingPathComponents(["home", ".config", "iterm2", "sockets"])
        try FileManager.default.createDirectory(at: sockets, withIntermediateDirectories: true)
        server = try XCTUnwrap(SecretServer(socketURL: sockets.appendingPathComponent("secrets")))
        try server.listen()
    }

    override func tearDownWithError() throws {
        server = nil
        try? FileManager.default.removeItem(at: root)
    }

    /// Runs the real it2ssh with a fake ssh. Returns what it printed and its remote command.
    private func runIt2ssh(_ arguments: [String]) throws -> (stdout: String, remoteCommand: String) {
        let record = root.appendingPathComponent("args")
        let fakeSSH = root.appendingPathComponent("ssh")
        try """
            #!/bin/sh
            [ "$#" -eq 0 ] && { echo 'usage: ssh [-46AaCfGgKkMNnqsTtVvXxYy] [-p port] destination' >&2; exit 255; }
            for a in "$@"; do printf '%s\\0' "$a"; done > '\(record.path)'
            echo '\(Self.sshRanMarker)'
            """.write(to: fakeSSH, atomically: false, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeSSH.path)
        let bin = root.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try? FileManager.default.createSymbolicLink(at: bin.appendingPathComponent("ssh"),
                                                    withDestinationURL: fakeSSH)
        let it2ssh = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("submodules/iTerm2-shell-integration/utilities/it2ssh")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [it2ssh.path] + arguments
        process.environment = ["HOME": root.appendingPathComponent("home").path,
                               "SSH": fakeSSH.path,
                               "TERM": "xterm-256color",
                               "PATH": bin.path + ":/usr/bin:/bin"]
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        // it2ssh reads until a blank line after ssh exits.
        input.fileHandleForWriting.write(Data("\n".utf8))
        try input.fileHandleForWriting.close()
        let stdout = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        let args = String(decoding: try Data(contentsOf: record), as: UTF8.self)
            .split(separator: "\0", omittingEmptySubsequences: false).dropLast().map(String.init)
        return (stdout, try XCTUnwrap(args.last))
    }

    /// The value of the OSC 1337 `key`, which ends at BEL.
    private func oscValue(_ key: String, in text: String) throws -> String {
        let range = try XCTUnwrap(text.range(of: "1337;\(key)=[^\u{07}\u{1b}]*", options: .regularExpression),
                                  "no \(key) in \(text.debugDescription)")
        return String(text[range].dropFirst("1337;\(key)=".count))
    }

    func testBindingMatchesWhatTheHostReports() throws {
        let (stdout, remote) = try runIt2ssh(["-p", "2222", "host"])
        let binding = try oscValue("it2sshBind", in: stdout)
        let reported = try oscValue("it2ssh", in: remote)
        // The key, then exactly what the host is asked to print.
        let fields = binding.split(separator: " ", maxSplits: 1).map(String.init)
        XCTAssertEqual(fields.count, 2)
        XCTAssertEqual(fields[1], reported)
        let key = fields[0]
        let claimed = reported.split(separator: " ", maxSplits: 1).map(String.init)
        // As iTerm2 does: bind on parsing it2sshBind, then claim with the it2ssh= fields.
        XCTAssertTrue(server.bind(claimed[0], key: key, arguments: claimed[1]))
        XCTAssertEqual(server.claim(claimed[0], arguments: claimed[1]), .claimedWithBoundArguments)
    }

    // The binding is printed on this Mac, and the key that proves it never leaves it.
    func testKeyIsNotSentToTheHost() throws {
        let (stdout, remote) = try runIt2ssh(["host"])
        let key = try XCTUnwrap(try oscValue("it2sshBind", in: stdout).split(separator: " ").first)
        XCTAssertFalse(remote.contains("it2sshBind"), remote)
        XCTAssertFalse(remote.contains(key), remote)
    }

    // The host learns the token only once ssh runs, so the binding must come before that.
    func testBindingIsPrintedBeforeSSHRuns() throws {
        let (stdout, _) = try runIt2ssh(["host"])
        let bind = try XCTUnwrap(stdout.range(of: "it2sshBind="))
        let ssh = try XCTUnwrap(stdout.range(of: Self.sshRanMarker), stdout.debugDescription)
        XCTAssertLessThan(bind.lowerBound, ssh.lowerBound)
    }

    // The app ships copies of the submodule's it2ssh, which this tests.
    func testShippedCopiesMatch() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let source = try Data(contentsOf: repo.appendingPathComponent("submodules/iTerm2-shell-integration/utilities/it2ssh"))
        for copy in ["OtherResources/Utilities/it2ssh", "OtherResources/it2ssh"] {
            XCTAssertEqual(try Data(contentsOf: repo.appendingPathComponent(copy)), source,
                           "\(copy) is stale: run tools/copy_shell_integration.sh")
        }
    }
}
