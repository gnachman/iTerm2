//
//  iTermMinimumSubsequenceMatcher.swift
//  iTerm2
//
//  Created by George Nachman on 4/19/15.
//

import Foundation

/// Finds the letters of a query, in order, in a document, preferring a short
/// stretch of the document that holds them (the search can stop at a match
/// with one gap before reaching a shorter one). The query is lowercased and
/// the document is not. Offsets are in UTF-16 code units.
@objc(iTermMinimumSubsequenceMatcher)
class iTermMinimumSubsequenceMatcher: NSObject {
    /// The query as it was given, before lowercasing.
    @objc let query: String?

    /// The UTF-16 code units of the lowercased query.
    private let queryChars: [unichar]

    /// For each letter of the query, the sorted offsets in the current
    /// document where that letter occurs. Letters that repeat in the query
    /// share one list.
    private var postingLists = [unichar: [Int]]()

    /// One entry per letter of the query: the position, within that letter's
    /// posting list, of the occurrence currently chosen for it.
    private var indexes = [Int]()

    @objc(initWithQuery:)
    init(query: String?) {
        self.query = query
        if let query {
            // NSString lowercases a capital sigma at the end of a word to the
            // final form, which String.lowercased() does not.
            queryChars = Array((query as NSString).lowercased.utf16)
        } else {
            queryChars = []
        }
        super.init()
    }

    @objc
    override convenience init() {
        self.init(query: nil)
    }

    /// Returns the offsets in `document` of the query's letters, or nil when
    /// the query is empty or its letters do not all occur in order.
    @objc(indexSetForDocument:)
    func indexSet(forDocument document: String?) -> IndexSet? {
        postingLists = makePostingLists(for: document) ?? [:]
        if postingLists.isEmpty {
            return nil
        }
        guard let initial = initialIndexes() else {
            indexes = []
            return nil
        }
        indexes = initial
        let best = bestIndexes()
        return IndexSet(zip(queryChars, best).map { char, index in
            postingLists[char, default: []][index]
        })
    }
}

private extension iTermMinimumSubsequenceMatcher {
    /// Maps each letter of the query to the offsets where it occurs in
    /// `document`. Returns nil when some letter of the query does not occur.
    func makePostingLists(for document: String?) -> [unichar: [Int]]? {
        var lists = [unichar: [Int]]()
        for char in queryChars {
            lists[char] = []
        }
        if let document {
            for (offset, char) in document.utf16.enumerated() {
                lists[char]?.append(offset)
            }
        }
        if queryChars.contains(where: { lists[$0, default: []].isEmpty }) {
            return nil
        }
        return lists
    }

    /// Chooses, for each letter of the query in turn, its earliest occurrence
    /// after the occurrence chosen for the letter before it. Returns nil when
    /// the document runs out of occurrences.
    func initialIndexes() -> [Int]? {
        var largestOffsetSoFar = -1
        var result = [Int]()
        for char in queryChars {
            let postingList = postingLists[char, default: []]
            guard let index = postingList.firstIndex(where: { $0 > largestOffsetSoFar }) else {
                return nil
            }
            largestOffsetSoFar = postingList[index]
            result.append(index)
        }
        return result
    }

    /// Moves the first letter to its next occurrence, then moves each later
    /// letter forward as far as it must go to stay after the letter before
    /// it, stopping at the first letter that does not need to move. Returns
    /// false when some letter has no later occurrence, which ends the search.
    func advanceIndexes() -> Bool {
        var previousOffset: Int?
        for (i, char) in queryChars.enumerated() {
            let postingList = postingLists[char, default: []]
            let originalIndex = indexes[i]
            // The first letter must move past its own current occurrence.
            let bound = previousOffset ?? postingList[originalIndex]
            guard let index = postingList[originalIndex...].firstIndex(where: { $0 > bound }) else {
                return false
            }
            if index == originalIndex {
                break
            }
            indexes[i] = index
            previousOffset = postingList[index]
        }
        return true
    }

    /// The distance from the offset chosen for the query's first letter to the
    /// offset chosen for its last letter.
    func currentSpan() -> Int {
        let start = postingLists[queryChars[0], default: []][indexes[0]]
        let end = postingLists[queryChars[queryChars.count - 1], default: []][indexes[indexes.count - 1]]
        return end - start
    }

    /// Walks through the candidate matches and returns the indexes of the one
    /// with the smallest span, keeping the earliest of equal spans.
    func bestIndexes() -> [Int] {
        var bestSpan = Int.max
        var best = [Int]()
        while true {
            let span = currentSpan()
            if span < bestSpan {
                bestSpan = span
                best = indexes
            }
            // The search stops once the span equals the number of letters in
            // the query, which is a match with one gap. A contiguous match
            // later in the document is therefore never found;
            // docs/swift-migration/bugs/2-wrong-behavior-open-quickly-subsequence-match-stops-at-a-one-gap-window.md
            // records this.
            if span == queryChars.count {
                break
            }
            if !advanceIndexes() {
                break
            }
        }
        return best
    }
}
