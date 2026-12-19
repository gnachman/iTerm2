//
//  PTYSession+CloneState.swift
//  iTerm2SharedARC
//

import Foundation

/// Clone Session from the menu: the tokens this session gives its shells and the states they
/// report. See CloneStateRegistry.
extension PTYSession {
    private static var trackingEnabled: Bool {
        iTermPreferences.bool(forKey: kPreferenceKeyTrackShellStateForCloning)
    }

    private var cloneStateRegistry: CloneStateRegistry {
        swiftState.cloneStateRegistry
    }

    /// Keeps the job's session server up to date with the shells' keys and states, so they
    /// survive iTerm2 restarting.
    @objc func setUpCloneState() {
        cloneStateRegistry.didChange = { [weak self] in
            self?.saveCloneState()
        }
    }

    private func saveCloneState() {
        let saved = cloneStateRegistry.savedForm ?? ""
        guard saved != swiftState.savedCloneState else {
            return
        }
        swiftState.savedCloneState = saved
        shell.setCloneState(saved)
    }

    /// Attached to a job that outlived an earlier iTerm2: take back what its server kept.
    @objc func cloneStateDidAttach() {
        guard let saved = shell.restoredCloneState(), !saved.isEmpty else {
            return
        }
        guard Self.trackingEnabled else {
            // Turned off since: forget it there too. The registry is empty, so it has nothing
            // to push.
            shell.setCloneState("")
            return
        }
        swiftState.savedCloneState = saved
        cloneStateRegistry.restore(savedForm: saved)
    }

    /// The token for a shell this session is about to start, or nil if the user hasn't agreed to
    /// track shell state. Replaces any token an earlier shell had.
    @objc func cloneTokenForNewLocalShell() -> String? {
        guard Self.trackingEnabled else {
            cloneStateRegistry.revokeAll()
            return nil
        }
        return cloneStateRegistry.issueToken(for: .local)
    }

    /// The token for the login shell of the SSH Integration connection just made at `depth`.
    @objc func cloneTokenForConnection(depth: Int32) -> String? {
        guard Self.trackingEnabled else {
            cloneStateRegistry.revokeAll()
            return nil
        }
        return cloneStateRegistry.issueToken(for: .connection(depth: depth))
    }

    /// A report from the session's own shell (depth -1) or from the login shell of the SSH
    /// Integration connection at `depth`. The payload holds a token, a key and exported
    /// variables, so it is never logged.
    @objc func handleCloneStateReport(_ payload: String, connectionDepth depth: Int32) {
        guard Self.trackingEnabled else {
            // Turned off since the shell started. Its reports are discarded.
            cloneStateRegistry.revokeAll()
            return
        }
        let issuer: CloneStateRegistry.Issuer = depth < 0 ? .local : .connection(depth: depth)
        let outcome = cloneStateRegistry.handleReport(payload, from: issuer)
        switch outcome {
        case .registered, .updated:
            DLog("Clone state report from \(issuer): \(outcome)")
        case .rejected(let reason):
            DLog("Discard clone state report from \(issuer): \(reason)")
        case .disabled:
            RLog("Two shells registered with \(issuer)'s token. Clone Session is off for it.")
        }
    }

    /// A command was run at a prompt, so the shell that showed it has started: no one may
    /// register with its token any more. The shell's own report comes at its first prompt, and
    /// some prompts are marked before it: fish 4 marks its own before running the prompt
    /// function, and powerlevel10k's instant prompt draws one before .zshrc finishes. Only
    /// shells still starting have unused tokens, and a session runs one shell's commands at a
    /// time.
    @objc func cloneStateCommandDidStart() {
        cloneStateRegistry.expireUnusedTokens()
    }

    /// The session started a program that isn't a shell that reports.
    @objc func cloneStateLocalShellDidEnd() {
        cloneStateRegistry.discard(.local)
    }

    /// The SSH Integration connection at `depth` ended, and any nested in it.
    @objc func cloneStateConnectionDidEnd(depth: Int32) {
        cloneStateRegistry.discardConnections(atOrDeeperThan: depth)
    }

    /// What Clone Session from the menu gives a clone: the state the shell in front last reported,
    /// and whether that shell is over SSH Integration. Nil if it hasn't reported.
    func cloneSourceForMenu() -> (state: String, remote: Bool)? {
        return cloneSource(innermostConnectionDepth: conductor?.depth)
    }

    /// The state to clone when the innermost SSH Integration connection is at `depth`, or nil
    /// for none. Over a connection it's only that connection's login shell's: the local shell's
    /// describes another host.
    func cloneSource(innermostConnectionDepth depth: Int32?) -> (state: String, remote: Bool)? {
        return reportedCloneState(connectionDepth: depth).map { ($0, depth != nil) }
    }

    /// The latest state the shell now in front reported, encoded for ITERM2_CLONE_STATE: the
    /// login shell of the innermost SSH Integration connection, or else the session's own.
    func reportedCloneState(connectionDepth depth: Int32?) -> String? {
        guard Self.trackingEnabled else {
            return nil
        }
        return cloneStateRegistry.state(for: depth.map { .connection(depth: $0) } ?? .local)
    }
}
