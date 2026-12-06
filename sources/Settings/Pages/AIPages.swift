//
//  AIPages.swift
//  iTerm2SharedARC
//
//  The new Settings window's pages under General › AI.
//

import AppKit

/// General › AI › Features: what new AI chats may do by default, and AI command suggestions.
final class AIFeaturesPage: SettingsPage {
    static let identifier = "general.ai.features"
    static let title = LocalizedStringResource("Settings.Navigation.General.AI.Features",
                                               defaultValue: "Features",
                                               comment: "Title of General › AI › Features in the Settings sidebar")
    static let scope = SettingReference.Scope.global

    init() {}

    /// A permission's choices, as stored.
    private static func permissionItems(allowLabel: LocalizedStringResource) -> [SettingsPopupItem] {
        [
            .item(LocalizedStringResource("Settings.AI.Features.AskEachTime",
                                          defaultValue: "Ask Each Time",
                                          comment: "AI chat permission: ask before each use"), tag: 0),
            .item(allowLabel, tag: 1),
            .item(LocalizedStringResource("Settings.AI.Features.NeverAllow",
                                          defaultValue: "Never Allow",
                                          comment: "AI chat permission: never allowed"), tag: 2),
        ]
    }

    private static let allowWithoutAsking = LocalizedStringResource("Settings.AI.Features.AllowWithoutAsking",
                                                                    defaultValue: "Allow Without Asking",
                                                                    comment: "AI chat permission: allowed without asking")

    func define() -> [SettingsNode] {
        let permissions: [(GlobalKey<Int>, LocalizedStringResource)] = [
            (.aiPermissionRunCommands, LocalizedStringResource("Settings.AI.Features.RunCommands",
                                                               defaultValue: "Run Commands:",
                                                               comment: "Label of whether AI chats may run commands")),
            (.aiPermissionTypeForYou, LocalizedStringResource("Settings.AI.Features.ControlTerminal",
                                                              defaultValue: "Control Terminal:",
                                                              comment: "Label of whether AI chats may type in the terminal")),
            (.aiPermissionViewHistory, LocalizedStringResource("Settings.AI.Features.ViewContents",
                                                               defaultValue: "View Contents:",
                                                               comment: "Label of whether AI chats may see the terminal's contents")),
            (.aiPermissionViewManpages, LocalizedStringResource("Settings.AI.Features.ViewManpages",
                                                                defaultValue: "View Manpages:",
                                                                comment: "Label of whether AI chats may read manual pages")),
            (.aiPermissionWriteToClipboard, LocalizedStringResource("Settings.AI.Features.WriteToClipboard",
                                                                    defaultValue: "Write to Clipboard:",
                                                                    comment: "Label of whether AI chats may copy to the clipboard")),
            (.aiPermissionWriteToFilesystem, LocalizedStringResource("Settings.AI.Features.WriteToFilesystem",
                                                                     defaultValue: "Write to Filesystem:",
                                                                     comment: "Label of whether AI chats may write files")),
            (.aiPermissionActInWebBrowser, LocalizedStringResource("Settings.AI.Features.ActInWebBrowser",
                                                                   defaultValue: "Act in Web Browser:",
                                                                   comment: "Label of whether AI chats may use the web browser")),
        ]
        return [
            .section(LocalizedStringResource("Settings.AI.Features.ChatPermissions",
                                             defaultValue: "Chat Permissions",
                                             comment: "Header of the default permissions of new AI chats"), [
                .label(LocalizedStringResource("Settings.AI.Features.ChatPermissionsNote",
                                               defaultValue: "These settings define the default permissions for new chats.",
                                               comment: "Explains the AI chat permissions")),
                .row(LocalizedStringResource("Settings.AI.Features.CheckTerminalState",
                                             defaultValue: "Check Terminal State:",
                                             comment: "Label of whether AI chats may check the terminal's state"),
                     .popup(.aiPermissionCheckTerminalState,
                            Self.permissionItems(allowLabel: LocalizedStringResource("Settings.AI.Features.ProvideAutomatically",
                                                                                     defaultValue: "Provide Automatically",
                                                                                     comment: "AI chat permission for checking the terminal's state: provided without asking")))),
            ] + permissions.map { key, label in
                .row(label, .popup(key, Self.permissionItems(allowLabel: Self.allowWithoutAsking)))
            }),
            .section(LocalizedStringResource("Settings.AI.Features.AICompletion",
                                             defaultValue: "AI Completion",
                                             comment: "Header of the AI command suggestion setting"), [
                // Kept in secure user defaults, as the classic window keeps it.
                .checkbox(LocalizedStringResource("Settings.AI.Features.OfferSuggestions",
                                                  defaultValue: "Offer AI command suggestion in Composer & Auto Composer",
                                                  comment: "Checkbox: the AI suggests commands as you type in the Composer"),
                          synthetic: "AICompletion",
                          get: { _ in iTermSecureUserDefaults.instance.aiCompletionsEnabled },
                          set: { _, on in
                              let defaults = iTermSecureUserDefaults.instance
                              if on == defaults.defaultValue_aiCompletionsEnabled {
                                  defaults.resetAICompletionsEnabled()
                              } else {
                                  defaults.aiCompletionsEnabled = on
                              }
                          }),
                .label(LocalizedStringResource("Settings.AI.Features.OfferSuggestionsNote",
                                               defaultValue: "When enabled, everything you type in the Composer will be shared with your AI provider.",
                                               comment: "Warning that AI command suggestions share what's typed in the Composer")),
            ]),
        ]
    }
}
