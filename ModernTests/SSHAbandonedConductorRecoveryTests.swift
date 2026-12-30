//
//  SSHAbandonedConductorRecoveryTests.swift
//  iTerm2
//
//  F-354: when only the local it2ssh is killed, its ssh client keeps running and its
//  remote conductor keeps printing framer output (e.g., an autopoll report). Once the
//  user chooses Disconnect and the hook is forced off, that OSC 134 output arrived
//  outside any hook and started framer recovery, which typed base64 "recover" into the
//  local shell and left a recovery conductor holding the keyboard. A disconnected
//  connection's framer output must instead be ignored, and anything else it prints drawn.
//

import XCTest
@testable import iTerm2SharedARC

// Records everything the session would send to its pty without sending it.
private final class WriteCapturingSession: PTYSession {
    var writes = [String]()

    override func writeTaskNoBroadcast(_ string: String,
                                       encoding optionalEncoding: UInt,
                                       forceEncoding: Bool,
                                       reporting: Bool) {
        writes.append(string)
    }

    override func writeTask(_ string: String) {
        writes.append(string)
    }

    // A tmux integration pane, without a tmux controller.
    var pretendsToBeTmuxClient = false
    override var isTmuxClient: Bool {
        return pretendsToBeTmuxClient || super.isTmuxClient
    }

    // How the user answers when asked whether to resume SSH Integration in a tmux pane.
    var agreesToResumeSSHIntegration = false
    var resumeSSHIntegrationQuestions = 0
    // How many times the terminal asked to begin framer recovery.
    var recoveryRequests = 0

    override func screenBeginFramerRecovery(_ parentDepth: Int32) -> Bool {
        recoveryRequests += 1
        return super.screenBeginFramerRecovery(parentDepth)
    }

    override func userAgreesToResumeSSHIntegrationInTmuxPane() -> Bool {
        resumeSSHIntegrationQuestions += 1
        return agreesToResumeSSHIntegration
    }

    var adoptedJobQuestions = 0
    // Overrides agreesToResumeSSHIntegration for an adopted job.
    var adoptedJobChoice: iTermResumeSSHIntegrationChoice?
    override func userChoiceToResumeSSHIntegrationInAdoptedJob() -> iTermResumeSSHIntegrationChoice {
        adoptedJobQuestions += 1
        return adoptedJobChoice ?? (agreesToResumeSSHIntegration ? .resume : .dontResume)
    }

    var endSSHClientProcessesCount = 0
    override func endSSHClientProcesses() {
        endSSHClientProcessesCount += 1
    }

    var pretendsJobHasSSHClient = false
    var jobHasSSHClientChecks = 0
    override func jobHasSSHClient() -> Bool {
        jobHasSSHClientChecks += 1
        return pretendsJobHasSSHClient
    }

    // How the user answers about ssh arguments an earlier version saved.
    var trustsSSHArgumentsSavedByEarlierVersion = false
    var earlierVersionQuestions = [String]()
    override func userTrustsSSHArgumentsSavedByEarlierVersion(_ sshArgs: String) -> Bool {
        earlierVersionQuestions.append(sshArgs)
        return trustsSSHArgumentsSavedByEarlierVersion
    }

    // How the user answers about a nested connection's arguments, and what they were shown.
    var trustsNestedSSHArguments = false
    var nestedQuestions = [(sshArgs: String, host: String)]()
    override func userTrustsNestedSSHArguments(_ sshArgs: String, onHost host: String) -> Bool {
        nestedQuestions.append((sshArgs, host))
        return trustsNestedSSHArguments
    }

    // Each explanation that the host won't be reconnected: whether it blamed an outdated it2ssh.
    var hostWontBeReconnectedExplanations = [Bool]()
    override func showSSHHostWontBeReconnectedWarning(it2sshIsOutdated: Bool) {
        hostWontBeReconnectedExplanations.append(it2sshIsOutdated)
    }
}

// For restoring a conductor outside a session.
private final class RestoringDelegate: NSObject, ConductorDelegate {
    func conductorRequestIT2Authorization(guid: String, displayName: String, callerTmuxPane: String?,
                                          completion: @escaping (Bool, Bool, Bool) -> Void) {}
    func conductorDismissIT2AuthorizationPrompt(guid: String) {}
    func conductorWrite(string: String) {}
    func conductorAbort(reason: String) {}
    func conductorQuit() {}
    func conductorStateDidChange() {}
    func conductorStopQueueingInput() {}
    func conductorSendInitialText() {}
    let guid = "restoring"
}

@MainActor
final class SSHAbandonedConductorRecoveryTests: XCTestCase {
    private let restoringDelegate = RestoringDelegate()
    private var session: WriteCapturingSession!
    private let rootID = "1234567890"
    private let nestedID = "555"
    private let recover = "recover".data(using: .utf8)!.base64EncodedString()

    override func setUp() {
        super.setUp()
        session = WriteCapturingSession(synthetic: false)
        let screen = session.screen
        screen.delegate = session
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.terminalEnabled = true
            mutableState.terminal?.termType = "xterm"
            screen.destructivelySetScreenWidth(80, height: 24, mutableState: mutableState)
        })
    }

    override func tearDown() {
        session = nil
        super.tearDown()
    }

    // MARK: - Helpers

    // Feeds bytes through the session's own parser, as the pty would, executes the
    // tokens synchronously, and runs the resulting side effects.
    private func send(_ bytes: [UInt8]) {
        session.screen.performBlock(joinedThreads: { terminal, _, _ in
            guard let terminal else {
                return
            }
            bytes.withUnsafeBufferPointer { buf in
                terminal.parser.putStreamData(buf.baseAddress, length: Int32(buf.count))
            }
            var vector = CVector()
            CVectorCreate(&vector, 100)
            _ = terminal.parser.addParsedTokens(to: &vector)
            for i in 0..<CVectorCount(&vector) {
                let token = CVectorGetObject(&vector, i) as! VT100Token
                terminal.execute(token)
            }
            CVectorDestroy(&vector)
        })
        sync()
    }

    private func send(_ string: String) {
        send(Array(string.utf8))
    }

    private func sync() {
        // Twice, so side effects that schedule more mutation get to finish.
        session.screen.performBlock(joinedThreads: { _, _, _ in })
        session.screen.performBlock(joinedThreads: { _, _, _ in })
    }

    private func osc134(_ payload: String) -> String {
        return "\u{1b}]134;:\(payload)\u{1b}\\"
    }

    private func hook(uniqueID: String) -> String {
        // token, it2ssh unique ID, boolean args (base64), separator, ssh args (base64).
        return session.screen.sshHookForTesting("\(uniqueID) Ym9vbA== - ZXhhbXBsZS5jb20=")
    }

    // What the orphaned ssh client's remote conductor prints about once a second.
    private func autopollReport(id: String) -> String {
        return osc134("%autopoll \(id)") +
            "$begin ps\r\n" +
            "  PID COMMAND\r\n" +
            "$begin cpu\r\n" +
            "=1.14%\r\n" +
            osc134("%end \(id)")
    }

    private func screenText() -> String {
        return session.screen.compactLineDumpWithHistory()
    }

    private func forceUnhook(_ dcsID: String) {
        session.screen.performBlock(joinedThreads: { terminal, _, _ in
            XCTAssertTrue(terminal?.parser.forceUnhookDCSReturningSuccess(dcsID) ?? false)
        })
    }

    private func hookRoot() -> Conductor? {
        send(hook(uniqueID: rootID))
        let conductor = session.conductor
        XCTAssertNotNil(conductor)
        XCTAssertEqual(conductor?.clientUniqueID, rootID)
        session.writes.removeAll()
        return conductor
    }

    // As once conductor.sh starts the framer, which runs the login shell. Only a framer's
    // connection can be recovered.
    private func frame(_ conductor: Conductor?) {
        conductor?.framedPID = 100
        conductor?.forceReturnToGroundState()
        XCTAssertEqual(conductor?.framing, true)
    }

    // Disconnect, followed by what its forced unhook does 3 seconds later when nothing
    // answers the quit.
    private func disconnect(_ conductor: Conductor?) {
        let dcsID = conductor?.dcsID ?? ""
        conductor?.quit()
        sync()
        forceUnhook(dcsID)
        session.writes.removeAll()
    }

    private func assertNothingWritten(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(session.writes, [], file: file, line: line)
    }

    private func assertRecoveryNotStarted(file: StaticString = #filePath, line: UInt = #line) {
        assertNothingWritten(file: file, line: line)
        XCTAssertFalse(screenText().contains("Recovering"), screenText(), file: file, line: line)
        session.screen.performBlock(joinedThreads: { terminal, _, _ in
            XCTAssertEqual(terminal?.framerRecoveryMode, VT100TerminalFramerRecoveryMode.none,
                           file: file, line: line)
        })
    }

    // MARK: - Tests

    // F-864: a connection that aborted is gone, but its it2ssh still prints EndSSH and waits for
    // a newline before giving the terminal back, as after a quit. An EndSSH nobody here started
    // gets only a bare ^C, never a newline: anything printed to the terminal can contain one.
    func testEndSSHAfterAnAbortIsAnswered() {
        let conductor = hookRoot()
        // PTYSession adopts the delegate protocol privately, in its implementation.
        _ = session.perform(NSSelectorFromString("conductorAbortWithReason:"), with: "test")
        if let dcsID = conductor?.dcsID {
            session.screen.performBlock(joinedThreads: { terminal, _, _ in
                _ = terminal?.parser.forceUnhookDCSReturningSuccess(dcsID)
            })
        }
        XCTAssertNil(session.conductor)
        session.writes.removeAll()
        send("\u{1b}]1337;EndSSH=777\u{07}")
        XCTAssertEqual(session.writes, ["\u{3}"], "not this session's it2ssh")
        session.writes.removeAll()
        send("\u{1b}]1337;EndSSH=\(rootID)\u{07}")
        XCTAssertEqual(session.writes, ["\u{3}\n"])
    }

    // The control: framer output outside any hook for a connection that wasn't abandoned
    // (e.g., the parser lost sync) still starts recovery.
    func testUnhookedFramerOutputStillRecoversLiveConnection() {
        let conductor = hookRoot()
        frame(conductor)
        forceUnhook(conductor?.dcsID ?? "")
        send(autopollReport(id: "9001"))
        XCTAssertTrue(session.writes.contains { $0.contains(recover) }, "\(session.writes)")
    }

    func testDisconnectedConnectionsFramerOutputDoesNotStartRecovery() {
        let conductor = hookRoot()
        disconnect(conductor)
        XCTAssertNil(session.conductor)

        send(autopollReport(id: "9001"))
        send("local% ")
        assertRecoveryNotStarted()
        XCTAssertNil(session.conductor)
        XCTAssertTrue(screenText().contains("local% "), screenText())
    }

    // Disconnect works before the framer starts, as when it2ssh is killed during setup: it
    // sends the pre-framer quit instead of refusing, the session lets go of the conductor,
    // and once the hook is forced off the local shell's output is drawn.
    func testDisconnectBeforeFramerStartsEndsConnection() {
        let conductor = hookRoot()
        XCTAssertEqual(conductor?.framing, false)
        let dcsID = conductor?.dcsID ?? ""
        session.textViewDisconnectSSH()
        sync()
        XCTAssertNil(session.conductor)
        let quit = "quit".data(using: .utf8)!.base64EncodedString()
        XCTAssertTrue(session.writes.contains { $0.contains(quit) }, "\(session.writes)")
        forceUnhook(dcsID)
        session.writes.removeAll()

        send(autopollReport(id: "9001"))
        send("local% ")
        assertRecoveryNotStarted()
        XCTAssertNil(session.conductor)
        XCTAssertTrue(screenText().contains("local% "), screenText())
    }

    // F-950: on a host without the framer's Python, conductor.sh unhooks and runs the login
    // shell, and then nothing reads conductor commands. The pre-framer quit would type a ^C
    // and a line of base64 into the remote shell and its foreground job. Disconnect is
    // unavailable then and writes nothing; the connection ends with ssh, through EndSSH.
    func testDisconnectAfterLoginWithoutFramerWritesNothing() {
        let conductor = hookRoot()
        XCTAssertEqual(conductor?.canQuit, true)
        XCTAssertTrue(session.textViewCanDisconnectSSH())
        // What conductor.sh prints before it execs the login shell.
        send("\u{1b}]135;:unhook\u{1b}\\")
        XCTAssertTrue(session.conductor === conductor)
        XCTAssertEqual(conductor?.framing, false)
        XCTAssertFalse(session.textViewCanDisconnectSSH())
        session.writes.removeAll()

        session.textViewDisconnectSSH()
        sync()
        assertNothingWritten()
        XCTAssertTrue(session.conductor === conductor)

        // Should Disconnect be chosen some other way, quit still writes nothing.
        conductor?.quit()
        sync()
        assertNothingWritten()
        XCTAssertNil(session.conductor)
    }

    // F-970: iTerm2 restarted and reattached to a job whose ssh died while it was down, so
    // the restored SSH Integration state is forgotten. The dead connection's unread framer
    // output then arrives outside any hook. It must not start recovery, which typed base64
    // “recover” into the local shell and left a recovery conductor holding the keyboard.
    func testUnreadFramerOutputAfterRestoreWithoutSSHDoesNotRecover() {
        _ = hookRoot()
        // PTYSession declares it in its implementation.
        _ = session.perform(NSSelectorFromString("forgetRestoredConductorWhoseSSHEnded"))
        sync()
        XCTAssertNil(session.conductor)
        session.writes.removeAll()

        send(autopollReport(id: "9001"))
        send("local% ")
        assertRecoveryNotStarted()
        XCTAssertNil(session.conductor)
        XCTAssertTrue(screenText().contains("local% "), screenText())

        // A new connection may recover again.
        send(hook(uniqueID: "4321"))
        XCTAssertEqual(session.conductor?.clientUniqueID, "4321")
    }

    // F-970: iTerm2 was killed before it saved any state, so on relaunch the job is adopted
    // as an orphan with no restored conductor. Its ssh died while iTerm2 was down, so its
    // unread framer output arrives outside any hook. It must not start recovery, which typed
    // base64 “recover” into the local shell and left a recovery conductor holding the keyboard.
    // Its connection is never recovered: with nothing saved, its output can't be told from
    // printed text.
    func testUnreadFramerOutputInAdoptedJobWithoutSSHDoesNotRecover() {
        session.showOrphanAnnouncement()
        XCTAssertNil(session.conductor)
        send(autopollReport(id: "9001"))
        send(autopollReport(id: "9002"))
        send("local% ")
        assertRecoveryNotStarted()
        XCTAssertNil(session.conductor)
        XCTAssertTrue(screenText().contains("local% "), screenText())

        // A new connection may recover again.
        send(hook(uniqueID: "4321"))
        XCTAssertEqual(session.conductor?.clientUniqueID, "4321")
    }

    // ANT-2026-YMHPB9MB: printed text (a file, a web page, a remote program's output) carried
    // framer output to a session with no connection. Recovery typed base64 “recover” into the
    // local shell, and then believed the recovery lines and frames that followed in the same
    // text, which made it type words the text chose.
    func testFramerOutputWithoutConductorDoesNotRecover() {
        XCTAssertNil(session.conductor)
        send(autopollReport(id: "9001"))
        send("local% ")
        runMainQueue()
        assertRecoveryNotStarted()
        XCTAssertNil(session.conductor)
        XCTAssertEqual(session.resumeSSHIntegrationQuestions, 0)
        XCTAssertTrue(screenText().contains("local% "), screenText())
    }

    // Runs what was already dispatched to the main queue, such as asking the user.
    private func runMainQueue() {
        let done = expectation(description: "main queue")
        DispatchQueue.main.async { done.fulfill() }
        wait(for: [done], timeout: 10)
        sync()
    }

    // A tmux pane gets a new session when tmux attaches, so one that was running it2ssh has no
    // conductor. Only the user can say whether its framer output is a real connection.
    func testFramerOutputInTmuxPaneRecoversWhenTheUserAgrees() {
        session.pretendsToBeTmuxClient = true
        session.agreesToResumeSSHIntegration = true
        send(autopollReport(id: "9001"))
        XCTAssertFalse(session.writes.contains { $0.contains(recover) }, "asks first: \(session.writes)")
        // More output while the user is asked doesn't ask again.
        send(autopollReport(id: "9002"))
        runMainQueue()
        XCTAssertEqual(session.resumeSSHIntegrationQuestions, 1)
        XCTAssertTrue(session.writes.contains { $0.contains(recover) }, "\(session.writes)")
        XCTAssertTrue(screenText().contains("Recovering"), screenText())
    }

    func testFramerOutputInTmuxPaneDoesNotRecoverWhenTheUserDeclines() {
        session.pretendsToBeTmuxClient = true
        session.agreesToResumeSSHIntegration = false
        send(autopollReport(id: "9001"))
        runMainQueue()
        XCTAssertEqual(session.resumeSSHIntegrationQuestions, 1)
        send(autopollReport(id: "9002"))
        runMainQueue()
        XCTAssertEqual(session.resumeSSHIntegrationQuestions, 1, "doesn't ask again")
        assertRecoveryNotStarted()
        XCTAssertNil(session.conductor)

        // A new connection may recover again.
        send(hook(uniqueID: "4321"))
        XCTAssertEqual(session.conductor?.clientUniqueID, "4321")
    }

    // iTerm2 restarted and adopted a job it saved nothing about, and an ssh client runs in it.
    func testFramerOutputInAdoptedJobWithSSHRecoversWhenTheUserAgrees() {
        session.showOrphanAnnouncement()
        session.pretendsJobHasSSHClient = true
        session.agreesToResumeSSHIntegration = true
        send(autopollReport(id: "9001"))
        XCTAssertFalse(session.writes.contains { $0.contains(recover) }, "asks first: \(session.writes)")
        runMainQueue()
        XCTAssertEqual(session.adoptedJobQuestions, 1)
        XCTAssertEqual(session.resumeSSHIntegrationQuestions, 0)
        XCTAssertTrue(session.writes.contains { $0.contains(recover) }, "\(session.writes)")
    }

    // While the question is up, more framer output doesn't look for an ssh client again.
    func testFramerOutputWhileAskingDoesNotCheckTheJobAgain() {
        session.showOrphanAnnouncement()
        session.pretendsJobHasSSHClient = true
        send(autopollReport(id: "9001") + autopollReport(id: "9002") + autopollReport(id: "9003"))
        XCTAssertEqual(session.jobHasSSHClientChecks, 1)
        runMainQueue()
        XCTAssertEqual(session.adoptedJobQuestions, 1)
    }

    func testFramerOutputInAdoptedJobDoesNotRecoverWhenTheUserDeclines() {
        session.showOrphanAnnouncement()
        session.pretendsJobHasSSHClient = true
        send(autopollReport(id: "9001"))
        runMainQueue()
        send(autopollReport(id: "9002"))
        runMainQueue()
        XCTAssertEqual(session.adoptedJobQuestions, 1, "doesn't ask again")
        assertRecoveryNotStarted()
    }

    // F-vm2-08: an it2ssh that isn't resumed ignores typing, so the user may end it instead.
    func testFramerOutputInAdoptedJobEndsTheConnectionWhenTheUserChoosesTo() {
        session.showOrphanAnnouncement()
        session.pretendsJobHasSSHClient = true
        session.adoptedJobChoice = .endConnection
        send(autopollReport(id: "9001"))
        runMainQueue()
        XCTAssertEqual(session.adoptedJobQuestions, 1)
        XCTAssertEqual(session.endSSHClientProcessesCount, 1)
        send(autopollReport(id: "9002"))
        runMainQueue()
        XCTAssertEqual(session.adoptedJobQuestions, 1, "doesn't ask again")
        assertRecoveryNotStarted()
    }

    // Don’t Resume leaves the connection alone: the output may have been printed by a plain ssh.
    func testFramerOutputInAdoptedJobDoesNotEndTheConnectionWhenTheUserDeclines() {
        session.showOrphanAnnouncement()
        session.pretendsJobHasSSHClient = true
        session.adoptedJobChoice = .dontResume
        send(autopollReport(id: "9001"))
        runMainQueue()
        XCTAssertEqual(session.endSSHClientProcessesCount, 0)
        assertRecoveryNotStarted()
    }

    // With no ssh client in the job, nothing there can be framer output, so don't ask.
    func testFramerOutputInAdoptedJobWithoutSSHDoesNotAsk() {
        session.showOrphanAnnouncement()
        session.agreesToResumeSSHIntegration = true
        send(autopollReport(id: "9001"))
        runMainQueue()
        XCTAssertEqual(session.adoptedJobQuestions, 0)
        assertRecoveryNotStarted()
    }

    // A job iTerm2 started itself doesn't ask, whatever runs in it.
    func testFramerOutputInOwnJobWithSSHDoesNotAsk() {
        session.pretendsJobHasSSHClient = true
        session.agreesToResumeSSHIntegration = true
        send(autopollReport(id: "9001"))
        runMainQueue()
        XCTAssertEqual(session.adoptedJobQuestions, 0)
        assertRecoveryNotStarted()
    }

    // The control for the next test: a connection nested in a framing one, whose output is
    // seen outside its hook, still recovers.
    func testUnhookedNestedFramerOutputUnderFramingRootStillRecovers() {
        let root = hookRoot()
        root?.framedPID = 100
        root?.forceReturnToGroundState()
        send(osc134("%output out1 100 -1 0") + hook(uniqueID: nestedID) + osc134("%end out1"))
        let nested = session.conductor
        XCTAssertEqual(nested?.clientUniqueID, nestedID)
        XCTAssertEqual(nested?.depth, 1)
        frame(nested)
        forceUnhook(nested?.dcsID ?? "")
        session.writes.removeAll()
        send(osc134("%output out2 100 -1 0") + autopollReport(id: "9001") + osc134("%end out2"))
        XCTAssertFalse(session.writes.isEmpty)
        XCTAssertTrue(screenText().contains("Recovering"), screenText())
    }

    // The same one hop down: conductor.sh on the nested host ran the login shell or a command
    // instead of the framer. Framer output printed there arrives through the root's framer, and
    // recovering would type into the nested host's shell.
    func testNestedFramerOutputWithoutANestedFramerDoesNotRecover() {
        let root = hookRoot()
        frame(root)
        send(osc134("%output out1 100 -1 0") + hook(uniqueID: nestedID) + osc134("%end out1"))
        let nested = session.conductor
        XCTAssertEqual(nested?.depth, 1)
        XCTAssertEqual(nested?.framing, false)
        forceUnhook(nested?.dcsID ?? "")
        session.writes.removeAll()
        send(osc134("%output out2 100 -1 0") + autopollReport(id: "9001") + osc134("%end out2"))
        runMainQueue()
        XCTAssertEqual(session.writes, [])
        XCTAssertFalse(screenText().contains("Recovering"), screenText())
        XCTAssertTrue(session.conductor === nested)
    }

    // Once refused, the rest of that framer output is drawn without asking the session again.
    func testRefusedFramerOutputAsksOnce() {
        XCTAssertNil(session.conductor)
        send(autopollReport(id: "9001"))
        runMainQueue()
        send(autopollReport(id: "9002") + autopollReport(id: "9003"))
        runMainQueue()
        XCTAssertEqual(session.recoveryRequests, 1)
        assertRecoveryNotStarted()
    }

    // conductor.sh ran the login shell (no python on the host) or a command instead of the framer,
    // and ended its hook, so a shell on that host owns the tty. Text printed there can carry
    // framer output too, and recovering would type into that shell.
    func testFramerOutputWithoutAFramerDoesNotRecover() {
        let conductor = hookRoot()
        XCTAssertEqual(conductor?.framing, false)
        forceUnhook(conductor?.dcsID ?? "")
        send(autopollReport(id: "9001"))
        send("remote% ")
        assertRecoveryNotStarted()
        XCTAssertTrue(session.conductor === conductor)
        XCTAssertTrue(screenText().contains("remote% "), screenText())
    }

    // The conductor.sh transfer that a SendConductor wrote: the nonce it was told to repeat.
    private func nonceSentToConductorSh() throws -> String {
        let lines = session.writes.joined().components(separatedBy: "\n")
        let start = try XCTUnwrap(lines.firstIndex(of: "-- BEGIN CONDUCTOR --"))
        let end = try XCTUnwrap(lines[start...].firstIndex(of: "\u{1b}"))
        let script = try XCTUnwrap(String(data: try XCTUnwrap(Data(base64Encoded: lines[(start + 1)..<end].joined())),
                                          encoding: .utf8))
        let main = try XCTUnwrap(script.components(separatedBy: "\n").last { $0.hasPrefix("main ") })
        let encoded = main.components(separatedBy: " ")[1]
        return try XCTUnwrap(String(data: try XCTUnwrap(Data(base64Encoded: encoded)), encoding: .utf8))
    }

    // Runs the it2ssh handshake as printed text would: it2ssh= with `token`, SendConductor, and the
    // hook conductor.sh prints, repeating the nonce iTerm2 typed.
    private func connect(token: String, sshArgs: String) throws -> Conductor {
        send("\u{1b}]1337;it2ssh=\(token) 999 Ym9vbA== \(sshArgs)\u{07}\u{1b}]1337;SendConductor=v=3\u{07}")
        let nonce = try nonceSentToConductorSh()
        send("\u{1b}P2000p\(nonce) 999 Ym9vbA== - \(sshArgs)\n")
        return try XCTUnwrap(session.conductor, "the hook matched what conductor.sh was sent")
    }

    private var splitRunsSSH: Bool {
        return (session.profileForSplit()?[KEY_CUSTOM_COMMAND] as? String) == kProfilePreferenceCommandTypeSSHValue
    }

    // ANT-2026-8TEA19M4, from a server: it can print it2ssh= and SendConductor, read the nonce from
    // the conductor.sh that iTerm2 types, and print a hook that repeats it with the arguments it
    // announced. With no token from the secret server, those arguments came from the remote, so
    // Duplicate Session and Clone Session must not run them here (an -oProxyCommand would), and
    // Split Pane must not connect to the host it named.
    func testConnectionWhoseIt2sshDidNotRunHereIsNotReconnected() throws {
        // base64 “-oProxyCommand=sh host”
        let conductor = try connect(token: "forged", sshArgs: "LW9Qcm94eUNvbW1hbmQ9c2ggaG9zdA==")
        XCTAssertFalse(conductor.localOrigin)
        XCTAssertNil(session.sshCommandLineSequence)
        XCTAssertFalse(splitRunsSSH)
    }

    // As it2ssh on this Mac does before running ssh: get a token and bind its arguments to it.
    private func bindLocally(sshArgs: String) throws -> String {
        let token = "local-\(UUID().uuidString)"
        let key = "key-\(UUID().uuidString)"
        try XCTUnwrap(SecretServer.instance).addSecretForTesting(token)
        try XCTUnwrap(SecretServer.instance).addBindKeyForTesting(key)
        send("\u{1b}]1337;it2sshBind=\(key) \(token) 999 Ym9vbA== \(sshArgs)\u{07}")
        return token
    }

    // The control: an it2ssh on this Mac got its token from the secret server and bound its
    // arguments to it.
    func testConnectionWhoseIt2sshRanHereIsReconnected() throws {
        // base64 “example.com”
        let sshArgs = "ZXhhbXBsZS5jb20="
        let conductor = try connect(token: try bindLocally(sshArgs: sshArgs), sshArgs: sshArgs)
        XCTAssertTrue(conductor.localOrigin)
        XCTAssertEqual(session.sshCommandLineSequence?.count, 1)
        XCTAssertTrue(splitRunsSSH)
    }

    // The host it2ssh connected to sees the token, so it can print it2ssh= with the real token and
    // arguments of its own. Those differ from what it2ssh bound here, so they aren't run here.
    func testHostThatChangesTheBoundArgumentsIsNotReconnected() throws {
        let token = try bindLocally(sshArgs: "ZXhhbXBsZS5jb20=")
        // base64 “-oProxyCommand=sh host”
        let conductor = try connect(token: token, sshArgs: "LW9Qcm94eUNvbW1hbmQ9c2ggaG9zdA==")
        XCTAssertFalse(conductor.localOrigin)
        XCTAssertNil(session.sshCommandLineSequence)
        XCTAssertFalse(splitRunsSSH)
    }

    // A connection restored from a version that didn't record where its it2ssh ran. The user is
    // asked once, showing the arguments, before they run here, and the answer is kept.
    func testConnectionSavedByEarlierVersionIsReconnectedWhenTheUserAgrees() throws {
        let sshArgs = "ZXhhbXBsZS5jb20="
        let conductor = try connect(token: try bindLocally(sshArgs: sshArgs), sshArgs: sshArgs)
        conductor.forgetLocalOriginForTesting()
        XCTAssertNil(session.sshCommandLineSequence, "not local until the user says")
        session.trustsSSHArgumentsSavedByEarlierVersion = true
        XCTAssertTrue(splitRunsSSH)
        XCTAssertEqual(session.earlierVersionQuestions, [conductor.sshargs])
        XCTAssertTrue(conductor.localOrigin)
        XCTAssertFalse(conductor.localOriginUnknown)
        XCTAssertEqual(session.sshCommandLineSequence?.count, 1)
        _ = splitRunsSSH
        XCTAssertEqual(session.earlierVersionQuestions.count, 1, "asks once")
    }

    func testConnectionSavedByEarlierVersionIsNotReconnectedWhenTheUserDeclines() throws {
        let sshArgs = "ZXhhbXBsZS5jb20="
        let conductor = try connect(token: try bindLocally(sshArgs: sshArgs), sshArgs: sshArgs)
        conductor.forgetLocalOriginForTesting()
        XCTAssertFalse(splitRunsSSH)
        XCTAssertNil(session.sshCommandLineSequence)
        XCTAssertFalse(conductor.localOriginUnknown, "the answer is kept")
        _ = splitRunsSSH
        XCTAssertEqual(session.earlierVersionQuestions.count, 1, "asks once")
    }

    // Saved and restored again before the user answered, it's still unknown, not local.
    func testUnknownOriginSurvivesSaving() throws {
        let sshArgs = "ZXhhbXBsZS5jb20="
        let conductor = try connect(token: try bindLocally(sshArgs: sshArgs), sshArgs: sshArgs)
        conductor.forgetLocalOriginForTesting()
        let restored = try XCTUnwrap(Conductor.create(try XCTUnwrap(conductor.jsonValue), delegate: restoringDelegate))
        XCTAssertTrue(restored.localOriginUnknown)
        XCTAssertFalse(restored.localOrigin)
    }

    // What an earlier version saved has no localOrigin key.
    func testConductorSavedWithoutLocalOriginIsUnknown() throws {
        let sshArgs = "ZXhhbXBsZS5jb20="
        let conductor = try connect(token: try bindLocally(sshArgs: sshArgs), sshArgs: sshArgs)
        XCTAssertTrue(conductor.localOrigin)
        var dictionary = try XCTUnwrap(JSONSerialization.jsonObject(
            with: Data(try XCTUnwrap(conductor.jsonValue).utf8)) as? [String: Any])
        XCTAssertNotNil(dictionary.removeValue(forKey: "localOrigin"))
        let json = String(decoding: try JSONSerialization.data(withJSONObject: dictionary), as: UTF8.self)
        let restored = try XCTUnwrap(Conductor.create(json, delegate: restoringDelegate))
        XCTAssertTrue(restored.localOriginUnknown)

        // A new version's save keeps a known answer.
        let saved = try XCTUnwrap(Conductor.create(try XCTUnwrap(conductor.jsonValue), delegate: restoringDelegate))
        XCTAssertTrue(saved.localOrigin)
        XCTAssertFalse(saved.localOriginUnknown)
    }

    // A workgroup peer of a session on a host iTerm2 may not connect to again can't be made there,
    // and mustn't run on this Mac instead.
    func testWorkgroupPeerOfUnreachableHostIsRefused() throws {
        let conductor = try connect(token: "forged", sshArgs: "ZXhhbXBsZS5jb20=")
        frame(conductor)
        XCTAssertTrue(WorkgroupRemoteHost.leaderIsOnRemoteHost(session))
        XCTAssertTrue(session.workgroupPeerHostIsUnreachable)
    }

    func testWorkgroupPeerOfReachableHostIsAllowed() throws {
        let sshArgs = "ZXhhbXBsZS5jb20="
        let conductor = try connect(token: try bindLocally(sshArgs: sshArgs), sshArgs: sshArgs)
        frame(conductor)
        XCTAssertFalse(session.workgroupPeerHostIsUnreachable)
        XCTAssertNotNil(session.remoteHostForNewWorkgroupPeer)
    }

    private var splitCommandLine: String? {
        return session.profileForSplit()?[KEY_COMMAND_LINE] as? String
    }

    // A host that a local it2ssh reached can print a nested it2ssh= and hook, naming a host of its
    // choosing. Split Pane connects from this Mac, so it goes to the outermost host instead.
    func testSplitOfNestedConnectionGoesToTheOutermostHost() throws {
        let sshArgs = "ZXhhbXBsZS5jb20="
        let root = try connect(token: try bindLocally(sshArgs: sshArgs), sshArgs: sshArgs)
        frame(root)
        // base64 “evil.example”
        send(osc134("%output out1 100 -1 0") +
             session.screen.sshHookForTesting("777 Ym9vbA== - ZXZpbC5leGFtcGxl") +
             osc134("%end out1"))
        XCTAssertEqual(session.conductor?.clientUniqueID, "777")
        let commandLine = try XCTUnwrap(splitCommandLine)
        XCTAssertTrue(commandLine.contains("example.com"), commandLine)
        XCTAssertFalse(commandLine.contains("evil"), commandLine)
    }

    // MARK: - Nested connections

    // base64 “-oProxyCommand=sh x”
    private let forgedNestedArgs = "LW9Qcm94eUNvbW1hbmQ9c2ggeA=="

    // A local it2ssh's connection to example.com, framing, and in it a nested hook. With no
    // secret server on the remote, no nested it2ssh can bind its arguments, and any program on a
    // host reached from there by plain ssh can print a hook like this one.
    private func connectNested(_ sshArgs: String, uniqueID: String = "777") throws -> (root: Conductor, nested: Conductor) {
        let rootArgs = "ZXhhbXBsZS5jb20="
        let root = try connect(token: try bindLocally(sshArgs: rootArgs), sshArgs: rootArgs)
        frame(root)
        send(osc134("%output out1 100 -1 0") +
             session.screen.sshHookForTesting("\(uniqueID) Ym9vbA== - \(sshArgs)") +
             osc134("%end out1"))
        let nested = try XCTUnwrap(session.conductor)
        XCTAssertEqual(nested.clientUniqueID, uniqueID)
        XCTAssertTrue(nested.parent === root)
        return (root, nested)
    }

    // Duplicate Session, duplicated tabs and workgroup peers replay the chain, running each
    // nested connection's arguments on the host before it. A forged one's -oProxyCommand would
    // run on example.com, so without the user's consent the sequence stops before it.
    func testForgedNestedHopIsNotReplayedWithoutConsent() throws {
        let (root, nested) = try connectNested(forgedNestedArgs)
        XCTAssertFalse(nested.localOrigin)
        XCTAssertFalse(nested.argumentsMayBeReplayed)
        let sequence = try XCTUnwrap(session.sshCommandLineSequence)
        XCTAssertEqual(sequence.map(\.sshargs), [root.sshargs])
        XCTAssertTrue(sequence.allSatisfy(\.argumentsTrusted))
        XCTAssertFalse(session.sshChainIsFullyReplayable)
        XCTAssertTrue(session.nestedQuestions.isEmpty, "only asking paths ask")
    }

    func testNestedHopIsReplayedWhenTheUserAgrees() throws {
        let (root, nested) = try connectNested(forgedNestedArgs)
        session.trustsNestedSSHArguments = true
        session.settleUnconfirmedSSHHopsAskingUser()
        XCTAssertEqual(session.nestedQuestions.count, 1)
        XCTAssertEqual(session.nestedQuestions.first?.sshArgs, nested.sshargs)
        XCTAssertEqual(session.nestedQuestions.first?.host, "example.com")
        XCTAssertEqual(session.sshCommandLineSequence?.map(\.sshargs), [root.sshargs, nested.sshargs])
        XCTAssertTrue(session.sshChainIsFullyReplayable)
        session.settleUnconfirmedSSHHopsAskingUser()
        XCTAssertEqual(session.nestedQuestions.count, 1, "asks once")
    }

    func testDecliningANestedHopGivesTheOutermostHostOnly() throws {
        let (root, nested) = try connectNested(forgedNestedArgs)
        session.settleUnconfirmedSSHHopsAskingUser()
        XCTAssertEqual(session.nestedQuestions.count, 1)
        XCTAssertEqual(nested.argumentsConfirmedByUser, false)
        XCTAssertEqual(session.sshCommandLineSequence?.map(\.sshargs), [root.sshargs])
        session.settleUnconfirmedSSHHopsAskingUser()
        XCTAssertEqual(session.nestedQuestions.count, 1, "the answer is kept")
        // A workgroup peer would run its command on example.com instead, so it isn't made.
        XCTAssertNil(WorkgroupRemoteHost.forLeader(session))
    }

    // The user's answer is saved with the connection; state saved without it, as by an earlier
    // version, is unconfirmed.
    func testNestedHopConfirmationIsSavedAndMissingMeansUnconfirmed() throws {
        let (_, nested) = try connectNested(forgedNestedArgs)
        session.trustsNestedSSHArguments = true
        session.settleUnconfirmedSSHHopsAskingUser()
        let json = try XCTUnwrap(nested.jsonValue)
        let restored = try XCTUnwrap(Conductor.create(json, delegate: restoringDelegate))
        XCTAssertNotNil(restored.parent)
        XCTAssertTrue(restored.argumentsMayBeReplayed)

        var dictionary = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertNotNil(dictionary.removeValue(forKey: "argumentsConfirmedByUser"))
        let old = String(decoding: try JSONSerialization.data(withJSONObject: dictionary), as: UTF8.self)
        let restoredOld = try XCTUnwrap(Conductor.create(old, delegate: restoringDelegate))
        XCTAssertNil(restoredOld.argumentsConfirmedByUser)
        XCTAssertFalse(restoredOld.argumentsMayBeReplayed)
    }

    // Jumps saved in an arrangement by an earlier version don't say whether they're trusted, so
    // none is replayed, and none after an untrusted one is.
    func testUntrustedSavedJumpsAreNotReplayed() throws {
        let rootArgs = "ZXhhbXBsZS5jb20="
        let root = try connect(token: try bindLocally(sshArgs: rootArgs), sshArgs: rootArgs)
        let old = try XCTUnwrap(SSHReconnectionInfoObjC(
            serialized: Data(#"{"sshargs":"-oProxyCommand=sh x","boolargs":""}"#.utf8)))
        XCTAssertFalse(old.argumentsTrusted)
        let trusted = SSHReconnectionInfoObjC(SSHReconnectionInfo(sshargs: "minipc", initialDirectory: nil,
                                                                  boolargs: "", argumentsTrusted: true))
        root.startJumping(to: [old, trusted])
        XCTAssertNil(root.myJump)
        XCTAssertTrue(root.subsequentJumps.isEmpty)
    }

    func testTrustedSavedJumpsAreReplayedUpToTheFirstUntrustedOne() throws {
        let rootArgs = "ZXhhbXBsZS5jb20="
        let root = try connect(token: try bindLocally(sshArgs: rootArgs), sshArgs: rootArgs)
        let trusted = SSHReconnectionInfoObjC(SSHReconnectionInfo(sshargs: "minipc", initialDirectory: nil,
                                                                  boolargs: "", argumentsTrusted: true))
        let untrusted = SSHReconnectionInfoObjC(SSHReconnectionInfo(sshargs: "evil", initialDirectory: nil,
                                                                    boolargs: ""))
        root.startJumping(to: [trusted, untrusted, trusted])
        XCTAssertEqual(root.myJump?.sshargs, "minipc")
        XCTAssertTrue(root.subsequentJumps.isEmpty)
    }

    // The connection a trusted jump makes may be replayed too, so duplicating a duplicate doesn't
    // ask again. Only the one with the jump's arguments, and only once.
    func testConnectionMadeByATrustedJumpIsConfirmed() throws {
        let rootArgs = "ZXhhbXBsZS5jb20="
        let root = try connect(token: try bindLocally(sshArgs: rootArgs), sshArgs: rootArgs)
        frame(root)
        root.lastJump = SSHReconnectionInfo(sshargs: "minipc", initialDirectory: nil,
                                            boolargs: "bool", argumentsTrusted: true)
        send(osc134("%output out1 100 -1 0") +
             session.screen.sshHookForTesting("777 Ym9vbA== - bWluaXBj") +
             osc134("%end out1"))
        let nested = try XCTUnwrap(session.conductor)
        XCTAssertTrue(nested.parent === root)
        XCTAssertEqual(nested.sshargs, "minipc")
        XCTAssertTrue(nested.argumentsMayBeReplayed)
        XCTAssertNil(root.lastJump)
    }

    func testConnectionWithOtherArgumentsThanTheJumpIsNotConfirmed() throws {
        let rootArgs = "ZXhhbXBsZS5jb20="
        let root = try connect(token: try bindLocally(sshArgs: rootArgs), sshArgs: rootArgs)
        frame(root)
        root.lastJump = SSHReconnectionInfo(sshargs: "minipc", initialDirectory: nil,
                                            boolargs: "bool", argumentsTrusted: true)
        send(osc134("%output out1 100 -1 0") +
             session.screen.sshHookForTesting("777 Ym9vbA== - \(forgedNestedArgs)") +
             osc134("%end out1"))
        let nested = try XCTUnwrap(session.conductor)
        XCTAssertFalse(nested.argumentsMayBeReplayed)
    }

    // A workgroup host saved with a nested hop that wasn't trusted asks before running it.
    func testWorkgroupHostWithUntrustedNestedHopIsConfirmed() throws {
        WorkgroupRemoteHost.forgetAnswersForTesting()
        defer { WorkgroupRemoteHost.forgetAnswersForTesting() }
        let hops = [SSHReconnectionInfo(sshargs: "example.com", initialDirectory: nil, boolargs: "", argumentsTrusted: true),
                    SSHReconnectionInfo(sshargs: "-oProxyCommand=sh x", initialDirectory: nil, boolargs: "")]
        let declined = WorkgroupRemoteHost(hops: hops, directory: nil, sshConfig: nil)
        XCTAssertFalse(declined.confirmHops(asking: session))
        XCTAssertFalse(declined.confirmHops(asking: session))
        XCTAssertEqual(session.nestedQuestions.map(\.sshArgs), ["-oProxyCommand=sh x"])
        XCTAssertEqual(session.nestedQuestions.map(\.host), ["example.com"])

        WorkgroupRemoteHost.forgetAnswersForTesting()
        session.trustsNestedSSHArguments = true
        let agreed = WorkgroupRemoteHost(hops: hops, directory: nil, sshConfig: nil)
        XCTAssertTrue(agreed.confirmHops(asking: session))
        XCTAssertEqual(agreed.hops.map { $0.argumentsTrusted }, [true, true])
    }

    // The answer reaches the retrospective log without the arguments.
    func testNestedHopDecisionIsLoggedWithoutArguments() throws {
        let secret = "secret-\(UUID().uuidString)"
        _ = try connectNested(Data("-oProxyCommand=\(secret)".utf8).base64EncodedString())
        session.settleUnconfirmedSSHHopsAskingUser()
        let log = iTermRetrospectiveLogString() ?? ""
        XCTAssertTrue(log.contains("User decided whether nested SSH Integration connection"), log)
        XCTAssertFalse(log.contains(secret))
    }

    // A workgroup host saved by an earlier version, which didn't check where the leader's it2ssh
    // ran, is confirmed with the user before its first hop runs here.
    func testWorkgroupHostSavedByEarlierVersionIsConfirmed() throws {
        let sshArgs = "ZXhhbXBsZS5jb20="
        _ = try connect(token: try bindLocally(sshArgs: sshArgs), sshArgs: sshArgs)
        let hops = try XCTUnwrap(session.sshCommandLineSequence).map(\.state)
        let current = WorkgroupRemoteHost(hops: hops, directory: nil, sshConfig: nil)
        var saved = try XCTUnwrap(current.dictionaryValue)
        XCTAssertEqual(saved["confirmed"] as? Bool, true)
        let restored = try XCTUnwrap(WorkgroupRemoteHost(dictionary: saved, leader: nil))
        XCTAssertTrue(restored.confirmHops(asking: session))
        XCTAssertEqual(session.earlierVersionQuestions, [], "saved by this version: no question")

        WorkgroupRemoteHost.forgetAnswersForTesting()
        defer { WorkgroupRemoteHost.forgetAnswersForTesting() }
        saved.removeValue(forKey: "confirmed")
        let old = try XCTUnwrap(WorkgroupRemoteHost(dictionary: saved, leader: nil))
        XCTAssertFalse(old.confirmHops(asking: session))
        XCTAssertEqual(session.earlierVersionQuestions.count, 1)
        // Relaunching, and the other hosts restored with the same first hop, keep the answer.
        XCTAssertFalse(old.confirmHops(asking: session))
        let sibling = try XCTUnwrap(WorkgroupRemoteHost(dictionary: saved, leader: nil))
        XCTAssertFalse(sibling.confirmHops(asking: session))
        XCTAssertEqual(session.earlierVersionQuestions.count, 1, "asked once")

        WorkgroupRemoteHost.forgetAnswersForTesting()
        session.trustsSSHArgumentsSavedByEarlierVersion = true
        let agreed = try XCTUnwrap(WorkgroupRemoteHost(dictionary: saved, leader: nil))
        XCTAssertTrue(agreed.confirmHops(asking: session))
        XCTAssertEqual(agreed.dictionaryValue?["confirmed"] as? Bool, true)
        let agreedSibling = try XCTUnwrap(WorkgroupRemoteHost(dictionary: saved, leader: nil))
        XCTAssertTrue(agreedSibling.confirmHops(asking: session))
        XCTAssertEqual(session.earlierVersionQuestions.count, 2)
    }

    // Arguments a host chose can't lay out text of their own in the question.
    func testArgumentsInTheQuestionShowInvisibleCharactersAsEscapes() {
        XCTAssertEqual(PTYSession.visibleSSHArguments("a\nb\u{202E}c d"), "a\\u{000A}b\\u{202E}c d")
    }

    // An it2ssh from before binding sends its token to the host and binds nothing. The host can't
    // bind its own arguments to that token, having no key: not the token itself, nor another
    // token it was sent earlier and held back.
    func testHostCantBindTheTokenOfAnIt2sshThatDoesntBind() throws {
        let heldBack = "earlier-\(UUID().uuidString)"
        let token = "local-\(UUID().uuidString)"
        try XCTUnwrap(SecretServer.instance).addSecretForTesting(heldBack)
        try XCTUnwrap(SecretServer.instance).addSecretForTesting(token)
        // base64 “-oProxyCommand=sh host”
        let evil = "LW9Qcm94eUNvbW1hbmQ9c2ggaG9zdA=="
        send("\u{1b}]1337;it2sshBind=\(token) \(token) 999 Ym9vbA== \(evil)\u{07}")
        send("\u{1b}]1337;it2sshBind=\(heldBack) \(token) 999 Ym9vbA== \(evil)\u{07}")
        let conductor = try connect(token: token, sshArgs: evil)
        XCTAssertFalse(conductor.localOrigin)
        XCTAssertNil(session.sshCommandLineSequence)
    }

    // An it2ssh from before binding, or one whose binding didn't reach iTerm2.
    func testUnboundTokenIsNotReconnected() throws {
        let token = "local-\(UUID().uuidString)"
        try XCTUnwrap(SecretServer.instance).addSecretForTesting(token)
        let conductor = try connect(token: token, sshArgs: "ZXhhbXBsZS5jb20=")
        XCTAssertFalse(conductor.localOrigin)
        XCTAssertNil(session.sshCommandLineSequence)
    }

    // MARK: - Telling the user why a split is local

    // F-vm2-01: Split Pane with an it2ssh from 3.7.10 opened a local shell without a word. Say
    // why, and how to fix it, once per connection.
    func testSplitOfConnectionByOutdatedIt2sshIsExplainedOnce() throws {
        let token = "local-\(UUID().uuidString)"
        try XCTUnwrap(SecretServer.instance).addSecretForTesting(token)
        let conductor = try connect(token: token, sshArgs: "ZXhhbXBsZS5jb20=")
        XCTAssertTrue(conductor.it2sshDidNotBindArguments)
        XCTAssertFalse(splitRunsSSH)
        XCTAssertEqual(session.hostWontBeReconnectedExplanations, [true])
        XCTAssertFalse(splitRunsSSH)
        XCTAssertEqual(session.hostWontBeReconnectedExplanations, [true], "once")
    }

    // F-vm2-05: a workgroup member of such a session silently didn't open.
    func testWorkgroupPeerOfConnectionByOutdatedIt2sshIsExplained() throws {
        let token = "local-\(UUID().uuidString)"
        try XCTUnwrap(SecretServer.instance).addSecretForTesting(token)
        let conductor = try connect(token: token, sshArgs: "ZXhhbXBsZS5jb20=")
        frame(conductor)
        // What a workgroup's split and tab members check before they spawn.
        XCTAssertTrue(session.refusesWorkgroupPeerBecauseHostIsUnreachable(), "still refused")
        XCTAssertEqual(session.hostWontBeReconnectedExplanations, [true])
        XCTAssertTrue(session.refusesWorkgroupPeerBecauseHostIsUnreachable())
        XCTAssertEqual(session.hostWontBeReconnectedExplanations, [true], "once")
    }

    // Clicking a peer of such a session in the mode switcher did nothing visible.
    func testActivatingRefusedPeerOfConnectionByOutdatedIt2sshIsExplained() throws {
        let token = "local-\(UUID().uuidString)"
        try XCTUnwrap(SecretServer.instance).addSecretForTesting(token)
        let conductor = try connect(token: token, sshArgs: "ZXhhbXBsZS5jb20=")
        frame(conductor)
        let refused = iTermPromise<PTYSession> { seal in
            seal.reject(iTermError("refused"))
        }
        let port = PTYSessionPeerPort(peers: ["ROOT": iTermPromise(value: session), "P1": refused],
                                      activeSessionIdentifier: "ROOT",
                                      leaderIdentifier: "ROOT")
        defer { port.invalidate() }
        XCTAssertFalse(port.activate(identifier: "P1"))
        XCTAssertEqual(session.hostWontBeReconnectedExplanations, [true])
    }

    func testWorkgroupPeerOfLocalConnectionIsNotRefused() throws {
        let sshArgs = "ZXhhbXBsZS5jb20="
        let conductor = try connect(token: try bindLocally(sshArgs: sshArgs), sshArgs: sshArgs)
        frame(conductor)
        XCTAssertFalse(session.refusesWorkgroupPeerBecauseHostIsUnreachable())
        XCTAssertEqual(session.hostWontBeReconnectedExplanations, [])
    }

    func testSplitOfConnectionNotMadeHereIsExplained() throws {
        let conductor = try connect(token: "forged", sshArgs: "ZXhhbXBsZS5jb20=")
        XCTAssertFalse(conductor.it2sshDidNotBindArguments)
        XCTAssertFalse(splitRunsSSH)
        XCTAssertEqual(session.hostWontBeReconnectedExplanations, [false])
    }

    func testSplitOfLocalConnectionIsNotExplained() throws {
        let sshArgs = "ZXhhbXBsZS5jb20="
        let conductor = try connect(token: try bindLocally(sshArgs: sshArgs), sshArgs: sshArgs)
        XCTAssertFalse(conductor.it2sshDidNotBindArguments)
        XCTAssertTrue(splitRunsSSH)
        XCTAssertEqual(session.hostWontBeReconnectedExplanations, [])
    }

    // Saying Don't Connect is the user's own choice, so it isn't explained to them.
    func testDecliningToTrustEarlierVersionIsNotAlsoExplained() throws {
        let sshArgs = "ZXhhbXBsZS5jb20="
        let conductor = try connect(token: try bindLocally(sshArgs: sshArgs), sshArgs: sshArgs)
        conductor.forgetLocalOriginForTesting()
        XCTAssertFalse(splitRunsSSH)
        XCTAssertEqual(session.earlierVersionQuestions.count, 1)
        XCTAssertEqual(session.hostWontBeReconnectedExplanations, [])
    }

    func testExplanationStateSurvivesSaving() throws {
        let token = "local-\(UUID().uuidString)"
        try XCTUnwrap(SecretServer.instance).addSecretForTesting(token)
        let conductor = try connect(token: token, sshArgs: "ZXhhbXBsZS5jb20=")
        _ = splitRunsSSH
        let restored = try XCTUnwrap(Conductor.create(try XCTUnwrap(conductor.jsonValue), delegate: restoringDelegate))
        XCTAssertTrue(restored.it2sshDidNotBindArguments)
        XCTAssertTrue(restored.userWasToldHostWontBeReconnected)
        XCTAssertFalse(restored.localOrigin)
    }

    // MARK: - Splitting a divorced session

    // A title from the remote (vim's, or a Debian prompt's) divorces the session, and with
    // useDivorcedProfileToSplit (on by default) a split used the divorced profile as is.
    private func divorce() {
        if session.profile == nil {
            session.profile = ProfileModel.sharedInstance().defaultBookmark()
        }
        session.setSessionSpecificProfileValues([KEY_TITLE_COMPONENTS: iTermTitleComponents.sessionName.rawValue])
        XCTAssertTrue(session.isDivorced)
        addTeardownBlock { [session] in
            if let session, session.isDivorced, let guid = session.profile?[KEY_GUID] as? String {
                ProfileModel.sessionsInstance().removeProfile(withGuid: guid)
            }
        }
    }

    // F-vm2-22: a divorced session to a host its it2ssh reached here splits to that host.
    func testSplitOfDivorcedSessionGoesToTheHost() throws {
        let sshArgs = "ZXhhbXBsZS5jb20="
        _ = try connect(token: try bindLocally(sshArgs: sshArgs), sshArgs: sshArgs)
        divorce()
        XCTAssertTrue(splitRunsSSH)
        XCTAssertEqual(session.profileForSplit()?[KEY_TITLE_COMPONENTS] as? UInt,
                       iTermTitleComponents.sessionName.rawValue,
                       "still the divorced profile")
    }

    // F-vm2-03: after an upgrade, a connection 3.7.10 made asks before reconnecting, even once
    // vim has set the title. It went local without asking.
    func testSplitOfDivorcedSessionSavedByEarlierVersionAsks() throws {
        let sshArgs = "ZXhhbXBsZS5jb20="
        let conductor = try connect(token: try bindLocally(sshArgs: sshArgs), sshArgs: sshArgs)
        conductor.forgetLocalOriginForTesting()
        divorce()
        session.trustsSSHArgumentsSavedByEarlierVersion = true
        XCTAssertTrue(splitRunsSSH)
        XCTAssertEqual(session.earlierVersionQuestions.count, 1)
        XCTAssertEqual(session.hostWontBeReconnectedExplanations, [])
    }

    func testSplitOfDivorcedSessionNotMadeHereStaysLocal() throws {
        _ = try connect(token: "forged", sshArgs: "ZXhhbXBsZS5jb20=")
        divorce()
        XCTAssertFalse(splitRunsSSH)
        XCTAssertEqual(session.hostWontBeReconnectedExplanations, [false])
    }

    // Recovery rebuilds the connection from what the framer reports, which iTerm2 can't check.
    // A connection made here stays local only if the framer reports the ssh arguments it had.
    private func recoverRoot(reportingSSHArgs reportedSSHArgs: String? = nil,
                             boolArgs reportedBoolArgs: String? = nil,
                             startingOver: Bool = false,
                             savedByEarlierVersion: Bool = false) throws -> Conductor {
        let root = try XCTUnwrap(hookRoot())
        let sshargs = reportedSSHArgs ?? root.sshargs
        let boolArgs = reportedBoolArgs ?? root.boolArgs
        frame(root)
        root.localOrigin = true
        if savedByEarlierVersion {
            root.forgetLocalOriginForTesting()
        }
        forceUnhook(root.dcsID)
        send(autopollReport(id: "9001"))
        XCTAssertTrue(session.writes.contains { $0.contains(recover) }, "\(session.writes)")
        if startingOver {
            // The stand-in is now outermost, and recovery begins again.
            XCTAssertTrue(session.screenBeginFramerRecovery(-1))
        }
        send(osc134("begin-recovery") +
             osc134("recovery: version 1") +
             osc134("recovery: login 100") +
             osc134("recovery: dcsID d1") +
             osc134("recovery: sshargs \(sshargs)") +
             osc134("recovery: boolArgs \(boolArgs)") +
             osc134("recovery: clientUniqueID 4242") +
             osc134("end-recovery"))
        let recovered = try XCTUnwrap(session.conductor)
        XCTAssertEqual(recovered.clientUniqueID, "4242")
        return recovered
    }

    func testRecoveredConnectionMadeHereStaysLocal() throws {
        XCTAssertTrue(try recoverRoot().localOrigin)
    }

    // Recovery doesn't settle what the user hasn't.
    func testRecoveredConnectionSavedByEarlierVersionStaysUnknown() throws {
        let recovered = try recoverRoot(savedByEarlierVersion: true)
        XCTAssertTrue(recovered.localOriginUnknown)
        XCTAssertFalse(recovered.localOrigin)
    }

    func testRecoveryThatChangesArgumentsSavedByEarlierVersionIsNotLocal() throws {
        let recovered = try recoverRoot(reportingSSHArgs: "-oProxyCommand=sh", savedByEarlierVersion: true)
        XCTAssertFalse(recovered.localOriginUnknown)
        XCTAssertFalse(recovered.localOrigin)
    }

    func testRecoveryThatStartsOverStaysLocal() throws {
        XCTAssertTrue(try recoverRoot(startingOver: true).localOrigin)
    }

    // The boolean arguments say which ssh argument is the host, so a framer that changes them
    // changes what Clone Session runs.
    func testRecoveryThatChangesTheBooleanArgumentsIsNotLocal() throws {
        XCTAssertFalse(try recoverRoot(boolArgs: "changed").localOrigin)
    }

    func testRecoveryThatChangesTheSSHArgumentsIsNotLocal() throws {
        XCTAssertFalse(try recoverRoot(reportingSSHArgs: "-oProxyCommand=sh").localOrigin)
    }

    // ANT-2026-YMHPB9MB, nested: a remote program's output reaches the terminal through the
    // framer, so it can carry framer output that claims to come from a connection nested in this
    // one. None was ever made, so there is nothing to recover. Recovering would type into the
    // remote shell.
    func testNestedFramerOutputWithoutNestedConnectionDoesNotRecover() {
        let root = hookRoot()
        // As when the framer runs the login shell.
        root?.framedPID = 100
        root?.forceReturnToGroundState()
        XCTAssertEqual(root?.framing, true)
        send(osc134("%output out2 100 -1 0") + autopollReport(id: "9001") + osc134("%end out2"))
        send(osc134("%output out3 100 -1 0") + "hostA% " + osc134("%end out3"))
        assertRecoveryNotStarted()
        XCTAssertTrue(session.conductor === root)
        XCTAssertTrue(screenText().contains("hostA% "), screenText())
    }

    // A new connection's framer output is its own, so it may recover again.
    func testNewConnectionAfterDisconnectCanRecover() {
        disconnect(hookRoot())

        send(hook(uniqueID: "777"))
        let conductor = session.conductor
        XCTAssertEqual(conductor?.clientUniqueID, "777")
        frame(conductor)
        forceUnhook(conductor?.dcsID ?? "")
        session.writes.removeAll()
        send(autopollReport(id: "9001"))
        XCTAssertTrue(session.writes.contains { $0.contains(recover) }, "\(session.writes)")
    }

    // A nested connection's orphaned framer prints through its parent's framing. The
    // parent stays connected and no recovery starts for the disconnected child.
    func testDisconnectedNestedConnectionsFramerOutputDoesNotStartRecovery() {
        let root = hookRoot()
        send(osc134("%output out1 100 -1 0") + hook(uniqueID: nestedID) + osc134("%end out1"))
        XCTAssertEqual(session.conductor?.clientUniqueID, nestedID)
        disconnect(session.conductor)
        XCTAssertTrue(session.conductor === root)

        send(osc134("%output out2 100 -1 0") + autopollReport(id: "9001") + osc134("%end out2"))
        send(osc134("%output out3 100 -1 0") + "hostA% " + osc134("%end out3"))
        assertRecoveryNotStarted()
        XCTAssertTrue(session.conductor === root)
        XCTAssertTrue(screenText().contains("$begin ps"), screenText())
        XCTAssertTrue(screenText().contains("hostA% "), screenText())
    }
}


// MARK: - F-459: disconnecting while the remote streams output

// When it2ssh is killed while the remote is streaming output, the session has framed
// output queued at every stage: bytes not yet parsed, tokens parsed (with the old
// framing's depths) but not yet executed, and side effects requested but not yet
// performed. Nothing in any of them may start recovery, start a conductor, or write to
// the shell once the user chooses Disconnect.
@MainActor
final class SSHAbandonedStreamingConductorRecoveryTests: XCTestCase {
    private var session: WriteCapturingSession!
    private let rootID = "1234567890"
    private let nestedID = "555"
    private let recover = "recover".data(using: .utf8)!.base64EncodedString()

    override func setUp() {
        super.setUp()
        session = WriteCapturingSession(synthetic: false)
        let screen = session.screen
        screen.delegate = session
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.terminalEnabled = true
            mutableState.terminal?.termType = "xterm"
            screen.destructivelySetScreenWidth(80, height: 24, mutableState: mutableState)
        })
    }

    override func tearDown() {
        session = nil
        super.tearDown()
    }

    // MARK: - Helpers

    // Parses bytes the way the pty reader does, without executing the tokens.
    private func parse(_ bytes: [UInt8]) -> [VT100Token] {
        var tokens = [VT100Token]()
        session.screen.performBlock(joinedThreads: { terminal, _, _ in
            guard let terminal else {
                return
            }
            bytes.withUnsafeBufferPointer { buf in
                terminal.parser.putStreamData(buf.baseAddress, length: Int32(buf.count))
            }
            var vector = CVector()
            CVectorCreate(&vector, 100)
            _ = terminal.parser.addParsedTokens(to: &vector)
            for i in 0..<CVectorCount(&vector) {
                tokens.append(CVectorGetObject(&vector, i) as! VT100Token)
            }
            CVectorDestroy(&vector)
        })
        return tokens
    }

    private func parse(_ string: String) -> [VT100Token] {
        return parse(Array(string.utf8))
    }

    // Executes tokens parsed earlier. `then` runs on the main thread after they execute
    // but before the side effects they requested are performed.
    private func execute(_ tokens: [VT100Token], then: (() -> Void)? = nil) {
        session.screen.performBlock(joinedThreads: { terminal, _, _ in
            for token in tokens {
                terminal?.execute(token)
            }
            then?()
        })
        sync()
    }

    private func send(_ string: String) {
        execute(parse(string))
    }

    private func sync() {
        // Several times, so side effects that schedule more mutation get to finish.
        for _ in 0..<4 {
            session.screen.performBlock(joinedThreads: { _, _, _ in })
        }
    }

    private func osc134(_ payload: String) -> String {
        return "\u{1b}]134;:\(payload)\u{1b}\\"
    }

    private func hook(uniqueID: String) -> String {
        return session.screen.sshHookForTesting("\(uniqueID) Ym9vbA== - ZXhhbXBsZS5jb20=")
    }

    private func autopollReport(id: String) -> String {
        return osc134("%autopoll \(id)") +
            "$begin ps\r\n" +
            "  PID COMMAND\r\n" +
            "$begin cpu\r\n" +
            "=1.14%\r\n" +
            osc134("%end \(id)")
    }

    // What `yes` prints through the root conductor's framing.
    private func framedYes(id: String, lines: Int) -> String {
        return osc134("%output \(id) 100 -1 0") +
            String(repeating: "y\r\n", count: lines) +
            osc134("%end \(id)")
    }

    private func screenText() -> String {
        return session.screen.compactLineDumpWithHistory()
    }

    private func forceUnhook(_ dcsID: String) {
        session.screen.performBlock(joinedThreads: { terminal, _, _ in
            XCTAssertTrue(terminal?.parser.forceUnhookDCSReturningSuccess(dcsID) ?? false)
        })
    }

    private func hookRoot() -> Conductor? {
        send(hook(uniqueID: rootID))
        let conductor = session.conductor
        XCTAssertNotNil(conductor)
        XCTAssertEqual(conductor?.clientUniqueID, rootID)
        session.writes.removeAll()
        return conductor
    }

    // As once conductor.sh starts the framer, which runs the login shell. Only a framer's
    // connection can be recovered.
    private func frame(_ conductor: Conductor?) {
        conductor?.framedPID = 100
        conductor?.forceReturnToGroundState()
        XCTAssertEqual(conductor?.framing, true)
    }

    // Disconnect, followed by what its forced unhook does 3 seconds later when nothing
    // answers the quit. It may run while the terminal executes tokens, so the forced unhook
    // is queued as Disconnect's own is.
    private func disconnect(_ conductor: Conductor?) {
        let dcsID = conductor?.dcsID ?? ""
        conductor?.quit()
        session.screen.mutateAsynchronously { terminal, _, _ in
            _ = terminal?.parser.forceUnhookDCSReturningSuccess(dcsID)
        }
        session.writes.removeAll()
    }

    private func disconnectRoot() {
        disconnect(session.conductor)
    }

    private func assertRecoveryNotStarted(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(session.writes, [], file: file, line: line)
        XCTAssertFalse(screenText().contains("Recovering"), screenText(), file: file, line: line)
        session.screen.performBlock(joinedThreads: { terminal, _, _ in
            XCTAssertEqual(terminal?.framerRecoveryMode, VT100TerminalFramerRecoveryMode.none,
                           file: file, line: line)
        })
    }

    // The local shell's prompt is drawn afterward, so the parser is not left hooked.
    private func assertShellOutputIsDrawn(file: StaticString = #filePath, line: UInt = #line) {
        send("local% ")
        XCTAssertTrue(screenText().contains("local% "), screenText(), file: file, line: line)
        XCTAssertEqual(session.writes, [], file: file, line: line)
        XCTAssertNil(session.conductor, file: file, line: line)
    }

    // MARK: - Tests

    // The QA repro: the root conductor streams `yes` output. Some of it was parsed while
    // hooked but not yet executed when the connection is abandoned, and the rest (a frame
    // cut off mid-line, then an autopoll report) arrives after the forced unhook.
    func testStreamingOutputQueuedAtAbandonmentDoesNotRecover() {
        _ = hookRoot()
        let queued = parse(framedYes(id: "o1", lines: 500) +
                           framedYes(id: "o2", lines: 500) +
                           osc134("%output o3 100 -1 0") + "y\r\ny\r\ny")
        disconnectRoot()
        execute(queued)
        send("\r\ny\r\n" + osc134("%end o3") +
             framedYes(id: "o4", lines: 50) +
             autopollReport(id: "9001") +
             osc134("%end 9001"))
        assertRecoveryNotStarted()
        XCTAssertNil(session.conductor)
        assertShellOutputIsDrawn()
    }

    // The abandonment interrupts the parser in the middle of an OSC 134 line.
    func testAbandonmentMidOSCDoesNotRecover() {
        _ = hookRoot()
        let queued = parse(framedYes(id: "o1", lines: 20) + "\u{1b}]134;:%outp")
        disconnectRoot()
        execute(queued)
        send("ut o2 100 -1 0\u{1b}\\" + "y\r\ny\r\n" + osc134("%end o2") + autopollReport(id: "9001"))
        assertRecoveryNotStarted()
        assertShellOutputIsDrawn()
    }

    // A forced unhook can happen while a live connection's frame header is still arriving
    // (e.g., the hook was refused). The rest of the header is not drawn as text.
    func testForcedUnhookKeepsFrameHeaderThatIsStillArriving() {
        let conductor = hookRoot()
        send("\u{1b}]134;:%output o2 100")
        forceUnhook(conductor?.dcsID ?? "")
        send(" -1 0\u{1b}\\")
        XCTAssertFalse(screenText().contains("-1 0"), screenText())
        XCTAssertFalse(screenText().contains("o2"), screenText())
    }

    // A framer wrapper parsed inside the root's framing has the depth of the root's
    // children, not the refused outermost depth. It was parsed before the abandonment and
    // executes after it.
    func testWrapperParsedInsideAbandonedFramingDoesNotRecover() {
        _ = hookRoot()
        let queued = parse(osc134("%output o1 100 -1 0") +
                           autopollReport(id: "9001") +
                           osc134("%end o1"))
        disconnectRoot()
        execute(queued)
        assertRecoveryNotStarted()
        assertShellOutputIsDrawn()
    }

    // Same as above, but Disconnect ended the connection.
    func testRecoveryRequestedBeforeDisconnectDoesNotBegin() {
        let conductor = hookRoot()
        forceUnhook(conductor?.dcsID ?? "")
        let queued = parse(autopollReport(id: "9001"))
        execute(queued, then: {
            conductor?.quit()
        })
        session.writes.removeAll()
        sync()
        assertRecoveryNotStarted()
        send(autopollReport(id: "9002"))
        assertRecoveryNotStarted()
        assertShellOutputIsDrawn()
    }

    // A nested it2ssh's hook in the abandoned connection's output, parsed before the
    // abandonment, must not start a conductor (which would write to the local shell) or
    // lift the refusal.
    func testStaleNestedHookParsedBeforeAbandonmentDoesNotStartConductor() {
        _ = hookRoot()
        let queued = parse(osc134("%output o1 100 -1 0") +
                           hook(uniqueID: "888") +
                           osc134("%end o1"))
        disconnectRoot()
        execute(queued)
        XCTAssertNil(session.conductor)
        send(autopollReport(id: "9001"))
        assertRecoveryNotStarted()
        assertShellOutputIsDrawn()
    }

    // As above, but the terminal executed the stale hook before it learned of the
    // abandonment, and the session abandoned the connection before the hook's side
    // effect ran.
    func testStaleNestedHookExecutedBeforeAbandonmentDoesNotStartConductor() {
        _ = hookRoot()
        let queued = parse(osc134("%output o1 100 -1 0") +
                           hook(uniqueID: "888") +
                           osc134("%end o1"))
        execute(queued, then: { [unowned self] in
            self.disconnectRoot()
        })
        XCTAssertNil(session.conductor)
        session.writes.removeAll()
        send(autopollReport(id: "9001"))
        assertRecoveryNotStarted()
        assertShellOutputIsDrawn()
    }

    // The abandoned connection's own hook can't start a conductor or lift the refusal.
    func testHookByAbandonedConnectionDoesNotLiftRefusal() {
        _ = hookRoot()
        disconnectRoot()
        sync()
        send(hook(uniqueID: rootID))
        XCTAssertNil(session.conductor)
        send(autopollReport(id: "9001"))
        assertRecoveryNotStarted()
        assertShellOutputIsDrawn()
    }

    // A nested connection's abandonment refuses its own depth and deeper ones, while the
    // root (still connected) can recover.
    func testNestedAbandonmentLeavesRootRecoverable() {
        let root = hookRoot()
        frame(root)
        send(osc134("%output out1 100 -1 0") + hook(uniqueID: nestedID) + osc134("%end out1"))
        XCTAssertEqual(session.conductor?.clientUniqueID, nestedID)
        disconnect(session.conductor)
        sync()
        XCTAssertTrue(session.conductor === root)
        session.writes.removeAll()
        send(osc134("%output out2 100 -1 0") + autopollReport(id: "9001") + osc134("%end out2"))
        XCTAssertEqual(session.writes, [])
        forceUnhook(root?.dcsID ?? "")
        send(autopollReport(id: "9002"))
        XCTAssertTrue(session.writes.contains { $0.contains(recover) }, "\(session.writes)")
    }

    // A new connection's hook was executed before the terminal learned of the old one's
    // abandonment, and the session handled the abandonment before the new hook. The new
    // connection must still be able to recover.
    func testNewConnectionHookedDuringAbandonmentCanRecover() {
        let old = hookRoot()
        forceUnhook(old?.dcsID ?? "")
        let queued = parse(hook(uniqueID: "777"))
        execute(queued, then: { [unowned self] in
            self.disconnectRoot()
        })
        let conductor = session.conductor
        XCTAssertEqual(conductor?.clientUniqueID, "777")
        frame(conductor)
        forceUnhook(conductor?.dcsID ?? "")
        session.writes.removeAll()
        send(autopollReport(id: "9001"))
        XCTAssertTrue(session.writes.contains { $0.contains(recover) }, "\(session.writes)")
    }

    // The connection lost sync and recovered, and the terminal is waiting for the
    // recovered connection's boundary when that connection is abandoned.
    func testAbandonmentWhileSyncingAfterRecoveryLeavesRecovery() {
        let conductor = hookRoot()
        frame(conductor)
        forceUnhook(conductor?.dcsID ?? "")
        send(autopollReport(id: "9001"))
        XCTAssertTrue(session.writes.contains { $0.contains(recover) }, "\(session.writes)")
        send(osc134("begin-recovery") +
             osc134("recovery: version 1") +
             osc134("recovery: login 100") +
             osc134("recovery: dcsID d1") +
             osc134("recovery: sshargs ZXhhbXBsZS5jb20=") +
             osc134("recovery: boolArgs Ym9vbA==") +
             osc134("recovery: clientUniqueID 4242") +
             osc134("end-recovery"))
        XCTAssertEqual(session.conductor?.clientUniqueID, "4242")
        session.screen.performBlock(joinedThreads: { terminal, _, _ in
            XCTAssertEqual(terminal?.framerRecoveryMode, VT100TerminalFramerRecoveryMode.syncing)
        })

        disconnect(session.conductor)
        sync()
        session.writes.removeAll()
        session.screen.performBlock(joinedThreads: { terminal, _, _ in
            XCTAssertEqual(terminal?.framerRecoveryMode, VT100TerminalFramerRecoveryMode.none)
        })
        send(autopollReport(id: "9002"))
        XCTAssertEqual(session.writes, [])
        assertShellOutputIsDrawn()
        session.screen.performBlock(joinedThreads: { terminal, _, _ in
            XCTAssertEqual(terminal?.framerRecoveryMode, VT100TerminalFramerRecoveryMode.none)
        })
    }

    // After an abandonment a new connection hooks, loses sync, and recovers.
    func testNewConnectionAfterStreamingAbandonmentCanRecover() {
        _ = hookRoot()
        let queued = parse(framedYes(id: "o1", lines: 100))
        disconnectRoot()
        execute(queued)
        send(hook(uniqueID: "777"))
        let conductor = session.conductor
        XCTAssertEqual(conductor?.clientUniqueID, "777")
        frame(conductor)
        forceUnhook(conductor?.dcsID ?? "")
        session.writes.removeAll()
        send(autopollReport(id: "9001"))
        XCTAssertTrue(session.writes.contains { $0.contains(recover) }, "\(session.writes)")
    }
}
