//
//  ProfilesAutomaticSwitchingPage.swift
//  iTerm2
//
//  Settings › Profiles › Automatic Switching, in the new Settings window: rules that switch a
//  session to this profile. (The classic window keeps it in Profiles › Advanced.) Only terminal
//  profiles have it.
//

import AppKit

final class ProfilesAutomaticSwitchingPage: SettingsPage {
    static let identifier = "profiles.automaticSwitching"
    static let title = LocalizedStringResource("Settings.Navigation.Profiles.AutomaticSwitching",
                                               defaultValue: "Automatic Switching",
                                               comment: "Title of Profiles › Automatic Switching (automatic profile switching rules) in the Settings sidebar")
    static let scope = SettingReference.Scope.profile
    /// Its rules are a table in the classic window's Profiles › Advanced, found only by search.
    static let classicSearchKey: String? = "NoUserDefaultAutomaticProfileSwitching"

    init() {}

    func define() -> [SettingsNode] {
        [rules, logging]
    }

    private var rules: SettingsNode {
        .section(LocalizedStringResource("Settings.Profiles.AutomaticSwitching.Rules",
                                         defaultValue: "Rules",
                                         comment: "Header of the rules that switch a session to this profile"), [
            .custom(id: "automaticSwitching.rules", edits: [SettingReference(ProfileKey<[Any]>.boundHosts)]) { context in
                AutomaticSwitchingRulesEditor(context: context)
            }
            .searchKeywords([
                LocalizedStringResource("Settings.Search.AutomaticSwitching.Rules", defaultValue: "Automatic profile switching rules", comment: "Other words for “Rules” (Settings › Profiles › Automatic Switching) that find it in Settings search. Not shown."),
            ])
            // A session's own profile isn't one to switch to.
            .enabled(when: !.editingCurrentSession)
            // The list takes the height the window has to spare.
            .fillsHeight(minimum: 0),
            .label(LocalizedStringResource("Settings.Profiles.AutomaticSwitching.NeedsShellIntegration",
                                           defaultValue: "Shell integration must be installed to use this feature.",
                                           comment: "Note under the automatic profile switching rules"))
                .attachedToPreviousRow(),
        ])
        .help(LocalizedStringResource("Settings.Profiles.AutomaticSwitching.RulesHelp",
                                      defaultValue: "A session switches to this profile when its host name, user name, directory or running job matches one of these rules.",
                                      comment: "Help for the automatic profile switching rules"),
              learnMore: URL(string: "https://iterm2.com/automatic-profile-switching.html"))
    }

    private var logging: SettingsNode {
        .section(LocalizedStringResource("Settings.Profiles.AutomaticSwitching.Debugging",
                                         defaultValue: "Debugging",
                                         comment: "Header of settings for debugging automatic profile switching"), [
            // Not a profile setting: it's for every profile, stored locally.
            .checkbox(LocalizedStringResource("Settings.Profiles.AutomaticSwitching.Logging",
                                              defaultValue: "Write Automatic Profile Switching debug logs to Script Console (⌥⌘J)",
                                              comment: "Checkbox: automatic profile switching explains what it does in the Script Console"),
                      synthetic: "automaticSwitching.logging",
                      get: { _ in iTermUserDefaults.enableAutomaticProfileSwitchingLogging },
                      set: { _, on in iTermUserDefaults.enableAutomaticProfileSwitchingLogging = on }),
        ])
    }
}

/// The rules: an editable list with + and −. A rule can't be empty or repeated, and one that
/// another profile has offers to take it from that profile.
final class AutomaticSwitchingRulesEditor: NSView, SettingsFormCustomView, SettingsFormStretchingView,
                                           NSTableViewDataSource, NSTableViewDelegate, SettingsFormFillingView {
    private let table = NSTableView()
    private let buttons = NSSegmentedControl()
    private weak var context: SettingsNodeContext?
    private let setting = SettingReference(ProfileKey<[Any]>.boundHosts)
    private var rules = [String]()
    /// Set while a row just added is selected, so it isn't removed for being empty.
    private var adding = false

    private enum Segment: Int {
        case add = 0
        case remove = 1
    }

    init(context: SettingsNodeContext) {
        self.context = context
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("rule"))
        column.isEditable = true
        let cell = NSTextFieldCell(textCell: "")
        cell.isEditable = true
        cell.placeholderString = String(localized: "Settings.Profiles.AutomaticSwitching.RulePlaceholder",
                                        defaultValue: "Enter a rule…",
                                        comment: "Placeholder of an empty automatic profile switching rule")
        column.dataCell = cell
        // A cell draws its text at the top of its row, so the rows are as tall as the text.
        table.rowSizeStyle = .custom
        table.rowHeight = ceil(cell.cellSize.height)
        table.addTableColumn(column)
        table.headerView = nil
        table.dataSource = self
        table.delegate = self
        table.usesAlternatingRowBackgroundColors = true
        table.setAccessibilityLabel(String(localized: "Settings.Profiles.AutomaticSwitching.RulesList",
                                           defaultValue: "Automatic profile switching rules",
                                           comment: "VoiceOver name of the list of automatic profile switching rules"))
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        buttons.segmentCount = 2
        buttons.trackingMode = .momentary
        buttons.setImage(NSImage(systemSymbolName: SFSymbol.plus.rawValue,
                                 accessibilityDescription: String(localized: "Settings.Profiles.AutomaticSwitching.AddRule",
                                                                  defaultValue: "Add Rule",
                                                                  comment: "VoiceOver name of the button that adds an automatic profile switching rule")),
                         forSegment: Segment.add.rawValue)
        buttons.setImage(NSImage(systemSymbolName: SFSymbol.minus.rawValue,
                                 accessibilityDescription: String(localized: "Settings.Profiles.AutomaticSwitching.RemoveRule",
                                                                  defaultValue: "Remove Rule",
                                                                  comment: "VoiceOver name of the button that removes the selected rule")),
                         forSegment: Segment.remove.rawValue)
        buttons.target = self
        buttons.action = #selector(buttonClicked(_:))
        buttons.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        addSubview(buttons)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            // The least; the page makes it taller to fill the window.
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 160),
            buttons.leadingAnchor.constraint(equalTo: leadingAnchor),
            buttons.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: -1),
            buttons.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    // MARK: SettingsFormFillingView

    var minimumFillHeightDidChange: (() -> Void)?
    /// The list's least height and the buttons under it.
    var minimumFillHeight: CGFloat { 160 + buttons.intrinsicContentSize.height - 1 }

    /// Test hooks.
    var shownRules: [String] { rules }
    var tableView: NSTableView { table }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        table.isEnabled = enabled
        buttons.setEnabled(enabled, forSegment: Segment.add.rawValue)
        let stored = (context.value(of: setting) as? [Any] ?? []).compactMap { $0 as? String }
        // Leave a rule being edited alone.
        if stored != rules, table.editedRow < 0 {
            rules = stored
            table.reloadData()
        }
        updateRemoveEnabled()
    }

    private func updateRemoveEnabled() {
        buttons.setEnabled(table.isEnabled && table.selectedRow >= 0, forSegment: Segment.remove.rawValue)
    }

    /// Stores the rules but an empty one being added, which is kept only once it's given a rule.
    private func store() {
        let nonempty = rules.filter { !$0.isEmpty }
        DLog("Store automatic profile switching rules: \(nonempty)")
        context?.set(nonempty, for: setting)
    }

    /// Editing ended without a change (Return or Escape on a new rule): an empty rule goes.
    @objc private func textDidEndEditing(_ notification: Notification) {
        guard let editor = notification.object as? NSView, editor.isDescendant(of: table) else {
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.table.editedRow < 0, self.rules.contains(where: \.isEmpty) else {
                return
            }
            self.rules.removeAll { $0.isEmpty }
            self.table.reloadData()
            self.updateRemoveEnabled()
        }
    }

    /// Escape while editing a rule leaves it as it was (and an empty new one goes).
    override func cancelOperation(_ sender: Any?) {
        guard table.editedRow >= 0 else {
            super.cancelOperation(sender)
            return
        }
        table.abortEditing()
        window?.makeFirstResponder(table)
        if rules.contains(where: \.isEmpty) {
            rules.removeAll { $0.isEmpty }
            table.reloadData()
            updateRemoveEnabled()
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        NotificationCenter.default.removeObserver(self, name: NSText.didEndEditingNotification, object: nil)
        if newWindow != nil {
            NotificationCenter.default.addObserver(self, selector: #selector(textDidEndEditing(_:)),
                                                   name: NSText.didEndEditingNotification, object: nil)
        }
    }

    @objc private func buttonClicked(_ sender: NSSegmentedControl) {
        switch Segment(rawValue: sender.selectedSegment) {
        case .add:
            addRule()
        case .remove:
            removeRule()
        case .none:
            break
        }
    }

    /// Adds an empty rule and starts editing it.
    func addRule() {
        window?.makeFirstResponder(nil)
        removeEmptyRules()
        rules.append("")
        table.reloadData()
        let row = rules.count - 1
        adding = true
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        adding = false
        table.editColumn(0, row: row, with: nil, select: true)
        updateRemoveEnabled()
    }

    func removeRule() {
        let row = table.selectedRow
        guard row >= 0, row < rules.count else {
            return
        }
        // End editing first: the edited cell must not outlive its row. Ending it can remove the
        // rule itself (cleared, repeated, or taken by another profile), and then it's gone.
        let rule = rules[row]
        let count = rules.count
        window?.makeFirstResponder(nil)
        guard rules.count == count, row < rules.count else {
            DLog("Ending the edit removed the rule \(rule) already")
            table.reloadData()
            updateRemoveEnabled()
            return
        }
        rules.remove(at: row)
        store()
        table.reloadData()
        updateRemoveEnabled()
    }

    private func removeEmptyRules() {
        guard rules.contains(where: \.isEmpty) else {
            return
        }
        rules.removeAll { $0.isEmpty }
        table.reloadData()
    }

    /// Stores an edited rule: not empty, not repeated, and taken from another profile that has it
    /// if the user says so.
    func commit(_ rule: String, at row: Int) {
        guard row < rules.count else {
            return
        }
        if rule.isEmpty || rules.enumerated().contains(where: { $0.offset != row && $0.element == rule }) {
            DLog("Beep: an empty or repeated automatic profile switching rule isn't allowed")
            NSSound.beep()
            rules.remove(at: row)
            store()
            table.reloadData()
            return
        }
        rules[row] = rule
        store()
        offerToTakeRuleFromAnotherProfile(rule, at: row)
    }

    private func offerToTakeRuleFromAnotherProfile(_ rule: String, at row: Int) {
        // Rules belong to the shared profiles, whichever model this page edits.
        guard let model = ProfileModel.sharedInstance() else {
            return
        }
        let guid = (context as? PageContext)?.profileIdentifier
        guard let other = model.bookmarks().first(where: { profile in
            (profile[KEY_GUID] as? String) != guid &&
                ((profile[KEY_BOUND_HOSTS] as? [Any])?.contains { ($0 as? String) == rule } ?? false)
        }) else {
            return
        }
        let name = other[KEY_NAME] as? String ?? ""
        let selection = iTermWarning.show(
            withTitle: String(localized: "Settings.Profiles.AutomaticSwitching.RuleTaken",
                              defaultValue: "The profile “\(name)” already has the rule “\(rule)”.",
                              comment: "Shown when another profile has the rule just entered. The arguments are that profile's name and the rule."),
            actions: [String(localized: "Settings.Profiles.AutomaticSwitching.RemoveFromOther",
                             defaultValue: "Remove from “\(name)”",
                             comment: "Button that removes the rule from the other profile. The argument is its name."),
                      String(localized: "Settings.Profiles.AutomaticSwitching.RemoveFromThis",
                             defaultValue: "Remove from This Profile",
                             comment: "Button that removes the rule just entered from this profile")],
            identifier: nil,
            silenceable: .kiTermWarningTypePersistent,
            window: window)
        switch selection {
        case .kiTermWarningSelection0:
            let remaining = (other[KEY_BOUND_HOSTS] as? [Any] ?? []).filter { ($0 as? String) != rule }
            iTermProfilePreferences.setObject(remaining, forKey: KEY_BOUND_HOSTS, inProfile: other, model: model)
        case .kiTermWarningSelection1:
            if let index = rules.firstIndex(of: rule) {
                rules.remove(at: index)
                store()
                table.reloadData()
            }
        default:
            break
        }
    }

    // MARK: NSTableViewDataSource

    func numberOfRows(in tableView: NSTableView) -> Int {
        rules.count
    }

    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        row < rules.count ? rules[row] : ""
    }

    func tableView(_ tableView: NSTableView, setObjectValue object: Any?, for tableColumn: NSTableColumn?, row: Int) {
        commit((object as? String ?? "").trimmingCharacters(in: .whitespaces), at: row)
    }

    // MARK: NSTableViewDelegate

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateRemoveEnabled()
        if !adding {
            removeEmptyRules()
        }
    }
}
