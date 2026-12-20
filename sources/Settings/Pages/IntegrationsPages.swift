//
//  IntegrationsPages.swift
//  iTerm2SharedARC
//
//  The new Settings window's Integrations pages: tmux Integration, Shell Integration and SSH
//  Integration.
//

import AppKit

final class IntegrationsTmuxPage: SettingsPage {
    static let identifier = "integrations.tmux"
    static let title = LocalizedStringResource("Settings.Navigation.Integrations.Tmux",
                                               defaultValue: "tmux Integration",
                                               comment: "Title of Integrations › tmux Integration in the Settings sidebar")
    static let scope = SettingReference.Scope.global

    init() {}

    func define() -> [SettingsNode] {
        TmuxIntegrationSettings.nodes
    }
}

final class IntegrationsShellPage: SettingsPage {
    static let identifier = "integrations.shell"
    static let title = LocalizedStringResource("Settings.Navigation.Integrations.Shell",
                                               defaultValue: "Shell Integration",
                                               comment: "Title of Integrations › Shell Integration in the Settings sidebar")
    static let scope = SettingReference.Scope.global

    init() {}

    func define() -> [SettingsNode] {
        [
            .section(LocalizedStringResource("Settings.General.CloneSession",
                                             defaultValue: "Clone Session",
                                             comment: "Header of the setting for Session › Clone Session"), [
                .checkbox(LocalizedStringResource("Settings.General.CloneSession.Track",
                                                  defaultValue: "Let shells tell iTerm2 their environments, for Clone Session",
                                                  comment: "Checkbox: shells report their directory and changed exported variables so Session › Clone Session can copy them"),
                          .trackShellStateForCloning)
                    .help(LocalizedStringResource("Settings.General.CloneSession.TrackHelp",
                                                  defaultValue: "Session › Clone Session opens a new session in the same directory, with the same variables, Python virtual environment and so on, even while a command is running. To do that, each shell with Shell Integration tells iTerm2 its directory and the exported variables you’ve changed since it started. That includes any secrets you’ve exported by hand. iTerm2 keeps them only in memory. Turning this off forgets them at once. It applies to shells started after it’s turned on.",
                                                  comment: "Help for the Clone Session setting")),
            ]),
        ]
    }
}

final class IntegrationsSSHPage: SettingsPage {
    static let identifier = "integrations.ssh"
    static let title = LocalizedStringResource("Settings.Navigation.Integrations.SSH",
                                               defaultValue: "SSH Integration",
                                               comment: "Title of Integrations › SSH Integration in the Settings sidebar")
    static let scope = SettingReference.Scope.global

    init() {}

    private static let documentation = URL(string: "https://iterm2.com/ssh-integration")!

    func define() -> [SettingsNode] {
        [
            .section([
                .label(LocalizedStringResource("Settings.Integrations.SSH.About",
                                               defaultValue: "Run “it2ssh” in place of “ssh” and iTerm2 keeps a channel open to the remote host. Shell Integration comes along, with nothing to install on the host. Drag a file onto the window to upload it, right-click a file name to download it, clone the session to open another on the same host, and run “it2” there to control iTerm2.",
                                               comment: "Explanation at the top of Settings › Integrations › SSH Integration")),
                .custom(id: "integrations.ssh.documentation") { context in
                    SettingsLink(title: String(localized: "Settings.Integrations.SSH.Documentation",
                                               defaultValue: "SSH Integration Documentation",
                                               comment: "Link on Settings › Integrations › SSH Integration that opens its documentation on the web")) { [weak context] in
                        (context as? PageContext)?.open(Self.documentation)
                    }
                }
                .attachedToPreviousRow(),
            ]),
            .section([
                .checkbox(LocalizedStringResource("Settings.General.Experimental.SSHURLs",
                                                  defaultValue: "Use SSH Integration for ssh: URLs",
                                                  comment: "Checkbox: opening an ssh: link uses iTerm2’s SSH Integration"),
                          .sshIntegrationForURLs),
            ]),
        ]
    }
}

/// The tmux integration’s settings, on Integrations › tmux Integration.
enum TmuxIntegrationSettings {
    /// OpenTmuxWindowsIn's values (iTermOpenTmuxWindowsMode).
    private static let asWindows = 0
    private static let asTabsInNewWindow = 1
    private static let asTabsInAttachingWindow = 2

    /// The menu's choice while the checkbox is on, which comes back when it's turned off, as the
    /// classic window's menu kept it.
    private final class MenuChoice {
        var mode: Int?

        /// The choice the menu shows, remembering a stored one that isn't the checkbox's. With
        /// every setting at its default, it's what the default shows, and nothing to remember.
        func shown(stored: Int, in context: SettingsNodeContext) -> Int {
            if context.readsDefaults {
                return stored == asTabsInAttachingWindow ? asTabsInNewWindow : stored
            }
            if stored != asTabsInAttachingWindow {
                mode = stored
            }
            return mode ?? asTabsInNewWindow
        }
    }

    static var nodes: [SettingsNode] {
        let inAttachingWindow = SettingsCondition.setting(.openTmuxWindowsIn, .equals(Self.asTabsInAttachingWindow))
        let openIn = SettingReference(GlobalKey<Int>.openTmuxWindowsIn)
        let menuChoice = MenuChoice()
        return [
            .section(LocalizedStringResource("Settings.General.Tmux.Attaching",
                                             defaultValue: "Attaching",
                                             comment: "Header of settings about attaching to a tmux session"), [
                // These two show one setting, OpenTmuxWindowsIn, as the classic window does.
                .checkbox(LocalizedStringResource("Settings.General.Tmux.TabsInAttachingWindow",
                                                  defaultValue: "Open tmux windows as tabs in the attaching window",
                                                  comment: "Checkbox: tmux windows open as tabs in the window that attached"),
                          synthetic: "general.tmux.tabsInAttachingWindow",
                          get: { context in
                              context.value(of: openIn) as? Int == Self.asTabsInAttachingWindow
                          },
                          set: { context, on in
                              let choice = menuChoice.shown(stored: context.value(of: openIn) as? Int ?? Self.asWindows,
                                                            in: context)
                              context.set(on ? Self.asTabsInAttachingWindow : choice, for: openIn)
                          })
                    .reads([openIn])
                    .toolTip(LocalizedStringResource("Settings.General.Tmux.TabsInAttachingWindowToolTip",
                                                     defaultValue: "Tabs open in the window where you ran “tmux -CC”, except for tmux windows that iTerm2 remembers being in another window that’s still open. Those go back to their previous window.",
                                                     comment: "Tooltip of the checkbox that opens tmux windows as tabs in the attaching window. “tmux -CC” is a command and is not translated.")),
                .row(LocalizedStringResource("Settings.General.Tmux.UnrecognizedWindows",
                                             defaultValue: "When attaching, open unrecognized windows in",
                                             comment: "Label of the menu of where tmux windows iTerm2 hasn't seen before open"),
                     .popup(synthetic: "general.tmux.unrecognizedWindows", .fixed([
                        .item(LocalizedStringResource("Settings.General.Tmux.Windows", defaultValue: "Windows", comment: "tmux windows open as windows"), tag: Self.asWindows),
                        .item(LocalizedStringResource("Settings.General.Tmux.TabsInNewWindow", defaultValue: "Tabs in a new window", comment: "tmux windows open as tabs in a new window"), tag: Self.asTabsInNewWindow),
                     ]), get: { context in
                        menuChoice.shown(stored: context.value(of: openIn) as? Int ?? Self.asWindows, in: context)
                     }, set: { context, value in
                        context.set(value, for: openIn)
                     })
                    .reads([openIn])
                    .enabled(when: !inAttachingWindow)
                    .onChange { _ in
                        NotificationCenter.default.post(name: .refreshTerminal, object: nil)
                    }),
                .checkbox(LocalizedStringResource("Settings.General.Tmux.Bury",
                                                  defaultValue: "Automatically bury the tmux client session after connecting",
                                                  comment: "Checkbox: the session that started tmux is buried after attaching"),
                          .autoHideTmuxClientSession)
                    .toolTip(LocalizedStringResource("Settings.General.Tmux.BuryToolTip",
                                                     defaultValue: "Buried sessions appear under Session > Buried Sessions. When this setting is enabled, window sizes are restored when attaching to an existing tmux session.",
                                                     comment: "Tooltip of the checkbox that buries the tmux client session")),
            ]),
            .section(LocalizedStringResource("Settings.General.Tmux.Profile",
                                             defaultValue: "Profile",
                                             comment: "Header of the setting about tmux sessions' profile"), [
                .checkbox(LocalizedStringResource("Settings.General.Tmux.UseTmuxProfile",
                                                  defaultValue: "Use “tmux” profile rather than profile of the connecting session",
                                                  comment: "Checkbox: tmux sessions use the profile named tmux"),
                          .tmuxUsesDedicatedProfile),
            ]),
            .section(LocalizedStringResource("Settings.General.Tmux.Integration",
                                             defaultValue: "Integration",
                                             comment: "Header of settings about how tmux's status bar and paste buffer are used"), [
                .checkbox(LocalizedStringResource("Settings.General.Tmux.UseTmuxStatusBar",
                                                  defaultValue: "Status bar shows tmux status bar content, not native components",
                                                  comment: "Checkbox: tmux sessions' status bar shows tmux's own status line"),
                          .useTmuxStatusBar),
                .label(LocalizedStringResource("Settings.General.Tmux.StatusBarNote",
                                               defaultValue: "Requires tmux 2.9 or later.",
                                               comment: "Note under the tmux status bar checkbox"))
                    .attachedToPreviousRow(),
                .checkbox(LocalizedStringResource("Settings.General.Tmux.SyncClipboard",
                                                  defaultValue: "Mirror tmux paste buffer to local clipboard",
                                                  comment: "Checkbox: tmux's paste buffer is copied to the clipboard"),
                          .tmuxSyncClipboard),
            ]),
            .section(LocalizedStringResource("Settings.General.Tmux.Pausing",
                                             defaultValue: "Pausing",
                                             comment: "Header of settings about pausing tmux panes that fall behind"), [
                .row(LocalizedStringResource("Settings.General.Tmux.PauseAge",
                                             defaultValue: "Pause a pane if catching up would take longer than (seconds):",
                                             comment: "Label of the number of seconds a tmux pane may fall behind before it's paused"),
                     .textField(.tmuxPauseModeAgeLimit, range: 0...Int(Int32.max))
                         .searchKeywords([
                             LocalizedStringResource("Settings.Search.Tmux.PauseAge", defaultValue: "Pause a tmux pane if it would take more than this many seconds to catch up.", comment: "A description of “Pause a pane if catching up would take longer than” (Settings › Integrations › tmux Integration) that finds it in Settings search. Not shown."),
                         ])),
                .checkbox(LocalizedStringResource("Settings.General.Tmux.WarnBeforePausing",
                                                  defaultValue: "Warn before pausing",
                                                  comment: "Checkbox: a warning shows before a tmux pane is paused"),
                          .tmuxWarnBeforePausing),
                .checkbox(LocalizedStringResource("Settings.General.Tmux.Unpause",
                                                  defaultValue: "Unpause automatically",
                                                  comment: "Checkbox: paused tmux panes resume by themselves"),
                          .tmuxUnpauseAutomatically),
                .label(LocalizedStringResource("Settings.General.Tmux.PauseNote",
                                               defaultValue: "The “pause” feature requires tmux 3.2 or later.",
                                               comment: "Note under the tmux pausing settings"))
                    .attachedToPreviousRow(),
            ]),
        ]
    }
}
