//
//  SSHClientProcessLocator.swift
//  iTerm2SharedARC
//
//  Finds out whether a session's job still runs an it2ssh or ssh client, such as after
//  iTerm2 restarted and reattached to it (F-786).
//

import Foundation

protocol SSHClientProcessInspecting {
    func arguments(of pid: pid_t) -> [String]?
    // Returns [] if unknown.
    func childPIDs(of pid: pid_t) -> [pid_t]
    // The arguments exactly as the process received them, each one whole and unescaped.
    func rawArguments(of pid: pid_t) -> [String]?
}

extension SSHClientProcessInspecting {
    func rawArguments(of pid: pid_t) -> [String]? {
        return arguments(of: pid)
    }
}

struct SystemSSHClientProcessInspector: SSHClientProcessInspecting {
    func arguments(of pid: pid_t) -> [String]? {
        return iTermLSOF.commandLineArguments(forProcess: pid, execName: nil)
    }

    func rawArguments(of pid: pid_t) -> [String]? {
        return iTermLSOF.rawCommandLineArguments(forProcess: pid, execName: nil)
    }

    func childPIDs(of pid: pid_t) -> [pid_t] {
        var buffer = [pid_t](repeating: 0, count: 256)
        let count = buffer.withUnsafeMutableBytes { pointer in
            proc_listchildpids(pid, pointer.baseAddress, Int32(pointer.count))
        }
        // A full buffer may have dropped some children.
        guard count > 0, Int(count) < buffer.count else {
            return []
        }
        return Array(buffer.prefix(Int(count)))
    }
}

@objc(iTermSSHClientProcessLocator)
final class SSHClientProcessLocator: NSObject {
    private static let it2sshName = "it2ssh"
    // A login shell under login, it2ssh under the shell, and ssh under it2ssh, with room for a
    // wrapper or two. An SSH profile's session runs it2ssh itself, as the root.
    private static let maximumDepth = 6
    private let inspector: SSHClientProcessInspecting

    @objc(sharedInstance) static let shared = SSHClientProcessLocator(inspector: SystemSSHClientProcessInspector())

    init(inspector: SSHClientProcessInspecting) {
        self.inspector = inspector
    }

    // Whether an it2ssh or ssh client runs under `root`, such as a session's job after
    // iTerm2 restarted. Reattaching to the job proves only that its shell survived (F-786).
    @objc(hasSSHClientAmongDescendantsOf:)
    func hasSSHClient(amongDescendantsOf root: pid_t) -> Bool {
        var found = false
        visitSSHClients(amongDescendantsOf: root) { _ in
            found = true
            return false
        }
        return found
    }

    // The it2ssh connections at or under `root`: each it2ssh and the ssh clients under it, the
    // deepest first so that ssh restores the terminal before the shell that ran it2ssh gets it
    // back. An ssh not run by it2ssh, such as for scp or git, is left alone, as is anything that
    // merely has it2ssh among its arguments.
    @objc(it2sshConnectionPIDsAmongDescendantsOf:)
    func it2sshConnectionPIDs(amongDescendantsOf root: pid_t) -> [pid_t] {
        guard root > 0 else {
            return []
        }
        var pids = [pid_t]()
        // Each level holds processes and whether an it2ssh is among their ancestors (or is them).
        var frontier: [(pid: pid_t, underIt2ssh: Bool)] = [(root, false)]
        var visited = Set<pid_t>()
        for _ in 0...Self.maximumDepth {
            var next = [(pid: pid_t, underIt2ssh: Bool)]()
            for (pid, inheritedUnderIt2ssh) in frontier where !visited.contains(pid) {
                visited.insert(pid)
                let args = inspector.arguments(of: pid) ?? []
                let underIt2ssh = inheritedUnderIt2ssh || Self.isIt2sshScript(arguments: args)
                if underIt2ssh && (Self.isIt2sshScript(arguments: args) || Self.isSSH(arguments: args)) {
                    pids.append(pid)
                }
                next.append(contentsOf: inspector.childPIDs(of: pid).map { ($0, underIt2ssh) })
            }
            frontier = next
        }
        return pids.reversed()
    }

    // Calls `visit` with each it2ssh or ssh client at or under `root` until it returns false.
    private func visitSSHClients(amongDescendantsOf root: pid_t, visit: (pid_t) -> Bool) {
        guard root > 0 else {
            return
        }
        var frontier = [root]
        var visited = Set<pid_t>()
        for _ in 0...Self.maximumDepth {
            var next = [pid_t]()
            for pid in frontier where !visited.contains(pid) {
                visited.insert(pid)
                if let args = inspector.arguments(of: pid),
                   Self.isSSHClient(arguments: args),
                   !visit(pid) {
                    return
                }
                next.append(contentsOf: inspector.childPIDs(of: pid))
            }
            frontier = next
        }
    }

    private static func isSSH(arguments args: [String]) -> Bool {
        guard let first = args.first else {
            return false
        }
        return (first as NSString).lastPathComponent == "ssh"
    }

    // it2ssh is a bash script, so it runs as `bash /path/to/it2ssh …`, or as itself.
    private static func isIt2sshScript(arguments args: [String]) -> Bool {
        let names = args.prefix(2).map { ($0 as NSString).lastPathComponent }
        if names.first == it2sshName {
            return true
        }
        return names.count == 2 && ["bash", "sh"].contains(names[0]) && names[1] == it2sshName
    }

    /// A plain ssh client (not it2ssh's) under `root`.
    struct PlainSSHClient: Equatable {
        /// ssh's arguments, its own name first.
        var arguments: [String]
        /// Whether a shell started it, as opposed to the session running ssh itself (a profile
        /// whose command is ssh), which Session > Duplicate Session would run again.
        var startedByShell: Bool
    }

    /// The plain ssh login closest to `root` among its descendants, or nil if there is none. Any
    /// ssh under it2ssh (SSH Integration) is passed over.
    func plainSSHClient(amongDescendantsOf root: pid_t) -> PlainSSHClient? {
        guard root > 0 else {
            return nil
        }
        let maximumDepth = 6
        // Each pid with whether a shell is among it and its ancestors below `root`.
        var frontier = [(pid: root, underShell: false)]
        var visited = Set<pid_t>()
        for _ in 0...maximumDepth {
            var next = [(pid: pid_t, underShell: Bool)]()
            for (pid, ancestorIsShell) in frontier where !visited.contains(pid) {
                visited.insert(pid)
                guard let args = inspector.rawArguments(of: pid) else {
                    next += inspector.childPIDs(of: pid).map { ($0, ancestorIsShell) }
                    continue
                }
                if args.contains(where: { ($0 as NSString).lastPathComponent == Self.it2sshName }) {
                    // SSH Integration's connection, not a plain one.
                    continue
                }
                if let first = args.first, (first as NSString).lastPathComponent == "ssh" {
                    if Self.isInteractiveSSH(arguments: args) {
                        return PlainSSHClient(arguments: args, startedByShell: ancestorIsShell)
                    }
                    // A tunnel, a git fetch, a ProxyCommand hop: not how the user got to the host.
                    continue
                }
                let underShell = ancestorIsShell || Self.isInteractiveShell(arguments: args)
                next += inspector.childPIDs(of: pid).map { ($0, underShell) }
            }
            frontier = next
        }
        return nil
    }

    /// Whether a process with these arguments is a shell you type commands into, as opposed to
    /// one running a command or script (`sh -c`, or a profile's command run in the login shell),
    /// which reruns that command when the session is duplicated.
    private static func isInteractiveShell(arguments args: [String]) -> Bool {
        guard let argv = shellArguments(args) else {
            return false
        }
        return iTermLSOF.processNameIsAShell(argv[0]) && !iTermLSOF.shellArgumentsRunScriptOrCommand(argv)
    }

    /// A shell's arguments, its own name first. xonsh runs as a script or module of python, whose
    /// macOS framework build is named Python.
    private static func shellArguments(_ args: [String]) -> [String]? {
        guard let first = args.first else {
            return nil
        }
        guard (first as NSString).lastPathComponent.lowercased().hasPrefix("python") else {
            return args
        }
        var i = 1
        while i < args.count {
            switch args[i] {
            case "-m":
                return i + 1 < args.count && args[i + 1] == "xonsh" ? ["xonsh"] + args[(i + 2)...] : nil
            case "-W", "-X":
                i += 2
            case "--":
                return i + 1 < args.count && (args[i + 1] as NSString).lastPathComponent == "xonsh" ? Array(args[(i + 1)...]) : nil
            case "-c", "-":
                return nil
            case let word where word.hasPrefix("-"):
                i += 1
            case let script:
                return (script as NSString).lastPathComponent == "xonsh" ? Array(args[i...]) : nil
            }
        }
        return nil
    }

    /// ssh's options that take a value, from its usage.
    private static let sshOptionsWithValues = Set("BbcDEeFIiJLlmOoPpQRSWw")
    /// Options of ssh that don't give a login: no command (-N), going to the background (-f),
    /// printing the configuration (-G), a ProxyCommand-style relay (-W), a command to a control
    /// master (-O), or a subsystem such as sftp (-s).
    private static let sshNonLoginOptions = Set("NfGWOs")

    /// Whether ssh with these arguments (its own name first) could be a login to the host: it has
    /// a destination and no remote command, unless -t asks for a terminal for that command.
    private static func isInteractiveSSH(arguments args: [String]) -> Bool {
        var destination: String?
        var forcesTTY = false
        var i = 1
        while i < args.count {
            let word = args[i]
            i += 1
            if word == "--", destination == nil, i < args.count {
                // Options end here, so whatever follows the destination is a command.
                return i + 1 == args.count || forcesTTY
            }
            guard word.hasPrefix("-"), word.count > 1 else {
                if destination == nil {
                    // ssh reads more options after the destination.
                    destination = word
                    continue
                }
                // The remote command.
                return forcesTTY
            }
            // getopt: letters until one that takes a value, which takes the rest of the word or
            // the next word.
            for (offset, letter) in word.dropFirst().enumerated() {
                if sshNonLoginOptions.contains(letter) {
                    return false
                }
                if letter == "t" {
                    forcesTTY = true
                }
                if sshOptionsWithValues.contains(letter) {
                    if offset == word.count - 2 {
                        i += 1
                    }
                    break
                }
            }
        }
        return destination != nil
    }

    private static func isSSHClient(arguments args: [String]) -> Bool {
        if let first = args.first, (first as NSString).lastPathComponent == "ssh" {
            return true
        }
        return args.contains { ($0 as NSString).lastPathComponent == it2sshName }
    }
}
