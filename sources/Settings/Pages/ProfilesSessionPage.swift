//
//  ProfilesSessionPage.swift
//  iTerm2
//
//  Settings › Profiles › Session, in the new Settings window. (The classic window keeps its own
//  pane, ProfilesSessionPreferencesViewController.) Edit Session can't change the settings that
//  only matter when a session starts (logging, archiving, locked panes, buffered input).
//

import AppKit

final class ProfilesSessionPage: SettingsPage {
    static let identifier = "profiles.session"
    static let title = LocalizedStringResource("Settings.Navigation.Profiles.Session",
                                               defaultValue: "Session",
                                               comment: "Title of Profiles › Session in the Settings sidebar")
    static let scope = SettingReference.Scope.profile

    init() {}

    func define() -> [SettingsNode] {
        // Logging, archiving, progress bars, timestamps and the rest are about terminals.
        let terminal = SettingsCondition.profileType(.terminal)
        return [closing, statusBar,
                logging.visible(when: terminal),
                archiving.visible(when: terminal),
                progressBars.visible(when: terminal),
                timestamps.visible(when: terminal),
                miscellaneous.visible(when: terminal),
                system]
    }

    // MARK: - Closing

    private var closing: SettingsNode {
        let endAction = SettingReference(ProfileKey<Int>.closeSessionsOnEnd)
        return .section(LocalizedStringResource("Settings.Profiles.Session.Closing",
                                                defaultValue: "Closing",
                                                comment: "Header of settings about closing sessions and what happens when they end"), [
            // A browser has no jobs, so it only prompts always or never.
            .browserOnly([
                .row(LocalizedStringResource("Settings.Profiles.Session.PromptBeforeClosing",
                                             defaultValue: "Prompt before closing:",
                                             comment: "Label for when closing a session asks first"),
                     .popup(synthetic: "session.promptBeforeClosing.browser", .fixed([
                        .item(LocalizedStringResource("Settings.Profiles.Session.PromptNever",
                                                      defaultValue: "Never",
                                                      comment: "Prompt before closing: never"),
                              tag: 0),
                        .item(LocalizedStringResource("Settings.Profiles.Session.PromptAlways",
                                                      defaultValue: "Always",
                                                      comment: "Prompt before closing: always"),
                              tag: 1),
                     ]), get: { context in
                        (SettingsValueConversion.convert(context.value(of: SettingReference(ProfileKey<Int>.promptBeforeClosing2)),
                                                         to: Int.self) ?? 0) == 0 ? 0 : 1
                     }, set: { context, tag in
                        context.set(tag, for: SettingReference(ProfileKey<Int>.promptBeforeClosing2))
                     })),
            ]),
            .terminalOnly([
                .row(LocalizedStringResource("Settings.Profiles.Session.PromptBeforeClosing",
                                             defaultValue: "Prompt before closing:",
                                             comment: "Label for when closing a session asks first"),
                     .popup(.promptBeforeClosing2, [
                        .item(LocalizedStringResource("Settings.Profiles.Session.PromptNever",
                                                      defaultValue: "Never",
                                                      comment: "Prompt before closing: never"),
                              tag: 0),
                        .item(LocalizedStringResource("Settings.Profiles.Session.PromptAlways",
                                                      defaultValue: "Always",
                                                      comment: "Prompt before closing: always"),
                              tag: 1),
                        .item(LocalizedStringResource("Settings.Profiles.Session.PromptIfJobs",
                                                      defaultValue: "If There Are Jobs Besides These",
                                                      comment: "Prompt before closing: only when something other than the listed jobs is running"),
                              tag: Int(PROMPT_EX_JOBS)),
                     ])
                     .refinedBy(when: .equals(Int(PROMPT_EX_JOBS)), [
                        .custom(id: "session.jobs", edits: [SettingReference(ProfileKey<[Any]>.jobsToIgnore)]) { context in
                            JobsToIgnoreEditor(context: context)
                        }
                        // Only for that choice, and part of its row.
                        .visible(when: .setting(.promptBeforeClosing2, .equals(Int(PROMPT_EX_JOBS))))
                        .attachedToPreviousRow(),
                     ])),
                .row(LocalizedStringResource("Settings.Profiles.Session.AfterSessionEnds",
                                             defaultValue: "After a session ends:",
                                             comment: "Label for what happens when a session's program exits"),
                     .popup(.closeSessionsOnEnd, [
                        .item(LocalizedStringResource("Settings.Profiles.Session.EndNoAction",
                                                      defaultValue: "No Action",
                                                      comment: "After a session ends: leave it open"),
                              tag: Int(iTermSessionEndAction.default.rawValue)),
                        .item(LocalizedStringResource("Settings.Profiles.Session.EndClose",
                                                      defaultValue: "Close",
                                                      comment: "After a session ends: close it"),
                              tag: Int(iTermSessionEndAction.close.rawValue)),
                        .item(LocalizedStringResource("Settings.Profiles.Session.EndRestart",
                                                      defaultValue: "Restart",
                                                      comment: "After a session ends: run its command again"),
                              tag: Int(iTermSessionEndAction.restart.rawValue)),
                     ])
                     .displayName(LocalizedStringResource("Settings.Profiles.Session.EndActionName",
                                                          defaultValue: "Close or restart session on end",
                                                          comment: "Name of the after-a-session-ends setting in Settings search results"))),
                .checkbox(LocalizedStringResource("Settings.Profiles.Session.WarnShortLived",
                                                  defaultValue: "Warn about short-lived sessions",
                                                  comment: "Checkbox: say so when a session ends right after it starts"),
                          synthetic: "session.warnAboutShortLivedSessions",
                          get: { context in
                              guard let identifier = Self.shortLivedWarning(context) else {
                                  return false
                              }
                              return !iTermWarning.identifierIsSilenced(identifier)
                          },
                          set: { context, on in
                              guard let identifier = Self.shortLivedWarning(context) else {
                                  return
                              }
                              if on {
                                  iTermWarning.unsilenceIdentifier(identifier)
                              } else {
                                  iTermWarning.setIdentifier(identifier, permanentSelection: .kiTermWarningSelection0)
                              }
                          })
                    .toolTip(LocalizedStringResource("Settings.Profiles.Session.WarnShortLivedToolTip",
                                                     defaultValue: "If a session ends immediately after starting and this setting is enabled, keep it open so you can see what went wrong.",
                                                     comment: "Tooltip of the short-lived sessions checkbox"))
                    // Only a session that closes when it ends can be short-lived.
                    .enabled(when: .setting(.closeSessionsOnEnd, .equals(Int(iTermSessionEndAction.close.rawValue))))
                    .edits([endAction]),
                .row(LocalizedStringResource("Settings.Profiles.Session.UndoTimeout",
                                             defaultValue: "Undo can revive a closed session for (seconds):",
                                             comment: "Label for how many seconds after closing a session Undo can bring it back"),
                     .textField(.sessionCloseUndoTimeout, range: 0...Int(Int32.max))
                        .displayName(LocalizedStringResource("Settings.Profiles.Session.UndoTimeoutName",
                                                             defaultValue: "Undo close session timeout",
                                                             comment: "Name of the undo timeout setting in Settings search results"))),
            ]),
        ])
    }

    /// The warning about short-lived sessions is silenced per profile.
    private static func shortLivedWarning(_ context: SettingsNodeContext) -> String? {
        (context as? PageContext)?.profileIdentifier.map { iTermPreferences.warningIdentifier(forNeverWarnAboutShortLivedSessions: $0) }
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

    // MARK: - Logging

    private var logging: SettingsNode {
        let notInEditSession = !SettingsCondition.editingCurrentSession
        return .section(LocalizedStringResource("Settings.Profiles.Session.Logging",
                                                defaultValue: "Logging",
                                                comment: "Header of settings about saving a session's output to a file"), [
            .checkbox(LocalizedStringResource("Settings.Profiles.Session.AutoLog",
                                              defaultValue: "Enable automatic session logging",
                                              comment: "Checkbox: every session's output is saved to a file"),
                      .automaticallyLog)
                // Logging starts with the session.
                .enabled(when: notInEditSession)
                .refinedBy([
                    .row(LocalizedStringResource("Settings.Profiles.Session.LogFormat",
                                                 defaultValue: "Log format:",
                                                 comment: "Label for the format of session logs"),
                         .popup(.plainTextLogging, [
                            .item(LocalizedStringResource("Settings.Profiles.Session.LogRaw",
                                                          defaultValue: "Raw Data",
                                                          comment: "Log format: exactly what the program sent, control sequences included"),
                                  tag: Int(iTermLoggingStyle.raw.rawValue)),
                            .item(LocalizedStringResource("Settings.Profiles.Session.LogPlainText",
                                                          defaultValue: "Plain Text",
                                                          comment: "Log format: text only"),
                                  tag: Int(iTermLoggingStyle.plainText.rawValue)),
                            // Localization unneeded: format names.
                            .item(verbatim: "HTML", tag: Int(iTermLoggingStyle.HTML.rawValue)),
                            .item(verbatim: "asciinema", tag: Int(iTermLoggingStyle.asciicast.rawValue)),
                         ])),
                    .row(LocalizedStringResource("Settings.Profiles.Session.LogFolder",
                                                 defaultValue: "Folder:",
                                                 comment: "Label for the folder session logs are saved in"),
                         .custom(id: "session.logFolder", edits: [SettingReference(ProfileKey<String>.logDirectory)]) { context in
                             FolderChooser(context: context,
                                           setting: SettingReference(ProfileKey<String>.logDirectory),
                                           placeholder: String(localized: "Settings.Profiles.Session.LogFolderPlaceholder",
                                                               defaultValue: "Interpolated String",
                                                               comment: "Placeholder of the session log folder, which can include variables"),
                                           defaultFolder: nil)
                         }),
                    .row(LocalizedStringResource("Settings.Profiles.Session.LogFilename",
                                                 defaultValue: "Filename:",
                                                 comment: "Label for the name of each session's log file"),
                         .textField(.logFilenameFormat,
                                    placeholder: LocalizedStringResource("Settings.Profiles.Session.LogFilenamePlaceholder",
                                                                         defaultValue: "Interpolated String",
                                                                         comment: "Placeholder of the log filename, which can include variables"))),
                ]),
        ])
    }

    // MARK: - Archiving

    private var archiving: SettingsNode {
        let folder = SettingReference(ProfileKey<String>.archiveDirectory)
        return .section(LocalizedStringResource("Settings.Profiles.Session.Archiving",
                                                defaultValue: "Archiving",
                                                comment: "Header of settings about saving closed sessions"), [
            .checkbox(LocalizedStringResource("Settings.Profiles.Session.Archive",
                                              defaultValue: "Archive sessions on closure",
                                              comment: "Checkbox: a closed session is saved so it can be viewed later"),
                      .archiveOnClosure)
                .help(LocalizedStringResource("Settings.Profiles.Session.ArchiveHelp",
                                                 defaultValue: "When a session is archived, a full-fidelity copy of it gets saved to disk. You can view archives under the menu item Shell › Archives.",
                                                 comment: "Help for the archive checkbox"))
                .enabled(when: !.editingCurrentSession)
                .onChange { context in
                    // Archiving with no folder would write to the root of the startup volume.
                    guard (context.value(of: SettingReference(ProfileKey<Bool>.archiveOnClosure)) as? Bool) == true,
                          ((context.value(of: folder) as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                          let path = (FileManager.default.it_defaultArchiveDirectory() as NSString?)?.abbreviatingWithTildeInPath else {
                        return
                    }
                    context.set(path, for: folder)
                }
                .refinedBy([
                    .row(LocalizedStringResource("Settings.Profiles.Session.ArchiveFolder",
                                                 defaultValue: "Folder:",
                                                 comment: "Label for the folder archived sessions are saved in"),
                         .custom(id: "session.archiveFolder", edits: [folder]) { context in
                             FolderChooser(context: context,
                                           setting: folder,
                                           placeholder: (FileManager.default.it_defaultArchiveDirectoryWithoutCreating() as NSString).abbreviatingWithTildeInPath,
                                           defaultFolder: FileManager.default.it_defaultArchiveDirectoryWithoutCreating())
                         }),
                ]),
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
                                field.it_showInformativeMessage(withMarkdown: String(localized: "Settings.Profiles.Session.ProgressBarTooTall",
                                                                                     defaultValue: "The progress bar height can’t exceed the top margin’s height. You can change it in **Settings › Appearance › Panes › Top & Bottom Margins**.",
                                                                                     comment: "Shown when the progress bar height is lowered to the top margin's height. Markdown."))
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
                         ]))
                    .independent(),
                ]),
        ])
    }

    // MARK: - Miscellaneous

    private var miscellaneous: SettingsNode {
        let buffer = SettingReference(ProfileKey<Bool>.bufferInputByDefault)
        let triggers = SettingReference(ProfileKey<[Any]>.triggers)
        return .section(LocalizedStringResource("Settings.Profiles.Session.Miscellaneous",
                                                defaultValue: "Miscellaneous",
                                                comment: "Header of other session settings"), [
            .checkbox(LocalizedStringResource("Settings.Profiles.Session.SendCodeWhenIdle",
                                              defaultValue: "Periodically send an ASCII code when idle",
                                              comment: "Checkbox: a character is sent to the session while it's idle"),
                      .sendCodeWhenIdle)
                .toolTip(LocalizedStringResource("Settings.Profiles.Session.SendCodeWhenIdleToolTip",
                                                 defaultValue: "Only use this if you really know what you’re doing!",
                                                 comment: "Tooltip of the send-code-when-idle checkbox"))
                .displayName(LocalizedStringResource("Settings.Profiles.Session.SendCodeWhenIdleName",
                                                     defaultValue: "Send ASCII code when idle",
                                                     comment: "Name of the send-code-when-idle setting in Settings search results"))
                .willChange { context, value in
                    // This was inherited from iTerm 0.1. It doesn't keep ssh sessions alive (a code
                    // of 0 fills the prompt with ^@), but it's useful for some old equipment. For
                    // ssh, ServerAliveInterval in ~/.ssh/config is the answer.
                    guard (value as? Bool) == true else {
                        return true
                    }
                    let selection = iTermWarning.show(
                        withTitle: String(localized: "Settings.Profiles.Session.SendCodeWarning",
                                          defaultValue: "You probably don’t want to turn this on. It’s not suitable for keeping ssh sessions alive, even with a code of “0”. Are you sure you want this?",
                                          comment: "Confirmation when turning on sending a character while idle"),
                        actions: [String(localized: "Settings.Profiles.Session.EnableSendCode",
                                         defaultValue: "Enable Send Code",
                                         comment: "Button that turns on sending a character while idle"),
                                  iTermLocalizedCancel()],
                        identifier: "NoSyncWarnAboutSendCodeWhenIdle",
                        silenceable: .kiTermWarningTypePermanentlySilenceable,
                        window: context.window)
                    return selection == .kiTermWarningSelection0
                }
                .refinedBy([
                    .row(LocalizedStringResource("Settings.Profiles.Session.IdleCode",
                                                 defaultValue: "ASCII code:",
                                                 comment: "Label for the character (by its ASCII code) sent while idle"),
                         .textField(.idleCode, range: 0...255)
                            .displayName(LocalizedStringResource("Settings.Profiles.Session.IdleCodeName",
                                                                 defaultValue: "Send character periodically while idle",
                                                                 comment: "Name of the idle code setting in Settings search results"))),
                    .row(LocalizedStringResource("Settings.Profiles.Session.IdlePeriod",
                                                 defaultValue: "Interval (seconds):",
                                                 comment: "Label for the seconds between characters sent while idle"),
                         .textField(.idlePeriod, range: Double(kMinimumAntiIdlePeriod)...Double(Int32.max))
                            .displayName(LocalizedStringResource("Settings.Profiles.Session.IdlePeriodName",
                                                                 defaultValue: "Time between sending characters when idle",
                                                                 comment: "Name of the idle period setting in Settings search results"))),
                ]),
            .checkbox(LocalizedStringResource("Settings.Profiles.Session.ReduceFlicker",
                                              defaultValue: "Avoid repainting while cursor is hidden to reduce flicker while scrolling",
                                              comment: "Checkbox: the session isn't redrawn while a program hides the cursor"),
                      .reduceFlicker)
                .toolTip(LocalizedStringResource("Settings.Profiles.Session.ReduceFlickerToolTip",
                                                 defaultValue: "This is not recommended.",
                                                 comment: "Tooltip of the reduce flicker checkbox")),
            .checkbox(LocalizedStringResource("Settings.Profiles.Session.LockPane",
                                              defaultValue: "Lock pane by default",
                                              comment: "Checkbox: new sessions' panes are locked (can't be closed or replaced accidentally)"),
                      .defaultPaneLocked)
                .toolTip(LocalizedStringResource("Settings.Profiles.Session.LockPaneToolTip",
                                                 defaultValue: "Locked panes cannot be moved by dragging and require confirmation to close.",
                                                 comment: "Tooltip of the lock pane checkbox"))
                .enabled(when: !.editingCurrentSession),
            .checkbox(LocalizedStringResource("Settings.Profiles.Session.BufferInput",
                                              defaultValue: "Buffer input by default",
                                              comment: "Checkbox: what's typed into a new session is held until buffering stops"),
                      .bufferInputByDefault)
                .help(LocalizedStringResource("Settings.Profiles.Session.BufferInputHelp",
                                                 defaultValue: "When enabled, anything you type just after creating a session with this profile will be stored to be sent later. In order to stop buffering, you may either select the menu item Shell › Toggle Buffer Input, or you can add a Trigger with the action “Buffer Input…” configured to “Stop Buffering Input” to allow buffered input to be sent and keyboard interaction to work normally.",
                                                 comment: "Help for the buffer input checkbox"))
                .enabled(when: !.editingCurrentSession),
            .label(LocalizedStringResource("Settings.Profiles.Session.BufferWarning",
                                           defaultValue: "⚠️ You may want a trigger to stop buffering.",
                                           comment: "Shown when input is buffered by default but no trigger stops buffering"))
                .visible(when: .custom(name: "buffering with no trigger to stop", reads: [buffer, triggers]) { context in
                    (context.value(of: buffer) as? Bool) == true &&
                        !Self.hasUnbufferTrigger(context.value(of: triggers) as? [Any])
                })
                .attachedToPreviousRow(),
            .row(LocalizedStringResource("Settings.Profiles.Session.SnippetsFilter",
                                         defaultValue: "Snippets filter:",
                                         comment: "Label for tags that limit which snippets a session offers"),
                 .tokenField(.snippetsFilter)
                    .help(LocalizedStringResource("Settings.Profiles.Session.SnippetsFilterHelp",
                                                     defaultValue: "While this session has keyboard focus, the available Snippets will be limited to those containing all the tags listed in this field.",
                                                     comment: "Help for the snippets filter"))
                    .onBuild { view, _ in
                        // The tags snippets have.
                        (view as? SettingsFormTokenField)?.completions = {
                            Array(Set(iTermSnippetsModel.sharedInstance().snippets.flatMap(\.tags)))
                                .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
                        }
                    }),
            .checkbox(LocalizedStringResource("Settings.Profiles.Session.OpenPasswordManager",
                                              defaultValue: "Open password manager automatically when a password prompt is detected",
                                              comment: "Checkbox: the password manager opens when a session asks for a password"),
                      .openPasswordManagerAutomatically)
                .toolTip(LocalizedStringResource("Settings.Profiles.Session.OpenPasswordManagerToolTip",
                                                 defaultValue: "When a password prompt appears, automatically open the password manager?",
                                                 comment: "Tooltip of the checkbox that opens the password manager at password prompts")),
        ])
    }

    /// Whether a trigger stops buffering input.
    static func hasUnbufferTrigger(_ triggers: [Any]?) -> Bool {
        (triggers ?? []).contains { entry in
            guard let dictionary = entry as? [AnyHashable: Any],
                  let trigger = Trigger(fromUntrustedDict: dictionary) as? BufferInputTrigger else {
                return false
            }
            return !trigger.shouldBuffer
        }
    }

    // MARK: - System

    private var system: SettingsNode {
        .section(LocalizedStringResource("Settings.Profiles.Session.System",
                                         defaultValue: "System",
                                         comment: "Header of settings about the Mac itself"), [
            .checkbox(LocalizedStringResource("Settings.Profiles.Session.PreventSleep",
                                              defaultValue: "Prevent the system from sleeping while a session has this setting on",
                                              comment: "Checkbox: the Mac doesn't sleep while a session with this setting is open"),
                      .preventSleep),
            .custom(id: "session.sleepStatus") { _ in
                SleepStatusLabel()
            }
            .attachedToPreviousRow(),
        ])
    }
}
