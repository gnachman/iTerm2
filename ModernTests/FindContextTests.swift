//
//  FindContextTests.swift
//  ModernTests
//
//  Characterization tests for FindContext, the state object that LineBuffer
//  reads and updates while it searches one block at a time.
//

import XCTest
@testable import iTerm2SharedARC

final class FindContextTests: XCTestCase {
    // A string long enough, and outside ASCII, so that Foundation stores it
    // as a real heap object rather than a tagged pointer. A weak reference to
    // a tagged pointer never becomes nil, so lifetime checks need this.
    private let longText = String(repeating: "é", count: 40)

    // Reads the substring property through its Objective-C getter, so the
    // test sees the exact object the context stores instead of a Swift
    // String bridged from it.
    private func storedSubstring(_ context: FindContext) -> NSString? {
        let getter = #selector(getter: FindContext.substring)
        return context.perform(getter)?.takeUnretainedValue() as? NSString
    }

    // Calls the substring setter with a given object, so that a mutable
    // string reaches the setter as itself instead of as a bridged copy.
    private func setSubstring(_ context: FindContext, _ value: NSString?) {
        context.perform(#selector(setter: FindContext.substring), with: value)
    }

    // MARK: - Defaults

    func testANewContextHasItsDefaultValues() {
        let context = FindContext()
        XCTAssertEqual(context.absBlockNum, 0)
        XCTAssertNil(context.substring)
        XCTAssertEqual(context.options.rawValue, 0)
        XCTAssertEqual(context.mode, .smartCaseSensitivity)
        XCTAssertEqual(context.dir, 0)
        XCTAssertEqual(context.offset, 0)
        XCTAssertEqual(context.stopAt, 0)
        XCTAssertEqual(context.status, .Searching)
        XCTAssertEqual(context.matchLength, 0)
        XCTAssertNil(context.results)
        XCTAssertFalse(context.hasWrapped)
        XCTAssertEqual(context.maxTime, 0.1)
        XCTAssertEqual(context.progress, 0)
        XCTAssertFalse(context.includesPartialLastLine)
        XCTAssertEqual(context.initialStart.x, 0)
        XCTAssertEqual(context.initialStart.y, 0)
        XCTAssertFalse(context.forceMainScreen)
        XCTAssertEqual(context.lastAbsPositionsSearched.location, 0)
        XCTAssertEqual(context.lastAbsPositionsSearched.length, 0)
        XCTAssertNil(context.multiLineSearchState)
    }

    // MARK: - Setting and reading back

    func testScalarPropertiesReadBackWhatWasSetIncludingBoundaryValues() {
        let context = FindContext()
        context.absBlockNum = Int32.min
        context.options = [.optBackwards, .multipleResults, .oneResultPerRawLine,
                           .optEmptyQueryMatches, .optMultiLine]
        context.mode = .caseInsensitiveRegex
        context.dir = -1
        context.offset = -1
        context.stopAt = Int32.max
        context.status = .NotFound
        context.matchLength = Int32.max
        context.hasWrapped = true
        context.maxTime = 0
        context.includesPartialLastLine = true
        context.initialStart = VT100GridAbsCoord(x: Int32.max, y: Int64.max)
        context.forceMainScreen = true
        context.lastAbsPositionsSearched = NSRange(location: NSNotFound, length: Int.max)

        XCTAssertEqual(context.absBlockNum, Int32.min)
        XCTAssertEqual(context.options.rawValue, 31)
        XCTAssertEqual(context.mode, .caseInsensitiveRegex)
        XCTAssertEqual(context.dir, -1)
        XCTAssertEqual(context.offset, -1)
        XCTAssertEqual(context.stopAt, Int32.max)
        XCTAssertEqual(context.status, .NotFound)
        XCTAssertEqual(context.matchLength, Int32.max)
        XCTAssertTrue(context.hasWrapped)
        XCTAssertEqual(context.maxTime, 0)
        XCTAssertTrue(context.includesPartialLastLine)
        XCTAssertEqual(context.initialStart.x, Int32.max)
        XCTAssertEqual(context.initialStart.y, Int64.max)
        XCTAssertTrue(context.forceMainScreen)
        XCTAssertEqual(context.lastAbsPositionsSearched.location, NSNotFound)
        XCTAssertEqual(context.lastAbsPositionsSearched.length, Int.max)
    }

    func testSubstringIsCopiedSoLaterChangesToTheOriginalDoNotShow() {
        let context = FindContext()
        let original = NSMutableString(string: "abc")
        setSubstring(context, original)
        original.append("d")

        XCTAssertEqual(context.substring, "abc")
        XCTAssertFalse(storedSubstring(context) === original)

        setSubstring(context, nil)
        XCTAssertNil(context.substring)
    }

    func testResultsAndMultiLineStateAreKeptByReferenceNotCopied() {
        let context = FindContext()
        let results = NSMutableArray()
        let state = LineBlockMultiLineSearchState()
        context.results = results
        context.multiLineSearchState = state
        results.add(ResultRange(position: 3, length: 4))

        XCTAssertTrue(context.results === results)
        XCTAssertEqual(context.results?.count, 1)
        XCTAssertTrue(context.multiLineSearchState === state)
    }

    // MARK: - iTermFindContextReading and NSCopying

    func testConformsToFindContextReadingAndReadsThroughIt() {
        let context = FindContext()
        let results = NSMutableArray()
        context.results = results
        context.hasWrapped = true
        context.progress = 0.75
        context.includesPartialLastLine = true

        XCTAssertTrue(context.conforms(to: iTermFindContextReading.self))
        XCTAssertTrue(context.conforms(to: NSCopying.self))
        let reader: iTermFindContextReading = context
        XCTAssertTrue(reader.results === results)
        XCTAssertTrue(reader.hasWrapped)
        XCTAssertEqual(reader.progress, 0.75)
        XCTAssertTrue(reader.includesPartialLastLine)
    }

    // MARK: - copyFromFindContext:

    // Fills every property of a context with a value that differs from the
    // default, so a property that is not copied is easy to spot.
    private func populatedContext() -> FindContext {
        let context = FindContext()
        context.absBlockNum = 7
        context.substring = "needle"
        context.options = [.multipleResults, .optMultiLine]
        context.mode = .caseSensitiveRegex
        context.dir = -1
        context.offset = 11
        context.stopAt = 13
        context.status = .Matched
        context.matchLength = 5
        context.results = NSMutableArray(array: [ResultRange(position: 1, length: 2)])
        context.hasWrapped = true
        context.maxTime = 0.5
        context.progress = 0.25
        context.includesPartialLastLine = true
        context.initialStart = VT100GridAbsCoord(x: 2, y: 3)
        context.forceMainScreen = true
        context.lastAbsPositionsSearched = NSRange(location: 17, length: 19)
        context.multiLineSearchState = LineBlockMultiLineSearchState()
        return context
    }

    func testCopyFromFindContextCopiesEachCopiedProperty() {
        let source = populatedContext()
        let destination = FindContext()
        destination.copy(from: source)

        XCTAssertEqual(destination.absBlockNum, 7)
        XCTAssertEqual(destination.substring, "needle")
        XCTAssertEqual(destination.options, [.multipleResults, .optMultiLine])
        XCTAssertEqual(destination.mode, .caseSensitiveRegex)
        XCTAssertEqual(destination.dir, -1)
        XCTAssertEqual(destination.offset, 11)
        XCTAssertEqual(destination.stopAt, 13)
        XCTAssertEqual(destination.status, .Matched)
        XCTAssertEqual(destination.matchLength, 5)
        XCTAssertTrue(destination.hasWrapped)
        XCTAssertEqual(destination.maxTime, 0.5)
        XCTAssertEqual(destination.lastAbsPositionsSearched.location, 17)
        XCTAssertEqual(destination.lastAbsPositionsSearched.length, 19)
        XCTAssertTrue(destination.multiLineSearchState === source.multiLineSearchState)
    }

    func testCopyFromFindContextSharesTheResultsArray() {
        let source = populatedContext()
        let destination = FindContext()
        destination.copy(from: source)

        XCTAssertTrue(destination.results === source.results)
        source.results?.add(ResultRange(position: 5, length: 1))
        XCTAssertEqual(destination.results?.count, 2)
    }

    func testCopyFromFindContextLeavesFourPropertiesAlone() {
        let source = populatedContext()
        let destination = FindContext()
        destination.progress = 0.5
        destination.includesPartialLastLine = false
        destination.initialStart = VT100GridAbsCoord(x: 9, y: 10)
        destination.forceMainScreen = false
        destination.copy(from: source)

        XCTAssertEqual(destination.progress, 0.5)
        XCTAssertFalse(destination.includesPartialLastLine)
        XCTAssertEqual(destination.initialStart.x, 9)
        XCTAssertEqual(destination.initialStart.y, 10)
        XCTAssertFalse(destination.forceMainScreen)
    }

    // MARK: - copy and copyWithZone:

    func testCopyReturnsADistinctContextWithTheCopiedValues() {
        let source = populatedContext()
        let copy: FindContext = source.copy()

        XCTAssertFalse(copy === source)
        XCTAssertEqual(copy.absBlockNum, 7)
        XCTAssertEqual(copy.substring, "needle")
        XCTAssertEqual(copy.status, .Matched)
        XCTAssertTrue(copy.results === source.results)
        // The four properties copyFromFindContext: does not copy keep the
        // defaults of a new context.
        XCTAssertEqual(copy.progress, 0)
        XCTAssertFalse(copy.includesPartialLastLine)
        XCTAssertEqual(copy.initialStart.x, 0)
        XCTAssertFalse(copy.forceMainScreen)
    }

    func testCopyWithZoneThroughNSCopyingReturnsACopiedContext() {
        let source = populatedContext()
        let copied = (source as NSCopying).copy(with: nil)
        guard let copy = copied as? FindContext else {
            XCTFail("copyWithZone: returned \(type(of: copied)), not a FindContext")
            return
        }
        XCTAssertFalse(copy === source)
        XCTAssertEqual(copy.absBlockNum, 7)
        XCTAssertEqual(copy.offset, 11)
        XCTAssertEqual(copy.maxTime, 0.5)
        XCTAssertTrue(copy.multiLineSearchState === source.multiLineSearchState)
    }

    // MARK: - reset and removeResults

    func testResetClearsSubstringResultsAndMultiLineStateOnly() {
        let context = populatedContext()
        context.reset()

        XCTAssertNil(context.substring)
        XCTAssertNil(context.results)
        XCTAssertNil(context.multiLineSearchState)
        XCTAssertEqual(context.absBlockNum, 7)
        XCTAssertEqual(context.offset, 11)
        XCTAssertEqual(context.status, .Matched)
        XCTAssertEqual(context.options, [.multipleResults, .optMultiLine])
        XCTAssertTrue(context.hasWrapped)
        XCTAssertEqual(context.progress, 0.25)
    }

    func testRemoveResultsEmptiesTheSameArrayInPlace() {
        let context = FindContext()
        let results = NSMutableArray(array: [ResultRange(position: 1, length: 1),
                                             ResultRange(position: 2, length: 1)])
        context.results = results
        let copy: FindContext = context.copy()
        context.removeResults()

        XCTAssertTrue(context.results === results)
        XCTAssertEqual(results.count, 0)
        // A copy shares the array, so it sees the removal too.
        XCTAssertEqual(copy.results?.count, 0)

        // With no results array, removeResults does nothing.
        let empty = FindContext()
        empty.removeResults()
        XCTAssertNil(empty.results)
    }

    // MARK: - Descriptions

    private func withoutAddresses(_ string: String) -> String {
        return string.replacingOccurrences(of: "0x[0-9a-f]+",
                                           with: "ADDR",
                                           options: .regularExpression)
    }

    func testBriefDescriptionListsTheSearchStateAndTheResultCount() {
        let context = populatedContext()
        context.results?.add(ResultRange(position: 4, length: 2))
        context.options = [.optBackwards, .optEmptyQueryMatches]
        context.status = .NotFound

        XCTAssertEqual(withoutAddresses(context.briefDescription),
                       "<FindContext: ADDR absBlockNum=7 substring=needle options=9 dir=-1 " +
                       "offset=11 stopAt=13 status=2 matchLength=5 results.count=2 hasWrapped=1 " +
                       "maxTime=0.5 searched={17, 19}>")

        // The description prints the raw values of the options and the status,
        // so the test pins them too.
        XCTAssertEqual(FindOptions.optBackwards.rawValue, 1)
        XCTAssertEqual(FindOptions.multipleResults.rawValue, 2)
        XCTAssertEqual(FindOptions.oneResultPerRawLine.rawValue, 4)
        XCTAssertEqual(FindOptions.optEmptyQueryMatches.rawValue, 8)
        XCTAssertEqual(FindOptions.optMultiLine.rawValue, 16)
        XCTAssertEqual(FindContextStatus.Searching.rawValue, 0)
        XCTAssertEqual(FindContextStatus.Matched.rawValue, 1)
        XCTAssertEqual(FindContextStatus.NotFound.rawValue, 2)
    }

    func testDescriptionPrintsTheResultsArrayItself() {
        let context = FindContext()
        context.results = NSMutableArray()

        XCTAssertEqual(withoutAddresses(context.description),
                       "<FindContext: ADDR absBlockNum=0 substring=(null) options=0 dir=0 " +
                       "offset=0 stopAt=0 status=0 matchLength=0 results=(\n) hasWrapped=0 " +
                       "maxTime=0.1 searched={0, 0}>")
    }

    // MARK: - Lifetimes

    func testDeallocReleasesResultsSubstringAndMultiLineState() {
        weak var weakResults: NSMutableArray?
        weak var weakSubstring: NSString?
        weak var weakState: LineBlockMultiLineSearchState?
        autoreleasepool {
            let context = FindContext()
            let results = NSMutableArray()
            let state = LineBlockMultiLineSearchState()
            context.results = results
            context.multiLineSearchState = state
            setSubstring(context, NSMutableString(string: longText))
            weakResults = results
            weakState = state
            weakSubstring = storedSubstring(context)
            XCTAssertNotNil(weakSubstring)
        }
        XCTAssertNil(weakResults)
        XCTAssertNil(weakSubstring)
        XCTAssertNil(weakState)
    }

    func testReplacingTheSubstringReleasesThePreviousOne() {
        let context = FindContext()
        weak var weakOld: NSString?
        autoreleasepool {
            setSubstring(context, NSMutableString(string: longText))
            weakOld = storedSubstring(context)
            XCTAssertNotNil(weakOld)
            setSubstring(context, "other" as NSString)
        }
        XCTAssertNil(weakOld)
        XCTAssertEqual(context.substring, "other")
    }
}
