//
//  PTYSessionTmuxGatewayQuitTests.swift
//  iTerm2 ModernTests
//
//  When iTerm2 quits, a tmux gateway session detaches from tmux, so the tmux client does not
//  linger. When quit leaves sessions running to restore them at the next launch, it must not: the
//  restored gateway resumes talking to the same tmux client, and a detached client sits in
//  wait-exit and never answers.
//

import XCTest
@testable import iTerm2SharedARC

final class PTYSessionTmuxGatewayQuitTests: XCTestCase {
    private var session: PTYSession!
    private var controller: TmuxController!

    override func setUp() {
        super.setUp()
        session = PTYSession(synthetic: false)!
        session.startTmuxMode("tmux-gateway-quit-test")
        XCTAssertEqual(session.tmuxMode, TMUX_GATEWAY)
        controller = session.tmuxController
    }

    override func tearDown() {
        if let task = session.shell as AnyObject as? iTermTask {
            TaskNotifier.sharedInstance().deregister(task)
        }
        if let controller {
            // The detach command arms a five-second unresponsiveness check that would put a
            // modal alert on screen. A disconnected gateway skips it.
            controller.gateway?.forceDetach()
            controller.detach()
            TmuxControllerRegistry.sharedInstance().setController(nil, forClient: controller.clientName)
        }
        controller = nil
        session = nil
        super.tearDown()
    }

    func testQuitThatKillsJobsDetachesFromTmux() throws {
        let gateway = try XCTUnwrap(controller.gateway)
        session.applicationWillTerminate(leavingSessionsRunning: false)
        XCTAssertTrue(gateway.detachSent)
    }

    func testQuitThatLeavesSessionsRunningStaysAttachedToTmux() throws {
        let gateway = try XCTUnwrap(controller.gateway)
        // tmux has reported the attached session, so the gateway is saved as one.
        controller.sessionName = "s"
        session.applicationWillTerminate(leavingSessionsRunning: true)
        XCTAssertFalse(gateway.detachSent)
        XCTAssertEqual(session.tmuxMode, TMUX_GATEWAY)
    }

    // Until tmux names its session the gateway is saved as a plain session, which can't resume
    // talking to tmux, so it detaches as on any other quit.
    func testQuitThatLeavesSessionsRunningDetachesAGatewayStillAttaching() throws {
        let gateway = try XCTUnwrap(controller.gateway)
        XCTAssertNil(controller.sessionName)
        session.applicationWillTerminate(leavingSessionsRunning: true)
        XCTAssertTrue(gateway.detachSent)
    }
}
