//
//  TabMultiSelectionTintTests.swift
//  ModernTests
//
//  Selected tabs are drawn with a tint, in every theme, with the tab bar on
//  top, at the bottom, or on the left, in light and dark mode. A selected tab
//  that isn't the one on show must look different from an unselected one, and
//  the tab on show must look different when it is in the selection from when
//  it is left out of it. These render a real terminal window's tab bar
//  offscreen (no screen capture) and compare each tab's own pixels from one
//  render to the next, so they don't depend on exact colors, fonts, or how a
//  theme draws tabs next to each other.
//

import XCTest
@testable import iTerm2SharedARC

final class TabMultiSelectionTintTests: XCTestCase {
    private var savedTabStyle: Int32 = 0
    private var savedTabPosition: Int32 = 0
    private var savedAppearance: NSAppearance?
    private var fixture: TerminalWindowTestFixture?

    // How much the mean of one color channel over a tab has to change to
    // count as a visible tint. The tint is the accent color at 25% opacity
    // over the whole tab, which moves some channel by well over 0.05 on any
    // background; redrawing the same thing changes nothing.
    private let visibleChange = 0.02
    private let noChange = 0.004

    override func setUp() {
        super.setUp()
        savedTabStyle = iTermPreferences.int(forKey: kPreferenceKeyTabStyle)
        savedTabPosition = iTermPreferences.int(forKey: kPreferenceKeyTabPosition)
        savedAppearance = NSApp.appearance
    }

    override func tearDown() {
        fixture?.close()
        fixture = nil
        NSApp.appearance = savedAppearance
        iTermPreferences.setInt(savedTabStyle, forKey: kPreferenceKeyTabStyle)
        iTermPreferences.setInt(savedTabPosition, forKey: kPreferenceKeyTabPosition)
        super.tearDown()
    }

    // Values of iTermPreferencesTabStyle, which isn't imported into Swift.
    private enum Theme: Int32 {
        case light = 0
        case dark = 1
        case lightHighContrast = 2
        case darkHighContrast = 3
        case regular = 4
        case minimal = 5
        case compact = 6
    }

    // Values of PSMTabPosition.
    private static let positions: [(name: String, value: Int32)] = [("top", 0), ("bottom", 1), ("left", 2)]

    // On macOS 26 and later the Tahoe style replaces the older ones unless
    // the advanced setting asks for them, so both are drawn there.
    private var sequoiaStyleChoices: [Bool] {
        if #available(macOS 26, *) {
            return [false, true]
        }
        return [true]
    }

    private func checkTint(in theme: Theme, file: StaticString = #filePath, line: UInt = #line) throws {
        var styles = Set<String>()
        for useSequoiaStyle in sequoiaStyleChoices {
            try withAdvancedSetting("UseSequoiaStyleTabs", useSequoiaStyle) {
                for position in Self.positions {
                    for dark in [false, true] {
                        let style = try checkTint(in: theme,
                                                  position: position.value,
                                                  dark: dark,
                                                  label: "\(theme) \(position.name) \(dark ? "dark" : "light") sequoia=\(useSequoiaStyle)",
                                                  file: file,
                                                  line: line)
                        styles.insert(style)
                    }
                }
            }
        }
        print("Tab styles drawn for \(theme): \(styles.sorted())")
    }

    // Returns the name of the tab style that drew the bar.
    private func checkTint(in theme: Theme,
                           position: Int32,
                           dark: Bool,
                           label: String,
                           file: StaticString,
                           line: UInt) throws -> String {
        fixture?.close()
        fixture = nil
        iTermPreferences.setInt(theme.rawValue, forKey: kPreferenceKeyTabStyle)
        iTermPreferences.setInt(position, forKey: kPreferenceKeyTabPosition)
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let fixture = TerminalWindowTestFixture(windowType: iTermThemedWindowType(.WINDOW_TYPE_NORMAL))
        self.fixture = fixture
        for _ in 0..<3 {
            fixture.addTab()
        }
        let tabs = fixture.terminal.tabs() ?? []
        XCTAssertEqual(tabs.count, 4, label, file: file, line: line)
        let items = tabs.compactMap(\.tabViewItem)
        let bar = try XCTUnwrap(fixture.terminal.tabBarControl(), label, file: file, line: line)
        let style = String(describing: type(of: bar.style as AnyObject))
        fixture.terminal.tabView().selectTabViewItem(items[0])

        // Nothing selected, twice: drawing the same bar again changes nothing.
        let plain = try render(bar, label: label, file: file, line: line)
        let plainAgain = try render(bar, label: label, file: file, line: line)
        // Tab 0 is on show and in the selection, with Tab 2.
        bar.multiSelectedTabViewItemsForTesting = [items[0], items[2]]
        let withActive = try render(bar, label: label, file: file, line: line)
        // Tab 0 is on show but left out of the selection of Tabs 2 and 3.
        bar.multiSelectedTabViewItemsForTesting = [items[2], items[3]]
        let withoutActive = try render(bar, label: label, file: file, line: line)
        XCTAssertTrue(fixture.terminal.currentTab() === tabs[0], "precondition: \(label)", file: file, line: line)

        let activeRect = try sampleRect(of: items[0], in: bar, label: label, file: file, line: line)
        let selectedRect = try sampleRect(of: items[2], in: bar, label: label, file: file, line: line)
        let context = "\(label) style=\(style)"

        XCTAssertLessThan(change(plain, plainAgain, in: selectedRect, of: bar), noChange,
                          "drawing the same bar twice differs: \(context)", file: file, line: line)
        // (a) A selected tab that isn't on show looks different from when it
        // isn't selected.
        XCTAssertGreaterThan(change(plain, withActive, in: selectedRect, of: bar), visibleChange,
                             "a selected tab isn't tinted: \(context)", file: file, line: line)
        XCTAssertGreaterThan(change(plain, withoutActive, in: selectedRect, of: bar), visibleChange,
                             "a selected tab isn't tinted when the tab on show is left out: \(context)", file: file, line: line)
        // (b) The tab on show looks different in the selection and out of it.
        XCTAssertGreaterThan(change(withActive, withoutActive, in: activeRect, of: bar), visibleChange,
                             "the tab on show looks the same in and out of the selection: \(context)", file: file, line: line)
        XCTAssertLessThan(change(plain, withoutActive, in: activeRect, of: bar), noChange,
                          "the tab on show left out of the selection is tinted: \(context)", file: file, line: line)
        return style
    }

    private func render(_ bar: PSMTabBarControl,
                        label: String,
                        file: StaticString,
                        line: UInt) throws -> NSBitmapImageRep {
        bar.updateWithoutAnimation()
        XCTAssertFalse(bar.bounds.isEmpty, "the tab bar has no size: \(label)", file: file, line: line)
        let rep = try XCTUnwrap(bar.bitmapImageRepForCachingDisplay(in: bar.bounds), label, file: file, line: line)
        bar.effectiveAppearance.performAsCurrentDrawingAppearance {
            bar.cacheDisplay(in: bar.bounds, to: rep)
        }
        return rep
    }

    // The middle of the tab, in the bar's coordinates, away from its edges,
    // where themes draw separators and borders.
    private func sampleRect(of item: NSTabViewItem,
                            in bar: PSMTabBarControl,
                            label: String,
                            file: StaticString,
                            line: UInt) throws -> NSRect {
        let cells = bar.cells().compactMap { $0 as? PSMTabBarCell }
        let cell = try XCTUnwrap(cells.first { $0.representedObject as? NSTabViewItem === item && !$0.isTabGroupChip },
                                 label, file: file, line: line)
        XCTAssertFalse(cell.frame.isEmpty, "a tab isn't drawn: \(label)", file: file, line: line)
        return cell.frame.insetBy(dx: cell.frame.width * 0.2, dy: cell.frame.height * 0.25)
    }

    // The largest change in the mean of a color channel over `rect`.
    private func change(_ before: NSBitmapImageRep,
                        _ after: NSBitmapImageRep,
                        in rect: NSRect,
                        of bar: NSView) -> Double {
        let a = meanColor(of: before, in: rect, of: bar)
        let b = meanColor(of: after, in: rect, of: bar)
        return zip(a, b).map { abs($0 - $1) }.max() ?? 0
    }

    private func meanColor(of rep: NSBitmapImageRep, in rect: NSRect, of bar: NSView) -> [Double] {
        let scaleX = Double(rep.pixelsWide) / Double(bar.bounds.width)
        let scaleY = Double(rep.pixelsHigh) / Double(bar.bounds.height)
        // Bitmap rows run top down.
        let top = bar.isFlipped ? rect.minY : bar.bounds.height - rect.maxY
        let minX = max(0, Int((Double(rect.minX) * scaleX).rounded()))
        let maxX = min(rep.pixelsWide, Int((Double(rect.maxX) * scaleX).rounded()))
        let minY = max(0, Int((Double(top) * scaleY).rounded()))
        let maxY = min(rep.pixelsHigh, Int((Double(top + rect.height) * scaleY).rounded()))
        var sums = [0.0, 0.0, 0.0]
        var count = 0.0
        for y in minY..<max(minY, maxY) {
            for x in minX..<max(minX, maxX) {
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else {
                    continue
                }
                sums[0] += Double(color.redComponent)
                sums[1] += Double(color.greenComponent)
                sums[2] += Double(color.blueComponent)
                count += 1
            }
        }
        guard count > 0 else {
            return sums
        }
        return sums.map { $0 / count }
    }

    // MARK: - Tests

    func testTintInTheRegularTheme() throws {
        try checkTint(in: .regular)
    }

    func testTintInTheLightTheme() throws {
        try checkTint(in: .light)
    }

    func testTintInTheDarkTheme() throws {
        try checkTint(in: .dark)
    }

    func testTintInTheLightHighContrastTheme() throws {
        try checkTint(in: .lightHighContrast)
    }

    func testTintInTheDarkHighContrastTheme() throws {
        try checkTint(in: .darkHighContrast)
    }

    func testTintInTheCompactTheme() throws {
        try checkTint(in: .compact)
    }

    func testTintInTheMinimalTheme() throws {
        try checkTint(in: .minimal)
    }
}
