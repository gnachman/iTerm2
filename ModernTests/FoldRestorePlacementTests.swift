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
/// Reads lines only one at a time.
private class CountingLineDataSource: NSObject, iTermTextDataSource {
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

    fileprivate func line(_ line: Int32) -> ScreenCharArray {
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

/// Also reads the EOLs of many lines at once.
private final class EnumeratingLineDataSource: CountingLineDataSource {
    private(set) var eolEnumerations = 0
    private(set) var eolsEnumerated = 0

    @objc(enumerateEOLsOfLinesInRange:block:)
    func enumerateEOLsOfLines(in range: NSRange, block: (Int32) -> Void) {
        eolEnumerations += 1
        for y in range.lowerBound..<range.upperBound {
            eolsEnumerated += 1
            block(line(Int32(y)).eol)
        }
    }
}

final class FoldRestorePlacementTests: XCTestCase {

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

    private func assertReadsInBulk(_ dataSource: EnumeratingLineDataSource,
                                   rows: Int,
                                   file: StaticString = #filePath,
                                   line: UInt = #line) {
        XCTAssertEqual(dataSource.fullLineFetches + dataSource.lineFetchesIgnoringLineAttribute, 0,
                       "Lines must not be read one at a time", file: file, line: line)
        XCTAssertLessThanOrEqual(dataSource.eolEnumerations, 20, file: file, line: line)
        XCTAssertLessThanOrEqual(dataSource.eolsEnumerated, 2 * rows + 1000, file: file, line: line)
    }

    /// Two thousand one-row lines, and a thousand objects spread over them. Placing them must
    /// read the EOLs of the lines about once, in a few bulk reads.
    func testPlacingManySavedObjectsReadsTheRestoredLinesOnceInBulk() {
        let lineCount = 2000
        let objectCount = 1000
        let dataSource = EnumeratingLineDataSource(eols: Array(repeating: EOL_HARD, count: lineCount))
        let objects = (0..<objectCount).map {
            savedObject(verticalAdvance: Int32($0 * 2), horizontalAdvance: 3)
        }

        let placer = SavedIntervalTreeObjectPlacer(baseLine: 0, dataSource: dataSource)
        let ranges = objects.map { placer.absCoordRange(for: $0) }

        for (i, range) in ranges.enumerated() {
            XCTAssertEqual(range.start.y, Int64(i * 2))
            XCTAssertEqual(range.start.x, 3)
        }
        assertReadsInBulk(dataSource, rows: lineCount)
    }

    /// One raw line two thousand rows long, and a thousand objects spread along it. Placing them
    /// must read the EOLs of its rows about once, in a few bulk reads.
    func testPlacingManySavedObjectsInOneLongLineReadsItOnceInBulk() {
        let rowCount = 2000
        let objectCount = 1000
        let eols = Array(repeating: EOL_SOFT, count: rowCount - 1) + [EOL_HARD]
        let dataSource = EnumeratingLineDataSource(eols: eols)
        let objects = (0..<objectCount).map {
            savedObject(verticalAdvance: 0, horizontalAdvance: Int32($0 * 2 * 10 + 3))
        }

        let placer = SavedIntervalTreeObjectPlacer(baseLine: 0, dataSource: dataSource)
        let ranges = objects.map { placer.absCoordRange(for: $0) }

        for (i, range) in ranges.enumerated() {
            XCTAssertEqual(range.start.y, Int64(i * 2))
            XCTAssertEqual(range.start.x, 3)
        }
        assertReadsInBulk(dataSource, rows: rowCount)
    }

    /// Objects only near the top of a long fold must not read the whole fold.
    func testPlacingObjectsNearTheTopReadsOnlyTheTop() {
        let dataSource = EnumeratingLineDataSource(eols: Array(repeating: EOL_HARD, count: 100_000))
        let placer = SavedIntervalTreeObjectPlacer(baseLine: 0, dataSource: dataSource)

        let range = placer.absCoordRange(for: savedObject(verticalAdvance: 5, horizontalAdvance: 0))

        XCTAssertEqual(range.start.y, 5)
        XCTAssertLessThan(dataSource.eolsEnumerated, 1000)
    }

    /// A saved coordinate far below the restored lines, as a damaged saved fold could have, must
    /// not take time or memory in proportion to how far below it is.
    func testPlacingAnObjectFarBelowTheRestoredLinesIsCheap() {
        let dataSource = EnumeratingLineDataSource(eols: Array(repeating: EOL_HARD, count: 4))
        let placer = SavedIntervalTreeObjectPlacer(baseLine: 0, dataSource: dataSource)

        let range = placer.absCoordRange(for: savedObject(verticalAdvance: 1_000_000,
                                                          horizontalAdvance: 0))

        XCTAssertEqual(range.start.y, 1_000_000)
        assertReadsInBulk(dataSource, rows: 4)
    }

    /// The placement the code before the placer computed, one object at a time, for a data source
    /// that gives empty lines with hard EOLs past its last line: a raw line runs to its first hard
    /// EOL or the last line, and a row holds one cell less when it ends with a split double-width
    /// character.
    private func referencePlacement(verticalAdvance: Int32,
                                    horizontalAdvance: Int32,
                                    open: Bool,
                                    eols: [Int32],
                                    width: Int32 = 10) -> VT100GridAbsCoord {
        func eol(_ y: Int64) -> Int32 {
            return y < eols.count ? eols[Int(y)] : EOL_HARD
        }
        var y = Int64(0)
        for _ in 0..<max(0, verticalAdvance) {
            var end = y
            while end + 1 < eols.count && eol(end) != EOL_HARD {
                end += 1
            }
            y = end + 1
        }
        var remaining = horizontalAdvance
        while true {
            let length = eol(y) == EOL_DWC ? width - 1 : width
            if length > remaining || (open && remaining == length) {
                break
            }
            remaining -= length
            y += 1
        }
        return VT100GridAbsCoord(x: remaining, y: y)
    }

    /// Raw lines with soft, double-width-character and hard EOLs, ending with a soft one. Every
    /// object is placed as the code before the placer placed it, including at row boundaries, at
    /// zero, at negative advances, for open and closed ends, and past the end of a raw line and of
    /// the data source. Both with a data source that reads EOLs in bulk and one that reads lines
    /// only one at a time.
    func testPlacementMatchesTheOneObjectAtATimeWalk() {
        for eols in [[EOL_SOFT, EOL_DWC, EOL_SOFT, EOL_HARD, EOL_HARD, EOL_SOFT, EOL_HARD],
                     [EOL_SOFT, EOL_DWC, EOL_HARD, EOL_SOFT, EOL_SOFT]] {
            // With lines scrolled off the top, the restored lines begin at the first line held.
            let sources = [(CountingLineDataSource(eols: eols), Int64(0)),
                           (EnumeratingLineDataSource(eols: eols), Int64(0)),
                           (CountingLineDataSource(eols: eols, overflow: 100), Int64(100)),
                           (EnumeratingLineDataSource(eols: eols, overflow: 100), Int64(100))]
            for (dataSource, baseLine) in sources {
                let placer = SavedIntervalTreeObjectPlacer(baseLine: baseLine, dataSource: dataSource)
                for v: Int32 in 0...5 {
                    for h: Int32 in [-15, -1, 0, 1, 9, 10, 11, 19, 20, 29, 30, 39, 40, 45, 70, 100] {
                        let range = placer.absCoordRange(for: savedObject(verticalAdvance: v,
                                                                          horizontalAdvance: h))
                        let start = referencePlacement(verticalAdvance: v, horizontalAdvance: h,
                                                       open: false, eols: eols)
                        let end = referencePlacement(verticalAdvance: v, horizontalAdvance: h,
                                                     open: true, eols: eols)
                        let context = "\(type(of: dataSource)) base \(baseLine) \(eols) v=\(v) h=\(h)"
                        XCTAssertEqual(range.start.x, start.x, "\(context) start")
                        XCTAssertEqual(range.start.y, start.y + baseLine, "\(context) start")
                        XCTAssertEqual(range.end.x, end.x, "\(context) end")
                        XCTAssertEqual(range.end.y, end.y + baseLine, "\(context) end")
                    }
                }
                // Only the EOLs are needed, so no line is fetched with its line attribute derived.
                XCTAssertEqual(dataSource.fullLineFetches, 0, "\(type(of: dataSource)) base \(baseLine)")
            }
        }
    }

    /// A saved horizontal advance far past the restored lines, as a damaged saved fold could
    /// have, must not take time or memory in proportion to its size, nor overflow.
    func testPlacingAnObjectFarAlongPastTheRestoredLinesIsCheap() {
        let dataSource = EnumeratingLineDataSource(eols: Array(repeating: EOL_SOFT, count: 4))
        let placer = SavedIntervalTreeObjectPlacer(baseLine: 0, dataSource: dataSource)

        let range = placer.absCoordRange(for: savedObject(verticalAdvance: 0,
                                                          horizontalAdvance: Int32.max))

        // Each of the four lines and every row after them holds ten cells.
        XCTAssertEqual(range.start.y, Int64(Int32.max / 10))
        XCTAssertEqual(range.start.x, Int32.max % 10)
        assertReadsInBulk(dataSource, rows: 4)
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

    /// Folds lines that wrap, some at a double-width character, with marks on rows in the
    /// middle of raw lines, then unfolds. Each mark must go back to its own row and column.
    func testUnfoldPutsMarksBackOnWrappedLines() {
        let harness = TerminalTestHarness(width: 10, height: 4)
        for i in 0..<12 {
            harness.appendText("line \(i) " + String(repeating: "x", count: 3 * i % 17) + "中中")
            harness.newline()
        }
        harness.sync()

        var firstLine = Int64(0)
        var markCoords = [VT100GridAbsCoord]()
        harness.screen.performBlock(joinedThreads: { _, mutableState, _ in
            let overflow = mutableState.cumulativeScrollbackOverflow
            // Start the fold at the first row of a raw line.
            var y = Int32(4)
            while y > 0 && mutableState.screenCharArray(forLine: y - 1).eol != EOL_HARD {
                y -= 1
            }
            firstLine = overflow + Int64(y)
            let lastLine = overflow + Int64(mutableState.numberOfLines()) - 6
            let foldedEOLs = (y..<Int32(lastLine - overflow)).map { mutableState.screenCharArray(forLine: $0).eol }
            XCTAssertTrue(foldedEOLs.contains(EOL_DWC),
                          "Setup: some folded row should end with a split double-width character")
            markCoords = stride(from: firstLine + 1, to: lastLine, by: 3).map {
                VT100GridAbsCoord(x: Int32($0 % 5), y: $0)
            }
            for coord in markCoords {
                let mark = VT100ScreenMark()
                let interval = mutableState.interval(for: VT100GridAbsCoordRangeMake(coord.x, coord.y,
                                                                                    coord.x + 1, coord.y))
                mutableState.mutableIntervalTree().add(mark, with: interval)
            }
        })
        XCTAssertGreaterThanOrEqual(markCoords.count, 4, "Setup: there should be marks to restore")
        guard let lastMark = markCoords.last else {
            return
        }

        let range = NSRange(location: Int(firstLine), length: Int(lastMark.y - firstLine + 2))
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

        var restored = [VT100GridAbsCoord]()
        harness.screen.performBlock(joinedThreads: { _, mutableState, _ in
            restored = mutableState.intervalTree.allObjects().compactMap { obj -> VT100GridAbsCoord? in
                guard obj is VT100ScreenMark,
                      let interval = obj.entry?.interval else {
                    return nil
                }
                return mutableState.absCoordRange(for: interval).start
            }.sorted { $0.y < $1.y }
        })
        XCTAssertEqual(restored.map { "\($0.x),\($0.y)" }, markCoords.map { "\($0.x),\($0.y)" })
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
