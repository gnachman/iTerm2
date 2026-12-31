//
//  ConductorLineSafetyTests.swift
//  iTerm2 ModernTests
//
//  What iTerm2 types for SSH Integration may be read by a shell instead of conductor.sh or
//  framer.py: printed text can forge a hook or a recovery, and a framer can die. Control sequences
//  can also make the terminal answer with text (a query's reply, a reported title) that then sits
//  on that shell's command line, where a newline would run it. So every line typed must begin
//  with Conductor.lineSafetyPrefix (^C, then ^U for fish 4, which can ignore a ^C followed by a
//  newline in the same read). conductor.sh and framer.py read in canonical mode, where the tty
//  erases it.
//

import XCTest
@testable import iTerm2SharedARC

private final class LineSafetyRecordingDelegate: NSObject, ConductorDelegate {
    private(set) var writes = [String]()
    private(set) var abortCount = 0

    func conductorWrite(string: String) {
        writes.append(string)
    }
    func conductorAbort(reason: String) {
        abortCount += 1
    }
    func conductorQuit() {}
    func conductorStateDidChange() {}
    func conductorStopQueueingInput() {}
    func conductorSendInitialText() {}
    func conductorRequestIT2Authorization(guid: String,
                                          displayName: String,
                                          callerTmuxPane: String?,
                                          completion: @escaping (Bool, Bool, Bool) -> Void) {
        completion(false, false, false)
    }
    func conductorDismissIT2AuthorizationPrompt(guid: String) {}
    let guid = "line-safety-delegate"
}

/// Fails unless a shell reading `write` could not run what was on its command line before it:
/// a write with a newline must begin with the prefix, and so must every line of it that isn't
/// blank.
func assertSafeForAShell(_ write: String, file: StaticString = #filePath, line: UInt = #line) {
    guard write.contains("\n") else {
        return
    }
    let prefix = Conductor.lineSafetyPrefix
    XCTAssertTrue(write.hasPrefix(prefix), "Begins without \(prefix.debugDescription): \(write.debugDescription)",
                  file: file, line: line)
    for physicalLine in write.components(separatedBy: "\n") where !physicalLine.isEmpty {
        XCTAssertTrue(physicalLine.hasPrefix(prefix),
                      "Line without \(prefix.debugDescription): \(physicalLine.debugDescription) in \(write.debugDescription)",
                      file: file, line: line)
    }
}

@MainActor
final class ConductorLineSafetyTests: XCTestCase {
    private var delegate: LineSafetyRecordingDelegate!

    override func setUp() {
        super.setUp()
        delegate = LineSafetyRecordingDelegate()
    }

    override func tearDown() {
        delegate = nil
        super.tearDown()
    }

    private func makeConductor() -> Conductor {
        let conductor = Conductor("example.com", boolArgs: "", dcsID: "dcs", clientUniqueID: "cid",
                                  varsToSend: [:], clientVars: [:], initialDirectory: nil,
                                  shouldInjectShellIntegration: false, parent: nil)
        conductor.delegate = delegate
        return conductor
    }

    // Was "\n" + base64("recover") + "\n\n": the leading newline ran whatever a query's reply
    // had left on a shell's command line (Bajada Labs routes C and D).
    func testRecoveryRequestIsSafeForAShell() {
        let conductor = makeConductor()
        conductor.startRecovery()
        XCTAssertEqual(delegate.writes.count, 1, "\(delegate.writes)")
        delegate.writes.forEach { assertSafeForAShell($0) }
    }

    // framer.py still reads a blank line, which ends any command left unfinished, and then the
    // recover command.
    func testFramerStillReadsTheRecoveryRequest() {
        let conductor = makeConductor()
        conductor.startRecovery()
        XCTAssertEqual(delegate.writes.joined().framerTTYLines,
                       ["", "recover".base64Encoded, "", "", ""])
    }

    func testEveryFramerCommandIsSafeForAShell() {
        let commands: [Conductor.Command] = [
            .framerRun("ls"),
            .framerSend(Data("echo hi\n".utf8), pid: 123),
            .framerIT2Close(connid: "ViEw"),
            .framerIT2Send(connid: "abc", data: Data(repeating: 65, count: 500)),
            .framerLogin(cwd: "/tmp", args: ["-l", String(repeating: "x", count: 300)]),
            .framerQuit,
            .framerPoll,
        ]
        for command in commands {
            // Conductor.write adds the newline that makes the blank line ending the command.
            assertSafeForAShell(Conductor.encodeForWire(command, linePrefix: "") + "\n")
        }
    }

    func testFlowGrantIsSafeForAShell() {
        assertSafeForAShell(Conductor.encode(arguments: ["grant", "it2", "4096"], isFramer: true, linePrefix: "") + "\n")
    }

    // SendConductor can come from any printed text, so its transfer may be typed into a shell. It
    // is one write, so only its first line must end what was pending.
    func testConductorTransferIsSafeForAShell() {
        let message = String(repeating: "echo conductor\n", count: 40) + "main dG9rZW4= aWQ= YmE= YXJncw=="
        let transfer = Conductor.conductorTransfer(message: message)
        XCTAssertTrue(transfer.hasPrefix(Conductor.lineSafetyPrefix + "\n"), transfer.debugDescription)
    }

    // The bootstrap compares the marker and ESC lines exactly, so they mustn't depend on the
    // remote tty's kill character being ^U.
    func testBootstrapLinesAreBare() {
        let lines = Conductor.conductorTransfer(message: "main").components(separatedBy: "\n")
        XCTAssertTrue(lines.contains("-- BEGIN CONDUCTOR --"), "\(lines)")
        XCTAssertTrue(lines.contains("\u{1b}"), "\(lines)")
    }

    // it2ssh's bootstrap skips lines until the marker, collects lines until one holding only ESC,
    // and decodes them.
    func testBootstrapStillReadsTheConductor() throws {
        let message = String(repeating: "echo conductor\n", count: 40) + "main dG9rZW4= aWQ= YmE= YXJncw=="
        var lines = Conductor.conductorTransfer(message: message).framerTTYLines[...]
        while let first = lines.first, first != "-- BEGIN CONDUCTOR --" {
            lines = lines.dropFirst()
        }
        lines = lines.dropFirst()
        var body = [String]()
        for line in lines {
            if line == "\u{1b}" {
                break
            }
            body.append(line)
        }
        let decoded = try XCTUnwrap(Data(base64Encoded: body.joined()))
        XCTAssertEqual(String(data: decoded, encoding: .utf8), message)
    }

    // A command's unexpected status makes the conductor type exec_login_shell. Printed text can
    // forge that status for a conductor it forged, so the text must not run a pending reply.
    func testFailureIsSafeForAShell() {
        let conductor = makeConductor()
        conductor.start()
        // getshell succeeds, and then every command fails until the conductor gives up.
        conductor.handleCommandBegin(identifier: "0", depth: conductor.depth)
        for output in ["/bin/bash", "/home/user", "GNU bash, version 5.2"] {
            conductor.handle(line: output, depth: conductor.depth)
        }
        conductor.handleCommandEnd(identifier: "0", type: "r", status: 0, depth: conductor.depth)
        var i = 1
        while delegate.abortCount == 0 && i < 30 {
            conductor.handleCommandBegin(identifier: String(i), depth: conductor.depth)
            conductor.handleCommandEnd(identifier: String(i), type: "r", status: 1, depth: conductor.depth)
            i += 1
        }
        XCTAssertEqual(delegate.abortCount, 1, "never failed: \(delegate.writes)")
        XCTAssertTrue(delegate.writes.last?.contains("exec_login_shell") == true, "\(delegate.writes)")
        delegate.writes.forEach { assertSafeForAShell($0) }
    }
}
