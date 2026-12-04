//
//  ProfilesSemanticHistoryPage.swift
//  iTerm2
//
//  Settings › Profiles › Semantic History, in the new Settings window: what ⌘-clicking a
//  filename does. (The classic window keeps it in Profiles › Advanced.) Only terminal profiles
//  have it.
//

import AppKit

final class ProfilesSemanticHistoryPage: SettingsPage {
    static let identifier = "profiles.semanticHistory"
    static let title = LocalizedStringResource("Settings.Navigation.Profiles.SemanticHistory",
                                               defaultValue: "Semantic History",
                                               comment: "Title of Profiles › Semantic History (what ⌘-clicking a filename does) in the Settings sidebar")
    static let scope = SettingReference.Scope.profile

    init() {}

    func define() -> [SettingsNode] {
        let cmdClickOpens = SettingsCondition.setting(.commandSelection, .isOn)
        return [
            .section(LocalizedStringResource("Settings.Profiles.SemanticHistory.Action",
                                             defaultValue: "When ⌘-Clicking a Filename",
                                             comment: "Header of the setting for what ⌘-clicking a filename does"), [
                .custom(id: "semanticHistory.editor",
                        edits: [SettingReference(scope: .profile, name: KEY_SEMANTIC_HISTORY)]) { context in
                    SemanticHistoryEditor(context: context)
                }
                .enabled(when: cmdClickOpens),
                .label(LocalizedStringResource("Settings.Profiles.SemanticHistory.Disabled",
                                               defaultValue: "Disabled by “⌘-Click Opens Filename/URL” setting in Pointer settings",
                                               comment: "Shown when ⌘-clicking doesn't open files, so this has no effect"))
                    .visible(when: !cmdClickOpens)
                    .attachedToPreviousRow(),
            ])
            .help(LocalizedStringResource("Settings.Profiles.SemanticHistory.Help",
                                          defaultValue: "⌘-Click on a filename referring to an existing file performs an action on that file.",
                                          comment: "Help for semantic history"),
                  learnMore: URL(string: "https://iterm2.com/documentation-semantic-history.html")),
        ]
    }
}

/// The classic semantic history controls (the action, its editor or text, and what it does),
/// made in code and run by the classic controller.
final class SemanticHistoryEditor: NSView, SettingsFormCustomView, SettingsFormStretchingView,
                                   iTermSemanticHistoryPrefsControllerDelegate {
    private weak var context: SettingsNodeContext?
    private let controller = iTermSemanticHistoryPrefsController()
    private let action = NSPopUpButton(frame: .zero, pullsDown: false)
    private let editors = NSPopUpButton(frame: .zero, pullsDown: false)
    private let text = NSTextField()
    private let caveat: NSTextField
    private let setting = SettingReference(scope: .profile, name: KEY_SEMANTIC_HISTORY)
    private var shownGuid: String?
    /// What this editor stored last, to tell its own changes from others'.
    private var lastStored: NSDictionary?

    init(context: SettingsNodeContext) {
        self.context = context
        // The classic caveat field's class, which makes its Learn More link work.
        let caveatClass = NSClassFromString("iTermSemanticHistoryPrefsControllerCaveatTextField") as? NSTextField.Type
        caveat = (caveatClass ?? NSTextField.self).init(wrappingLabelWithString: "")
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        for (title, tag) in [
            (String(localized: "Settings.Profiles.SemanticHistory.OpenDefault", defaultValue: "Open with default app",
                    comment: "Semantic history action: open the file with its default app"), 1),
            (String(localized: "Settings.Profiles.SemanticHistory.OpenURL", defaultValue: "Open URL…",
                    comment: "Semantic history action: open a URL made from the filename"), 2),
            (String(localized: "Settings.Profiles.SemanticHistory.OpenEditor", defaultValue: "Open with editor…",
                    comment: "Semantic history action: open the file in a chosen editor"), 3),
            (String(localized: "Settings.Profiles.SemanticHistory.RunCommand", defaultValue: "Run command…",
                    comment: "Semantic history action: run a command on the file"), 4),
            (String(localized: "Settings.Profiles.SemanticHistory.AlwaysRunCommand", defaultValue: "Always run command…",
                    comment: "Semantic history action: run a command on any clicked text, file or not"), 5),
            (String(localized: "Settings.Profiles.SemanticHistory.RunCoprocess", defaultValue: "Run coprocess…",
                    comment: "Semantic history action: run a coprocess on the file"), 6),
            (String(localized: "Settings.Profiles.SemanticHistory.SendText", defaultValue: "Send text…",
                    comment: "Semantic history action: send text to the session"), 7),
        ] {
            action.addItem(withTitle: title)
            action.lastItem?.tag = tag
        }
        for popup in [action, editors] {
            popup.target = controller
            popup.action = #selector(iTermSemanticHistoryPrefsController.actionChanged(_:))
            popup.translatesAutoresizingMaskIntoConstraints = false
        }
        action.setAccessibilityLabel(String(localized: "Settings.Profiles.SemanticHistory.ActionName",
                                            defaultValue: "Semantic history action",
                                            comment: "VoiceOver name of the semantic history action menu"))
        text.translatesAutoresizingMaskIntoConstraints = false
        text.lineBreakMode = .byTruncatingTail
        text.cell?.isScrollable = true
        caveat.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        caveat.textColor = .secondaryLabelColor
        caveat.isSelectable = true
        caveat.translatesAutoresizingMaskIntoConstraints = false
        caveat.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let choice = NSStackView(views: [action, editors])
        choice.orientation = .horizontal
        choice.spacing = 8
        choice.detachesHiddenViews = true
        // The text (a URL or a command) can be long: it expands, as other text fields do.
        let expand = SettingsFormFirstLineHolder(SettingsFormExpandButton(field: text),
                                                 lineHeight: text.intrinsicContentSize.height)
        let textRow = NSStackView(views: [text, expand])
        textRow.orientation = .horizontal
        textRow.alignment = .top
        textRow.spacing = 4
        self.textRow = textRow
        let stack = NSStackView(views: [choice, textRow, caveat])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.detachesHiddenViews = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            textRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            caveat.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        // As wide as the row allows, whatever the explanation's length.
        let wide = widthAnchor.constraint(equalToConstant: 10_000)
        // Above the explanation's hugging, below what keeps the row in the page.
        wide.priority = .defaultLow + 1
        wide.isActive = true
        // The controller's outlets, as the classic window's nib connects them.
        controller.setValue(action, forKey: "action_")
        controller.setValue(editors, forKey: "editors_")
        controller.setValue(text, forKey: "text_")
        controller.setValue(caveat, forKey: "caveat_")
        controller.delegate = self
        controller.awakeFromNib()
        // The controller hides the field for actions without text; its expand button goes too.
        textHidden = text.observe(\.isHidden, options: [.initial]) { [weak self] text, _ in
            self?.textRow?.isHidden = text.isHidden
        }
    }

    private var textRow: NSStackView?
    private var textHidden: NSKeyValueObservation?

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    /// Test hooks.
    var actionPopUp: NSPopUpButton { action }
    var textField: NSTextField { text }
    var prefs: [AnyHashable: Any] { controller.prefs }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        controller.setEnabled(enabled)
        let guid = (context as? PageContext)?.profileIdentifier
        let stored = context.value(of: setting) as? NSDictionary
        // A different profile, or a change made elsewhere: show what's stored. Its own changes
        // are already shown.
        if guid != shownGuid || stored != lastStored {
            shownGuid = guid
            lastStored = stored
            controller.guid = guid
        }
    }

    // MARK: iTermSemanticHistoryPrefsControllerDelegate

    func semanticHistoryPrefsControllerSettingChanged(_ controller: iTermSemanticHistoryPrefsController) {
        let prefs = controller.prefs as NSDictionary
        DLog("Store semantic history \(prefs)")
        lastStored = prefs
        context?.set(prefs, for: setting)
    }
}
