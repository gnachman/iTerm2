//
//  NSStringCommonAdditionsTests.swift
//  ModernTests
//
//  Covers -[NSString stringByRemovingEnclosingBrackets] and
//  -[NSString stringByDroppingLastCharacters:] as Swift code calls them.
//  NSStringCommonAdditionsObjCTests.m covers the cases that need individual
//  UTF-16 code units or object identity.
//

import XCTest
@testable import iTerm2SharedARC

final class NSStringCommonAdditionsTests: XCTestCase {

    private func unbracketed(_ string: String) -> String {
        return (string as NSString).removingEnclosingBrackets() as String
    }

    private func dropping(_ count: Int, from string: String) -> String {
        return (string as NSString).droppingLastCharacters(count) as String
    }

    // MARK: - stringByRemovingEnclosingBrackets

    func testEveryBracketPairIsRemoved() {
        let pairs: [(String, String)] = [
            ("(", ")"), ("<", ">"), ("[", "]"), ("{", "}"),
            ("'", "'"), ("\"", "\""),
            ("（", "）"), ("［", "］"), ("｛", "｝"), ("【", "】"),
            ("《", "》"), ("〈", "〉"), ("「", "」"), ("『", "』"),
            ("“", "”"), ("‘", "’")
        ]
        for (open, close) in pairs {
            XCTAssertEqual(unbracketed(open + "x" + close), "x", "pair \(open) \(close)")
            XCTAssertEqual(unbracketed(open + close), "", "pair \(open) \(close)")
        }
    }

    func testReversedOrMismatchedPairIsKept() {
        XCTAssertEqual(unbracketed(")x("), ")x(")
        XCTAssertEqual(unbracketed("(x]"), "(x]")
        XCTAssertEqual(unbracketed("「x』"), "「x』")
        XCTAssertEqual(unbracketed("”x“"), "”x“")
    }

    func testShortStrings() {
        XCTAssertEqual(unbracketed(""), "")
        XCTAssertEqual(unbracketed("("), "(")
        XCTAssertEqual(unbracketed("'"), "'")
        XCTAssertEqual(unbracketed("x"), "x")
    }

    func testNestedBracketsAreRemovedRepeatedly() {
        XCTAssertEqual(unbracketed("(([「x」]))"), "x")
        XCTAssertEqual(unbracketed("\"a\"b\""), "a\"b")
    }

    // The brackets are tested on the string with whitespace (any Unicode space
    // and tab, but not newlines) trimmed, but
    // one code unit is cut from each end of the untrimmed string. With
    // whitespace at an end, that end loses a whitespace character instead of
    // its bracket.
    func testWhitespaceAroundBracketsCutsWhitespace() {
        XCTAssertEqual(unbracketed(" (x) "), "x")
        XCTAssertEqual(unbracketed(" (x)"), "(x")
        XCTAssertEqual(unbracketed("(x) "), "x)")
        XCTAssertEqual(unbracketed("  (x)"), " (x")
        XCTAssertEqual(unbracketed("\t(x)"), "(x")
        XCTAssertEqual(unbracketed("\u{3000}「x」"), "「x")
    }

    // Newlines are not in the whitespace set, so they hide the bracket.
    func testNewlineIsNotTrimmed() {
        XCTAssertEqual(unbracketed("\n(x)"), "\n(x)")
        XCTAssertEqual(unbracketed("(x)\n"), "(x)\n")
    }

    // U+2329 and U+232A are canonically equivalent to U+3008 and U+3009 (〈 and
    // 〉). When the receiver is a native Swift string bridged to NSString, its
    // prefix and suffix tests compare by canonical equivalence, so the pair is
    // removed. A string made by Foundation compares literally and keeps the
    // pair; NSStringCommonAdditionsObjCTests covers that case.
    func testCanonicallyEquivalentBracketsAreMatched() {
        XCTAssertEqual(unbracketed("\u{2329}x\u{232A}"), "x")
    }

    // A combining mark after the closing bracket makes the last code unit the
    // mark, so the bracket is not found.
    func testCombiningMarkAfterClosingBracketKeepsBrackets() {
        let input = "(x)\u{0301}"
        XCTAssertEqual(Array(unbracketed(input).utf16), Array(input.utf16))
    }

    func testBracketsAroundCharacterOutsideBMP() {
        XCTAssertEqual(unbracketed("(\u{1F600})"), "\u{1F600}")
    }

    func testCharacterOutsideBMPIsNotABracket() {
        // U+1F675 is a heavy quotation mark ornament outside the BMP.
        XCTAssertEqual(unbracketed("\u{1F675}x\u{1F675}"), "\u{1F675}x\u{1F675}")
    }

    // MARK: - stringByDroppingLastCharacters:

    func testDroppingFewerThanLength() {
        XCTAssertEqual(dropping(2, from: "abcdef"), "abcd")
        XCTAssertEqual(dropping(1, from: "ab"), "a")
    }

    func testDroppingZeroKeepsString() {
        XCTAssertEqual(dropping(0, from: "abc"), "abc")
    }

    func testDroppingLengthOrMoreGivesEmptyString() {
        XCTAssertEqual(dropping(3, from: "abc"), "")
        XCTAssertEqual(dropping(4, from: "abc"), "")
        XCTAssertEqual(dropping(Int.max, from: "abc"), "")
    }

    func testDroppingNegativeCountGivesEmptyString() {
        XCTAssertEqual(dropping(-1, from: "abc"), "")
        XCTAssertEqual(dropping(Int.min, from: "abc"), "")
    }

    func testDroppingFromEmptyString() {
        XCTAssertEqual(dropping(0, from: ""), "")
        XCTAssertEqual(dropping(1, from: ""), "")
        XCTAssertEqual(dropping(-1, from: ""), "")
    }

    func testDroppingCountsUTF16Units() {
        // U+1F600 is two UTF-16 units, so dropping two removes it entirely.
        XCTAssertEqual(dropping(2, from: "a\u{1F600}"), "a")
        // The precomposed é is one unit and the decomposed one is two.
        XCTAssertEqual(dropping(1, from: "x\u{00E9}"), "x")
        XCTAssertEqual(dropping(1, from: "xe\u{0301}"), "xe")
    }
}
