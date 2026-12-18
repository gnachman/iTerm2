//
//  AITips.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 12/9/26.
//

import Foundation

// Keeps tips of the day about AI from showing while AI features are disallowed. Issue 13278.
@objc(iTermAITips)
final class AITips: NSObject {
    // Keys in +[iTermTipData allTips].
    static let identifiers: Set<String> = [
        "0085",  // AI Command Writing
        "0086",  // Codecierge Tool
        "0117",  // AI Chat
        "0127",  // Claude Code Integration
        "0142"   // AI Providers
    ]

    /// `keys` in order, without the AI tips unless `allowed`.
    @objc(tipKeysFromKeys:aiAllowed:)
    static func tipKeys(from keys: [String], aiAllowed: Bool) -> [String] {
        return aiAllowed ? keys : keys.filter { !identifiers.contains($0) }
    }

    /// The last of `keys`, which are sorted, that comes before `key`. `key` needn't be one of them:
    /// an AI tip can be showing when AI is disallowed.
    @objc(tipKeyBefore:inKeys:)
    static func tipKey(before key: String, in keys: [String]) -> String? {
        return keys.last { $0 < key }
    }

    /// The last of `seen` that is in `available`. Only the last element of the saved list of seen
    /// tips is sure to be the most recent, but any tip that may be shown beats showing none.
    @objc(lastSeenTipKeyInKeys:availableKeys:)
    static func lastSeenTipKey(in seen: [String], available: [String]) -> String? {
        return seen.last { available.contains($0) }
    }
}
