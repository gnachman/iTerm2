//
//  AIPages.swift
//  iTerm2SharedARC
//
//  The new Settings window's pages under General › AI.
//

import AppKit

/// General › AI › Features: what new AI chats may do by default, and AI command suggestions.
final class AIFeaturesPage: SettingsPage {
    static let identifier = "ai.features"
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
                          })
                    .reads(changes: [iTermSecureUserDefaults.didChange]),
                .label(LocalizedStringResource("Settings.AI.Features.OfferSuggestionsNote",
                                               defaultValue: "When enabled, everything you type in the Composer will be shared with your AI provider.",
                                               comment: "Warning that AI command suggestions share what's typed in the Composer"))
                    .attachedToPreviousRow(),
            ]),
        ]
    }
}

/// Whether the AI plugin is installed and working, checked when a page that cares is shown and,
/// while there's a problem, every ten seconds after that, as the classic window does.
final class AIPluginStatus {
    static let shared = AIPluginStatus()
    static let didChange = AISettingsActions.availabilityDidChange

    /// The plugin's problem, if it has one; nil if it works or hasn't been checked yet.
    private(set) var problem: String?
    private(set) var checked = false
    private(set) var checking = false
    var isOK: Bool { checked && problem == nil }
    /// Pages showing the status.
    private var watchers = 0
    private var retry: DispatchWorkItem?
    private let validatePlugin: (@escaping (String?) -> Void) -> Void
    private let isAllowed: () -> Bool
    /// Whether an administrator allowed generative AI when the plugin was last checked: the
    /// check says the plugin isn't allowed when they haven't.
    private var checkedWhileAllowed: Bool?
    private var advancedSettingsObserver: NSObjectProtocol?

    init(validatePlugin: @escaping (@escaping (String?) -> Void) -> Void = iTermAITermGatekeeper.validatePlugin,
         isAllowed: @escaping () -> Bool = { iTermAdvancedSettingsModel.generativeAIAllowed() }) {
        self.validatePlugin = validatePlugin
        self.isAllowed = isAllowed
    }

    func startWatching() {
        watchers += 1
        if watchers == 1 {
            // The advanced setting can change while a page shows the status. It's posted on
            // whatever thread changed it.
            advancedSettingsObserver = NotificationCenter.default.addObserver(
                forName: NSNotification.Name(iTermAdvancedSettingsDidChange), object: nil, queue: .main) { [weak self] _ in
                    self?.advancedSettingsDidChange()
                }
            validate()
        }
    }

    func stopWatching() {
        watchers = max(0, watchers - 1)
        if watchers == 0 {
            retry?.cancel()
            retry = nil
            if let advancedSettingsObserver {
                NotificationCenter.default.removeObserver(advancedSettingsObserver)
            }
            advancedSettingsObserver = nil
        }
    }

    private func advancedSettingsDidChange() {
        guard isAllowed() != checkedWhileAllowed else {
            return
        }
        DLog("Generative AI is now \(isAllowed() ? "allowed" : "not allowed"); check the plugin again")
        validate()
    }

    /// Checks again now (the ↻ button, or after installing).
    func validate() {
        DLog("Validate the AI plugin")
        retry?.cancel()
        retry = nil
        checking = true
        checkedWhileAllowed = isAllowed()
        NotificationCenter.default.post(name: Self.didChange, object: nil)
        validatePlugin { [weak self] problem in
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
    static let identifier = "ai.prompts"
    /// A list, which is better wider.
    static let prefersWideWindow = true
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
                .searchKeywords([
                    LocalizedStringResource("Settings.Search.AI.EngageMenuItem", defaultValue: "Edit > Engage Artificial Intelligence", comment: "A menu item that uses the AI prompts (Settings › AI › Prompts), so that Settings search finds them by it. Translate “Edit” and “Engage Artificial Intelligence” as the Edit menu and that item are named. Not shown."),
                ])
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

/// General › AI › General: the AI plugin, consent, the default model for new chats, model
/// updates, the timeout, safety checks and API keys.
final class AIGeneralPage: SettingsPage {
    static let identifier = "ai.general"
    static let title = LocalizedStringResource("Settings.Navigation.General.AI.General",
                                               defaultValue: "General",
                                               comment: "Title of General › AI › General in the Settings sidebar")
    static let scope = SettingReference.Scope.global

    /// Generative AI isn't turned off by an administrator (an advanced setting).
    static let generativeAIAllowed: SettingsStateID = {
        let id = SettingsStateID("general.ai.generativeAIAllowed")
        SettingsStateRegistry.shared.register(SettingsStateSource(id: id, read: {
            iTermAdvancedSettingsModel.generativeAIAllowed()
        }, changes: [NSNotification.Name(iTermAdvancedSettingsDidChange)]))
        return id
    }()

    /// The built-in Ollama vendor is the default, so its Regular and Budget model menus show in
    /// place of the API key hint.
    static let ollamaIsDefault: SettingsStateID = {
        let id = SettingsStateID("general.ai.ollamaIsDefault")
        SettingsStateRegistry.shared.register(SettingsStateSource(id: id, read: {
            AIModelSettings.shared.defaultIsOllamaVendor
        }, changes: [AIModelSettings.didChange]))
        return id
    }()

    /// The model list is being updated.
    static let updatingModels: SettingsStateID = {
        let id = SettingsStateID("general.ai.updatingModels")
        SettingsStateRegistry.shared.register(SettingsStateSource(id: id, read: {
            AISettingsActions.isUpdatingModels
        }, changes: [AISettingsActions.availabilityDidChange]))
        return id
    }()

    /// The local Ollama server's models have been found.
    static let ollamaHasModels: SettingsStateID = {
        let id = SettingsStateID("general.ai.ollamaHasModels")
        SettingsStateRegistry.shared.register(SettingsStateSource(id: id, read: {
            !LLMMetadata.discoveredOllamaModelNames().isEmpty
        }, changes: [OllamaModelCache.didChangeNotification]))
        return id
    }()

    /// What the default model's menu and hint show.
    private static let modelSettings: [SettingReference] = [
        SettingReference(GlobalKey<String>.aiModel),
        SettingReference(GlobalKey<Bool>.useRecommendedAIModel),
        SettingReference(GlobalKey<Int>.aiVendor),
        SettingReference(GlobalKey<[Any]>.aiManualModelConfigurations),
    ]

    /// Kept while its sheet is up.
    private var manualModels: ManualAIModelsCoordinator?

    init() {}

    func pageWillAppear(context: PageContext) {
        AIPluginStatus.shared.startWatching()
    }

    func pageWillDisappear(context: PageContext) {
        AIPluginStatus.shared.stopWatching()
    }

    /// The local Ollama server's models, for its Regular and Budget model menus.
    private static func ollamaItems(sameAsRegular: Bool) -> [SettingsPopupItem] {
        let names = LLMMetadata.discoveredOllamaModelNames()
        guard !names.isEmpty else {
            // Still looking, or the server isn't running; refilled when models are found.
            return [.item(LocalizedStringResource("Settings.AI.General.OllamaNoModels",
                                                  defaultValue: "No models found (is Ollama running?)",
                                                  comment: "Disabled popup item shown when no Ollama models have been discovered for the Regular/Budget pickers"),
                          tag: 0)]
        }
        let first: [SettingsPopupItem] = sameAsRegular
            ? [.item(LocalizedStringResource("Settings.AI.General.OllamaSameAsRegular",
                                             defaultValue: "Same as regular model",
                                             comment: "Budget-model popup choice meaning reuse the regular model"),
                     tag: 0)]
            : []
        let offset = first.count
        return first + names.enumerated().map { .item(verbatim: $1, tag: $0 + offset) }
    }

    func define() -> [SettingsNode] {
        let allowed = SettingsCondition.state(AIPluginStatus.aiAllowed)
        let ollama = SettingsCondition.state(Self.ollamaIsDefault)
        let rebuildModels = [AIModelSettings.didChange, OllamaModelCache.didChangeNotification]
        return [
            .section(LocalizedStringResource("Settings.AI.General.Plugin",
                                             defaultValue: "Plugin",
                                             comment: "Header of the AI plugin's status"), [
                .label(LocalizedStringResource("Settings.AI.General.PluginNote",
                                               defaultValue: "To ensure privacy, the AI features in iTerm2 require the installation of a plugin.",
                                               comment: "Explains why AI needs a plugin")),
                // Named for the classic window's key, which the warning about a missing plugin
                // reveals.
                .custom(id: kPhonyPreferenceKeyInstallAIPlugin) { _ in AIPluginStatusView() }
                    .searchDocument(LocalizedStringResource("Settings.Search.AI.InstallPlugin", defaultValue: "Install AI Plugin", comment: "Name of a result in Settings search: the AI plugin’s status, where it can be installed (Settings › AI › General).")),
            ]),
            .section(LocalizedStringResource("Settings.AI.General.Consent",
                                             defaultValue: "Consent",
                                             comment: "Header of the setting that turns on generative AI"), [
                // Kept in secure user defaults, so changing it may ask for an administrator's
                // password.
                .checkbox(LocalizedStringResource("Settings.AI.General.EnableAI",
                                                  defaultValue: "Enable generative AI features",
                                                  comment: "Checkbox: iTerm2's AI features may be used"),
                          synthetic: "Enable AI",
                          get: { _ in iTermSecureUserDefaults.instance.enableAI },
                          set: { _, on in
                              DLog("set enableAI<-\(on)")
                              iTermSecureUserDefaults.instance.enableAI = on
                              NotificationCenter.default.post(name: AIPluginStatus.didChange, object: nil)
                          })
                    .reads(changes: [iTermSecureUserDefaults.didChange])
                    .enabled(when: .state(Self.generativeAIAllowed)),
                .label(LocalizedStringResource("Settings.AI.General.NoThirdParties",
                                               defaultValue: "No data is sent to third parties without your explicit permission.",
                                               comment: "Assurance about AI and privacy")),
                .label(LocalizedStringResource("Settings.AI.General.AlwaysPrompted",
                                               defaultValue: "You will always be prompted before data is shared.",
                                               comment: "Assurance about AI and privacy"))
                    // One assurance, in two sentences.
                    .attachedToPreviousRow(),
            ]),
            .section(LocalizedStringResource("Settings.AI.General.Model",
                                             defaultValue: "Model",
                                             comment: "Header of the default AI model settings"), [
                .row(LocalizedStringResource("Settings.AI.General.AIModel",
                                             defaultValue: "AI Model:",
                                             comment: "Label of the default model for new AI chats"), [
                    // Items are identified by their models' identifiers, not their places in
                    // the list: the manual models can change without a notification that
                    // rebuilds the menu (as when settings are imported).
                    .popup(synthetic: "AiModel", .lazy(rebuildOn: rebuildModels) { _ in
                        AIModelSettings.shared.defaultModelMenuItems.flatMap { item -> [SettingsPopupItem] in
                            (item.startsGroup ? [.separator] : []) + [.item(verbatim: item.title, value: item.identifier)]
                        }
                    }, getString: { _ in
                        // The stored default, or the first item while it has none (a discovered
                        // model that's missing for the moment), without storing that.
                        let settings = AIModelSettings.shared
                        let identifiers = settings.defaultModelMenuItems.map(\.identifier)
                        return identifiers.contains(settings.selectedIdentifier) ? settings.selectedIdentifier : identifiers.first
                    }, setString: { context, identifier in
                        guard AIModelSettings.shared.defaultModelMenuItems.contains(where: { $0.identifier == identifier }) else {
                            DLog("\(identifier) is no longer a model")
                            return
                        }
                        AISettingsActions.chooseDefaultModel(identifier: identifier, window: context.window)
                    })
                    .edits(Self.modelSettings)
                    .searchKeywords([
                        LocalizedStringResource("Settings.Search.AI.DefaultModel", defaultValue: "Default model for new AI chats", comment: "Other words for “AI Model” (Settings › AI › General) that find it in Settings search. Not shown."),
                    ])
                    .searchKeywords(verbatim: ["AI default provider", "AI manual model default"]),
                    .button(LocalizedStringResource("Settings.AI.General.ManageModels",
                                                    defaultValue: "Manage AI Models…",
                                                    comment: "Button that shows the manually configured AI models"),
                            id: "general.ai.manageModels") { [weak self] context in
                        let coordinator = ManualAIModelsCoordinator()
                        self?.manualModels = coordinator
                        coordinator.present(in: context.window) { [weak self] in
                            self?.manualModels = nil
                        }
                    },
                ])
                .enabled(when: allowed),
                .custom(id: "general.ai.keyHint", edits: Self.modelSettings) { _ in AIKeyHintLabel() }
                    .visible(when: !ollama)
                    .attachedToPreviousRow(),
                .row(LocalizedStringResource("Settings.AI.General.OllamaRegular",
                                             defaultValue: "Regular:",
                                             comment: "Label of the Ollama model used for most AI requests"),
                     .popup(synthetic: "AIOllamaRegularModel",
                            .lazy(rebuildOn: [OllamaModelCache.didChangeNotification]) { _ in Self.ollamaItems(sameAsRegular: false) },
                            get: { _ in
                                let names = LLMMetadata.discoveredOllamaModelNames()
                                // Unset or gone: the first, as requests resolve it.
                                return names.firstIndex(of: iTermPreferences.string(forKey: kPreferenceKeyAIOllamaRegularModel) ?? "") ?? 0
                            }, set: { context, tag in
                                let names = LLMMetadata.discoveredOllamaModelNames()
                                if tag >= 0, tag < names.count {
                                    context.set(names[tag], for: SettingReference(GlobalKey<String>.aiOllamaRegularModel))
                                }
                            })
                        .edits([SettingReference(GlobalKey<String>.aiOllamaRegularModel)])
                        .enabled(when: allowed && .state(Self.ollamaHasModels)))
                    .visible(when: ollama),
                .row(LocalizedStringResource("Settings.AI.General.OllamaBudget",
                                             defaultValue: "Budget:",
                                             comment: "Label of the Ollama model used for simple, cheap AI requests"),
                     .popup(synthetic: "AIOllamaEconomyModel",
                            .lazy(rebuildOn: [OllamaModelCache.didChangeNotification]) { _ in Self.ollamaItems(sameAsRegular: true) },
                            get: { _ in
                                let names = LLMMetadata.discoveredOllamaModelNames()
                                // 0 is “Same as regular model”, stored as nothing.
                                return names.firstIndex(of: iTermPreferences.string(forKey: kPreferenceKeyAIOllamaEconomyModel) ?? "").map { $0 + 1 } ?? 0
                            }, set: { context, tag in
                                let names = LLMMetadata.discoveredOllamaModelNames()
                                let name = tag >= 1 && tag <= names.count ? names[tag - 1] : ""
                                context.set(name, for: SettingReference(GlobalKey<String>.aiOllamaEconomyModel))
                            })
                        .edits([SettingReference(GlobalKey<String>.aiOllamaEconomyModel)])
                        .enabled(when: allowed && .state(Self.ollamaHasModels)))
                    .visible(when: ollama),
                .buttons([
                    .button(LocalizedStringResource("Settings.AI.General.SetAPIKey",
                                                    defaultValue: "Set API Key…",
                                                    comment: "Button that asks for AI providers' API keys"),
                            id: "general.ai.setAPIKey") { context in
                        AISettingsActions.manageAPIKeys(window: context.window) {
                            // Reading the keys warmed the cache the hint relies on.
                            NotificationCenter.default.post(name: AIModelSettings.didChange, object: nil)
                        }
                    }
                    .searchDocument(LocalizedStringResource("Settings.Search.AI.ManageAPIKeys", defaultValue: "Manage AI API Keys", comment: "Name of a result in Settings search: the button that manages the API keys of AI providers (Settings › AI › General)."),
                        verbatimKeywords: ["OpenAI Anthropic Gemini DeepSeek API keys"])
                    .enabled(when: allowed),
                ]),
                .checkbox(LocalizedStringResource("Settings.AI.General.ZeroDataRetention",
                                                  defaultValue: "Enable “zero data retention” (send whole conversation every time)",
                                                  comment: "Checkbox: AI providers keep nothing, so each request sends the whole conversation"),
                          .aiZeroDataRetention),
                .checkbox(LocalizedStringResource("Settings.AI.General.UpdateModels",
                                                  defaultValue: "Automatically update available AI models from live online database",
                                                  comment: "Checkbox: iTerm2 downloads the latest list of AI models"),
                          .aiModelUpdatesEnabled)
                    .onChange { context in
                        // Checking the box is consent to the download on this Mac, so it isn't
                        // asked for again. Another Mac syncing this setting still asks.
                        if context.value(of: SettingReference(GlobalKey<Bool>.aiModelUpdatesEnabled)) as? Bool == true {
                            iTermUserDefaults.aiModelCatalogUpdateConsent = .granted
                        }
                    }
                    .enabled(when: allowed),
                .buttons([
                    .button(LocalizedStringResource("Settings.AI.General.UpdateAIModels",
                                                    defaultValue: "Update AI Models",
                                                    comment: "Button that checks for a newer list of AI models"),
                            id: "general.ai.updateNow") { context in
                        AISettingsActions.updateModels(window: context.window) {}
                    }
                    .enabled(when: allowed && !.state(Self.updatingModels)),
                ]),
            ]),
            .section(LocalizedStringResource("Settings.AI.General.Requests",
                                             defaultValue: "Requests",
                                             comment: "Header of settings about AI requests"), [
                .row(LocalizedStringResource("Settings.AI.General.Timeout",
                                             defaultValue: "Timeout (seconds):",
                                             comment: "Label of how long to wait for an AI response, in seconds"),
                     .textField(.aiTimeout, range: 0...Double(Int32.max))),
                .checkbox(LocalizedStringResource("Settings.AI.General.SafetyCheck",
                                                  defaultValue: "Use AI to check safety of commands before running them",
                                                  comment: "Checkbox: the AI checks a command before it's run"),
                          .aiSafetyCheck)
                    .onChange { _ in
                        // A choice made here is never a 3.6 setting to migrate.
                        iTermMigrationHelper.noteAISafetyCheckChosenByUser()
                    }
                    .enabled(when: allowed),
            ]),
        ]
    }
}

/// The AI plugin's status, with buttons to check it again and to install or reveal it.
final class AIPluginStatusView: NSView, SettingsFormCustomView {
    let status = NSTextField(labelWithString: "")
    let action = NSButton()
    private let reload = NSButton()

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        status.lineBreakMode = .byWordWrapping
        status.maximumNumberOfLines = 0
        status.setContentHuggingPriority(.init(200), for: .horizontal)
        status.setContentCompressionResistancePriority(.init(200), for: .horizontal)
        reload.bezelStyle = .rounded
        reload.title = "↻"
        reload.setAccessibilityLabel(String(localized: "Settings.AI.General.CheckPluginAgain",
                                            defaultValue: "Check the plugin again",
                                            comment: "VoiceOver name of the button that checks the AI plugin's status again"))
        reload.toolTip = reload.accessibilityLabel()
        reload.target = self
        reload.action = #selector(reloadPlugin(_:))
        action.bezelStyle = .rounded
        action.target = self
        action.action = #selector(performAction(_:))
        let stack = NSStackView(views: [status, reload, action])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        let plugin = AIPluginStatus.shared
        if plugin.checking || !plugin.checked {
            status.stringValue = String(localized: "GeneralPrefs.CheckingPluginStatus",
                                        defaultValue: "Checking plugin status…",
                                        comment: "Status shown while the AI plugin is being validated")
        } else if let problem = plugin.problem {
            status.stringValue = problem
        } else {
            status.stringValue = String(localized: "GeneralPrefs.PluginInstalledWorking",
                                        defaultValue: "Plugin installed and working ✅",
                                        comment: "Status shown when the AI plugin is installed and working")
        }
        if plugin.isOK {
            action.title = String(localized: "GeneralPrefs.RevealInFinder",
                                  defaultValue: "Reveal in Finder",
                                  comment: "Title of button that reveals the plugin in Finder")
            action.isEnabled = true
        } else {
            action.title = String(localized: "GeneralPrefs.InstallEllipsis",
                                  defaultValue: "Install…",
                                  comment: "Title of button that installs the AI plugin")
            action.isEnabled = iTermAdvancedSettingsModel.generativeAIAllowed()
        }
    }

    @objc private func reloadPlugin(_ sender: Any?) {
        iTermAITermGatekeeper.reloadPlugin {
            AIPluginStatus.shared.validate()
        }
    }

    @objc private func performAction(_ sender: Any?) {
        if AIPluginStatus.shared.isOK {
            AISettingsActions.revealPlugin()
        } else {
            AISettingsActions.installPlugin(window: window)
        }
    }
}

/// Which API key authorizes the default model, and whether it's set.
final class AIKeyHintLabel: NSTextField, SettingsFormCustomView {
    init() {
        super.init(frame: .zero)
        isEditable = false
        isSelectable = false
        isBordered = false
        drawsBackground = false
        textColor = .secondaryLabelColor
        lineBreakMode = .byWordWrapping
        maximumNumberOfLines = 0
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        let settings = AIModelSettings.shared
        let items = settings.defaultModelMenuItems
        // The item the menu shows: the stored default, or the first while it has none.
        let identifier = items.contains { $0.identifier == settings.selectedIdentifier }
            ? settings.selectedIdentifier
            : items.first?.identifier
        stringValue = AISettingsActions.keyHint(forIdentifier: identifier) ?? ""
        toolTip = stringValue
    }
}
