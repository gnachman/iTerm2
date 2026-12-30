//
//  ConductorJumpScriptTests.swift
//  iTerm2 ModernTests
//
//  The jump script continues an SSH Integration chain from an intermediate host. The framer runs
//  it with /bin/sh and conductor.sh sources it, so it must be POSIX sh: on Debian and Ubuntu,
//  /bin/sh is dash, which rejected the bundled it2ssh (a bash script) with “Syntax error: “(”
//  unexpected”. The script now hands it2ssh to bash.
//

import XCTest
@testable import iTerm2SharedARC

final class ConductorJumpScriptTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("jump-script-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private var bundledIt2ssh: String {
        get throws {
            let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("OtherResources/utilities/it2ssh")
            return try String(contentsOf: url, encoding: .utf8)
        }
    }

    /// dash if it is installed (it is /bin/sh on Debian and Ubuntu), else /bin/sh.
    private var posixShell: String {
        for candidate in ["/bin/dash", "/usr/local/bin/dash", "/opt/homebrew/bin/dash"]
        where FileManager.default.isExecutableFile(atPath: candidate) {
            return candidate
        }
        return "/bin/sh"
    }

    private struct Result {
        var status: Int32
        var stdout: String
        var stderr: String
    }

    private func run(_ executable: String, _ arguments: [String], environment: [String: String]) throws -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Result(status: process.terminationStatus,
                      stdout: String(decoding: outData, as: UTF8.self),
                      stderr: String(decoding: errData, as: UTF8.self))
    }

    /// Writes the script where the framer would and runs it as the framer does (`sh file`, SELF
    /// naming the file) or as conductor.sh does (sourced, SELF set).
    private func runScript(_ script: String, sourced: Bool = false, path: String = "/usr/bin:/bin") throws -> (Result, String) {
        let file = root.appendingPathComponent(".eval-test")
        try script.write(to: file, atomically: true, encoding: .utf8)
        let arguments = sourced ? ["-c", #"SELF="$1"; . "$1""#, "sh", file.path] : [file.path]
        let result = try run(posixShell, arguments, environment: ["SELF": file.path, "PATH": path, "HOME": root.path])
        return (result, file.path)
    }

    private var dashAvailable: Bool { posixShell != "/bin/sh" }

    // The real script, with the real it2ssh in it, must parse in dash.
    func testParsesInDash() throws {
        try XCTSkipUnless(dashAvailable, "dash is not installed")
        let script = Conductor.jumpScript(it2ssh: try bundledIt2ssh,
                                          injectShellIntegration: false,
                                          sshargs: "-l user -- host")
        let file = root.appendingPathComponent("script")
        try script.write(to: file, atomically: true, encoding: .utf8)
        let result = try run(posixShell, ["-n", file.path], environment: ["PATH": "/usr/bin:/bin"])
        XCTAssertEqual(result.status, 0, result.stderr)
    }

    // bash gets exactly the code that ran before (it2ssh inside a function, then the call with the
    // already-quoted ssh arguments), as an argument and not on stdin, which stays the terminal.
    func testBashGetsTheCodeByteForByte() throws {
        let it2ssh = try bundledIt2ssh
        let sshargs = #"-p 2222 -- 'a b' "c'd""#
        let script = Conductor.jumpScript(it2ssh: it2ssh, injectShellIntegration: false, sshargs: sshargs)
        let bin = root.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let captured = root.appendingPathComponent("captured")
        let stub = bin.appendingPathComponent("bash")
        try """
        #!/bin/sh
        printf '%s' "$1" > '\(captured.path)-flag'
        printf '%s' "$2" > '\(captured.path)'
        printf '%s' "$3" > '\(captured.path)-name'
        printf '%s' "$#" > '\(captured.path)-count'
        """.write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)

        let (result, file) = try runScript(script, path: bin.path + ":/usr/bin:/bin")
        XCTAssertEqual(result.status, 0, result.stderr)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file), "removes itself")
        XCTAssertEqual(try String(contentsOfFile: captured.path + "-flag", encoding: .utf8), "-c")
        XCTAssertEqual(try String(contentsOfFile: captured.path + "-count", encoding: .utf8), "3")
        let expected = "it2ssh_wrapper() {\n\(it2ssh)\n}\nit2ssh_wrapper --no-shell-integration \(sshargs)\n"
        XCTAssertEqual(try Data(contentsOf: captured), Data(expected.utf8))
    }

    // Run for real: bash code runs (arrays work), the arguments arrive as they were quoted, and
    // with shell integration on there is no --no-shell-integration. Both as the framer runs it and
    // as conductor.sh sources it.
    func testRunsInBashWithArguments() throws {
        let fake = #"arr=(x y); printf '[%s]' "${arr[1]}" "$@""#
        for sourced in [false, true] {
            let script = Conductor.jumpScript(it2ssh: fake,
                                              injectShellIntegration: false,
                                              sshargs: #"-p 2222 -- 'a b' "c'd""#)
            let (result, file) = try runScript(script, sourced: sourced)
            XCTAssertEqual(result.status, 0, result.stderr)
            XCTAssertEqual(result.stdout, "[y][--no-shell-integration][-p][2222][--][a b][c'd]", "sourced=\(sourced)")
            XCTAssertFalse(FileManager.default.fileExists(atPath: file))
        }
        let script = Conductor.jumpScript(it2ssh: fake, injectShellIntegration: true, sshargs: "host")
        let (result, _) = try runScript(script)
        XCTAssertEqual(result.stdout, "[y][host]")
    }

    // With no bash, say so instead of failing obscurely.
    func testNoBash() throws {
        let bin = root.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: bin.appendingPathComponent("rm").path, withDestinationPath: "/bin/rm")
        let script = Conductor.jumpScript(it2ssh: "echo ran", injectShellIntegration: true, sshargs: "host")
        let (result, file) = try runScript(script, path: bin.path)
        XCTAssertNotEqual(result.status, 0)
        XCTAssertEqual(result.stdout, "")
        XCTAssertTrue(result.stderr.contains("bash"), result.stderr)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file))
    }
}
