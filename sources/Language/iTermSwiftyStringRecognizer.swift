//
//  iTermSwiftyStringRecognizer.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 6/12/18.
//

import Foundation

// A quoted-string token whose content may contain interpolated expressions
// written as \(...). For a string cut off before its closing quote, the
// recognizer sets truncated, endsWithLiteral and truncatedPart.
@objc(iTermSwiftyStringToken)
class iTermSwiftyStringToken: CPQuotedToken {
    // True when the string was cut off before its closing quote. Only a
    // recognizer that tolerates truncation produces such a token.
    @objc fileprivate(set) var truncated = false

    // True when a string cut off before its closing quote ends in literal
    // text rather than inside an interpolated expression.
    @objc fileprivate(set) var endsWithLiteral = false

    // For a string cut off before its closing quote, the text from the start
    // of its last literal run or interpolated expression to the end. Nil for
    // a complete string.
    @objc fileprivate(set) var truncatedPart: String?
}

// Recognizes a string such as "Foo" or "Foo \(bar)". When tolerateTruncation
// is true it also recognizes a string cut off before its closing quote, such
// as "Foo \(ba, taking everything to the end of the input as its content.
// The string ends at the first double quote that is neither escaped nor
// inside an interpolated expression, whatever the end quote is; the end
// quote's length only counts toward the position after the token.
@objc(iTermSwiftyStringRecognizer)
class iTermSwiftyStringRecognizer: iTermQuotedRecognizer {
    @objc let tolerateTruncation: Bool

    @objc init(startQuote: String?,
               endQuote: String?,
               escapeSequence: String?,
               maximumLength: UInt,
               name: String?,
               tolerateTruncation: Bool) {
        self.tolerateTruncation = tolerateTruncation
        super.init(startQuote: startQuote,
                   endQuote: endQuote,
                   escapeSequence: escapeSequence,
                   maximumLength: maximumLength,
                   name: name)
    }

    // The class factories inherited from iTermQuotedRecognizer use this
    // initializer. A recognizer made with it does not tolerate truncation.
    required convenience init(startQuote: String?,
                              endQuote: String?,
                              escapeSequence: String?,
                              maximumLength: UInt,
                              name: String?) {
        self.init(startQuote: startQuote,
                  endQuote: endQuote,
                  escapeSequence: escapeSequence,
                  maximumLength: maximumLength,
                  name: name,
                  tolerateTruncation: false)
    }

    override init() {
        tolerateTruncation = false
        super.init()
    }

    // The archive does not hold tolerateTruncation, so a decoded recognizer
    // does not tolerate truncation.
    required init?(coder: NSCoder) {
        tolerateTruncation = false
        super.init(coder: coder)
    }

    override func recogniseToken(in tokenString: String?,
                                 currentTokenPosition tokenPosition: UnsafeMutablePointer<UInt>) -> CPToken? {
        guard let tokenString else {
            return nil
        }
        // SWIFT-MIGRATION-SHIM: CPTokenRecogniser passes the position by pointer.
        let start = tokenPosition.pointee
        let remainder = (tokenString as NSString).substring(from: it_narrow(start, to: Int.self)) as NSString
        // -[NSString hasPrefix:] is false for an empty prefix, so an empty
        // start quote never matches. A nil start quote traps here.
        guard remainder.hasPrefix(startQuote) else {
            return nil
        }
        let startQuoteLength = (startQuote as NSString).length
        let substring = remainder.substring(from: startQuoteLength) as NSString
        let parser = iTermSwiftyStringParser(string: substring as String)
        parser.stopAtUnescapedQuote = true
        parser.tolerateTruncation = tolerateTruncation
        let index = parser.enumerateSwiftySubstrings(block: nil)
        if index == NSNotFound {
            return nil
        }

        let end = parser.wasTruncated ? substring.length : index
        let endQuoteLength = endQuote?.utf16.count ?? 0
        let consumed = it_add(it_add(end, startQuoteLength), endQuoteLength)
        // SWIFT-MIGRATION-SHIM: CPTokenRecogniser passes the position by pointer.
        tokenPosition.pointee = it_add(start, it_narrow(consumed, to: UInt.self))
        let token: iTermSwiftyStringToken = iTermSwiftyStringToken(content: substring.substring(to: end),
                                                                   quoteType: startQuote,
                                                                   name: name)
        if parser.wasTruncated {
            token.truncated = true
            token.endsWithLiteral = parser.wasTruncatedInLiteral
            token.truncatedPart = substring.substring(from: index)
        }
        return token
    }
}
