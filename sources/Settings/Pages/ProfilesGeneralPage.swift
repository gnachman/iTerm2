//
//  ProfilesGeneralPage.swift
//  iTerm2
//
//  Settings › Profiles › General, in the new Settings window. (The classic window keeps its own
//  pane, ProfilesGeneralPreferencesViewController. Edit Session has its own General page,
//  EditSessionGeneralPage.)
//

import AppKit

final class ProfilesGeneralPage: SettingsPage {
    static let identifier = "profiles.general"
    static let title = LocalizedStringResource("Settings.Navigation.Profiles.General",
                                               defaultValue: "General",
                                               comment: "Title of Profiles › General in the Settings sidebar")
    static let scope = SettingReference.Scope.profile

    init() {}

    private var fieldDelegates = [iTermFunctionCallTextFieldDelegate]()
    /// The command line typed for each command type, by profile, so choosing a type again
    /// restores its command line (while the window is open), as the classic window does.
    private var cachedCommandLines = [String: [ProfileCommandType: String]]()
    private static let commandLine = SettingReference(ProfileKey<String>.command)

    private static let customCommand = SettingReference(ProfileKey<String>.customCommand)
    private static let browserProfilesEnabled = SettingsCondition.custom(
        name: "browser profiles enabled",
        changes: [NSNotification.Name(iTermAdvancedSettingsDidChange)]) { _ in
            iTermAdvancedSettingsModel.browserProfiles()
        }

    private static func commandIs(_ types: Set<ProfileCommandType>) -> SettingsCondition {
        .custom(name: "command is one of \(types.map(\.rawValue).sorted())", reads: [customCommand]) { context in
            types.contains(ProfileCommandType.of(context))
        }
    }

    /// Add Bonjour Hosts to Profiles is in the Profiles list's actions menu, beside this page.
    func additionalSearchDocuments(context: SettingsNodeContext) -> [SettingsSearchDocument] {
        let title = String(localized: "Settings.ProfileList.AddBonjourHosts",
                           defaultValue: "Add Bonjour Hosts to Profiles",
                           comment: "Menu item under the profile list in Settings, with a checkmark when on: hosts found on the local network with Bonjour get profiles")
        let document = iTermPreferencesSearchDocument(displayName: title,
                                                      identifier: kPreferenceKeyAddBonjourHostsToProfiles,
                                                      keywordPhrases: [title],
                                                      profileTypes: .all)
        return [SettingsSearchDocument(document: document,
                                       nodeIdentifier: SettingsProfileListViewController.bonjourSearchIdentifier,
                                       edits: [SettingReference(scope: .global, name: kPreferenceKeyAddBonjourHostsToProfiles)])]
    }

    /// Other words for the title components menu, which Edit Session’s General page has too.
    static let titleComponentsSearchKeywords: [LocalizedStringResource] = [
        LocalizedStringResource("Settings.Search.Profiles.TitleComponents", defaultValue: "Components", comment: "Other words for what a session’s title shows (Settings › Profiles › General › Title) that find it in Settings search. Not shown."),
        LocalizedStringResource("Settings.Search.Profiles.TitleSessionName", defaultValue: "Session Name", comment: "Something a session’s title can show (Settings › Profiles › General › Title), so that Settings search finds the setting by it. Not shown."),
        LocalizedStringResource("Settings.Search.Profiles.TitleForegroundJob", defaultValue: "Foreground Job", comment: "Something a session’s title can show (Settings › Profiles › General › Title), so that Settings search finds the setting by it. Not shown."),
        LocalizedStringResource("Settings.Search.Profiles.TitleJobNameWithArguments", defaultValue: "Job Name with Arguments", comment: "Something a session’s title can show (Settings › Profiles › General › Title), so that Settings search finds the setting by it. Not shown."),
        LocalizedStringResource("Settings.Search.Profiles.TitleColumnsRows", defaultValue: "Columns × Rows", comment: "Something a session’s title can show (Settings › Profiles › General › Title), so that Settings search finds the setting by it. Not shown."),
        LocalizedStringResource("Settings.Search.Profiles.TitleHost", defaultValue: "Host", comment: "Something a session’s title can show (Settings › Profiles › General › Title), so that Settings search finds the setting by it. Not shown."),
        LocalizedStringResource("Settings.Search.Profiles.TitleUser", defaultValue: "User", comment: "Something a session’s title can show (Settings › Profiles › General › Title), so that Settings search finds the setting by it. Not shown."),
        LocalizedStringResource("Settings.Search.Profiles.TitlePWD", defaultValue: "PWD", comment: "Something a session’s title can show (Settings › Profiles › General › Title), so that Settings search finds the setting by it. PWD is the current directory. Not shown."),
        LocalizedStringResource("Settings.Search.Profiles.TitleTTY", defaultValue: "TTY", comment: "Something a session’s title can show (Settings › Profiles › General › Title), so that Settings search finds the setting by it. TTY is the terminal device. Not shown."),
    ]

    func define() -> [SettingsNode] {
        [identity, appearance, command.visible(when: .profileType(.terminal)), urlSchemes]
    }

    // MARK: - Name, type, shortcut and tags

    private var identity: SettingsNode {
        .section([
            .row(LocalizedStringResource("Settings.Profiles.General.Name",
                                         defaultValue: "Name:",
                                         comment: "Label for a profile's name"),
                 .textField(.name)
                    .onBuild { [weak self] view, _ in
                        self?.completeInterpolatedStrings(in: view, for: .session)
                    }
                    .displayName(LocalizedStringResource("Settings.Profiles.General.NameSearch",
                                                         defaultValue: "Profile name",
                                                         comment: "Name of the profile name setting in Settings search results"))),
            .row(LocalizedStringResource("Settings.Profiles.General.ProfileType",
                                         defaultValue: "Profile Type:",
                                         comment: "Label for whether a profile opens terminal sessions or web browser tabs"),
                 .popup(synthetic: "general.profileType", .fixed([
                    .init(kind: .value(title: .localized(LocalizedStringResource("Settings.Profiles.General.TypeTerminal",
                                                                                 defaultValue: "🖥️ Terminal",
                                                                                 comment: "Profile type: terminal sessions")),
                                       value: .tag(0))),
                    .init(kind: .value(title: .localized(LocalizedStringResource("Settings.Profiles.General.TypeBrowser",
                                                                                 defaultValue: "🌎 Web Browser",
                                                                                 comment: "Profile type: web browser tabs")),
                                       value: .tag(1))),
                 ]), style: .segmented, get: { context in
                     ProfileCommandType.of(context) == .browser ? 1 : 0
                 }, set: { context, tag in
                     if tag == 1 {
                         context.set(ProfileCommandType.browser.rawValue, for: Self.customCommand)
                         // A browser tab shows the page's icon.
                         context.set(Int(iTermProfileIcon.automatic.rawValue), for: SettingReference(ProfileKey<Int>.icon))
                     } else {
                         context.set(ProfileCommandType.loginShell.rawValue, for: Self.customCommand)
                     }
                 }))
                .visible(when: Self.browserProfilesEnabled),
            .custom(id: "general.browserPlugin") { _ in
                BrowserPluginStatus()
            }
            .visible(when: Self.browserProfilesEnabled && .profileType(.browser)),
            .browserOnly([
                .row(LocalizedStringResource("Settings.Profiles.General.InitialURL",
                                             defaultValue: "Initial URL:",
                                             comment: "Label for the page a browser profile opens first"),
                     .textField(.initialURL)
                        .displayName(LocalizedStringResource("Settings.Profiles.General.InitialURLSearch",
                                                             defaultValue: "Initial URL for Browser mode",
                                                             comment: "Name of the initial URL setting in Settings search results"))),
            ]),
            .row(LocalizedStringResource("Settings.Profiles.General.Shortcut",
                                         defaultValue: "Shortcut key:",
                                         comment: "Label for the ⌃⌘ key that opens a new session with a profile"),
                 .custom(id: "general.shortcut", edits: [SettingReference(ProfileKey<String>.shortcut)]) { context in
                     ProfileShortcutPopUp(context: context)
                 }
                 .searchKeywords([
                     LocalizedStringResource("Settings.Search.Profiles.Shortcut", defaultValue: "Open profile shortcut keystroke", comment: "Other words for “Shortcut key” (Settings › Profiles › General) that find it in Settings search. Not shown."),
                 ])),
            .row(LocalizedStringResource("Settings.Profiles.General.Tags",
                                         defaultValue: "Tags:",
                                         comment: "Label for a profile's tags"),
                 .tokenField(.tags)
                     // The default is a placeholder ([NSNull]), so a stored empty list isn't
                     // equal to it; no tags at all is the default.
                     .hasDefaultValue { context in
                         ((context.value(of: SettingReference(ProfileKey<[Any]>.tags)) as? [Any]) ?? [])
                             .allSatisfy { $0 is NSNull }
                     }
                     .searchKeywords([
                         LocalizedStringResource("Settings.Search.Profiles.TagsExample", defaultValue: "Example: linux, dark bg, tag/subtag/subsubtag", comment: "An example of a profile’s tags (Settings › Profiles › General) that finds them in Settings search. A slash separates a tag from the one it’s in. Not shown."),
                     ])
                    .toolTip(LocalizedStringResource("Settings.Profiles.General.TagsToolTip",
                                                     defaultValue: "Tags with slashes create a hierarchy which you can navigate in the Profiles menu or in the tags list adjacent to lists of profiles.",
                                                     comment: "Tooltip of a profile's tags field"))
                    .onBuild { view, _ in
                        // The tags other profiles have.
                        (view as? SettingsFormTokenField)?.completions = {
                            (ProfileModel.sharedInstance().allTags() as? [String] ?? [])
                                .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
                        }
                        (view as? NSTokenField)?.placeholderString = String(
                            localized: "Settings.Profiles.General.TagsPlaceholder",
                            defaultValue: "Example: linux, dark bg, tag/subtag/subsubtag",
                            comment: "Placeholder in a profile's empty tags field")
                    }),
        ])
    }

    // MARK: - Badge, title, subtitle and icon

    private var appearance: SettingsNode {
        .section([
            .terminalOnly([
                .row(LocalizedStringResource("Settings.Profiles.General.Badge",
                                             defaultValue: "Badge:",
                                             comment: "Label for a profile's badge, text shown large in the corner of its sessions"), [
                    .textField(.badgeText,
                               placeholder: LocalizedStringResource("Settings.Profiles.General.BadgePlaceholder",
                                                                    defaultValue: "Enter badge text (interpolated string)",
                                                                    comment: "Placeholder in a profile's empty badge field"))
                        .toolTip(LocalizedStringResource("Settings.Profiles.General.BadgeToolTip",
                                                         defaultValue: "The badge is text that appears in the top right of a session.",
                                                         comment: "Tooltip of a profile's badge field"))
                        .onBuild { [weak self] view, _ in
                            self?.completeInterpolatedStrings(in: view, for: .session)
                        },
                    .button(LocalizedStringResource("Settings.Profiles.General.EditBadge",
                                                    defaultValue: "Edit…",
                                                    comment: "Button that opens settings for how a badge looks: its font, size and margins"),
                            id: "general.editBadge") { context in
                        Self.editBadge(context)
                    }
                    .displayName(LocalizedStringResource("Settings.Profiles.General.EditBadgeSearch",
                                                         defaultValue: "Edit badge appearance",
                                                         comment: "Name of the button for a badge's appearance in Settings search results"))
                        .searchKeywords(verbatim: ["Badge font", "Badge minimum and maximum width", "Badge right and top margins"]),
                ]),
                .row(LocalizedStringResource("Settings.Profiles.General.Title",
                                             defaultValue: "Title:",
                                             comment: "Label for what a profile's sessions' titles are made of"),
                     .custom(id: "general.titleComponents",
                             edits: [SettingReference(ProfileKey<Int>.titleComponents),
                                     SettingReference(ProfileKey<[Any]>.titleFunction)]) { _ in
                         TitleComponentsPopUpButton()
                     }
                     .searchKeywords(Self.titleComponentsSearchKeywords))
                     .help(LocalizedStringResource("Settings.Profiles.General.TitleHelp",
                                                   defaultValue: "Choose what a session’s title shows: its name, the running job, the working directory, and more, or a title of your own made by a function.",
                                                   comment: "Help for the title components menu"),
                           learnMore: URL(string: "https://iterm2.com/documentation-session-title.html")),
                .checkbox(LocalizedStringResource("Settings.Profiles.General.AllowTitleSetting",
                                                  defaultValue: "Applications in terminal may change the title",
                                                  comment: "Checkbox: whether programs in the session may change its title"),
                          .allowTitleSetting)
                    .toolTip(LocalizedStringResource("Settings.Profiles.General.AllowTitleSettingToolTip",
                                                     defaultValue: "Can the session title be changed by control sequence? Note that this is only enabled if Session or Profile & Session are selected in the title menu above.",
                                                     comment: "Tooltip of the checkbox letting programs change the session title")),
            ]),
            .row(LocalizedStringResource("Settings.Profiles.General.Subtitle",
                                         defaultValue: "Subtitle:",
                                         comment: "Label for a profile's subtitle, a second line of text in its tabs"), [
                .textField(.subtitle,
                           placeholder: LocalizedStringResource("Settings.Profiles.General.SubtitlePlaceholder",
                                                                defaultValue: "Interpolated string",
                                                                comment: "Placeholder in a profile's empty subtitle field. An interpolated string may include variables and function calls."))
                    .toolTip(LocalizedStringResource("Settings.Profiles.General.SubtitleToolTip",
                                                     defaultValue: "In the Minimal theme, tabs can show a subtitle as a second line of text.",
                                                     comment: "Tooltip of the field for a profile’s subtitle. Minimal is the name of a theme."))
                    .visible(when: EditSessionGeneralPage.subtitlesAllowed)
                    .onBuild { [weak self] view, _ in
                        self?.completeInterpolatedStrings(in: view, for: .session)
                    },
                .custom(id: "general.tallTabBarRequest") { _ in
                    TallTabBarRequest()
                }
                .visible(when: !EditSessionGeneralPage.subtitlesAllowed),
            ]),
            .row(LocalizedStringResource("Settings.Profiles.General.Icon",
                                         defaultValue: "Icon:",
                                         comment: "Label for a profile's icon"),
                 .custom(id: "general.icon",
                         edits: [SettingReference(ProfileKey<Int>.icon),
                                 SettingReference(ProfileKey<String>.customIconPath)]) { context in
                     ProfileIconChooser(context: context)
                 }
                 // The icon's kind; a custom icon's path means nothing without it.
                 .hasDefaultValue { context in
                     let icon = SettingReference(ProfileKey<Int>.icon)
                     return (context.value(of: icon) as? NSObject)?
                         .isEqual(iTermProfilePreferences.defaultObject(forKey: icon.name)) ?? true
                 }
                 .searchKeywords([
                     LocalizedStringResource("Settings.Search.Profiles.IconBuiltIn", defaultValue: "Built-in Icon for Current App", comment: "One of the choices for “Icon” (Settings › Profiles › General), so that Settings search finds the setting by it. Not shown."),
                     LocalizedStringResource("Settings.Search.Profiles.IconCustom", defaultValue: "Custom", comment: "One of the choices for “Icon” (Settings › Profiles › General), so that Settings search finds the setting by it. Not shown."),
                 ])),
        ])
    }

    // MARK: - Command

    private var command: SettingsNode {
        // Not “Command” for the header and the row: “Command” is one of the choices too.
        .section(LocalizedStringResource("Settings.Profiles.General.StartupSection",
                                         defaultValue: "Startup",
                                         comment: "Header of settings about what a profile's sessions run and the directory they start in"), [
            .row(LocalizedStringResource("Settings.Profiles.General.Run",
                                         defaultValue: "Run:",
                                         comment: "Label for what a profile's sessions run: the login shell, a command, a custom shell, or ssh. Reads as “Run: Login Shell”."),
                 .popup(.customCommand, [
                    .init(kind: .value(title: .localized(LocalizedStringResource("Settings.Profiles.General.LoginShell",
                                                                                 defaultValue: "Login Shell",
                                                                                 comment: "Command choice: the user's login shell")),
                                       value: .string(ProfileCommandType.loginShell.rawValue))),
                    .init(kind: .value(title: .localized(LocalizedStringResource("Settings.Profiles.General.CommandChoice",
                                                                                 defaultValue: "Command",
                                                                                 comment: "Command choice: a command the user enters")),
                                       value: .string(ProfileCommandType.command.rawValue))),
                    .init(kind: .value(title: .localized(LocalizedStringResource("Settings.Profiles.General.CustomShell",
                                                                                 defaultValue: "Custom Shell",
                                                                                 comment: "Command choice: a shell other than the login shell")),
                                       value: .string(ProfileCommandType.customShell.rawValue))),
                    // Localization unneeded: the name of a program.
                    .init(kind: .value(title: .verbatim("SSH"), value: .string(ProfileCommandType.ssh.rawValue))),
                 ])
                    .displayName(LocalizedStringResource("Settings.Profiles.General.CommandSearch",
                                                         defaultValue: "Profile uses login shell, custom shell, or custom command",
                                                         comment: "Name of the command type setting in Settings search results"))
                    .willChange { [weak self] context, _ in
                        self?.rememberCommandLine(context)
                        return true
                    }
                    .onChange { [weak self] context in
                        self?.restoreCommandLine(context)
                    }),
            .custom(id: "general.commandLine",
                    edits: [SettingReference(ProfileKey<String>.command), SettingReference(ProfileKey<[String: Any]>.ssh)]) { context in
                ProfileCommandField(context: context)
            }
            .searchKeywords([
                LocalizedStringResource("Settings.Search.Profiles.CommandPlaceholder", defaultValue: "Command for new sessions (interpolated string)", comment: "Other words for the command a profile’s sessions run (Settings › Profiles › General › Startup) that find it in Settings search. Not shown."),
            ])
            // The login shell isn't chosen here, so there's nothing to edit.
            .visible(when: !.setting(.customCommand, .equals(ProfileCommandType.loginShell.rawValue))),
            .checkbox(LocalizedStringResource("Settings.Profiles.General.LoadShellIntegration",
                                              defaultValue: "Load shell integration automatically",
                                              comment: "Checkbox: whether shell integration is loaded into the shell automatically"),
                      .loadShellIntegrationAutomatically)
                .hiddenFromActions()
                .visible(when: !Self.commandIs([.command]))
                .enabled(when: .custom(name: "shell integration can load",
                                       reads: [Self.customCommand, SettingReference(ProfileKey<String>.command)]) { context in
                    ShellIntegrationSupport.evaluate(in: context).enabled
                })
                .toolTip(LocalizedStringResource("Settings.Profiles.General.LoadShellIntegrationToolTip",
                                                 defaultValue: "Available for bash, fish, nu, tcsh, xonsh and zsh. This is an alternative to installing shell integration via other methods (such as the iTerm2 > Install Shell Integration menu item).",
                                                 comment: "Tooltip of the checkbox that loads shell integration automatically")),
            // A row only when there's something to say.
            .custom(id: "general.shellIntegrationReason") { _ in
                ShellIntegrationReasonLabel()
            }
            .visible(when: !Self.commandIs([.command]) &&
                     .custom(name: "shell integration has a reason",
                             reads: [Self.customCommand, SettingReference(ProfileKey<String>.command)]) { context in
                         ShellIntegrationSupport.evaluate(in: context).reason != nil
                     }),
            .checkbox(LocalizedStringResource("Settings.Profiles.General.RunInLoginShell",
                                              defaultValue: "Run command through your shell",
                                              comment: "Checkbox: whether a profile's command runs inside the user's login shell"),
                      .runCommandInLoginShell)
                .hiddenFromActions()
                .visible(when: Self.commandIs([.command]))
                .toolTip(LocalizedStringResource("Settings.Profiles.General.RunInLoginShellToolTip",
                                                 defaultValue: "Wraps the command in your login shell so dotfiles run first and your command sees the same $PATH and exported variables you’d have in an interactive terminal.",
                                                 comment: "Tooltip of the checkbox that runs a command through the login shell")),
            .row(LocalizedStringResource("Settings.Profiles.General.SendTextAtStart",
                                         defaultValue: "Send text at start:",
                                         comment: "Label for text typed into a new session when it starts"),
                 .textField(.initialText,
                            placeholder: LocalizedStringResource("Settings.Profiles.General.SendTextAtStartPlaceholder",
                                                                 defaultValue: "Enter text to send at start (interpolated string)",
                                                                 comment: "Placeholder in the empty field of text typed into a new session"))
                    .onBuild { [weak self] view, _ in
                        self?.completeInterpolatedStrings(in: view, for: .session)
                    }),
        ] + directory)
    }

    // MARK: - Initial directory

    /// The last rows of Startup.
    private var directory: [SettingsNode] {
        let directoryType = SettingReference(ProfileKey<String>.customDirectory)
        func typeIs(_ value: String) -> SettingsCondition {
            .setting(directoryType, description: "= \(value)") { ($0 as? String) == value }
        }
        return [
            .row(LocalizedStringResource("Settings.Profiles.General.InitialDirectory",
                                         defaultValue: "Start in:",
                                         comment: "Label for which directory a profile's sessions start in"),
                 .popup(.customDirectory, [
                    .init(kind: .value(title: .localized(LocalizedStringResource("Settings.Profiles.General.HomeDirectory",
                                                                                 defaultValue: "Home directory",
                                                                                 comment: "Initial directory choice: the home directory")),
                                       value: .string("No"))),
                    .init(kind: .value(title: .localized(LocalizedStringResource("Settings.Profiles.General.ReuseDirectory",
                                                                                 defaultValue: "Reuse previous session’s directory",
                                                                                 comment: "Initial directory choice: the directory of the session it was opened from")),
                                       value: .string("Recycle"))),
                    .init(kind: .value(title: .localized(LocalizedStringResource("Settings.Profiles.General.ChosenDirectory",
                                                                                 defaultValue: "Directory",
                                                                                 comment: "Initial directory choice: a directory the user enters")),
                                       value: .string("Yes"))),
                    .init(kind: .value(title: .localized(LocalizedStringResource("Settings.Profiles.General.AdvancedDirectory",
                                                                                 defaultValue: "Advanced Configuration",
                                                                                 comment: "Initial directory choice: separate choices for new windows, tabs and split panes")),
                                       value: .string("Advanced"))),
                 ])
                    .displayName(LocalizedStringResource("Settings.Profiles.General.InitialDirectorySearch",
                                                         defaultValue: "Profile initial working directory",
                                                         comment: "Name of the initial directory setting in Settings search results"))),
            .row(LocalizedStringResource("Settings.Profiles.General.Directory",
                                         defaultValue: "Directory:",
                                         comment: "Label for the directory a profile's sessions start in"),
                 .textField(.workingDirectory,
                            placeholder: LocalizedStringResource("Settings.Profiles.General.DirectoryPlaceholder",
                                                                 defaultValue: "Enter initial directory (interpolated string)",
                                                                 comment: "Placeholder in the empty initial directory field"))
                    .onBuild { [weak self] view, _ in
                        self?.completeInterpolatedStrings(in: view, pathSource: Self.directoryPathSource)
                    }
                    // A new profile starts in the home folder, which counts as the default, as in
                    // the classic window.
                    .hasDefaultValue { context in
                        let stored = context.storedValue(of: SettingReference(ProfileKey<String>.workingDirectory))
                        return stored == nil || (stored as? String) == NSHomeDirectory() ||
                            SettingsDefaultValues.isDefault(stored, for: KEY_WORKING_DIRECTORY, scope: .profile)
                    })
                .visible(when: typeIs("Yes")),
            .button(LocalizedStringResource("Settings.Profiles.General.EditAdvancedDirectory",
                                            defaultValue: "Configure Advanced Directories…",
                                            comment: "Button that opens separate initial directory choices for new windows, tabs and split panes"),
                    id: "general.advancedDirectory") { context in
                Self.editAdvancedDirectories(context)
            }
            .visible(when: typeIs("Advanced")),
        ]
    }

    // MARK: - URL schemes

    private var urlSchemes: SettingsNode {
        .section([
            .row(LocalizedStringResource("Settings.Profiles.General.URLSchemes",
                                         defaultValue: "URL schemes:",
                                         comment: "Label for the URL schemes (like ssh or http) a profile opens"),
                 .custom(id: "general.urlSchemes") { context in
                     ProfileURLSchemesButton(context: context)
                 }
                 .searchDocument(LocalizedStringResource("Settings.Search.Profiles.URLSchemes", defaultValue: "URL schemes handled by profile", comment: "Name of a result in Settings search: the URL schemes a profile handles (Settings › Profiles › General)."))
                 .searchKeywords(verbatim: ["ssh", "https"])),
            // Snippets are for terminals.
            .terminalOnly([Self.snippetsFilter]),
        ])
    }

    /// Which snippets a session offers. Also on Edit Session's General page.
    static var snippetsFilter: SettingsNode {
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
                })
    }

    // MARK: - Helpers

    /// Before the user chooses another command type: keeps this type's command line.
    private func rememberCommandLine(_ context: SettingsNodeContext) {
        guard let guid = (context as? PageContext)?.profileIdentifier,
              let line = context.value(of: Self.commandLine) as? String, !line.isEmpty else {
            return
        }
        cachedCommandLines[guid, default: [:]][ProfileCommandType.of(context)] = line
    }

    /// After: the new type's command line, as last typed for it (empty if never).
    private func restoreCommandLine(_ context: SettingsNodeContext) {
        guard let guid = (context as? PageContext)?.profileIdentifier else {
            return
        }
        let type = ProfileCommandType.of(context)
        guard type != .loginShell, type != .browser else {
            // The login shell has no command line, and a browser keeps it for when it's a
            // terminal again.
            return
        }
        let restored = cachedCommandLines[guid]?[type] ?? ""
        if (context.value(of: Self.commandLine) as? String) != restored {
            DLog("Restore the command line for \(type)")
            context.set(restored, for: Self.commandLine)
        }
    }

    /// The directory is evaluated before the session is fully set up, so these aren't known
    /// yet, nor are user variables. As in the classic window.
    static let directoryPathSource = iTermVariableHistory.pathSource(
        for: .session,
        excluding: [iTermVariableKeySessionTTY, iTermVariableKeySessionUsername,
                    iTermVariableKeySessionHostname, iTermVariableKeySessionName,
                    iTermVariableKeySessionJob, iTermVariableKeySessionProcessTitle,
                    iTermVariableKeySessionPath, iTermVariableKeySessionJobPid],
        allowUserVars: false)

    private func completeInterpolatedStrings(in view: NSView, for suggestions: iTermVariablesSuggestionContext) {
        completeInterpolatedStrings(in: view, pathSource: iTermVariableHistory.pathSource(for: suggestions))
    }

    private func completeInterpolatedStrings(in view: NSView, pathSource: @escaping (String) -> Set<String>) {
        guard let field = view as? NSTextField else {
            return
        }
        let delegate = iTermFunctionCallTextFieldDelegate(pathSource: pathSource,
                                                          passthrough: field.delegate,
                                                          functionsOnly: false)
        field.delegate = delegate
        fieldDelegates.append(delegate)
    }

    private static func profile(_ context: SettingsNodeContext) -> [AnyHashable: Any]? {
        guard let page = context as? PageContext, let guid = page.profileIdentifier else {
            return nil
        }
        return page.profileModel.bookmark(withGuid: guid)
    }

    /// The badge's font, size and margins, in the classic sheet.
    private static func editBadge(_ context: SettingsNodeContext) {
        guard let window = context.window, let profile = profile(context) else {
            return
        }
        let controller = iTermBadgeConfigurationWindowController(profile: profile)
        guard let sheet = controller.window else {
            return
        }
        window.beginSheet(sheet) { [weak context] _ in
            guard controller.ok, let context else {
                return
            }
            DLog("Store badge appearance")
            for (key, value) in controller.profileMutations {
                guard let key = key as? String else {
                    continue
                }
                context.set(value, for: SettingReference(scope: .profile, name: key))
            }
        }
    }

    /// Separate initial directories for new windows, tabs and panes, in the classic sheet.
    private static func editAdvancedDirectories(_ context: SettingsNodeContext) {
        guard let window = context.window, let profile = profile(context) else {
            return
        }
        let controller = AdvancedWorkingDirectoryWindowController()
        // Loaded before it's given the profile, which fills its controls.
        guard let sheet = controller.window else {
            return
        }
        controller.profile = profile
        window.beginSheet(sheet) { [weak context] _ in
            guard let context, let edited = controller.profile else {
                return
            }
            DLog("Store advanced working directories")
            for key in controller.allKeys {
                context.set(edited[key], for: SettingReference(scope: .profile, name: key))
            }
            sheet.close()
        }
    }
}

/// Why shell integration can't load automatically, or what it needs, under its checkbox.
final class ShellIntegrationReasonLabel: NSTextField, SettingsFormCustomView {
    init() {
        super.init(frame: .zero)
        isEditable = false
        isSelectable = false
        isBordered = false
        drawsBackground = false
        font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        textColor = .secondaryLabelColor
        lineBreakMode = .byWordWrapping
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        // Its row is shown only when there's a reason.
        stringValue = ShellIntegrationSupport.evaluate(in: context).reason ?? ""
    }
}
