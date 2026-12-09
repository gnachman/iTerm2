//
//  CursorJumpTrace.swift
//  iTerm2
//
//  Temporary instrumentation for issue 13275 (cursor jumps backward and forward while zsh
//  rewrites the command line for syntax highlighting). Not for committing.
//
//  Every message goes to the retrospective log with RLog, and only within a short window after a
//  keystroke, so a flood of output never pays for it. Each message starts with "CJT" and the time
//  since the last keystroke in microseconds, so the events for one keystroke can be lined up:
//  key, tokens added, execution passes, joins, syncs, and frames.
//

import Foundation

@objc(iTermCursorJumpTrace)
final class CursorJumpTrace: NSObject {
    // How long after a keystroke to log.
    private static let windowNanoseconds = UInt64(250_000_000)
    // Uptime of the last keystroke in nanoseconds, or 0 if none.
    private static let lastKey = iTermAtomicInt64Create()
    // Counts keystrokes so messages for one keystroke share an id.
    private static let keyCount = iTermAtomicInt64Create()

    private static func now() -> UInt64 {
        return clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    }

    // Main queue, when a key is accepted.
    @objc static func keyDown() {
        iTermAtomicInt64Set(lastKey, Int64(now()))
        let n = iTermAtomicInt64Add(keyCount, 1)
        RLog("CJT +0 key#\(n)")
    }

    // Any queue. Cheap: one atomic read and a clock read.
    @objc static var active: Bool {
        let key = UInt64(iTermAtomicInt64Get(lastKey))
        return key != 0 && now() &- key < windowNanoseconds
    }

    // Any queue. Call only when `active` is true.
    @objc static func log(_ message: String) {
        let key = UInt64(iTermAtomicInt64Get(lastKey))
        let micros = (now() &- key) / 1000
        let n = iTermAtomicInt64Get(keyCount)
        let queue = Thread.isMainThread ? "main" : String(cString: __dispatch_queue_get_label(nil))
        RLog("CJT +\(micros)us key#\(n) [\(queue)] \(message)")
    }

    // Return addresses of the caller's stack, for symbolicating with atos against this build's
    // dSYM. Much cheaper than symbols.
    @objc static func returnAddresses() -> String {
        return Thread.callStackReturnAddresses.prefix(12).map {
            String(format: "0x%llx", $0.uint64Value)
        }.joined(separator: " ")
    }
}
