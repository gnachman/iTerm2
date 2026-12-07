//
//  SubtitleSupport.swift
//  iTerm2
//
//  Whether tabs can show a subtitle (a second line of text), which needs a tall enough tab bar.
//  Shared by Profiles › General and the new Edit Session window's General page.
//

import AppKit

@objc(iTermSubtitleSupport)
final class SubtitleSupport: NSObject {
    /// Taller tab bars than this have room for a subtitle.
    private static let tallTabBarHeight = 28.0

    /// Whether tabs show subtitles with this tab style and the current tab bar height.
    @objc(subtitlesAllowedWithTabStyle:)
    static func subtitlesAllowed(tabStyle: Int) -> Bool {
        let tall = iTermAdvancedSettingsModel.defaultTabBarHeight() >= tallTabBarHeight
        if #available(macOS 26, *) {
            return tabStyle == Int(iTermPreferencesTabStyle.TAB_STYLE_COMPACT.rawValue) ? tall : true
        }
        return tabStyle == Int(iTermPreferencesTabStyle.TAB_STYLE_MINIMAL.rawValue) || tall
    }

    /// Whether tabs show subtitles with the current settings.
    @objc static var subtitlesAllowed: Bool {
        subtitlesAllowed(tabStyle: Int(iTermPreferences.int(forKey: kPreferenceKeyTabStyle)))
    }

    /// Makes the tab bar tall enough for subtitles, as the button offered where subtitles aren't
    /// shown does.
    @objc static func enableTallTabBar() {
        DLog("Enable tall tab bar for subtitles")
        iTermAdvancedSettingsModel.setDefaultTabBarHeight(tallTabBarHeight)
        NotificationCenter.default.post(name: .refreshTerminal, object: nil)
    }
}
