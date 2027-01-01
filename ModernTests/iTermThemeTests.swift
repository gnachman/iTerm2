//
//  iTermThemeTests.swift
//  ModernTests
//
//  The colors iTermTheme computes for tab bars, pane title bars and status bars, for each theme
//  (the tab style setting), light and dark appearances, tab colors and focus.
//

import XCTest
@testable import iTerm2SharedARC

/// Supplies the background color a minimal tab style blends its tab bar with.
private final class ThemeTestMinimalStyleDelegate: NSObject, PSMMinimalTabStyleDelegate {
    private let color: NSColor?

    init(color: NSColor?) {
        self.color = color
    }

    func minimalTabStyleBackgroundColor() -> NSColor? {
        return color
    }
}

final class iTermThemeTests: XCTestCase {
    private var savedTabStyle: Int32 = 0
    private var savedDimInactiveSplitPanes = false
    private var savedSeparateStatusBarsPerPane = false
    // Tab styles hold their tab bars weakly, so the test keeps them.
    private var tabBars = [PSMTabBarControl]()

    private let aqua = iTermThemeTests.appearance(.aqua)
    private let darkAqua = iTermThemeTests.appearance(.darkAqua)
    // A tab color whose hue, saturation and brightness each change under every theme's tint.
    private let tabColor = NSColor(calibratedRed: 0.2, green: 0.6, blue: 0.4, alpha: 1)
    private let sessionBackground = NSColor(calibratedRed: 0.1, green: 0.15, blue: 0.3, alpha: 1)
    private let minimalDelegate = ThemeTestMinimalStyleDelegate(color: NSColor(calibratedRed: 0.3, green: 0.2, blue: 0.1, alpha: 1))

    private var theme: iTermTheme {
        return iTermTheme.sharedInstance()
    }

    private let allThemes: [iTermPreferencesTabStyle] = [
        .TAB_STYLE_LIGHT, .TAB_STYLE_DARK, .TAB_STYLE_LIGHT_HIGH_CONTRAST, .TAB_STYLE_DARK_HIGH_CONTRAST,
        .TAB_STYLE_AUTOMATIC, .TAB_STYLE_MINIMAL, .TAB_STYLE_COMPACT
    ]

    override func setUp() {
        super.setUp()
        savedTabStyle = iTermPreferences.int(forKey: kPreferenceKeyTabStyle)
        savedDimInactiveSplitPanes = iTermPreferences.bool(forKey: kPreferenceKeyDimInactiveSplitPanes)
        savedSeparateStatusBarsPerPane = iTermPreferences.bool(forKey: kPreferenceKeySeparateStatusBarsPerPane)
        iTermPreferences.setBool(false, forKey: kPreferenceKeyDimInactiveSplitPanes)
        iTermPreferences.setBool(false, forKey: kPreferenceKeySeparateStatusBarsPerPane)
        // An empty custom pane title bar color means the theme decides.
        pinAdvancedSetting("PaneTitleBarBackgroundColor", to: "")
    }

    override func tearDown() {
        iTermPreferences.setInt(savedTabStyle, forKey: kPreferenceKeyTabStyle)
        iTermPreferences.setBool(savedDimInactiveSplitPanes, forKey: kPreferenceKeyDimInactiveSplitPanes)
        iTermPreferences.setBool(savedSeparateStatusBarsPerPane, forKey: kPreferenceKeySeparateStatusBarsPerPane)
        super.tearDown()
    }

    // MARK: - Helpers

    private static func appearance(_ name: NSAppearance.Name) -> NSAppearance {
        guard let appearance = NSAppearance(named: name) else {
            it_fatalError("The system has no \(name.rawValue) appearance")
        }
        return appearance
    }

    private func setTheme(_ style: iTermPreferencesTabStyle) {
        iTermPreferences.setInt(style.rawValue, forKey: kPreferenceKeyTabStyle)
    }

    private func name(_ appearance: NSAppearance) -> String {
        return appearance.name.rawValue
    }

    /// Fails unless the two colors are both nil, or are in the same color space with exactly the
    /// same components.
    private func assertSameColor(_ actual: NSColor?,
                                 _ expected: NSColor?,
                                 _ what: String,
                                 file: StaticString = #filePath,
                                 line: UInt = #line) {
        guard let actual, let expected else {
            XCTAssertTrue(actual == nil && expected == nil,
                          "\(what): got \(String(describing: actual)), expected \(String(describing: expected))",
                          file: file, line: line)
            return
        }
        XCTAssertEqual(actual.type, expected.type, "\(what): color type", file: file, line: line)
        guard actual.type == .componentBased, expected.type == .componentBased else {
            XCTAssertEqual(actual, expected, what, file: file, line: line)
            return
        }
        XCTAssertEqual(actual.colorSpace, expected.colorSpace, "\(what): color space", file: file, line: line)
        XCTAssertEqual(actual.cgColor.components, expected.cgColor.components,
                       "\(what): got \(actual), expected \(expected)", file: file, line: line)
    }

    /// A minimal tab style attached to a tab bar, as every minimal style in a window is. The tab
    /// bar has no delegate, so each of its options reads as zero.
    private func minimalStyle() -> PSMMinimalTabStyle {
        let tabBar = PSMTabBarControl(frame: NSRect(x: 0, y: 0, width: 400, height: 24))
        tabBars.append(tabBar)
        let style = PSMMinimalTabStyle()
        style.delegate = minimalDelegate
        style.tabBar = tabBar
        return style
    }

    private func gray(_ white: CGFloat) -> NSColor {
        return NSColor(calibratedWhite: white, alpha: 1)
    }

    /// The tint each non-minimal theme gives a pane title bar for a tab color.
    private func tinted(_ color: NSColor, _ style: iTermPreferencesTabStyle) -> NSColor {
        let hue = color.hueComponent
        let saturation = color.saturationComponent
        let brightness = color.brightnessComponent
        switch style {
        case .TAB_STYLE_LIGHT:
            return NSColor(calibratedHue: hue, saturation: saturation * 0.5, brightness: max(0.7, brightness), alpha: 1)
        case .TAB_STYLE_LIGHT_HIGH_CONTRAST:
            return NSColor(calibratedHue: hue, saturation: saturation * 0.25, brightness: max(0.85, brightness), alpha: 1)
        case .TAB_STYLE_DARK:
            return NSColor(calibratedHue: hue, saturation: saturation * 0.75, brightness: min(0.3, brightness), alpha: 1)
        case .TAB_STYLE_DARK_HIGH_CONTRAST:
            return NSColor(calibratedHue: hue, saturation: saturation * 0.95, brightness: min(0.15, brightness), alpha: 1)
        default:
            XCTFail("No tint for \(style.rawValue)")
            return color
        }
    }

    /// The concrete style a theme resolves to under an appearance, for the themes that are not
    /// minimal.
    private func resolved(_ style: iTermPreferencesTabStyle, _ appearance: NSAppearance) -> iTermPreferencesTabStyle {
        switch style {
        case .TAB_STYLE_AUTOMATIC, .TAB_STYLE_COMPACT:
            return appearance.name == .darkAqua ? .TAB_STYLE_DARK : .TAB_STYLE_LIGHT
        default:
            return style
        }
    }

    private func decorativeBackground(tabColor: NSColor?,
                                      appearance: NSAppearance,
                                      isFirstResponder: Bool,
                                      dimOnlyText: Bool = false,
                                      dimming: CGFloat = 0.4,
                                      alpha: CGFloat = 0.6,
                                      multipleTabColors: Bool = false) -> NSColor {
        return theme.backgroundColorForDecorativeSubviewsInSession(withTabColor: tabColor,
                                                                    effectiveAppearance: appearance,
                                                                    sessionBackgroundColor: sessionBackground,
                                                                    isFirstResponder: isFirstResponder,
                                                                    dimOnlyText: dimOnlyText,
                                                                    adjustedDimmingAmount: dimming,
                                                                    transparencyAlpha: alpha,
                                                                    tabHasMultipleDistinctTabColors: multipleTabColors)
    }

    // MARK: - sharedInstance

    func testSharedInstanceIsOneObjectOfTheClass() {
        let first = iTermTheme.sharedInstance()
        let second = iTermTheme.sharedInstance()
        XCTAssertTrue(first === second)
        XCTAssertTrue(type(of: first) == iTermTheme.self)
    }

    // MARK: - tabStyleWithDelegate:effectiveAppearance:

    func testTabStyleFollowsThemePreference() throws {
        for style in allThemes {
            setTheme(style)
            for appearance in [aqua, darkAqua] {
                let actual = theme.tabStyle(with: minimalDelegate, effectiveAppearance: appearance)
                let expected = theme.tabStyle(preferredStyle: style,
                                              delegate: minimalDelegate,
                                              effectiveAppearance: appearance)
                XCTAssertTrue(type(of: actual) == type(of: expected),
                              "theme \(style.rawValue) in \(name(appearance)): \(type(of: actual)) vs \(type(of: expected))")
                if style == .TAB_STYLE_MINIMAL {
                    let minimal = try XCTUnwrap(actual as? PSMMinimalTabStyle)
                    XCTAssertTrue(minimal.delegate === minimalDelegate)
                }
            }
        }
    }

    // MARK: - useMinimalStyle

    /// Only the minimal theme takes the minimal branches: the status bar's edge separator has a
    /// color only there.
    func testMinimalBranchesAreTakenOnlyForMinimalTheme() {
        let style = minimalStyle()
        for themeValue in allThemes {
            setTheme(themeValue)
            let color = theme.statusBarEdgeSeparatorColor(for: style)
            if themeValue == .TAB_STYLE_MINIMAL {
                XCTAssertNotNil(color, "theme \(themeValue.rawValue)")
            } else {
                XCTAssertNil(color, "theme \(themeValue.rawValue)")
            }
        }
    }

    // MARK: - statusBarEdgeSeparatorColorForTabStyle:

    func testEdgeSeparatorColorIsMinimalOutlineColor() {
        setTheme(.TAB_STYLE_MINIMAL)
        let style = minimalStyle()
        assertSameColor(theme.statusBarEdgeSeparatorColor(for: style), style.outlineColor(), "minimal style")
        assertSameColor(theme.statusBarEdgeSeparatorColor(for: PSMDarkTabStyle()), nil, "a style that is not minimal")
        assertSameColor(theme.statusBarEdgeSeparatorColor(for: nil), nil, "no style")

        setTheme(.TAB_STYLE_DARK)
        assertSameColor(theme.statusBarEdgeSeparatorColor(for: style), nil, "dark theme")
    }

    // MARK: - terminalWindowDecorationTextColorForBackgroundColor:...

    func testDecorationTextColorIsThemeGrayOutsideMinimal() {
        let cases: [(iTermPreferencesTabStyle, NSAppearance, CGFloat)] = [
            (.TAB_STYLE_LIGHT, darkAqua, 0.2),
            (.TAB_STYLE_LIGHT_HIGH_CONTRAST, darkAqua, 0),
            (.TAB_STYLE_DARK, aqua, 0.8),
            (.TAB_STYLE_DARK_HIGH_CONTRAST, aqua, 1),
            (.TAB_STYLE_AUTOMATIC, aqua, 0.2),
            (.TAB_STYLE_AUTOMATIC, darkAqua, 0.8),
            (.TAB_STYLE_COMPACT, aqua, 0.2),
            (.TAB_STYLE_COMPACT, darkAqua, 0.8),
        ]
        for (style, appearance, white) in cases {
            setTheme(style)
            for mainAndActive in [true, false] {
                let color = theme.terminalWindowDecorationTextColor(forBackgroundColor: sessionBackground,
                                                                    effectiveAppearance: appearance,
                                                                    tabStyle: PSMYosemiteTabStyle(),
                                                                    mainAndActive: mainAndActive)
                assertSameColor(color, gray(white), "theme \(style.rawValue) in \(name(appearance)), main \(mainAndActive)")
            }
        }
    }

    func testDecorationTextColorInMinimalComesFromTabStyle() {
        setTheme(.TAB_STYLE_MINIMAL)
        let style = minimalStyle()
        for background in [sessionBackground, NSColor(calibratedWhite: 0.9, alpha: 1)] {
            for mainAndActive in [true, false] {
                for appearance in [aqua, darkAqua] {
                    let color = theme.terminalWindowDecorationTextColor(forBackgroundColor: background,
                                                                        effectiveAppearance: appearance,
                                                                        tabStyle: style,
                                                                        mainAndActive: mainAndActive)
                    let expected = style.textColorDefaultSelected(true,
                                                                  backgroundColor: background,
                                                                  windowIsMainAndAppIsActive: mainAndActive)
                    assertSameColor(color, expected, "\(background), main \(mainAndActive), \(name(appearance))")
                }
            }
        }
        let other = theme.terminalWindowDecorationTextColor(forBackgroundColor: sessionBackground,
                                                            effectiveAppearance: aqua,
                                                            tabStyle: PSMYosemiteTabStyle(),
                                                            mainAndActive: true)
        assertSameColor(other, nil, "a style that is not minimal")
        let none = theme.terminalWindowDecorationTextColor(forBackgroundColor: sessionBackground,
                                                           effectiveAppearance: aqua,
                                                           tabStyle: nil,
                                                           mainAndActive: true)
        assertSameColor(none, nil, "no style")
    }

    // MARK: - statusBarTextColorForEffectiveAppearance:...

    private func colorMap() -> iTermColorMap {
        let map = iTermColorMap()
        map.setColor(NSColor(calibratedRed: 0.05, green: 0.1, blue: 0.2, alpha: 1), forKey: kColorMapBackground)
        return map
    }

    func testStatusBarTextColorOutsideMinimalIsLabelColor() {
        let map = colorMap()
        for style in allThemes where style != .TAB_STYLE_MINIMAL {
            setTheme(style)
            for appearance in [aqua, darkAqua] {
                let color = theme.statusBarTextColor(forEffectiveAppearance: appearance,
                                                     marginColor: sessionBackground,
                                                     colorMap: map,
                                                     tabStyle: PSMYosemiteTabStyle(),
                                                     mainAndActive: true)
                assertSameColor(color, NSColor.labelColor, "theme \(style.rawValue) in \(name(appearance))")
            }
        }
    }

    func testStatusBarTextColorInMinimalIsDimmedDecorationColor() throws {
        setTheme(.TAB_STYLE_MINIMAL)
        let map = colorMap()
        let style = minimalStyle()
        let processedBackground = try XCTUnwrap(map.processedBackgroundColor(forBackgroundColor: map.color(forKey: kColorMapBackground)))
        for (margin, background) in [(sessionBackground as NSColor?, sessionBackground), (nil, processedBackground)] {
            for mainAndActive in [true, false] {
                let color = theme.statusBarTextColor(forEffectiveAppearance: darkAqua,
                                                     marginColor: margin,
                                                     colorMap: map,
                                                     tabStyle: style,
                                                     mainAndActive: mainAndActive)
                let decoration = style.textColorDefaultSelected(true,
                                                                backgroundColor: background,
                                                                windowIsMainAndAppIsActive: mainAndActive)
                let expected = map.color(byDimmingTextColor: decoration.usingColorSpace(NSColorSpace.it_default()))
                assertSameColor(color, expected, "margin \(String(describing: margin)), main \(mainAndActive)")
            }
        }
        let none = theme.statusBarTextColor(forEffectiveAppearance: darkAqua,
                                            marginColor: sessionBackground,
                                            colorMap: map,
                                            tabStyle: nil,
                                            mainAndActive: true)
        assertSameColor(none, nil, "no style")
    }

    // MARK: - backgroundColorForDecorativeSubviewsInSessionWithTabColor:...

    /// The advanced setting for a custom pane title bar color wins over the theme when it is a
    /// color written with a leading #, and is dimmed for an inactive pane only when inactive panes
    /// are dimmed.
    func testDecorativeBackgroundUsesCustomAdvancedSettingColor() throws {
        setTheme(.TAB_STYLE_DARK)
        pinAdvancedSetting("PaneTitleBarBackgroundColor", to: "#336699")
        let custom = try XCTUnwrap(NSColor(fromHexString: "#336699"))
        for dimInactive in [false, true] {
            iTermPreferences.setBool(dimInactive, forKey: kPreferenceKeyDimInactiveSplitPanes)
            for tab in [tabColor as NSColor?, nil] {
                assertSameColor(decorativeBackground(tabColor: tab, appearance: aqua, isFirstResponder: true),
                                custom,
                                "active, dim inactive \(dimInactive)")
                assertSameColor(decorativeBackground(tabColor: tab, appearance: aqua, isFirstResponder: false),
                                dimInactive ? custom.it_colorByDimming(byAmount: 0.3) : custom,
                                "inactive, dim inactive \(dimInactive)")
            }
        }

        // Without the leading #, or when it is not a color, the setting is ignored.
        for value in ["336699", "#not a color"] {
            pinAdvancedSetting("PaneTitleBarBackgroundColor", to: value)
            assertSameColor(decorativeBackground(tabColor: nil, appearance: aqua, isFirstResponder: true),
                            gray(0.27),
                            value)
        }
    }

    /// In the minimal theme a pane's title bar shows its tab color only when the panes of the tab
    /// have different tab colors, and otherwise follows the session background.
    func testDecorativeBackgroundInMinimalUsesTabColorWhenPaneColorsDiffer() {
        setTheme(.TAB_STYLE_MINIMAL)
        assertSameColor(decorativeBackground(tabColor: tabColor, appearance: aqua, isFirstResponder: true, multipleTabColors: true),
                        tabColor,
                        "active")
        assertSameColor(decorativeBackground(tabColor: tabColor, appearance: aqua, isFirstResponder: false, multipleTabColors: true),
                        tabColor.it_colorByDimming(byAmount: 0.3),
                        "inactive")
        assertSameColor(decorativeBackground(tabColor: tabColor, appearance: aqua, isFirstResponder: true, multipleTabColors: false),
                        sessionBackground.withAlphaComponent(0.6),
                        "one tab color")
        assertSameColor(decorativeBackground(tabColor: nil, appearance: aqua, isFirstResponder: true, multipleTabColors: true),
                        sessionBackground.withAlphaComponent(0.6),
                        "no tab color")
    }

    // MARK: - backgroundColorForDecorativeSubviewsForTabColor:tabStyle:sessionBackgroundColor:

    func testDecorativeBackgroundTintsTabColorForEachTheme() {
        for style in allThemes where style != .TAB_STYLE_MINIMAL {
            setTheme(style)
            for appearance in [aqua, darkAqua] {
                let tint = tinted(tabColor, resolved(style, appearance))
                for multiple in [false, true] {
                    assertSameColor(decorativeBackground(tabColor: tabColor, appearance: appearance, isFirstResponder: true, multipleTabColors: multiple),
                                    tint,
                                    "active, theme \(style.rawValue) in \(name(appearance))")
                    assertSameColor(decorativeBackground(tabColor: tabColor, appearance: appearance, isFirstResponder: false, multipleTabColors: multiple),
                                    tint.it_colorByDimming(byAmount: 0.3),
                                    "inactive, theme \(style.rawValue) in \(name(appearance))")
                }
            }
        }
    }

    // MARK: - dimmedBackgroundColorWithAppearance:...

    func testDecorativeBackgroundWithoutTabColorIsThemeGray() throws {
        let grays: [iTermPreferencesTabStyle: (active: CGFloat, inactive: CGFloat)] = [
            .TAB_STYLE_LIGHT: (0.70, 0.58),
            .TAB_STYLE_LIGHT_HIGH_CONTRAST: (0.80, 0.68),
            .TAB_STYLE_DARK: (0.27, 0.18),
            .TAB_STYLE_DARK_HIGH_CONTRAST: (0.17, 0.08),
        ]
        for style in allThemes where style != .TAB_STYLE_MINIMAL {
            setTheme(style)
            for appearance in [aqua, darkAqua] {
                let levels = try XCTUnwrap(grays[resolved(style, appearance)])
                for dimOnlyText in [false, true] {
                    assertSameColor(decorativeBackground(tabColor: nil, appearance: appearance, isFirstResponder: true, dimOnlyText: dimOnlyText),
                                    gray(levels.active),
                                    "active, theme \(style.rawValue) in \(name(appearance))")
                    assertSameColor(decorativeBackground(tabColor: nil, appearance: appearance, isFirstResponder: false, dimOnlyText: dimOnlyText),
                                    gray(levels.inactive),
                                    "inactive, theme \(style.rawValue) in \(name(appearance))")
                }
            }
        }
    }

    /// In the minimal theme the title bar is the session background, made as transparent as the
    /// session, and dimmed toward gray in an inactive pane unless only text is dimmed.
    func testDecorativeBackgroundInMinimalFollowsSessionBackground() {
        setTheme(.TAB_STYLE_MINIMAL)
        for appearance in [aqua, darkAqua] {
            assertSameColor(decorativeBackground(tabColor: nil, appearance: appearance, isFirstResponder: true, dimOnlyText: false, dimming: 0.4, alpha: 0.6),
                            sessionBackground.withAlphaComponent(0.6),
                            "active in \(name(appearance))")
            assertSameColor(decorativeBackground(tabColor: nil, appearance: appearance, isFirstResponder: false, dimOnlyText: false, dimming: 0.4, alpha: 0.6),
                            sessionBackground.colorDimmed(by: 0.4, towardsGrayLevel: 0.5).withAlphaComponent(0.6),
                            "inactive in \(name(appearance))")
            assertSameColor(decorativeBackground(tabColor: nil, appearance: appearance, isFirstResponder: false, dimOnlyText: true, dimming: 0.4, alpha: 0.6),
                            sessionBackground.withAlphaComponent(0.6),
                            "inactive, dimming only text, in \(name(appearance))")
            assertSameColor(decorativeBackground(tabColor: tabColor, appearance: appearance, isFirstResponder: false, dimOnlyText: false, dimming: 0.2, alpha: 1),
                            sessionBackground.colorDimmed(by: 0.2, towardsGrayLevel: 0.5).withAlphaComponent(1),
                            "inactive with a tab color in \(name(appearance))")
        }
    }

    // MARK: - tabBarBackgroundColorForTabColor:style:transparencyAlpha:

    func testTabBarBackgroundColor() {
        let style = PSMDarkTabStyle()
        let styleBackground = style.backgroundColorSelected(true, highlightAmount: 0)
        for themeValue in allThemes {
            setTheme(themeValue)
            assertSameColor(theme.tabBarBackgroundColor(forTabColor: tabColor, style: style, transparencyAlpha: 0.5),
                            tabColor,
                            "tab color, theme \(themeValue.rawValue)")
            let expected = themeValue == .TAB_STYLE_MINIMAL ? styleBackground.withAlphaComponent(0.5) : styleBackground
            assertSameColor(theme.tabBarBackgroundColor(forTabColor: nil, style: style, transparencyAlpha: 0.5),
                            expected,
                            "no tab color, theme \(themeValue.rawValue)")
        }
    }

    // MARK: - statusBarContainerBackgroundColorForTabColor:...

    /// With a status bar per pane the status bar looks like the pane's title bar; with one shared
    /// status bar it looks like the tab bar.
    func testStatusBarContainerBackgroundFollowsSeparateStatusBarsPreference() {
        setTheme(.TAB_STYLE_DARK)
        let style = PSMDarkTabStyle()
        func container(_ tab: NSColor?, firstResponder: Bool) -> NSColor? {
            return theme.statusBarContainerBackgroundColor(forTabColor: tab,
                                                           effectiveAppearance: aqua,
                                                           tabStyle: style,
                                                           sessionBackgroundColor: sessionBackground,
                                                           isFirstResponder: firstResponder,
                                                           dimOnlyText: false,
                                                           adjustedDimmingAmount: 0.4,
                                                           transparencyAlpha: 0.5)
        }

        iTermPreferences.setBool(true, forKey: kPreferenceKeySeparateStatusBarsPerPane)
        assertSameColor(container(tabColor, firstResponder: true), tinted(tabColor, .TAB_STYLE_DARK), "separate, tab color")
        assertSameColor(container(tabColor, firstResponder: false), tinted(tabColor, .TAB_STYLE_DARK).it_colorByDimming(byAmount: 0.3), "separate, tab color, inactive")
        assertSameColor(container(nil, firstResponder: true), gray(0.27), "separate, no tab color")
        assertSameColor(container(nil, firstResponder: false), gray(0.18), "separate, no tab color, inactive")

        iTermPreferences.setBool(false, forKey: kPreferenceKeySeparateStatusBarsPerPane)
        assertSameColor(container(tabColor, firstResponder: false), tabColor, "shared, tab color")
        assertSameColor(container(nil, firstResponder: false), style.backgroundColorSelected(true, highlightAmount: 0), "shared, no tab color")

        // In the minimal theme with separate status bars the pane's own tab color is not used,
        // even when the tab's panes have different tab colors.
        setTheme(.TAB_STYLE_MINIMAL)
        iTermPreferences.setBool(true, forKey: kPreferenceKeySeparateStatusBarsPerPane)
        assertSameColor(container(tabColor, firstResponder: true), sessionBackground.withAlphaComponent(0.5), "separate, minimal")
    }
}
