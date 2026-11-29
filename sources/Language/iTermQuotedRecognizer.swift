//
//  iTermQuotedRecognizer.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 6/12/18.
//

import Foundation

// A quoted-string recognizer like CPQuotedRecogniser, except that an end
// quote found at the same position as the escape sequence ends the string,
// so an end quote may begin with the escape sequence, and an empty or nil
// start quote matches at any position where input remains. The class
// factories make an instance of the class they are sent to. Subclasses may
// replace the scan.
@objc(iTermQuotedRecognizer)
class iTermQuotedRecognizer: CPQuotedRecogniser {
    // The class factories call self.init so that, sent to a subclass, they
    // make an instance of that subclass. Swift allows that call only through
    // a required initializer.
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
        // SWIFT-MIGRATION-SHIM: CPTokenRecogniser passes the position by pointer.
        let start = tokenPosition.pointee
        guard let tokenString else {
            // A nil string has no characters, so at position 0 the searched
            // range is empty and nothing matches. A later position would
            // search a string that does not exist.
            guard start == 0 else {
                it_fatalError("CPTokenRecogniser was given a nil string")
            }
            return nil
        }
        guard let found = recognise(tokenString, from: start) else {
            return nil
        }
        // SWIFT-MIGRATION-SHIM: CPTokenRecogniser passes the position by pointer.
        tokenPosition.pointee = found.end
        return found.token
    }

    // Returns the token found at start and the position just after it, or
    // nil when start is past the end of the string, no string starts at
    // start, or no end quote follows it within the searched range. Ranges
    // count UTF-16 code units. A nil end quote stops the app once the start
    // quote has matched, since there is nothing to search for.
    private func recognise(_ tokenString: String, from start: UInt) -> (token: CPQuotedToken, end: UInt)? {
        let string = tokenString as NSString
        // A nil start quote behaves as an empty one.
        let startQuote = self.startQuote ?? ""

        // Matching is literal, comparing UTF-16 code units.
        func find(_ target: String, in range: NSRange, anchored: Bool = false) -> NSRange? {
            let found = string.range(of: target,
                                     options: anchored ? [.literal, .anchored] : .literal,
                                     range: range)
            return found.location == NSNotFound ? nil : found
        }

        let inputLength = string.length
        guard start <= it_narrow(inputLength, to: UInt.self) else {
            return nil
        }
        let startQuoteLength = startQuote.utf16.count
        // The search covers the start quote, at most maximumLength characters
        // of content, and the end quote. A nil end quote counts as empty here.
        let limit = it_add(it_add(it_narrow(startQuoteLength, to: UInt.self),
                                  it_narrow((self.endQuote ?? "").utf16.count, to: UInt.self)),
                           maximumLength)
        let available = it_subtract(it_narrow(inputLength, to: UInt.self), start)
        var searchRange = NSRange(location: it_narrow(start, to: Int.self),
                                  length: it_narrow(min(available, limit), to: Int.self))
        // An empty start quote matches, with length zero, wherever the
        // searched range is not empty.
        let startLength: Int
        if startQuoteLength == 0 {
            guard searchRange.length > 0 else {
                return nil
            }
            startLength = 0
        } else {
            guard let startRange = find(startQuote, in: searchRange, anchored: true) else {
                return nil
            }
            startLength = startRange.length
        }
        searchRange.location = it_add(searchRange.location, startLength)
        searchRange.length = it_subtract(searchRange.length, startLength)

        guard let endQuote = self.endQuote else {
            it_fatalError("iTermQuotedRecognizer has no end quote")
        }
        // NSMutableString joins the halves of a surrogate pair split between
        // two appends, which Swift String concatenation would not.
        let output = NSMutableString()
        var endRange = find(endQuote, in: searchRange)
        var escapeRange = escapeSequence.flatMap { find($0, in: searchRange) }
        while let foundEnd = endRange, searchRange.location < inputLength {
            guard let foundEscape = escapeRange, foundEscape.location < foundEnd.location else {
                // The end quote comes before any escape, or at the same
                // position as one.
                output.append(string.substring(with: NSRange(location: searchRange.location,
                                                             length: it_subtract(foundEnd.location,
                                                                                 searchRange.location))))
                return (CPQuotedToken(content: output as String, quoteType: self.startQuote, name: name),
                        it_narrow(NSMaxRange(foundEnd), to: UInt.self))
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
        return nil
    }
}
