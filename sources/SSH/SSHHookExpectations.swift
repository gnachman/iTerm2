//
//  SSHHookExpectations.swift
//  iTerm2SharedARC
//
//  The hooks (DCS 2000p) that a session's conductor.sh may print. A hook makes iTerm2 type
//  commands, and its fields become the connection's identity: what Split Pane and Duplicate
//  Session run to reconnect. Printed text can make a hook, so each SendConductor gets a nonce,
//  and conductor.sh prints it in place of it2ssh's token (ANT-2026-8TEA19M4). The rest of the
//  hook is what iTerm2 sent conductor.sh, echoed back, so it must be unchanged: a server that
//  saw the nonce must not be able to choose the ssh arguments.
//

import Foundation

@objc(iTermSSHHookExpectations)
final class SSHHookExpectations: NSObject {
    // The lines conductor.sh is expected to print after DCS 2000p, oldest first.
    private var expectedLines = [String]()
    // An ssh that never connects never hooks.
    private static let maximumCount = 8

    /// Returns the nonce for conductor.sh to print in its hook. `uniqueID`, `encodedBooleanArgs`,
    /// and `sshArgs` are it2ssh's, as given to conductor.sh, which prints them back.
    @objc(makeNonceForUniqueID:encodedBooleanArgs:sshArgs:)
    func makeNonce(uniqueID: String, encodedBooleanArgs: String, sshArgs: String) -> String {
        return makeNonce(hookArguments: "\(uniqueID) \(encodedBooleanArgs) - \(sshArgs)")
    }

    /// `hookArguments` is what the hook holds after the nonce and a space.
    @objc(makeNonceForHookArguments:)
    func makeNonce(hookArguments: String) -> String {
        let nonce = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        expectedLines.append(nonce + " " + hookArguments)
        if expectedLines.count > Self.maximumCount {
            expectedLines.removeFirst(expectedLines.count - Self.maximumCount)
        }
        return nonce
    }

    /// Whether a hook is one that was expected. `parameters` is the SSH_INIT token's string: the
    /// line conductor.sh printed, a space, and the DCS ID. A hook with a known nonce uses it up
    /// even when the rest differs, so a hook that changed the arguments gets no second try.
    @objc(takeHookWithParameters:)
    func take(hookParameters parameters: String) -> Bool {
        guard let space = parameters.lastIndex(of: " ") else {
            return false
        }
        let line = String(parameters[..<space])
        guard let nonce = line.components(separatedBy: " ").first, !nonce.isEmpty,
              let i = expectedLines.firstIndex(where: { $0.components(separatedBy: " ").first == nonce }) else {
            return false
        }
        let expected = expectedLines.remove(at: i)
        guard expected == line else {
            RLog("An SSH hook repeated a nonce but changed what conductor.sh was sent")
            return false
        }
        return true
    }
}
