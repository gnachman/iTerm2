//
//  ProfilesTerminalPage.swift
//  iTerm2
//
//  Settings › Profiles › Terminal, in the new Settings window. (The classic window keeps its own
//  pane, ProfilesTerminalPreferencesViewController.) Only terminal profiles have it.
//

import AppKit

final class ProfilesTerminalPage: SettingsPage {
    static let identifier = "profiles.terminal"
    static let title = LocalizedStringResource("Settings.Navigation.Profiles.Terminal",
                                               defaultValue: "Terminal",
                                               comment: "Title of Profiles › Terminal in the Settings sidebar")
    static let scope = SettingReference.Scope.profile

    init() {}

    func define() -> [SettingsNode] {
        [scrollback, mouse, emulation, bell, notifications, environment, shellIntegration, tmux]
    }

    // MARK: - Scrollback

    private var scrollback: SettingsNode {
        let unlimited = SettingsCondition.setting(.unlimitedScrollback, .isOn)
        return .section(LocalizedStringResource("Settings.Profiles.Terminal.Scrollback",
                                                defaultValue: "Scrollback",
                                                comment: "Header of settings about the lines kept after they scroll off the top"), [
            .row(LocalizedStringResource("Settings.Profiles.Terminal.Lines",
                                         defaultValue: "Lines:",
                                         comment: "Label for how many lines of scrollback are kept, with an Unlimited checkbox beside the number"), [
                .textField(.scrollbackLines, range: 0...10_000_000)
                    // Open sessions follow it, so typing 5000 mustn't pass through 5 and lose
                    // their history (issue 6606).
                    .updatesWhenEditingEnds()
                    // Blank while unlimited; the number is kept for when it isn't.
                    .enabled(when: !unlimited)
                    .whenDisabled(showValue: "")
                    .displayName(LocalizedStringResource("Settings.Profiles.Terminal.ScrollbackLinesName",
                                                         defaultValue: "Scrollback lines",
                                                         comment: "Name of the scrollback lines setting in Settings search results")),
                .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.Unlimited",
                                                  defaultValue: "Unlimited",
                                                  comment: "Checkbox beside the number of scrollback lines: keep every line"),
                          .unlimitedScrollback),
            ]),
            .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.ScrollbackWithStatusBar",
                                              defaultValue: "Save lines to scrollback when an app status bar is present",
                                              comment: "Checkbox: lines scrolled off by an app that keeps a status line at the bottom are kept"),
                      .scrollbackWithStatusBar)
                .toolTip(LocalizedStringResource("Settings.Profiles.Terminal.ScrollbackWithStatusBarToolTip",
                                                 defaultValue: "When using a program like tmux, which shows a status bar at the bottom of the screen, history is not normally saved. This allows such history to be saved but with a performance penalty.",
                                                 comment: "Tooltip of the checkbox that saves scrollback when an app shows a status bar")),
            .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.ScrollbackInAlternateScreen",
                                              defaultValue: "Save lines to scrollback in alternate screen mode",
                                              comment: "Checkbox: lines scrolled off in full-screen apps (the alternate screen) are kept"),
                      .scrollbackInAlternateScreen),
            .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.DragToScrollDisabled",
                                              defaultValue: "Drag-to-scroll disabled in alternate screen mode",
                                              comment: "Checkbox: dragging past the edge of the session doesn't scroll in full-screen apps"),
                      .dragToScrollInAlternateScreenModeDisabled),
        ])
    }

    // MARK: - Mouse reporting

    private var mouse: SettingsNode {
        .section(LocalizedStringResource("Settings.Profiles.Terminal.MouseReporting",
                                         defaultValue: "Mouse Reporting",
                                         comment: "Header of settings about telling apps about mouse clicks and scrolling"), [
            .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.EnableMouseReporting",
                                              defaultValue: "Enable mouse reporting",
                                              comment: "Checkbox: apps may ask to be told about mouse clicks and movement"),
                      .mouseReporting)
                .refinedBy([
                    .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.ReportMouseWheel",
                                                      defaultValue: "Report mouse wheel events",
                                                      comment: "Checkbox under mouse reporting: scrolling is reported to the app"),
                              .mouseReportingAllowMouseWheel),
                    .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.ReportClicksAndDrags",
                                                      defaultValue: "Report mouse clicks & drags",
                                                      comment: "Checkbox under mouse reporting: clicks and drags are reported to the app"),
                              .mouseReportingAllowClicksAndDrags),
                ]),
            .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.RestrictMouseReporting",
                                              defaultValue: "Restrict mouse reporting to alternate screen mode",
                                              comment: "Checkbox: the mouse is reported only to full-screen apps"),
                      .restrictMouseReportingToAlternateScreenMode),
            .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.AllowAlternateMouseScroll",
                                              defaultValue: "Terminal may enable alternate mouse scroll",
                                              comment: "Checkbox: apps may turn scrolling into arrow keys"),
                      .allowAlternateMouseScroll)
                .toolTip(LocalizedStringResource("Settings.Profiles.Terminal.AllowAlternateMouseScrollToolTip",
                                                 defaultValue: "Alternate Mouse Scroll is a feature that sends arrow keys in response to scroll wheel/scroll gestures. It is toggled by a control sequence.",
                                                 comment: "Tooltip of the checkbox letting apps turn on alternate mouse scroll")),
            .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.AutomaticAlternateMouseScroll",
                                              defaultValue: "Automatically enable alternate mouse scroll",
                                              comment: "Checkbox: in full-screen apps, scrolling is sent as arrow keys without the app asking"),
                      .automaticallyEnableAlternateMouseScroll)
                .toolTip(LocalizedStringResource("Settings.Profiles.Terminal.AutomaticAlternateMouseScrollToolTip",
                                                 defaultValue: "Alternate Mouse Scroll is a feature that sends arrow keys in response to scroll wheel/scroll gestures. Enable this if you always want it on in alternate screen mode.",
                                                 comment: "Tooltip of the checkbox that turns on alternate mouse scroll in full-screen apps")),
            .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.RestrictAlternateMouseScroll",
                                              defaultValue: "Restrict alternate mouse scroll to vertical scrolling",
                                              comment: "Checkbox: only up and down scrolling becomes arrow keys"),
                      .restrictAlternateMouseScrollToVertical)
                .toolTip(LocalizedStringResource("Settings.Profiles.Terminal.RestrictAlternateMouseScrollToolTip",
                                                 defaultValue: "Alternate Mouse Scroll is a feature that sends arrow keys in response to scroll wheel/scroll gestures. Enable this if you prefer not to use it for horizontal scrolling. Alternate mouse scroll takes priority over swipe to switch tabs.",
                                                 comment: "Tooltip of the checkbox limiting alternate mouse scroll to vertical scrolling")),
        ])
    }

    // MARK: - Emulation

    private var emulation: SettingsNode {
        .section(LocalizedStringResource("Settings.Profiles.Terminal.Emulation",
                                         defaultValue: "Emulation",
                                         comment: "Header of settings about how the terminal behaves toward apps"), [
            .row(LocalizedStringResource("Settings.Profiles.Terminal.CharacterEncoding",
                                         defaultValue: "Character encoding:",
                                         comment: "Label for the text encoding of a session's input and output"),
                 .popup(.characterEncoding, .lazy { _ in Self.encodings })),
            .row(LocalizedStringResource("Settings.Profiles.Terminal.TerminalType",
                                         defaultValue: "Report terminal type:",
                                         comment: "Label for the terminal type (TERM) apps are told"),
                 .comboBox(.terminalType, suggestions: .fixed(Self.terminalTypes)))
                // A session's TERM is set when it starts.
                .enabled(when: !.editingCurrentSession),
            .row(LocalizedStringResource("Settings.Profiles.Terminal.AnswerBack",
                                         defaultValue: "ENQ answer back:",
                                         comment: "Label for the text sent when an app sends ENQ (a control character asking the terminal to identify itself)"),
                 .textField(.answerbackString)),
            .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.AllowTitleReporting",
                                              defaultValue: "Terminal may report window title",
                                              comment: "Checkbox: apps may ask for the window's title"),
                      .allowTitleReporting)
                .toolTip(LocalizedStringResource("Settings.Profiles.Terminal.AllowTitleReportingToolTip",
                                                 defaultValue: "This may be a security risk in an untrusted environment, especially if the terminal can set the title.",
                                                 comment: "Tooltip of the checkbox letting apps ask for the window title")),
            .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.AllowPasteBracketing",
                                              defaultValue: "Terminal may enable paste bracketing",
                                              comment: "Checkbox: apps may ask for pasted text to be marked as pasted"),
                      .allowPasteBracketing)
                .toolTip(LocalizedStringResource("Settings.Profiles.Terminal.AllowPasteBracketingToolTip",
                                                 defaultValue: "Paste bracketing tells compatible apps that text was inserted by a paste operation rather than typing. Some programs use this to treat pastes specially, such as by not auto-indenting it.",
                                                 comment: "Tooltip of the paste bracketing checkbox")),
            .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.AllowCursorBlink",
                                              defaultValue: "Terminal may change cursor blink",
                                              comment: "Checkbox: apps may turn cursor blinking on or off"),
                      .allowChangeCursorBlink)
                .toolTip(LocalizedStringResource("Settings.Profiles.Terminal.AllowCursorBlinkToolTip",
                                                 defaultValue: "Allow control sequences to enable or disable cursor blink?",
                                                 comment: "Tooltip of the checkbox letting apps turn cursor blinking on or off")),
            .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.DisablePrinting",
                                              defaultValue: "Disable session-initiated printing",
                                              comment: "Checkbox: apps can't print"),
                      .disablePrinting),
            .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.DisableAlternateScreen",
                                              defaultValue: "Disable save/restore alternate screen",
                                              comment: "Checkbox: full-screen apps share the screen with the shell instead of using a separate one"),
                      .disableSmcupRmcup),
            .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.AllowWindowResizing",
                                              defaultValue: "A session may cause the window to resize",
                                              comment: "Checkbox: apps may resize the window"),
                      .disableWindowResizing, inverted: true)
                .refinedBy(enabledWhen: .setting(.disableWindowResizing, .isOff), [
                    .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.AllowUnfocusedResizing",
                                                      defaultValue: "…even if it is in an unselected tab or split pane",
                                                      comment: "Checkbox under “A session may cause the window to resize”: also sessions that aren't shown or focused"),
                              .disableWindowResizingByUnfocusedSessions, inverted: true),
                ]),
        ])
    }

    // MARK: - Bell

    private var bell: SettingsNode {
        .section(LocalizedStringResource("Settings.Profiles.Terminal.Bell",
                                         defaultValue: "Bell",
                                         comment: "Header of settings about what happens when an app rings the bell"), [
            .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.SilenceBell",
                                              defaultValue: "Silence bell",
                                              comment: "Checkbox: the bell makes no sound"),
                      .silenceBell),
            .row(LocalizedStringResource("Settings.Profiles.Terminal.BellSound",
                                         defaultValue: "Bell sound:",
                                         comment: "Label for the sound the bell plays"),
                 .custom(id: "terminal.bellSound", edits: [SettingReference(ProfileKey<String>.bellSound)]) { context in
                     BellSoundPopUp(context: context)
                 })
                .enabled(when: !.setting(.silenceBell, .isOn)),
            .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.FlashVisualBell",
                                              defaultValue: "Flash visual bell",
                                              comment: "Checkbox: the session flashes when the bell rings"),
                      .flashingBell),
            .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.BellIconInTabs",
                                              defaultValue: "Show bell icon in tabs",
                                              comment: "Checkbox: a tab shows a bell when its session rings the bell"),
                      .visualBell),
        ])
    }

    // MARK: - Notifications

    private var notifications: SettingsNode {
        // Settings run on the main thread.
        let presenceDidChange = MainActor.assumeIsolated { CompanionPairingController.presenceDidChange }
        let canSendToPhone = SettingsCondition.custom(name: "a paired phone can be sent alerts",
                                                      changes: [presenceDidChange]) { _ in
            MainActor.assumeIsolated { CompanionAlertBridge.canEnableAlertsToPhone }
        }
        return .section(LocalizedStringResource("Settings.Profiles.Terminal.Notifications",
                                                defaultValue: "Notifications",
                                                comment: "Header of settings about notifications a session posts"), [
            .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.NotificationCenterAlerts",
                                              defaultValue: "Notification Center alerts",
                                              comment: "Checkbox: sessions post alerts to Notification Center"),
                      .bmGrowl)
                .inlineRefinement(
                    .popover(LocalizedStringResource("Settings.Profiles.Terminal.FilterAlerts",
                                                     defaultValue: "Filter Alerts…",
                                                     comment: "Button that shows which events post alerts"),
                             id: "terminal.filterAlerts", [
                        .section([
                            .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.BellAlert",
                                                              defaultValue: "Send “Bell” alert",
                                                              comment: "Checkbox: an alert is posted when the bell rings"),
                                      .sendBellAlert),
                            .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.IdleAlert",
                                                              defaultValue: "Send “Idle” alert",
                                                              comment: "Checkbox: an alert is posted when a session becomes idle"),
                                      .sendIdleAlert),
                            .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.NewOutputAlert",
                                                              defaultValue: "Send “New Output” alert",
                                                              comment: "Checkbox: an alert is posted when a session that isn't shown has new output"),
                                      .sendNewOutputAlert),
                            .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.SessionEndedAlert",
                                                              defaultValue: "Send “Session Ended” alert",
                                                              comment: "Checkbox: an alert is posted when a session ends"),
                                      .sendSessionEndedAlert),
                            .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.TerminalGeneratedAlerts",
                                                              defaultValue: "Send escape sequence-generated alerts",
                                                              comment: "Checkbox: apps may post alerts with escape sequences"),
                                      .sendTerminalGeneratedAlerts),
                            .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.SuppressActiveAlerts",
                                                              defaultValue: "Suppress alerts from active session",
                                                              comment: "Checkbox: no alerts from the session being used"),
                                      .suppressAlertsInActiveSession),
                        ]),
                        .section([
                            .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.SendAlertsToPhone",
                                                              defaultValue: "Send alerts to paired iPhone",
                                                              comment: "Checkbox: alerts are also delivered to the iPhone paired with iTerm2 Buddy"),
                                      .sendAlertsToCompanion)
                                .enabled(when: canSendToPhone)
                                .onChange { context in
                                    // Turning it on asks the phone for permission to notify.
                                    if (context.value(of: SettingReference(ProfileKey<Bool>.sendAlertsToCompanion)) as? Bool) == true {
                                        MainActor.assumeIsolated { CompanionAlertBridge.userEnabledAlertsToPhone() }
                                    }
                                },
                            .custom(id: "terminal.phoneStatus") { _ in
                                CompanionAlertStatusLabel()
                            }
                            .attachedToPreviousRow(),
                        ]),
                    ])),
        ])
    }

    // MARK: - Environment

    private var environment: SettingsNode {
        .section(LocalizedStringResource("Settings.Profiles.Terminal.Environment",
                                         defaultValue: "Environment",
                                         comment: "Header of settings about environment variables a session starts with"), [
            .row(LocalizedStringResource("Settings.Profiles.Terminal.Locale",
                                         defaultValue: "Locale:",
                                         comment: "Label for how the locale environment variables (such as LANG) are set"),
                 .popup(.setLocalEnvironmentVars, [
                    .item(LocalizedStringResource("Settings.Profiles.Terminal.LocaleAutomatic",
                                                  defaultValue: "Set Automatically",
                                                  comment: "Locale choice: set LANG from the Mac's language and the encoding"),
                          tag: Int(iTermSetLocalVarsMode.setAutomatically.rawValue)),
                    .item(LocalizedStringResource("Settings.Profiles.Terminal.LocaleMinimal",
                                                  defaultValue: "“POSIX” Locale (LC_CTYPE for the Encoding)",
                                                  comment: "Locale choice: set only LC_CTYPE, to match the character encoding"),
                          tag: Int(iTermSetLocalVarsMode.minimal.rawValue)),
                    .item(LocalizedStringResource("Settings.Profiles.Terminal.LocaleCustom",
                                                  defaultValue: "Custom Locale",
                                                  comment: "Locale choice: a locale the user picks"),
                          tag: Int(iTermSetLocalVarsMode.custom.rawValue)),
                    .item(LocalizedStringResource("Settings.Profiles.Terminal.LocaleDoNotSet",
                                                  defaultValue: "Don’t Set",
                                                  comment: "Locale choice: leave the locale environment variables alone"),
                          tag: Int(iTermSetLocalVarsMode.doNotSet.rawValue)),
                 ]))
                // A session's environment is set when it starts.
                .enabled(when: !.editingCurrentSession),
            .custom(id: "terminal.locale",
                    edits: [SettingReference(ProfileKey<String>.customLocale)]) { context in
                LocaleSummary(context: context)
            },
        ])
    }

    // MARK: - Shell integration

    private var shellIntegration: SettingsNode {
        .section(LocalizedStringResource("Settings.Profiles.Terminal.ShellIntegration",
                                         defaultValue: "Shell Integration",
                                         comment: "Header of settings for features that need shell integration"), [
            .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.PromptAtFirstColumn",
                                              defaultValue: "Insert newline before start of command prompt if needed",
                                              comment: "Checkbox: the prompt always starts at the left edge"),
                      .placePromptAtFirstColumn)
                .toolTip(LocalizedStringResource("Settings.Profiles.Terminal.PromptAtFirstColumnToolTip",
                                                 defaultValue: "If Shell Integration is enabled, this prevents command prompts from starting in the middle of a line when the previous command did not end with a newline.",
                                                 comment: "Tooltip of the checkbox that starts prompts at the left edge")),
            .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.ShowMarkIndicators",
                                              defaultValue: "Show mark indicators",
                                              comment: "Checkbox: marks (such as each prompt) are shown in the left margin"),
                      .showMarkIndicators),
            .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.PromptPathOpensNavigator",
                                              defaultValue: "Click on a path in a shell prompt to open Navigator",
                                              comment: "Checkbox: clicking the directory in a prompt opens a file browser"),
                      .promptPathClickOpensNavigator),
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
                              .showOffscreenCommandLineForCurrentCommand),
                ]),
            .custom(id: "terminal.shellIntegrationRequired") { _ in
                ShellIntegrationRequiredNote()
            }
            .visible(when: .custom(name: "shell integration never used") { _ in
                !iTermShellHistoryController.sharedInstance().commandHistoryHasEverBeenUsed()
            })
            .attachedToPreviousRow(),
        ])
        .help(LocalizedStringResource("Settings.Profiles.Terminal.ShellIntegrationHelp",
                                      defaultValue: "To use shell integration features such as Command History, Recent Directories, Select Output of Last Command, and Automatic Profile Switching, your shell must be properly configured.",
                                      comment: "Help for the shell integration settings"),
              learnMore: URL(string: "https://iterm2.com/documentation-shell-integration.html"))
    }

    // MARK: - tmux

    private var tmux: SettingsNode {
        .section(LocalizedStringResource("Settings.Profiles.Terminal.Tmux",
                                         defaultValue: "tmux Integration",
                                         comment: "Header of settings for tmux integration. tmux is a program's name."), [
            .checkbox(LocalizedStringResource("Settings.Profiles.Terminal.TmuxNewline",
                                              defaultValue: "Send \\n rather than \\r to terminate commands",
                                              comment: "Checkbox: commands sent to tmux end with a newline instead of a carriage return. \\n and \\r are escape sequences; leave them as they are."),
                      .tmuxNewline)
                .toolTip(LocalizedStringResource("Settings.Profiles.Terminal.TmuxNewlineToolTip",
                                                 defaultValue: "Some crusty old systems expect newline rather than carriage return in raw mode. The symptom is that tmux -CC just hangs. Most people should leave this off.",
                                                 comment: "Tooltip of the tmux newline checkbox. tmux -CC is a command; leave it as is.")),
        ])
    }

    // MARK: - Choices

    /// Every encoding the Mac has, by name.
    static var encodings: [SettingsPopupItem] {
        NSString.it_sortedAvailableStringEncodings().map { encoding in
            // Localization unneeded: the system names encodings.
            .item(verbatim: NSString.localizedName(of: encoding.uintValue), tag: encoding.intValue)
        }
    }

    // Localization unneeded: terminal type names.
    static let terminalTypes: [SettingsPopupItem] = ["vt100", "xterm", "xterm-new", "xterm-256color", "ansi", "rxvt", "linux"]
        .map { .item(verbatim: $0, value: $0) }
}
