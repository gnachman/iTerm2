//
//  RightToLeftCursorCharacterTests.swift
//  ModernTests
//
//  On a line with right-to-left text the cells are displayed in another order than they are
//  stored. The cursor's box is drawn at the column where its cell is displayed, and the character
//  that decides how the cursor looks is the one in the cursor's own cell, at its logical column.
//  These tests put the cursor on the first logical cell of a Hebrew word, which is displayed at
//  the word's right end.
//

import XCTest
import AppKit
@testable import iTerm2SharedARC

final class LegacyRightToLeftCursorCharacterTests: LegacyCursorDrawingTestCase {
    // “שלום” from column 0 of the cursor's row; the first letter's attributes come first.
    func hebrewScreen(firstLetterAttributes: String) -> VT100Screen {
        let screen = makeScreen()
        feed(screen, goto(Int(Self.cursorCoord.y) + 1, 1) + firstLetterAttributes + "\u{05E9}\u{1b}[m\u{05DC}\u{05D5}\u{05DD}")
        return screen
    }

    // The visual column at which logical column 0 of the cursor's row is displayed.
    func visualColumnOfFirstLetter(_ screen: VT100Screen) -> Int32 {
        guard let info = BidiDisplayInfoObjc(screen.screenCharArray(forLine: Self.cursorCoord.y)) else {
            XCTFail("the line has no right-to-left text")
            return 0
        }
        return info.lut[0]
    }

    // Smart Cursor Color fills the box with the text color of the character under the cursor,
    // unless that color is too close to the brightness of the backgrounds around it, when it uses
    // white. The first letter is red, which is too dark on black, so the box is white. The other
    // letters are yellow, which would make it yellow.
    func testSmartCursorColorComesFromTheCursorsOwnCharacter() {
        let screen = hebrewScreen(firstLetterAttributes: "\u{1b}[31m")
        let visual = visualColumnOfFirstLetter(screen)
        XCTAssertNotEqual(visual, 0, "the first letter is not displayed elsewhere")
        var options = Options(smartCursorColor: true)
        options.bidi = true
        options.cursorColumn = 0
        options.foreground = NSColor(srgbRed: 1, green: 1, blue: 0, alpha: 1)
        let bitmap = render(screen, cursor: .block, options: options)
        let corner = cellPixels(column: visual)[0]
        let color = Self.components(bitmap, Pixel(x: corner.x + 1, y: corner.y + 1))
        XCTAssertTrue(Self.close(color, (1, 1, 1), 0.05), "the cursor's box is \(color), not white")
    }

}
