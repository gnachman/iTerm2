//
//  BarCursorShadowTests.swift
//  ModernTests
//
//  The shadow of a vertical bar cursor, with Cursor Shadow on, is one point wide and lies just
//  right of the bar, whatever the advanced setting “Width of vertical bar cursor” is. Both
//  renderers are held to the same place: the shadow's first column is the one after the bar's
//  last column, and it is one point wide.
//

import XCTest
import AppKit
@testable import iTerm2SharedARC

// A bar four points wide.
private let barWidth: CGFloat = 4

final class LegacyBarCursorShadowTests: LegacyCursorDrawingTestCase {
    func testShadowIsBesideAWideBar() {
        withAdvancedSetting("VerticalBarCursorWidth", barWidth) {
            let screen = screen(withTextAtCursor: "")
            // Over a dark cursor the shadow is white at half opacity, which shows over black.
            let bitmap = render(screen, cursor: .bar, options: Options(shadow: true, darkCursor: true))
            let bar = cursorColoredPixels(bitmap)
            let shadow = cursorCell(width: 2).filter { Self.close(Self.components(bitmap, $0), (0.5, 0.5, 0.5), 0.04) }
            guard let barLeft = bar.map(\.x).min(), let barRight = bar.map(\.x).max(),
                  let shadowLeft = shadow.map(\.x).min(), let shadowRight = shadow.map(\.x).max() else {
                XCTFail("bar \(bar.count) pixels, shadow \(shadow.count) pixels")
                return
            }
            XCTAssertEqual(barRight - barLeft + 1, Int(barWidth))
            XCTAssertEqual(barLeft, cursorCell()[0].x)
            XCTAssertEqual(shadowLeft, barRight + 1, "the shadow is not just right of the bar")
            XCTAssertEqual(shadowRight - shadowLeft + 1, 1, "the shadow is not one point wide")
        }
    }
}

final class MetalBarCursorShadowTests: MetalCursorDrawingTestCase {
    private func columns(_ cursor: Cursor, scale: CGFloat) throws -> (left: Int, right: Int)? {
        let options = Options(scale: scale, darkCursor: true)
        var hidden = options
        hidden.cursorVisible = false
        let changed = changedPixels(try renderCursor(cursor, options: options), try renderCursor(cursor, options: hidden))
        guard let left = changed.map(\.0).min(), let right = changed.map(\.0).max() else {
            return nil
        }
        return (left, right)
    }

    func testShadowIsBesideAWideBar() throws {
        try withAdvancedSetting("VerticalBarCursorWidth", barWidth) {
            for scale: CGFloat in [1, 2] {
                guard let bar = try columns(.bar, scale: scale),
                      let shadow = try columns(.barShadow, scale: scale) else {
                    XCTFail("scale \(scale): nothing was drawn")
                    continue
                }
                XCTAssertEqual(bar.right - bar.left + 1, Int(barWidth * scale), "scale \(scale)")
                XCTAssertEqual(shadow.left, bar.right + 1, "scale \(scale): the shadow is not just right of the bar")
                XCTAssertEqual(shadow.right - shadow.left + 1, Int(scale), "scale \(scale): the shadow is not one point wide")
            }
        }
    }
}
