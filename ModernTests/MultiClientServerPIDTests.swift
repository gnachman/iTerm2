//
//  MultiClientServerPIDTests.swift
//  iTerm2
//

import XCTest
@testable import iTerm2SharedARC

// When quitting, iTerm2 has iTermFileDescriptorMultiClient send SIGKILL to the session server.
// Once the server has exited and been reaped, the system may give its pid to an unrelated
// process, so the client must forget the pid by then and never signal a forgotten one.
final class MultiClientServerPIDTests: XCTestCase {
    private var queue: DispatchQueue!
    private var state: iTermFileDescriptorMultiClientState!
    // Killed and reaped by tearDown.
    private var processes = [pid_t]()

    override func setUp() {
        super.setUp()
        queue = DispatchQueue(label: "com.iterm2.multi-client-server-pid-tests")
        state = iTermFileDescriptorMultiClientState(queue: queue)
    }

    override func tearDown() {
        for pid in processes {
            kill(pid, SIGKILL)
            var status: Int32 = 0
            waitpid(pid, &status, 0)
        }
        processes = []
        state = nil
        queue = nil
        super.tearDown()
    }

    // MARK: - Reaping

    // Reaping the server that the client launched frees its pid, so the pid must be forgotten.
    func testReapingTheServerForgetsItsPID() throws {
        let server = try spawnExitedProcess()
        var reaped: pid_t = 0
        var status: Int32 = 0
        queue.sync {
            state.serverPID = server
            reaped = iTermFileDescriptorMultiClientState.reapExitedServer(pid: server,
                                                                          state: state,
                                                                          status: &status)
        }

        XCTAssertEqual(reaped, server)
        queue.sync {
            XCTAssertEqual(state.serverPID, -1, "The pid of a reaped server is still reported")
        }
    }

    // A server that exited earlier can be reaped after the client learned of a newer one. That
    // must not make the client forget the newer server's pid.
    func testReapingAnEarlierServerKeepsTheCurrentPID() throws {
        let earlierServer = try spawnExitedProcess()
        let currentServer = getpid()
        var reaped: pid_t = 0
        var status: Int32 = 0
        queue.sync {
            state.serverPID = currentServer
            reaped = iTermFileDescriptorMultiClientState.reapExitedServer(pid: earlierServer,
                                                                          state: state,
                                                                          status: &status)
        }

        XCTAssertEqual(reaped, earlierServer)
        queue.sync {
            XCTAssertEqual(state.serverPID, currentServer)
        }
    }

    // The state can be gone by the time its server exits. The server must be reaped anyway, or
    // it stays a zombie.
    func testReapingWithoutAStateStillReaps() throws {
        let server = try spawnExitedProcess()
        var status: Int32 = 0

        let reaped = iTermFileDescriptorMultiClientState.reapExitedServer(pid: server,
                                                                          state: nil,
                                                                          status: &status)

        XCTAssertEqual(reaped, server)
    }

    // A server that dies right after it answers the handshake can be reaped before the client
    // reads the answer. Its pid is free by then, so the client must not start using it.
    func testPIDOfAReapedServerIsNotLearned() throws {
        let server = try spawnExitedProcess()
        var status: Int32 = 0
        queue.sync {
            _ = iTermFileDescriptorMultiClientState.reapExitedServer(pid: server,
                                                                     state: state,
                                                                     status: &status)
            state.serverDidIdentify(asPID: server)
        }

        queue.sync {
            XCTAssertEqual(state.serverPID, -1, "The pid of a reaped server was learned")
        }
    }

    func testPIDOfALiveServerIsLearned() {
        queue.sync {
            state.serverDidIdentify(asPID: 12345)
        }

        queue.sync {
            XCTAssertEqual(state.serverPID, 12345)
        }
    }

    // MARK: - Closing

    // A server this process did not launch is reaped by launchd as soon as it exits, so the
    // client must forget its pid when the connection closes.
    func testClosingTheConnectionForgetsTheServerPID() {
        var sockets: [Int32] = [-1, -1]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &sockets), 0)
        defer {
            close(sockets[1])
        }
        let client = iTermFileDescriptorMultiClient(path: "/nonexistent/MultiClientServerPIDTests")
        queue.sync {
            state.serverPID = 12345
            // Closing the connection closes this.
            state.readFD = sockets[0]
            _ = client.perform(NSSelectorFromString("closeWithState:"), with: state)
        }

        queue.sync {
            XCTAssertEqual(state.readFD, -1)
            XCTAssertEqual(state.serverPID, -1, "The pid of a disconnected server is still reported")
        }
    }

    // MARK: - Signaling

    func testSignalGoesToTheServer() throws {
        let server = try spawnSleepingProcess()
        var sent = false
        queue.sync {
            state.serverPID = server
            sent = state.signalServerIfKnown(SIGKILL)
        }

        XCTAssertTrue(sent)
        XCTAssertEqual(statusOfExitedProcess(server).map { $0 & 0x7f }, SIGKILL)
    }

    // A server from an earlier run of iTerm2 is reaped by launchd as soon as it dies, possibly
    // before the client sees its connection close. When quitting kills several sessions on that
    // server, only the first may signal its pid.
    func testKilledServerIsNotSignaledAgain() throws {
        let server = try spawnSleepingProcess()
        var first = false
        var second = true
        queue.sync {
            state.serverPID = server
            first = state.signalServerIfKnown(SIGKILL)
            second = state.signalServerIfKnown(SIGKILL)
        }

        XCTAssertTrue(first)
        XCTAssertFalse(second, "A server that was already killed was signaled again")
        queue.sync {
            XCTAssertEqual(state.serverPID, -1)
        }
    }

    // A signal that doesn't kill the server leaves its pid known.
    func testOtherSignalsKeepTheServerPID() throws {
        let server = try spawnSleepingProcess()
        var sent = false
        queue.sync {
            state.serverPID = server
            sent = state.signalServerIfKnown(SIGCONT)
        }

        XCTAssertTrue(sent)
        queue.sync {
            XCTAssertEqual(state.serverPID, server)
        }
    }

    // A server whose pid was forgotten may have been reaped, and its pid may belong to another
    // process now.
    func testForgottenServerIsNotSignaled() throws {
        let bystander = try spawnSleepingProcess()
        var sent = true
        queue.sync {
            state.serverPID = bystander
            state.forgetServerPID()
            sent = state.signalServerIfKnown(SIGKILL)
        }

        XCTAssertFalse(sent)
        var status: Int32 = 0
        XCTAssertEqual(waitpid(bystander, &status, WNOHANG), 0, "A forgotten server was signaled")
    }

    // Nothing was sent if the server's pid names no process.
    func testSignalToAMissingServerIsNotSent() throws {
        let server = try spawnExitedProcess()
        var status: Int32 = 0
        XCTAssertEqual(waitpid(server, &status, 0), server)
        var sent = true
        queue.sync {
            state.serverPID = server
            sent = state.signalServerIfKnown(0)
        }

        XCTAssertFalse(sent)
    }

    // A pid of 0 would signal every process in iTerm2's process group. Signal 0 only checks
    // whether a signal could be sent, so a failure here harms nothing.
    func testServerWithPIDZeroIsNotSignaled() {
        var sent = true
        queue.sync {
            state.serverPID = 0
            sent = state.signalServerIfKnown(0)
        }

        XCTAssertFalse(sent)
    }

    // MARK: - Helpers

    // Starts a process that exits right away and returns once it has exited, without reaping it.
    private func spawnExitedProcess() throws -> pid_t {
        let pid = try spawn(["/usr/bin/true"])
        var info = siginfo_t()
        XCTAssertEqual(waitid(P_PID, id_t(pid), &info, WEXITED | WNOWAIT), 0)
        return pid
    }

    // Starts a process that exits on its own after a while, so that a test that expects it to be
    // killed fails instead of hanging if it isn't.
    private func spawnSleepingProcess() throws -> pid_t {
        let pid = try spawn(["/bin/sleep", "10"])
        processes.append(pid)
        return pid
    }

    private func spawn(_ arguments: [String]) throws -> pid_t {
        let argv: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) } + [nil]
        defer {
            argv.forEach { free($0) }
        }
        var pid: pid_t = 0
        let result = posix_spawn(&pid, arguments[0], nil, nil, argv, environ)
        guard result == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(result))
        }
        return pid
    }

    // Waits for `pid` to exit, reaps it, and returns its wait status.
    private func statusOfExitedProcess(_ pid: pid_t) -> Int32? {
        var status: Int32 = 0
        guard waitpid(pid, &status, 0) == pid else {
            return nil
        }
        processes.removeAll { $0 == pid }
        return status
    }
}
