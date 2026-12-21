//
//  LegacyUnderlineTests.swift
//  ModernTests
//
//  Underlines in the legacy renderer must look as they do in the GPU renderer: crisp dashes on whole
//  pixels, in the pattern Underline.metal draws, with the gaps around descenders that
//  UnderlineComposite.metal leaves.
//

import XCTest
import AppKit
@testable import iTerm2SharedARC

class LegacyUnderlineTests: LegacyCursorDrawingTestCase {
    private static let scale = 2

    // Pixel rows of the cursor's row of text, each the red (or blue) component of every pixel of the cells
    // from the cursor's column to the end of the line.
    private struct Cells {
        var rows: [[CGFloat]]
        var firstX: Int

        // Rows with anything drawn in them.
        var inkedRows: [Int] {
            return rows.indices.filter { rows[$0].contains { $0 > 0.02 } }
        }
    }

    private func cells(_ text: String, foreground: NSColor? = nil, boldForeground: NSColor? = nil, blue: Bool = false, font: NSFont? = nil, scale: Int = scale) -> Cells {
        var options = Options(cursorVisible: false, scale: scale)
        options.trueColorText = true
        options.font = font
        options.boldForeground = boldForeground
        if let foreground {
            options.foreground = foreground
        }
        let bitmap = render(screen(withTextAtCursor: text), cursor: .block, options: options)
        let left = (Int(iTermPreferences.sideMargins()) + Int(Self.cursorCoord.x) * Int(Self.cellSize.width)) * scale
        let right = (Int(iTermPreferences.sideMargins()) + Int(Self.columns) * Int(Self.cellSize.width)) * scale
        let top = Int(Self.cursorCoord.y) * Int(Self.cellSize.height) * scale
        // Underlines can hang below the cell.
        let bottom = top + (Int(Self.cellSize.height) + 2) * scale
        return Cells(rows: (top..<bottom).map { y in
            (left..<right).map { x in
                let components = Self.components(bitmap, Pixel(x: x, y: y))
                return blue ? components.b : components.r
            }
        }, firstX: left)
    }

    private func underlined(_ sgr: String) -> Cells {
        return cells("\u{1b}[\(sgr)m    \u{1b}[m")
    }

    // The row of pixels that a straight underline is in.
    private func straightRow() throws -> Int {
        let rows = underlined("4").inkedRows
        XCTAssertEqual(rows.count, 1, "The font's underline should be one pixel thick: \(rows)")
        return try XCTUnwrap(rows.first)
    }

    // Checks that a row of pixels is fully on where `pattern` says, given the x coordinate in the
    // view's pixels, and off elsewhere.
    private func assertRow(_ cells: Cells,
                           _ row: Int,
                           file: StaticString = #filePath,
                           line: UInt = #line,
                           pattern: (Int) -> Bool) {
        for (i, value) in cells.rows[row].enumerated() {
            let expected: CGFloat = pattern(cells.firstX + i) ? 1 : 0
            XCTAssertEqual(value, expected, accuracy: 0.02, "row \(row) x \(cells.firstX + i)", file: file, line: line)
        }
    }

    // SGR 58 sets the underline color by itself; bold text doesn't brighten it, as in the GPU
    // renderer. Bold colors here are green, which has no red, so a bold-colored underline would not
    // show up in the red channel.
    func testBoldDoesNotChangeUnderlineColor() throws {
        let row = try straightRow()
        let green = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
        XCTAssertEqual(cells("\u{1b}[4;58:5:7m    \u{1b}[m", boldForeground: green).inkedRows, [row])
        XCTAssertEqual(cells("\u{1b}[1;4;58:5:7m    \u{1b}[m", boldForeground: green).inkedRows, [row])
    }

    func testDottedUnderlineIsCrisp() throws {
        let row = try straightRow()
        let cells = underlined("4:4")
        XCTAssertEqual(cells.inkedRows, [row])
        assertRow(cells, row) { $0 % (2 * Self.scale) < Self.scale }
    }

    func testDashedUnderlineIsCrisp() throws {
        let row = try straightRow()
        let cells = underlined("4:5")
        XCTAssertEqual(cells.inkedRows, [row])
        assertRow(cells, row) { $0 % (7 * Self.scale) < 4 * Self.scale }
    }

    // Two rows of dashes, each one point thick, the lower in the first half of each wavelength and
    // the upper in the second.
    func testCurlyUnderlineIsCrisp() {
        let cells = underlined("4:3")
        let rows = cells.inkedRows
        XCTAssertEqual(rows.count, 2 * Self.scale)
        guard rows.count == 2 * Self.scale else {
            return
        }
        XCTAssertEqual(rows, Array(rows[0]..<(rows[0] + rows.count)))
        let wavelength = 6 * Self.scale
        for row in rows.prefix(Self.scale) {
            assertRow(cells, row) { $0 % wavelength >= wavelength / 2 }
        }
        for row in rows.suffix(Self.scale) {
            assertRow(cells, row) { $0 % wavelength < wavelength / 2 }
        }
    }

    // The pattern depends only on the position in the view, so it doesn't restart where a change of
    // text color splits the line into runs.
    func testCurlyUnderlineContinuesAcrossRuns() {
        let color = "\u{1b}[58:2:255:255:255m"
        let whole = cells("\u{1b}[4:3m\(color)    \u{1b}[m")
        let split = cells("\u{1b}[4:3m\(color) \u{1b}[31m \u{1b}[32m  \u{1b}[m")
        XCTAssertFalse(whole.inkedRows.isEmpty)
        XCTAssertEqual(whole.rows, split.rows)
    }

    // The rows of a double underline, counted up from the bottom of the cell, must be those
    // MetalUnderlineTests expects. Only thicknesses that don't depend on how a half pixel is
    // rounded, which differs between a bitmap and a window, are checked.
    func testDoubleUnderlineOfEachThickness() throws {
        for (thickness, expected) in [(2, [-1, 0, 3, 4]), (3, [-1, 0, 1, 5, 6, 7])] {
            let points = CGFloat(thickness) / CGFloat(Self.scale)
            let font = try XCTUnwrap((8..<80).lazy.compactMap { NSFont(name: "Menlo", size: CGFloat($0)) }.first {
                ($0.underlineThickness * CGFloat(Self.scale)).rounded() == points * CGFloat(Self.scale)
            })
            let cells = cells("\u{1b}[21m    \u{1b}[m", font: font)
            let bottom = Int(Self.cellSize.height) * Self.scale
            XCTAssertEqual(cells.inkedRows.map { bottom - 1 - $0 }.sorted(), expected, "thickness \(thickness)")
            for row in cells.inkedRows {
                assertRow(cells, row) { _ in true }
            }
        }
    }

    // Without Retina, small fonts have underlines thinner than a pixel. The lines of a double
    // underline must still have a gap between them. Exact rows aren't checked because the lines'
    // edges are at half pixels, which are rounded differently in a bitmap and a window.
    func testThinDoubleUnderlineHasGapWithoutRetina() throws {
        for size in [CGFloat(9), 11, 13] {
            let font = try XCTUnwrap(NSFont(name: "Menlo", size: size))
            if size < 12 {
                XCTAssertLessThan(font.underlineThickness, 0.5, "size \(size)")
            }
            let cells = cells("\u{1b}[21m    \u{1b}[m", font: font, scale: 1)
            let rows = cells.inkedRows
            XCTAssertEqual(rows.count, 2, "size \(size): \(rows)")
            XCTAssertEqual(try XCTUnwrap(rows.last) - XCTUnwrap(rows.first), 2, "size \(size): \(rows)")
            for row in rows {
                assertRow(cells, row) { _ in true }
            }
        }
    }

    // MARK: - Gaps

    // Underlines are dimmed by the greatest coverage of the text nearby. The text is red and the
    // underline blue so each can be measured on its own. Both renderings use the same color of text
    // because macOS varies the weight of text with its color.
    private func assertGapsMatchTheGPU(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let underline = "\u{1b}[21;58:2:0:0:255m"
        let red = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        let coverage = cells(text, foreground: red).rows
        let solid = cells("\(underline)    \u{1b}[m", foreground: red, blue: true)
        let actual = cells("\(underline)\(text)\u{1b}[m", foreground: red, blue: true)
        XCTAssertEqual(solid.inkedRows.count, 2, file: file, line: line)
        var partial = 0
        var full = 0
        for y in solid.inkedRows {
            for x in solid.rows[y].indices where solid.rows[y][x] > 0.98 {
                var nearby = CGFloat(0)
                for dy in [-Self.scale, 0, Self.scale] where coverage.indices.contains(y + dy) {
                    for dx in -Self.scale...Self.scale where coverage[y].indices.contains(x + dx) {
                        nearby = max(nearby, coverage[y + dy][x + dx])
                    }
                }
                XCTAssertEqual(actual.rows[y][x], 1 - nearby, accuracy: 0.02, "(\(x),\(y))", file: file, line: line)
                if nearby > 0.95 {
                    full += 1
                } else if nearby > 0.05 {
                    partial += 1
                }
            }
        }
        XCTAssertGreaterThan(full, 0, "Nothing reached the underline", file: file, line: line)
        XCTAssertGreaterThan(partial, 0, "No antialiased pixel reached the underline", file: file, line: line)
    }

    func testGapsAroundDescenders() {
        assertGapsMatchTheGPU("gjpy")
    }

    // An emoji's gap doesn't depend on how bright it is.
    func testEmojiMakesAGap() throws {
        let text = "\u{1F600}"
        let underlined = cells("\u{1b}[21;58:2:0:0:255m\(text)\u{1b}[m")
        let plain = cells(text)
        let row = try XCTUnwrap(self.underlined("21").inkedRows.first)
        let middle = Int(Self.cellSize.width) * Self.scale
        try XCTSkipIf(plain.rows[row][middle] < 0.5, "The emoji doesn't reach the underline")
        XCTAssertEqual(underlined.rows[row][middle], plain.rows[row][middle], accuracy: 0.05)
    }

    // Faint text is translucent, but its gaps are as deep as those of other text.
    func testFaintTextMakesFullGaps() {
        let white = "\u{1b}[58:2:255:255:255m"
        let black = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
        let normal = cells("\u{1b}[21m\(white)gjpy\u{1b}[m", foreground: black)
        let solid = cells("\u{1b}[21m\(white)    \u{1b}[m", foreground: black)
        let faint = cells("\u{1b}[2;21m\(white)gjpy\u{1b}[m", foreground: black)
        var checked = 0
        for y in solid.inkedRows {
            for x in solid.rows[y].indices where normal.rows[y][x] < 0.02 && solid.rows[y][x] > 0.98 {
                XCTAssertLessThan(faint.rows[y][x], 0.02, "(\(x),\(y))")
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 0, "There were no gaps")
    }

    // The mask takes the maximum of the samples instead of accumulating them.
    func testClippingBytes() {
        let width = 9
        let height = 7
        var coverage = [UInt8](repeating: 0, count: width * height)
        coverage[3 * width + 4] = 100
        coverage[3 * width + 5] = 40
        let actual = coverage.withUnsafeBytes {
            UnderlineMask.clippingBytes(coverage: $0, width: width, height: height, bytesPerRow: width, scale: 2)
        }
        for y in 0..<height {
            for x in 0..<width {
                let expected: UInt8
                if ![1, 3, 5].contains(y) {
                    expected = 255
                } else if (2...6).contains(x) {
                    expected = 155
                } else if x == 7 {
                    expected = 215
                } else {
                    expected = 255
                }
                XCTAssertEqual(actual[y * width + x], expected, "(\(x),\(y))")
            }
        }
    }
}
