//
//  CloneSessionBuiltInFunction.swift
//  iTerm2SharedARC
//

import Foundation

/// `iterm2.clone_session`, which `it2 clone` calls: opens a new session beside the one it ran
/// in, with the same profile and on the same host, whose shell picks up where that one was.
///
/// `it2 clone` gathers the shell's directory and exported environment where the shell runs. The
/// new shell gets them in ITERM2_CLONE_STATE, which its Shell Integration loads and unsets.
/// Nothing is written to disk: the value is kept out of saved window state (see
/// PTYSession.environmentToRemember(_:) and Conductor.transientVarsToSend), the always-on log
/// and the Script Console (redactedInvocation(_:)). Debug logs may hold it, as they may hold
/// anything the terminal sees.
@objc(iTermCloneSessionBuiltInFunction)
class CloneSessionBuiltInFunction: NSObject {
    @objc static let environmentVariable = "ITERM2_CLONE_STATE"
    /// Linux limits one environment variable, name included, to 128 KiB.
    static let maximumEncodedLength = 120 * 1024

    /// The variable's value for `state`: base64 with - and _ for + and /, and no padding. The
    /// state is quoted shell words, but SSH Integration's setenv splits a value at spaces and
    /// quotes + and =, so it goes in letters, digits, - and _ alone. The shells decode it.
    static func environmentValue(for state: String) -> String {
        return Data(state.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static let argSession = "session_id"
    private static let argPlacement = "placement"
    private static let argState = "state"
    private static let argDirectory = "directory"
    private static let argRemote = "remote"

    enum Placement: String {
        case tab
        case window
        case vertical
        case horizontal
        case floating
    }

    private static func error(_ message: String) -> NSError {
        return NSError(domain: "com.iterm2.clone-session",
                       code: 1,
                       userInfo: [NSLocalizedDescriptionKey: message])
    }

    /// `invocation` with the value of a clone_session call's state argument hidden, for the
    /// Script Console, which keeps the calls it has seen. Nil if it doesn't call clone_session.
    static func redactedInvocation(_ invocation: String) -> String? {
        guard invocation.contains("clone_session(") else {
            return nil
        }
        return invocation.replacingOccurrences(of: #"\b\#(argState)\s*:\s*"(?:[^"\\]|\\.)*""#,
                                               with: "\(argState): \"[redacted]\"",
                                               options: .regularExpression)
    }

    @objc(registerBuiltInFunction)
    static func register() {
        let builtInFunction = iTermBuiltInFunction(
            name: "clone_session",
            arguments: [argSession: NSString.self,
                        argPlacement: NSString.self,
                        argState: NSString.self,
                        argDirectory: NSString.self,
                        argRemote: NSNumber.self],
            optionalArguments: Set(),
            defaultValues: [:],
            context: [],
            sideEffectsPlaceholder: "[clone_session]") { parameters, completion in
                guard let placementName = parameters[argPlacement] as? String,
                      let placement = Placement(rawValue: placementName),
                      let state = parameters[argState] as? String,
                      let directory = parameters[argDirectory] as? String,
                      let remote = (parameters[argRemote] as? NSNumber)?.boolValue else {
                    completion(nil, error("Missing or invalid argument"))
                    return
                }
                guard let session = iTermBuiltInFunction.session(for: parameters,
                                                                 key: argSession,
                                                                 errorDomain: "com.iterm2.clone-session",
                                                                 lookup: .inWindow,
                                                                 completion: completion) else {
                    return
                }
                MainActor.assumeIsolated {
                    clone(session,
                          placement: placement,
                          state: state,
                          directory: directory,
                          remote: remote,
                          completion: completion)
                }
            }
        iTermBuiltInFunctions.sharedInstance().register(builtInFunction, namespace: "iterm2")
    }

    @MainActor
    private static func clone(_ session: PTYSession,
                              placement: Placement,
                              state: String,
                              directory: String,
                              remote: Bool,
                              completion: @escaping (Any?, Error?) -> Void) {
        let value = environmentValue(for: state)
        guard value.utf8.count <= maximumEncodedLength else {
            completion(nil, error("This shell’s environment is too big to clone."))
            return
        }
        clone(session,
              placement: placement,
              environmentValue: value,
              directory: directory,
              remote: remote,
              completion: completion)
    }

    /// The SSH Integration connection a clone of `session` would reconnect through, or nil if
    /// it's local or the connection can't make another (as when it has no framer).
    @MainActor
    static func remoteHost(of session: PTYSession) -> WorkgroupRemoteHost? {
        return WorkgroupRemoteHost.forLeader(session) ?? session.workgroupRemoteHost
    }

    /// Opens the clone, given the value for ITERM2_CLONE_STATE, for `it2 clone` and the Clone
    /// Session menu items. `remote` says whether the state came from a shell over SSH Integration,
    /// which must agree with the session.
    @MainActor
    /// `anchor` is the session in the window that the clone goes beside, when that's a stand-in
    /// for `session` (as under Find › Filter, which takes `session` out of its tab).
    static func clone(_ session: PTYSession,
                      beside anchor: PTYSession? = nil,
                      placement: Placement,
                      environmentValue value: String,
                      directory: String,
                      remote: Bool,
                      completion: @escaping (Any?, Error?) -> Void) {
        let anchor = anchor ?? session
        if session.isTmuxClient || session.isTmuxGateway {
            completion(nil, error("it2 clone doesn’t work in a tmux integration window."))
            return
        }
        guard let windowController = iTermController.sharedInstance().terminal(with: anchor),
              let guid = session.profile?[KEY_GUID] as? String,
              let launch = SameProfileLaunch(guid: guid) else {
            completion(nil, error("This session’s window or profile is gone."))
            return
        }
        // Where `it2 clone` ran and where the session is must agree, or the state would go to a
        // shell on a different host from the one it describes. A workgroup peer running as a pane of its
        // leader's connection has no connection of its own, but is on its leader's host.
        let ownHost = WorkgroupRemoteHost.forLeader(session)
        let host = remoteHost(of: session)
        if remote && host == nil && WorkgroupRemoteHost.leaderIsOnRemoteHost(session) {
            completion(nil, error("This session’s SSH connection wasn’t made by it2ssh on this Mac, so it2 clone can’t connect to its host again."))
            return
        }
        if let host, !host.confirmFirstHop(asking: session) {
            completion(nil, error("it2 clone didn’t connect to this session’s host because you didn’t confirm its ssh arguments."))
            return
        }
        if remote != (host != nil) {
            completion(nil, error(remote
                                  ? "This session’s SSH connection isn’t ready, so it2 clone can’t reach its host."
                                  : "This session is on another host. Run it2 clone there."))
            return
        }
        let command: String?
        let environment: [String: String]
        let plan: WorkgroupRemoteHost.LaunchPlan?
        if let host {
            // A new SSH Integration connection to the same host, in the same directory. The
            // variable goes to the shell at the end of the chain of hops.
            let remotePlan = host.launchPlan(remoteCommand: "", directory: directory.isEmpty ? nil : directory)
            plan = remotePlan
            // Shell Integration loads the state, so the new connection loads it as this one did.
            // A workgroup peer's connection goes without it because the peer runs a program, which
            // says nothing about what the user wants for a shell.
            let loadShellIntegration = ownHost == nil ? true : (session.hostConductor?.shouldInjectShellIntegration ?? true)
            command = host.localCommand(for: remotePlan, loadShellIntegration: loadShellIntegration)
            environment = [:]
        } else {
            plan = nil
            command = nil
            environment = [environmentVariable: value]
        }
        let didMakeSession: (PTYSession?) -> Void = { newSession in
            guard let newSession else {
                completion(nil, error("iTerm2 couldn’t open the new session."))
                return
            }
            CloneHint.shared.cloneWasUsed()
            if let plan {
                // Its connection starts after this returns, so this is in time for the hook.
                newSession.setPendingJumpsForNextLaunch(plan.jumps.map { SSHReconnectionInfoObjC($0) },
                                                        environment: [environmentVariable: value])
            }
            launch.sessionDidLaunch(newSession)
            completion(newSession.guid, nil)
        }
        // A local session starts in the directory, so a shell without Shell Integration gets
        // that much, and Shell Integration's cd changes nothing: chpwd hooks stay quiet. It's
        // passed for this launch only, like Duplicate Session's (issue 12981): in the profile it
        // would carry over to panes made from the clone and go stale. Over SSH the last hop
        // starts there instead. A directory that's gone is left to the profile, or the shell would
        // start wherever the session server is.
        var isDirectory: ObjCBool = false
        let startingDirectory: String? = (plan == nil &&
                                          !directory.isEmpty &&
                                          FileManager.default.fileExists(atPath: directory, isDirectory: &isDirectory) &&
                                          isDirectory.boolValue) ? directory : nil
        let profile = launch.profile
        switch placement {
        case .floating:
            guard let tab = windowController.tab(for: anchor),
                  windowController.canInstallNativeFloatingPane(in: tab) else {
                completion(nil, error("A floating pane can’t be added to this tab now."))
                return
            }
            // The session is set up here, as for the other placements, so its pending jumps are in
            // place before its connection's hook can arrive. The completion comes after it
            // launches.
            let newSession = windowController.addFloatingPane(to: tab,
                                                              profile: profile,
                                                              parentSession: session,
                                                              command: command,
                                                              environment: environment,
                                                              directory: startingDirectory,
                                                              completion: { _, ok in
                if !ok {
                    // The pane closes itself.
                    RLog("Clone into a floating pane failed to launch")
                }
            })
            didMakeSession(newSession)
        case .vertical, .horizontal:
            windowController.asyncSplitVertically(placement == .vertical,
                                                  before: false,
                                                  profile: profile,
                                                  targetSession: anchor,
                                                  command: command,
                                                  environment: environment,
                                                  directory: startingDirectory,
                                                  completion: { newSession, ok in
                didMakeSession(ok ? newSession : nil)
            },
                                                  ready: nil)
        case .tab, .window:
            let launcher = iTermSessionLauncher(profile: profile,
                                                windowController: placement == .tab ? windowController : nil)
            var called = false
            launcher.makeSession = { profile, term, didMake in
                term.asyncCreateTab(withProfile: profile,
                                    withCommand: command,
                                    environment: environment,
                                    directory: startingDirectory,
                                    tabIndex: nil,
                                    didMakeSession: { newSession in
                    called = true
                    didMakeSession(newSession)
                    didMake(newSession)
                },
                                    completion: nil)
            }
            launcher.launch { _, ok in
                if !ok && !called {
                    didMakeSession(nil)
                }
            }
        }
    }
}
