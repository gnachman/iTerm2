//
//  SmartMatch.swift
//  iTerm
//
//  Created by George Nachman on 12/26/13.
//
//

import Foundation

// One candidate found by smart selection: the rule whose regex matched, the
// match's score, its extent (x as a column, y as an absolute line number),
// and the regex capture components.
@objc(SmartMatch)
class SmartMatch: NSObject {
    @objc var score: Double = 0
    @objc var startX: Int32 = 0
    @objc var absStartY: Int64 = 0
    @objc var endX: Int32 = 0
    @objc var absEndY: Int64 = 0

    // The rule and the components are kept as the objects given, without a
    // copy, so a mutable collection stays shared with whoever set it.
    @objc var rule: NSDictionary?
    // Regex match components. 0 is the full match, 1 and up are capture groups.
    @objc var components: NSArray?

    // Orders matches by ascending score. A nil match counts as a score of zero.
    @objc(compare:)
    func compare(_ other: SmartMatch?) -> ComparisonResult {
        let otherScore = other?.score ?? 0
        if score < otherScore {
            return .orderedAscending
        }
        if score > otherScore {
            return .orderedDescending
        }
        return .orderedSame
    }
}
