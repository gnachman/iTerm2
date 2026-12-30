//
//  GlobalSearchResultBudget.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 12/29/26.
//

import Foundation

// Limits how many matches Find Globally keeps for each session. Every match holds a snippet and
// a pair of resilient coordinates, so a broad query over a large scrollback could otherwise keep
// hundreds of thousands of them alive.
@objc(iTermGlobalSearchResultBudget)
class GlobalSearchResultBudget: NSObject {
    @objc static let defaultLimitPerSession = 10_000

    @objc let limitPerSession: Int
    private var counts = [String: Int]()
    private var truncated = Set<String>()

    @objc(initWithLimitPerSession:)
    init(limitPerSession: Int) {
        it_assert(limitPerSession > 0, "Limit must be positive")
        self.limitPerSession = limitPerSession
        super.init()
    }

    // The most results a cursor should produce for the session on its next turn. It is one more
    // than the session has room for, so that a cursor that finds that many reveals that the
    // session has more matches than it keeps. Zero once the session is truncated.
    @objc(maxResultsToProduceForSessionGUID:)
    func maxResultsToProduce(sessionGUID: String) -> Int {
        if truncated.contains(sessionGUID) {
            return 0
        }
        return remaining(sessionGUID: sessionGUID) + 1
    }

    // Returns the leading results that fit within the session's limit and counts them. When some
    // do not fit, the session becomes truncated and admits nothing more. A fold group that does
    // not fit is cut down to fill the room left, so a truncated session always shows the limit.
    @objc(admitResults:forSessionGUID:)
    func admit(_ results: [iTermGlobalSearchResultProtocol],
               sessionGUID: String) -> [iTermGlobalSearchResultProtocol] {
        if truncated.contains(sessionGUID) {
            return []
        }
        var room = remaining(sessionGUID: sessionGUID)
        var admitted = [iTermGlobalSearchResultProtocol]()
        for result in results {
            let cost = Self.cost(of: result)
            if cost > room {
                if room > 0, let group = result as? iTermGlobalSearchFoldGroup {
                    admitted.append(group.prefix(room))
                    room = 0
                }
                DLog("Global search truncated session \(sessionGUID) at \(limitPerSession - room) matches")
                truncated.insert(sessionGUID)
                break
            }
            room -= cost
            admitted.append(result)
        }
        counts[sessionGUID] = limitPerSession - room
        return admitted
    }

    // True once the session has had matches dropped. Its search can stop.
    @objc(isTruncatedForSessionGUID:)
    func isTruncated(sessionGUID: String) -> Bool {
        return truncated.contains(sessionGUID)
    }

    private func remaining(sessionGUID: String) -> Int {
        return limitPerSession - counts[sessionGUID, default: 0]
    }

    // A fold group appears as one row but holds a match for each of its results.
    private static func cost(of result: iTermGlobalSearchResultProtocol) -> Int {
        if let group = result as? iTermGlobalSearchFoldGroup {
            return max(1, group.results.count)
        }
        return 1
    }
}
