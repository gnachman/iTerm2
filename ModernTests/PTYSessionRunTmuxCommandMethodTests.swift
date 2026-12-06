//
//  PTYSessionRunTmuxCommandMethodTests.swift
//  iTerm2 ModernTests
//
//  The session method iterm2.run_tmux_command sends a command to the session's tmux server and
//  gives the script tmux's output. A session that is not a tmux integration session gets one
//  error and sends nothing.
//

import XCTest
@testable import iTerm2SharedARC

// The Objective-C method behind iterm2.run_tmux_command, which PTYSession's header does not
// declare.
@objc private protocol RunTmuxCommandMethod {
    @objc(sendTmuxCommandWithCompletion:command:)
    func sendTmuxCommand(completion: @escaping (Any?, Error?) -> Void, command: String)
}

final class PTYSessionRunTmuxCommandMethodTests: XCTestCase, iTermWarningHandler {
    private var tmux: TmuxRecordingGateway!
    private var controller: TmuxController!
    private var sessions = [PTYSession]()
    // Controllers of gateway sessions made by tmuxGatewaySession(), each with its own gateway.
    private var gatewaySessionControllers = [TmuxController]()
    // The titles of the warnings shown while this test's warning handler is installed.
    private var warningTitles = [String]()

    // The domain of the errors a script gets from this method. A tmux error has code 1.
    private let errorDomain = "com.iterm2.tmux-command"
    private let tmuxErrorCode = 1

    // Records each call of a completion. The completion escapes, so it captures this object.
    private final class Recorder {
        var results = [Any?]()
        var errors = [NSError?]()
        var count: Int { results.count }
    }

    override func setUp() {
        super.setUp()
        tmux = TmuxRecordingGateway()
        controller = TmuxController(gateway: tmux.gateway,
                                    clientName: "run-tmux-command-test",
                                    profile: [:],
                                    profileModel: nil)
    }

    override func tearDown() {
        for session in sessions {
            if let task = session.shell as AnyObject as? iTermTask {
                TaskNotifier.sharedInstance().deregister(task)
            }
        }
        sessions = []
        for gatewaySessionController in gatewaySessionControllers {
            gatewaySessionController.detach()
            TmuxControllerRegistry.sharedInstance().setController(nil, forClient: gatewaySessionController.clientName)
        }
        gatewaySessionControllers = []
        controller.detach()
        TmuxControllerRegistry.sharedInstance().setController(nil, forClient: controller.clientName)
        controller = nil
        tmux = nil
        super.tearDown()
    }

    private func run(_ command: String, in session: PTYSession, recordingInto call: Recorder) {
        let method = unsafeBitCast(session, to: RunTmuxCommandMethod.self)
        method.sendTmuxCommand(completion: { result, error in
            call.results.append(result)
            call.errors.append(error as NSError?)
        }, command: command)
    }

    private func plainSession() -> PTYSession {
        let session = PTYSession(synthetic: false)!
        sessions.append(session)
        return session
    }

    // A session showing tmux pane %6, restored from its layout as the app does, so that its tmux
    // mode is "client", attached to the given controller or else to this test's controller.
    private func tmuxClientSession(attachedTo otherController: TmuxController? = nil) throws -> PTYSession {
        let controller: TmuxController = otherController ?? self.controller
        let leaf: [AnyHashable: Any] = [kLayoutDictWindowPaneKey: 6,
                                        kLayoutDictWidthKey: 80,
                                        kLayoutDictHeightKey: 24]
        let arrangement = PTYSession.arrangement(fromTmuxParsedLayout: leaf,
                                                 bookmark: [:],
                                                 tmuxController: controller,
                                                 window: 9)
        let view = SessionView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let session = try XCTUnwrap(PTYSession(fromArrangement: arrangement,
                                               named: nil,
                                               in: view,
                                               with: nil,
                                               for: .paneObject,
                                               partialAttachments: nil,
                                               options: nil))
        sessions.append(session)
        session.tmuxController = controller
        return session
    }

    private func assertNotATmuxSessionError(_ call: Recorder, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(call.count, 1, "the completion runs exactly once", file: file, line: line)
        XCTAssertNil(call.results.first ?? nil, file: file, line: line)
        let error = call.errors.first ?? nil
        XCTAssertNotNil(error, "an error is returned", file: file, line: line)
        XCTAssertEqual(error?.domain, errorDomain, file: file, line: line)
    }

    func testASessionWithoutTmuxGetsOneNotATmuxSessionError() {
        let session = plainSession()
        let call = Recorder()
        run("list-sessions", in: session, recordingInto: call)
        assertNotATmuxSessionError(call)
    }

    // A session whose tmux mode is "none" sends nothing to a tmux controller it still refers to.
    func testASessionWhoseTmuxModeIsNoneSendsNothingToItsController() {
        let session = plainSession()
        session.tmuxController = controller
        XCTAssertEqual(session.tmuxMode, TMUX_NONE)
        let writtenBefore = tmux.written
        let call = Recorder()
        run("list-sessions", in: session, recordingInto: call)
        XCTAssertEqual(tmux.written, writtenBefore, "nothing is sent to tmux")
        assertNotATmuxSessionError(call)
    }

    func testATmuxClientSessionSendsTheCommandAndReturnsTheOutput() throws {
        let session = try tmuxClientSession()
        let call = Recorder()
        run("list-sessions", in: session, recordingInto: call)
        XCTAssertEqual(tmux.written.last, "list-sessions")
        XCTAssertEqual(call.count, 0, "the completion waits for tmux")

        tmux.reply(["0: 1 windows"])

        XCTAssertEqual(call.count, 1)
        XCTAssertEqual(call.results.first as? String, "0: 1 windows")
        XCTAssertNil(call.errors.first ?? nil)
    }

    func testATmuxErrorIsReturnedWithItsCode() throws {
        let session = try tmuxClientSession()
        let call = Recorder()
        run("no-such-command", in: session, recordingInto: call)
        XCTAssertEqual(tmux.written.last, "no-such-command")

        tmux.reply(["unknown command: no-such-command"], error: true)

        XCTAssertEqual(call.count, 1)
        XCTAssertNil(call.results.first ?? nil)
        let error = call.errors.first ?? nil
        XCTAssertEqual(error?.domain, errorDomain)
        XCTAssertEqual(error?.code, tmuxErrorCode)
    }

    // MARK: - Commands tmux will never answer

    private func assertOneTmuxError(_ call: Recorder, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(call.count, 1, "the completion runs exactly once", file: file, line: line)
        XCTAssertNil(call.results.first ?? nil, file: file, line: line)
        let error = call.errors.first ?? nil
        XCTAssertEqual(error?.domain, errorDomain, file: file, line: line)
        XCTAssertEqual(error?.code, tmuxErrorCode, file: file, line: line)
    }

    // Once iTerm2 has asked tmux to detach, the gateway sends nothing more, so the script gets an
    // error at once instead of waiting for a reply that cannot come.
    func testACommandAfterDetachWasSentGetsATmuxError() throws {
        let session = try tmuxClientSession()
        tmux.gateway.detach()
        XCTAssertEqual(tmux.written.last, "detach")
        let writtenBefore = tmux.written
        let call = Recorder()
        run("list-sessions", in: session, recordingInto: call)
        XCTAssertEqual(tmux.written, writtenBefore, "nothing is sent to tmux")
        assertOneTmuxError(call)
    }

    func testACommandWaitingWhenTmuxExitsGetsATmuxError() throws {
        let session = try tmuxClientSession()
        let call = Recorder()
        run("list-sessions", in: session, recordingInto: call)
        XCTAssertEqual(call.count, 0)

        tmux.feed(["%exit"])

        assertOneTmuxError(call)
    }

    func testACommandWaitingWhenTheConnectionIsForciblyClosedGetsATmuxError() throws {
        let session = try tmuxClientSession()
        let call = Recorder()
        run("list-sessions", in: session, recordingInto: call)
        XCTAssertEqual(call.count, 0)

        tmux.gateway.forceDetach()

        assertOneTmuxError(call)
    }

    // The connection can be closed while tmux is partway through its reply. The script gets an
    // error then, and the end of the reply, should it still be read, does not run the completion
    // again.
    func testACommandWhoseReplyIsCutOffGetsOneTmuxError() throws {
        let session = try tmuxClientSession()
        let call = Recorder()
        run("list-sessions", in: session, recordingInto: call)
        tmux.feed(["%begin 1 1 1", "0: 1 windows"])
        XCTAssertEqual(call.count, 0)

        tmux.gateway.forceDetach()
        assertOneTmuxError(call)

        tmux.feed(["%end 1 1 1"])
        assertOneTmuxError(call)
    }

    // Records the calls of a gateway response selector.
    private final class ResponseTarget: NSObject {
        var calls = 0
        @objc func didRespond(_ response: String?, object: Any?) {
            calls += 1
        }
    }

    // Other commands keep their behavior: a command sent without asking to be told of a lost
    // connection is not called back when the connection goes away.
    func testOtherPendingCommandsAreNotCalledBackWhenTheConnectionIsLost() throws {
        _ = try tmuxClientSession()
        let target = ResponseTarget()
        tmux.gateway.sendCommand("list-windows",
                                 responseTarget: target,
                                 responseSelector: #selector(ResponseTarget.didRespond(_:object:)),
                                 responseObject: nil,
                                 flags: kTmuxGatewayCommandOptions.tmuxGatewayCommandShouldTolerateErrors.rawValue)
        XCTAssertEqual(tmux.written.last, "list-windows")

        tmux.gateway.forceDetach()

        XCTAssertEqual(target.calls, 0)
    }

    // Another command whose reply was partly read when the connection went away still gets that
    // reply if its end is read afterwards, as before.
    func testOtherCommandsStillGetAReplyThatEndsAfterTheConnectionIsLost() throws {
        _ = try tmuxClientSession()
        let target = ResponseTarget()
        tmux.gateway.sendCommand("list-windows",
                                 responseTarget: target,
                                 responseSelector: #selector(ResponseTarget.didRespond(_:object:)),
                                 responseObject: nil,
                                 flags: kTmuxGatewayCommandOptions.tmuxGatewayCommandShouldTolerateErrors.rawValue)
        tmux.feed(["%begin 1 1 1", "0: bash"])

        tmux.gateway.forceDetach()
        XCTAssertEqual(target.calls, 0)

        tmux.feed(["%end 1 1 1"])
        XCTAssertEqual(target.calls, 1)
    }

    // MARK: - Ways the connection ends without the gateway hearing of it

    // A session in tmux gateway mode, as after tmux -CC starts in it, with its own gateway and
    // controller. No tmux runs behind it, so nothing it writes is answered.
    private func tmuxGatewaySession() throws -> (session: PTYSession, gateway: TmuxGateway) {
        let session = plainSession()
        session.startTmuxMode("run-tmux-command-gateway-test")
        XCTAssertEqual(session.tmuxMode, TMUX_GATEWAY)
        let gatewaySessionController = try XCTUnwrap(session.tmuxController)
        gatewaySessionControllers.append(gatewaySessionController)
        let gateway = try XCTUnwrap(gatewaySessionController.gateway)
        return (session, gateway)
    }

    // Force Detach, the X key in the gateway session, and the gateway session's program ending
    // (ssh dropping, for example) all leave tmux mode through forceTmuxDetach, which tears the
    // connection down in the session without telling the gateway that the host disconnected. A
    // command waiting for its reply gets one error, and the gateway learning of the disconnect
    // afterwards does not run the completion again.
    func testACommandWaitingWhenTheGatewaySessionForceDetachesGetsOneTmuxError() throws {
        let (gatewaySession, gateway) = try tmuxGatewaySession()
        let pane = try tmuxClientSession(attachedTo: gatewaySession.tmuxController)
        let call = Recorder()
        run("list-sessions", in: pane, recordingInto: call)
        XCTAssertEqual(call.count, 0, "the completion waits for tmux")

        gatewaySession.forceTmuxDetach()
        XCTAssertEqual(gatewaySession.tmuxMode, TMUX_NONE)
        assertOneTmuxError(call)

        gateway.forceDetach()
        assertOneTmuxError(call)
    }

    // Closing the gateway session ends the connection in terminate, which also does not tell the
    // gateway.
    func testACommandWaitingWhenTheGatewaySessionIsClosedGetsATmuxError() throws {
        let (gatewaySession, _) = try tmuxGatewaySession()
        let pane = try tmuxClientSession(attachedTo: gatewaySession.tmuxController)
        let call = Recorder()
        run("list-sessions", in: pane, recordingInto: call)
        XCTAssertEqual(call.count, 0, "the completion waits for tmux")

        gatewaySession.terminate()

        assertOneTmuxError(call)
    }

    func warningWouldShow(_ alert: NSAlert, identifier: String?) -> NSApplication.ModalResponse {
        warningTitles.append(alert.messageText)
        return .alertFirstButtonReturn
    }

    // When the gateway gives up on a connection because of something tmux sent, it asks tmux to
    // detach and tells its delegate the host disconnected. A command waiting for its reply gets an
    // error even when the delegate does nothing about it, as this test's delegate does nothing.
    func testACommandWaitingWhenTheGatewayAbortsGetsATmuxError() throws {
        let session = try tmuxClientSession()
        let call = Recorder()
        run("list-sessions", in: session, recordingInto: call)
        XCTAssertEqual(call.count, 0, "the completion waits for tmux")

        iTermWarning.setWarningHandler(self)
        defer {
            // +[iTermWarning setWarningHandler:] is declared nonnull, but nil restores real alerts.
            _ = (iTermWarning.self as AnyObject).perform(#selector(iTermWarning.setWarningHandler(_:)), with: nil)
        }
        tmux.gateway.abortWithErrorMessage("run-tmux-command test abort")
        assertOneTmuxError(call)

        // The gateway shows its warning from the main queue. Let it run while this test's handler
        // answers it, so that no alert is put on screen. Running the main queue also runs work the
        // pane queued for itself when it became a tmux client, which asks the controller's gateway
        // for its delegate's session; this test's delegate has none, so the controller is detached
        // first, as the app's delegate would have done.
        controller.detach()
        let deadline = Date(timeIntervalSinceNow: 30)
        while warningTitles.isEmpty && Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        XCTAssertEqual(warningTitles.count, 1, "the gateway's warning was answered by this test")
        assertOneTmuxError(call)
    }

    // After a detach, a tmux pane can stay open, still a tmux client with its controller, while
    // the controller no longer has a gateway. The script gets an error instead of no answer.
    func testAPaneLeftOpenAfterDetachGetsATmuxError() throws {
        let session = try tmuxClientSession()
        controller.detach()
        XCTAssertNil(controller.gateway)
        XCTAssertEqual(session.tmuxMode, TMUX_CLIENT)
        XCTAssertTrue(session.tmuxController === controller)
        let writtenBefore = tmux.written
        let call = Recorder()
        run("list-sessions", in: session, recordingInto: call)
        XCTAssertEqual(tmux.written, writtenBefore, "nothing is sent to tmux")
        assertOneTmuxError(call)
    }

    // The same, for a pane whose gateway session was force-detached.
    func testAPaneLeftOpenAfterItsGatewaySessionForceDetachesGetsATmuxError() throws {
        let (gatewaySession, _) = try tmuxGatewaySession()
        let pane = try tmuxClientSession(attachedTo: gatewaySession.tmuxController)
        gatewaySession.forceTmuxDetach()
        XCTAssertEqual(pane.tmuxMode, TMUX_CLIENT)
        let call = Recorder()
        run("list-sessions", in: pane, recordingInto: call)
        assertOneTmuxError(call)
    }
}
