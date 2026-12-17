//
//  GeneralPages.swift
//  iTerm2
//
//  Pages under Settings › General in the new Settings window.
//

import AppKit

final class GeneralClosingPage: SettingsPage {
    static let identifier = "general.closing"
    static let title = LocalizedStringResource("Settings.Navigation.General.Closing",
                                               defaultValue: "Closing",
                                               comment: "Title of General › Closing in the Settings sidebar")
    static let scope = SettingReference.Scope.global

    init() {}

    func define() -> [SettingsNode] {
        [
            .section([
                .checkbox(LocalizedStringResource("Settings.General.Closing.QuitWhenAllWindowsClosed",
                                                  defaultValue: "Quit when all windows are closed",
                                                  comment: "Checkbox: iTerm2 quits when its last window closes"),
                          .quitWhenAllWindowsClosed),
                .checkbox(LocalizedStringResource("Settings.General.Closing.ConfirmClosingMultipleSessions",
                                                  defaultValue: "Confirm closing multiple sessions",
                                                  comment: "Checkbox: closing a window or tab with more than one session asks first"),
                          .onlyWhenMoreTabs),
                .checkbox(LocalizedStringResource("Settings.General.Closing.ConfirmQuit",
                                                  defaultValue: "Confirm “Quit iTerm2 (⌘Q)”",
                                                  comment: "Checkbox: quitting iTerm2 asks first"),
                          .promptOnQuit)
                    .refinedBy([
                        .checkbox(LocalizedStringResource("Settings.General.Closing.EvenIfNoWindows",
                                                          defaultValue: "Even if there are no windows",
                                                          comment: "Checkbox under “Confirm Quit iTerm2”: ask even when no windows are open"),
                                  .promptOnQuitEvenIfThereAreNoWindows),
                    ]),
                .checkbox(LocalizedStringResource("Settings.General.Closing.NeverBlockShutdown",
                                                  defaultValue: "Disable all confirmations on system shutdown, restart, and log out",
                                                  comment: "Checkbox: iTerm2 never asks before the system shuts down, restarts or logs out"),
                          .neverBlockSystemShutdown),
            ]),
        ]
    }
}

final class GeneralSoftwareUpdatePage: SettingsPage {
    static let identifier = "general.softwareUpdate"
    static let title = LocalizedStringResource("Settings.Navigation.General.SoftwareUpdate",
                                               defaultValue: "Software Update",
                                               comment: "Title of General › Software Update in the Settings sidebar")
    static let scope = SettingReference.Scope.global

    /// Nightly builds update only to nightly builds.
    static let isNightlyBuild: SettingsStateID = {
        let id = SettingsStateID("general.isNightlyBuild")
        SettingsStateRegistry.shared.register(SettingsStateSource(id: id, read: {
            Bundle.it_isNightlyBuild()
        }, changes: []))
        return id
    }()

    init() {}

    func define() -> [SettingsNode] {
        let nightly = SettingsCondition.state(Self.isNightlyBuild)
        return [
            .section(LocalizedStringResource("Settings.General.SoftwareUpdate.Updates",
                                             defaultValue: "Updates",
                                             comment: "Header of settings about updating iTerm2 and shell integration"), [
                .checkbox(LocalizedStringResource("Settings.General.SoftwareUpdate.Beta",
                                                  defaultValue: "Update to beta test releases",
                                                  comment: "Checkbox: iTerm2 updates to beta releases too"),
                          .checkTestRelease)
                    .toolTip(LocalizedStringResource("Settings.General.SoftwareUpdate.BetaToolTip",
                                                     defaultValue: "Selects whether to install the beta or release build when updating.",
                                                     comment: "Tooltip of the beta updates checkbox"))
                    .enabled(when: !nightly),
                .label(LocalizedStringResource("Settings.General.SoftwareUpdate.Nightly",
                                               defaultValue: "This build is in the nightly build channel. It cannot update to beta or release builds.",
                                               comment: "Note shown in nightly builds, which can't switch to beta or release updates"))
                    .visible(when: nightly)
                    .attachedToPreviousRow(),
                .buttons([
                    .button(LocalizedStringResource("Settings.General.SoftwareUpdate.SwitchToNightly",
                                                    defaultValue: "Switch to Nightly Builds…",
                                                    comment: "Button in Settings > General > Software Update that looks for a nightly build to update this release or beta build to"),
                            id: "general.softwareUpdate.switchToNightly") { context in
                        UpdateTrack.switchToNightly(window: context.window)
                    }
                        .visible(when: !nightly),
                ]),
                .checkbox(LocalizedStringResource("Settings.General.SoftwareUpdate.Automatic",
                                                  defaultValue: "Check for updates automatically",
                                                  comment: "Checkbox: iTerm2 looks for updates by itself"),
                          .suEnableAutomaticChecks),
                .checkbox(LocalizedStringResource("Settings.General.SoftwareUpdate.CriticalOnly",
                                                  defaultValue: "Ignore non-critical shell integration updates",
                                                  comment: "Checkbox: only critical shell integration updates are offered"),
                          .notifyOnlyForCriticalShellIntegrationUpdates),
            ]),
        ]
    }
}

final class GeneralExperimentalPage: SettingsPage {
    static let identifier = "general.experimental"
    static let title = LocalizedStringResource("Settings.Navigation.General.Experimental",
                                               defaultValue: "Experimental",
                                               comment: "Title of General › Experimental in the Settings sidebar")
    static let scope = SettingReference.Scope.global

    init() {}

    func define() -> [SettingsNode] {
        [
            .section([
                .checkbox(LocalizedStringResource("Settings.General.Experimental.RTL",
                                                  defaultValue: "Enable support for right-to-left scripts",
                                                  comment: "Checkbox: text in right-to-left scripts such as Arabic and Hebrew is laid out right to left"),
                          .bidi)
                    .toolTip(LocalizedStringResource("Settings.General.Experimental.RTLToolTip",
                                                     defaultValue: "Displays Arabic, Hebrew, and other right-to-left scripts in their correct visual order.",
                                                     comment: "Tooltip of the right-to-left checkbox")),
                .label(LocalizedStringResource("Settings.General.Experimental.RTLNote",
                                               defaultValue: "This setting also enables ligature support in the GPU renderer.",
                                               comment: "Note under the right-to-left checkbox"))
                    .attachedToPreviousRow(),
                .checkbox(LocalizedStringResource("Settings.General.Experimental.SSHURLs",
                                                  defaultValue: "Use SSH integration for ssh: URLs",
                                                  comment: "Checkbox: opening an ssh: link uses iTerm2's SSH integration"),
                          .sshIntegrationForURLs),
                .checkbox(LocalizedStringResource("Settings.General.Experimental.NaturalWidth",
                                                  defaultValue: "Draw Devanagari and similar scripts at their natural width",
                                                  comment: "Checkbox: words in scripts like Devanagari, Bengali, and Tamil are drawn as the font lays them out instead of one letter per terminal cell"),
                          .naturalWidthComplexScripts)
                    .toolTip(LocalizedStringResource("Settings.General.Experimental.NaturalWidthToolTip",
                                                     defaultValue: "Each word is drawn as the font lays it out instead of one letter cluster per cell, so it has no gaps and its letters don’t collide. Vowel signs stay in their letter’s cell, as macOS programs expect, except over SSH integration to a host that isn’t a Mac, whose programs give them a cell of their own. Text that is not in these scripts stays in its cells.",
                                                     comment: "Tooltip of the natural-width checkbox"))
                    .onChange { _ in
                        NotificationCenter.default.post(name: .refreshTerminal, object: nil)
                    },
            ]),
        ]
    }
}

/// Settings › Clipboard: copying, pasting, selecting, and the clipboard's history.
final class ClipboardPage: SettingsPage {
    static let identifier = "clipboard"
    static let title = LocalizedStringResource("Settings.Navigation.Clipboard",
                                               defaultValue: "Clipboard",
                                               comment: "Title of the Clipboard page (copying, pasting and selecting text) in the Settings sidebar")
    static let scope = SettingReference.Scope.global

    init() {}

    func define() -> [SettingsNode] {
        let smartDoubleClick = SettingsCondition.setting(.doubleClickPerformsSmartSelection, .isOn)
        return [
            .section(LocalizedStringResource("Settings.General.Selection.CopyAndPaste",
                                             defaultValue: "Copy & Paste",
                                             comment: "Header of settings about copying the selection and pasting"), [
                .checkbox(LocalizedStringResource("Settings.General.Selection.CopyOnSelect",
                                                  defaultValue: "Copy to clipboard on selection",
                                                  comment: "Checkbox: selecting text copies it"),
                          .copySelection),
                .checkbox(LocalizedStringResource("Settings.General.Selection.TrailingNewline",
                                                  defaultValue: "Copied text includes trailing newline",
                                                  comment: "Checkbox: copied text ends with a newline when the selection does"),
                          .copyLastNewline),
                .checkbox(LocalizedStringResource("Settings.General.Selection.WrapDroppedFilenames",
                                                  defaultValue: "When pasting a dropped filename, wrap it in double quotes",
                                                  comment: "Checkbox: a file dropped on the terminal pastes its path in double quotes"),
                          .wrapDroppedFilenamesInQuotesWhenPasting)
                    .toolTip(LocalizedStringResource("Settings.General.Selection.WrapDroppedFilenamesToolTip",
                                                     defaultValue: "When this is enabled, dragging a file into the terminal pastes its path wrapped in double quotes so that spaces and special characters are preserved. When disabled, special characters in the path are escaped with backslashes instead.",
                                                     comment: "Tooltip of the dropped-filename checkbox")),
            ]),
            .section(LocalizedStringResource("Settings.General.Selection.Access",
                                             defaultValue: "Access",
                                             comment: "Header of settings about programs in the terminal using the clipboard"), [
                .checkbox(LocalizedStringResource("Settings.General.Selection.ClipboardAccess",
                                                  defaultValue: "Applications in terminal may access clipboard",
                                                  comment: "Checkbox: programs in the terminal can set the clipboard with an escape code"),
                          .allowClipboardAccess)
                    .toolTip(LocalizedStringResource("Settings.General.Selection.ClipboardAccessToolTip",
                                                     defaultValue: "Clipboard access via an escape code poses a security risk if running untrusted applications.",
                                                     comment: "Tooltip of the checkbox that lets programs in the terminal access the clipboard")),
                .row(LocalizedStringResource("Settings.General.Selection.SendClipboard",
                                             defaultValue: "Allow sending of clipboard contents?",
                                             comment: "Label of the menu of whether programs in the terminal may read the clipboard"),
                     // Not a setting of its own: stored where the pasteboard reporter keeps it.
                     .popup(synthetic: "general.selection.sendClipboard", .fixed([
                        .item(LocalizedStringResource("Settings.General.Selection.SendClipboardAsk", defaultValue: "Ask Each Time", comment: "Sending the clipboard to a program: ask each time"), tag: 2),
                        .item(LocalizedStringResource("Settings.General.Selection.SendClipboardNever", defaultValue: "Never", comment: "Sending the clipboard to a program: never"), tag: 0),
                        .item(LocalizedStringResource("Settings.General.Selection.SendClipboardAlways", defaultValue: "Always", comment: "Sending the clipboard to a program: always"), tag: 1),
                     ]), get: { _ in
                        PasteboardReporter.configuration().rawValue
                     }, set: { _, value in
                        PasteboardReporter.setConfiguration(value)
                     })
                     // Answering a program's request with Always or Never changes it too.
                     .reads(changes: [PasteboardReporter.configurationDidChange])),
            ]),
            .section(LocalizedStringResource("Settings.General.Selection.Selection",
                                             defaultValue: "Selection",
                                             comment: "Header of settings about selecting text"), [
                .row(LocalizedStringResource("Settings.General.Selection.WordCharacters",
                                             defaultValue: "Characters considered part of a word:",
                                             comment: "Label of the settings for what double-clicking selects as a word"),
                     // The characters or the expression, on their own line under the menu.
                     .popup(.wordSelectionMode, [
                        .item(LocalizedStringResource("Settings.General.Selection.WordList", defaultValue: "List of Characters", comment: "Words are defined by a list of characters"), tag: 0),
                        .item(LocalizedStringResource("Settings.General.Selection.WordRegex", defaultValue: "Regular Expression", comment: "Words are defined by a regular expression"), tag: 1),
                     ])
                        .refinedBy(when: SettingPredicate<Int>.equals(0), [
                            .textField(.wordCharacters)
                                .attachedToPreviousRow()
                                .visible(when: .setting(.wordSelectionMode, .equals(0))),
                        ])
                        .refinedBy(when: SettingPredicate<Int>.equals(1), [
                            .textField(.wordSelectionRegexPattern)
                                .attachedToPreviousRow()
                                .visible(when: .setting(.wordSelectionMode, .equals(1))),
                        ]))
                .help(LocalizedStringResource("Settings.General.Selection.WordCharactersHelp",
                                              defaultValue: """
                                              When you double-click in the terminal, a single word is selected. When your click is on a letter, the word boundary is found by grouping letters adjacent to the click location. You can extend the set of characters that are treated as belonging to a word with this setting.

                                              For example, if `/` is considered part of a word, then double clicking on a path would select all the path components.

                                              You can choose to define the characters considered part of a word with a regular expression. Then you can add specific substrings, such as `https://`, if you would prefer double-clicks on URLs to include the scheme. Generally the regular expression you provide will be a sequence of alternates separated by `|`.
                                              """,
                                              comment: "Help (Markdown) for the characters considered part of a word"))
                // Double-click selects with smart selection instead.
                .enabled(when: !smartDoubleClick),
                .checkbox(LocalizedStringResource("Settings.General.Selection.TripleClick",
                                                  defaultValue: "Triple-click selects entire wrapped lines",
                                                  comment: "Checkbox: triple-clicking selects a whole line, however it wraps"),
                          .tripleClickSelectsFullWrappedLines)
                    .toolTip(LocalizedStringResource("Settings.General.Selection.TripleClickToolTip",
                                                     defaultValue: "If disabled, then triple click selects one line as it appears onscreen.",
                                                     comment: "Tooltip of the triple-click checkbox")),
                .checkbox(LocalizedStringResource("Settings.General.Selection.SmartDoubleClick",
                                                  defaultValue: "Double-click performs smart selection",
                                                  comment: "Checkbox: double-clicking selects with smart selection rules"),
                          .doubleClickPerformsSmartSelection)
                    .toolTip(LocalizedStringResource("Settings.General.Selection.SmartDoubleClickToolTip",
                                                     defaultValue: "When this option is off, double click selects a word as defined by “characters considered part of word for selection” in the General tab. When this option is on, double click uses smart selection to select file names, URLs, etc., using regular expressions defined in Profiles>Advanced>Smart Selection.",
                                                     comment: "Tooltip of the smart selection double-click checkbox")),
                .checkbox(LocalizedStringResource("Settings.General.Selection.EnterCopyMode",
                                                  defaultValue: "Automatically enter copy mode on Shift+Arrow key with selection",
                                                  comment: "Checkbox: shift+arrow with a selection enters copy mode"),
                          .enterCopyModeAutomatically)
                    .toolTip(LocalizedStringResource("Settings.General.Selection.EnterCopyModeToolTip",
                                                     defaultValue: "When this is enabled, shift+arrow key will extend an existing selection. If there is no selection, this has no effect.",
                                                     comment: "Tooltip of the copy mode checkbox")),
                .checkbox(LocalizedStringResource("Settings.General.Selection.ClickToSelectCommand",
                                                  defaultValue: "Clicking on a command selects it to restrict Find and Filter",
                                                  comment: "Checkbox: clicking a command selects it, limiting Find and Filter to its output"),
                          .clickToSelectCommand)
                    .toolTip(LocalizedStringResource("Settings.General.Selection.ClickToSelectCommandToolTip",
                                                     defaultValue: "When this is enabled, you can click on a command or its output to restrict Find and Filter to its output. The selected command gets highlighted and other commands get dimmed. This requires shell integration to be installed.",
                                                     comment: "Tooltip of the click-to-select-command checkbox")),
            ]),
            .section(LocalizedStringResource("Settings.Clipboard.History",
                                             defaultValue: "History",
                                             comment: "Header of the setting about saving copy/paste and command history"), [
                .checkbox(LocalizedStringResource("Settings.General.Magic.SavePasteHistory",
                                                  defaultValue: "Save copy/paste and command history to disk",
                                                  comment: "Checkbox: paste history and command history are saved to disk"),
                          .savePasteHistory)
                    .onChange { _ in
                        iTermShellHistoryController.sharedInstance().backingStoreTypeDidChange()
                    },
            ]),
        ]
    }
}

/// The tmux integration's settings, on General › tmux.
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
                             LocalizedStringResource("Settings.Search.Tmux.PauseAge", defaultValue: "Pause a tmux pane if it would take more than this many seconds to catch up.", comment: "A description of “Pause a pane if catching up would take longer than” (Settings › General › tmux) that finds it in Settings search. Not shown."),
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

/// Where new windows go and how windows behave, on Appearance › Windows.
enum WindowBehaviorSettings {
    static var nodes: [SettingsNode] {
        [
            .section(LocalizedStringResource("Settings.General.Window.PlacementHeader",
                                             defaultValue: "New Window Placement",
                                             comment: "Header of the choice of where new windows go"), [
                // In the classic window's order (iTermWindowPlacement's values).
                .popup(.windowPlacement, [
                    .item(LocalizedStringResource("Settings.General.Window.PlacementPosition",
                                                  defaultValue: "Remember the position of previously closed windows and use size from profile",
                                                  comment: "Window placement: where windows were closed, sized by their profile"), tag: 3)
                        .toolTip(LocalizedStringResource("Settings.General.Window.PlacementPositionToolTip",
                                                         defaultValue: "When enabled, the locations of terminal windows are recorded when windows are closed. Later, when creating a new window, the window is placed in the same location (using the top left coordinate). The size is not saved; whatever rows and columns are specified in the window’s originating profile are used to compute the size.",
                                                         comment: "Tooltip of the remember-position window placement")),
                    .item(LocalizedStringResource("Settings.General.Window.PlacementSystem",
                                                  defaultValue: "Let macOS decide the position of new windows and use size from profile",
                                                  comment: "Window placement: where macOS puts them, sized by their profile"), tag: 0)
                        .toolTip(LocalizedStringResource("Settings.General.Window.PlacementSystemToolTip",
                                                         defaultValue: "When selected, macOS positions windows according to its whims. The window size comes from the rows and columns specified in the window’s originating profile.",
                                                         comment: "Tooltip of the let-macOS-decide window placement")),
                    .item(LocalizedStringResource("Settings.General.Window.PlacementSizeAndPosition",
                                                  defaultValue: "Remember the size and position of previously closed windows",
                                                  comment: "Window placement: where windows were closed, at the size they were"), tag: 2)
                        .toolTip(LocalizedStringResource("Settings.General.Window.PlacementSizeAndPositionToolTip",
                                                         defaultValue: "When enabled, the size and location of terminal windows are recorded when windows are closed. Later, when creating a new window, the recorded geometry is used instead of the size specified in the profile.",
                                                         comment: "Tooltip of the remember-size-and-position window placement")),
                    .item(LocalizedStringResource("Settings.General.Window.PlacementSmart",
                                                  defaultValue: "Smart Window Placement",
                                                  comment: "Window placement: where there's the most free space"), tag: 1)
                        .toolTip(LocalizedStringResource("Settings.General.Window.PlacementSmartToolTip",
                                                         defaultValue: "Smart window placement puts new windows where the most free space is available.",
                                                         comment: "Tooltip of the smart window placement")),
                ], style: .radioButtons)
                    .onBuild { view, _ in
                        // VoiceOver names the radio group by its section.
                        view.setAccessibilityLabel(String(localized: "Settings.General.Window.PlacementHeader",
                                                          defaultValue: "New Window Placement",
                                                          comment: "Header of the choice of where new windows go"))
                    },
            ]),
            .section(LocalizedStringResource("Settings.General.Window.Behavior",
                                             defaultValue: "Behavior",
                                             comment: "Header of settings about how windows resize, zoom, go full screen and get titles"), [
                .checkbox(LocalizedStringResource("Settings.General.Window.AdjustForFontSize",
                                                  defaultValue: "Adjust window when changing font size",
                                                  comment: "Checkbox: changing the font size resizes the window to keep its rows and columns"),
                          .adjustWindowForFontSizeChange)
                    .toolTip(LocalizedStringResource("Settings.General.Window.AdjustForFontSizeToolTip",
                                                     defaultValue: "If enabled, changes to font size will try to preserve session dimensions.",
                                                     comment: "Tooltip of the adjust-window-for-font-size checkbox")),
                .checkbox(LocalizedStringResource("Settings.General.Window.MaxVertically",
                                                  defaultValue: "Zoom maximizes vertically only",
                                                  comment: "Checkbox: the green zoom button makes a window as tall as the screen, not as wide"),
                          .maxVertically)
                    .toolTip(LocalizedStringResource("Settings.General.Window.MaxVerticallyToolTip",
                                                     defaultValue: "“Zoom” is the green button, except on OS 10.10 where you must hold Option while pressing the green button.",
                                                     comment: "Tooltip of the zoom-maximizes-vertically checkbox")),
                .checkbox(LocalizedStringResource("Settings.General.Window.NativeFullScreen",
                                                  defaultValue: "Native full screen windows",
                                                  comment: "Checkbox: full screen windows use macOS's own full screen, in their own desktop"),
                          .useLionStyleFullscreen)
                    .toolTip(LocalizedStringResource("Settings.General.Window.NativeFullScreenToolTip",
                                                     defaultValue: "Native full screen windows animate into their own desktop. Non-native full screen windows quickly expand to fill the window’s screen.",
                                                     comment: "Tooltip of the native full screen checkbox")),
                .checkbox(LocalizedStringResource("Settings.General.Window.TitlePerTab",
                                                  defaultValue: "Each tab may have its own window title",
                                                  comment: "Checkbox: a program in one tab sets the window title for that tab only"),
                          .separateWindowTitlePerTab)
                    .toolTip(LocalizedStringResource("Settings.General.Window.TitlePerTabToolTip",
                                                     defaultValue: "The OSC 0 and OSC 2 control sequences set the window title. This setting controls whether such a control sequence changes the window title associated with all sessions in the window, or only with the one in which it was received. The window title is derived from the window title associated with the currently active session in that window.",
                                                     comment: "Tooltip of the per-tab window title checkbox")),
            ]),
        ]
    }
}

final class GeneralStartupPage: SettingsPage {
    static let identifier = "general.startup"
    static let title = LocalizedStringResource("Settings.Navigation.General.Startup",
                                               defaultValue: "Startup",
                                               comment: "Title of General › Startup in the Settings sidebar")
    static let scope = SettingReference.Scope.global

    /// The policy menu's choices, stored as two settings.
    private static let useSystem = 0
    private static let openDefaultArrangement = 1
    private static let openNoWindows = 2

    /// macOS closes windows on quitting (“Close windows when quitting an application”), so it
    /// won't restore them.
    static let systemRestorationDisabled = GeneralStartupPage.state("general.startup.systemRestorationDisabled",
                                                      changes: [quitAlwaysKeepsWindowsChanged]) {
        !iTermUserDefaults.userDefaults().bool(forKey: "NSQuitAlwaysKeepsWindows")
    }

    /// System Settings changes NSQuitAlwaysKeepsWindows from another process, which only key-value
    /// observing notices: this says so where the state listens.
    private static let quitAlwaysKeepsWindowsChanged: Notification.Name = {
        let name = Notification.Name("iTermSettingsQuitAlwaysKeepsWindowsChanged")
        quitAlwaysKeepsWindowsObserver.observeKey("NSQuitAlwaysKeepsWindows") {
            NotificationCenter.default.post(name: name, object: nil)
        }
        return name
    }()
    private static let quitAlwaysKeepsWindowsObserver = iTermUserDefaultsObserver()
    /// Why “Always open at least one terminal window” is useful: iTerm2 wouldn't otherwise.
    static let hasAutoLaunchScripts = GeneralStartupPage.state("general.startup.autoLaunchScripts", changes: []) {
        iTermScriptsMenuController.autoLaunchFolderExists()
    }
    static let hasHotkeyWindows = GeneralStartupPage.state("general.startup.hotkeyWindows",
                                                           changes: [NSNotification.Name(kReloadAllProfiles)]) {
        !(iTermHotKeyController.sharedInstance().profileHotKeys ?? []).isEmpty
    }
    static let hasBuriedSessions = GeneralStartupPage.state("general.startup.buriedSessions",
                                                            changes: [NSNotification.Name("iTermSessionBuriedStateChangeTabNotification")]) {
        !iTermBuriedSessions.sharedInstance().buriedSessions().isEmpty
    }

    private static func state(_ name: String, changes: [Notification.Name], read: @escaping () -> Bool) -> SettingsStateID {
        let id = SettingsStateID(name)
        SettingsStateRegistry.shared.register(SettingsStateSource(id: id, read: read, changes: changes))
        return id
    }

    init() {}

    func define() -> [SettingsNode] {
        let arrangement = SettingReference(GlobalKey<Bool>.openArrangementAtStartup)
        let noWindows = SettingReference(GlobalKey<Bool>.openNoWindowsAtStartup)
        let usesSystem = SettingsCondition.setting(.openArrangementAtStartup, .isOff) && .setting(.openNoWindowsAtStartup, .isOff)
        let systemDisabled = SettingsCondition.state(Self.systemRestorationDisabled)
        let legends: [(SettingsStateID, LocalizedStringResource)] = [
            (Self.hasAutoLaunchScripts, LocalizedStringResource("Settings.General.Startup.AutoLaunchLegend",
                                                                defaultValue: "The presence of auto-launch scripts disables opening a window at startup.",
                                                                comment: "Explains why opening a window at startup is disabled")),
            (Self.hasHotkeyWindows, LocalizedStringResource("Settings.General.Startup.HotkeyLegend",
                                                            defaultValue: "The existence of hotkey windows disables opening a window at startup.",
                                                            comment: "Explains why opening a window at startup is disabled")),
            (Self.hasBuriedSessions, LocalizedStringResource("Settings.General.Startup.BuriedLegend",
                                                             defaultValue: "The existence of buried sessions disables opening a window at startup.",
                                                             comment: "Explains why opening a window at startup is disabled")),
        ]
        return [
            .section([
                .row(LocalizedStringResource("Settings.General.Startup.Policy",
                                             defaultValue: "Window restoration policy:",
                                             comment: "Label of the menu of what windows open when iTerm2 starts"),
                     // Two settings, as the classic window has them.
                     .popup(synthetic: "general.startup.policy", .lazy(rebuildOn: [NSNotification.Name("kSavedArrangementDidChangeNotification")]) { _ in
                        var items: [SettingsPopupItem] = [
                            .item(LocalizedStringResource("Settings.General.Startup.UseSystem", defaultValue: "Use System Window Restoration Setting", comment: "Startup policy: restore windows as macOS does"), tag: Self.useSystem),
                        ]
                        // Only with a saved arrangement to open.
                        if WindowArrangements.count() > 0 {
                            items.append(.item(LocalizedStringResource("Settings.General.Startup.OpenDefaultArrangement", defaultValue: "Open Default Window Arrangement", comment: "Startup policy: open the default window arrangement"), tag: Self.openDefaultArrangement))
                        }
                        items.append(.item(LocalizedStringResource("Settings.General.Startup.OnlyHotkeyWindow", defaultValue: "Only Restore Hotkey Window", comment: "Startup policy: open no windows except the hotkey window"), tag: Self.openNoWindows))
                        return items
                     }, get: { context in
                        if context.value(of: noWindows) as? Bool == true {
                            return Self.openNoWindows
                        }
                        if WindowArrangements.count() > 0, context.value(of: arrangement) as? Bool == true {
                            return Self.openDefaultArrangement
                        }
                        return Self.useSystem
                     }, set: { context, tag in
                        context.set(tag == Self.openDefaultArrangement, for: arrangement)
                        context.set(tag == Self.openNoWindows, for: noWindows)
                     })
                     .reads([arrangement, noWindows])
                     .searchKeywords([
                         LocalizedStringResource("Settings.General.Startup.OpenDefaultArrangement", defaultValue: "Open Default Window Arrangement", comment: "Startup policy: open the default window arrangement"),
                     ])),
                .label(LocalizedStringResource("Settings.General.Startup.SystemRestorationDisabled",
                                               defaultValue: "⚠️ System window restoration has been disabled, which prevents iTerm2 from respecting this setting. Disable “System Settings › Desktop & Dock › Close windows when quitting an application” to enable window restoration.",
                                               comment: "Warning shown when macOS window restoration is disabled"))
                    .visible(when: usesSystem && systemDisabled)
                    .attachedToPreviousRow(),
                .button(LocalizedStringResource("Settings.General.Startup.OpenSystemSettings",
                                                defaultValue: "Open System Settings",
                                                comment: "Button that opens System Settings"),
                        id: "general.startup.openSystemSettings") { _ in
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Library/PreferencePanes/Dock.prefPane"))
                }
                .visible(when: usesSystem && systemDisabled),
                .checkbox(LocalizedStringResource("Settings.General.Startup.SameSpaces",
                                                  defaultValue: "Restore windows to same Spaces",
                                                  comment: "Checkbox: restored windows go back to the Spaces they were on"),
                          .restoreWindowsToSameSpaces)
                    .toolTip(LocalizedStringResource("Settings.General.Startup.SameSpacesToolTip",
                                                     defaultValue: "When relaunching, restore windows on to the same Space that they were on before. If disabled, windows will be restored into the current Space.",
                                                     comment: "Tooltip of the restore-to-same-Spaces checkbox"))
                    // Only when macOS restores the windows.
                    .enabled(when: usesSystem && !systemDisabled),
            ]),
            .section([
                .checkbox(LocalizedStringResource("Settings.General.Startup.OpenProfilesWindow",
                                                  defaultValue: "Open profiles window",
                                                  comment: "Checkbox: the profiles window opens when iTerm2 starts"),
                          .openBookmark),
                .checkbox(LocalizedStringResource("Settings.General.Startup.AlwaysOpenWindow",
                                                  defaultValue: "Always open at least one terminal window at startup",
                                                  comment: "Checkbox: a terminal window opens at startup even when iTerm2 otherwise wouldn't open one"),
                          .alwaysOpenWindowAtStartup)
                    .toolTip(LocalizedStringResource("Settings.General.Startup.AlwaysOpenWindowToolTip",
                                                     defaultValue: "When you have selected “Use System Window Restoration Policy”, iTerm2 will not open a new window on launch if there are auto-launch scripts, a hotkey window is defined, or there are any buried sessions. Enable this to force a new window to be opened regardless.",
                                                     comment: "Tooltip of the always-open-a-window checkbox"))
                    .enabled(when: usesSystem),
            ] + legends.enumerated().map { index, legend in
                // The first reason that applies.
                let earlier = legends.prefix(index).map { SettingsCondition.state($0.0) }
                let shown = earlier.reduce(SettingsCondition.state(legend.0)) { $0 && !$1 }
                return SettingsNode.label(legend.1)
                    .visible(when: shown)
                    .attachedToPreviousRow()
            }),
        ]
    }
}

final class GeneralSettingsPage: SettingsPage {
    static let identifier = "general.settings"
    static let title = LocalizedStringResource("Settings.Navigation.General.Settings",
                                               defaultValue: "Settings",
                                               comment: "Title of General › Settings in the Settings sidebar")
    static let scope = SettingReference.Scope.global

    /// Settings load from a folder that can be saved to: not a URL, and usable.
    static let customFolderIsWritable: SettingsStateID = {
        let id = SettingsStateID("general.settings.customFolderIsWritable")
        SettingsStateRegistry.shared.register(SettingsStateSource(id: id, read: {
            let remote = iTermRemotePreferences.sharedInstance()
            return remote.remoteLocationIsValid() && !remote.remoteLocationIsURL
        }, changes: [NSNotification.Name(kPreferenceDidChangeFromOtherPanel), loadFromCustomFolderChanged]))
        return id
    }()

    /// Choices made when quitting with unsaved settings write these settings straight to user
    /// defaults: whether to load from the folder (noticed by key-value observing, said here) and
    /// when to save (said by kPreferenceDidChangeFromOtherPanel). Either refreshes the page.
    private static let loadFromCustomFolderChanged: Notification.Name = {
        let name = Notification.Name("iTermSettingsLoadPrefsFromCustomFolderChanged")
        loadFromCustomFolderObserver.observeKey(kPreferenceKeyLoadPrefsFromCustomFolder) {
            NotificationCenter.default.post(name: name, object: nil)
        }
        return name
    }()
    private static let loadFromCustomFolderObserver = iTermUserDefaultsObserver()

    init() {}

    private static var customFolder: SettingsFolderField.Configuration {
        SettingsFolderField.Configuration(
            setting: SettingReference(GlobalKey<String>.prefsCustomFolder),
            placeholder: String(localized: "Settings.General.Settings.CustomFolderPlaceholder",
                                defaultValue: "Enter path to folder with settings",
                                comment: "Placeholder of the empty field holding where settings load from"),
            accessibilityName: String(localized: "Settings.General.Settings.CustomFolderName",
                                      defaultValue: "Custom folder or URL for settings",
                                      comment: "VoiceOver name of the field holding where settings load from"),
            isValid: { _ in iTermRemotePreferences.sharedInstance().remoteLocationIsValid() },
            validDescription: String(localized: "Settings.General.Settings.CustomFolderValid",
                                     defaultValue: "Settings can be loaded from here.",
                                     comment: "VoiceOver description of the check mark beside a usable settings folder or URL"),
            invalidDescription: String(localized: "Settings.General.Settings.CustomFolderInvalid",
                                       defaultValue: "Settings can’t be loaded from here.",
                                       comment: "VoiceOver description of the warning beside an unusable settings folder or URL"),
            didChange: { _ in
                DLog("prefsCustomFolder did change")
                iTermRemotePreferences.sharedInstance().customFolderChanged = true
            })
    }

    /// Chose a folder on turning loading from one on: offers to copy the settings there.
    private static func offerToCopySettings(window: NSWindow?) {
        guard iTermRemotePreferences.sharedInstance().remoteLocationIsValid() else {
            return
        }
        let selection = iTermWarning.show(withTitle: "",
                                          actions: [iTermLocalizedCopy(),
                                                    String(localized: "Settings.General.Settings.DontCopy",
                                                           defaultValue: "Don’t Copy",
                                                           comment: "Button declining to copy settings")],
                                          accessory: nil,
                                          identifier: nil,
                                          silenceable: .kiTermWarningTypePersistent,
                                          heading: String(localized: "Settings.General.Settings.CopyPrompt",
                                                          defaultValue: "Copy local settings to custom folder now?",
                                                          comment: "Prompt asking whether to copy local settings into the newly chosen custom settings folder"),
                                          window: window)
        if selection == .kiTermWarningSelection0 {
            iTermRemotePreferences.sharedInstance().saveLocalUserDefaultsToRemotePrefs()
        }
    }

    private static func show(problem message: String?, title: String, window: NSWindow?) {
        guard let message else {
            return
        }
        iTermWarning.show(withTitle: message,
                          actions: [iTermLocalizedOK()],
                          accessory: nil,
                          identifier: nil,
                          silenceable: .kiTermWarningTypePersistent,
                          heading: title,
                          window: window)
    }

    func define() -> [SettingsNode] {
        let haveSelection = SettingReference(GlobalKey<Bool>.noSyncNeverRemindPrefsChangesLostForFile)
        let selection = SettingReference(GlobalKey<Int>.noSyncNeverRemindPrefsChangesLostForFileSelection)
        let writable = SettingsCondition.state(Self.customFolderIsWritable)
        return [
            .section([
                .checkbox(LocalizedStringResource("Settings.General.Settings.LoadFromCustomFolder",
                                                  defaultValue: "Load settings from a custom folder or URL",
                                                  comment: "Checkbox: settings are loaded from a folder or URL of the user's choosing"),
                          .loadPrefsFromCustomFolder)
                    .onChange { context in
                        // Just turned on with nowhere chosen: choose somewhere.
                        guard context.value(of: SettingReference(GlobalKey<Bool>.loadPrefsFromCustomFolder)) as? Bool == true,
                              (context.value(of: SettingReference(GlobalKey<String>.prefsCustomFolder)) as? String ?? "").isEmpty else {
                            return
                        }
#if DEBUG
                        if iTermPreferences.gitlabURLOnPasteboard() != nil {
                            return
                        }
#endif
                        SettingsFolderField.chooseFolder(Self.customFolder, context: context) { [weak context] chosen in
                            guard chosen else {
                                return
                            }
                            // Once the folder chooser has gone.
                            DispatchQueue.main.async {
                                Self.offerToCopySettings(window: context?.window)
                            }
                        }
                    }
                    .refinedBy([
                        .custom(id: "general.settings.customFolder",
                                edits: [SettingReference(GlobalKey<String>.prefsCustomFolder)]) { _ in
                            SettingsFolderField(Self.customFolder)
                        },
                        .row(LocalizedStringResource("Settings.General.Settings.SaveChanges",
                                                     defaultValue: "Save changes:",
                                                     comment: "Label of when changed settings are saved to the custom folder"), [
                            .popup(synthetic: "NoSyncNeverRemindPrefsChangesLostForFile_selection", .fixed([
                                .item(LocalizedStringResource("Settings.General.Settings.SaveAutomatically",
                                                              defaultValue: "Automatically",
                                                              comment: "Save settings to the custom folder: as they change"), tag: 2),
                                .item(LocalizedStringResource("Settings.General.Settings.SaveManually",
                                                              defaultValue: "Manually",
                                                              comment: "Save settings to the custom folder: only with Save Now"), tag: 1),
                                .item(LocalizedStringResource("Settings.General.Settings.SaveWhenQuitting",
                                                              defaultValue: "When Quitting",
                                                              comment: "Save settings to the custom folder: when iTerm2 quits"), tag: 0),
                            ]), get: { context in
                                guard context.value(of: haveSelection) as? Bool == true else {
                                    return 1
                                }
                                return context.value(of: selection) as? Int ?? 1
                            }, set: { context, tag in
                                context.set(true, for: haveSelection)
                                context.set(tag, for: selection)
                            })
                            .reads([haveSelection, selection]),
                            .button(LocalizedStringResource("Settings.General.Settings.SaveNow",
                                                            defaultValue: "Save Now",
                                                            comment: "Button that saves settings to the custom folder"),
                                    id: "general.settings.saveNow") { _ in
                                iTermRemotePreferences.sharedInstance().saveLocalUserDefaultsToRemotePrefs()
                            },
                        ])
                        // Saving is to a folder; a URL is only loaded from.
                        .enabled(when: writable),
                    ]),
            ]),
            .section(LocalizedStringResource("Settings.General.Settings.Data",
                                             defaultValue: "Data",
                                             comment: "Header of the buttons that export, import and erase all settings and data"), [
                .buttons([
                    .button(LocalizedStringResource("Settings.General.Settings.ExportAll",
                                                    defaultValue: "Export All Settings and Data…",
                                                    comment: "Button that saves all settings and data to a file"),
                            id: "general.settings.exportAll") { context in
                        ImportExport.exportAll(window: context.window) { [weak context] message in
                            Self.show(problem: message,
                                      title: String(localized: "Settings.General.Settings.ProblemExporting",
                                                    defaultValue: "Problem Exporting",
                                                    comment: "Title of alert shown when exporting settings fails"),
                                      window: context?.window)
                        }
                    },
                    .button(LocalizedStringResource("Settings.General.Settings.ImportAll",
                                                    defaultValue: "Import All Settings and Data…",
                                                    comment: "Button that replaces all settings and data with ones from a file"),
                            id: "general.settings.importAll") { context in
                        Self.show(problem: ImportExport.importAll(),
                                  title: String(localized: "Settings.General.Settings.ProblemImporting",
                                                defaultValue: "Problem Importing",
                                                comment: "Title of alert shown when importing settings fails"),
                                  window: context.window)
                    },
                ]),
                // On a row of its own, away from the others.
                .buttons([
                    .button(LocalizedStringResource("Settings.General.Settings.EraseAll",
                                                    defaultValue: "Erase All Settings and Data…",
                                                    comment: "Button that deletes all settings and data"),
                            id: "general.settings.eraseAll") { context in
                        Self.show(problem: ImportExport.eraseAll(window: context.window),
                                  title: String(localized: "Settings.General.Settings.ProblemErasing",
                                                defaultValue: "Problem Erasing Settings and Data",
                                                comment: "Title of alert shown when erasing settings fails"),
                                  window: context.window)
                    }
                    .destructive(),
                ]),
            ]),
        ]
    }
}
