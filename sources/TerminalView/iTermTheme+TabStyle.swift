//
//  iTermTheme+TabStyle.swift
//  iTerm2SharedARC
//
//  Which tab style a theme's tab bar draws with.
//

import AppKit

extension iTermTheme {
    /// The style of a tab bar in a window with the theme `preferredStyle` and the appearance
    /// `effectiveAppearance` (which decides light or dark for the themes that follow the system).
    @objc(tabStyleForPreferredStyle:delegate:effectiveAppearance:)
    func tabStyle(preferredStyle: iTermPreferencesTabStyle,
                  delegate: PSMMinimalTabStyleDelegate?,
                  effectiveAppearance: NSAppearance) -> PSMTabStyle {
        if preferredStyle == .TAB_STYLE_MINIMAL {
            let style = PSMMinimalTabStyle()
            style.delegate = delegate
            return style
        }
        let tabStyle: iTermPreferencesTabStyle
        switch preferredStyle {
        case .TAB_STYLE_AUTOMATIC, .TAB_STYLE_COMPACT, .TAB_STYLE_MINIMAL:
            // Maps onto light, dark, or their high contrast forms.
            tabStyle = effectiveAppearance.it_tabStyle(preferredStyle)
        case .TAB_STYLE_LIGHT, .TAB_STYLE_DARK, .TAB_STYLE_LIGHT_HIGH_CONTRAST, .TAB_STYLE_DARK_HIGH_CONTRAST:
            // Use the stated style. it_tabStyle assumes you want a style based on the current
            // appearance but this is the one case where that is not true. If there is only one
            // tab and it has a dark tab color the style will be adjusted later in the call to
            // updateTabColors.
            tabStyle = preferredStyle
        @unknown default:
            tabStyle = preferredStyle
        }
        let compact = preferredStyle == .TAB_STYLE_COMPACT
        let tahoe: Bool
        if #available(macOS 26, *) {
            tahoe = !iTermAdvancedSettingsModel.useSequoiaStyleTabs()
        } else {
            tahoe = false
        }
        switch tabStyle {
        case .TAB_STYLE_LIGHT:
            if !compact, tahoe, #available(macOS 26, *) {
                return PSMTahoeTabStyle()
            }
            return PSMYosemiteTabStyle()
        case .TAB_STYLE_DARK:
            if !compact, tahoe, #available(macOS 26, *) {
                return PSMTahoeDarkTabStyle()
            }
            return PSMDarkTabStyle()
        case .TAB_STYLE_LIGHT_HIGH_CONTRAST:
            if !compact, tahoe, #available(macOS 26, *) {
                return PSMTahoeLightHighContrastTabStyle()
            }
            return PSMLightHighContrastTabStyle()
        case .TAB_STYLE_DARK_HIGH_CONTRAST:
            if !compact, tahoe, #available(macOS 26, *) {
                return PSMTahoeDarkHighContrastTabStyle()
            }
            return PSMDarkHighContrastTabStyle()
        case .TAB_STYLE_AUTOMATIC, .TAB_STYLE_COMPACT, .TAB_STYLE_MINIMAL:
            it_fatalError("it_tabStyle returned \(tabStyle.rawValue)")
        @unknown default:
            it_fatalError("Unknown tab style \(tabStyle.rawValue)")
        }
    }
}
