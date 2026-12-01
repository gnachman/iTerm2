//
//  SettingsProfileList.swift
//  iTerm2
//
//  The list of profiles on the left of the new Settings window's content area, shown for pages
//  under Profiles (docs/settings-rewrite.md, “Window and navigation”). The pages edit the
//  profile chosen here. It's the classic window's ProfileListView, with its filter field and tags.
//

import AppKit

final class SettingsProfileListViewController: NSViewController, ProfileListViewDelegate {
    static let width: CGFloat = 200

    let model: ProfileModel
    private(set) var listView: ProfileListView?
    private let tagsButton = SettingsFormButton(title: "")
    /// The profile chosen changed (nil when none is, as when the filter hides them all).
    var didSelect: ((String?) -> Void)?

    init(model: ProfileModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        guard let listView = ProfileListView(frame: NSRect(x: 0, y: 0, width: Self.width, height: 400),
                                             model: model,
                                             font: nil,
                                             profileTypes: .all) else {
            it_fatalError("Couldn't make the profile list")
        }
        listView.delegate = self
        listView.translatesAutoresizingMaskIntoConstraints = false
        listView.setAccessibilityIdentifier("profileList")
        self.listView = listView

        tagsButton.bezelStyle = .rounded
        tagsButton.controlSize = .small
        tagsButton.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        tagsButton.translatesAutoresizingMaskIntoConstraints = false
        tagsButton.setAccessibilityIdentifier("toggleTags")
        tagsButton.onAction = { [weak self] in
            self?.listView?.toggleTags()
        }
        updateTagsButton()

        let actions = ProfileListActions(model: model, listView: listView) { [weak self] in
            self?.view.window
        }
        self.actions = actions
        addButton.image = NSImage(named: NSImage.addTemplateName)
        addButton.setAccessibilityLabel(String(localized: "Settings.ProfileList.Add",
                                               defaultValue: "New Profile",
                                               comment: "VoiceOver name of the + button under the profile list in Settings, which adds a profile"))
        addButton.setAccessibilityIdentifier("addProfile")
        addButton.onAction = { [weak actions] in
            actions?.addProfile()
        }
        removeButton.image = NSImage(named: NSImage.removeTemplateName)
        removeButton.setAccessibilityLabel(String(localized: "Settings.ProfileList.Remove",
                                                  defaultValue: "Delete Profile",
                                                  comment: "VoiceOver name of the − button under the profile list in Settings, which deletes the selected profile"))
        removeButton.setAccessibilityIdentifier("removeProfile")
        removeButton.onAction = { [weak actions] in
            actions?.removeProfile()
        }
        for button in [addButton, removeButton] {
            button.bezelStyle = .smallSquare
            button.imagePosition = .imageOnly
            button.translatesAutoresizingMaskIntoConstraints = false
            button.widthAnchor.constraint(equalToConstant: 24).isActive = true
        }
        configureActionsMenu(actions)
        updateButtons()
        // Whether − can remove depends on how many profiles there are, which can change anywhere.
        modelObserver = NotificationCenter.default.addObserver(forName: .reloadAddressBook, object: nil,
                                                               queue: .main) { [weak self] _ in
            self?.updateButtons()
        }

        let bar = NSStackView(views: [addButton, removeButton, actionsButton, NSView(), tagsButton])
        bar.orientation = .horizontal
        bar.spacing = 4
        bar.edgeInsets = NSEdgeInsets(top: 4, left: 6, bottom: 6, right: 6)
        bar.translatesAutoresizingMaskIntoConstraints = false
        self.bar = bar

        let view = NSView()
        view.addSubview(listView)
        view.addSubview(bar)
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(equalToConstant: Self.width),
            listView.topAnchor.constraint(equalTo: view.topAnchor, constant: 8),
            listView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            listView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bar.topAnchor.constraint(equalTo: listView.bottomAnchor),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        self.view = view
    }

    /// The bar under the list, for buttons that act on profiles.
    private(set) var bar: NSStackView?
    /// What the buttons do (shared with the classic window).
    private(set) var actions: ProfileListActions?
    private var modelObserver: NSObjectProtocol?

    deinit {
        if let modelObserver {
            NotificationCenter.default.removeObserver(modelObserver)
        }
    }
    let addButton = SettingsFormButton(title: "")
    let removeButton = SettingsFormButton(title: "")
    /// The actions menu, as in the classic window.
    let actionsButton = NSPopUpButton(frame: .zero, pullsDown: true)

    /// Makes the bulk copy window for a profile (the classic window's panes know the categories
    /// and keys).
    var makeBulkCopyController: (String) -> NSWindowController? = { guid in
        PreferencePanel.sharedInstance().bulkCopyControllerForProfile(withGuid: guid)
    }

    private func configureActionsMenu(_ actions: ProfileListActions) {
        actionsButton.bezelStyle = .smallSquare
        actionsButton.translatesAutoresizingMaskIntoConstraints = false
        actionsButton.setAccessibilityIdentifier("profileActions")
        let menu = NSMenu()
        // A pull-down's first item is its title.
        let title = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        title.image = NSImage(named: NSImage.actionTemplateName)
        menu.addItem(title)
        actionsButton.setAccessibilityLabel(String(localized: "Settings.ProfileList.OtherActions",
                                                   defaultValue: "Other Actions…",
                                                   comment: "VoiceOver name of the menu of actions under the profile list in Settings"))
        func add(_ title: String, _ perform: @escaping (ProfileListActions) -> Void) {
            let item = SettingsMenuItem(title: title) { [weak actions] in
                if let actions {
                    perform(actions)
                }
            }
            menu.addItem(item)
        }
        add(String(localized: "Settings.ProfileList.SetAsDefault", defaultValue: "Set as Default",
                   comment: "Menu item under the profile list in Settings: makes the selected profile the default")) {
            $0.setAsDefault()
        }
        menu.addItem(.separator())
        add(String(localized: "Settings.ProfileList.Duplicate", defaultValue: "Duplicate Profile",
                   comment: "Menu item under the profile list in Settings: adds a copy of the selected profile")) {
            $0.duplicateProfile()
        }
        // As in the classic window.
        menu.items.last?.keyEquivalent = "="
        add(String(localized: "Settings.ProfileList.BulkCopy", defaultValue: "Bulk Copy from Selected Profile…",
                   comment: "Menu item under the profile list in Settings: copies chosen settings from the selected profile to others")) {
            [weak self] actions in
            guard let make = self?.makeBulkCopyController else {
                return
            }
            actions.bulkCopy(make: make)
        }
        menu.addItem(.separator())
        add(String(localized: "Settings.ProfileList.SaveAsJSON", defaultValue: "Save Profile as JSON…",
                   comment: "Menu item under the profile list in Settings: saves the selected profile to a JSON file")) {
            $0.saveProfileAsJSON()
        }
        add(String(localized: "Settings.ProfileList.SaveAllAsJSON", defaultValue: "Save All Profiles as JSON…",
                   comment: "Menu item under the profile list in Settings: saves every profile to a JSON file")) {
            $0.saveAllProfilesAsJSON()
        }
        menu.addItem(.separator())
        add(String(localized: "Settings.ProfileList.ImportJSON", defaultValue: "Import JSON Profiles…",
                   comment: "Menu item under the profile list in Settings: adds profiles from JSON files")) {
            $0.importJSONProfiles()
        }
        actionsButton.menu = menu
    }

    /// − needs a profile it may remove, the menu a profile, and + no filter text (a new profile
    /// might not match it).
    private func updateButtons() {
        addButton.isEnabled = !(listView?.searchFieldHasText() ?? false)
        removeButton.isEnabled = actions?.canRemove ?? false
        actionsButton.isEnabled = actions?.hasSelection ?? false
    }

    /// The profile chosen.
    var selectedGuid: String? {
        _ = view
        return listView?.selectedGuid
    }

    /// Chooses a profile, or the default one if there's no profile with this guid.
    func select(guid: String?) {
        _ = view
        guard let listView else {
            return
        }
        let target = guid.flatMap { model.bookmark(withGuid: $0) != nil ? $0 : nil } ??
            (model.defaultProfile()?[KEY_GUID] as? String)
        if let target, target != listView.selectedGuid {
            listView.selectRow(byGuid: target)
        }
    }

    private func updateTagsButton() {
        let visible = listView?.tagsVisible ?? false
        tagsButton.title = visible
            ? String(localized: "Settings.ProfileList.HideTags",
                     defaultValue: "< Tags",
                     comment: "Button under the profile list in Settings that hides the list of tags")
            : String(localized: "Settings.ProfileList.ShowTags",
                     defaultValue: "Tags >",
                     comment: "Button under the profile list in Settings that shows a list of tags to filter profiles by")
    }

    // MARK: - ProfileListViewDelegate

    func profileTableSelectionDidChange(_ profileTable: Any!) {
        guard let listView else {
            return
        }
        // Nothing chosen and no filter hiding the profiles (the chosen one was deleted): choose
        // the default, as the classic window chooses one.
        if listView.selectedGuid == nil, !listView.searchFieldHasText(), listView.numberOfRows > 0 {
            select(guid: nil)
            if listView.selectedGuid != nil {
                return
            }
        }
        updateButtons()
        didSelect?(listView.selectedGuid)
    }

    func profileTableFilterDidChange(_ profileListView: ProfileListView!) {
        updateButtons()
    }

    func profileTableTagsVisibilityDidChange(_ profileListView: ProfileListView!) {
        updateTagsButton()
    }
}

/// What the sidebar and search need to know about the profile chosen: its type, for places that
/// only some profiles have (such as Profiles › Web, for browser profiles).
final class SettingsProfileConditionContext: SettingsConditionContext {
    let model: ProfileModel
    var profileGuid: String?

    init(model: ProfileModel) {
        self.model = model
    }

    private var profile: [AnyHashable: Any]? {
        profileGuid.flatMap { model.bookmark(withGuid: $0) }
    }

    func value(of setting: SettingReference) -> Any? {
        switch setting.scope {
        case .global:
            return iTermPreferences.object(forKey: setting.name)
        case .profile:
            return iTermProfilePreferences.object(forKey: setting.name, inProfile: profile)
        }
    }

    func isTrue(_ state: SettingsStateID) -> Bool {
        SettingsStateRegistry.shared.isTrue(state)
    }

    var profileType: ProfileType? { (profile as NSDictionary?)?.profileType }
    var isEditingCurrentSession: Bool { false }
    var isEditingTmuxSession: Bool { false }
}

/// A menu item that runs a closure.
final class SettingsMenuItem: NSMenuItem {
    private let perform: () -> Void

    init(title: String, perform: @escaping () -> Void) {
        self.perform = perform
        super.init(title: title, action: #selector(run(_:)), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    @objc private func run(_ sender: Any?) {
        perform()
    }
}
