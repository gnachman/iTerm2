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
}

struct SystemSSHClientProcessInspector: SSHClientProcessInspecting {
    func arguments(of pid: pid_t) -> [String]? {
        return iTermLSOF.commandLineArguments(forProcess: pid, execName: nil)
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

    private static func isSSHClient(arguments args: [String]) -> Bool {
        if let first = args.first, (first as NSString).lastPathComponent == "ssh" {
            return true
        }
        return args.contains { ($0 as NSString).lastPathComponent == it2sshName }
    }
}
