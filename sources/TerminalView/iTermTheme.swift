//
//  iTermTheme.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 3/18/19.
//

import AppKit

/// Various colors are rather complex to calculate and are needed in distant places. This class
/// provides a simple interface for computing colors and other theme-related values.
@objc(iTermTheme)
class iTermTheme: NSObject {
    private static let instance = iTermTheme()

    @objc
    static func sharedInstance() -> iTermTheme {
        return instance
    }

    /// The theme chosen in settings (the tab style preference). The initializer of an imported
    /// NS_ENUM accepts every raw value, including ones the enumeration does not name, so the
    /// fallback is never used.
    private static var preferredTabStyle: iTermPreferencesTabStyle {
        return iTermPreferencesTabStyle(rawValue: iTermPreferences.int(forKey: kPreferenceKeyTabStyle)) ?? .TAB_STYLE_LIGHT
    }

    /// Creates a new tab style for the current global settings.
    @objc(tabStyleWithDelegate:effectiveAppearance:)
    func tabStyle(with delegate: PSMMinimalTabStyleDelegate,
                  effectiveAppearance: NSAppearance) -> PSMTabStyle {
        return tabStyle(preferredStyle: Self.preferredTabStyle,
                        delegate: delegate,
                        effectiveAppearance: effectiveAppearance)
    }

    /// Whether the user chose the minimal theme.
    @objc
    private func useMinimalStyle() -> Bool {
        return Self.preferredTabStyle == .TAB_STYLE_MINIMAL
    }

    /// Returns the background color for decorative views (e.g., per-pane title bar, default
    /// status bar background).
    ///
    /// `tabHasMultipleDistinctTabColors` should be true when two or more panes in this session's
    /// tab have different (non-nil) tab colors. In the minimal theme the per-pane title bar
    /// normally blends with the session background because the shared tab bar already conveys
    /// the tab color; but when panes disagree the tab bar can only show one color, so in that
    /// case the title bar is tinted with this pane's own tab color instead.
    @objc(backgroundColorForDecorativeSubviewsInSessionWithTabColor:effectiveAppearance:sessionBackgroundColor:isFirstResponder:dimOnlyText:adjustedDimmingAmount:transparencyAlpha:tabHasMultipleDistinctTabColors:)
    func backgroundColorForDecorativeSubviewsInSession(withTabColor tabColor: NSColor?,
                                                       effectiveAppearance: NSAppearance,
                                                       sessionBackgroundColor: NSColor,
                                                       isFirstResponder: Bool,
                                                       dimOnlyText: Bool,
                                                       adjustedDimmingAmount: CGFloat,
                                                       transparencyAlpha: CGFloat,
                                                       tabHasMultipleDistinctTabColors: Bool) -> NSColor {
        // An advanced setting may give a custom color, written like #aabbcc, that replaces the
        // theme's color.
        if let customBackground = iTermAdvancedSettingsModel.paneTitleBarBackgroundColor(),
           customBackground.hasPrefix("#"),
           let custom = NSColor(fromHexString: customBackground) {
            if !isFirstResponder && iTermPreferences.bool(forKey: kPreferenceKeyDimInactiveSplitPanes) {
                return custom.it_colorByDimming(byAmount: 0.3)
            }
            return custom
        }
        if useMinimalStyle(), let tabColor, tabHasMultipleDistinctTabColors {
            // In minimal the title bar usually blends with the session background
            // (issue 10177) because the tab bar conveys the tab color. But when
            // panes in this tab have differing tab colors the tab bar can't show
            // them all, so tint each pane's title bar with its own tab color.
            if isFirstResponder {
                return tabColor
            }
            return tabColor.it_colorByDimming(byAmount: 0.3)
        }
        guard let tabColor, !useMinimalStyle() else {
            return dimmedBackgroundColor(withAppearance: effectiveAppearance,
                                         sessionBackgroundColor: sessionBackgroundColor,
                                         isFirstResponder: isFirstResponder,
                                         dimOnlyText: dimOnlyText,
                                         adjustedDimmingAmount: adjustedDimmingAmount,
                                         transparencyAlpha: transparencyAlpha)
        }
        let undimmedColor = backgroundColorForDecorativeSubviews(
            forTabColor: tabColor,
            tabStyle: effectiveAppearance.it_tabStyle(Self.preferredTabStyle),
            sessionBackgroundColor: sessionBackgroundColor)
        if isFirstResponder {
            return undimmedColor
        }
        return undimmedColor.it_colorByDimming(byAmount: 0.3)
    }

    // MARK: Status Bar Background Color

    /// Background color for the fake title bar in minimal, and for a shared status bar.
    @objc(tabBarBackgroundColorForTabColor:style:transparencyAlpha:)
    func tabBarBackgroundColor(forTabColor tabColor: NSColor?,
                               style tabStyle: PSMTabStyle,
                               transparencyAlpha: CGFloat) -> NSColor {
        if let tabColor {
            return tabColor
        }
        if PSMShouldExtendTransparencyIntoMinimalTabBar() {
            // Note that here the alpha value is used regardless of whether a tab is selected
            // because this is used for the status bar's background color.
            return tabStyle.backgroundColorSelected(true, highlightAmount: 0).withAlphaComponent(transparencyAlpha)
        }
        return tabStyle.backgroundColorSelected(true, highlightAmount: 0)
    }

    /// Default background color for the status bar. Accounts for shared vs non-shared status
    /// bars. `tabColor` is nil when the session has no tab color.
    @objc(statusBarContainerBackgroundColorForTabColor:effectiveAppearance:tabStyle:sessionBackgroundColor:isFirstResponder:dimOnlyText:adjustedDimmingAmount:transparencyAlpha:)
    func statusBarContainerBackgroundColor(forTabColor tabColor: NSColor?,
                                           effectiveAppearance: NSAppearance,
                                           tabStyle: PSMTabStyle,
                                           sessionBackgroundColor: NSColor,
                                           isFirstResponder: Bool,
                                           dimOnlyText: Bool,
                                           adjustedDimmingAmount: CGFloat,
                                           transparencyAlpha: CGFloat) -> NSColor? {
        if iTermPreferences.bool(forKey: kPreferenceKeySeparateStatusBarsPerPane) {
            return backgroundColorForDecorativeSubviewsInSession(withTabColor: tabColor,
                                                                 effectiveAppearance: effectiveAppearance,
                                                                 sessionBackgroundColor: sessionBackgroundColor,
                                                                 isFirstResponder: isFirstResponder,
                                                                 dimOnlyText: dimOnlyText,
                                                                 adjustedDimmingAmount: adjustedDimmingAmount,
                                                                 transparencyAlpha: transparencyAlpha,
                                                                 tabHasMultipleDistinctTabColors: false)
        }
        return tabBarBackgroundColor(forTabColor: tabColor,
                                     style: tabStyle,
                                     transparencyAlpha: transparencyAlpha)
    }

    // MARK: Status Bar Text Color

    /// Default text color for the status bar. PTYSession passes a nil `tabStyle` when its view's
    /// window gives none (the status bar is being set up); `tabStyle` is passed on to
    /// `terminalWindowDecorationTextColor(forBackgroundColor:effectiveAppearance:tabStyle:mainAndActive:)`,
    /// which only casts it to PSMMinimalTabStyle, so nil gives a nil minimal-style color.
    @objc(statusBarTextColorForEffectiveAppearance:marginColor:colorMap:tabStyle:mainAndActive:)
    func statusBarTextColor(forEffectiveAppearance effectiveAppearance: NSAppearance,
                            marginColor: NSColor?,
                            colorMap: iTermColorMap,
                            tabStyle: PSMTabStyle?,
                            mainAndActive: Bool) -> NSColor? {
        guard useMinimalStyle() else {
            return NSColor.labelColor
        }
        let backgroundColor: NSColor? =
            marginColor ?? colorMap.processedBackgroundColor(forBackgroundColor: colorMap.color(forKey: kColorMapBackground))
        guard let color = terminalWindowDecorationTextColor(forBackgroundColor: backgroundColor,
                                                            effectiveAppearance: effectiveAppearance,
                                                            tabStyle: tabStyle,
                                                            mainAndActive: mainAndActive) else {
            return nil
        }
        return colorMap.color(byDimmingTextColor: color.usingColorSpace(NSColorSpace.it_default()))
    }

    /// Returns the color for decorative text (e.g., per-pane title bar, default status bar text
    /// color in the minimal theme). In the minimal theme the color comes from `tabStyle` when it
    /// is a PSMMinimalTabStyle, so a nil `tabStyle`, or one of another kind, gives nil.
    @objc(terminalWindowDecorationTextColorForBackgroundColor:effectiveAppearance:tabStyle:mainAndActive:)
    func terminalWindowDecorationTextColor(forBackgroundColor backgroundColor: NSColor?,
                                           effectiveAppearance: NSAppearance,
                                           tabStyle: PSMTabStyle?,
                                           mainAndActive: Bool) -> NSColor? {
        if useMinimalStyle() {
            DLog("> begin Computing decoration color")
            return (tabStyle as? PSMMinimalTabStyle)?.textColorDefaultSelected(true,
                                                                              backgroundColor: backgroundColor,
                                                                              windowIsMainAndAppIsActive: mainAndActive)
        }
        let whiteLevel: CGFloat
        let style = effectiveAppearance.it_tabStyle(Self.preferredTabStyle)
        switch style {
        case .TAB_STYLE_AUTOMATIC, .TAB_STYLE_COMPACT, .TAB_STYLE_MINIMAL:
            // it_tabStyle maps these onto light, dark, or their high contrast forms.
            it_assert(false, "it_tabStyle returned \(style.rawValue)")
            fallthrough

        case .TAB_STYLE_LIGHT:
            whiteLevel = 0.2

        case .TAB_STYLE_LIGHT_HIGH_CONTRAST:
            whiteLevel = 0

        case .TAB_STYLE_DARK:
            whiteLevel = 0.8

        case .TAB_STYLE_DARK_HIGH_CONTRAST:
            whiteLevel = 1

        @unknown default:
            // A style the enumeration does not name (only a hand-edited setting can produce one)
            // has no gray level, so there is no color.
            return nil
        }
        return NSColor(calibratedWhite: whiteLevel, alpha: 1)
    }

    // MARK: Status Bar Edge Separator Color

    /// Color for the separator drawn between the status bar and the terminal content. Returns
    /// nil in non-minimal themes, where callers should fall back to the system separator color.
    /// In the minimal theme it returns the same color used to outline the selected tab.
    @objc(statusBarEdgeSeparatorColorForTabStyle:)
    func statusBarEdgeSeparatorColor(for tabStyle: PSMTabStyle?) -> NSColor? {
        guard useMinimalStyle() else {
            // Callers fall back to the system separator color, which matches the
            // workgroup toolbar's dividers in the non-minimal themes.
            return nil
        }
        return (tabStyle as? PSMMinimalTabStyle)?.outlineColor()
    }

    // MARK: - Private

    // MARK: Session Decoration Background Color

    /// A pane title bar's color for a tab color: the tab color's hue, with its saturation and
    /// brightness moved toward what suits the concrete style `tabStyle`.
    @objc(backgroundColorForDecorativeSubviewsForTabColor:tabStyle:sessionBackgroundColor:)
    private func backgroundColorForDecorativeSubviews(forTabColor tabColor: NSColor,
                                                      tabStyle: iTermPreferencesTabStyle,
                                                      sessionBackgroundColor: NSColor) -> NSColor {
        if useMinimalStyle() {
            return sessionBackgroundColor
        }

        let hue = tabColor.hueComponent
        let saturation = tabColor.saturationComponent
        let brightness = tabColor.brightnessComponent
        switch tabStyle {
        case .TAB_STYLE_AUTOMATIC, .TAB_STYLE_COMPACT, .TAB_STYLE_MINIMAL:
            break

        case .TAB_STYLE_LIGHT:
            return NSColor(calibratedHue: hue,
                           saturation: saturation * 0.5,
                           brightness: max(0.7, brightness),
                           alpha: 1)
        case .TAB_STYLE_LIGHT_HIGH_CONTRAST:
            return NSColor(calibratedHue: hue,
                           saturation: saturation * 0.25,
                           brightness: max(0.85, brightness),
                           alpha: 1)
        case .TAB_STYLE_DARK:
            return NSColor(calibratedHue: hue,
                           saturation: saturation * 0.75,
                           brightness: min(0.3, brightness),
                           alpha: 1)
        case .TAB_STYLE_DARK_HIGH_CONTRAST:
            return NSColor(calibratedHue: hue,
                           saturation: saturation * 0.95,
                           brightness: min(0.15, brightness),
                           alpha: 1)
        @unknown default:
            break
        }
        // Callers pass a concrete style from it_tabStyle, which is never automatic, compact or
        // minimal.
        it_assert(false, "Unexpected tab style \(tabStyle.rawValue)")
        return tabColor
    }

    /// A pane title bar's color when it has no tab color, or in the minimal theme: a gray for
    /// the theme in the other themes, and the session's background in the minimal theme.
    @objc(dimmedBackgroundColorWithAppearance:sessionBackgroundColor:isFirstResponder:dimOnlyText:adjustedDimmingAmount:transparencyAlpha:)
    private func dimmedBackgroundColor(withAppearance appearance: NSAppearance,
                                       sessionBackgroundColor: NSColor,
                                       isFirstResponder: Bool,
                                       dimOnlyText: Bool,
                                       adjustedDimmingAmount: CGFloat,
                                       transparencyAlpha: CGFloat) -> NSColor {
        let inactive = !isFirstResponder
        if useMinimalStyle() {
            var color = sessionBackgroundColor
            if inactive && !dimOnlyText {
                color = color.colorDimmed(by: adjustedDimmingAmount, towardsGrayLevel: 0.5)
            }
            if PSMShouldExtendTransparencyIntoMinimalTabBar() {
                return color.withAlphaComponent(transparencyAlpha)
            }
            return color
        }
        let whiteLevel: CGFloat
        let style = appearance.it_tabStyle(Self.preferredTabStyle)
        switch style {
        case .TAB_STYLE_AUTOMATIC, .TAB_STYLE_COMPACT, .TAB_STYLE_MINIMAL:
            // it_tabStyle maps these onto light, dark, or their high contrast forms.
            it_assert(false, "it_tabStyle returned \(style.rawValue)")
            fallthrough
        case .TAB_STYLE_LIGHT:
            whiteLevel = inactive ? 0.58 : 0.70
        case .TAB_STYLE_LIGHT_HIGH_CONTRAST:
            whiteLevel = inactive ? 0.68 : 0.80
        case .TAB_STYLE_DARK:
            whiteLevel = inactive ? 0.18 : 0.27
        case .TAB_STYLE_DARK_HIGH_CONTRAST:
            whiteLevel = inactive ? 0.08 : 0.17
        @unknown default:
            // A style the enumeration does not name (only a hand-edited setting can produce one)
            // gets black.
            whiteLevel = 0
        }
        return NSColor(calibratedWhite: whiteLevel, alpha: 1)
    }
}
