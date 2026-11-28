//
//  iTermTruncatedQuotedRecognizerTests.swift
//  ModernTests
//
//  Characterization tests for iTermTruncatedQuotedRecognizer, a CoreParse
//  quoted-string recognizer that also accepts a string with no end quote,
//  taking everything up to the end of the input (or of the maximum length)
//  as its content. The function call suggester uses it to tokenize a call
//  the user is still typing. The tokenizer calls the recognizer through the
//  Objective-C runtime, so the tests send recogniseTokenInString: through the
//  CoreParse protocol CPTokenRecogniser. The test bundle does not link
//  CoreParse, so CoreParse classes are named only through the runtime and
//  the tokens are read with key-value coding. Positions are counted in
//  UTF-16 code units.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

final class iTermTruncatedQuotedRecognizerTests: XCTestCase {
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

    // The recognizer the expression parser makes for string literals, with
    // its escape replacer, which turns \n, \t and the like into control
    // characters and advances past the letter.
    private func appRecognizer() throws -> iTermTruncatedQuotedRecognizer {
        let recognizer = iTermExpressionParser.stringRecognizer(with: iTermTruncatedQuotedRecognizer.self)
        return try XCTUnwrap(recognizer as? iTermTruncatedQuotedRecognizer)
    }

    private func makeRecognizer(_ startQuote: String = "\"",
                                _ endQuote: String = "\"",
                                escape: String?,
                                maximumLength: UInt = UInt(NSNotFound)) throws -> iTermTruncatedQuotedRecognizer {
        let made = iTermTruncatedQuotedRecognizer.quotedRecogniser(withStartQuote: startQuote,
                                                                   endQuote: endQuote,
                                                                   escapeSequence: escape,
                                                                   maximumLength: maximumLength,
                                                                   name: "T")
        return try XCTUnwrap(made as? iTermTruncatedQuotedRecognizer)
    }

    // Sends recogniseTokenInString:currentTokenPosition: and returns the
    // token, if any, and the position afterwards.
    private func recognise(_ recognizer: CPTokenRecogniser,
                           _ string: String,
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
                       quoteType: String = "\"",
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

    // MARK: - The runtime interface

    func testClassAndSelectors() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString("iTermTruncatedQuotedRecognizer"))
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
        let made = iTermTruncatedQuotedRecognizer.quotedRecogniser(withStartQuote: "<", endQuote: ">", name: "A")
        let recognizer = try XCTUnwrap(made as? iTermTruncatedQuotedRecognizer)
        XCTAssertEqual(recognizer.startQuote, "<")
        XCTAssertEqual(recognizer.endQuote, ">")
        XCTAssertNil(recognizer.escapeSequence)
        XCTAssertEqual(recognizer.maximumLength, UInt(NSNotFound))
        XCTAssertEqual(recognizer.name, "A")
    }

    func testFourArgumentFactory() throws {
        let made = iTermTruncatedQuotedRecognizer.quotedRecogniser(withStartQuote: "<",
                                                                   endQuote: ">",
                                                                   escapeSequence: "%",
                                                                   name: "B")
        let recognizer = try XCTUnwrap(made as? iTermTruncatedQuotedRecognizer)
        XCTAssertEqual(recognizer.startQuote, "<")
        XCTAssertEqual(recognizer.endQuote, ">")
        XCTAssertEqual(recognizer.escapeSequence, "%")
        XCTAssertEqual(recognizer.maximumLength, UInt(NSNotFound))
        XCTAssertEqual(recognizer.name, "B")
    }

    func testFiveArgumentFactory() throws {
        let made = iTermTruncatedQuotedRecognizer.quotedRecogniser(withStartQuote: "<",
                                                                   endQuote: ">",
                                                                   escapeSequence: "%",
                                                                   maximumLength: 9,
                                                                   name: "C")
        let recognizer = try XCTUnwrap(made as? iTermTruncatedQuotedRecognizer)
        XCTAssertEqual(recognizer.startQuote, "<")
        XCTAssertEqual(recognizer.endQuote, ">")
        XCTAssertEqual(recognizer.escapeSequence, "%")
        XCTAssertEqual(recognizer.maximumLength, 9)
        XCTAssertEqual(recognizer.name, "C")
        XCTAssertNil(recognizer.escapeReplacer)
    }

    func testExpressionParserMakesThisClassWithAnEscapeReplacer() throws {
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

    func testUnterminatedStringsRunToTheEnd() throws {
        check(try appRecognizer(), [
            ("\"abc", 0, "abc", 4),
            ("x\"ab", 1, "ab", 4),
            ("\"a\\\"b", 0, "a\"b", 5),
            // Escapes are only interpreted while an end quote remains ahead,
            // so with no end quote at all the rest is taken as it is.
            ("\"a\\nb", 0, "a\\nb", 5),
            ("\"ab\\", 0, "ab\\", 4),
        ], name: "String")
    }

    func testNoStringAtThePosition() throws {
        let recognizer = try appRecognizer()
        for (input, start) in [("abc", UInt(0)), ("a\"b\"", 0), ("\"a\"", 3), ("", 0)] {
            let (_, position, token) = recognise(recognizer, input, from: start)
            XCTAssertNil(token, "for \(input)")
            XCTAssertEqual(position, start, "for \(input)")
        }
    }

    func testMultiCharacterQuotes() throws {
        check(try makeRecognizer("<<", ">>", escape: nil), [
            ("<<ab>>", 0, "ab", 6),
            ("<<a>b>>c", 0, "a>b", 7),
            ("<<ab>", 0, "ab>", 5),
        ], quoteType: "<<", name: "T")
    }

    func testWithoutAnEscapeSequenceABackslashIsOrdinary() throws {
        check(try makeRecognizer(escape: nil), [
            ("\"a\\\"b\"", 0, "a\\", 4),
        ], name: "T")
    }

    func testWithoutAnEscapeReplacerTheEscapedCharacterIsLiteral() throws {
        check(try makeRecognizer(escape: "\\"), [
            ("\"a\\nb\"", 0, "anb", 6),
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
        check(try makeRecognizer(escape: "\\", maximumLength: 2), [
            ("\"abcdef\"", 0, "abc", 4),
            ("\"ab\"", 0, "ab", 4),
            ("x\"abcdef\"", 1, "abc", 5),
        ], name: "T")
        check(try makeRecognizer(escape: "\\", maximumLength: 0), [
            ("\"a\"", 0, "a", 2),
        ], name: "T")
    }
}
