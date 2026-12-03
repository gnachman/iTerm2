//
//  LegacyCursorCellBackgroundTests.swift
//  ModernTests
//
//  The legacy renderer finds the background of the cursor's cell on every redraw, including the
//  redraw of just the rows around the cursor that a blinking cursor asks for, far down a session
//  with scrollback. The password key image, which is light over a dark cell and dark over a light
//  one, shows which background was found.
//

import XCTest
import AppKit
@testable import iTerm2SharedARC

final class LegacyCursorCellBackgroundTests: LegacyCursorDrawingTestCase {
    override class var rows: Int32 { 14 }
    override class var cursorCoord: VT100GridCoord { VT100GridCoord(x: 2, y: 10) }
    override class var scrollbackLines: Int32 { 5 }

    // The key images are found in the bundle of the helper's class, so the helper must be the
    // app's own class, not a subclass defined in the tests.
    override func makeHelper() -> iTermTextDrawingHelper {
        return iTermTextDrawingHelper()
    }

    // Draws the screen with the password key in place of the cursor.
    private func renderPasswordKey(_ screen: VT100Screen, aroundTheCursorOnly: Bool) -> NSBitmapImageRep {
        redrawsOnlyAroundTheCursor = aroundTheCursorOnly
        return render(screen, cursor: .block, options: Options(passwordInput: true))
    }

    // The pixels of the cursor's cell.
    private var cursorCell: [Pixel] {
        let left = Int(iTermPreferences.sideMargins()) + Int(Self.cellSize.width) * Int(Self.cursorCoord.x)
        let top = Int(Self.cellSize.height) * Int(Self.cursorCoord.y)
        return (top..<(top + Int(Self.cellSize.height))).flatMap { y in
            (left..<(left + Int(Self.cellSize.width))).map { Pixel(x: $0, y: y) }
        }
    }

    // The same key image whether the whole screen is redrawn or only the rows around the cursor.
    func testThePasswordKeyIsTheSameOnAPartialRedraw() {
        let screen = makeScreen()
        feed(screen, gotoCursor)
        let full = renderPasswordKey(screen, aroundTheCursorOnly: false)
        let partial = renderPasswordKey(screen, aroundTheCursorOnly: true)
        var drawn = 0
        var worst: CGFloat = 0
        var report = ""
        for pixel in cursorCell {
            let a = Self.components(full, pixel)
            let b = Self.components(partial, pixel)
            if a.r + a.g + a.b > 0.1 {
                drawn += 1
            }
            let difference = max(abs(a.r - b.r), abs(a.g - b.g), abs(a.b - b.b))
            if difference > worst {
                worst = difference
                report = "\(pixel) is \(b) on the partial redraw and \(a) on the full one"
            }
        }
        XCTAssertGreaterThan(drawn, 5, "no key image was drawn")
        XCTAssertLessThan(worst, 0.02, report)
        // Over the dark cell it is the light key, whose brightest pixels are nearly white.
        let brightest = cursorCell.map { pixel -> CGFloat in
            let c = Self.components(partial, pixel)
            return max(c.r, c.g, c.b)
        }.max() ?? 0
        XCTAssertGreaterThan(brightest, 0.5, "the dark key was drawn over a dark cell")
    }
}
