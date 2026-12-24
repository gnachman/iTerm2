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
    private(set) var beginFramerRecoveryCount = 0

    override func screenWillBeginSSHIntegration() {
        willBeginSSHIntegrationCount += 1
    }

    override func screenBeginSSHIntegration(withToken token: String,
                                            uniqueID: String,
                                            encodedBA: String,
                                            sshArgs: String,
                                            injectShellIntegration: Bool) {
        beginSSHIntegrationCount += 1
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

    private let it2sshInput = "\u{1b}]1337;it2ssh=token uniqueid encodedba sshargs\u{07}" +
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

    // MARK: - DCS 2000p (SSH conductor hook)

    // token, it2ssh unique ID, boolean args (base64), separator, ssh args (base64).
    private let sshHookInput = "\u{1b}P2000pnone uniqueid Ym9vbA== - ZXhhbXBsZS5jb20=\n"

    /// Control: a trusted terminal hooks a conductor.
    func testSSHHookStartsConductorWhenTrusted() {
        let (harness, delegate) = makeHarness(trusted: true)
        harness.send(Array(sshHookInput.utf8))
        harness.sync()
        XCTAssertEqual(delegate.hookedSSHArgs.count, 1)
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
