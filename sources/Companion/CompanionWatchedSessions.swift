//
//  CompanionWatchedSessions.swift
//  iTerm2SharedARC
//
//  The sessions a connected companion app is currently streaming. A session
//  being watched from the phone is being seen even when the Mac is not showing
//  it (a workgroup peer hidden behind another peer, say), so things that wait
//  for the user to look at a session, like a Diff member's deferred launch,
//  treat it as visible.
//

import Foundation

@MainActor
enum CompanionWatchedSessions {
    /// Session guid to the number of streams watching it. More than one phone
    /// can watch the same session.
    private static var counts: [String: Int] = [:]

    static func add(_ session: PTYSession) {
        counts[session.guid, default: 0] += 1
    }

    static func remove(guid: String) {
        guard let count = counts[guid] else {
            return
        }
        counts[guid] = count > 1 ? count - 1 : nil
    }

    static func contains(_ session: PTYSession) -> Bool {
        return counts[session.guid] != nil
    }
}
