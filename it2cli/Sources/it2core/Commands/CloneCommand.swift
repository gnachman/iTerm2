import ArgumentParser
import Foundation
#if canImport(ProtobufRuntime)
import ProtobufRuntime  // standalone SwiftPM build; in-app the types come via the bridging header
#endif

// MARK: - clone

/// Where `it2 clone` puts the new session.
enum ClonePlacement: String, EnumerableFlag {
    case tab
    case window
    case splitVertical
    case splitHorizontal

    static func name(for value: ClonePlacement) -> NameSpecification {
        return .long
    }

    static func help(for value: ClonePlacement) -> ArgumentHelp? {
        switch value {
        case .tab:
            return "Open it in a new tab (the default)."
        case .window:
            return "Open it in a new window."
        case .splitVertical:
            return "Split this pane vertically."
        case .splitHorizontal:
            return "Split this pane horizontally."
        }
    }

    /// The placement's name in `iterm2.clone_session`.
    var functionArgument: String {
        switch self {
        case .tab:
            return "tab"
        case .window:
            return "window"
        case .splitVertical:
            return "vertical"
        case .splitHorizontal:
            return "horizontal"
        }
    }
}

/// Open a new session that starts where this shell is: same profile, same host, same directory,
/// same exported environment, and the same Python virtual environment.
///
/// The shell's state goes to the new shell in one environment variable, ITERM2_CLONE_STATE,
/// which Shell Integration there loads and unsets; nothing is written to disk. Over SSH
/// Integration the remote it2 gathers the state and passes it with --state.
struct Clone: ParsableCommand, IT2Runnable {
    static let configuration = CommandConfiguration(
        commandName: "clone",
        abstract: "Open a new session in this shell’s directory and environment.",
        discussion: "The new shell needs Shell Integration in zsh or bash to pick up the directory and environment."
    )

    @Flag(exclusivity: .exclusive)
    var placement: ClonePlacement = .tab

    @Option(help: .hidden)
    var state: String?

    @Option(help: .hidden)
    var directory: String?

    func run(_ ctx: IT2Context) throws {
        let client = try ctx.makeClient()
        defer { client.disconnect() }

        guard let sessionID = client.callerSessionID() else {
            throw IT2Error.targetNotFound("it2 clone must run in an iTerm2 session.")
        }
        let encoded: String
        let cwd: String
        if ctx.isRemote {
            // Gathered on the remote host by its it2, which also says where it ran.
            guard let state, let directory else {
                throw IT2Error.apiError("This host’s it2 is too old for clone. Reconnect to update it.")
            }
            encoded = state
            cwd = directory
        } else {
            cwd = FileManager.default.currentDirectoryPath
            encoded = CloneState.encode(directory: cwd, environment: ctx.environment)
        }
        guard encoded.utf8.count <= CloneState.maximumLength else {
            throw IT2Error.apiError("This shell’s environment is too big to clone.")
        }
        // The state first: nothing before it can look like its name to the redaction in iTerm2's
        // Script Console.
        _ = try client.invoke("iterm2.clone_session(state: \(jsonString(encoded)), session_id: \(jsonString(sessionID)), placement: \(jsonString(placement.functionArgument)), directory: \(jsonString(cwd)), remote: \(ctx.isRemote ? "true" : "false"))",
                              failure: "Clone failed")
    }
}

/// The value of ITERM2_CLONE_STATE: single-quoted shell words, which zsh and bash both read
/// the same way, the first the directory and the rest NAME=VALUE for each exported variable.
/// The new shell decides which variables to take. The remote it2 (it2.py) writes the same
/// format.
enum CloneState {
    /// Linux limits one environment variable, name included, to 128 KiB, and iTerm2 encodes the
    /// state in base64, which makes it a third longer.
    static let maximumLength = 90 * 1024

    static func encode(directory: String, environment: [String: String]) -> String {
        var words = [quote(directory)]
        // A clone's own state, left unloaded by a shell without Shell Integration, isn't taken:
        // it would nest in this one.
        for (name, value) in environment.sorted(by: { $0.key < $1.key })
            where !name.contains("=") && name != "ITERM2_CLONE_STATE" {
            words.append(quote(name + "=" + value))
        }
        return words.joined(separator: " ")
    }

    static func quote(_ string: String) -> String {
        return "'" + string.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

}
