//
//  iTermSwiftyStringParser.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 6/13/18.
//

import Foundation

// Splits a string written with Swift-style interpolation, such as
// `abc\(expression)def`, into its top-level literals and expressions.
// Nested interpolations are supported, but callbacks are only made for the
// topmost literals and expressions. So a string like:
//
// A\(B("C\(D("E"))"))
//
// gets two callbacks:
// 1. LITERAL: A
// 2. EXPRESSION: B("C\(D("E"))")
//
// When building a syntax tree, the argument to B is a string that should be
// parsed again.
//
// Whether the parser is in a literal, an expression or a string inside one
// is kept between enumerations; the parenthesis depth and the start position
// are not.
@objc(iTermSwiftyStringParser)
class iTermSwiftyStringParser: NSObject {
    private enum State {
        case literal
        // After a backslash in a literal.
        case literalEscape
        case expression
        // Inside a quoted string in an expression.
        case expressionString
        // After a backslash in a quoted string in an expression.
        case expressionStringEscape
    }

    @objc let string: String

    // Parsing stops at the first top-level unescaped ". If this is set and
    // none is found then enumerateSwiftySubstrings(block:) returns
    // NSNotFound.
    @objc var stopAtUnescapedQuote = false

    // Don't complain if a string is truncated.
    @objc var tolerateTruncation = false

    @objc var wasTruncated: Bool {
        return wasTruncatedStorage
    }

    @objc var wasTruncatedInLiteral: Bool {
        return wasTruncatedInLiteralStorage
    }

    private var wasTruncatedStorage = false
    private var wasTruncatedInLiteralStorage = false
    private var state = State.literal

    @objc(initWithString:)
    init(string: String) {
        self.string = string
        super.init()
    }

    @available(*, unavailable)
    override init() {
        it_fatalError("iTermSwiftyStringParser requires a string")
    }

    // Calls block, if there is one, with each top-level literal and
    // expression and the UTF-16 index where it starts. A block that sets
    // *stop on a literal before an expression, or on an expression, ends the
    // enumeration, which then returns the index of the `(` of the `\(` after
    // that literal, or of the `)` that closes that expression; stopping on
    // the last literal does nothing.
    //
    // Returns the length of the string when it is parsed to the end. When
    // stopAtUnescapedQuote is set, returns the index of the first top-level
    // unescaped quote; the literal before it is passed to the block without
    // its last character and with *stop already set, and when nothing comes
    // before the quote this asks NSString for a length of -1, which raises or
    // crashes. If there is no such quote, returns NSNotFound, or, when
    // tolerateTruncation is set, the index where the last literal or
    // expression began, setting wasTruncated and setting
    // wasTruncatedInLiteral when the string ended in a literal.
    // Without stopAtUnescapedQuote a string can only be truncated in an
    // expression; then a tolerant parser returns that index and sets
    // wasTruncated, and an intolerant one returns the length. The text of an
    // unclosed expression is passed to the block as a literal either way.
    @objc(enumerateSwiftySubstringsWithBlock:)
    @discardableResult
    // SWIFT-MIGRATION-SHIM: the block reports stopping through a BOOL pointer.
    func enumerateSwiftySubstrings(block: ((UInt, String, Bool, UnsafeMutablePointer<ObjCBool>) -> Void)?) -> Int {
        let backslash = unichar(UInt8(ascii: "\\"))
        let quote = unichar(UInt8(ascii: "\""))
        let openParen = unichar(UInt8(ascii: "("))
        let closeParen = unichar(UInt8(ascii: ")"))

        // Indexes are UTF-16 code units, so the string is read as an
        // NSString.
        let characters = string as NSString
        let length = characters.length
        var parens = 0
        var start = 0
        var parensStack = [Int]()
        var index = 0

        // Passes the substring in range to the block, if there is one, with
        // *stop set to initialStop, and returns whether the block left *stop
        // set.
        func report(_ range: NSRange, isLiteral: Bool, initialStop: Bool = false) -> Bool {
            guard let block else {
                return false
            }
            var stop = ObjCBool(initialStop)
            // SWIFT-MIGRATION-SHIM: the block reports stopping through a BOOL pointer.
            block(it_narrow(index, to: UInt.self), characters.substring(with: range), isLiteral, &stop)
            return stop.boolValue
        }

        for i in 0..<length {
            let c = characters.character(at: i)
            switch state {
            case .literal:
                if c == backslash {
                    state = .literalEscape
                } else if c == quote && stopAtUnescapedQuote {
                    _ = report(NSRange(location: start, length: it_subtract(it_subtract(i, 1), start)),
                               isLiteral: true,
                               initialStop: true)
                    return i
                }

            case .literalEscape:
                if c == openParen {
                    // Report the literal up to but not including the \(.
                    let literalLength = it_subtract(it_subtract(i, 1), start)
                    if literalLength >= 0 {
                        if literalLength > 0 && report(NSRange(location: start, length: literalLength),
                                                       isLiteral: true) {
                            return i
                        }
                        index = it_add(i, 1)
                    }
                    start = it_add(i, 1)
                    parens = 1
                    state = .expression
                } else {
                    state = .literal
                }

            case .expression:
                if c == openParen {
                    parens += 1
                } else if c == closeParen {
                    parens -= 1
                    if parens == 0 {
                        if let enclosingParens = parensStack.popLast() {
                            // A nested expression ended, so the parser is
                            // back in the string that contains it.
                            parens = enclosingParens
                            state = .expressionString
                        } else {
                            // Report the expression up to but not including
                            // this parenthesis. The \( that opened it was
                            // not reported either.
                            let expressionLength = it_subtract(i, start)
                            if expressionLength >= 0 {
                                if report(NSRange(location: start, length: expressionLength), isLiteral: false) {
                                    return i
                                }
                                index = it_add(i, 1)
                            }
                            start = it_add(i, 1)
                            state = .literal
                        }
                    }
                } else if c == quote {
                    state = .expressionString
                }

            case .expressionString:
                if c == backslash {
                    state = .expressionStringEscape
                } else if c == quote {
                    state = .expression
                }

            case .expressionStringEscape:
                if c == openParen {
                    // A nested expression starts. Its closing parenthesis is
                    // consumed in the expression state but not reported.
                    parensStack.append(parens)
                    parens = 1
                    state = .expression
                } else {
                    state = .expressionString
                }
            }
        }

        if length > start {
            _ = report(NSRange(location: start, length: it_subtract(length, start)), isLiteral: true)
        }
        if stopAtUnescapedQuote {
            guard tolerateTruncation else {
                return NSNotFound
            }
            wasTruncatedStorage = true
            wasTruncatedInLiteralStorage = (state == .literal || state == .literalEscape)
            return index
        }
        switch state {
        case .expression, .expressionString, .expressionStringEscape:
            if tolerateTruncation {
                wasTruncatedStorage = true
                wasTruncatedInLiteralStorage = false
                return index
            }
        case .literal, .literalEscape:
            break
        }
        return length
    }
}
