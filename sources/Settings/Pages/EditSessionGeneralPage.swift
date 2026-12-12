//
//  EditSessionGeneralPage.swift
//  iTerm2
//
//  Edit Session's own General page (docs/settings-rewrite.md, DECIDED 2026-12-01): the session's
//  name, badge and titles, which profile it uses, and its hotkey. Not Profiles › General with
//  parts hidden: most of that doesn't apply to a running session.
//

import AppKit

final class EditSessionGeneralPage: SettingsPage {
    static let identifier = "session.general"
    /// The session name field's synthetic binding.
    static let sessionNameIdentifier = "session.name"
    static let title = LocalizedStringResource("Settings.Navigation.Session.General",
                                               defaultValue: "General",
                                               comment: "Title of General in the Edit Session window's sidebar, for the session's name, badge, titles and profile")
    static let scope = SettingReference.Scope.profile

    private static let name = SettingReference(ProfileKey<String>.name)
    private static let tmuxPaneTitle = SettingReference(ProfileKey<String>.tmuxPaneTitle)
    private static let allowTitleSetting = SettingReference(ProfileKey<Bool>.allowTitleSetting)
    private static let titleComponents = SettingReference(ProfileKey<Int>.titleComponents)

    /// Completion for the fields that take interpolated strings. Text fields hold their delegates
    /// weakly.
    private var fieldDelegates = [iTermFunctionCallTextFieldDelegate]()
    /// Whether a name typed here hasn't been finished (stored as a tmux pane's title and announced
    /// to the session) because editing hasn't ended.
    private var nameEditPending = false
    /// Typed names are saved at most this often: each save reloads every session and Settings
    /// page (kReloadAllProfiles). As in the classic panel.
    private let nameSaveRateLimit = iTermRateLimitedUpdate(name: "Edit Session name", minimumInterval: 0.75)
    /// The name typed and not yet saved, with where to save it.
    private var unsavedName: (name: String, context: SettingsNodeContext)?
    /// A tmux tab's title typed here, until the server renames the window: the tab's title is
    /// the window's name, which changes only when the server replies.
    private var typedTmuxTabTitle: (tabID: String, typed: String, windowNameBefore: String?)?

    init() {}

    deinit {
        nameSaveRateLimit.invalidate()
    }

    func define() -> [SettingsNode] {
        [
            .section([
                .row(LocalizedStringResource("Settings.EditSession.General.SessionName",
                                             defaultValue: "Session Name:",
                                             comment: "Label for the session's name in the Edit Session window"), [
                    .textField(synthetic: Self.sessionNameIdentifier, get: { [weak self] context in
                        self?.sessionName(context) ?? Self.sessionName(context)
                    }, set: { [weak self] context, value in
                        self?.setSessionName(value, context: context)
                    })
                        .onBuild { [weak self] view, context in
                            self?.completeInterpolatedStrings(in: view, for: .session)
                            (view as? SettingsFormTextField)?.willEndEditing = { [weak self, weak context] in
                                // Only after typing: tabbing through a tmux session's name would
                                // otherwise store the profile's name as the pane's title.
                                guard let self, let context, self.nameEditPending else {
                                    return
                                }
                                self.finishNameEdit(context: context)
                            }
                        }
                        .onChange { [weak self] _ in
                            self?.nameEditPending = true
                        }
                        .edits([Self.name, Self.tmuxPaneTitle]),
                    .custom(id: "session.nameLock", edits: [Self.allowTitleSetting]) { _ in
                        SessionNameLockButton()
                    }
                    .visible(when: .profileType(.terminal)),
                ]),
                .terminalOnly([
                    .row(LocalizedStringResource("Settings.EditSession.General.Badge",
                                                 defaultValue: "Badge:",
                                                 comment: "Label for the session's badge (large text shown in the corner of the session) in the Edit Session window"),
                         .textField(.badgeText,
                                    placeholder: LocalizedStringResource("Settings.EditSession.General.BadgePlaceholder",
                                                                         defaultValue: "Enter Badge Text",
                                                                         comment: "Placeholder in the empty badge field in the Edit Session window"))
                            .onBuild { [weak self] view, _ in
                                self?.completeInterpolatedStrings(in: view, for: .session)
                            }),
                ]),
                .row(LocalizedStringResource("Settings.EditSession.General.Subtitle",
                                             defaultValue: "Subtitle:",
                                             comment: "Label for the session's subtitle, a second line of text in its tab, in the Edit Session window"), [
                    .textField(.subtitle,
                               placeholder: LocalizedStringResource("Settings.EditSession.General.SubtitlePlaceholder",
                                                                    defaultValue: "Interpolated string",
                                                                    comment: "Placeholder in the empty subtitle field in the Edit Session window. An interpolated string may include variables and function calls."))
                        .toolTip(LocalizedStringResource("Settings.EditSession.General.SubtitleToolTip",
                                                         defaultValue: "In the Minimal theme, tabs can show a subtitle as a second line of text.",
                                                         comment: "Tool tip of the subtitle field in the Edit Session window"))
                        .visible(when: Self.subtitlesAllowed)
                        .onBuild { [weak self] view, _ in
                            self?.completeInterpolatedStrings(in: view, for: .session)
                        },
                    .custom(id: "session.tallTabBarRequest") { _ in
                        TallTabBarRequest()
                    }
                    .visible(when: !Self.subtitlesAllowed),
                ]),
                .row(LocalizedStringResource("Settings.EditSession.General.SessionTitle",
                                             defaultValue: "Session Title:",
                                             comment: "Label for what the session's title is made of, in the Edit Session window"),
                     .custom(id: "session.titleComponents",
                             edits: [Self.titleComponents, SettingReference(ProfileKey<[Any]>.titleFunction)]) { _ in
                         TitleComponentsPopUpButton()
                     }
                     .searchKeywords(ProfilesGeneralPage.titleComponentsSearchKeywords)),
                .row(LocalizedStringResource("Settings.EditSession.General.TabTitle",
                                             defaultValue: "Tab Title:",
                                             comment: "Label for the session's tab's title in the Edit Session window"),
                     .textField(synthetic: "session.tabTitle",
                                placeholder: LocalizedStringResource("Settings.EditSession.General.TabTitlePlaceholder",
                                                                     defaultValue: "Interpolated string. If empty, use session title.",
                                                                     comment: "Placeholder in the empty tab title field in the Edit Session window. An interpolated string may include variables and function calls."),
                                get: { [weak self] in self?.tabTitle($0) ?? "" },
                                set: { [weak self] in self?.setTabTitle($0, $1) })
                        .onBuild { [weak self] view, _ in
                            self?.completeInterpolatedStrings(in: view, for: .tab)
                        }),
                .row(LocalizedStringResource("Settings.EditSession.General.WindowTitle",
                                             defaultValue: "Window Title:",
                                             comment: "Label for the session's window's title in the Edit Session window"),
                     .textField(synthetic: "session.windowTitle",
                                placeholder: LocalizedStringResource("Settings.EditSession.General.WindowTitlePlaceholder",
                                                                     defaultValue: "Interpolated string. If empty, use tab title.",
                                                                     comment: "Placeholder in the empty window title field in the Edit Session window. An interpolated string may include variables and function calls."),
                                get: Self.windowTitle, set: Self.setWindowTitle)
                        .onBuild { [weak self] view, _ in
                            self?.completeInterpolatedStrings(in: view, for: .window)
                        }),
            ]),
            .section(LocalizedStringResource("Settings.EditSession.General.Profile",
                                             defaultValue: "Profile",
                                             comment: "Heading in the Edit Session window above a list of profiles, to choose the one the session uses"), [
                .custom(id: "session.profile",
                        edits: [SettingReference(ProfileKey<String>.customCommand)]) { _ in
                    EditSessionProfileChooser()
                },
                .terminalOnly([
                    .checkbox(LocalizedStringResource("Settings.EditSession.General.PreventAutomaticProfileSwitching",
                                                      defaultValue: "Prevent Automatic Profile Switching from changing this session’s profile",
                                                      comment: "Checkbox in the Edit Session window. Automatic Profile Switching is a feature that changes a session's profile by rules (host, user, directory)."),
                              .preventAutomaticProfileSwitching),
                ]),
            ]),
            .section([
                .row(LocalizedStringResource("Settings.EditSession.General.Hotkey",
                                             defaultValue: "Jump to this session by pressing a global hotkey:",
                                             comment: "Label for a field recording a keystroke that brings this session to the front from anywhere, in the Edit Session window"),
                     .custom(id: "session.hotkey",
                             edits: [SettingReference(ProfileKey<[String: Any]>.sessionHotkey)]) { _ in
                         SessionHotkeyField()
                     }),
            ]),
        ]
    }

    /// Leaving the page or closing the window with the name being edited finishes the edit, as
    /// ending editing does (the classic panel did this when its window closed).
    func commitPendingEdits(context: PageContext) {
        if nameEditPending {
            finishNameEdit(context: context)
        }
    }

    /// With the name stored as it was typed (KEY_NAME), not the field's text, which may not be
    /// current once editing has ended elsewhere.
    private func finishNameEdit(context: SettingsNodeContext) {
        nameEditPending = false
        saveTypedName()
        Self.sessionNameDidEndEditing((context.value(of: Self.name) as? String) ?? "", context: context)
    }

    /// Tabs show subtitles only with a tall enough tab bar.
    /// Whether tabs can show a subtitle (Profiles › General shows the same rule).
    static let subtitlesAllowed = SettingsCondition.custom(
        name: "subtitles allowed",
        // Enable Tall Tab Bar posts refreshTerminal; changing the height in Advanced posts the
        // other.
        changes: [.refreshTerminal, NSNotification.Name(iTermAdvancedSettingsDidChange)],
        reads: [SettingReference(GlobalKey<Int>.tabStyleWithAutomaticOption)]) { context in
            let style = SettingsValueConversion.convert(
                context.value(of: SettingReference(GlobalKey<Int>.tabStyleWithAutomaticOption)), to: Int.self) ?? 0
            return SubtitleSupport.subtitlesAllowed(tabStyle: style)
        }

    private func completeInterpolatedStrings(in view: NSView, for suggestions: iTermVariablesSuggestionContext) {
        guard let field = view as? NSTextField else {
            return
        }
        let delegate = iTermFunctionCallTextFieldDelegate(pathSource: iTermVariableHistory.pathSource(for: suggestions),
                                                          passthrough: field.delegate,
                                                          functionsOnly: false)
        field.delegate = delegate
        fieldDelegates.append(delegate)
    }

    private static func session(_ context: SettingsNodeContext) -> (iTermVariableScope & iTermSessionScope)? {
        (context as? PageContext)?.editedSession?.scope
    }

    // MARK: Session name

    /// A tmux session's name is its pane's title, which the server keeps.
    private static func sessionName(_ context: SettingsNodeContext) -> String {
        let name = context.value(of: name) as? String
        if let paneTitle = context.value(of: tmuxPaneTitle) as? String {
            return TmuxTitleFormat.editableFormat(serverTitle: paneTitle, currentFormat: name)
        }
        return name ?? ""
    }

    /// With a name typed and not yet saved, that name, so a refresh in the meantime agrees with
    /// what's typed.
    private func sessionName(_ context: SettingsNodeContext) -> String {
        if context.value(of: Self.tmuxPaneTitle) is String {
            return Self.sessionName(context)
        }
        return unsavedName?.name ?? Self.sessionName(context)
    }

    /// As it's typed, but at most every so often (nameSaveRateLimit), and when editing ends. A
    /// tmux pane's title is set only when editing ends, so the server isn't sent every keystroke.
    private func setSessionName(_ value: String, context: SettingsNodeContext) {
        unsavedName = (value, context)
        nameSaveRateLimit.performRateLimitedBlock { [weak self] in
            self?.saveTypedName()
        }
    }

    private func saveTypedName() {
        guard let (name, context) = unsavedName else {
            return
        }
        unsavedName = nil
        context.set(name, for: Self.name)
        Self.sessionNameDidChange(context)
    }

    private static func sessionNameDidChange(_ context: SettingsNodeContext) {
        // Unless a custom title function is in use, the name is shown in the title.
        let components = UInt(SettingsValueConversion.convert(context.value(of: titleComponents), to: Int.self) ?? 0)
        let updated = TitleComponentsMenu.componentsShowingSessionName(components)
        if updated != components {
            context.set(Int(updated), for: titleComponents)
        }
        // Renaming locks the name, if the user asked for that.
        let allowed = SettingsValueConversion.convert(context.value(of: allowTitleSetting), to: Bool.self) ?? true
        if allowed && iTermAdvancedSettingsModel.autoLockSessionNameOnEdit() {
            context.set(false, for: allowTitleSetting)
        }
    }

    private static func sessionNameDidEndEditing(_ value: String, context: SettingsNodeContext) {
        if context.value(of: tmuxPaneTitle) is String {
            // The pane's title is literal, so leave out the marker that keeps it from calling
            // functions.
            let title: String = iTermExpressionParser.interpolatedString(byRemovingNoFunctionCallsMarker: value)
            context.set(title, for: tmuxPaneTitle)
        } else {
            context.set(value, for: name)
        }
        // The session updates its name from the profile.
        NotificationCenter.default.post(name: NSNotification.Name(kProfileSessionNameDidEndEditing),
                                        object: (context as? PageContext)?.profileIdentifier)
    }

    // MARK: Tab and window titles

    /// Not in the profile: the session's tab's and window's own. A tmux window's name is its tab's
    /// title.
    private func tabTitle(_ context: SettingsNodeContext) -> String {
        guard let tab = Self.session(context)?.tab else {
            return ""
        }
        if let typed = typedTmuxTabTitle, typed.tabID == tab.tabID, typed.windowNameBefore == tab.tmuxWindowName {
            // The server hasn't renamed the window yet.
            return typed.typed
        }
        typedTmuxTabTitle = nil
        if let windowName = tab.tmuxWindowName {
            return TmuxTitleFormat.editableFormat(serverTitle: windowName,
                                                  currentFormat: tab.tabTitleOverrideFormat)
        }
        return tab.tabTitleOverrideFormat ?? ""
    }

    private func setTabTitle(_ context: SettingsNodeContext, _ value: String) {
        guard let tab = Self.session(context)?.tab, let tabID = tab.tabID else {
            DLog("No tab to title")
            return
        }
        if let windowName = tab.tmuxWindowName {
            typedTmuxTabTitle = (tabID: tabID, typed: value,
                                 windowNameBefore: typedTmuxTabTitle?.tabID == tabID ? typedTmuxTabTitle?.windowNameBefore : windowName)
        }
        // Rather than setting the variable, since tmux needs special handling.
        iTermCallMethodByIdentifier(tabID, "iterm2.set_title", ["title": value]) { _, error in
            if let error {
                DLog("Setting the tab's title failed: \(error)")
            }
        }
    }

    private static func windowTitle(_ context: SettingsNodeContext) -> String {
        session(context)?.tab?.window?.windowTitleOverrideFormat ?? ""
    }

    private static func setWindowTitle(_ context: SettingsNodeContext, _ value: String) {
        session(context)?.tab?.window?.windowTitleOverrideFormat = value.isEmpty ? nil : value
    }
}
