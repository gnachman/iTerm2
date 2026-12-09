//
//  ProfilesSessionPage.swift
//  iTerm2
//
//  Settings › Profiles › Session, in the new Settings window. (The classic window keeps its own
//  pane, ProfilesSessionPreferencesViewController, which also has what's in UI Elements and
//  Logs.) Edit Session can't change the settings that only matter when a session starts (locked
//  panes, buffered input).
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
        // Environment and Miscellaneous are about sessions yet to start, so Edit Session leaves
        // them out.
        [environment.visible(when: !.editingCurrentSession && .profileType(.terminal)),
         closing, whileRunning, miscellaneous.visible(when: !.editingCurrentSession && .profileType(.terminal)),
         // Settings has it on Profiles › General, which Edit Session doesn't have (and its own
         // General page has no room for).
         .section([ProfilesGeneralPage.snippetsFilter])
            .visible(when: .editingCurrentSession && .profileType(.terminal))]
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

    // MARK: - While running

    private var whileRunning: SettingsNode {
        .section(LocalizedStringResource("Settings.Profiles.Session.WhileRunning",
                                         defaultValue: "While Running",
                                         comment: "Header of settings about what happens while a session is running"), [
            .terminalOnly([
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
            ]),
            .checkbox(LocalizedStringResource("Settings.Profiles.Session.PreventSleep",
                                              defaultValue: "Prevent the system from sleeping while a session has this setting on",
                                              comment: "Checkbox: the Mac doesn't sleep while a session with this setting is open"),
                      .preventSleep),
            .custom(id: "session.sleepStatus") { _ in
                SleepStatusLabel()
            }
            .attachedToPreviousRow(),
            .terminalOnly([
                .checkbox(LocalizedStringResource("Settings.Profiles.Session.OpenPasswordManager",
                                                  defaultValue: "Open password manager automatically when a password prompt is detected",
                                                  comment: "Checkbox: the password manager opens when a session asks for a password"),
                          .openPasswordManagerAutomatically)
                    .toolTip(LocalizedStringResource("Settings.Profiles.Session.OpenPasswordManagerToolTip",
                                                     defaultValue: "When a password prompt appears, automatically open the password manager?",
                                                     comment: "Tooltip of the checkbox that opens the password manager at password prompts")),
            ]),
        ])
    }

    // MARK: - Environment

    private var environment: SettingsNode {
        .section(LocalizedStringResource("Settings.Profiles.Session.EnvironmentForNewSessions",
                                         defaultValue: "Environment for New Sessions",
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
                 ])
                 .searchKeywords([
                     LocalizedStringResource("Settings.Search.Terminal.SetLocaleAutomatically", defaultValue: "Set locale environment variables automatically", comment: "Words that find a setting in Settings search, from what the classic Settings window said about it. Not shown."),
                     LocalizedStringResource("Settings.Search.Terminal.DoNotSetLocale", defaultValue: "Do not set locale environment variables", comment: "Words that find a setting in Settings search, from what the classic Settings window said about it. Not shown."),
                     LocalizedStringResource("Settings.Search.Terminal.UseCustomLocale", defaultValue: "Use custom locale…", comment: "Words that find a setting in Settings search, from what the classic Settings window said about it. Not shown."),
                 ]))
                // A session's environment is set when it starts.
                .enabled(when: !.editingCurrentSession),
            .custom(id: "terminal.locale",
                    edits: [SettingReference(ProfileKey<String>.customLocale)]) { context in
                LocaleSummary(context: context)
            },
        ])
    }

    // MARK: - Miscellaneous

    private var miscellaneous: SettingsNode {
        let buffer = SettingReference(ProfileKey<Bool>.bufferInputByDefault)
        let triggers = SettingReference(ProfileKey<[Any]>.triggers)
        return .section(LocalizedStringResource("Settings.Profiles.Session.Miscellaneous",
                                                defaultValue: "Miscellaneous",
                                                comment: "Header of other session settings"), [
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
}
