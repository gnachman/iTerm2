//
//  iTermOpenQuicklyMatchScore.swift
//  iTerm2
//
//  Scores for Open Quickly's matches of a query in a name.
//

import Foundation

@objc(iTermOpenQuicklyMatchScore)
final class OpenQuicklyMatchScore: NSObject {
    private override init() {
        super.init()
    }

    /// The score of a match whose first letter is the name's first character.
    /// An unbroken run of letters is the whole name (1) or a prefix of it
    /// (0.9). A match with gaps, such as the initials of the name's words,
    /// scores 0.5 / (gaps + 0.5): 1/3 for one gap and 0.2 for two. That is
    /// below a match of the letters together anywhere in a name (0.5), and
    /// above a match with as many gaps that starts later in a name
    /// (0.5 / (gaps + 1)). Only the tightest match the matcher finds in a
    /// name is scored, so a name's score follows that match.
    @objc(scoreForMatchStartingNameWithGaps:reachesEnd:)
    static func scoreForMatchStartingName(gaps: Int, reachesEnd: Bool) -> Double {
        if gaps == 0 {
            return reachesEnd ? 1 : 0.9
        }
        return 0.5 / (Double(gaps) + 0.5)
    }
}
