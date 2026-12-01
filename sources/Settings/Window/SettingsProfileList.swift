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
    /// Between the column's edges and what's in it.
    private static let inset: CGFloat = 10

    /// The segments of the control under the list, at its right.
    enum Segment: Int, CaseIterable {
        case add, remove, actions
    }

    let model: ProfileModel
    private(set) var listView: ProfileListView?
    /// The list's filter field, moved out of the list so it can be lined up with the sidebar's
    /// search field and sit on glass.
    private(set) var searchField: NSSearchField?
    /// The search field, or the glass it's on: what the window lines up with the sidebar's field.
    private(set) var searchArea: NSView?
    /// Shows and hides the list of tags, under the list at its left.
    let tagsToggle = NSSegmentedControl()
    /// +, − and the actions menu, under the list at its right.
    let buttons = NSSegmentedControl()
    /// The menu of the actions segment.
    let actionsMenu = NSMenu()
    /// The profile chosen changed (nil when none is, as when the filter hides them all).
    var didSelect: ((String?) -> Void)?

    init(model: ProfileModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
        // Before the list exists: it reports whether tags are shown as soon as it's made.
        tagsToggle.segmentCount = 1
        buttons.segmentCount = Segment.allCases.count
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
        // One column, so no header.
        listView.tableView().headerView = nil
        // No scroll bar track when there's nothing to scroll.
        listView.forceOverlayScroller()
        // Side by side, the tags and the profiles would share a narrow column.
        listView.tagsAbove = true
        self.listView = listView

        guard let searchField = listView.searchField else {
            it_fatalError("The profile list has no search field")
        }
        searchField.removeFromSuperview()
        listView.searchFieldPlacedElsewhere = true
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.setAccessibilityIdentifier("profileSearch")
        self.searchField = searchField
        let searchContainer = Self.glass(around: searchField)
        searchArea = searchContainer

        tagsToggle.trackingMode = .selectAny
        tagsToggle.setImage(Self.symbol(.tag, String(localized: "Settings.ProfileList.Tags",
                                                     defaultValue: "Tags",
                                                     comment: "VoiceOver name of the button under the profile list in Settings that shows and hides a list of tags to filter profiles by")),
                            forSegment: 0)
        tagsToggle.setToolTip(String(localized: "Settings.ProfileList.TagsToolTip",
                                     defaultValue: "Show or hide tags",
                                     comment: "Tooltip of the button under the profile list in Settings that shows and hides a list of tags to filter profiles by"),
                              forSegment: 0)
        tagsToggle.target = self
        tagsToggle.action = #selector(tagsToggleClicked(_:))
        tagsToggle.translatesAutoresizingMaskIntoConstraints = false
        tagsToggle.setAccessibilityIdentifier("toggleTags")
        updateTagsToggle()

        let actions = ProfileListActions(model: model, listView: listView) { [weak self] in
            self?.view.window
        }
        self.actions = actions
        configureButtons(actions)
        updateButtons()
        // Whether − can remove depends on how many profiles there are, which can change anywhere.
        modelObserver = NotificationCenter.default.addObserver(forName: .reloadAddressBook, object: nil,
                                                               queue: .main) { [weak self] _ in
            self?.updateButtons()
        }

        let bar = NSStackView(views: [tagsToggle, NSView(), buttons])
        bar.orientation = .horizontal
        bar.spacing = 4
        bar.translatesAutoresizingMaskIntoConstraints = false
        self.bar = bar

        let view = SettingsKeyEquivalentView()
        // A segment's menu doesn't handle its items' key equivalents (Duplicate Profile's ⌘=).
        view.keyEquivalentMenu = actionsMenu
        view.addSubview(searchContainer)
        view.addSubview(listView)
        view.addSubview(bar)
        let searchTop = searchContainer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8)
        // The window lines the field up with the sidebar's search field instead, when it can.
        searchTop.priority = NSLayoutConstraint.Priority.defaultLow
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(equalToConstant: Self.width),
            searchTop,
            searchContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Self.inset),
            searchContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Self.inset),
            listView.topAnchor.constraint(equalTo: searchContainer.bottomAnchor, constant: 8),
            listView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Self.inset),
            listView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Self.inset),
            bar.topAnchor.constraint(equalTo: listView.bottomAnchor, constant: 8),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Self.inset),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Self.inset),
            // Clear of the window's rounded bottom corners.
            bar.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -14),
        ])
        self.view = view
    }

    /// The search field on glass, where there is glass.
    private static func glass(around field: NSSearchField) -> NSView {
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView()
            glass.translatesAutoresizingMaskIntoConstraints = false
            // As tall as a search field with its own bezel, like the sidebar's.
            let height = field.intrinsicContentSize.height
            field.isBezeled = false
            field.isBordered = false
            field.drawsBackground = false
            field.focusRingType = .none
            // A borderless field draws its text at the top, so it keeps its own height and is
            // centered on the glass.
            let container = NSView()
            container.addSubview(field)
            glass.contentView = container
            glass.cornerRadius = height / 2
            NSLayoutConstraint.activate([
                glass.heightAnchor.constraint(equalToConstant: height),
                field.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                field.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                field.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            ])
            return glass
        }
        return field
    }

    private static func symbol(_ symbol: SFSymbol, _ description: String) -> NSImage? {
        NSImage(systemSymbolName: symbol.rawValue, accessibilityDescription: description)
    }

    /// The bar under the list.
    private(set) var bar: NSStackView?
    /// What the buttons do (shared with the classic window).
    private(set) var actions: ProfileListActions?
    private var modelObserver: NSObjectProtocol?

    deinit {
        if let modelObserver {
            NotificationCenter.default.removeObserver(modelObserver)
        }
    }

    /// Makes the bulk copy window for a profile (the classic window's panes know the categories
    /// and keys).
    var makeBulkCopyController: (String) -> NSWindowController? = { guid in
        PreferencePanel.sharedInstance().bulkCopyControllerForProfile(withGuid: guid)
    }

    private func configureButtons(_ actions: ProfileListActions) {
        buttons.trackingMode = .momentary
        buttons.translatesAutoresizingMaskIntoConstraints = false
        buttons.setAccessibilityIdentifier("profileButtons")
        buttons.target = self
        buttons.action = #selector(buttonClicked(_:))
        let addLabel = String(localized: "Settings.ProfileList.Add",
                         defaultValue: "New Profile",
                         comment: "VoiceOver name of the + button under the profile list in Settings, which adds a profile")
        let removeLabel = String(localized: "Settings.ProfileList.Remove",
                            defaultValue: "Delete Profile",
                            comment: "VoiceOver name of the − button under the profile list in Settings, which deletes the selected profile")
        let otherLabel = String(localized: "Settings.ProfileList.OtherActions",
                           defaultValue: "Other Actions…",
                           comment: "VoiceOver name of the menu of actions under the profile list in Settings")
        for (segment, symbol, label) in [(Segment.add, SFSymbol.plus, addLabel),
                                         (.remove, .minus, removeLabel),
                                         (.actions, .ellipsisCircle, otherLabel)] {
            buttons.setImage(Self.symbol(symbol, label), forSegment: segment.rawValue)
            buttons.setToolTip(label, forSegment: segment.rawValue)
        }
        buttons.setMenu(actionsMenu, forSegment: Segment.actions.rawValue)
        buttons.setShowsMenuIndicator(true, forSegment: Segment.actions.rawValue)

        func add(_ title: String, _ perform: @escaping (ProfileListActions) -> Void) {
            let item = SettingsMenuItem(title: title) { [weak actions] in
                if let actions {
                    perform(actions)
                }
            }
            actionsMenu.addItem(item)
        }
        add(String(localized: "Settings.ProfileList.SetAsDefault", defaultValue: "Set as Default",
                   comment: "Menu item under the profile list in Settings: makes the selected profile the default")) {
            $0.setAsDefault()
        }
        actionsMenu.addItem(.separator())
        add(String(localized: "Settings.ProfileList.Duplicate", defaultValue: "Duplicate Profile",
                   comment: "Menu item under the profile list in Settings: adds a copy of the selected profile")) {
            $0.duplicateProfile()
        }
        // As in the classic window.
        actionsMenu.items.last?.keyEquivalent = "="
        add(String(localized: "Settings.ProfileList.BulkCopy", defaultValue: "Bulk Copy from Selected Profile…",
                   comment: "Menu item under the profile list in Settings: copies chosen settings from the selected profile to others")) {
            [weak self] actions in
            guard let make = self?.makeBulkCopyController else {
                return
            }
            actions.bulkCopy(make: make)
        }
        actionsMenu.addItem(.separator())
        add(String(localized: "Settings.ProfileList.SaveAsJSON", defaultValue: "Save Profile as JSON…",
                   comment: "Menu item under the profile list in Settings: saves the selected profile to a JSON file")) {
            $0.saveProfileAsJSON()
        }
        add(String(localized: "Settings.ProfileList.SaveAllAsJSON", defaultValue: "Save All Profiles as JSON…",
                   comment: "Menu item under the profile list in Settings: saves every profile to a JSON file")) {
            $0.saveAllProfilesAsJSON()
        }
        actionsMenu.addItem(.separator())
        add(String(localized: "Settings.ProfileList.ImportJSON", defaultValue: "Import JSON Profiles…",
                   comment: "Menu item under the profile list in Settings: adds profiles from JSON files")) {
            $0.importJSONProfiles()
        }
    }

    @objc private func buttonClicked(_ sender: Any?) {
        press(Segment(rawValue: buttons.selectedSegment))
    }

    /// Does what clicking a segment does. (The actions segment shows its menu instead.)
    func press(_ segment: Segment?) {
        switch segment {
        case .add:
            actions?.addProfile()
        case .remove:
            actions?.removeProfile()
        case .actions:
            showActionsMenu()
        case nil:
            break
        }
    }

    /// In case a click on the actions segment reaches the action instead of opening its menu.
    private func showActionsMenu() {
        guard buttons.window != nil else {
            return
        }
        var x: CGFloat = 0
        for i in 0..<Segment.actions.rawValue {
            x += buttons.width(forSegment: i)
        }
        actionsMenu.popUp(positioning: nil, at: NSPoint(x: x, y: buttons.bounds.maxY + 4), in: buttons)
    }

    @objc private func tagsToggleClicked(_ sender: Any?) {
        guard let listView else {
            return
        }
        // Closing finishes after an animation; show where it's going now. The list reports
        // when it gets there.
        let opening = !listView.tagsVisible
        listView.toggleTags()
        tagsToggle.setSelected(opening, forSegment: 0)
    }

    /// − needs a profile it may remove, the menu a profile, and + no filter text (a new profile
    /// might not match it).
    private func updateButtons() {
        buttons.setEnabled(!(listView?.searchFieldHasText() ?? false), forSegment: Segment.add.rawValue)
        buttons.setEnabled(actions?.canRemove ?? false, forSegment: Segment.remove.rawValue)
        buttons.setEnabled(actions?.hasSelection ?? false, forSegment: Segment.actions.rawValue)
    }

    /// Whether a segment can be clicked.
    func isEnabled(_ segment: Segment) -> Bool {
        buttons.isEnabled(forSegment: segment.rawValue)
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

    private func updateTagsToggle() {
        tagsToggle.setSelected(listView?.tagsVisible ?? false, forSegment: 0)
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
        updateTagsToggle()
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

/// A view that offers its key equivalents to a menu that isn't in the menu bar, as a pop-up
/// button would for its own menu.
final class SettingsKeyEquivalentView: NSView {
    weak var keyEquivalentMenu: NSMenu?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let menu = keyEquivalentMenu {
            menu.update()
            if menu.performKeyEquivalent(with: event) {
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }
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
