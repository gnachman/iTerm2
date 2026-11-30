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

    // A document with no match gets no display string.
    func testNoMatchAddsNoDisplayString() throws {
        let result = try score(query: "q", documents: ["İx"])
        XCTAssertNil(result.value)
        XCTAssertEqual(result.score, 0)
    }
}
