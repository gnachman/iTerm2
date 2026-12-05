//
//  MetalPerFrameStateHarness.swift
//  ModernTests
//
//  Builds the GPU renderer's real per-frame state (iTermMetalPerFrameState) for a small screen,
//  offscreen and without a window, through iTermMetalPerFrameStateTestHelper. The screen is shown
//  by a PTYTextView that is the document view of a scroll view, as in a session, so the visible
//  rows come from the scroll position. Nothing is put on screen.
//

import XCTest
import AppKit
@testable import iTerm2SharedARC

class MetalPerFrameStateTestCase: LegacyCursorDrawingTestCase {
    // A text view and scroll view showing `screen`. The scroll view is as tall as the screen's
    // rows; `scrolledBack` is how many lines above the bottom its top is.
    struct View {
        var textView: PTYTextView
        var scrollView: NSScrollView
    }

    func makeView(_ screen: VT100Screen,
                  colorMap: iTermColorMap? = nil,
                  scrolledBack: Int = 0) -> View {
        let textView = PTYTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))!
        textView.dataSource = screen
        let map = colorMap ?? Self.makeColorMap()
        textView.colorMap = map
        let font = NSFont(name: "Menlo", size: 12) ?? NSFont.userFixedPitchFont(ofSize: 12)!
        let fontTable = FontTable(ascii: PTYFontInfo(font: font), nonAscii: nil, browserZoom: 1.0)
        textView.setFontTable(fontTable, horizontalSpacing: 1, verticalSpacing: 1)
        let lineHeight = CGFloat(textView.lineHeight)
        let charWidth = CGFloat(textView.charWidth)
        let margins = CGFloat(iTermPreferences.topBottomMargins()) * 2
        let width = charWidth * CGFloat(screen.width()) + CGFloat(iTermPreferences.sideMargins()) * 2
        let documentHeight = lineHeight * CGFloat(screen.numberOfLines()) + margins
        let visibleHeight = lineHeight * CGFloat(screen.height()) + margins
        textView.frame = NSRect(x: 0, y: 0, width: width, height: documentHeight)
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: visibleHeight))
        scrollView.documentView = textView
        if scrolledBack > 0 {
            // The text view follows the scroll position only after the user scrolled, which its
            // scroller records; otherwise it shows the bottom.
            let scroller = PTYScroller()
            scroller.userScroll = true
            scrollView.verticalScroller = scroller
        }
        // The text view is flipped, so the bottom of the document is at its largest y.
        let top = documentHeight - visibleHeight - lineHeight * CGFloat(scrolledBack)
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: max(0, top)))
        return View(textView: textView, scrollView: scrollView)
    }

    static func makeColorMap() -> iTermColorMap {
        let colorMap = iTermColorMap()
        colorMap.setColor(.black, forKey: kColorMapBackground)
        colorMap.setColor(.white, forKey: kColorMapForeground)
        colorMap.setColor(cursorColor, forKey: kColorMapCursor)
        colorMap.setColor(cursorTextColor, forKey: kColorMapCursorText)
        colorMap.setColor(selectionColor, forKey: kColorMapSelection)
        colorMap.setColor(selectedTextColor, forKey: kColorMapSelectedText)
        return colorMap
    }

    // The per-frame state for the next frame of `view`.
    func perFrameState(_ view: View, screen: VT100Screen) -> iTermMetalPerFrameStateTestHelper {
        return iTermMetalPerFrameStateTestHelper(textView: view.textView, screen: screen)
    }
}

final class MetalPerFrameStateHarnessTests: MetalPerFrameStateTestCase {
    // The harness builds a frame whose cursor is where the screen's cursor is.
    func testBuildsAFrame() {
        let screen = screen(withTextAtCursor: "x")
        let view = makeView(screen)
        let state = perFrameState(view, screen: screen)
        XCTAssertEqual(state.numberOfRows, Int(Self.rows))
        XCTAssertEqual(state.cursorCoord.x, Self.cursorCoord.x)
        XCTAssertEqual(state.cursorCoord.y, Self.cursorCoord.y)
    }
}

// The GPU renderer's per-frame state, built by the harness, for a screen with scrollback.
final class MetalPerFrameStateScrolledBackTests: MetalPerFrameStateTestCase {
    override class var scrollbackLines: Int32 { 2 }

    // Each screen row holds six distinct letters: "abcdef", "ghijkl", "mnopqr" and "stuvwx".
    private func letteredScreen() -> VT100Screen {
        let screen = makeScreen()
        let rows = ["abcdef", "ghijkl", "mnopqr", "stuvwx"]
        for (i, row) in rows.enumerated() {
            feed(screen, goto(i + 1, 1) + row)
        }
        feed(screen, gotoCursor)
        return screen
    }

    private func code(_ c: screen_char_t) -> Character {
        return Character(UnicodeScalar(UInt8(truncatingIfNeeded: c.code)))
    }

    // Scrolled back one line, the cursor (screen row 1, column 2) is on the third visible row.
    // Smart Cursor Color's neighbors are still the cells around it on the screen: “c” above,
    // “h” and “j” beside it and “o” below, as the legacy renderer reads them.
    func testCursorNeighborsWhenScrolledBack() {
        let screen = letteredScreen()
        let view = makeView(screen, scrolledBack: 1)
        let state = perFrameState(view, screen: screen)
        XCTAssertEqual(state.cursorCoord.y, Self.cursorCoord.y + 1, "the view is not scrolled back one line")
        let n = state.cursorNeighbors
        XCTAssertTrue(n.valid.0.1.boolValue)
        XCTAssertEqual(code(n.chars.0.1), "c")
        XCTAssertEqual(code(n.chars.1.0), "h")
        XCTAssertEqual(code(n.chars.1.2), "j")
        XCTAssertTrue(n.valid.2.1.boolValue)
        XCTAssertEqual(code(n.chars.2.1), "o")
    }

    // At the bottom the same neighbors are read.
    func testCursorNeighborsAtTheBottom() {
        let screen = letteredScreen()
        let state = perFrameState(makeView(screen), screen: screen)
        XCTAssertEqual(state.cursorCoord.y, Self.cursorCoord.y)
        let n = state.cursorNeighbors
        XCTAssertEqual(code(n.chars.0.1), "c")
        XCTAssertEqual(code(n.chars.2.1), "o")
    }
}

// The cell under the cursor with a dual-mode background, through the GPU renderer's real
// per-frame state.
final class MetalPerFrameStateDualModeBackgroundTests: MetalPerFrameStateTestCase {
    // A background of red in light mode and green in dark mode.
    private let dualBackground = "\u{1b}[48:12:200:0:0:0:200:0m"

    // The profile's background is black, so the view is in dark mode and the cursor's cell
    // has the dark variant, green, as the cell's own background is drawn.
    func testCursorCellUsesTheDarkVariantInDarkMode() {
        let screen = screen(withTextAtCursor: dualBackground + "x\u{1b}[m")
        let state = perFrameState(makeView(screen), screen: screen)
        let background = state.cursorCellBackgroundColor
        XCTAssertGreaterThan(background.y, 0.5, "\(background) is not the dark variant")
        XCTAssertLessThan(background.x, 0.2, "\(background) is the light variant")
    }
}
