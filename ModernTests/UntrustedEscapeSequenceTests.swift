//
//  UntrustedEscapeSequenceTests.swift
//  ModernTests
//
//  With the advanced setting “Disable potentially insecure escape sequences” on, the terminal is
//  untrusted. These sequences write to the tty or report about the user's setup, and used to work
//  anyway: it2ssh/SendConductor (types the conductor into the shell, and stops keystrokes reaching
//  the tty until the conductor starts), OSC 134 framer recovery (types a recovery request), and
//  ReportWindowFrame (ReportScreenFrames, right next to it, was already gated).
//
//  Each test ends its input with a cursor position request and waits for that answer. Side effects
//  run in order, and urgent ones jump ahead, so anything the earlier sequences would do has happened
//  by the time the answer arrives.
//

import XCTest
@testable import iTerm2SharedARC

private final class TrustSpyDelegate: SpyingScreenDelegate {
    private(set) var willBeginSSHIntegrationCount = 0
    private(set) var beginSSHIntegrationCount = 0
    // What conductor.sh would be told to repeat in its hook.
    private(set) var sshHookNonces = [String]()
    private(set) var beginFramerRecoveryCount = 0
    private(set) var refusedLocalIt2sshCount = 0

    override func screenDidRefuseSSHIntegrationForLocalIt2ssh() {
        refusedLocalIt2sshCount += 1
    }

    override func screenWillBeginSSHIntegration() {
        willBeginSSHIntegrationCount += 1
    }

    override func screenBeginSSHIntegration(withToken token: String,
                                            nonce: String,
                                            uniqueID: String,
                                            encodedBA: String,
                                            sshArgs: String,
                                            injectShellIntegration: Bool) {
        beginSSHIntegrationCount += 1
        sshHookNonces.append(nonce)
    }

    override func screenBeginFramerRecovery(_ parentDepth: Int32) -> Bool {
        beginFramerRecoveryCount += 1
        return true
    }
}

final class UntrustedEscapeSequenceTests: XCTestCase {
    private let insecureKey = "DisablePotentiallyInsecureEscapeSequences"
    private let cursorPositionRequest = "\u{1b}[6n"

    private func osc1337(_ payload: String) -> String {
        return "\u{1b}]1337;\(payload)\u{07}"
    }

    private func makeHarness(trusted: Bool) -> (TerminalTestHarness, TrustSpyDelegate) {
        pinAdvancedSetting(insecureKey, to: !trusted)
        let delegate = TrustSpyDelegate()
        let harness = TerminalTestHarness(delegate: delegate)
        harness.sync()
        return (harness, delegate)
    }

    /// Sends `input` followed by a cursor position request and returns every report sent by the
    /// time the cursor position report arrives.
    private func sendAndWaitForCursorReport(_ harness: TerminalTestHarness,
                                            _ input: String,
                                            file: StaticString = #filePath,
                                            line: UInt = #line) -> [String] {
        harness.send(Array((input + cursorPositionRequest).utf8))
        let deadline = Date().addingTimeInterval(30)
        var reports = [String]()
        while Date() < deadline {
            harness.sync()
            reports = harness.delegate.sentReports.compactMap { String(data: $0, encoding: .utf8) }
            if reports.contains(where: { $0.hasSuffix("R") && $0.hasPrefix("\u{1b}[") }) {
                return reports
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        XCTFail("No cursor position report. Reports: \(reports)", file: file, line: line)
        return reports
    }

    // The token, unique ID, boolean args (base64), and ssh args (base64) that conductor.sh prints
    // back in its hook.
    private let it2sshInput = "\u{1b}]1337;it2ssh=token uniqueid Ym9vbA== ZXhhbXBsZS5jb20=\u{07}" +
        "\u{1b}]1337;SendConductor=v=3\u{07}"

    // OSC 134 with no SSH info: the depth is invalid, so recovery starts at depth -1.
    private let framerWrapperInput = "\u{1b}]134;:junk\u{1b}\\"

    // MARK: - it2ssh / SendConductor

    /// Control: a trusted terminal runs the handshake, so the untrusted test below is not vacuous.
    func testIt2sshBeginsSSHIntegrationWhenTrusted() {
        let (harness, delegate) = makeHarness(trusted: true)
        _ = sendAndWaitForCursorReport(harness, it2sshInput)
        XCTAssertEqual(delegate.willBeginSSHIntegrationCount, 1)
        XCTAssertEqual(delegate.beginSSHIntegrationCount, 1)
    }

    /// An untrusted terminal must not type the conductor into the shell, even when it2ssh ran
    /// while the terminal was trusted.
    func testSendConductorIsRefusedWhenUntrusted() {
        let (harness, delegate) = makeHarness(trusted: true)
        _ = sendAndWaitForCursorReport(harness, osc1337("it2ssh=token uniqueid encodedba sshargs"))
        XCTAssertEqual(delegate.willBeginSSHIntegrationCount, 1)
        pinAdvancedSetting(insecureKey, to: true)
        _ = sendAndWaitForCursorReport(harness, osc1337("SendConductor=v=3"))
        XCTAssertEqual(delegate.beginSSHIntegrationCount, 0)
    }

    /// An untrusted terminal must not start holding the user's keystrokes for a conductor. EndSSH,
    /// which would end that, is already refused when untrusted.
    func testIt2sshIsRefusedWhenUntrusted() {
        let (harness, delegate) = makeHarness(trusted: false)
        _ = sendAndWaitForCursorReport(harness, osc1337("it2ssh=token uniqueid encodedba sshargs"))
        XCTAssertEqual(delegate.willBeginSSHIntegrationCount, 0)
    }

    /// Binding needs a live secret, but an untrusted terminal mustn't take part in SSH
    /// Integration at all. The secret is used up rather than bound, so nothing can claim it.
    func testIt2sshBindDoesNotBindWhenUntrusted() throws {
        let server = try XCTUnwrap(SecretServer.instance)
        let secret = "untrusted-\(UUID().uuidString)"
        let key = "key-\(UUID().uuidString)"
        server.addSecretForTesting(secret)
        server.addBindKeyForTesting(key)
        let (harness, _) = makeHarness(trusted: false)
        _ = sendAndWaitForCursorReport(harness, osc1337("it2sshBind=\(key) \(secret) uniqueid Ym9vbA== ZXhhbXBsZS5jb20="))
        XCTAssertEqual(server.claim(secret, arguments: "uniqueid Ym9vbA== ZXhhbXBsZS5jb20="), .invalid)
    }

    /// The control: a trusted terminal binds.
    func testIt2sshBindBindsWhenTrusted() throws {
        let server = try XCTUnwrap(SecretServer.instance)
        let secret = "trusted-\(UUID().uuidString)"
        let key = "key-\(UUID().uuidString)"
        server.addSecretForTesting(secret)
        server.addBindKeyForTesting(key)
        let (harness, _) = makeHarness(trusted: true)
        _ = sendAndWaitForCursorReport(harness, osc1337("it2sshBind=\(key) \(secret) uniqueid Ym9vbA== ZXhhbXBsZS5jb20="))
        XCTAssertEqual(server.claim(secret, arguments: "uniqueid Ym9vbA== ZXhhbXBsZS5jb20="), .claimedWithBoundArguments)
    }

    /// F-vm2-02: with SSH Integration off, it2ssh used to hang with no word why. Its binding,
    /// whose key never leaves this Mac, shows it2ssh really ran here, so the session can say so.
    func testUntrustedIt2sshBindFromThisMacIsReported() throws {
        let server = try XCTUnwrap(SecretServer.instance)
        let secret = "untrusted-\(UUID().uuidString)"
        let key = "key-\(UUID().uuidString)"
        server.addSecretForTesting(secret)
        server.addBindKeyForTesting(key)
        let (harness, delegate) = makeHarness(trusted: false)
        _ = sendAndWaitForCursorReport(harness, osc1337("it2sshBind=\(key) \(secret) uniqueid Ym9vbA== ZXhhbXBsZS5jb20="))
        XCTAssertEqual(delegate.refusedLocalIt2sshCount, 1)
        // Printed again, as by `cat`, it says nothing: the key and secret are used up.
        _ = sendAndWaitForCursorReport(harness, osc1337("it2sshBind=\(key) \(secret) uniqueid Ym9vbA== ZXhhbXBsZS5jb20="))
        XCTAssertEqual(delegate.refusedLocalIt2sshCount, 1)
        XCTAssertEqual(delegate.willBeginSSHIntegrationCount, 0)
    }

    /// Printed text can't know a bind key, so a forged binding says nothing.
    func testUntrustedForgedIt2sshBindIsNotReported() throws {
        let server = try XCTUnwrap(SecretServer.instance)
        let secret = "untrusted-\(UUID().uuidString)"
        server.addSecretForTesting(secret)
        let (harness, delegate) = makeHarness(trusted: false)
        _ = sendAndWaitForCursorReport(harness, osc1337("it2sshBind=guessed \(secret) uniqueid Ym9vbA== ZXhhbXBsZS5jb20="))
        _ = sendAndWaitForCursorReport(harness, osc1337("it2sshBind=malformed"))
        XCTAssertEqual(delegate.refusedLocalIt2sshCount, 0)
    }

    /// The control: when trusted, SSH Integration runs, so there's nothing to report.
    func testTrustedIt2sshBindIsNotReported() throws {
        let server = try XCTUnwrap(SecretServer.instance)
        let secret = "trusted-\(UUID().uuidString)"
        let key = "key-\(UUID().uuidString)"
        server.addSecretForTesting(secret)
        server.addBindKeyForTesting(key)
        let (harness, delegate) = makeHarness(trusted: true)
        _ = sendAndWaitForCursorReport(harness, osc1337("it2sshBind=\(key) \(secret) uniqueid Ym9vbA== ZXhhbXBsZS5jb20="))
        XCTAssertEqual(delegate.refusedLocalIt2sshCount, 0)
    }

    // MARK: - DCS 2000p (SSH conductor hook)

    // nonce, it2ssh unique ID, boolean args (base64), separator, ssh args (base64).
    private func sshHookInput(nonce: String = "none") -> String {
        return "\u{1b}P2000p\(nonce) uniqueid Ym9vbA== - ZXhhbXBsZS5jb20=\n"
    }
    private var sshHookInput: String { sshHookInput() }

    /// it2ssh asks for the conductor, and returns the nonce conductor.sh is told to repeat.
    private func sendConductor(_ harness: TerminalTestHarness, _ delegate: TrustSpyDelegate) -> String? {
        _ = sendAndWaitForCursorReport(harness, it2sshInput)
        return delegate.sshHookNonces.last
    }

    /// Control: a trusted terminal hooks the conductor it sent.
    func testSSHHookStartsConductorWhenTrusted() throws {
        let (harness, delegate) = makeHarness(trusted: true)
        let nonce = try XCTUnwrap(sendConductor(harness, delegate))
        harness.send(Array(sshHookInput(nonce: nonce).utf8))
        harness.sync()
        XCTAssertEqual(delegate.hookedSSHArgs.count, 1)
    }

    /// ANT-2026-8TEA19M4: printed text made the hook, and the conductor it started put the text's
    /// ssh arguments where Split Pane and Duplicate Session run them. A hook must repeat what
    /// this session sent conductor.sh, and the output that follows a refused hook is drawn.
    func testSSHHookWithoutNonceIsRefused() {
        let (harness, delegate) = makeHarness(trusted: true)
        harness.send(Array(sshHookInput.utf8))
        harness.sync()
        _ = sendAndWaitForCursorReport(harness, "after\r\n")
        XCTAssertEqual(delegate.hookedSSHArgs, [])
        XCTAssertTrue(harness.screen.compactLineDumpWithHistory().contains("after"),
                      harness.screen.compactLineDumpWithHistory())
    }

    /// Text printed after a real hook can't repeat its nonce to start another conductor.
    func testSSHHookNonceWorksOnce() throws {
        let (harness, delegate) = makeHarness(trusted: true)
        let nonce = try XCTUnwrap(sendConductor(harness, delegate))
        harness.send(Array(sshHookInput(nonce: nonce).utf8))
        harness.sync()
        XCTAssertEqual(delegate.hookedSSHArgs.count, 1)
        // conductor.sh ends its hook.
        harness.send(Array("\u{1b}]135;:unhook\u{1b}\\".utf8))
        harness.sync()
        harness.send(Array(sshHookInput(nonce: nonce).utf8))
        harness.sync()
        XCTAssertEqual(delegate.hookedSSHArgs.count, 1)
        // The control: a new nonce hooks again, so the refusal above isn't the hook going unseen.
        let second = try XCTUnwrap(sendConductor(harness, delegate))
        harness.send(Array(sshHookInput(nonce: second).utf8))
        harness.sync()
        XCTAssertEqual(delegate.hookedSSHArgs.count, 2)
    }

    /// A server sees the nonce, since conductor.sh runs there, so it could print a hook that
    /// repeats it with other ssh arguments, which Duplicate Session would run here. The hook must
    /// repeat what conductor.sh was sent, and the nonce is used up either way.
    func testSSHHookThatChangesTheArgumentsIsRefused() throws {
        let (harness, delegate) = makeHarness(trusted: true)
        let nonce = try XCTUnwrap(sendConductor(harness, delegate))
        // base64 “-oProxyCommand=sh evil”
        harness.send(Array("\u{1b}P2000p\(nonce) uniqueid Ym9vbA== - LW9Qcm94eUNvbW1hbmQ9c2ggZXZpbA==\n".utf8))
        harness.sync()
        XCTAssertEqual(delegate.hookedSSHArgs, [])
        harness.send(Array(sshHookInput(nonce: nonce).utf8))
        harness.sync()
        XCTAssertEqual(delegate.hookedSSHArgs, [], "the nonce was used up")
    }

    /// Each SendConductor gets its own nonce.
    func testEachConductorGetsANewNonce() {
        let (harness, delegate) = makeHarness(trusted: true)
        _ = sendConductor(harness, delegate)
        _ = sendConductor(harness, delegate)
        XCTAssertEqual(delegate.sshHookNonces.count, 2)
        XCTAssertEqual(Set(delegate.sshHookNonces).count, 2)
    }

    /// An untrusted terminal must not start a conductor, which writes commands to the shell, and
    /// the output that follows is drawn instead of going to the conductor.
    func testSSHHookIsRefusedWhenUntrusted() {
        let (harness, delegate) = makeHarness(trusted: false)
        // Output in the same read as the hook is parsed before the hook is refused, as for a hook
        // from an abandoned connection, so this comes in a later read.
        harness.send(Array(sshHookInput.utf8))
        harness.sync()
        _ = sendAndWaitForCursorReport(harness, "after\r\n")
        XCTAssertEqual(delegate.hookedSSHArgs, [])
        XCTAssertTrue(harness.screen.compactLineDumpWithHistory().contains("after"),
                      harness.screen.compactLineDumpWithHistory())
    }

    // MARK: - OSC 134 framer recovery

    /// Control: a trusted terminal starts recovery.
    func testFramerWrapperBeginsRecoveryWhenTrusted() {
        let (harness, delegate) = makeHarness(trusted: true)
        _ = sendAndWaitForCursorReport(harness, framerWrapperInput)
        XCTAssertEqual(delegate.beginFramerRecoveryCount, 1)
    }

    /// An untrusted terminal must not start recovery, which types a request into the shell.
    func testFramerWrapperIsIgnoredWhenUntrusted() {
        let (harness, delegate) = makeHarness(trusted: false)
        _ = sendAndWaitForCursorReport(harness, framerWrapperInput)
        XCTAssertEqual(delegate.beginFramerRecoveryCount, 0)
    }

    // MARK: - OSC 7577 (Program Resume Protocol)

    /// Control: a trusted terminal passes the report on, to be checked against the session's token.
    func testProgramResumeReportIsPassedOnWhenTrusted() {
        let (harness, delegate) = makeHarness(trusted: true)
        _ = sendAndWaitForCursorReport(harness, "\u{1b}]7577;pid=1:clear=1\u{1b}\\")
        XCTAssertEqual(delegate.programResumeBodies, ["pid=1:clear=1"])
    }

    /// An untrusted terminal ignores it: the command could be typed into the shell after a restart.
    func testProgramResumeReportIsIgnoredWhenUntrusted() {
        let (harness, delegate) = makeHarness(trusted: false)
        _ = sendAndWaitForCursorReport(harness, "\u{1b}]7577;pid=1:clear=1\u{1b}\\")
        XCTAssertEqual(delegate.programResumeBodies, [])
    }

    // MARK: - ReportWindowFrame

    /// Control: a trusted terminal reports the window frame.
    func testReportWindowFrameIsAnsweredWhenTrusted() {
        let (harness, _) = makeHarness(trusted: true)
        let reports = sendAndWaitForCursorReport(harness, osc1337("ReportWindowFrame"))
        XCTAssertTrue(reports.contains { $0.hasPrefix("\u{1b}]1337;WindowFrame=") }, "\(reports)")
    }

    /// An untrusted terminal refuses ReportWindowFrame, as it already refuses ReportScreenFrames.
    func testReportWindowFrameIsRefusedWhenUntrusted() {
        let (harness, _) = makeHarness(trusted: false)
        let reports = sendAndWaitForCursorReport(harness, osc1337("ReportWindowFrame"))
        XCTAssertFalse(reports.contains { $0.hasPrefix("\u{1b}]1337;WindowFrame=") }, "\(reports)")
    }

    // MARK: - CSI 13 t and CSI 14 t

    // CSI 13 t reports the window's position (answered as CSI 3 ; x ; y t) and CSI 14 t its size
    // in pixels (CSI 4 ; height ; width t). Together they tell what ReportWindowFrame does.
    private let windowPositionAnswer = "\u{1b}[3;"
    private let windowPixelSizeAnswer = "\u{1b}[4;"

    /// Control: a trusted terminal reports the window's position and size.
    func testWindowPositionAndPixelSizeAreReportedWhenTrusted() {
        let (harness, _) = makeHarness(trusted: true)
        let reports = sendAndWaitForCursorReport(harness, "\u{1b}[13t\u{1b}[14t")
        XCTAssertTrue(reports.contains { $0.hasPrefix(windowPositionAnswer) }, "\(reports)")
        XCTAssertTrue(reports.contains { $0.hasPrefix(windowPixelSizeAnswer) }, "\(reports)")
    }

    /// An untrusted terminal refuses them, as it refuses ReportWindowFrame. The cell size, which
    /// doesn't tell where the window is, is still reported.
    func testWindowPositionAndPixelSizeAreRefusedWhenUntrusted() {
        let (harness, _) = makeHarness(trusted: false)
        let reports = sendAndWaitForCursorReport(harness, "\u{1b}[13t\u{1b}[14t\u{1b}[16t")
        XCTAssertFalse(reports.contains { $0.hasPrefix(windowPositionAnswer) }, "\(reports)")
        XCTAssertFalse(reports.contains { $0.hasPrefix(windowPixelSizeAnswer) }, "\(reports)")
        XCTAssertTrue(reports.contains { $0.hasPrefix("\u{1b}[6;") }, "\(reports)")
    }

    /// Control for the control: ReportScreenFrames is already refused when untrusted.
    func testReportScreenFramesIsRefusedWhenUntrusted() {
        let (harness, _) = makeHarness(trusted: false)
        let reports = sendAndWaitForCursorReport(harness, osc1337("ReportScreenFrames"))
        XCTAssertFalse(reports.contains { $0.contains("ScreenFrames=") }, "\(reports)")
    }
}
