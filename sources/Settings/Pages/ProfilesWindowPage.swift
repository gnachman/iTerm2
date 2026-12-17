//
//  ProfilesWindowPage.swift
//  iTerm2
//
//  Settings › Profiles › Window, in the new Settings window. (The classic window keeps its own
//  pane, ProfilesWindowPreferencesViewController, which also has what's in Background.) Edit
//  Session leaves out the settings for new windows and tabs, which a session's own profile
//  doesn't use.
//

import AppKit

final class ProfilesWindowPage: SettingsPage {
    static let identifier = "profiles.window"
    static let title = LocalizedStringResource("Settings.Navigation.Profiles.WindowsAndTabs",
                                               defaultValue: "Windows & Tabs",
                                               comment: "Title of Profiles › Windows & Tabs (new windows' and tabs' size, style and titles) in the Settings sidebar")
    static let scope = SettingReference.Scope.profile

    init() {}

    /// The title fields' delegates (a text field's delegate is weak; this page lives as long as
    /// its views).
    private var titleDelegates = [iTermFunctionCallTextFieldDelegate]()

    /// A custom title field completes variables and functions, as interpolated strings do, for
    /// the window or tab it titles, and warns when the title uses a session's variables directly,
    /// as they aren't in its context.
    private func completeTitle(in view: NSView, context: iTermVariablesSuggestionContext, mistake: String) {
        guard let field = view as? NSTextField else {
            return
        }
        let delegate = iTermFunctionCallTextFieldDelegate(pathSource: iTermVariableHistory.pathSource(for: context),
                                                          passthrough: field.delegate,
                                                          functionsOnly: false)
        delegate.canWarnAboutContextMistake = true
        delegate.contextMistakeText = mistake
        field.delegate = delegate
        titleDelegates.append(delegate)
    }

    func define() -> [SettingsNode] {
        [newWindows, newTabs]
    }

    // MARK: - New windows

    private var newWindows: SettingsNode {
        .section(LocalizedStringResource("Settings.Profiles.Window.NewWindows",
                                         defaultValue: "New Windows",
                                         comment: "Header of settings for windows opened with this profile"), [
            .row(LocalizedStringResource("Settings.Profiles.Window.Style",
                                         defaultValue: "Style:",
                                         comment: "Label for the kind of window: normal, full screen, at an edge of the screen, and so on"),
                 .popup(synthetic: "window.style", .fixed(Self.styles),
                        get: { WindowSizeSettings.shownStyle(in: $0) },
                        set: { context, style in
                            WindowSizeSettings.store(style: style,
                                                     widthAsPercentage: WindowSizeSettings.usesPercentage(.width, in: context),
                                                     heightAsPercentage: WindowSizeSettings.usesPercentage(.height, in: context),
                                                     in: context)
                        })
                    .edits(WindowSizeSettings.edited)
                    .displayName(LocalizedStringResource("Settings.Profiles.Window.StyleName",
                                                         defaultValue: "Window style for new windows",
                                                         comment: "Name of the window style setting in Settings search results"))),
            .terminalOnly([
                .row(LocalizedStringResource("Settings.Profiles.Window.Size",
                                             defaultValue: "Size:",
                                             comment: "Label for a new window's size, in cells or as a percentage of the screen"),
                     .custom(id: "window.size", edits: WindowSizeSettings.edited) { context in
                         ProfileWindowSizeControl(context: context)
                     }
                     .searchKeywords([
                         LocalizedStringResource("Settings.Search.Window.WidthInColumns", defaultValue: "Window width in columns", comment: "Other words for a new window’s size (Settings › Profiles › Windows & Tabs) that find it in Settings search. Not shown."),
                         LocalizedStringResource("Settings.Search.Window.HeightInRows", defaultValue: "Window height in rows", comment: "Other words for a new window’s size (Settings › Profiles › Windows & Tabs) that find it in Settings search. Not shown."),
                         LocalizedStringResource("Settings.Search.Window.WidthPercentage", defaultValue: "Window width in percentage of screen width", comment: "Other words for a new window’s size (Settings › Profiles › Windows & Tabs) that find it in Settings search. Not shown."),
                     ])),
            ]),
            .browserOnly([
                .row(LocalizedStringResource("Settings.Profiles.Window.BrowserWidth",
                                             defaultValue: "Width (points):",
                                             comment: "Label for a new browser window's width in points"),
                     .textField(.widthInPoints, range: 1...iTermMaxInitialSessionSize)
                         .searchKeywords([
                             LocalizedStringResource("Settings.Search.Window.WidthInPixels", defaultValue: "Window width in pixels", comment: "Other words for “Width” (Settings › Profiles › Windows & Tabs) that find it in Settings search. Not shown."),
                         ])),
                .row(LocalizedStringResource("Settings.Profiles.Window.BrowserHeight",
                                             defaultValue: "Height (points):",
                                             comment: "Label for a new browser window's height in points"),
                     .textField(.heightInPoints, range: 1...iTermMaxInitialSessionSize)
                         .searchKeywords([
                             LocalizedStringResource("Settings.Search.Window.HeightInPixels", defaultValue: "Window height in pixels", comment: "Other words for “Height” (Settings › Profiles › Windows & Tabs) that find it in Settings search. Not shown."),
                         ])),
            ]),
            .row(LocalizedStringResource("Settings.Profiles.Window.Screen",
                                         defaultValue: "Screen:",
                                         comment: "Label for the display new windows open on"),
                 // A display that isn't connected shows as No Preference, as it behaves.
                 .popup(synthetic: "window.screen",
                        .lazy(rebuildOn: [NSApplication.didChangeScreenParametersNotification]) { _ in
                            Self.screens
                        },
                        get: { context in
                            let screen = SettingsValueConversion.convert(context.value(of: Self.screen), to: Int.self) ?? -1
                            return (-2..<NSScreen.screens.count).contains(screen) ? screen : -1
                        },
                        set: { context, screen in
                            context.set(screen, for: Self.screen)
                        })
                 .edits([Self.screen])
                 .displayName(LocalizedStringResource("Settings.Profiles.Window.ScreenName",
                                                      defaultValue: "Initial screen for new windows",
                                                      comment: "Name of the screen setting in Settings search results"))),
            .row(LocalizedStringResource("Settings.Profiles.Window.Space",
                                         defaultValue: "Space:",
                                         comment: "Label for the desktop (Space) new windows open in"),
                 .popup(.space, Self.spaces)
                    .onChange { context in
                        guard (SettingsValueConversion.convert(context.value(of: SettingReference(ProfileKey<Int>.space)),
                                                               to: Int.self) ?? 0) > 0 else {
                            return
                        }
                        Self.warnAboutSpaces(context)
                    }
                    .displayName(LocalizedStringResource("Settings.Profiles.Window.SpaceName",
                                                         defaultValue: "Initial desktop/space for new windows",
                                                         comment: "Name of the Space setting in Settings search results"))),
            .checkbox(LocalizedStringResource("Settings.Profiles.Window.HideAfterOpening",
                                              defaultValue: "Hide after opening",
                                              comment: "Checkbox: a new window with this profile is hidden as soon as it opens"),
                      .hideAfterOpening),
            .checkbox(LocalizedStringResource("Settings.Profiles.Window.LockSize",
                                              defaultValue: "Lock window size automatically",
                                              comment: "Checkbox: a new window's size is locked so programs can't resize it"),
                      .lockWindowSizeAutomatically),
            .checkbox(LocalizedStringResource("Settings.Profiles.Window.PreventTab",
                                              defaultValue: "Always open in a new window, never in a tab",
                                              comment: "Checkbox: this profile never opens as a tab in an existing window"),
                      .preventOpeningInATab),
            .checkbox(LocalizedStringResource("Settings.Profiles.Window.OpenToolbelt",
                                              defaultValue: "Open toolbelt",
                                              comment: "Checkbox: new windows show the toolbelt"),
                      .openToolbelt),
            .terminalOnly([
                .checkbox(LocalizedStringResource("Settings.Profiles.Window.InitialUseTransparency",
                                                  defaultValue: "Use transparency",
                                                  comment: "Checkbox: new windows start with transparency on (View › Use Transparency)"),
                          .initialUseTransparency),
            ]),
            .checkbox(LocalizedStringResource("Settings.Profiles.Window.UseCustomWindowTitle",
                                              defaultValue: "Use custom window title",
                                              comment: "Checkbox: new windows have the title given here"),
                      .useCustomWindowTitle)
                .refinedBy([
                    .textField(.customWindowTitle,
                               placeholder: LocalizedStringResource("Settings.Profiles.Window.WindowTitlePlaceholder",
                                                                    defaultValue: "Window Title (Interpolated String)",
                                                                    comment: "Placeholder of the custom window title, which can include variables"))
                        .attachedToPreviousRow()
                        .onBuild { [weak self] view, _ in
                            self?.completeTitle(in: view,
                                                context: .window,
                                                mistake: String(localized: "Settings.Profiles.Window.WindowTitleContextMistake",
                                                                defaultValue: "This interpolated string is evaluated in the window’s context, not the session’s context. To access variables in the current session, use currentTab.currentSession.sessionVariableNameHere",
                                                                comment: "Warning shown while typing a custom window title that uses a session’s variables directly. currentTab.currentSession.sessionVariableNameHere is code: don’t translate it."))
                        },
                ]),
            .checkbox(LocalizedStringResource("Settings.Profiles.Window.ShowRichTabContent",
                                              defaultValue: "Show rich tab content",
                                              comment: "Checkbox: tabs in new windows show several lines of information, such as the directory and the running job"),
                      .showRichTabContent)
                // A Set Profile Setting trigger changes only a session's own profile, which no
                // window follows, so it would do nothing.
                .hiddenFromActions()
                .inlineRefinement(
                    .button(LocalizedStringResource("Settings.Profiles.Window.EditRichTabContent",
                                                    defaultValue: "Configure…",
                                                    comment: "Button that opens the editor for the lines of information tabs show"),
                            id: "window.richTabContent") { context in
                        RichTabContentEditing.begin(in: context)
                    }
                    .edits(RichTabContentEditing.edited)
                    .displayName(LocalizedStringResource("Settings.Search.Window.RichTabContent", defaultValue: "Rich tab content", comment: "Name of a result in Settings search: the button that configures the lines of information tabs show (Settings › Profiles › Windows & Tabs)."))
                    .searchKeywords(verbatim: ["Tab lines", "Vertical tabs", "Tab height"])),
        ]).visible(when: !.editingCurrentSession)
    }

    // MARK: - New tabs

    private var newTabs: SettingsNode {
        .section(LocalizedStringResource("Settings.Profiles.Window.NewTabs",
                                         defaultValue: "New Tabs",
                                         comment: "Header of settings for tabs opened with this profile"), [
            .checkbox(LocalizedStringResource("Settings.Profiles.Window.UseCustomTabTitle",
                                              defaultValue: "Use custom tab title",
                                              comment: "Checkbox: new tabs have the title given here"),
                      .useCustomTabTitle)
                .refinedBy([
                    .textField(.customTabTitle,
                               placeholder: LocalizedStringResource("Settings.Profiles.Window.TabTitlePlaceholder",
                                                                    defaultValue: "Tab Title (Interpolated String)",
                                                                    comment: "Placeholder of the custom tab title, which can include variables"))
                        .attachedToPreviousRow()
                        .onBuild { [weak self] view, _ in
                            self?.completeTitle(in: view,
                                                context: .tab,
                                                mistake: String(localized: "Settings.Profiles.Window.TabTitleContextMistake",
                                                                defaultValue: "This interpolated string is evaluated in the tab’s context, not the session’s context. To access variables in the current session, use currentSession.sessionVariableNameHere",
                                                                comment: "Warning shown while typing a custom tab title that uses a session’s variables directly. currentSession.sessionVariableNameHere is code: don’t translate it."))
                        },
                ]),
        ]).visible(when: !.editingCurrentSession)
    }

    // MARK: - Choices

    static let screen = SettingReference(ProfileKey<Int>.screen)

    /// The window styles offered. Edge styles are listed once; whether they're sized in cells or
    /// as a percentage of the screen is up to the size's units.
    static let styles: [SettingsPopupItem] = [
        .item(LocalizedStringResource("Settings.Profiles.Window.StyleNormal", defaultValue: "Normal",
                                      comment: "Window style: an ordinary window"),
              tag: Int(iTermWindowType.WINDOW_TYPE_NORMAL.rawValue)),
        .item(LocalizedStringResource("Settings.Profiles.Window.StyleFullScreen", defaultValue: "Full Screen",
                                      comment: "Window style: full screen"),
              tag: Int(iTermWindowType.WINDOW_TYPE_TRADITIONAL_FULL_SCREEN.rawValue)),
        .item(LocalizedStringResource("Settings.Profiles.Window.StyleMaximized", defaultValue: "Maximized",
                                      comment: "Window style: fills the screen but isn't full screen"),
              tag: Int(iTermWindowType.WINDOW_TYPE_MAXIMIZED.rawValue)),
        .item(LocalizedStringResource("Settings.Profiles.Window.StyleNoTitleBar", defaultValue: "No Title Bar",
                                      comment: "Window style: an ordinary window without a title bar"),
              tag: Int(iTermWindowType.WINDOW_TYPE_NO_TITLE_BAR.rawValue)),
        .item(LocalizedStringResource("Settings.Profiles.Window.StyleCentered", defaultValue: "Centered",
                                      comment: "Window style: an ordinary window centered on the screen"),
              tag: Int(iTermWindowType.WINDOW_TYPE_CENTERED.rawValue)),
        .item(LocalizedStringResource("Settings.Profiles.Window.StyleCenteredNoTitleBar", defaultValue: "Centered, No Title Bar",
                                      comment: "Window style: centered on the screen, without a title bar"),
              tag: Int(iTermWindowType.WINDOW_TYPE_CENTERED_NO_TITLE_BAR.rawValue)),
        .separator,
        .item(LocalizedStringResource("Settings.Profiles.Window.StyleBottom", defaultValue: "Bottom of Screen",
                                      comment: "Window style: attached to the bottom edge of the screen"),
              tag: Int(iTermWindowType.WINDOW_TYPE_BOTTOM_PERCENTAGE.rawValue)),
        .item(LocalizedStringResource("Settings.Profiles.Window.StyleTop", defaultValue: "Top of Screen",
                                      comment: "Window style: attached to the top edge of the screen"),
              tag: Int(iTermWindowType.WINDOW_TYPE_TOP_PERCENTAGE.rawValue)),
        .item(LocalizedStringResource("Settings.Profiles.Window.StyleLeft", defaultValue: "Left of Screen",
                                      comment: "Window style: attached to the left edge of the screen"),
              tag: Int(iTermWindowType.WINDOW_TYPE_LEFT_PERCENTAGE.rawValue)),
        .item(LocalizedStringResource("Settings.Profiles.Window.StyleRight", defaultValue: "Right of Screen",
                                      comment: "Window style: attached to the right edge of the screen"),
              tag: Int(iTermWindowType.WINDOW_TYPE_RIGHT_PERCENTAGE.rawValue)),
    ]

    /// The displays, by their position in NSScreen.screens (the main one first).
    static var screens: [SettingsPopupItem] {
        var items: [SettingsPopupItem] = [
            .item(LocalizedStringResource("Settings.Profiles.Window.NoPreference", defaultValue: "No Preference",
                                          comment: "Screen for new windows: no preference"),
                  tag: -1),
            .item(LocalizedStringResource("Settings.Profiles.Window.ScreenWithCursor", defaultValue: "Screen with Cursor",
                                          comment: "Screen for new windows: whichever display has the mouse pointer"),
                  tag: -2),
            .separator,
        ]
        for (i, screen) in NSScreen.screens.enumerated() {
            if i == 0 {
                items.append(.item(LocalizedStringResource("Settings.Profiles.Window.MainScreen", defaultValue: "Main Screen",
                                                           comment: "Screen for new windows: the primary display"),
                                   tag: 0))
            } else {
                // Localization unneeded: the display's name.
                items.append(.item(verbatim: screen.it_uniqueName(), tag: i))
            }
        }
        return items
    }

    static let spaces: [SettingsPopupItem] = {
        var items: [SettingsPopupItem] = [
            .item(LocalizedStringResource("Settings.Profiles.Window.CurrentSpace", defaultValue: "Current Space",
                                          comment: "Space for new windows: whichever Space is showing"),
                  tag: iTermProfileSpaceSetting.openInCurrentSpace.rawValue),
            .item(LocalizedStringResource("Settings.Profiles.Window.AllSpaces", defaultValue: "All Spaces",
                                          comment: "Space for new windows: shown in every Space"),
                  tag: iTermProfileSpaceSetting.joinsAllSpaces.rawValue),
            .separator,
        ]
        for space in 1...9 {
            items.append(.init(kind: .value(title: .localized(LocalizedStringResource("Settings.Profiles.Window.SpaceNumber",
                                                                                      defaultValue: "Space \(space)",
                                                                                      comment: "Space for new windows: a numbered Space (desktop)")),
                                            value: .tag(space))))
        }
        return items
    }()

    private static func warnAboutSpaces(_ context: SettingsNodeContext) {
        iTermWarning.show(withTitle: String(localized: "Settings.Profiles.Window.SpacesWarning",
                                            defaultValue: "To have a new window open in a specific space, make sure that Spaces is enabled in System Settings and that it is configured to switch directly to a space with ^ Number Keys.",
                                            comment: "Shown when choosing a numbered Space for new windows"),
                          actions: [iTermLocalizedOK()],
                          identifier: "NeverWarnAboutSpaces",
                          silenceable: .kiTermWarningTypePermanentlySilenceable,
                          window: context.window)
    }
}
