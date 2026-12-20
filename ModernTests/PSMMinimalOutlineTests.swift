//
//  PSMMinimalOutlineTests.swift
//  ModernTests
//
//  Where the Minimal theme draws the outline that sets the selected tab off from the others.
//

import XCTest
@testable import iTerm2SharedARC

final class PSMMinimalOutlineTests: XCTestCase {
    /// A dark Minimal tab bar with three tabs, laid out as a window's, and its rendering.
    private struct Rendering {
        var bar: iTermTabBarControlView
        var rep: NSBitmapImageRep
        var scale: CGFloat

        /// Whether the outline lights the point at `x`, `y` in the bar's (flipped) coordinates.
        /// The outline is much lighter than the bar and the tabs.
        func isLit(_ x: CGFloat, _ y: CGFloat) -> Bool {
            let color = rep.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.sRGB)
            return (color?.redComponent ?? 0) > 0.2
        }

        /// How many pixels across, around `x`, the outline lights at `y`.
        func litPixels(around x: CGFloat, y: CGFloat) -> Int {
            let row = Int(y * scale)
            let range = Int((x - 6) * scale)...Int((x + 6) * scale)
            return range.filter { px in
                (rep.colorAt(x: px, y: row)?.usingColorSpace(.sRGB)?.redComponent ?? 0) > 0.2
            }.count
        }
    }

    private func render(_ position: PSMTabPosition, selecting index: Int) throws -> Rendering {
        let context = FakeSettingsConditionContext()
        context.values[SettingReference(GlobalKey<Int>.tabStyleWithAutomaticOption)] = Int(iTermPreferencesTabStyle.TAB_STYLE_MINIMAL.rawValue)
        context.values[SettingReference(GlobalKey<Int>.tabViewType)] = Int(position.rawValue)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: AppearanceThemePreview.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        addTeardownBlock { window.close() }
        window.appearance = NSAppearance(named: .darkAqua)
        let preview = AppearanceThemePreview()
        preview.frame = NSRect(x: 0, y: 0, width: 600, height: AppearanceThemePreview.height)
        window.contentView = preview
        preview.refresh(in: context, enabled: true)
        let bar = try XCTUnwrap(preview.tabBar)
        XCTAssertEqual(bar.tabLocation, Int32(position.rawValue), "The bar knows which side the content is on")
        bar.tabView?.selectTabViewItem(at: index)
        preview.layoutSubtreeIfNeeded()
        bar.updateWithoutAnimation()
        let rep = try XCTUnwrap(bar.bitmapImageRepForCachingDisplay(in: bar.bounds))
        bar.cacheDisplay(in: bar.bounds, to: rep)
        return Rendering(bar: bar, rep: rep, scale: CGFloat(rep.pixelsWide) / bar.bounds.width)
    }

    /// When every tab fits and the last one, selected, ends at the add-tab button, its right side
    /// is one line, not its own border beside a stand-in for one the clip would have cut off.
    func testSelectedLastTabHasOneLineOnItsRight() throws {
        for position in [PSMTabPosition.topTab, .bottomTab] {
            let rendering = try render(position, selecting: 2)
            let cells = try XCTUnwrap(rendering.bar.cells() as? [PSMTabBarCell])
            let last = try XCTUnwrap(cells.last)
            XCTAssertEqual(last.frame.maxX, rendering.bar.scrollViewportLength,
                           "The case in question: the tab reaches the button")
            XCTAssertEqual(rendering.litPixels(around: last.frame.maxX, y: rendering.bar.bounds.midY),
                           Int(rendering.scale),
                           "One 1pt line. Tabs \(position.rawValue)")
        }
    }

    /// The outline runs along the side of a vertical bar that faces the content, open beside the
    /// selected tab: the right side of a bar on the left, the left side of a bar on the right.
    func testVerticalOutlineFacesTheContent() throws {
        for position in [PSMTabPosition.leftTab, .rightTab] {
            let rendering = try render(position, selecting: 0)
            let bounds = rendering.bar.bounds
            // Below the tabs, where nothing but the outline is drawn.
            let y = bounds.maxY - 4
            let left = rendering.isLit(0.5, y)
            let right = rendering.isLit(bounds.maxX - 0.5, y)
            if position == .leftTab {
                XCTAssertTrue(right, "A bar on the left is outlined on its right")
                XCTAssertFalse(left)
            } else {
                XCTAssertTrue(left, "A bar on the right is outlined on its left")
                XCTAssertFalse(right)
            }
        }
    }
}
