//
//  EldestChildProcessFinder.swift
//  iTerm2SharedARC
//
//  Finds the child of a process that started first. A session's root is normally
//  /usr/bin/login, whose directory can't be read, so its eldest child (the login shell) stands
//  in for it. This asks the kernel about the parent's children one at a time instead of reading
//  the whole process table, which can stall for minutes while each child still answers
//  (issue 13326).
//

import Foundation

struct EldestChildProcessInfo {
    var parent: pid_t
    var startSeconds: UInt64
    var startMicroseconds: UInt64
}

protocol EldestChildProcessInspecting {
    // Returns [] if unknown.
    func childPIDs(of pid: pid_t) -> [pid_t]
    // Nil if the process can't be inspected, such as after it exited.
    func info(of pid: pid_t) -> EldestChildProcessInfo?
}

struct SystemEldestChildProcessInspector: EldestChildProcessInspecting {
    func childPIDs(of pid: pid_t) -> [pid_t] {
        var capacity = 64
        // More children can start between reads, so grow the buffer while it comes back full.
        while capacity <= 65536 {
            var buffer = [pid_t](repeating: 0, count: capacity)
            let count = buffer.withUnsafeMutableBytes { pointer in
                proc_listchildpids(pid, pointer.baseAddress, Int32(pointer.count))
            }
            guard count > 0 else {
                return []
            }
            if Int(count) < capacity {
                return Array(buffer.prefix(Int(count)))
            }
            capacity *= 2
        }
        DLog("Too many children of \(pid) to list")
        return []
    }

    func info(of pid: pid_t) -> EldestChildProcessInfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else {
            return nil
        }
        return EldestChildProcessInfo(parent: pid_t(bitPattern: info.pbi_ppid),
                                      startSeconds: info.pbi_start_tvsec,
                                      startMicroseconds: info.pbi_start_tvusec)
    }
}

@objc(iTermEldestChildProcessFinder)
final class EldestChildProcessFinder: NSObject {
    private let inspector: EldestChildProcessInspecting

    @objc(sharedInstance) static let shared = EldestChildProcessFinder(inspector: SystemEldestChildProcessInspector())

    init(inspector: EldestChildProcessInspecting) {
        self.inspector = inspector
    }

    // The child of parent that started first, or -1 if it has none that can be inspected.
    @objc(eldestChildOf:)
    func eldestChild(of parent: pid_t) -> pid_t {
        let candidates = inspector.childPIDs(of: parent).compactMap { pid -> (pid_t, EldestChildProcessInfo)? in
            // Between listing and inspecting, a child may have exited and its pid been reused.
            guard let info = inspector.info(of: pid), info.parent == parent else {
                return nil
            }
            return (pid, info)
        }
        guard let eldest = candidates.min(by: { lhs, rhs in
            (lhs.1.startSeconds, lhs.1.startMicroseconds) < (rhs.1.startSeconds, rhs.1.startMicroseconds)
        }) else {
            DLog("No inspectable child of \(parent)")
            return -1
        }
        return eldest.0
    }
}
