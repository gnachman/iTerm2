//
//  ProfilesUIElementsPage.swift
//  iTerm2
//
//  Settings › Profiles › UI Elements, in the new Settings window: the status bar, progress bars
//  and timestamps. (The classic window has these in its Session pane.)
//

import AppKit

final class ProfilesUIElementsPage: SettingsPage {
    static let identifier = "profiles.uiElements"
    static let title = LocalizedStringResource("Settings.Navigation.Profiles.UIElements",
                                               defaultValue: "UI Elements",
                                               comment: "Title of Profiles › UI Elements (status bar, progress bars and timestamps) in the Settings sidebar")
    static let scope = SettingReference.Scope.profile

    init() {}

    func define() -> [SettingsNode] {
        // Progress bars and timestamps are about terminals.
        let terminal = SettingsCondition.profileType(.terminal)
        return [statusBar, progressBars.visible(when: terminal), timestamps.visible(when: terminal),
                shellIntegrationFeatures.visible(when: terminal)]
    }

    // MARK: - Status bar

    private var statusBar: SettingsNode {
        .section(LocalizedStringResource("Settings.Profiles.Session.StatusBar",
                                         defaultValue: "Status Bar",
                                         comment: "Header of settings about the status bar"), [
            .checkbox(LocalizedStringResource("Settings.Profiles.Session.StatusBarEnabled",
                                              defaultValue: "Status bar enabled",
                                              comment: "Checkbox: sessions show a status bar"),
                      .showStatusBar)
                .toolTip(LocalizedStringResource("Settings.Profiles.Session.StatusBarToolTip",
                                                 defaultValue: "Shows a configurable status bar at the top of each session.",
                                                 comment: "Tooltip of the status bar checkbox"))
                // tmux sessions don't have status bars of their own.
                .enabled(when: !.editingTmuxSession)
                .onChange { _ in
                    NotificationCenter.default.post(name: .refreshTerminal, object: nil)
                }
                .inlineRefinement(
                    .button(LocalizedStringResource("Settings.Profiles.Session.ConfigureStatusBar",
                                                    defaultValue: "Configure Status Bar…",
                                                    comment: "Button that opens the status bar's editor"),
                            id: "session.configureStatusBar") { context in
                        StatusBarConfiguration.begin(in: context)
                    }
                    .edits([SettingReference(ProfileKey<[String: Any]>.statusBarLayout)])),
        ])
    }

    // MARK: - Progress bars

    private var progressBars: SettingsNode {
        let margins = SettingReference(scope: .global, name: kPreferenceKeyTopBottomMargins)
        var dependencies = SettingsConditionDependencies()
        dependencies.settings.insert(margins)
        return .section(LocalizedStringResource("Settings.Profiles.Session.ProgressBars",
                                                defaultValue: "Progress Bars",
                                                comment: "Header of settings about progress bars programs can show"), [
            .checkbox(LocalizedStringResource("Settings.Profiles.Session.ShowProgressBars",
                                              defaultValue: "Show progress bars",
                                              comment: "Checkbox: programs may show a progress bar at the top of the session"),
                      .enableProgressBars)
                .refinedBy([
                    .row(LocalizedStringResource("Settings.Profiles.Session.ProgressBarHeight",
                                                 defaultValue: "Height:",
                                                 comment: "Label for the progress bar's height in points"),
                         // Whole points, as the classic pane stores them (the key's type is
                         // Double, which readers convert).
                         .textField(ProfileKey<Int>(KEY_PROGRESS_BAR_HEIGHT), range: 1...100)
                            .stepper()
                            // No taller than the top margin it's drawn in.
                            .range({ _ in 1...max(1, Int(iTermPreferences.topBottomMargins())) }, dependsOn: dependencies)
                            .onClamp { typed, context in
                                guard typed > Int(iTermPreferences.topBottomMargins()),
                                      let page = context as? SettingsPageViewController,
                                      let field = page.form?.control(for: SettingReference(ProfileKey<Int>(KEY_PROGRESS_BAR_HEIGHT))),
                                      field.window != nil else {
                                    return
                                }
                                field.it_showInformativeMessage(withMarkdown: String(localized: "Settings.Profiles.Session.ProgressBarTooTallIn",
                                                                                     defaultValue: "The progress bar height can’t exceed the top margin’s height. You can change it in “\(SettingsPathReference.topBottomMargins.pathInNewWindow)”.",
                                                                                     comment: "Shown when the progress bar height is lowered to the top margin's height. Markdown. %@ is the path to a setting in Settings, such as “Settings › General › Magic › GPU rendering”, shown verbatim. Use words that take the grammatical case themselves so the path needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”)."))
                            }
                            .toolTip(LocalizedStringResource("Settings.Profiles.Session.ProgressBarHeightToolTip",
                                                             defaultValue: "The progress bar goes at the top of the session. It cannot exceed the top margin height to avoid overlapping terminal contents.",
                                                             comment: "Tooltip of the progress bar height field"))
                            .displayName(LocalizedStringResource("Settings.Profiles.Session.ProgressBarHeightName",
                                                                 defaultValue: "Progress bar height",
                                                                 comment: "Name of the progress bar height setting in Settings search results"))),
                    .row(LocalizedStringResource("Settings.Profiles.Session.ProgressBarColors",
                                                 defaultValue: "Color scheme:",
                                                 comment: "Label for the progress bar's colors"),
                         .popup(.progressBarColorScheme, Self.progressBarColorSchemes)
                            .toolTip(LocalizedStringResource("Settings.Profiles.Session.ProgressBarColorsToolTip",
                                                             defaultValue: "This sets the color of the indeterminate progress bar.",
                                                             comment: "Tooltip of the progress bar color scheme menu"))
                            .displayName(LocalizedStringResource("Settings.Profiles.Session.ProgressBarColorsName",
                                                                 defaultValue: "Progress bar color scheme",
                                                                 comment: "Name of the progress bar color setting in Settings search results"))),
                ]),
        ])
    }

    static let progressBarColorSchemes: [SettingsPopupItem] = [
        .item(LocalizedStringResource("Settings.Profiles.Session.SchemeDefault", defaultValue: "Default",
                                      comment: "Progress bar colors: the default"),
              value: iTermProgressBarColorSchemeDefault),
        .item(LocalizedStringResource("Settings.Profiles.Session.SchemeRainbow", defaultValue: "Rainbow",
                                      comment: "Progress bar colors: a rainbow"),
              value: iTermProgressBarColorSchemeRainbow),
        .item(LocalizedStringResource("Settings.Profiles.Session.SchemeRed", defaultValue: "Red",
                                      comment: "Progress bar colors: red"),
              value: iTermProgressBarColorSchemeRed),
        .item(LocalizedStringResource("Settings.Profiles.Session.SchemeGreen", defaultValue: "Green",
                                      comment: "Progress bar colors: green"),
              value: iTermProgressBarColorSchemeGreen),
        .item(LocalizedStringResource("Settings.Profiles.Session.SchemeBlue", defaultValue: "Blue",
                                      comment: "Progress bar colors: blue"),
              value: iTermProgressBarColorSchemeBlue),
        .item(LocalizedStringResource("Settings.Profiles.Session.SchemeYellow", defaultValue: "Yellow",
                                      comment: "Progress bar colors: yellow"),
              value: iTermProgressBarColorSchemeYellow),
        .item(LocalizedStringResource("Settings.Profiles.Session.SchemePurple", defaultValue: "Purple",
                                      comment: "Progress bar colors: purple"),
              value: iTermProgressBarColorSchemePurple),
        .item(LocalizedStringResource("Settings.Profiles.Session.SchemeCyan", defaultValue: "Cyan",
                                      comment: "Progress bar colors: cyan"),
              value: iTermProgressBarColorSchemeCyan),
        .item(LocalizedStringResource("Settings.Profiles.Session.SchemeOrange", defaultValue: "Orange",
                                      comment: "Progress bar colors: orange"),
              value: iTermProgressBarColorSchemeOrange),
    ]

    // MARK: - Timestamps

    private var timestamps: SettingsNode {
        .section(LocalizedStringResource("Settings.Profiles.Session.Timestamps",
                                         defaultValue: "Timestamps",
                                         comment: "Header of settings about showing when each line was output"), [
            .checkbox(LocalizedStringResource("Settings.Profiles.Session.ShowTimestamps",
                                              defaultValue: "Show timestamps",
                                              comment: "Checkbox: each line shows when it was output"),
                      .timestampsVisible)
                // The style applies to View › Show Timestamps too, with this off.
                .refinedBy([
                    .row(LocalizedStringResource("Settings.Profiles.Session.TimestampsStyle",
                                                 defaultValue: "Style:",
                                                 comment: "Label for where timestamps are shown"),
                         .popup(.timestampsStyle, [
                            .item(LocalizedStringResource("Settings.Profiles.Session.TimestampsOver",
                                                          defaultValue: "Over Contents",
                                                          comment: "Timestamps style: drawn over the text"),
                                  tag: Int(iTermTimestampsMode.overlap.rawValue)),
                            .item(LocalizedStringResource("Settings.Profiles.Session.TimestampsHover",
                                                          defaultValue: "Over Contents When Hovering over the Scroll Bar",
                                                          comment: "Timestamps style: drawn over the text while the pointer is over the scroll bar"),
                                  tag: Int(iTermTimestampsMode.hover.rawValue)),
                            .item(LocalizedStringResource("Settings.Profiles.Session.TimestampsAdjacent",
                                                          defaultValue: "Next to Contents",
                                                          comment: "Timestamps style: in a column beside the text"),
                                  tag: Int(iTermTimestampsMode.adjacent.rawValue)),
                         ])
                         .searchKeywords([
                             LocalizedStringResource("Settings.Search.Session.Timestamps", defaultValue: "Timestamps", comment: "Words that find a setting in Settings search, from what the classic Settings window said about it. Not shown."),
                             LocalizedStringResource("Settings.Search.Session.TimestampsHover", defaultValue: "Over contents when mouse hovers over scrollbar", comment: "Words that find a setting in Settings search, from what the classic Settings window said about it. Not shown."),
                         ]))
                    .independent(),
                ]),
        ])
    }

    // MARK: - Shell integration features

    private var shellIntegrationFeatures: SettingsNode {
        .section(LocalizedStringResource("Settings.Profiles.UIElements.ShellIntegrationFeatures",
                                         defaultValue: "Shell Integration Features",
                                         comment: "Header of settings for things shown in a session that need shell integration"), [
            .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.ShowMarkIndicators",
                                              defaultValue: "Show mark indicators",
                                              comment: "Checkbox: marks (such as each prompt) are shown in the left margin"),
                      .showMarkIndicators),
            .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.OffscreenCommandLine",
                                              defaultValue: "Show offscreen command line at top of session",
                                              comment: "Checkbox: when a command's output scrolls its command off the top, the command is shown at the top"),
                      .showOffscreenCommandLine)
                .toolTip(LocalizedStringResource("Settings.Profiles.Terminal.OffscreenCommandLineToolTip",
                                                 defaultValue: "When the command that produced output is partially invisible, this option shows the last line of the prompt and the command that produced the output at the top of the screen.",
                                                 comment: "Tooltip of the offscreen command line checkbox"))
                .refinedBy([
                    .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.OffscreenCommandLineForCurrent",
                                                      defaultValue: "…even for the currently running command",
                                                      comment: "Checkbox under the offscreen command line: also for the command still running"),
                              .showOffscreenCommandLineForCurrentCommand)
                        .searchKeywords([
                            LocalizedStringResource("Settings.Search.Terminal.OffscreenCommandLineToolTip", defaultValue: "When the command that produced output is partially invisible, this option shows the  last line of the prompt and the command that produced the output at the top of the screen.", comment: "Words that find a setting in Settings search, from what the classic Settings window said about it. Not shown."),
                        ]),
                ]),
            .label(LocalizedStringResource("Settings.Profiles.UIElements.ShellIntegrationRequired",
                                           defaultValue: "Shell Integration required",
                                           comment: "Note under settings that only work when shell integration is installed"))
                .attachedToPreviousRow(),
        ])
    }
}
