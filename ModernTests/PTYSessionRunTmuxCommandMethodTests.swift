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

final class PTYSessionRunTmuxCommandMethodTests: XCTestCase {
    private var tmux: TmuxRecordingGateway!
    private var controller: TmuxController!
    private var sessions = [PTYSession]()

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
    // mode is "client", attached to this test's controller.
    private func tmuxClientSession() throws -> PTYSession {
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
}
