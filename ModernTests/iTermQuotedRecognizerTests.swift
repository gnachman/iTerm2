//
//  iTermQuotedRecognizerTests.swift
//  ModernTests
//
//  Characterization tests for iTermQuotedRecognizer, a CoreParse
//  quoted-string recognizer that differs from CPQuotedRecogniser in three
//  ways: an end quote that begins at the same position as the escape
//  sequence ends the string instead of being escaped, an empty (or nil)
//  start quote matches at any position that has input left, and its class
//  factories construct the class they are sent to. A string with no end
//  quote is not recognized. The tokenizer calls the recognizer through the
//  Objective-C runtime, so the tests send recogniseTokenInString: through
//  the CoreParse protocol CPTokenRecogniser. The test bundle does not link
//  CoreParse, so CoreParse classes are named only through the runtime and
//  the tokens are read with key-value coding. Positions are counted in
//  UTF-16 code units.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

final class iTermQuotedRecognizerTests: XCTestCase {
    private func ownMethodNames(_ cls: AnyClass) -> [String] {
        var count: UInt32 = 0
        guard let methods = class_copyMethodList(cls, &count) else {
            return []
        }
        defer {
            free(methods)
        }
        return (0..<Int(count)).map { NSStringFromSelector(method_getName(methods[$0])) }.sorted()
    }

    private func encoding(_ method: Method?) -> String? {
        guard let method, let encoding = method_getTypeEncoding(method) else {
            return nil
        }
        return String(cString: encoding)
    }

    // The recognizer the expression parser would make for string literals
    // with this class, with its escape replacer, which turns \n, \t and the
    // like into control characters and advances past the letter.
    private func appRecognizer() throws -> iTermQuotedRecognizer {
        let recognizer = iTermExpressionParser.stringRecognizer(with: iTermQuotedRecognizer.self)
        return try XCTUnwrap(recognizer as? iTermQuotedRecognizer)
    }

    private func makeRecognizer(_ startQuote: String? = "\"",
                                _ endQuote: String? = "\"",
                                escape: String?,
                                maximumLength: UInt = UInt(NSNotFound)) throws -> iTermQuotedRecognizer {
        let made = iTermQuotedRecognizer.quotedRecogniser(withStartQuote: startQuote,
                                                          endQuote: endQuote,
                                                          escapeSequence: escape,
                                                          maximumLength: maximumLength,
                                                          name: "T")
        return try XCTUnwrap(made as? iTermQuotedRecognizer)
    }

    // Sends recogniseTokenInString:currentTokenPosition: and returns the
    // token, if any, and the position afterwards.
    private func recognise(_ recognizer: CPTokenRecogniser,
                           _ string: String?,
                           from start: UInt = 0) -> (NSObject?, UInt, AnyObject?) {
        var position = start
        let token: AnyObject? = recognizer.recogniseToken(in: string, currentTokenPosition: &position)
        return (token as? NSObject, position, token)
    }

    private func string(_ token: NSObject?, _ key: String) -> String? {
        return token?.value(forKey: key) as? String
    }

    // Checks each (input, start, expected content, expected position) row.
    private func check(_ recognizer: CPTokenRecogniser,
                       _ rows: [(String, UInt, String, UInt)],
                       quoteType: String? = "\"",
                       name: String,
                       file: StaticString = #filePath,
                       line: UInt = #line) {
        for (input, start, content, end) in rows {
            let (token, position, any) = recognise(recognizer, input, from: start)
            XCTAssertNotNil(any, "for \(input)", file: file, line: line)
            XCTAssertTrue(object_getClass(any) === NSClassFromString("CPQuotedToken"),
                          "for \(input)", file: file, line: line)
            XCTAssertEqual(string(token, "content"), content, "for \(input)", file: file, line: line)
            XCTAssertEqual(position, end, "for \(input)", file: file, line: line)
            XCTAssertEqual(string(token, "quoteType"), quoteType, "for \(input)", file: file, line: line)
            XCTAssertEqual(string(token, "name"), name, "for \(input)", file: file, line: line)
        }
    }

    // Checks that each (input, start) row gives no token and leaves the
    // position where it was.
    private func checkNothing(_ recognizer: CPTokenRecogniser,
                              _ rows: [(String?, UInt)],
                              file: StaticString = #filePath,
                              line: UInt = #line) {
        for (input, start) in rows {
            let (_, position, token) = recognise(recognizer, input, from: start)
            XCTAssertNil(token, "for \(input ?? "nil")", file: file, line: line)
            XCTAssertEqual(position, start, "for \(input ?? "nil")", file: file, line: line)
        }
    }

    // MARK: - The runtime interface

    func testClassAndSelectors() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString("iTermQuotedRecognizer"))
        XCTAssertTrue(cls.superclass() === NSClassFromString("CPQuotedRecogniser"))
        let meta: AnyClass = try XCTUnwrap(object_getClass(cls))
        let three = "quotedRecogniserWithStartQuote:endQuote:name:"
        let four = "quotedRecogniserWithStartQuote:endQuote:escapeSequence:name:"
        let five = "quotedRecogniserWithStartQuote:endQuote:escapeSequence:maximumLength:name:"
        let recognise = "recogniseTokenInString:currentTokenPosition:"
        for name in [three, four, five] {
            XCTAssertTrue(ownMethodNames(meta).contains(name), name)
        }
        XCTAssertTrue(ownMethodNames(cls).contains(recognise))
        XCTAssertEqual(encoding(class_getClassMethod(cls, NSSelectorFromString(three))), "@40@0:8@16@24@32")
        XCTAssertEqual(encoding(class_getClassMethod(cls, NSSelectorFromString(four))), "@48@0:8@16@24@32@40")
        XCTAssertEqual(encoding(class_getClassMethod(cls, NSSelectorFromString(five))), "@56@0:8@16@24@32Q40@48")
        XCTAssertEqual(encoding(class_getInstanceMethod(cls, NSSelectorFromString(recognise))), "@32@0:8@16^Q24")
    }

    // MARK: - The class factories

    func testThreeArgumentFactory() throws {
        let made = iTermQuotedRecognizer.quotedRecogniser(withStartQuote: "<", endQuote: ">", name: "A")
        let recognizer = try XCTUnwrap(made as? iTermQuotedRecognizer)
        XCTAssertTrue(object_getClass(recognizer) === iTermQuotedRecognizer.self)
        XCTAssertEqual(recognizer.startQuote, "<")
        XCTAssertEqual(recognizer.endQuote, ">")
        XCTAssertNil(recognizer.escapeSequence)
        XCTAssertEqual(recognizer.maximumLength, UInt(NSNotFound))
        XCTAssertEqual(recognizer.name, "A")
    }

    func testFourArgumentFactory() throws {
        let made = iTermQuotedRecognizer.quotedRecogniser(withStartQuote: "<",
                                                          endQuote: ">",
                                                          escapeSequence: "%",
                                                          name: "B")
        let recognizer = try XCTUnwrap(made as? iTermQuotedRecognizer)
        XCTAssertEqual(recognizer.startQuote, "<")
        XCTAssertEqual(recognizer.endQuote, ">")
        XCTAssertEqual(recognizer.escapeSequence, "%")
        XCTAssertEqual(recognizer.maximumLength, UInt(NSNotFound))
        XCTAssertEqual(recognizer.name, "B")
    }

    func testFiveArgumentFactory() throws {
        let made = iTermQuotedRecognizer.quotedRecogniser(withStartQuote: "<",
                                                          endQuote: ">",
                                                          escapeSequence: "%",
                                                          maximumLength: 9,
                                                          name: "C")
        let recognizer = try XCTUnwrap(made as? iTermQuotedRecognizer)
        XCTAssertEqual(recognizer.startQuote, "<")
        XCTAssertEqual(recognizer.endQuote, ">")
        XCTAssertEqual(recognizer.escapeSequence, "%")
        XCTAssertEqual(recognizer.maximumLength, 9)
        XCTAssertEqual(recognizer.name, "C")
        XCTAssertNil(recognizer.escapeReplacer)
    }

    // Each factory, sent to a subclass, makes an instance of the subclass
    // through the subclass's initializer.
    func testFactoriesMakeTheClassTheyAreSentTo() throws {
        let made: [Any?] = [
            iTermSwiftyStringRecognizer.quotedRecogniser(withStartQuote: "'", endQuote: "'", name: "S3"),
            iTermSwiftyStringRecognizer.quotedRecogniser(withStartQuote: "'",
                                                         endQuote: "'",
                                                         escapeSequence: "\\",
                                                         name: "S4"),
            iTermSwiftyStringRecognizer.quotedRecogniser(withStartQuote: "'",
                                                         endQuote: "'",
                                                         escapeSequence: "\\",
                                                         maximumLength: 3,
                                                         name: "S5"),
        ]
        for (i, object) in made.enumerated() {
            let recognizer = try XCTUnwrap(object as? iTermSwiftyStringRecognizer)
            XCTAssertEqual(recognizer.name, "S\(i + 3)")
            XCTAssertEqual(recognizer.startQuote, "'")
            XCTAssertFalse(recognizer.tolerateTruncation)
        }
    }

    func testExpressionParserGivesThisClassAnEscapeReplacer() throws {
        let recognizer = try appRecognizer()
        XCTAssertEqual(recognizer.name, "String")
        XCTAssertEqual(recognizer.escapeSequence, "\\")
        XCTAssertNotNil(recognizer.escapeReplacer)
    }

    // MARK: - Recognizing

    func testTerminatedStrings() throws {
        check(try appRecognizer(), [
            ("\"abc\"", 0, "abc", 5),
            ("x\"abc\"y", 1, "abc", 6),
            ("\"\"", 0, "", 2),
            ("\"ab\"\\n", 0, "ab", 4),
            ("\"\u{1F600}\"", 0, "\u{1F600}", 4),
        ], name: "String")
    }

    func testEscapes() throws {
        check(try appRecognizer(), [
            // The replacer turns \n into a newline and advances past the n.
            ("\"a\\nb\"", 0, "a\nb", 6),
            ("\"\\t\\n\"", 0, "\t\n", 6),
            // The replacer declines q, so the character after the escape is
            // taken literally.
            ("\"a\\qb\"", 0, "aqb", 6),
            ("\"a\\\"b\"", 0, "a\"b", 6),
            ("\"a\\\\b\"", 0, "a\\b", 6),
        ], name: "String")
    }

    func testStringsWithNoEndQuoteAreNotRecognized() throws {
        checkNothing(try appRecognizer(), [
            ("\"abc", 0),
            ("x\"ab", 1),
            ("\"a\\\"b", 0),
            ("\"ab\\", 0),
        ])
    }

    func testNoStringAtThePosition() throws {
        checkNothing(try appRecognizer(), [
            ("abc", 0),
            ("a\"b\"", 0),
            ("\"a\"", 3),
            ("", 0),
        ])
    }

    // An end quote found at the same position as the escape sequence ends
    // the string.
    func testAnEndQuoteThatBeginsWithTheEscapeEndsTheString() throws {
        let recognizer = try makeRecognizer("(", "\\)", escape: "\\")
        check(recognizer, [
            ("(ab\\)", 0, "ab", 5),
            ("(a\\xb\\)", 0, "axb", 7),
            ("(\\)", 0, "", 3),
        ], quoteType: "(", name: "T")
    }

    func testAnEmptyStartQuoteMatchesWhereverInputRemains() throws {
        let recognizer = try makeRecognizer("", ")", escape: nil)
        check(recognizer, [
            ("ab)c", 0, "ab", 3),
            ("ab)c", 1, "b", 3),
            (")", 0, "", 1),
        ], quoteType: "", name: "T")
        checkNothing(recognizer, [
            ("ab)", 3),
            ("abc", 0),
            ("", 0),
        ])
    }

    func testANilStartQuoteActsAsAnEmptyOne() throws {
        let recognizer = try makeRecognizer(nil, ")", escape: nil)
        let (token, position, any) = recognise(recognizer, "ab)c")
        XCTAssertNotNil(any)
        XCTAssertEqual(string(token, "content"), "ab")
        XCTAssertNil(string(token, "quoteType"))
        XCTAssertEqual(position, 3)
        checkNothing(recognizer, [("ab)", 3)])
    }

    // At position 0 a nil string gives an empty searched range, so nothing
    // matches whatever the start quote is.
    func testANilStringAtTheStartGivesNothing() throws {
        checkNothing(try makeRecognizer("", ")", escape: nil), [(nil, 0)])
        checkNothing(try makeRecognizer("\"", "\"", escape: "\\"), [(nil, 0)])
    }

    // The end quote is needed only once the start quote has matched.
    func testANilEndQuoteIsNotNeededWhenTheStartQuoteDoesNotMatch() throws {
        checkNothing(try makeRecognizer("\"", nil, escape: nil), [("abc", 0)])
        checkNothing(iTermQuotedRecognizer(), [("", 0)])
    }

    func testAPositionPastTheEndGivesNothing() throws {
        checkNothing(try makeRecognizer("", ")", escape: nil), [("ab", 5)])
        checkNothing(try makeRecognizer(escape: "\\"), [("\"a\"", 5)])
    }

    func testMultiCharacterQuotes() throws {
        let recognizer = try makeRecognizer("<<", ">>", escape: nil)
        check(recognizer, [
            ("<<ab>>", 0, "ab", 6),
            ("<<a>b>>c", 0, "a>b", 7),
        ], quoteType: "<<", name: "T")
        checkNothing(recognizer, [("<<ab>", 0)])
    }

    func testWithoutAnEscapeSequenceABackslashIsOrdinary() throws {
        check(try makeRecognizer(escape: nil), [
            ("\"a\\\"b\"", 0, "a\\", 4),
        ], name: "T")
    }

    func testWithoutAnEscapeReplacerTheEscapedCharacterIsLiteral() throws {
        check(try makeRecognizer(escape: "\\"), [
            ("\"a\\nb\"", 0, "anb", 6),
            // The escape takes one UTF-16 code unit, half of the emoji; the
            // other half begins the next run, and the halves are joined again.
            ("\"a\\\u{1F600}b\"", 0, "a\u{1F600}b", 7),
        ], name: "T")
    }

    func testReplacerResultIsInsertedBeforeTheCharacterItDidNotConsume() throws {
        let recognizer = try makeRecognizer(escape: "\\")
        recognizer.escapeReplacer = { _, _ in "<E>" }
        check(recognizer, [
            ("\"a\\nb\"", 0, "a<E>nb", 6),
        ], name: "T")
    }

    func testMaximumLengthLimitsTheSearch() throws {
        // The search covers the start quote, the end quote and at most
        // maximumLength characters in between.
        let two = try makeRecognizer(escape: "\\", maximumLength: 2)
        check(two, [
            ("\"ab\"", 0, "ab", 4),
            ("x\"a\"", 1, "a", 4),
        ], name: "T")
        checkNothing(two, [
            ("\"abcdef\"", 0),
            ("\"abc\"", 0),
        ])
        let zero = try makeRecognizer(escape: "\\", maximumLength: 0)
        check(zero, [
            ("\"\"", 0, "", 2),
        ], name: "T")
        checkNothing(zero, [("\"a\"", 0)])
    }
}
