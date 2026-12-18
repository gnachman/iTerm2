//
//  iTermSwiftyStringParserTests.swift
//  ModernTests
//
//  Characterization tests for iTermSwiftyStringParser, which splits a
//  “swifty” string such as `abc\(expression)def` into its top-level
//  literals and interpolated expressions, reporting each with the UTF-16
//  index where it starts. A nested interpolation inside a string inside an
//  expression is part of the expression. The parser can also stop at the
//  first unescaped double quote outside an expression, and can report a
//  string that ends inside an expression or before that quote as truncated.
//  The parse state is kept between enumerations of one parser.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

final class iTermSwiftyStringParserTests: XCTestCase {
    private struct Part: Equatable, CustomStringConvertible {
        var index: UInt
        var substring: String
        var isLiteral: Bool

        init(_ index: UInt, _ substring: String, _ isLiteral: Bool) {
            self.index = index
            self.substring = substring
            self.isLiteral = isLiteral
        }

        var description: String {
            return "(\(index), \(substring.debugDescription), \(isLiteral ? "literal" : "expression"))"
        }
    }

    private struct Result {
        var parts: [Part]
        // The value of *stop each callback saw on entry.
        var stopOnEntry: [Bool]
        var returned: Int
    }

    // Enumerates with a block that records every callback and sets *stop
    // in the callback whose zero-based number is stopAt.
    private func enumerate(_ parser: iTermSwiftyStringParser, stopAt: Int? = nil) -> Result {
        var parts = [Part]()
        var stopOnEntry = [Bool]()
        let returned = parser.enumerateSwiftySubstrings { index, substring, isLiteral, stop in
            // SWIFT-MIGRATION-SHIM: the block reports stopping through a pointer.
            stopOnEntry.append(stop.pointee.boolValue)
            if parts.count == stopAt {
                // SWIFT-MIGRATION-SHIM: the block reports stopping through a pointer.
                stop.pointee = true
            }
            parts.append(Part(index, substring, isLiteral))
        }
        return Result(parts: parts, stopOnEntry: stopOnEntry, returned: returned)
    }

    private func parser(_ string: String,
                        stopAtUnescapedQuote: Bool = false,
                        tolerateTruncation: Bool = false) -> iTermSwiftyStringParser {
        let parser = iTermSwiftyStringParser(string: string)
        parser.stopAtUnescapedQuote = stopAtUnescapedQuote
        parser.tolerateTruncation = tolerateTruncation
        return parser
    }

    private func encoding(_ cls: AnyClass, _ name: String) -> String? {
        guard let method = class_getInstanceMethod(cls, NSSelectorFromString(name)),
              let types = method_getTypeEncoding(method) else {
            return nil
        }
        return String(cString: types)
    }

    // MARK: - The runtime interface

    func testClassSelectorsAndEncodings() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString("iTermSwiftyStringParser"))
        XCTAssertTrue(cls.isSubclass(of: NSObject.self))
        XCTAssertEqual(encoding(cls, "initWithString:"), "@24@0:8@16")
        XCTAssertEqual(encoding(cls, "enumerateSwiftySubstringsWithBlock:"), "q24@0:8@?16")
        XCTAssertEqual(encoding(cls, "string"), "@16@0:8")
        XCTAssertEqual(encoding(cls, "stopAtUnescapedQuote"), "B16@0:8")
        XCTAssertEqual(encoding(cls, "setStopAtUnescapedQuote:"), "v20@0:8B16")
        XCTAssertEqual(encoding(cls, "tolerateTruncation"), "B16@0:8")
        XCTAssertEqual(encoding(cls, "setTolerateTruncation:"), "v20@0:8B16")
        XCTAssertEqual(encoding(cls, "wasTruncated"), "B16@0:8")
        XCTAssertEqual(encoding(cls, "wasTruncatedInLiteral"), "B16@0:8")
        XCTAssertNil(encoding(cls, "setString:"))
        XCTAssertNil(encoding(cls, "setWasTruncated:"))
        XCTAssertNil(encoding(cls, "setWasTruncatedInLiteral:"))
    }

    func testANewParserHasEveryFlagOff() {
        let parser = iTermSwiftyStringParser(string: "abc")
        XCTAssertEqual(parser.string, "abc")
        XCTAssertFalse(parser.stopAtUnescapedQuote)
        XCTAssertFalse(parser.tolerateTruncation)
        XCTAssertFalse(parser.wasTruncated)
        XCTAssertFalse(parser.wasTruncatedInLiteral)
    }

    // MARK: - Literals and expressions

    func testAnEmptyStringGivesNoCallbacks() {
        let result = enumerate(parser(""))
        XCTAssertEqual(result.parts, [])
        XCTAssertEqual(result.returned, 0)
    }

    func testAPlainStringIsOneLiteral() {
        let result = enumerate(parser("abc"))
        XCTAssertEqual(result.parts, [Part(0, "abc", true)])
        XCTAssertEqual(result.returned, 3)
    }

    func testANilBlockStillReturnsTheLength() {
        XCTAssertEqual(parser("a\\(b)c").enumerateSwiftySubstrings(block: nil), 6)
    }

    func testLiteralsAndExpressionsAlternateWithTheirStartingIndexes() {
        let result = enumerate(parser("A\\(B)C"))
        XCTAssertEqual(result.parts, [Part(0, "A", true), Part(3, "B", false), Part(5, "C", true)])
        XCTAssertEqual(result.returned, 6)
        // Only the first two callbacks' flags are checked, because callers
        // must not rely on the flag passed to the callback for the last
        // literal.
        XCTAssertEqual(Array(result.stopOnEntry.prefix(2)), [false, false])
    }

    func testABackslashNotBeforeAParenthesisStaysInTheLiteral() {
        let result = enumerate(parser("a\\nb\\\\"))
        XCTAssertEqual(result.parts, [Part(0, "a\\nb\\\\", true)])
        XCTAssertEqual(result.returned, 6)
    }

    func testAnExpressionAtTheStartHasNoEmptyLiteralBeforeIt() {
        let result = enumerate(parser("\\(x)y"))
        XCTAssertEqual(result.parts, [Part(2, "x", false), Part(4, "y", true)])
        XCTAssertEqual(result.returned, 5)
    }

    func testTwoAdjacentExpressionsHaveNoEmptyLiteralBetweenThem() {
        let result = enumerate(parser("\\(a)\\(b)"))
        XCTAssertEqual(result.parts, [Part(2, "a", false), Part(6, "b", false)])
        XCTAssertEqual(result.returned, 8)
    }

    func testAnEmptyExpressionIsReported() {
        let result = enumerate(parser("\\()"))
        XCTAssertEqual(result.parts, [Part(2, "", false)])
        XCTAssertEqual(result.returned, 3)
    }

    func testABackslashParenthesisAloneGivesNoCallbacks() {
        let result = enumerate(parser("\\("))
        XCTAssertEqual(result.parts, [])
        XCTAssertEqual(result.returned, 2)
    }

    func testParenthesesInsideAnExpressionAreBalanced() {
        let result = enumerate(parser("\\(f(1, (2)))x"))
        XCTAssertEqual(result.parts, [Part(2, "f(1, (2))", false), Part(12, "x", true)])
    }

    func testAParenthesisInsideAStringInAnExpressionIsIgnored() {
        let result = enumerate(parser("\\(f(\")\"))z"))
        XCTAssertEqual(result.parts, [Part(2, "f(\")\")", false), Part(9, "z", true)])
    }

    func testAnEscapedQuoteInsideAStringInAnExpressionDoesNotEndTheString() {
        let result = enumerate(parser("\\(f(\"\\\")\"))z"))
        XCTAssertEqual(result.parts, [Part(2, "f(\"\\\")\")", false), Part(11, "z", true)])
    }

    func testANestedInterpolationIsPartOfTheTopLevelExpression() {
        let string = "A\\(B(\"C\\(D(\"E\"))\"))"
        let result = enumerate(parser(string))
        XCTAssertEqual(result.parts, [Part(0, "A", true), Part(3, "B(\"C\\(D(\"E\"))\")", false)])
        XCTAssertEqual(result.returned, (string as NSString).length)
    }

    func testANestedInterpolationsClosingParenthesisReturnsToItsString() {
        // After the nested \(...) closes, the parser is back inside the
        // string, so the parenthesis in ")" does not end the expression.
        let result = enumerate(parser("\\(f(\"\\(g()) )\"))w"))
        XCTAssertEqual(result.parts, [Part(2, "f(\"\\(g()) )\")", false), Part(16, "w", true)])
    }

    func testIndexesCountUTF16CodeUnits() {
        // "é" is one UTF-16 code unit and the emoji is two, so the
        // interpolation's backslash is at index 3.
        let result = enumerate(parser("é😀\\(x)ü"))
        XCTAssertEqual(result.parts, [Part(0, "é😀", true), Part(5, "x", false), Part(7, "ü", true)])
        XCTAssertEqual(result.returned, 8)
    }

    // MARK: - Stopping

    func testStoppingInALiteralReturnsTheIndexOfTheParenthesis() {
        let result = enumerate(parser("ab\\(c)d"), stopAt: 0)
        XCTAssertEqual(result.parts, [Part(0, "ab", true)])
        XCTAssertEqual(result.returned, 3)
    }

    func testStoppingInAnExpressionReturnsTheIndexOfItsClosingParenthesis() {
        let result = enumerate(parser("ab\\(c)d"), stopAt: 1)
        XCTAssertEqual(result.parts, [Part(0, "ab", true), Part(4, "c", false)])
        XCTAssertEqual(result.returned, 5)
    }

    func testStoppingInTheLastLiteralIsIgnored() {
        let result = enumerate(parser("ab"), stopAt: 0)
        XCTAssertEqual(result.parts, [Part(0, "ab", true)])
        XCTAssertEqual(result.returned, 2)
    }

    // MARK: - Truncation without stopping at a quote

    func testAnUnclosedExpressionIsReportedAsALiteralAndTheLengthReturned() {
        let p = parser("a\\(b")
        let result = enumerate(p)
        XCTAssertEqual(result.parts, [Part(0, "a", true), Part(3, "b", true)])
        XCTAssertEqual(result.returned, 4)
        XCTAssertFalse(p.wasTruncated)
        XCTAssertFalse(p.wasTruncatedInLiteral)
    }

    func testATolerantParserReturnsWhereAnUnclosedExpressionStarts() {
        let p = parser("a\\(b", tolerateTruncation: true)
        let result = enumerate(p)
        XCTAssertEqual(result.parts, [Part(0, "a", true), Part(3, "b", true)])
        XCTAssertEqual(result.returned, 3)
        XCTAssertTrue(p.wasTruncated)
        XCTAssertFalse(p.wasTruncatedInLiteral)
    }

    func testATolerantParserIsNotTruncatedByAStringThatEndsInALiteral() {
        let p = parser("a\\(b)c\\", tolerateTruncation: true)
        let result = enumerate(p)
        XCTAssertEqual(result.returned, 7)
        XCTAssertFalse(p.wasTruncated)
    }

    func testATolerantParserIsTruncatedInsideAStringInAnExpression() {
        let p = parser("\\(f(\"x", tolerateTruncation: true)
        XCTAssertEqual(p.enumerateSwiftySubstrings(block: nil), 2)
        XCTAssertTrue(p.wasTruncated)
        XCTAssertFalse(p.wasTruncatedInLiteral)
    }

    func testATolerantParserIsTruncatedAfterAnEscapeInAStringInAnExpression() {
        let p = parser("\\(f(\"x\\", tolerateTruncation: true)
        XCTAssertEqual(p.enumerateSwiftySubstrings(block: nil), 2)
        XCTAssertTrue(p.wasTruncated)
    }

    func testASecondEnumerationStartsInTheStateTheFirstEndedIn() {
        let p = parser("a\\(b", tolerateTruncation: true)
        XCTAssertEqual(enumerate(p).returned, 3)
        // The first enumeration ended inside the expression, so the whole
        // string is now read as more of that expression.
        let second = enumerate(p)
        XCTAssertEqual(second.parts, [Part(0, "a\\(b", true)])
        XCTAssertEqual(second.returned, 0)
        XCTAssertTrue(p.wasTruncated)
        XCTAssertFalse(p.wasTruncatedInLiteral)
    }

    // MARK: - Stopping at an unescaped quote

    func testStoppingAtAQuoteReturnsItsIndex() {
        XCTAssertEqual(parser("abc\"def", stopAtUnescapedQuote: true).enumerateSwiftySubstrings(block: nil), 3)
    }

    func testAQuoteAtTheStartReturnsZero() {
        XCTAssertEqual(parser("\"x", stopAtUnescapedQuote: true).enumerateSwiftySubstrings(block: nil), 0)
    }

    func testAQuoteIsIgnoredWhenNotAskedToStopAtOne() {
        let result = enumerate(parser("abc\"def"))
        XCTAssertEqual(result.parts, [Part(0, "abc\"def", true)])
        XCTAssertEqual(result.returned, 7)
    }

    func testAnEscapedQuoteDoesNotStop() {
        XCTAssertEqual(parser("a\\\"b\"", stopAtUnescapedQuote: true).enumerateSwiftySubstrings(block: nil), 4)
    }

    func testAQuoteInsideAnExpressionDoesNotStop() {
        XCTAssertEqual(parser("\\(f(\"x\"))\"", stopAtUnescapedQuote: true).enumerateSwiftySubstrings(block: nil), 9)
    }

    func testTheQuoteCallbackGetsTheLiteralWithoutItsLastCharacterAndStopSet() {
        let result = enumerate(parser("x\\(y)abc\"", stopAtUnescapedQuote: true))
        XCTAssertEqual(result.parts, [Part(0, "x", true), Part(3, "y", false), Part(5, "ab", true)])
        XCTAssertEqual(result.stopOnEntry, [false, false, true])
        XCTAssertEqual(result.returned, 8)
    }

    func testNoQuoteGivesNotFoundWhenTruncationIsNotTolerated() {
        let p = parser("abc", stopAtUnescapedQuote: true)
        XCTAssertEqual(p.enumerateSwiftySubstrings(block: nil), NSNotFound)
        XCTAssertFalse(p.wasTruncated)
    }

    func testNoQuoteAfterALiteralIsTruncationInTheLiteral() {
        let p = parser("x\\(y)abc", stopAtUnescapedQuote: true, tolerateTruncation: true)
        let result = enumerate(p)
        XCTAssertEqual(result.parts, [Part(0, "x", true), Part(3, "y", false), Part(5, "abc", true)])
        XCTAssertEqual(result.returned, 5)
        XCTAssertTrue(p.wasTruncated)
        XCTAssertTrue(p.wasTruncatedInLiteral)
    }

    func testNoQuoteAfterATrailingBackslashIsTruncationInTheLiteral() {
        let p = parser("ab\\", stopAtUnescapedQuote: true, tolerateTruncation: true)
        XCTAssertEqual(p.enumerateSwiftySubstrings(block: nil), 0)
        XCTAssertTrue(p.wasTruncated)
        XCTAssertTrue(p.wasTruncatedInLiteral)
    }

    func testNoQuoteInsideAnExpressionIsTruncationOutsideTheLiteral() {
        let p = parser("ab\\(c", stopAtUnescapedQuote: true, tolerateTruncation: true)
        XCTAssertEqual(p.enumerateSwiftySubstrings(block: nil), 4)
        XCTAssertTrue(p.wasTruncated)
        XCTAssertFalse(p.wasTruncatedInLiteral)
    }
}
