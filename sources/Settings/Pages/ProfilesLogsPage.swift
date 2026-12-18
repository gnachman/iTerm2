//
//  ProfilesLogsPage.swift
//  iTerm2
//
//  Settings › Profiles › Logs, in the new Settings window: logging and archiving. (The classic
//  window has these in its Session pane.) Edit Session can't change them: they only matter when
//  a session starts.
//

import AppKit

final class ProfilesLogsPage: SettingsPage {
    static let identifier = "profiles.logs"
    static let title = LocalizedStringResource("Settings.Navigation.Profiles.Logs",
                                               defaultValue: "Logs",
                                               comment: "Title of Profiles › Logs (session logging and archiving) in the Settings sidebar")
    static let scope = SettingReference.Scope.profile

    /// Completion for the log filename. Text fields hold their delegates weakly.
    private var fieldDelegates = [iTermFunctionCallTextFieldDelegate]()

    init() {}

    /// The variables a log's filename can use: those a session has when its log starts, as the
    /// classic window offers.
    static let logFilenameVariables: [String] = [
        iTermVariableKeySessionAutoLogID,
        iTermVariableKeySessionBadge,
        iTermVariableKeySessionColumns,
        iTermVariableKeySessionCreationTimeString,
        iTermVariableKeySessionID,
        iTermVariableKeySessionProfileName,
        iTermVariableKeySessionRows,
        iTermVariableKeySessionTermID,
    ] + [
        iTermVariableKeyApplicationEffectiveTheme,
        iTermVariableKeyApplicationLocalhostName,
        iTermVariableKeyApplicationPID,
        iTermVariableKeyApplicationBundlePath,
        iTermVariableKeyApplicationWorkingSessionCount,
        iTermVariableKeyApplicationWaitingSessionCount,
    ].map { "\(iTermVariableKeyGlobalScopeName).\($0)" }

    private func completeLogFilenameVariables(in view: NSView) {
        guard let field = view as? NSTextField else {
            return
        }
        let delegate = iTermFunctionCallTextFieldDelegate(pathSource: { prefix in
                                                              Set(Self.logFilenameVariables.filter { $0.hasPrefix(prefix) })
                                                          },
                                                          passthrough: field.delegate,
                                                          functionsOnly: false)
        field.delegate = delegate
        fieldDelegates.append(delegate)
    }

    func define() -> [SettingsNode] {
        [logging, archiving]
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
                         ])
                         .searchKeywords([
                             LocalizedStringResource("Settings.Search.Session.LogPlainText", defaultValue: "Log plain text, ignoring control sequences", comment: "One of the choices for “Log format” (Settings › Profiles › Logs), so that Settings search finds the setting by it. Not shown."),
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
                                                                         comment: "Placeholder of the log filename, which can include variables"))
                            .onBuild { [weak self] view, _ in
                                self?.completeLogFilenameVariables(in: view)
                            }),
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
}
