//
//  RichTabsSettingsPath.swift
//  iTerm2SharedARC
//
//  Where the rich tabs setting is in the Settings window, as text to tell the user
//  (“Settings › Profiles › Window”). Built from the Settings window's own localized labels, so
//  it reads as the window does in every language.
//

import Foundation

enum RichTabsSettingsPath {
    private static let separator = " › "

    /// “Settings › Profiles › Window”
    static var profileWindow: String {
        let settings = NSLocalizedString("PreferencePanel.SettingsWindowTitle",
                                         value: "Settings",
                                         comment: "Settings window title")
        // The Profiles toolbar item and the profile's Window tab in PreferencePanel.xib.
        let profiles = Bundle.main.localizedString(forKey: "5886.label", value: "Profiles", table: "PreferencePanel")
        let window = Bundle.main.localizedString(forKey: "4909.label", value: "Window", table: "PreferencePanel")
        return [settings, profiles, window].joined(separator: separator)
    }

    /// “Settings › Profiles › Window › Show rich tab content”
    static var showRichTabContent: String {
        let checkbox = NSLocalizedString("Profiles.Window.ShowRichTabContent",
                                         value: "Show rich tab content",
                                         comment: "Checkbox in the settings for new windows. When on, tabs in windows created with this profile show several lines of information, such as the directory and the running job.")
        return profileWindow + separator + checkbox
    }
}
