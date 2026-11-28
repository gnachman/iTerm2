//
//  iTermSwiftyStringRecognizerTests.swift
//  ModernTests
//
//  Characterization tests for iTermSwiftyStringRecognizer, the CoreParse
//  token recognizer that finds a quoted string which may contain
//  interpolated expressions written as \(...), and for the token it makes,
//  iTermSwiftyStringToken. The tokenizer calls the recognizer through the
//  Objective-C runtime, so the tests send recogniseTokenInString: through the
//  CoreParse protocol CPTokenRecogniser. The test bundle does not link
//  CoreParse, so CoreParse classes are named only through the runtime. Positions and lengths are
//  counted in UTF-16 code units.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

final class iTermSwiftyStringRecognizerTests: XCTestCase {
    private func instanceMethodEncoding(_ cls: AnyClass, _ name: String) -> String? {
        guard let method = class_getInstanceMethod(cls, NSSelectorFromString(name)),
              let encoding = method_getTypeEncoding(method) else {
            return nil
        }
        return String(cString: encoding)
    }

    private func makeRecognizer(startQuote: String = "\"",
                                endQuote: String = "\"",
                                tolerateTruncation: Bool) throws -> iTermSwiftyStringRecognizer {
        return try XCTUnwrap(iTermSwiftyStringRecognizer(startQuote: startQuote,
                                                         endQuote: endQuote,
                                                         escapeSequence: "\\",
                                                         maximumLength: UInt(NSNotFound),
                                                         name: "SwiftyString",
                                                         tolerateTruncation: tolerateTruncation))
    }

    // Sends recogniseTokenInString:currentTokenPosition: and returns the
    // token, if any, and the position afterwards.
    private func recognise(_ recognizer: CPTokenRecogniser,
                           _ string: String,
                           from start: UInt = 0) -> (iTermSwiftyStringToken?, UInt, AnyObject?) {
        var position = start
        let token: AnyObject? = recognizer.recogniseToken(in: string, currentTokenPosition: &position)
        return (token as? iTermSwiftyStringToken, position, token)
    }

    // MARK: - The runtime interface

    func testClassesAndSuperclasses() throws {
        let recognizer: AnyClass = try XCTUnwrap(NSClassFromString("iTermSwiftyStringRecognizer"))
        let token: AnyClass = try XCTUnwrap(NSClassFromString("iTermSwiftyStringToken"))
        XCTAssertTrue(recognizer.superclass() === NSClassFromString("iTermQuotedRecognizer"))
        XCTAssertTrue(token.superclass() === NSClassFromString("CPQuotedToken"))
    }

    func testSelectorsAndEncodings() throws {
        let recognizer: AnyClass = try XCTUnwrap(NSClassFromString("iTermSwiftyStringRecognizer"))
        let token: AnyClass = try XCTUnwrap(NSClassFromString("iTermSwiftyStringToken"))
        XCTAssertEqual(instanceMethodEncoding(recognizer,
                                              "initWithStartQuote:endQuote:escapeSequence:maximumLength:name:tolerateTruncation:"),
                       "@60@0:8@16@24@32Q40@48B56")
        XCTAssertEqual(instanceMethodEncoding(recognizer, "tolerateTruncation"), "B16@0:8")
        XCTAssertNil(instanceMethodEncoding(recognizer, "setTolerateTruncation:"))
        XCTAssertEqual(instanceMethodEncoding(recognizer, "recogniseTokenInString:currentTokenPosition:"),
                       "@32@0:8@16^Q24")
        XCTAssertEqual(instanceMethodEncoding(token, "truncated"), "B16@0:8")
        XCTAssertEqual(instanceMethodEncoding(token, "endsWithLiteral"), "B16@0:8")
        XCTAssertEqual(instanceMethodEncoding(token, "truncatedPart"), "@16@0:8")
        // The token's setters are private to the recognizer but exist in the
        // runtime.
        XCTAssertEqual(instanceMethodEncoding(token, "setTruncated:"), "v20@0:8B16")
        XCTAssertEqual(instanceMethodEncoding(token, "setEndsWithLiteral:"), "v20@0:8B16")
        XCTAssertEqual(instanceMethodEncoding(token, "setTruncatedPart:"), "v24@0:8@16")
    }

    func testTolerateTruncationIsWhatTheInitializerWasGiven() throws {
        XCTAssertTrue(try makeRecognizer(tolerateTruncation: true).tolerateTruncation)
        XCTAssertFalse(try makeRecognizer(tolerateTruncation: false).tolerateTruncation)
    }

    // MARK: - Initializers inherited from the superclasses

    func testInheritedInitializerDoesNotTolerateTruncation() throws {
        let recognizer = try XCTUnwrap(iTermSwiftyStringRecognizer(startQuote: "\"",
                                                                   endQuote: "\"",
                                                                   escapeSequence: "\\",
                                                                   maximumLength: 7,
                                                                   name: "N"))
        XCTAssertFalse(recognizer.tolerateTruncation)
        XCTAssertEqual(recognizer.startQuote, "\"")
        XCTAssertEqual(recognizer.endQuote, "\"")
        XCTAssertEqual(recognizer.escapeSequence, "\\")
        XCTAssertEqual(recognizer.maximumLength, 7)
        XCTAssertEqual(recognizer.name, "N")
        XCTAssertNil(recognise(recognizer, "\"abc").2)
    }

    func testClassFactoryMakesTheSubclass() throws {
        let made = iTermSwiftyStringRecognizer.quotedRecogniser(withStartQuote: "'",
                                                                endQuote: "'",
                                                                escapeSequence: nil,
                                                                maximumLength: 3,
                                                                name: "F")
        let recognizer = try XCTUnwrap(made as? iTermSwiftyStringRecognizer)
        XCTAssertFalse(recognizer.tolerateTruncation)
        XCTAssertEqual(recognizer.startQuote, "'")
        XCTAssertEqual(recognizer.name, "F")
    }

    func testPlainInitLeavesEverythingEmpty() {
        let recognizer = iTermSwiftyStringRecognizer()
        XCTAssertFalse(recognizer.tolerateTruncation)
        XCTAssertNil(recognizer.startQuote)
        XCTAssertNil(recognizer.name)
    }

    func testKeyedArchiveRoundTripDropsTolerateTruncation() throws {
        let original = try makeRecognizer(tolerateTruncation: true)
        let data = try NSKeyedArchiver.archivedData(withRootObject: original, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        let decoded = try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey)
                                    as? iTermSwiftyStringRecognizer)
        XCTAssertFalse(decoded.tolerateTruncation)
        XCTAssertEqual(decoded.startQuote, "\"")
        XCTAssertEqual(decoded.name, "SwiftyString")
    }

    // MARK: - Recognizing complete strings

    func testCompleteStrings() throws {
        let recognizer = try makeRecognizer(tolerateTruncation: false)
        // (input, start, expected content, expected position afterwards)
        let cases: [(String, UInt, String, UInt)] = [
            ("\"abc\" rest", 0, "abc", 5),
            ("\"\"", 0, "", 2),
            ("f(\"hi\")", 2, "hi", 6),
            ("\"a\\\"b\"", 0, "a\\\"b", 6),
            ("\"a\\(b)c\"x", 0, "a\\(b)c", 8),
            ("\"\u{1F600}\"", 0, "\u{1F600}", 4),
        ]
        for (input, start, content, end) in cases {
            let (token, position, _) = recognise(recognizer, input, from: start)
            let found = try XCTUnwrap(token, "for \(input)")
            XCTAssertEqual(found.content, content, "for \(input)")
            XCTAssertEqual(position, end, "for \(input)")
            XCTAssertEqual(found.quoteType, "\"", "for \(input)")
            XCTAssertEqual(found.name, "SwiftyString", "for \(input)")
            XCTAssertFalse(found.truncated, "for \(input)")
            XCTAssertFalse(found.endsWithLiteral, "for \(input)")
            XCTAssertNil(found.truncatedPart, "for \(input)")
        }
    }

    func testNoStringAtThePosition() throws {
        let recognizer = try makeRecognizer(tolerateTruncation: true)
        for (input, start) in [("abc", UInt(0)), (" \"a\"", 0), ("ab", 2), ("", 0)] {
            let (_, position, token) = recognise(recognizer, input, from: start)
            XCTAssertNil(token, "for \(input)")
            XCTAssertEqual(position, start, "for \(input)")
        }
    }

    func testUnterminatedStringIsRejectedWhenTruncationIsNotTolerated() throws {
        let recognizer = try makeRecognizer(tolerateTruncation: false)
        for input in ["\"abc", "\"ab\\(foo", "\"x\\(a)yz"] {
            let (_, position, token) = recognise(recognizer, input)
            XCTAssertNil(token, "for \(input)")
            XCTAssertEqual(position, 0, "for \(input)")
        }
    }

    func testStartAndEndQuoteLengthsAdvanceThePosition() throws {
        let longStart = try makeRecognizer(startQuote: "@\"", endQuote: "\"", tolerateTruncation: false)
        let (token1, position1, _) = recognise(longStart, "@\"hi\"")
        XCTAssertEqual(try XCTUnwrap(token1).content, "hi")
        XCTAssertEqual(try XCTUnwrap(token1).quoteType, "@\"")
        XCTAssertEqual(position1, 5)

        // The string still ends at an unescaped double quote. Only the
        // position counts the end quote's length, so it can pass the end of
        // the input.
        let longEnd = try makeRecognizer(startQuote: "\"", endQuote: "xyz", tolerateTruncation: false)
        let (token2, position2, _) = recognise(longEnd, "\"hi\"")
        XCTAssertEqual(try XCTUnwrap(token2).content, "hi")
        XCTAssertEqual(position2, 6)
    }

    func testEmptyStartQuoteNeverMatches() throws {
        let recognizer = try makeRecognizer(startQuote: "", endQuote: "\"", tolerateTruncation: true)
        let (_, position, token) = recognise(recognizer, "abc\"")
        XCTAssertNil(token)
        XCTAssertEqual(position, 0)
    }

    // MARK: - Truncated strings

    func testTruncatedStrings() throws {
        let recognizer = try makeRecognizer(tolerateTruncation: true)
        // (input, content, position afterwards, ends with literal, truncated part)
        let cases: [(String, String, UInt, Bool, String)] = [
            ("\"abc", "abc", 5, true, "abc"),
            ("\"ab\\(foo", "ab\\(foo", 9, false, "foo"),
            ("\"x\\(a)yz", "x\\(a)yz", 9, true, "yz"),
        ]
        for (input, content, end, endsWithLiteral, truncatedPart) in cases {
            let (token, position, _) = recognise(recognizer, input)
            let found = try XCTUnwrap(token, "for \(input)")
            XCTAssertEqual(found.content, content, "for \(input)")
            XCTAssertEqual(position, end, "for \(input)")
            // The recognizer never sets truncated, so it stays false even
            // for a string that was cut off. See
            // docs/swift-migration/bugs/2-wrong-behavior-swifty-string-token-never-truncated.md.
            XCTAssertFalse(found.truncated, "for \(input)")
            XCTAssertEqual(found.endsWithLiteral, endsWithLiteral, "for \(input)")
            XCTAssertEqual(found.truncatedPart, truncatedPart, "for \(input)")
            XCTAssertEqual(found.quoteType, "\"", "for \(input)")
            XCTAssertEqual(found.name, "SwiftyString", "for \(input)")
        }
    }

    func testCompleteStringIsNotTruncatedWhenTruncationIsTolerated() throws {
        let recognizer = try makeRecognizer(tolerateTruncation: true)
        let (token, position, _) = recognise(recognizer, "\"a\\(b)\" x")
        let found = try XCTUnwrap(token)
        XCTAssertEqual(found.content, "a\\(b)")
        XCTAssertEqual(position, 7)
        XCTAssertFalse(found.truncated)
        XCTAssertFalse(found.endsWithLiteral)
        XCTAssertNil(found.truncatedPart)
    }
}
