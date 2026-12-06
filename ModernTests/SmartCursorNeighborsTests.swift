//
//  SmartCursorNeighborsTests.swift
//  ModernTests
//
//  Smart Cursor Color picks the cursor's color to contrast with the backgrounds of the four
//  cells around the cursor: above, left, right and below. Both renderers get those cells from
//  +[iTermSmartCursorColor neighborsForCursorAtCoord:visualColumn:gridSize:darkMode:lineSource:externalAttributesSource:bidiInfoSource:].
//

import XCTest
@testable import iTerm2SharedARC

final class SmartCursorNeighborsTests: XCTestCase {
    // A grid of `rows` lines of `columns` cells whose cell at (x, y) has the code
    // 0x41 + y * columns + x, so each neighbor can be told apart.
    private func lines(columns: Int, rows: Int) -> [[screen_char_t]] {
        return (0..<rows).map { y in
            (0..<columns).map { x in
                var c = screen_char_t()
                c.code = UInt16(0x41 + y * columns + x)
                return c
            }
        }
    }

    private func neighbors(of coord: VT100GridCoord, in grid: [[screen_char_t]]) -> iTermCursorNeighbors {
        // Each row gets a pointer that stays valid for the whole call.
        let pointers = grid.map { row -> UnsafeMutablePointer<screen_char_t> in
            let p = UnsafeMutablePointer<screen_char_t>.allocate(capacity: row.count)
            p.initialize(from: row, count: row.count)
            return p
        }
        defer {
            pointers.forEach { $0.deallocate() }
        }
        return iTermSmartCursorColor.neighbors(cursorCoord: coord,
                                               visualColumn: coord.x,
                                               gridSize: VT100GridSize(width: Int32(grid[0].count), height: Int32(grid.count)),
                                               darkMode: false,
                                               lineSource: { y in
            UnsafePointer(pointers[Int(y)])
        },
                                               externalAttributesSource: nil,
                                               bidiInfoSource: nil)
    }

    private func valid(_ n: iTermCursorNeighbors, _ y: Int, _ x: Int) -> Bool {
        let rows = [n.valid.0, n.valid.1, n.valid.2]
        let row = rows[y]
        return [row.0, row.1, row.2][x].boolValue
    }

    private func code(_ n: iTermCursorNeighbors, _ y: Int, _ x: Int) -> UInt16 {
        let rows = [n.chars.0, n.chars.1, n.chars.2]
        let row = rows[y]
        return [row.0, row.1, row.2][x].code
    }

    // A cursor away from the edges has all four neighbors, each read from its own cell.
    func testAllFourNeighborsOfACursorAwayFromTheEdges() {
        let grid = lines(columns: 5, rows: 4)
        let n = neighbors(of: VT100GridCoord(x: 2, y: 1), in: grid)
        let expected: [(Int, Int, Int, Int)] = [(0, 1, 2, 0),   // above
                                                (1, 0, 1, 1),   // left
                                                (1, 2, 3, 1),   // right
                                                (2, 1, 2, 2)]   // below
        for (yi, xi, x, y) in expected {
            XCTAssertTrue(valid(n, yi, xi), "neighbor [\(yi)][\(xi)] is not valid")
            XCTAssertEqual(code(n, yi, xi), UInt16(0x41 + y * 5 + x), "neighbor [\(yi)][\(xi)]")
        }
        // The corners and the cursor's own cell are not neighbors.
        for (yi, xi) in [(0, 0), (0, 2), (2, 0), (2, 2), (1, 1)] {
            XCTAssertFalse(valid(n, yi, xi), "[\(yi)][\(xi)] is marked valid")
        }
    }

    // At the right edge there is no right neighbor; at the left edge no left one; on the top row
    // none above.
    func testEdges() {
        let grid = lines(columns: 5, rows: 4)
        let right = neighbors(of: VT100GridCoord(x: 4, y: 1), in: grid)
        XCTAssertFalse(valid(right, 1, 2))
        XCTAssertTrue(valid(right, 1, 0))
        let left = neighbors(of: VT100GridCoord(x: 0, y: 1), in: grid)
        XCTAssertFalse(valid(left, 1, 0))
        XCTAssertTrue(valid(left, 1, 2))
        XCTAssertEqual(code(left, 1, 2), UInt16(0x41 + 5 + 1))
        let top = neighbors(of: VT100GridCoord(x: 2, y: 0), in: grid)
        XCTAssertFalse(valid(top, 0, 1))
        XCTAssertTrue(valid(top, 1, 2))
        XCTAssertTrue(valid(top, 2, 1))
    }

    // On a double-width character the cell to the right of the cursor is the character's own
    // second half, so the neighbor on the right is the cell after it.
    func testRightNeighborOfADoubleWidthCharacter() {
        var grid = lines(columns: 6, rows: 3)
        ScreenCharSetDWC_RIGHT(&grid[1][3])
        let n = neighbors(of: VT100GridCoord(x: 2, y: 1), in: grid)
        XCTAssertTrue(valid(n, 1, 2))
        XCTAssertEqual(code(n, 1, 2), UInt16(0x41 + 1 * 6 + 4), "the right neighbor is not the cell after the second half")
        // At the right edge, the cell after the second half is off the grid.
        var edge = lines(columns: 6, rows: 3)
        ScreenCharSetDWC_RIGHT(&edge[1][5])
        XCTAssertFalse(valid(neighbors(of: VT100GridCoord(x: 4, y: 1), in: edge), 1, 2))
    }

    // On a double-width line (DECDWL) each character's second cell is a spacer, so the neighbor
    // on the right is the cell after the cursor's spacer.
    func testRightNeighborOnADoubleWidthLine() {
        var grid = lines(columns: 6, rows: 3)
        ScreenCharSetDWL_SPACER(&grid[1][3])
        let n = neighbors(of: VT100GridCoord(x: 2, y: 1), in: grid)
        XCTAssertTrue(valid(n, 1, 2))
        XCTAssertEqual(code(n, 1, 2), UInt16(0x41 + 1 * 6 + 4), "the right neighbor is the cursor's own spacer")
    }
}
