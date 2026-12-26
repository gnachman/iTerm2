//
//  FoldRestorePlacementTests.swift
//  ModernTests
//
//  Unfolding puts the interval tree objects that were in the fold back on the restored lines.
//  These tests check that they go back where they were when lines have scrolled off the top of a
//  limited scrollback, and that putting back many objects walks the restored lines once.
//

import XCTest
@testable import iTerm2SharedARC

/// A data source whose lines are empty and end with the given EOLs. It counts how lines are
/// fetched.
private final class CountingLineDataSource: NSObject, iTermTextDataSource {
    private let gridWidth: Int32
    private let overflow: Int64
    private let screenCharArrays: [ScreenCharArray]
    private(set) var fullLineFetches = 0
    private(set) var lineFetchesIgnoringLineAttribute = 0

    init(eols: [Int32], width: Int32 = 10, overflow: Int64 = 0) {
        gridWidth = width
        self.overflow = overflow
        screenCharArrays = eols.map { eol in
            var buffer = [screen_char_t](repeating: screen_char_t(), count: Int(width) + 1)
            buffer[Int(width)].code = unichar(eol)
            return buffer.withUnsafeBufferPointer { pointer in
                ScreenCharArray(copyOfLine: pointer.baseAddress!,
                                length: width,
                                continuation: buffer[Int(width)])
            }
        }
        super.init()
    }

    func resetCounts() {
        fullLineFetches = 0
        lineFetchesIgnoringLineAttribute = 0
    }

    private func line(_ line: Int32) -> ScreenCharArray {
        guard line >= 0, Int(line) < screenCharArrays.count else {
            return ScreenCharArray.emptyLine(ofLength: gridWidth)
        }
        return screenCharArrays[Int(line)]
    }

    func width() -> Int32 {
        return gridWidth
    }

    func numberOfLines() -> Int32 {
        return Int32(screenCharArrays.count)
    }

    func totalScrollbackOverflow() -> Int64 {
        return overflow
    }

    func screenCharArray(forLine line: Int32) -> ScreenCharArray {
        fullLineFetches += 1
        return self.line(line)
    }

    @objc(screenCharArrayIgnoringLineAttributeForLine:)
    func screenCharArrayIgnoringLineAttribute(forLine line: Int32) -> ScreenCharArray {
        lineFetchesIgnoringLineAttribute += 1
        return self.line(line)
    }

    func screenCharArray(atScreenIndex index: Int32) -> ScreenCharArray {
        return line(index)
    }

    func externalAttributeIndex(forLine y: Int32) -> (any iTermExternalAttributeIndexReading)? {
        return nil
    }

    func fetchLine(_ line: Int32, block: (ScreenCharArray) -> Any?) -> Any? {
        return block(self.line(line))
    }

    func date(forLine line: Int32) -> Date? {
        return nil
    }

    func commandMark(at coord: VT100GridCoord,
                     mustHaveCommand: Bool,
                     range: UnsafeMutablePointer<VT100GridWindowedRange>?) -> (any VT100ScreenMarkReading)? {
        return nil
    }

    func metadata(onLine lineNumber: Int32) -> iTermImmutableMetadata {
        return iTermImmutableMetadataDefault()
    }

    func isFirstLine(ofBlock lineNumber: Int32) -> Bool {
        return false
    }
}

final class FoldRestorePlacementTests: XCTestCase {

    // MARK: - Row count of a raw line

    /// Absolute line 100 is the first line held, and it wraps twice before its hard EOL.
    func testRowCountForRawLineIsRightAfterScrollbackHasOverflowed() {
        let dataSource = CountingLineDataSource(eols: [EOL_SOFT, EOL_SOFT, EOL_HARD, EOL_HARD],
                                                overflow: 100)
        let extractor = iTermTextExtractor(dataSource: dataSource)
        XCTAssertEqual(extractor.rowCountForRawLineEncompassing(withAbsY: 100), 3)
        XCTAssertEqual(extractor.rowCountForRawLineEncompassing(withAbsY: 101), 2)
        XCTAssertEqual(extractor.rowCountForRawLineEncompassing(withAbsY: 103), 1)
    }

    /// Deciding where a raw line ends needs only each row's EOL, so it must not fetch rows in the
    /// way that also works out their line attribute from their external attributes.
    func testFindingTheEndOfARawLineDoesNotFetchFullLines() {
        let dataSource = CountingLineDataSource(eols: [EOL_SOFT, EOL_SOFT, EOL_HARD, EOL_HARD])
        let extractor = iTermTextExtractor(dataSource: dataSource)
        XCTAssertEqual(extractor.rowCountForRawLineEncompassing(withAbsY: 0), 3)
        XCTAssertEqual(extractor.cellCountInWrappedLine(withAbsY: 1), 10)
        XCTAssertEqual(dataSource.fullLineFetches, 0)
        XCTAssertGreaterThan(dataSource.lineFetchesIgnoringLineAttribute, 0)
    }

    // MARK: - Placing saved objects

    private func savedObject(verticalAdvance: Int32,
                             horizontalAdvance: Int32) -> SavedIntervalTreeObject {
        let coord: [AnyHashable: Any] = ["v": verticalAdvance, "h": horizontalAdvance]
        let dict: [AnyHashable: Any] = [
            "object": VT100ScreenMark().dictionaryValueWithTypeInformation(),
            "start": coord,
            "end": coord
        ]
        return SavedIntervalTreeObject(dictionaryValue: dict)!
    }

    /// Two thousand one-row lines, and a thousand objects spread over them. Placing them must
    /// walk the lines about once, not once per object.
    func testPlacingManySavedObjectsWalksTheRestoredLinesOnce() {
        let lineCount = 2000
        let objectCount = 1000
        let dataSource = CountingLineDataSource(eols: Array(repeating: EOL_HARD, count: lineCount))
        let extractor = iTermTextExtractor(dataSource: dataSource)
        let objects = (0..<objectCount).map {
            savedObject(verticalAdvance: Int32($0 * 2), horizontalAdvance: 3)
        }

        let placer = SavedIntervalTreeObjectPlacer(baseLine: 0, extractor: extractor)
        let ranges = objects.map { placer.absCoordRange(for: $0) }

        for (i, range) in ranges.enumerated() {
            XCTAssertEqual(range.start.y, Int64(i * 2))
            XCTAssertEqual(range.start.x, 3)
        }
        let fetches = dataSource.fullLineFetches + dataSource.lineFetchesIgnoringLineAttribute
        XCTAssertLessThan(fetches, 10 * (lineCount + objectCount))
    }

    /// One raw line two thousand rows long, and a thousand objects spread along it. Finding each
    /// object's row must not walk the line from its start once per object.
    func testPlacingManySavedObjectsInOneLongLineWalksItOnce() {
        let rowCount = 2000
        let objectCount = 1000
        let eols = Array(repeating: EOL_SOFT, count: rowCount - 1) + [EOL_HARD]
        let dataSource = CountingLineDataSource(eols: eols)
        let extractor = iTermTextExtractor(dataSource: dataSource)
        let objects = (0..<objectCount).map {
            savedObject(verticalAdvance: 0, horizontalAdvance: Int32($0 * 2 * 10 + 3))
        }

        let placer = SavedIntervalTreeObjectPlacer(baseLine: 0, extractor: extractor)
        let ranges = objects.map { placer.absCoordRange(for: $0) }

        for (i, range) in ranges.enumerated() {
            XCTAssertEqual(range.start.y, Int64(i * 2))
            XCTAssertEqual(range.start.x, 3)
        }
        let fetches = dataSource.fullLineFetches + dataSource.lineFetchesIgnoringLineAttribute
        XCTAssertLessThan(fetches, 10 * (rowCount + objectCount))
    }

    /// A saved coordinate far below the restored lines, as a damaged saved fold could have, must
    /// not take time or memory in proportion to how far below it is.
    func testPlacingAnObjectFarBelowTheRestoredLinesIsCheap() {
        let dataSource = CountingLineDataSource(eols: Array(repeating: EOL_HARD, count: 4))
        let extractor = iTermTextExtractor(dataSource: dataSource)
        let placer = SavedIntervalTreeObjectPlacer(baseLine: 0, extractor: extractor)

        let range = placer.absCoordRange(for: savedObject(verticalAdvance: 1_000_000,
                                                          horizontalAdvance: 0))

        XCTAssertEqual(range.start.y, 1_000_000)
        let fetches = dataSource.fullLineFetches + dataSource.lineFetchesIgnoringLineAttribute
        XCTAssertLessThan(fetches, 100)
    }

    /// The placement the code before the placer computed, one object at a time, for a data source
    /// that gives empty lines with hard EOLs past its last line.
    private func referencePlacement(verticalAdvance: Int32,
                                    horizontalAdvance: Int32,
                                    open: Bool,
                                    extractor: iTermTextExtractor) -> VT100GridAbsCoord {
        var y = Int64(0)
        for _ in 0..<verticalAdvance {
            y += Int64(max(0, extractor.rowCountForRawLineEncompassing(withAbsY: y)))
        }
        var remaining = horizontalAdvance
        while true {
            let length = extractor.cellCountInWrappedLine(withAbsY: y)
            if length > remaining || (open && remaining == length) {
                break
            }
            remaining -= length
            y += 1
        }
        return VT100GridAbsCoord(x: remaining, y: y)
    }

    /// Raw lines with soft, double-width-character and hard EOLs. Every object is placed as the
    /// code before the placer placed it, including at row boundaries, at zero, at negative
    /// advances, for open and closed ends, and past the end of a raw line and of the data source.
    func testPlacementMatchesTheOneObjectAtATimeWalk() {
        let eols = [EOL_SOFT, EOL_DWC, EOL_SOFT, EOL_HARD, EOL_HARD, EOL_SOFT, EOL_HARD]
        let dataSource = CountingLineDataSource(eols: eols)
        let extractor = iTermTextExtractor(dataSource: dataSource)
        let placer = SavedIntervalTreeObjectPlacer(baseLine: 0, extractor: extractor)
        for v: Int32 in 0...5 {
            for h: Int32 in [-15, -1, 0, 1, 9, 10, 11, 19, 20, 29, 30, 39, 40, 45, 70, 100] {
                let range = placer.absCoordRange(for: savedObject(verticalAdvance: v,
                                                                  horizontalAdvance: h))
                let start = referencePlacement(verticalAdvance: v, horizontalAdvance: h,
                                               open: false, extractor: extractor)
                let end = referencePlacement(verticalAdvance: v, horizontalAdvance: h,
                                             open: true, extractor: extractor)
                XCTAssertEqual(range.start.x, start.x, "v=\(v) h=\(h) start")
                XCTAssertEqual(range.start.y, start.y, "v=\(v) h=\(h) start")
                XCTAssertEqual(range.end.x, end.x, "v=\(v) h=\(h) end")
                XCTAssertEqual(range.end.y, end.y, "v=\(v) h=\(h) end")
            }
        }
    }

    /// A saved horizontal advance far past the restored lines, as a damaged saved fold could
    /// have, must not take time or memory in proportion to its size, nor overflow.
    func testPlacingAnObjectFarAlongPastTheRestoredLinesIsCheap() {
        let dataSource = CountingLineDataSource(eols: Array(repeating: EOL_SOFT, count: 4))
        let extractor = iTermTextExtractor(dataSource: dataSource)
        let placer = SavedIntervalTreeObjectPlacer(baseLine: 0, extractor: extractor)

        let range = placer.absCoordRange(for: savedObject(verticalAdvance: 0,
                                                          horizontalAdvance: Int32.max))

        // Each of the four lines and every row after them holds ten cells.
        XCTAssertEqual(range.start.y, Int64(Int32.max / 10))
        XCTAssertEqual(range.start.x, Int32.max % 10)
        let fetches = dataSource.fullLineFetches + dataSource.lineFetchesIgnoringLineAttribute
        XCTAssertLessThan(fetches, 100)
    }

    // MARK: - Line attribute

    /// A raw line whose stored line attribute is the default but whose external attributes all
    /// say double width. Its rows report double width when fetched in full, and the stored default
    /// when fetched for their characters and EOL only.
    func testFetchingARowWithoutDerivingTheLineAttributeKeepsTheStoredOne() {
        let width = Int32(10)
        let length = 30
        let eaIndex = iTermExternalAttributeIndex()
        eaIndex.setAttributes(iTermExternalAttribute(lineAttribute: .doubleWidth)!,
                              at: 0,
                              count: Int32(length))
        var metadata = iTermMetadataDefault()
        iTermMetadataSetExternalAttributes(&metadata, eaIndex)
        defer {
            iTermMetadataRelease(metadata)
        }
        let block = LineBlock(rawBufferSize: 1024, absoluteBlockNumber: 0)
        let cells = [screen_char_t](repeating: screen_char_t(), count: length)
        cells.withUnsafeBufferPointer { pointer in
            XCTAssertTrue(block.appendLine(pointer.baseAddress!,
                                           length: Int32(length),
                                           partial: false,
                                           width: width,
                                           metadata: iTermMetadataMakeImmutable(metadata),
                                           continuation: screen_char_t()))
        }

        func lineAttribute(row: Int32, derive: Bool) -> iTermLineAttribute? {
            return block.screenCharArrayForWrappedLine(withWrapWidth: width,
                                                       lineNum: row,
                                                       paddedTo: width,
                                                       eligibleForDWC: false,
                                                       deriveLineAttribute: derive)?.metadata.lineAttribute
        }
        XCTAssertEqual(lineAttribute(row: 1, derive: true), .doubleWidth)
        XCTAssertEqual(lineAttribute(row: 1, derive: false), .singleWidth)
    }

    // MARK: - Unfolding with limited scrollback

    /// Folds lines after many have scrolled off the top of a limited scrollback, with marks on
    /// lines inside the fold, then unfolds. Each mark must go back to its own line.
    func testUnfoldPutsMarksBackOnTheirLinesAfterScrollbackHasOverflowed() {
        let harness = TerminalTestHarness(width: 20, height: 4)
        harness.screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.maxScrollbackLines = 30
            mutableState.linebuffer.setMaxLines(30)
        })
        for i in 0..<100 {
            harness.appendText("line \(i)")
            harness.newline()
        }
        harness.sync()

        var overflow = Int64(0)
        var firstLine = Int64(0)
        var markLines = [Int64]()
        harness.screen.performBlock(joinedThreads: { _, mutableState, _ in
            overflow = mutableState.cumulativeScrollbackOverflow
            firstLine = overflow + Int64(mutableState.numberOfLines()) - 12
            markLines = [firstLine + 1, firstLine + 3, firstLine + 5]
            for y in markLines {
                let mark = VT100ScreenMark()
                let interval = mutableState.interval(for: VT100GridAbsCoordRangeMake(0, y, 4, y))
                mutableState.mutableIntervalTree().add(mark, with: interval)
            }
        })
        XCTAssertGreaterThan(overflow, 0, "Setup: scrollback should have overflowed")

        let range = NSRange(location: Int(firstLine), length: 6)
        harness.screen.foldAbsLineRange(range)
        harness.screen.waitForQueuedTokensForTesting()
        harness.screen.performBlock(joinedThreads: { _, mutableState, _ in
            let objects = mutableState.intervalTree.allObjects()
            XCTAssertTrue(objects.contains { $0 is FoldMark }, "Setup: the lines should be folded")
            XCTAssertFalse(objects.contains { $0 is VT100ScreenMark },
                           "Setup: the fold should hold the marks")
        })
        XCTAssertTrue(harness.screen.removeFolds(in: range, completion: nil))
        harness.screen.waitForQueuedTokensForTesting()

        var restoredLines = [Int64]()
        harness.screen.performBlock(joinedThreads: { _, mutableState, _ in
            restoredLines = mutableState.intervalTree.allObjects().compactMap { obj -> Int64? in
                guard obj is VT100ScreenMark,
                      let interval = obj.entry?.interval else {
                    return nil
                }
                return mutableState.absCoordRange(for: interval).start.y
            }.sorted()
        })
        XCTAssertEqual(restoredLines, markLines)
    }
}

/// An attribute that counts how often its line attribute is read.
private final class CountingExternalAttribute: iTermExternalAttribute {
    private(set) var lineAttributeReads = 0

    override var lineAttribute: iTermLineAttribute {
        lineAttributeReads += 1
        return super.lineAttribute
    }
}

final class UniformLineAttributeTests: XCTestCase {
    private func index(_ attributes: [iTermExternalAttribute]) -> iTermExternalAttributeIndex {
        let index = iTermExternalAttributeIndex()
        for (i, attribute) in attributes.enumerated() {
            index.setAttributes(attribute, at: Int32(i), count: 1)
        }
        return index
    }

    private var doubleWidth: iTermExternalAttribute {
        return iTermExternalAttribute(lineAttribute: .doubleWidth)!
    }

    private var underlined: iTermExternalAttribute {
        return iTermExternalAttribute(underlineColor: VT100TerminalColorValue(),
                                      url: nil,
                                      blockIDList: nil,
                                      controlCode: nil)
    }

    func testEmptyIndexIsSingleWidth() {
        XCTAssertEqual(iTermExternalAttributeIndex().uniformLineAttribute(), .singleWidth)
    }

    func testAllDoubleWidthIsDoubleWidth() {
        XCTAssertEqual(index(Array(repeating: doubleWidth, count: 5)).uniformLineAttribute(),
                       .doubleWidth)
    }

    func testOneSingleWidthCellMakesItSingleWidth() {
        XCTAssertEqual(index([doubleWidth, doubleWidth, underlined, doubleWidth]).uniformLineAttribute(),
                       .singleWidth)
    }

    func testMixedLineAttributesAreSingleWidth() {
        let top = iTermExternalAttribute(lineAttribute: .doubleHeightTop)!
        XCTAssertEqual(index([doubleWidth, top]).uniformLineAttribute(), .singleWidth)
    }

    /// A line full of attributes that are not about the line, such as underline colors, is single
    /// width. Finding that out must not read every attribute.
    func testSingleWidthAttributesAreNotAllRead() {
        let counting = CountingExternalAttribute()
        let plain = underlined
        let attributes = (0..<1000).map { $0 % 2 == 0 ? counting : plain }
        XCTAssertEqual(index(attributes).uniformLineAttribute(), .singleWidth)
        XCTAssertLessThanOrEqual(counting.lineAttributeReads, 1)
    }
}
