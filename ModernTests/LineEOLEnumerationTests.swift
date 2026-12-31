//
//  LineEOLEnumerationTests.swift
//  ModernTests
//
//  Reading the EOLs of many lines in a row must give what reading the lines one at a time gives.
//

import XCTest
@testable import iTerm2SharedARC

final class LineEOLEnumerationTests: XCTestCase {
    private struct Row: Equatable, CustomStringConvertible {
        var eol: Int32
        var length: Int32
        var description: String { "(eol \(eol), length \(length))" }
    }

    private enum Content: CaseIterable {
        // No double-width characters.
        case narrow
        // Some double-width characters among narrow ones.
        case mixed
        // Only double-width characters, so at odd widths nearly every row ends by splitting one.
        case allWide
    }

    private struct Scenario {
        var blockSize: Int32
        var content: Content
        var partialLastLine: Bool
        var maxLines: Int32?
    }

    // Lines of many lengths, some empty. The character before each "-" is double width, so at
    // most widths some of them straddle the end of a row. A ">" at the end stands for the empty
    // cell left at the right edge when a double-width character wrapped on the grid, so the line
    // ends with a split double-width character before it went into the scrollback.
    private func text(_ i: Int, content: Content) -> String {
        let length = (i * 7) % 45
        if length % 5 == 4 {
            return ""
        }
        let letters = String((0..<length).map { Character(UnicodeScalar(97 + ($0 + i) % 26)!) })
        var result = ""
        switch content {
        case .narrow:
            return letters
        case .mixed:
            for (j, c) in letters.enumerated() {
                result.append(c)
                if (i + j) % 3 == 0 {
                    result += "W-"
                }
            }
        case .allWide:
            result = String(repeating: "W-", count: length / 2)
        }
        if i % 4 == 1 && !result.isEmpty {
            result += ">"
        }
        return result
    }

    private func makeBuffer(_ s: Scenario) -> LineBuffer {
        let lb = LineBuffer(blockSize: s.blockSize)
        if s.content != .narrow {
            lb.mayHaveDoubleWidthCharacter = true
        }
        let count = 60
        for i in 0..<count {
            let partial = s.partialLastLine && i == count - 1
            lb.append(screenCharArrayWithDefaultStyle(text(i, content: s.content),
                                                      eol: partial ? EOL_SOFT : EOL_HARD),
                      width: 80)
        }
        if let maxLines = s.maxLines {
            lb.setMaxLines(maxLines)
            _ = lb.dropExcessLines(withWidth: 7)
        }
        return lb
    }

    private func rowByRow(_ lb: LineBuffer, width: Int32, range: Range<Int32>) -> [Row] {
        return range.map { y in
            let sca = lb.screenCharArray(forLine: y, width: width, paddedTo: -1, eligibleForDWC: false)
            return Row(eol: sca.eol, length: sca.length)
        }
    }

    private func enumerated(_ lb: LineBuffer, width: Int32, range: Range<Int32>) -> [Row] {
        var rows = [Row]()
        lb.enumerateEOLsOfLines(in: NSRange(location: Int(range.lowerBound), length: range.count),
                                width: width) { eol, length, _ in
            rows.append(Row(eol: eol, length: length))
        }
        return rows
    }

    /// Many blocks, raw lines split between blocks, double-width characters at row ends (some
    /// lines nothing but), lines that ended with a split double-width character before going into
    /// the scrollback, empty lines, a partial last line, and lines dropped from the top, at several
    /// widths. From every starting line, the enumeration must match reading the lines one at a time.
    /// Width 1 is tested only without double-width characters: there the one-at-a-time read
    /// doesn't advance through the raw line, so it is no reference.
    func testEnumeratedEOLsMatchReadingLinesOneAtATime() {
        var scenarios = [Scenario]()
        for blockSize: Int32 in [40, 128, 1000] {
            for content in Content.allCases {
                for partialLastLine in [false, true] {
                    for maxLines: Int32? in [nil, 50] {
                        scenarios.append(Scenario(blockSize: blockSize,
                                                  content: content,
                                                  partialLastLine: partialLastLine,
                                                  maxLines: maxLines))
                    }
                }
            }
        }
        var sawDWC = false
        for s in scenarios {
            let lb = makeBuffer(s)
            for width: Int32 in (s.content == .narrow ? [1] : []) + [2, 3, 5, 7, 10, 21] {
                let count = lb.numLines(withWidth: width)
                let all = rowByRow(lb, width: width, range: 0..<count)
                sawDWC = sawDWC || all.contains { $0.eol == EOL_DWC }
                XCTAssertEqual(enumerated(lb, width: width, range: 0..<count), all,
                               "\(s) width \(width)")
                for start in 0..<count {
                    let end = min(count, start + 25)
                    XCTAssertEqual(enumerated(lb, width: width, range: start..<end),
                                   Array(all[Int(start)..<Int(end)]),
                                   "\(s) width \(width) from \(start)")
                }
            }
        }
        XCTAssertTrue(sawDWC, "Setup: some row should end with a split double-width character")
    }

    /// Setting *stop ends the enumeration, even at the end of a block.
    func testStopEndsTheEnumeration() {
        let lb = makeBuffer(Scenario(blockSize: 40, content: .narrow, partialLastLine: false, maxLines: nil))
        let count = lb.numLines(withWidth: 5)
        for stopAfter in [1, 2, 7, 30] {
            var seen = 0
            lb.enumerateEOLsOfLines(in: NSRange(location: 0, length: Int(count)), width: 5) { _, _, stop in
                seen += 1
                if seen == stopAfter {
                    stop.pointee = true
                }
            }
            XCTAssertEqual(seen, stopAfter)
        }
    }

    /// The screen's lines span the scrollback and the grid. Double-width characters that wrap at
    /// the right edge give rows with a double-width-character EOL, including the last row of the
    /// scrollback when the character went on to the grid's first row. After each line is printed,
    /// the enumeration must match reading the screen's lines one at a time.
    func testScreenEnumeratedEOLsMatchReadingLinesOneAtATime() {
        let harness = TerminalTestHarness(width: 7, height: 4)
        var sawDWC = false
        var sawSplitAtGridTop = false
        for k in 0..<16 {
            harness.appendText(String(repeating: "a", count: k % 9) + "中中中中")
            if k % 4 != 3 {
                harness.newline()
            }
            harness.sync()
            harness.screen.performBlock(joinedThreads: { _, mutableState, _ in
                let count = mutableState.numberOfLines()
                let all = (0..<count).map { mutableState.screenCharArray(forLine: $0).eol }
                sawDWC = sawDWC || all.contains(EOL_DWC)
                let scrollbackLines = mutableState.linebuffer.numLines(withWidth: 7)
                if scrollbackLines > 0 && all[Int(scrollbackLines) - 1] == EOL_DWC {
                    let stored = mutableState.linebuffer.screenCharArray(forLine: scrollbackLines - 1,
                                                                         width: 7,
                                                                         paddedTo: -1,
                                                                         eligibleForDWC: false)
                    sawSplitAtGridTop = sawSplitAtGridTop || stored.eol == EOL_SOFT
                }
                for start in 0..<count {
                    var eols = [Int32]()
                    mutableState.enumerateEOLsOfLines(in: NSRange(location: Int(start),
                                                                  length: Int(count - start))) {
                        eols.append($0)
                    }
                    XCTAssertEqual(eols, Array(all[Int(start)...]), "line \(k) from \(start)")
                }
            })
        }
        XCTAssertTrue(sawDWC, "Setup: some row should end with a split double-width character")
        XCTAssertTrue(sawSplitAtGridTop,
                      "Setup: a double-width character should wrap from the scrollback to the grid")
    }
}
