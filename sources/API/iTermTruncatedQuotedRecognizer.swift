//
//  iTermTruncatedQuotedRecognizer.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 5/20/18.
//

import Foundation

// A quoted-string recognizer that also accepts a string with no end quote,
// taking everything up to the end of the input, or up to the maximum length,
// as its content. The function call suggester uses it for a call the user is
// still typing. Escapes are interpreted only while an end quote lies ahead
// in the searched range; once none does, the rest is taken as it is.
@objc(iTermTruncatedQuotedRecognizer)
class iTermTruncatedQuotedRecognizer: CPQuotedRecogniser {
    // The class factories construct instances of the class they are sent
    // to, which needs a required initializer.
    required override init(startQuote: String?,
                           endQuote: String?,
                           escapeSequence: String?,
                           maximumLength: UInt,
                           name: String?) {
        super.init(startQuote: startQuote,
                   endQuote: endQuote,
                   escapeSequence: escapeSequence,
                   maximumLength: maximumLength,
                   name: name)
    }

    override init() {
        super.init()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    override class func quotedRecogniser(withStartQuote startQuote: String?,
                                         endQuote: String?,
                                         name: String?) -> Any? {
        quotedRecogniser(withStartQuote: startQuote, endQuote: endQuote, escapeSequence: nil, name: name)
    }

    override class func quotedRecogniser(withStartQuote startQuote: String?,
                                         endQuote: String?,
                                         escapeSequence: String?,
                                         name: String?) -> Any? {
        quotedRecogniser(withStartQuote: startQuote,
                         endQuote: endQuote,
                         escapeSequence: escapeSequence,
                         maximumLength: UInt(NSNotFound),
                         name: name)
    }

    override class func quotedRecogniser(withStartQuote startQuote: String?,
                                         endQuote: String?,
                                         escapeSequence: String?,
                                         maximumLength: UInt,
                                         name: String?) -> Any? {
        self.init(startQuote: startQuote,
                  endQuote: endQuote,
                  escapeSequence: escapeSequence,
                  maximumLength: maximumLength,
                  name: name)
    }

    override func recogniseToken(in tokenString: String?,
                                 currentTokenPosition tokenPosition: UnsafeMutablePointer<UInt>) -> CPToken? {
        guard let tokenString else {
            it_fatalError("CPTokenRecogniser was given a nil string")
        }
        // SWIFT-MIGRATION-SHIM: CPTokenRecogniser passes the position by pointer.
        let start = tokenPosition.pointee
        guard let found = recognise(tokenString, from: start) else {
            return nil
        }
        // SWIFT-MIGRATION-SHIM: CPTokenRecogniser passes the position by pointer.
        tokenPosition.pointee = found.end
        return found.token
    }

    // Returns the token found at start and the position just after it, or
    // nil when the start quote is not at start. Ranges count UTF-16 code
    // units. A nil start or end quote traps.
    private func recognise(_ tokenString: String, from start: UInt) -> (token: CPQuotedToken, end: UInt)? {
        let string = tokenString as NSString
        let startQuote: String = self.startQuote
        let endQuote: String = self.endQuote

        // Matching is literal, comparing UTF-16 code units.
        func find(_ target: String, in range: NSRange, anchored: Bool = false) -> NSRange? {
            let found = string.range(of: target,
                                     options: anchored ? [.literal, .anchored] : .literal,
                                     range: range)
            return found.location == NSNotFound ? nil : found
        }
        func token(_ content: NSMutableString) -> CPQuotedToken {
            CPQuotedToken(content: content as String, quoteType: startQuote, name: name)
        }

        let inputLength = string.length
        // The search covers the start quote, at most maximumLength characters
        // of content, and the end quote.
        let limit = it_add(it_add(it_narrow(startQuote.utf16.count, to: UInt.self),
                                  it_narrow(endQuote.utf16.count, to: UInt.self)),
                           maximumLength)
        let available = it_subtract(it_narrow(inputLength, to: UInt.self), start)
        var searchRange = NSRange(location: it_narrow(start, to: Int.self),
                                  length: it_narrow(min(available, limit), to: Int.self))
        guard let startRange = find(startQuote, in: searchRange, anchored: true) else {
            return nil
        }
        searchRange.location = it_add(searchRange.location, startRange.length)
        searchRange.length = it_subtract(searchRange.length, startRange.length)

        let output = NSMutableString()
        var endRange = find(endQuote, in: searchRange)
        var escapeRange = escapeSequence.flatMap { find($0, in: searchRange) }
        while let foundEnd = endRange, searchRange.location < inputLength {
            guard let foundEscape = escapeRange, foundEscape.location <= foundEnd.location else {
                // The end quote comes before any escape.
                output.append(string.substring(with: NSRange(location: searchRange.location,
                                                             length: it_subtract(foundEnd.location,
                                                                                 searchRange.location))))
                return (token(output), it_narrow(NSMaxRange(foundEnd), to: UInt.self))
            }
            output.append(string.substring(with: NSRange(location: searchRange.location,
                                                         length: it_subtract(foundEscape.location,
                                                                             searchRange.location))))
            // The escape replacer may advance quotedPosition past what it
            // consumed. When it declines, the character after the escape is
            // taken literally.
            var quotedPosition = it_narrow(NSMaxRange(foundEscape), to: UInt.self)
            // SWIFT-MIGRATION-SHIM: the escape replacer block takes the position by pointer.
            if let replacement = escapeReplacer?(tokenString, &quotedPosition) {
                output.append(replacement)
            } else {
                output.append(string.substring(with: NSRange(location: NSMaxRange(foundEscape), length: 1)))
                quotedPosition = it_add(quotedPosition, 1)
            }
            let quoted = it_narrow(quotedPosition, to: Int.self)
            searchRange.length = it_subtract(NSMaxRange(searchRange), quoted)
            searchRange.location = quoted

            if foundEnd.location < searchRange.location {
                endRange = find(endQuote, in: searchRange)
            }
            if foundEscape.location < searchRange.location {
                escapeRange = find(escapeSequence, in: searchRange)
            }
        }

        // No end quote lies ahead within the limit, so the rest of the
        // searched range is the content.
        output.append(string.substring(with: searchRange))
        return (token(output), it_narrow(NSMaxRange(searchRange), to: UInt.self))
    }
}
