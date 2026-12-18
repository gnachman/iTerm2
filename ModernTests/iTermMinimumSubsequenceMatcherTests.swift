//
//  iTermMinimumSubsequenceMatcherTests.swift
//  ModernTests
//
//  Characterization tests for iTermMinimumSubsequenceMatcher, which Open
//  Quickly uses to find where the letters of a query occur, in order, in a
//  document. The matcher lowercases the query but not the document, works on
//  UTF-16 code units, and answers with the document offsets of the shortest
//  window it finds, or nil when the query cannot be matched.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

final class iTermMinimumSubsequenceMatcherTests: XCTestCase {
    private func offsets(_ query: String?, _ document: String?) -> [Int]? {
        let matcher: iTermMinimumSubsequenceMatcher? = iTermMinimumSubsequenceMatcher(query: query)
        guard let indexes = matcher?.indexSet(forDocument: document) else {
            return nil
        }
        return Array(indexes)
    }

    // MARK: - Runtime interface

    func testClassSelectorsAndProperty() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString("iTermMinimumSubsequenceMatcher"))
        XCTAssertTrue(class_getSuperclass(cls) == NSObject.self)
        for (name, encoding) in [("initWithQuery:", "@24@0:8@16"),
                                 ("indexSetForDocument:", "@24@0:8@16"),
                                 ("query", "@16@0:8"),
                                 ("init", "@16@0:8")] {
            let method = try XCTUnwrap(class_getInstanceMethod(cls, NSSelectorFromString(name)), name)
            let types = try XCTUnwrap(method_getTypeEncoding(method), name)
            XCTAssertEqual(String(cString: types), encoding, name)
        }
        XCTAssertFalse(cls.instancesRespond(to: NSSelectorFromString("setQuery:")))
        let property = try XCTUnwrap(class_getProperty(cls, "query"))
        let rawAttributes = try XCTUnwrap(property_getAttributes(property))
        let attributes = String(cString: rawAttributes).components(separatedBy: ",")
        XCTAssertEqual(attributes.first, "T@\"NSString\"")
        XCTAssertTrue(attributes.contains("R"))
        XCTAssertTrue(attributes.contains("N"))
    }

    func testPlainInitHasNoQueryAndMatchesNothing() {
        let matcher = iTermMinimumSubsequenceMatcher()
        XCTAssertNil(matcher.query)
        XCTAssertNil(matcher.indexSet(forDocument: "abc"))
        XCTAssertNil(matcher.indexSet(forDocument: ""))
    }

    // MARK: - The query

    func testQueryIsKeptAsGiven() {
        let matcher: iTermMinimumSubsequenceMatcher? = iTermMinimumSubsequenceMatcher(query: "AbC")
        XCTAssertEqual(matcher?.query, "AbC")
    }

    func testANilQueryIsKeptAsNilAndMatchesNothing() {
        let matcher: iTermMinimumSubsequenceMatcher? = iTermMinimumSubsequenceMatcher(query: nil)
        XCTAssertNil(matcher?.query)
        XCTAssertNil(matcher?.indexSet(forDocument: "abc"))
    }

    func testAnEmptyQueryMatchesNothing() {
        XCTAssertNil(offsets("", "abc"))
        XCTAssertNil(offsets("", ""))
    }

    // MARK: - Case

    func testTheQueryIsLowercasedButTheDocumentIsNot() {
        XCTAssertEqual(offsets("AB", "ab"), [0, 1])
        XCTAssertNil(offsets("AB", "AB"))
        XCTAssertNil(offsets("ab", "AB"))
    }

    func testAFinalCapitalSigmaInTheQueryBecomesAFinalSmallSigma() {
        // NSString lowercases a capital sigma at the end of a word to the
        // final form U+03C2; Swift's String.lowercased() gives U+03C3.
        XCTAssertEqual(offsets("ΑΣ", "ας"), [0, 1])
        XCTAssertNil(offsets("ΑΣ", "ασ"))
    }

    func testALowercaseMappingThatGrowsAddsQueryLetters() {
        // U+0130 lowercases to "i" followed by U+0307, so the query has two
        // letters to find.
        XCTAssertEqual(offsets("\u{0130}", "xi\u{0307}"), [1, 2])
        XCTAssertNil(offsets("\u{0130}", "i"))
    }

    // MARK: - Matching

    func testALetterMissingFromTheDocumentMeansNoMatch() {
        XCTAssertNil(offsets("abz", "abcdef"))
        XCTAssertNil(offsets("a", ""))
        XCTAssertNil(offsets("a", nil))
    }

    func testTooFewOccurrencesOfARepeatedLetterMeansNoMatch() {
        XCTAssertNil(offsets("aa", "a"))
        XCTAssertNil(offsets("ba", "ab"))
    }

    func testLettersAreFoundInOrderWithGaps() {
        XCTAssertEqual(offsets("ace", "abcde"), [0, 2, 4])
    }

    func testASingleLetterIsFoundAtItsFirstOccurrence() {
        XCTAssertEqual(offsets("a", "babxa"), [1])
    }

    func testTheShortestWindowIsChosen() {
        XCTAssertEqual(offsets("ab", "a__ab"), [3, 4])
        XCTAssertEqual(offsets("abc", "a_b_cabc"), [5, 6, 7])
    }

    func testTheFirstOfTwoEquallyShortWindowsIsChosen() {
        XCTAssertEqual(offsets("ab", "ab_ab"), [0, 1])
    }

    func testAContiguousMatchAfterAMatchWithOneGapIsFound() {
        // "a_b" at offsets 1 to 3 has one gap; the contiguous "ab" at
        // offsets 4 and 5 is shorter and wins.
        XCTAssertEqual(offsets("ab", "xa_bab"), [4, 5])
        XCTAssertEqual(offsets("abc", "ab_cabc"), [4, 5, 6])
    }

    func testTheEarliestContiguousMatchIsReturned() {
        XCTAssertEqual(offsets("ab", "a_babab"), [3, 4])
    }

    func testTheShortestMatchWinsWhenNoneIsContiguous() {
        XCTAssertEqual(offsets("ab", "a__ba_b"), [4, 6])
    }

    func testRepeatedQueryLettersShareTheirOccurrences() {
        XCTAssertEqual(offsets("aba", "aabba"), [1, 2, 4])
    }

    func testOffsetsCountUTF16CodeUnits() {
        XCTAssertEqual(offsets("a", "😀a"), [2])
        XCTAssertEqual(offsets("😀", "x😀"), [1, 2])
    }

    // MARK: - Reuse

    func testOneMatcherAnswersEachDocumentOnItsOwn() {
        let matcher: iTermMinimumSubsequenceMatcher? = iTermMinimumSubsequenceMatcher(query: "ab")
        XCTAssertEqual(matcher?.indexSet(forDocument: "xxab").map { Array($0) }, [2, 3])
        XCTAssertNil(matcher?.indexSet(forDocument: "ba"))
        XCTAssertNil(matcher?.indexSet(forDocument: "xyz"))
        XCTAssertEqual(matcher?.indexSet(forDocument: "a_b").map { Array($0) }, [0, 2])
    }
}
