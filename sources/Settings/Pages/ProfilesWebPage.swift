//
//  ProfilesWebPage.swift
//  iTerm2
//
//  Settings > Profiles > Web, for browser profiles.
//

import AppKit

final class ProfilesWebPage: SettingsPage {
    static let identifier = "profiles.web"
    static let title = LocalizedStringResource("Settings.Profiles.Web",
                                               defaultValue: "Web",
                                               comment: "Title of the Web tab in Settings > Profiles, with settings for browser profiles")
    static let scope = SettingReference.Scope.profile

    init() {}

    func define() -> [SettingsNode] {
        [
            .section(LocalizedStringResource("Settings.Profiles.Web.PageZoomSection",
                                             defaultValue: "Page Zoom",
                                             comment: "Header of a section of browser profile settings about how much web pages are magnified"), [
                .row(LocalizedStringResource("Settings.Profiles.Web.ZoomLevel",
                                             defaultValue: "Zoom Level:",
                                             comment: "Label for a slider choosing how much web pages are magnified, in percent"),
                     .slider(.browserZoom, range: 5...500)
                        .displayName(LocalizedStringResource("Settings.Profiles.Web.PageZoom.DisplayName",
                                                             defaultValue: "Browser page zoom",
                                                             comment: "Name of the web page zoom setting in Settings search results"))
                        .xib("browserPageZoom")),
            ]),
            .row(LocalizedStringResource("Settings.Profiles.Web.Privacy",
                                         defaultValue: "Privacy:",
                                         comment: "Label for a setting about what a browser profile saves"), [
                .checkbox(LocalizedStringResource("Settings.Profiles.Web.DevNullMode",
                                                  defaultValue: "Use /dev/null mode (no history, cookies, or other data saved)",
                                                  comment: "Checkbox: whether a browser profile saves nothing, like a private window. /dev/null is the Unix file that discards everything written to it."),
                          .devNullMode)
                    .xib("devNullMode"),
            ]),
            .row(LocalizedStringResource("Settings.Profiles.Web.InstantReplay",
                                         defaultValue: "Instant Replay:",
                                         comment: "Label for a setting about Instant Replay (going back in time) in browser sessions"), [
                .checkbox(LocalizedStringResource("Settings.Profiles.Web.EnableInstantReplay",
                                                  defaultValue: "Enable Instant Replay (costs memory and CPU)",
                                                  comment: "Checkbox: whether a browser session records itself so Instant Replay can go back in time"),
                          .instantReplay)
                    .xib("enableInstantReplay"),
            ]),
        ]
    }
}
