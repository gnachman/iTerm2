import Foundation

/// Handles authentication with iTerm2's API server.
enum CookieAuth {
    /// How to ask iTerm2 for a cookie when the environment has none.
    enum Policy {
        /// Run osascript. What every command has always done, so existing scripts see no change.
        case appleScript
        /// Check for consent first and never let prompts pile up. See AgentHookAuth.
        case agentHook
    }

    /// Set by `handle-agent-hook` around its work. A task-local rather than a parameter because the
    /// connection is made several layers down, by whichever sub-command needs it first.
    @TaskLocal static var policy: Policy = .appleScript

    enum Outcome: Equatable {
        /// Connect with these. Both nil means connect without a cookie.
        case credentials(cookie: String?, key: String?)
        /// Connect with the ITERM2_COOKIE and ITERM2_KEY this process inherited. iTerm2 may refuse
        /// them: a cookie iTerm2 issued for single use is spent by the first client that presents
        /// it, and every other process in the session inherits the spent value. Retry with
        /// `ignoringEnvironment` when that happens.
        case environment(cookie: String, key: String?)
        /// `connectIfTrusted` made a connection that iTerm2 accepted.
        case connected
        /// Asking for a cookie failed: connect without one, which iTerm2 accepts only if it allows
        /// all apps to connect. If it refuses, `failure` says why there was no cookie.
        case withoutCookie(failure: String)
    }

    /// Get cookie and key credentials for the WebSocket handshake, or a connection made without
    /// them. Checks environment variables first, unless `ignoringEnvironment`, then asks iTerm2 as
    /// `policy` says. Throws when the policy says not to connect at all.
    ///
    /// - Parameter ignoringEnvironment: skip ITERM2_COOKIE, as after iTerm2 refused it.
    /// - Parameter environment: the variables to read, for tests.
    /// - Parameter localSocketPath: the Unix socket the caller connects to. See
    ///   AgentHookAuth.getCredentials(localSocketPath:connectIfTrusted:) for why this must be a
    ///   local socket.
    /// - Parameter connectIfTrusted: tries a connection without a cookie, which iTerm2 accepts
    ///   when it trusts the program that ran this process (iTerm2's IT2ParentGrants), and returns
    ///   whether it did. Called only when a cookie would otherwise be requested, so not when the
    ///   environment has one (whose key also ties the connection to the script iTerm2 launched)
    ///   unless iTerm2 refused it and the caller is ignoring it; and only when a GrantHint says
    ///   iTerm2 is likely to accept it.
    static func getCredentials(localSocketPath: String,
                               ignoringEnvironment: Bool = false,
                               environment: [String: String] = ProcessInfo.processInfo.environment,
                               connectIfTrusted: @escaping () throws -> Bool) throws -> Outcome {
        // Fast path: cookie from environment
        if !ignoringEnvironment, let cookie = environment["ITERM2_COOKIE"] {
            return .environment(cookie: cookie, key: environment["ITERM2_KEY"])
        }

        switch policy {
        case .appleScript:
            let hint = GrantHint(socketPath: localSocketPath)
            if hint?.shouldTry ?? false, try hint.connectIfTrusted(connectIfTrusted) {
                return .connected
            }
            // Fallback: request a single-use cookie with the Apple Event osascript would send, but
            // sent from this process, so that iTerm2 sees it2 as the sender and lets later it2 run
            // by the same program connect without a cookie (iTerm2's IT2ParentGrants). Like the
            // osascript `is running` guard, it never launches iTerm2.
            guard let target = AgentHookAuth.Target.current() else {
                return .credentials(cookie: nil, key: nil)
            }
            let timeout = AgentHookAuth.appleScriptReplyTimeout
            let reply = AgentHookAuth.requestCookieReportingFailure(target, timeout: timeout)
            if let error = reply.error,
               let failure = failureMessage(error: error, timeout: timeout) {
                return .withoutCookie(failure: failure)
            }
            return .credentials(cookie: reply.cookie, key: reply.key)
        case .agentHook:
            return try AgentHookAuth.getCredentials(localSocketPath: localSocketPath,
                                                    connectIfTrusted: connectIfTrusted)
        }
    }

    /// Why a cookie request that failed with `error` got no cookie, in words that say what to do
    /// about it, or nil for a failure with nothing more useful to say than the refusal itself.
    static func failureMessage(error: OSStatus, timeout: TimeInterval) -> String? {
        switch error {
        case OSStatus(errAEEventNotPermitted):
            return "iTerm2 refused the connection because it2 has no API cookie. macOS didn’t let it2 ask iTerm2 for one, because the app it2 runs in isn’t allowed to control iTerm2. To allow it, turn on iTerm2 under that app in System Settings > Privacy & Security > Automation."
        case OSStatus(errAETimeout):
            return "iTerm2 refused the connection because it2 has no API cookie. iTerm2 didn’t answer the request for one within \(Int(timeout)) seconds. If macOS asked whether to let this app control iTerm2, answer that and try again."
        default:
            return nil
        }
    }

    /// Request a reusable cookie via AppleScript.
    /// Shows an announcement in the originating session and waits for user approval.
    static func requestReusableCookie() -> (cookie: String?, key: String?) {
        return runAppleScript(reusable: true)
    }

    /// Request a single-use cookie via AppleScript (ignoring environment).
    static func requestCookie() -> (cookie: String?, key: String?) {
        return runAppleScript(reusable: false)
    }

    // MARK: - Private

    /// The AppleScript target application for the current process.
    ///
    /// Prefers the advertiser this process actually connected to (see
    /// SocketConnection.chosenAdvertisedRecord) over the inherited IT2_APP_PATH, because the
    /// variable is frozen into a tmux server's environment by whichever tab started it, days and
    /// several builds ago, while the record is published by an iTerm2 attached right now. Asking
    /// the wrong one yields a cookie this instance rejects.
    private static var appTarget: String {
        return appTarget(recordAppPath: SocketConnection.chosenAdvertisedRecord?["app"],
                         inheritedAppPath: ProcessInfo.processInfo.environment["IT2_APP_PATH"])
    }

    /// Pure form of the rule above, so it can be tested without a tmux server or a live socket.
    /// Defaults to "iTerm2", which is correct whenever only one instance is running.
    static func appTarget(recordAppPath: String?, inheritedAppPath: String?) -> String {
        for candidate in [recordAppPath, inheritedAppPath] {
            if let candidate, !candidate.isEmpty {
                return "application \"\(candidate)\""
            }
        }
        return "application \"iTerm2\""
    }

    private static func runAppleScript(reusable: Bool) -> (cookie: String?, key: String?) {
        var params = "request cookie and key for app named \"it2\""
        if reusable {
            params += " reusable true"
            if let sessionId = ProcessInfo.processInfo.environment["ITERM_SESSION_ID"] {
                let escaped = sessionId.replacingOccurrences(of: "\"", with: "\\\"")
                params += " session id \"\(escaped)\""
            }
        }
        // A bare `tell` launches the app when it is not running. it2 runs from hooks that fire as
        // iTerm2 quits (e.g., Claude Code's SessionEnd), and relaunching it then can clobber the
        // saved window state during a logout or restart. When iTerm2 is not running the script
        // returns nothing, which is reported below as a failure to get credentials.
        let target = appTarget
        let script = "if \(target) is running then tell \(target) to \(params)"

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return (nil, nil)
        }

        guard process.terminationStatus == 0 else {
            return (nil, nil)
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let output = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return (nil, nil)
        }

        // Output format: "COOKIE KEY" separated by space
        let parts = output.split(separator: " ", maxSplits: 1)
        guard parts.count == 2 else {
            return (nil, nil)
        }

        return (String(parts[0]), String(parts[1]))
    }
}
