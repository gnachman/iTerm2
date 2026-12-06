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

/// Whether the AI plugin is installed and working, checked when a page that cares is shown and,
/// while there's a problem, every ten seconds after that, as the classic window does.
final class AIPluginStatus {
    static let shared = AIPluginStatus()
    static let didChange = Notification.Name("iTermSettingsAIPluginStatusDidChange")

    /// The plugin's problem, if it has one; nil if it works or hasn't been checked yet.
    private(set) var problem: String?
    private(set) var checked = false
    private(set) var checking = false
    var isOK: Bool { checked && problem == nil }
    /// Pages showing the status.
    private var watchers = 0
    private var retry: DispatchWorkItem?

    func startWatching() {
        watchers += 1
        if watchers == 1 {
            validate()
        }
    }

    func stopWatching() {
        watchers = max(0, watchers - 1)
        if watchers == 0 {
            retry?.cancel()
            retry = nil
        }
    }

    /// Checks again now (the ↻ button, or after installing).
    func validate() {
        DLog("Validate the AI plugin")
        retry?.cancel()
        retry = nil
        checking = true
        NotificationCenter.default.post(name: Self.didChange, object: nil)
        iTermAITermGatekeeper.validatePlugin { [weak self] problem in
            DispatchQueue.main.async {
                self?.didValidate(problem: problem)
            }
        }
    }

    private func didValidate(problem: String?) {
        DLog("AI plugin problem: \(problem ?? "none")")
        self.problem = problem
        checked = true
        checking = false
        NotificationCenter.default.post(name: Self.didChange, object: nil)
        guard problem != nil, watchers > 0 else {
            return
        }
        let item = DispatchWorkItem { [weak self] in
            self?.validate()
        }
        retry = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: item)
    }

    /// AI may be used: the plugin works and AI is enabled and allowed.
    static let aiAllowed: SettingsStateID = {
        let id = SettingsStateID("general.ai.allowed")
        SettingsStateRegistry.shared.register(SettingsStateSource(id: id, read: {
            AIPluginStatus.shared.isOK && iTermAITermGatekeeper.allowed
        }, changes: [didChange]))
        return id
    }()
}

/// General › AI › Prompts: the prompts iTerm2 gives the AI, one at a time.
final class AIPromptsPage: SettingsPage {
    static let identifier = "general.ai.prompts"
    static let title = LocalizedStringResource("Settings.Navigation.General.AI.Prompts",
                                               defaultValue: "Prompts",
                                               comment: "Title of General › AI › Prompts in the Settings sidebar")
    static let scope = SettingReference.Scope.global

    init() {}

    func pageWillAppear(context: PageContext) {
        AIPluginStatus.shared.startWatching()
    }

    func pageWillDisappear(context: PageContext) {
        AIPluginStatus.shared.stopWatching()
    }

    func commitPendingEdits(context: PageContext) {
        editor?.commit()
    }

    private weak var editor: AIPromptEditor?

    func define() -> [SettingsNode] {
        [
            .section([
                .custom(id: "general.ai.prompts.editor",
                        edits: AIPromptEditor.prompts.map { SettingReference(scope: .global, name: $0.key) }) { [weak self] _ in
                    let editor = AIPromptEditor()
                    self?.editor = editor
                    return editor
                }
                .enabled(when: .state(AIPluginStatus.aiAllowed))
                .fillsHeight(minimum: 240),
                .label(LocalizedStringResource("Settings.AI.Prompts.TokenCost",
                                               defaultValue: "Your AI provider may charge for each token used.",
                                               comment: "Note that AI prompts cost money per token")),
            ]),
        ]
    }
}

/// The prompt chosen from a menu, in a text view, with Reset, help, and a warning when it lacks
/// the variable it must contain.
final class AIPromptEditor: NSView, SettingsFormCustomView, NSTextViewDelegate {
    struct Prompt {
        var tag: iTermAIPrompt
        var key: String
        var title: String
        /// A variable the prompt must contain, and what it stands for.
        var variable: (name: String, explanation: String)?
        /// A separator goes before it in the menu.
        var startsGroup: Bool
    }

    static let prompts: [Prompt] = [
        Prompt(tag: .engageAI, key: kPreferenceKeyAIPrompt,
               title: String(localized: "Settings.AI.Prompts.EngageAI", defaultValue: "Edit › Engage Artificial Intelligence", comment: "AI prompt: the one for the Engage Artificial Intelligence menu item"),
               variable: (iTermAIPromptVariablePrompt,
                          String(localized: "GeneralPrefs.PromptEngageExplanation", defaultValue: "The query you enter will replace it when speaking to the AI. For example: “Write a unix command to \\(ai.prompt).”", comment: "Explanation of the ai.prompt variable in the AI prompt editor")),
               startsGroup: false),
        Prompt(tag: .aiChat, key: kPreferenceKeyAIPromptAIChat,
               title: String(localized: "Settings.AI.Prompts.Chat", defaultValue: "AI Chat (no function calling)", comment: "AI prompt: AI chat without functions"),
               variable: nil, startsGroup: true),
        Prompt(tag: .aiChatReadOnlyTerminal, key: kPreferenceKeyAIPromptAIChatReadOnlyTerminal,
               title: String(localized: "Settings.AI.Prompts.ChatReadOnly", defaultValue: "AI Chat + Read-Only Terminal Access", comment: "AI prompt: AI chat that can read the terminal"),
               variable: nil, startsGroup: true),
        Prompt(tag: .aiChatReadWriteTerminal, key: kPreferenceKeyAIPromptAIChatReadWriteTerminal,
               title: String(localized: "Settings.AI.Prompts.ChatFull", defaultValue: "AI Chat + Full Terminal Access", comment: "AI prompt: AI chat that can use the terminal"),
               variable: nil, startsGroup: false),
        Prompt(tag: .aiChatBrowser, key: kPreferenceKeyAIPromptAIChatBrowser,
               title: String(localized: "Settings.AI.Prompts.ChatBrowser", defaultValue: "AI Chat + Browser Access", comment: "AI prompt: AI chat that can use the browser"),
               variable: nil, startsGroup: true),
        Prompt(tag: .aiChatReadOnlyTerminalBrowser, key: kPreferenceKeyAIPromptAIChatReadOnlyTerminalBrowser,
               title: String(localized: "Settings.AI.Prompts.ChatReadOnlyBrowser", defaultValue: "AI Chat + Read-Only Terminal + Browser Access", comment: "AI prompt: AI chat that can read the terminal and use the browser"),
               variable: nil, startsGroup: true),
        Prompt(tag: .aiChatReadWriteTerminalBrowser, key: kPreferenceKeyAIPromptAIChatReadWriteTerminalBrowser,
               title: String(localized: "Settings.AI.Prompts.ChatFullBrowser", defaultValue: "AI Chat + Full Terminal + Browser Access", comment: "AI prompt: AI chat that can use the terminal and the browser"),
               variable: nil, startsGroup: false),
        Prompt(tag: .aiChatOrchestration, key: kPreferenceKeyAIPromptAIChatOrchestration,
               title: String(localized: "Settings.AI.Prompts.ChatOrchestration", defaultValue: "AI Chat + Orchestration", comment: "AI prompt: AI chat that orchestrates other chats"),
               variable: nil, startsGroup: true),
        Prompt(tag: .codeReviewSystem, key: kPreferenceKeyAIPromptCodeReviewSystem,
               title: String(localized: "Settings.AI.Prompts.CodeReview", defaultValue: "Code Review System Prompt", comment: "AI prompt: the system prompt for code review"),
               variable: nil, startsGroup: true),
        Prompt(tag: .chatIcon, key: kPreferenceKeyAIPromptChatIcon,
               title: String(localized: "Settings.AI.Prompts.ChatIcon", defaultValue: "Chat List Icon", comment: "AI prompt: the one that picks an icon for a chat in the chat list"),
               variable: (iTermAIPromptVariableSubject,
                          String(localized: "GeneralPrefs.PromptChatIconExplanation", defaultValue: "The chat’s title will replace it when speaking to the AI.", comment: "Explanation of the ai.subject variable in the chat-icon prompt editor")),
               startsGroup: true),
    ]

    let selector = NSPopUpButton(frame: .zero, pullsDown: false)
    let textView = NSTextView()
    private let scrollView = NSScrollView()
    let warning = NSTextField(labelWithString: "⚠️")
    let reset = NSButton()
    private let help = NSButton()
    /// The text view's text hasn't been stored yet.
    private var dirty = false

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        selector.translatesAutoresizingMaskIntoConstraints = false
        for prompt in Self.prompts {
            if prompt.startsGroup {
                selector.menu?.addItem(.separator())
            }
            selector.addItem(withTitle: prompt.title)
            selector.lastItem?.tag = Int(prompt.tag.rawValue)
        }
        selector.target = self
        selector.action = #selector(selectedPromptDidChange(_:))
        selector.setAccessibilityLabel(String(localized: "Settings.AI.Prompts.SelectorName",
                                              defaultValue: "Prompt to edit",
                                              comment: "VoiceOver name of the menu choosing which AI prompt to edit"))
        warning.translatesAutoresizingMaskIntoConstraints = false
        reset.translatesAutoresizingMaskIntoConstraints = false
        reset.bezelStyle = .rounded
        reset.title = String(localized: "Settings.AI.Prompts.Reset",
                             defaultValue: "Reset",
                             comment: "Button that puts the AI prompt shown back to its default")
        reset.target = self
        reset.action = #selector(resetPrompt(_:))
        help.translatesAutoresizingMaskIntoConstraints = false
        help.bezelStyle = .helpButton
        help.title = ""
        help.target = self
        help.action = #selector(showHelp(_:))
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.font = .systemFont(ofSize: NSFont.systemFontSize)
        textView.delegate = self
        textView.setAccessibilityLabel(String(localized: "Settings.AI.Prompts.TextName",
                                              defaultValue: "Prompt",
                                              comment: "VoiceOver name of the text of the AI prompt being edited"))
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.borderType = .bezelBorder
        scrollView.hasVerticalScroller = true
        scrollView.documentView = textView
        let top = NSStackView(views: [selector, warning, NSView(), reset, help])
        top.orientation = .horizontal
        top.spacing = 8
        top.translatesAutoresizingMaskIntoConstraints = false
        addSubview(top)
        addSubview(scrollView)
        NSLayoutConstraint.activate([
            top.leadingAnchor.constraint(equalTo: leadingAnchor),
            top.trailingAnchor.constraint(equalTo: trailingAnchor),
            top.topAnchor.constraint(equalTo: topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 8),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        showSelectedPrompt()
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    private var selected: Prompt {
        Self.prompts.first { Int($0.tag.rawValue) == selector.selectedTag() } ?? Self.prompts[0]
    }

    private func stored(_ prompt: Prompt) -> String {
        iTermPreferences.string(forKey: prompt.key) ?? ""
    }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        selector.isEnabled = true
        textView.isEditable = enabled
        reset.isEnabled = enabled
        // Changed elsewhere; not while it's being typed in.
        if !dirty, window?.firstResponder !== textView, textView.string != stored(selected) {
            showSelectedPrompt()
        }
        updateWarning()
    }

    private func showSelectedPrompt() {
        textView.string = stored(selected)
        dirty = false
        updateWarning()
    }

    /// The prompt must contain its variable, as \(ai.name).
    private func updateWarning() {
        guard let variable = selected.variable else {
            warning.isHidden = true
            warning.toolTip = nil
            return
        }
        let required = "\\(ai.\(variable.name))"
        let missing = !textView.string.contains(required)
        warning.isHidden = !missing
        warning.toolTip = missing
            ? String(format: String(localized: "GeneralPrefs.PromptMustContain",
                                    defaultValue: "The prompt must contain the substring %1$@. %2$@",
                                    comment: "Tooltip warning that a prompt is missing a required variable; first %@ is the variable, second is an explanation"),
                     required, variable.explanation)
            : nil
        warning.setAccessibilityLabel(warning.toolTip)
    }

    /// Stores what's typed.
    func commit() {
        guard dirty else {
            return
        }
        dirty = false
        DLog("Store the AI prompt for \(selected.key)")
        iTermPreferences.setWithoutSideEffectsObject(textView.string, forKey: selected.key)
    }

    func textDidChange(_ notification: Notification) {
        dirty = true
        commit()
        updateWarning()
    }

    @objc private func selectedPromptDidChange(_ sender: Any?) {
        showSelectedPrompt()
    }

    @objc private func resetPrompt(_ sender: Any?) {
        let key = selected.key
        let defaultValue = iTermPreferences.defaultObject(forKey: key) as? String ?? ""
        iTermPreferences.setObject(defaultValue, forKey: key)
        showSelectedPrompt()
    }

    @objc private func showHelp(_ sender: NSButton) {
        guard let path = Bundle(for: Self.self).path(forResource: "ai-prompt-help", ofType: "md"),
              let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            return
        }
        sender.it_showInformativeMessage(withMarkdown: text)
    }
}
