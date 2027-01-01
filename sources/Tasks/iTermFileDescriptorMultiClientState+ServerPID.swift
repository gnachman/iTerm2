//
//  iTermFileDescriptorMultiClientState+ServerPID.swift
//  iTerm2SharedARC
//

import Foundation

// Once the session server has exited and been reaped, the system may give its pid to an
// unrelated process. So the server's pid is forgotten when it is reaped, killed, or its
// connection closes, and it is checked and signaled only on the state's queue. A server this
// process launched is reaped on that queue too, so its freed pid is never signaled. A server
// from an earlier run is reaped by launchd, so for it this only narrows the window.
extension iTermFileDescriptorMultiClientState {
    // Call when the server says what its pid is. Call on the state's queue. A server that dies
    // right after it answers can be reaped before the answer is read, and then its pid is free.
    @objc(serverDidIdentifyAsPID:)
    func serverDidIdentify(asPID pid: pid_t) {
        guard pid != reapedServerPID else {
            RLog("Server \(pid) was reaped before its handshake was read")
            return
        }
        serverPID = pid
    }

    // Call when the connection to the server is gone. The server may already have exited.
    @objc func forgetServerPID() {
        serverPID = -1
    }

    // Sends `signo` to the server unless its pid is unknown or forgotten. Returns whether the
    // signal was sent. Call on the state's queue. A server that was sent SIGKILL is gone, so its pid
    // is forgotten.
    @objc(signalServerIfKnown:)
    @discardableResult
    func signalServerIfKnown(_ signo: Int32) -> Bool {
        let pid = serverPID
        // kill(0, signo) would signal iTerm2's own process group.
        guard pid > 0 else {
            return false
        }
        DLog("Send signal \(signo) to server \(pid)")
        guard kill(pid, signo) == 0 else {
            DLog("Signal \(signo) to server \(pid) failed: \(String(cString: strerror(errno)))")
            return false
        }
        if signo == SIGKILL {
            forgetServerPID()
        }
        return true
    }

    // Reaps a server that this process launched and that has exited, and forgets its pid in
    // `state`, which is nil if the state has gone away. Call on the state's queue. Returns what
    // waitpid returns and stores the wait status in `status`.
    @objc(reapExitedServerWithPID:state:status:)
    static func reapExitedServer(pid: pid_t,
                                 state: iTermFileDescriptorMultiClientState?,
                                 status: UnsafeMutablePointer<Int32>) -> pid_t {
        // A server that exited earlier may be reaped after a newer one was found. Keep the
        // newer one's pid.
        if let state {
            state.reapedServerPID = pid
            if state.serverPID == pid {
                state.forgetServerPID()
            }
        }
        return waitpid(pid, status, WNOHANG)
    }
}
