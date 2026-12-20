//
//  iTermTabBarSettingsOptions.swift
//  iTerm2SharedARC
//
//  The tab bar options (PSMTabBarControlOptionKey) that come from settings alone, the same for
//  every tab bar. A window answers the rest itself, from its sessions and state, and asks this for
//  these. The theme preview in Settings, which has no window of its own, asks this too.
//

import Foundation

@objc(iTermTabBarSettingsOptions)
final class TabBarSettingsOptions: NSObject {
    /// The option's value from settings, or nil if settings don't decide it.
    @objc(valueOfOption:)
    static func value(of option: PSMTabBarControlOptionKey) -> Any? {
        let preferredStyle = iTermPreferencesTabStyle(rawValue: iTermPreferences.int(forKey: kPreferenceKeyTabStyle)) ?? .TAB_STYLE_AUTOMATIC
        let tabPosition = PSMTabPosition(rawValue: iTermPreferences.int(forKey: kPreferenceKeyTabPosition)) ?? .topTab
        return value(of: option, preferredStyle: preferredStyle, tabPosition: tabPosition)
    }

    /// The option's value for a tab bar with the theme `preferredStyle` at `tabPosition`, which
    /// may differ from what's stored (a preview of settings not yet saved).
    static func value(of option: PSMTabBarControlOptionKey,
                      preferredStyle: iTermPreferencesTabStyle,
                      tabPosition: PSMTabPosition) -> Any? {
        switch option {
        case .coloredSelectedTabOutlineStrength:
            return iTermAdvancedSettingsModel.coloredSelectedTabOutlineStrength()
        case .minimalStyleBackgroundColorDifference:
            return iTermAdvancedSettingsModel.minimalTabStyleBackgroundColorDifference()
        case .minimalTextLegibilityAdjustment:
            return iTermAdvancedSettingsModel.minimalTextLegibilityAdjustment()
        case .coloredUnselectedTabTextProminence:
            return iTermAdvancedSettingsModel.coloredUnselectedTabTextProminence()
        case .coloredMinimalOutlineStrength:
            return iTermAdvancedSettingsModel.minimalTabStyleOutlineStrength()
        case .minimalStyleTreatLeftInsetAsPartOfFirstTab:
            return iTermAdvancedSettingsModel.minimalTabStyleTreatLeftInsetAsPartOfFirstTab()
        case .minimumSpaceForLabel:
            return iTermAdvancedSettingsModel.minimumTabLabelWidth()
        case .highVisibility:
            return iTermAdvancedSettingsModel.highVisibility()
        case .coloredDrawBottomLineForHorizontalTabBar:
            return iTermAdvancedSettingsModel.drawBottomLineForHorizontalTabBar()
        case .minimalSelectedTabUnderlineProminence:
            return iTermAdvancedSettingsModel.minimalSelectedTabUnderlineProminence()
        case .fontSizeOverride:
            guard iTermAdvancedSettingsModel.useCustomTabBarFontSize() else {
                return nil
            }
            return iTermAdvancedSettingsModel.customTabBarFontSize()
        case .attachedToTitleBar:
            return attachedToTitleBar(preferredStyle: preferredStyle, tabPosition: tabPosition)
        case .htmlTabTitles:
            return iTermPreferences.bool(forKey: kPreferenceKeyHTMLTabTitles)
        case .minimalNonSelectedColoredTabAlpha:
            return iTermAdvancedSettingsModel.minimalDeslectedColoredTabAlpha()
        case .lightModeInactiveTabDarkness:
            return iTermAdvancedSettingsModel.lightModeInactiveTabDarkness()
        case .darkModeInactiveTabDarkness:
            return iTermAdvancedSettingsModel.darkModeInactiveTabDarkness()
        case .foldsSubtitleIntoTitle:
            // A Compact tab bar too short for a subtitle line shows none, as the Settings window
            // says. The tab's status dot is its icon, which stays on the title line.
            return preferredStyle != .TAB_STYLE_COMPACT
        default:
            return nil
        }
    }

    private static func attachedToTitleBar(preferredStyle: iTermPreferencesTabStyle,
                                           tabPosition: PSMTabPosition) -> Bool? {
        switch preferredStyle {
        case .TAB_STYLE_COMPACT:
            switch tabPosition {
            case .topTab:
                return false
            case .leftTab, .rightTab, .bottomTab:
                return true
            default:
                it_assert(false, "Unknown tab position")
                return nil
            }
        case .TAB_STYLE_MINIMAL, .TAB_STYLE_LIGHT, .TAB_STYLE_DARK, .TAB_STYLE_LIGHT_HIGH_CONTRAST,
                .TAB_STYLE_DARK_HIGH_CONTRAST, .TAB_STYLE_AUTOMATIC:
            return true
        @unknown default:
            return nil
        }
    }
}
