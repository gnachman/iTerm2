//
//  LineBufferCopyMinimumLinesTests.swift
//  ModernTests
//
//  -[LineBuffer copyWithMinimumLines:atWidth:] used to copy every block and then remove the ones
//  it didn't need. These tests check that it copies only the blocks it keeps and that the result
//  matches what the old way produced: a copy of the block array followed by -removeFirstBlocks:.
//

import XCTest
@testable import iTerm2SharedARC

final class LineBufferCopyMinimumLinesTests: XCTestCase {
    private struct Scenario {
        let name: String
        var blockSize: Int32 = 128
        var lines = 120
        var width: Int32 = 80
        var minLines: Int32 = 20
        var warmWidths: [Int32] = [80]
        var wide = false
        var maxLines: Int32?
        var appendAfterWarming = 0
        var partialLastLine = false
        var cursorX: Int32?
        var bidi = false
        var resizing = false
        var expectDroppedBlocks = true

        init(_ name: String, _ configure: (inout Scenario) -> Void = { _ in }) {
            self.name = name
            configure(&self)
        }
    }

    private func line(_ i: Int, wide: Bool, eol: Int32) -> ScreenCharArray {
        // screenCharArrayWithDefaultStyle makes the character before each "-" double width. At
        // width 21 the third one straddles the edge of the first row.
        let text = String(format: "row %05d abcd", i) + (wide ? "W-W-W-W-" : "") + "efghijklmnopqrstuvwxyz"
        return screenCharArrayWithDefaultStyle(text, eol: eol)
    }

    private func makeBuffer(_ s: Scenario) -> LineBuffer {
        let lb = LineBuffer(blockSize: s.blockSize)
        lb.maintainBidiInfo = s.bidi
        if s.wide {
            lb.mayHaveDoubleWidthCharacter = true
        }
        lb.testOnly_lineBlockArray().resizing = s.resizing
        let total = s.lines + s.appendAfterWarming
        func append(_ range: Range<Int>) {
            for i in range {
                let partial = s.partialLastLine && i == total - 1
                lb.append(line(i, wide: s.wide, eol: partial ? EOL_SOFT : EOL_HARD), width: s.width)
            }
        }
        append(0..<s.lines)
        if let maxLines = s.maxLines {
            lb.setMaxLines(maxLines)
            _ = lb.dropExcessLines(withWidth: s.width)
        }
        for width in s.warmWidths {
            _ = lb.numLines(withWidth: width)
        }
        // Lines appended now change the tail block after its cached values were computed.
        append(s.lines..<total)
        if let cursorX = s.cursorX {
            lb.setCursor(cursorX)
        }
        return lb
    }

    private func encodedState(_ lb: LineBuffer) -> NSDictionary {
        let encoder = iTermMutableDictionaryEncoderAdapter.encoder()
        lb.encode(encoder, maxLines: Int.max)
        return encoder.mutableDictionary
    }

    // Compares two block arrays through their public queries, which read the cumulative sum caches.
    private func assertSameBlocksAndCaches(_ actual: iTermLineBlockArray,
                                           _ expected: iTermLineBlockArray,
                                           widths: [Int32],
                                           _ message: String) {
        XCTAssertEqual(actual.count, expected.count, message)
        XCTAssertEqual(actual, expected, "block contents: \(message)")
        XCTAssertEqual(actual.cachedWidths(), expected.cachedWidths(), message)

        // A copy may bring its head and tail values up to date lazily, so ask for the line count at
        // each cached width before comparing the caches' contents.
        let cachedWidths = actual.cachedWidths().map { $0.int32Value }.sorted()
        for width in cachedWidths {
            XCTAssertEqual(actual.numberOfWrappedLines(forWidth: width),
                           expected.numberOfWrappedLines(forWidth: width),
                           "width \(width): \(message)")
        }
        XCTAssertEqual(actual.dumpForCrashlog, expected.dumpForCrashlog, message)

        XCTAssertEqual(actual.numberOfRawLines(), expected.numberOfRawLines(), message)
        let count = Int(actual.count)
        for i in 0...count {
            XCTAssertEqual(actual.rawSpaceUsed(inRangeOfBlocks: NSRange(location: 0, length: i)),
                           expected.rawSpaceUsed(inRangeOfBlocks: NSRange(location: 0, length: i)),
                           message)
            XCTAssertEqual(actual.rawSpaceUsed(inRangeOfBlocks: NSRange(location: i, length: count - i)),
                           expected.rawSpaceUsed(inRangeOfBlocks: NSRange(location: i, length: count - i)),
                           message)
        }

        for width in widths {
            let numLines = actual.numberOfWrappedLines(forWidth: width)
            XCTAssertEqual(numLines, expected.numberOfWrappedLines(forWidth: width), "width \(width): \(message)")
            for lineNumber in 0..<min(numLines, expected.numberOfWrappedLines(forWidth: width)) {
                var actualRemainder = Int32(-1)
                var expectedRemainder = Int32(-1)
                XCTAssertEqual(actual.index(ofBlockContainingLineNumber: lineNumber, width: width, remainder: &actualRemainder),
                               expected.index(ofBlockContainingLineNumber: lineNumber, width: width, remainder: &expectedRemainder),
                               "line \(lineNumber) width \(width): \(message)")
                XCTAssertEqual(actualRemainder, expectedRemainder, "line \(lineNumber) width \(width): \(message)")
            }
            for i in 0...count {
                XCTAssertEqual(actual.numberOfWrappedLines(forWidth: width, upToBlockAt: i),
                               expected.numberOfWrappedLines(forWidth: width, upToBlockAt: i),
                               "block \(i) width \(width): \(message)")
            }
            let rawSpaceUsed = Int64(actual.rawSpaceUsed())
            XCTAssertEqual(rawSpaceUsed, Int64(expected.rawSpaceUsed()), message)
            for position in 0...rawSpaceUsed {
                var actualValues = (Int32(-1), Int32(-1), Int32(-1))
                var expectedValues = (Int32(-1), Int32(-1), Int32(-1))
                let actualBlock = actual.testOnly_fast_firstBlockContainingPosition(position,
                                                                                    width: width,
                                                                                    remainder: &actualValues.0,
                                                                                    blockOffset: &actualValues.1,
                                                                                    index: &actualValues.2)
                let expectedBlock = expected.testOnly_fast_firstBlockContainingPosition(position,
                                                                                        width: width,
                                                                                        remainder: &expectedValues.0,
                                                                                        blockOffset: &expectedValues.1,
                                                                                        index: &expectedValues.2)
                XCTAssertEqual(actualBlock == nil, expectedBlock == nil, "position \(position): \(message)")
                XCTAssertTrue(actualValues == expectedValues,
                              "position \(position) width \(width): \(actualValues) != \(expectedValues): \(message)")
            }
        }
    }

    // Appends a line to the last block and drops one from the first block, the way appending the
    // grid's lines and dropping scrollback change a copy's existing blocks. The append comes first
    // because a block that has had lines dropped reports less free space, and the two can be the
    // same block.
    private func appendToTailAndDropFromHead(_ array: iTermLineBlockArray, width: Int32, _ message: String) {
        guard let head = array.firstBlock, let tail = array.lastBlock else {
            XCTFail("no blocks: \(message)")
            return
        }
        let sca = screenCharArrayWithDefaultStyle("tail", eol: EOL_HARD)
        XCTAssertTrue(tail.appendLine(sca.line,
                                      length: sca.length,
                                      partial: false,
                                      width: width,
                                      metadata: sca.metadata,
                                      continuation: sca.continuation),
                      message)
        var charsDropped = Int32(0)
        XCTAssertEqual(head.dropLines(1, withWidth: width, chars: &charsDropped), 1, message)
        XCTAssertFalse(head.isEmpty(), message)
    }

    func testCopyWithMinimumLinesMatchesFullCopyThenRemoveFirstBlocks() {
        let scenarios = [
            Scenario("warm cache at the copy width"),
            Scenario("no caches built") { $0.warmWidths = [] },
            Scenario("lines already dropped from the head") { $0.maxLines = 70 },
            Scenario("tail changed after the caches were built") { $0.appendAfterWarming = 3 },
            Scenario("double-width characters") {
                $0.wide = true
                $0.width = 21
                $0.warmWidths = [21]
            },
            Scenario("partial last line") { $0.partialLastLine = true },
            Scenario("saved cursor") { $0.cursorX = 7 },
            Scenario("saved cursor on a partial last line") {
                $0.cursorX = 7
                $0.partialLastLine = true
            },
            Scenario("bidi info") { $0.bidi = true },
            Scenario("resizing with two cached widths") {
                $0.resizing = true
                $0.warmWidths = [33, 80]
            },
            Scenario("zero minimum lines") { $0.minLines = 0 },
            Scenario("minimum exceeds the buffer") {
                $0.minLines = 100_000
                $0.expectDroppedBlocks = false
            },
            Scenario("one line") {
                $0.lines = 1
                $0.expectDroppedBlocks = false
            },
            Scenario("empty buffer") {
                $0.lines = 0
                $0.warmWidths = []
                $0.expectDroppedBlocks = false
            },
        ]
        for s in scenarios {
            let lb = makeBuffer(s)
            let blocks = lb.testOnly_lineBlockArray()
            let trimmed = lb.copy(withMinimumLines: s.minLines, atWidth: s.width)
            let kept = trimmed.testOnly_lineBlockArray()
            let dropped = Int(blocks.count) - Int(kept.count)
            XCTAssertEqual(dropped > 0, s.expectDroppedBlocks, s.name)

            let expected = blocks.copy() as! iTermLineBlockArray
            expected.removeFirstBlocks(dropped)
            assertSameBlocksAndCaches(kept, expected, widths: Array(Set(s.warmWidths + [s.width, 47])).sorted(), s.name)

            let droppedChars = (0..<dropped).reduce(Int64(0)) { $0 + Int64(blocks[UInt($1)].numberOfCharacters) }
            XCTAssertEqual(trimmed.numberOfDroppedChars, lb.numberOfDroppedChars + droppedChars, s.name)
            XCTAssertEqual(trimmed.numberOfDroppedBlocks(), lb.numberOfDroppedBlocks() + Int32(dropped), s.name)
            XCTAssertEqual(trimmed.maxLines(), lb.maxLines(), s.name)
            XCTAssertEqual(trimmed.mayHaveDoubleWidthCharacter, lb.mayHaveDoubleWidthCharacter, s.name)
            XCTAssertEqual(trimmed.maintainBidiInfo, lb.maintainBidiInfo, s.name)
            XCTAssertEqual(kept.resizing, blocks.resizing, s.name)
            XCTAssertTrue(kept.delegate === trimmed, s.name)
            let state = encodedState(trimmed)
            let originalState = encodedState(lb)
            for key in ["Block Size", "Cursor X"] {
                XCTAssertEqual(state[key] as? NSNumber, originalState[key] as? NSNumber, "\(key): \(s.name)")
            }
            // The cursor's raw line counts from the first kept block.
            let droppedRawLines = (0..<dropped).reduce(Int32(0)) { $0 + blocks[UInt($1)].numRawLines() }
            XCTAssertEqual((state["Cursor Rawline"] as? NSNumber)?.int32Value,
                           (originalState["Cursor Rawline"] as? NSNumber).map { $0.int32Value - droppedRawLines },
                           "Cursor Rawline: \(s.name)")
            if s.cursorX != nil {
                var expectedX = Int32(-1)
                var actualX = Int32(-1)
                let expectedFound = lb.getCursorInLastLine(withWidth: s.width, atX: &expectedX)
                let actualFound = trimmed.getCursorInLastLine(withWidth: s.width, atX: &actualX)
                XCTAssertEqual(actualFound, expectedFound, s.name)
                XCTAssertEqual(actualX, expectedX, s.name)
                // A saved cursor is on the last line only when that line has no newline yet.
                XCTAssertEqual(actualFound, s.partialLastLine, s.name)
            }

            // The kept lines are the last lines of the original.
            for width in Set([s.width, 47]).sorted() {
                let numLines = trimmed.numLines(withWidth: width)
                XCTAssertEqual(Int(numLines), Int(expected.numberOfWrappedLines(forWidth: width)), "width \(width): \(s.name)")
                let offset = lb.numLines(withWidth: width) - numLines
                for row in 0..<max(0, numLines) {
                    XCTAssertEqual(trimmed.wrappedLine(at: row, width: width),
                                   lb.wrappedLine(at: offset + row, width: width),
                                   "row \(row) width \(width): \(s.name)")
                }
            }
            if s.expectDroppedBlocks {
                XCTAssertGreaterThan(trimmed.numLines(withWidth: s.width), s.minLines, s.name)
                // New copies both ways keep working when their first and last blocks change, as
                // the last block does when the grid's lines are appended before encoding.
                let changed = lb.copy(withMinimumLines: s.minLines, atWidth: s.width).testOnly_lineBlockArray()
                let expectedChanged = blocks.copy() as! iTermLineBlockArray
                expectedChanged.removeFirstBlocks(dropped)
                for array in [changed, expectedChanged] {
                    appendToTailAndDropFromHead(array, width: s.width, s.name)
                }
                assertSameBlocksAndCaches(changed,
                                          expectedChanged,
                                          widths: [s.width, 47],
                                          "\(s.name) after changing the head and tail")
            }
        }
    }

    func testCopyWithMinimumLinesDoesNotCopyDroppedBlocks() {
        let lb = makeBuffer(Scenario("plain"))
        let total = Int(lb.testOnly_lineBlockArray().count)
        for i in 0..<total {
            XCTAssertFalse(lb.testOnlyBlock(at: Int32(i)).hasBeenCopied, "block \(i)")
        }

        let trimmed = lb.copy(withMinimumLines: 20, atWidth: 80)
        let kept = Int(trimmed.testOnly_lineBlockArray().count)
        XCTAssertGreaterThan(total - kept, 10)
        for i in 0..<(total - kept) {
            XCTAssertFalse(lb.testOnlyBlock(at: Int32(i)).hasBeenCopied, "dropped block \(i) was copied")
        }
        for i in (total - kept)..<total {
            XCTAssertTrue(lb.testOnlyBlock(at: Int32(i)).hasBeenCopied, "kept block \(i) was not copied")
        }
    }

    func testCopyFromIndexMatchesCopyThenRemoveFirstBlocks() {
        let widths: [Int32] = [33, 80]
        let lb = makeBuffer(Scenario("two widths") {
            $0.maxLines = 90
            $0.resizing = true
            $0.warmWidths = widths
            $0.wide = true
        })
        let blocks = lb.testOnly_lineBlockArray()
        let total = Int(blocks.count)
        XCTAssertGreaterThan(total, 4)
        for start in [0, 1, total / 2, total - 1, total, total + 3] {
            let actual = blocks.copy(from: UInt(start))
            let expected = blocks.copy() as! iTermLineBlockArray
            expected.removeFirstBlocks(min(start, total))
            assertSameBlocksAndCaches(actual, expected, widths: widths, "start \(start)")
            XCTAssertTrue(actual.resizing, "start \(start)")

            // Both keep working when the first and last blocks they already have change.
            if start < total {
                for array in [actual, expected] {
                    appendToTailAndDropFromHead(array, width: 80, "start \(start)")
                }
                assertSameBlocksAndCaches(actual, expected, widths: widths, "start \(start) after changing the head and tail")
            }

            // Both keep working when a block is added.
            let sca = line(1000, wide: false, eol: EOL_HARD)
            for array in [actual, expected] {
                let block = array.addBlock(ofSize: 128, number: 1000, mayHaveDoubleWidthCharacter: false)
                XCTAssertTrue(block.appendLine(sca.line,
                                               length: sca.length,
                                               partial: false,
                                               width: 80,
                                               metadata: sca.metadata,
                                               continuation: sca.continuation))
            }
            assertSameBlocksAndCaches(actual, expected, widths: widths, "start \(start) after adding a block")

            // Both remember that their blocks may have double-width characters, so this does
            // nothing to either and the added block keeps its flag.
            for array in [actual, expected] {
                array.setAllBlocksMayHaveDoubleWidthCharacters()
            }
            XCTAssertEqual(actual.lastBlock?.mayHaveDoubleWidthCharacter, false, "start \(start)")
            XCTAssertEqual(expected.lastBlock?.mayHaveDoubleWidthCharacter, false, "start \(start)")
            XCTAssertEqual(actual.cachedWidths(), expected.cachedWidths(), "start \(start)")

            // While resizing there is room for two cached widths. Caching a third in new copies
            // made both ways evicts the same one.
            let evicting = blocks.copy(from: UInt(start))
            let expectedEvicting = blocks.copy() as! iTermLineBlockArray
            expectedEvicting.removeFirstBlocks(min(start, total))
            XCTAssertEqual(evicting.numberOfWrappedLines(forWidth: 47),
                           expectedEvicting.numberOfWrappedLines(forWidth: 47),
                           "start \(start)")
            XCTAssertEqual(evicting.cachedWidths(), expectedEvicting.cachedWidths(), "start \(start)")
            XCTAssertEqual(evicting.cachedWidths().count, 2, "start \(start)")
        }
    }

    // Reports the time to copy the last 5,000 lines of about 2,000 blocks. The tests above check
    // the result.
    func testCopyWithMinimumLinesPerformanceWithDeepScrollback() {
        let width: Int32 = 80
        let lb = LineBuffer(blockSize: 2048)
        let sca = screenCharArrayWithDefaultStyle(String(repeating: "x", count: 40), eol: EOL_HARD)
        for _ in 0..<100_000 {
            lb.append(sca, width: width)
        }
        _ = lb.testOnly_lineBlockArray().numberOfWrappedLines(forWidth: width)
        let total = Int(lb.testOnly_lineBlockArray().count)
        XCTAssertGreaterThan(total, 1_900)

        var trimmed: LineBuffer?
        let options = XCTMeasureOptions()
        options.iterationCount = 10
        measure(metrics: [XCTClockMetric(), XCTCPUMetric()], options: options) {
            trimmed = lb.copy(withMinimumLines: 5_000, atWidth: width)
        }
        let kept = Int(trimmed?.testOnly_lineBlockArray().count ?? 0)
        XCTAssertGreaterThan(kept, 90)
        XCTAssertLessThan(kept, 110)
    }
}
