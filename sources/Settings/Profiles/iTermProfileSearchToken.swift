//
//  iTermProfileSearchToken.swift
//  iTerm2
//
//  Created by George Nachman on 5/14/15.
//

import Foundation

/// One term of a profile or snippet search query, parsed from a phrase such
/// as `foo`, `-name:^foo$` or `"two words"`, and matched against the words
/// of a name, a tag or another field.
@objc(iTermProfileSearchToken)
class iTermProfileSearchToken: NSObject {
    /// The range of the last match, in UTF-16 units of all the words given
    /// to the search joined by single spaces. Every search that tries a
    /// window of words sets it, and a failed search leaves its location at
    /// NSNotFound.
    @objc var range: NSRange {
        matchRange
    }

    @objc let negated: Bool

    @objc var isTag: Bool {
        `operator` == kTagRestrictionOperator
    }

    /// The operator of this term, such as `name:`, if the phrase began with one.
    @objc let `operator`: String?

    /// The words of the term, split at each space.
    private let strings: [String]
    private let anchorStart: Bool
    private let anchorEnd: Bool
    /// The defined operators other than the tag operator.
    private let nonTagOperators: [String]
    private var matchRange = NSRange(location: 0, length: 0)

    /// Swift callers pass a String, which is bridged to an NSString here
    /// exactly as it would be for a method written in Objective-C.
    convenience init(phrase: String) {
        self.init(phrase: phrase as NSString)
    }

    convenience init(phrase: String, operators: [String]) {
        self.init(phrase: phrase as NSString, operators: operators)
    }

    @objc(initWithPhrase:)
    convenience init(phrase: NSString) {
        self.init(phrase: phrase, operators: [kTagRestrictionOperator, "name:", "command:"])
    }

    // Valid phrases look like
    //   word
    //   ^word
    //   word$
    //   ^word$
    //   operator:word
    //   "two words"
    //   ^"two words"
    //   "two words"$
    //   ^"two words"$
    //   operator:^"two words"
    //   operator:"two words"$
    //   operator:^"two words"$
    //
    // For backward compatibility, * may occur in place of ^, but it has no effect.

    /// `operators` gives the list of defined operators.
    ///
    /// The phrase is taken as an NSString because its own -hasPrefix: and
    /// -hasSuffix: decide the first tests, and they differ by the kind of
    /// string: a string Foundation made compares UTF-16 units literally,
    /// while one that wraps a Swift-native string follows Swift's canonical
    /// equivalence, under which a combining mark joins the character before
    /// it (so "-" is not a prefix of "-" followed by U+0301). Bridging to a
    /// Swift String would turn a short Foundation string into a native one.
    /// Every string cut from the phrase is tested literally, as a string
    /// Foundation made.
    @objc(initWithPhrase:operators:)
    init(phrase originalPhrase: NSString, operators: [String]) {
        nonTagOperators = operators.filter { $0 != kTagRestrictionOperator }

        // First, parse an operator like tag: or name:, which must be at the beginning.
        var negated = false
        var phrase = originalPhrase as String
        var phraseIsOriginal = true
        if originalPhrase.hasPrefix("-") {
            negated = true
            phrase = originalPhrase.substring(from: 1)
            phraseIsOriginal = false
        }
        func phraseHasPrefix(_ prefix: String) -> Bool {
            phraseIsOriginal ? originalPhrase.hasPrefix(prefix) : iTermProfileSearchToken.literallyHasPrefix(phrase, prefix)
        }
        func phraseHasSuffix(_ suffix: String) -> Bool {
            phraseIsOriginal ? originalPhrase.hasSuffix(suffix) : iTermProfileSearchToken.literallyHasSuffix(phrase, suffix)
        }

        var string = phrase
        var stringIsOriginal = phraseIsOriginal
        let op = operators.first { phraseHasPrefix($0) }
        if let op {
            string = (phrase as NSString).substring(from: op.utf16.count)
            stringIsOriginal = false
        }

        // If the phrase is quoted, remove the quotation marks. This looks at
        // the phrase as it was before any operator was removed.
        let phraseLength = phrase.utf16.count
        if phraseLength >= 2 && phraseHasPrefix("\"") && phraseHasSuffix("\"") {
            string = (phrase as NSString).substring(with: NSRange(location: 1, length: phraseLength - 2))
            stringIsOriginal = false
        }
        func stringHasPrefix(_ prefix: String) -> Bool {
            stringIsOriginal ? originalPhrase.hasPrefix(prefix) : iTermProfileSearchToken.literallyHasPrefix(string, prefix)
        }
        func stringHasSuffix(_ suffix: String) -> Bool {
            stringIsOriginal ? originalPhrase.hasSuffix(suffix) : iTermProfileSearchToken.literallyHasSuffix(string, suffix)
        }

        // If the first letter of the string is ^, use an anchored search. If it is * do nothing
        // because that used to be the operator for non-anchored search.
        var anchorStart = false
        if stringHasPrefix("^") {
            anchorStart = true
            string = (string as NSString).substring(from: 1)
            stringIsOriginal = false
        } else if stringHasPrefix("*") {
            // Legacy query syntax
            string = (string as NSString).substring(from: 1)
            stringIsOriginal = false
        }
        var anchorEnd = false
        if stringHasSuffix("$") {
            anchorEnd = true
            string = (string as NSString).substring(to: string.utf16.count - 1)
        }

        self.negated = negated
        self.`operator` = op
        self.anchorStart = anchorStart
        self.anchorEnd = anchorEnd
        strings = iTermProfileSearchToken.splitAtSpaces(string)
        super.init()
    }

    /// Splits `string` at every space, comparing UTF-16 units as NSString
    /// does. String's own split would not split at a space that is part of
    /// a larger character, such as a space followed by U+200D.
    private static func splitAtSpaces(_ string: String) -> [String] {
        return (string as NSString).components(separatedBy: " ")
    }

    /// The answer -[NSString hasPrefix:] gives for a string Foundation
    /// made: the UTF-16 units compared literally, and false for an empty
    /// prefix.
    private static func literallyHasPrefix(_ string: String, _ prefix: String) -> Bool {
        !prefix.isEmpty && string.utf16.starts(with: prefix.utf16)
    }

    /// The answer -[NSString hasSuffix:] gives for a string Foundation
    /// made, as for literallyHasPrefix.
    private static func literallyHasSuffix(_ string: String, _ suffix: String) -> Bool {
        !suffix.isEmpty && string.utf16.reversed().starts(with: suffix.utf16.reversed())
    }

    @objc(initWithTag:)
    convenience init(tag: String) {
        self.init(tag: tag, operators: [kTagRestrictionOperator, "name:"])
    }

    /// A term that matches `tag` literally, as a tag: no negation, operator
    /// or anchor is parsed from it.
    @objc(initWithTag:operators:)
    init(tag: String, operators: [String]) {
        nonTagOperators = operators.filter { $0 != kTagRestrictionOperator }
        negated = false
        self.`operator` = kTagRestrictionOperator
        anchorStart = false
        anchorEnd = false
        strings = iTermProfileSearchToken.splitAtSpaces(tag)
        super.init()
    }

    /// Whether the term matches `words`, the words of a field that the
    /// operator `op` names. This assumes the operator is not tag:.
    /// `words` may be nil, as for a profile with no command, and then
    /// only an empty term matches.
    @objc(matchesAnyWordIn:operator:)
    func matchesAnyWord(in words: [String]?, operator op: String) -> Bool {
        if let ownOperator = `operator`, op != ownOperator {
            // This query token has an operator but the words (corresponding to a phrase in the document)
            // do not match it. For example, token is "title:foo" and words are "foo" with operator "text:".
            return false
        }
        return matchesAnyWindow(of: words)
    }

    @objc(matchesAnyWordInNameWords:)
    func matchesAnyWord(inNameWords nameWords: [String]?) -> Bool {
        if let ownOperator = `operator`, !nonTagOperators.contains(ownOperator) {
            return false
        }
        return matchesAnyWindow(of: nameWords)
    }

    @objc(matchesAnyWordInTagWords:)
    func matchesAnyWord(inTagWords tagWords: [String]) -> Bool {
        if let ownOperator = `operator`, nonTagOperators.contains(ownOperator) {
            return false
        }
        return matchesAnyWindow(of: tagWords)
    }

    /// Searches each window of consecutive words, as many as the term has,
    /// joined by single spaces, for the term's words joined the same way.
    /// The search ignores case but not diacritics and treats precomposed
    /// and decomposed characters as equal.
    private func matchesAnyWindow(of words: [String]?) -> Bool {
        var options: NSString.CompareOptions = .caseInsensitive
        if anchorStart {
            options.insert(.anchored)
        }
        let combinedString = strings.joined(separator: " ")
        if combinedString.isEmpty {
            return true
        }
        let words = words ?? []
        guard strings.count <= words.count else {
            return false
        }
        var offset = 0
        for i in 0...(words.count - strings.count) {
            let combinedWords = words[i..<(i + strings.count)].joined(separator: " ") as NSString
            matchRange = combinedWords.range(of: combinedString, options: options)

            if matchRange.location != NSNotFound {
                if anchorEnd && NSMaxRange(matchRange) != combinedWords.length {
                    matchRange.location = NSNotFound
                } else {
                    matchRange.location += offset
                    return true
                }
            }
            offset += words[i].utf16.count + 1
        }
        return false
    }
}
