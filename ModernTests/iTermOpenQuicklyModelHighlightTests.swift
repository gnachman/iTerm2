//
//  iTermOpenQuicklyModelHighlightTests.swift
//  ModernTests
//
//  Tests of the letters that iTermOpenQuicklyModel asks its delegate to
//  highlight when a query matches a document. The model matches the query
//  against the lowercased document, but the delegate displays the original
//  document, so the highlighted offsets must be offsets of the original.
//  Lowercasing can change a string's UTF-16 length: U+0130 (capital I with
//  dot above) lowercases to two code units, an i followed by a combining dot.
//
//  The model's header is not visible to Swift, so the class is found by its
//  runtime name and its private scoring method is sent by selector.
//

import XCTest
@testable import iTerm2SharedARC

// Selectors of iTermOpenQuicklyModel that the tests send by name.
@objc private protocol OpenQuicklyModelScoring {
    @objc(setDelegate:)
    func setDelegate(_ delegate: AnyObject?)

    @objc(scoreUsingMatcher:documents:multiplier:name:features:limit:)
    func score(matcher: AnyObject,
               documents: NSArray,
               multiplier: Double,
               name: NSString?,
               features: NSMutableArray?,
               limit: Double) -> Double
}

// A stand-in for the Open Quickly window controller that records the value
// and the highlighted indexes of each display string the model asks for.
private final class RecordingDelegate: NSObject {
    var values = [String]()
    var highlights = [IndexSet]()

    @objc(openQuicklyModelDisplayStringForFeatureNamed:value:highlightedIndexes:)
    func displayString(featureNamed name: NSString?,
                       value: NSString,
                       highlightedIndexes: NSIndexSet?) -> Any {
        values.append(value as String)
        highlights.append((highlightedIndexes as IndexSet?) ?? IndexSet())
        return value
    }

    @objc(openQuicklyModelAttributedStringForDetail:featureName:)
    func attributedString(detail: NSString, featureName: NSString?) -> NSAttributedString {
        return NSAttributedString(string: detail as String)
    }
}

final class iTermOpenQuicklyModelHighlightTests: XCTestCase {
    private struct Result {
        var score: Double
        var value: String?
        var highlight: IndexSet?
    }

    // Scores `documents` for `query` with a multiplier of 1 and a limit
    // high enough never to be reached, and returns the score together with
    // the document and indexes the model passed to its delegate.
    private func score(query: String, documents: [String]) throws -> Result {
        let modelClass = try XCTUnwrap(NSClassFromString("iTermOpenQuicklyModel") as? NSObject.Type)
        let model = modelClass.init()
        let scoring = unsafeBitCast(model, to: OpenQuicklyModelScoring.self)
        let delegate = RecordingDelegate()
        scoring.setDelegate(delegate)
        defer {
            scoring.setDelegate(nil)
        }
        let features = NSMutableArray()
        let matcher = iTermMinimumSubsequenceMatcher(query: query)
        let score = scoring.score(matcher: matcher,
                                  documents: documents as NSArray,
                                  multiplier: 1,
                                  name: "Feature",
                                  features: features,
                                  limit: 100)
        XCTAssertLessThanOrEqual(delegate.values.count, 1)
        return Result(score: score,
                      value: delegate.values.first,
                      highlight: delegate.highlights.first)
    }

    private func assertInRange(_ result: Result,
                               file: StaticString = #filePath,
                               line: UInt = #line) {
        guard let value = result.value, let highlight = result.highlight else {
            return
        }
        let length = (value as NSString).length
        for index in highlight {
            XCTAssertLessThan(index, length,
                              "highlighted index \(index) is past the end of \(value)",
                              file: file, line: line)
        }
    }

    // The lowercased document is “i̇x”, where the x is at offset 2. The
    // original “İx” has only two code units, and its x is at offset 1.
    func testMatchAfterDottedCapitalIAtEndHighlightsLetterOfOriginal() throws {
        let result = try score(query: "x", documents: ["İx"])
        XCTAssertEqual(result.value, "İx")
        assertInRange(result)
        XCTAssertEqual(result.highlight, IndexSet(integer: 1))
    }

    // A match before the end must highlight the matched letter, not the
    // letter after it.
    func testMatchAfterDottedCapitalIInMiddleHighlightsMatchedLetter() throws {
        let result = try score(query: "x", documents: ["İxy"])
        XCTAssertEqual(result.value, "İxy")
        assertInRange(result)
        XCTAssertEqual(result.highlight, IndexSet(integer: 1))
    }

    // A query that matches the dotted capital I itself and a letter after it.
    func testMatchOnDottedCapitalIAndFollowingLetter() throws {
        let result = try score(query: "ix", documents: ["İx"])
        XCTAssertEqual(result.value, "İx")
        assertInRange(result)
        XCTAssertEqual(result.highlight, IndexSet([0, 1]))
    }

    // Both code units of the lowercased dotted I map back to the one code
    // unit of the original.
    func testMatchOnBothUnitsOfLowercasedDottedCapitalI() throws {
        let result = try score(query: "i\u{307}", documents: ["İx"])
        XCTAssertEqual(result.value, "İx")
        assertInRange(result)
        XCTAssertEqual(result.highlight, IndexSet(integer: 0))
    }

    // An emoji is a surrogate pair. After a dotted capital I it sits at
    // offsets 2 and 3 of the lowercased document and at 1 and 2 of the
    // original, and the x after it moves from offset 4 to 3.
    func testSurrogatePairAfterDottedCapitalI() throws {
        let emoji = try score(query: "😀", documents: ["İ😀x"])
        assertInRange(emoji)
        XCTAssertEqual(emoji.highlight, IndexSet([1, 2]))

        let x = try score(query: "x", documents: ["İ😀x"])
        assertInRange(x)
        XCTAssertEqual(x.highlight, IndexSet(integer: 3))
    }

    // The indexes go with the document that matched best, which here is not
    // the last one.
    func testIndexesFollowTheBestDocument() throws {
        let result = try score(query: "x", documents: ["İx", "abc"])
        XCTAssertEqual(result.value, "İx")
        assertInRange(result)
        XCTAssertEqual(result.highlight, IndexSet(integer: 1))
    }

    // The score is computed on the lowercased document, so a match that is
    // a substring of “i̇x” scores 0.5 whether or not lowercasing changed the
    // document's length.
    func testScoreOfDocumentWhoseLengthChangesIsUnchanged() throws {
        XCTAssertEqual(try score(query: "x", documents: ["İx"]).score, 0.5)
        XCTAssertEqual(try score(query: "ix", documents: ["İx"]).score, 1)
    }

    // A document whose lowercasing keeps its length is highlighted at the
    // offsets the matcher found.
    func testDocumentWhoseLengthDoesNotChange() throws {
        let result = try score(query: "wo", documents: ["Hello World"])
        XCTAssertEqual(result.value, "Hello World")
        XCTAssertEqual(result.highlight, IndexSet([6, 7]))
        XCTAssertEqual(result.score, 0.5)

        let exact = try score(query: "hello", documents: ["HELLO"])
        XCTAssertEqual(exact.highlight, IndexSet(0..<5))
        XCTAssertEqual(exact.score, 1)
    }

    // NSString lowercases a capital sigma at the end of a word to the final
    // form ς, which a letter-by-letter lowercasing would not. A document whose
    // length does not change is matched against the lowercasing of the whole
    // string, so the final sigma matches.
    func testFinalSigmaInDocumentWhoseLengthDoesNotChange() throws {
        let result = try score(query: "ς", documents: ["ΟΔΟΣ"])
        XCTAssertEqual(result.value, "ΟΔΟΣ")
        XCTAssertEqual(result.highlight, IndexSet(integer: 3))
    }

    // A match that covers the whole document but has a gap is not an exact
    // match. A match that starts the document and has gaps scores
    // 0.5 / (gaps + 0.5): 1/3 for one gap.
    func testScatteredMatchCoveringTheDocumentIsNotExact() throws {
        let result = try score(query: "ab", documents: ["axb"])
        XCTAssertEqual(result.highlight, IndexSet([0, 2]))
        XCTAssertEqual(result.score, 1.0 / 3.0, accuracy: 1e-12)
    }

    // A match that starts the document but has a gap is not a prefix.
    func testScatteredMatchStartingTheDocumentIsNotAPrefix() throws {
        let result = try score(query: "ab", documents: ["a_bxyz"])
        XCTAssertEqual(result.highlight, IndexSet([0, 2]))
        XCTAssertEqual(result.score, 1.0 / 3.0, accuracy: 1e-12)
        XCTAssertEqual(try score(query: "abc", documents: ["a_b_cxyz"]).score, 0.2, accuracy: 1e-12)
    }

    // A substring ranks above a scattered match that starts the document.
    func testSubstringScoresAboveScatteredMatchAtTheStart() throws {
        XCTAssertGreaterThan(try score(query: "ab", documents: ["xxabxx"]).score,
                             try score(query: "ab", documents: ["a_bxyz"]).score)
        XCTAssertGreaterThan(try score(query: "ws", documents: ["News"]).score,
                             try score(query: "ws", documents: ["Work Server"]).score)
    }

    // Typing the initials of a name's words scores below a substring and
    // above the same letters with as many gaps that do not start a name.
    func testInitialsScores() throws {
        XCTAssertEqual(try score(query: "ws", documents: ["Work Server"]).score, 1.0 / 3.0, accuracy: 1e-12)
        XCTAssertEqual(try score(query: "ws", documents: ["Downloads Sync"]).score, 0.25, accuracy: 1e-12)
        XCTAssertEqual(try score(query: "sv", documents: ["Split Vertically"]).score, 1.0 / 3.0, accuracy: 1e-12)
        XCTAssertEqual(try score(query: "tfs", documents: ["Toggle Full Screen"]).score, 0.2, accuracy: 1e-12)
        XCTAssertEqual(try score(query: "tfs", documents: ["xToggle Full Screen"]).score, 0.5 / 3, accuracy: 1e-12)
    }

    func testInitialsAtTheStartRankAboveTheSameLettersScatteredMidName() throws {
        XCTAssertGreaterThan(try score(query: "ws", documents: ["Work Server"]).score,
                             try score(query: "ws", documents: ["Downloads Sync"]).score)
        XCTAssertGreaterThan(try score(query: "tfs", documents: ["Toggle Full Screen"]).score,
                             try score(query: "tfs", documents: ["xToggle Full Screen"]).score)
    }

    // Contiguous matches keep their scores: 1 for the whole document and 0.9
    // for a prefix.
    func testContiguousExactAndPrefixMatchesKeepTheirScores() throws {
        XCTAssertEqual(try score(query: "ab", documents: ["ab"]).score, 1)
        XCTAssertEqual(try score(query: "ab", documents: ["abxyz"]).score, 0.9)
        XCTAssertEqual(try score(query: "ab", documents: ["xab"]).score, 0.5)
    }

    // The query “İx” lowercases to an i, a combining dot above and an x,
    // matching all of “İx”; the query “ix” matches the i and the x but not
    // the dot between them. That dot is part of the one character İ in the
    // document as shown, so the match has no gap there and is exact.
    func testGapInsideOneCharacterOfTheDocumentIsNotAGap() throws {
        XCTAssertEqual(try score(query: "ix", documents: ["İx"]).score, 1)
        XCTAssertEqual(try score(query: "ix", documents: ["İxyz"]).score, 0.9)
    }

    // A document with no match gets no display string.
    func testNoMatchAddsNoDisplayString() throws {
        let result = try score(query: "q", documents: ["İx"])
        XCTAssertNil(result.value)
        XCTAssertEqual(result.score, 0)
    }
}
