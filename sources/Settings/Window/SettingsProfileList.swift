//
//  SettingsProfileList.swift
//  iTerm2
//
//  The list of profiles on the left of the new Settings window's content area, shown for pages
//  under Profiles (docs/settings-rewrite.md, “Window and navigation”). The pages edit the
//  profile chosen here. It's the classic window's ProfileListView, with its filter field and tags.
//  The filter field, the tags toggle and the buttons share a row above the list; the field takes
//  the whole row while it's being typed in.
//

import AppKit

final class SettingsProfileListViewController: NSViewController, ProfileListViewDelegate {
    /// Room for the filter field with the tags toggle and the buttons beside it.
    static let width: CGFloat = 270
    /// Between the column's edges and what's in it.
    private static let inset: CGFloat = 10

    /// The segments of the control after the tags toggle.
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
    /// Shows and hides the list of tags, after the filter field.
    let tagsToggle = NSSegmentedControl()
    /// +, − and the actions menu, after the tags toggle.
    let buttons = NSSegmentedControl()
    /// The menu of the actions segment.
    let actionsMenu = NSMenu()
    /// The profile chosen changed (nil when none is, as when the filter hides them all).
    var didSelect: ((String?) -> Void)?
    /// The add button added a profile, and chose it.
    var didAdd: (() -> Void)?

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
        // Here, the default profile's star is at the right of its row.
        listView.defaultStarAtTrailingEdge = true
        listView.translatesAutoresizingMaskIntoConstraints = false
        listView.setAccessibilityIdentifier("profileList")
        // One column each, so no headers.
        listView.tableView().headerView = nil
        listView.tagsTableView().headerView = nil
        // A plain list, like the sidebar, rather than a table in a box. (Not the source list
        // style: it sets each row's font, which would make a profile's line of tags as big as
        // its name and push it out of its row.)
        for table in [listView.tableView(), listView.tagsTableView()] {
            table?.backgroundColor = .clear
            if let scrollView = table?.enclosingScrollView {
                scrollView.borderType = .noBorder
                scrollView.drawsBackground = false
                // No scroll bar track when there's nothing to scroll. The scroll bars follow the
                // system's setting rather than always being overlay ones.
                scrollView.autohidesScrollers = true
            }
        }
        // Side by side, the tags and the profiles would share a narrow column.
        listView.tagsAbove = true
        // A line between the tags and the profiles.
        listView.tagsSplitView.dividerStyle = .thin
        self.listView = listView

        guard let searchField = listView.searchField else {
            it_fatalError("The profile list has no search field")
        }
        searchField.removeFromSuperview()
        listView.searchFieldPlacedElsewhere = true
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.setAccessibilityIdentifier("profileSearch")
        searchField.placeholderString = String(localized: "Settings.ProfileList.FilterPlaceholder",
                                               defaultValue: "Filter Profiles",
                                               comment: "Placeholder in the field above the profile list in Settings that filters which profiles are listed")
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

        // The tags toggle and the buttons, at the right of the row.
        let controls = NSStackView(views: [tagsToggle, buttons])
        controls.orientation = .horizontal
        controls.alignment = .centerY
        controls.spacing = Self.gap
        controls.translatesAutoresizingMaskIntoConstraints = false
        self.controls = controls
        // The field is in front, so it covers the controls as it grows over them.
        let bar = NSView()
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(controls)
        bar.addSubview(searchContainer)
        // The field ends before the controls, or at the end of the row while it's being typed
        // in. Animated (see updateSearchFieldExpansion).
        let searchTrailing = searchContainer.trailingAnchor.constraint(
            equalTo: bar.trailingAnchor, constant: -(controls.fittingSize.width + Self.gap))
        self.searchTrailing = searchTrailing
        // As tall as what's in it. Otherwise it stretches to give the profiles' split view what
        // it prefers, so dragging the tags smaller moves the list down instead of making it taller.
        let hug = bar.heightAnchor.constraint(equalToConstant: 0)
        hug.priority = .defaultLow
        NSLayoutConstraint.activate([
            searchContainer.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            searchTrailing,
            searchContainer.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            controls.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            controls.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            bar.heightAnchor.constraint(greaterThanOrEqualTo: searchContainer.heightAnchor),
            bar.heightAnchor.constraint(greaterThanOrEqualTo: controls.heightAnchor),
            hug,
        ])
        self.bar = bar

        let view = SettingsKeyEquivalentView()
        // A segment's menu doesn't handle its items' key equivalents (Duplicate Profile's ⌘=).
        view.keyEquivalentMenu = actionsMenu
        view.windowDidChange = { [weak self] window in
            self?.observeFirstResponder(of: window)
        }
        view.addSubview(bar)
        view.addSubview(listView)
        let barTop = bar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8)
        // The window lines the field up with the sidebar's search field instead, when it can.
        barTop.priority = NSLayoutConstraint.Priority.defaultLow
        NSLayoutConstraint.activate([
            // At least as wide as it was made; the Settings window's divider can widen it.
            view.widthAnchor.constraint(greaterThanOrEqualToConstant: Self.width),
            barTop,
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Self.inset),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Self.inset),
            listView.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 8),
            listView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Self.inset),
            listView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Self.inset),
            // Clear of the window's rounded bottom corners.
            listView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -Self.inset),
        ])
        self.view = view
    }

    // MARK: - The filter field taking the row

    private var firstResponderObservation: NSKeyValueObservation?
    /// Whether the filter field has the row to itself, the tags toggle and buttons hidden.
    private(set) var searchFieldExpanded = false

    private func observeFirstResponder(of window: NSWindow?) {
        firstResponderObservation = window?.observe(\.firstResponder, options: [.new]) { [weak self] _, _ in
            // Once the change is done: a field editor that's just become first responder
            // doesn't know its field yet.
            DispatchQueue.main.async {
                self?.updateSearchFieldExpansion()
            }
        }
        updateSearchFieldExpansion()
    }

    /// While the filter field is being typed in, it takes the row.
    private func updateSearchFieldExpansion() {
        let responder = view.window?.firstResponder
        let editing = searchField.map { field in
            responder === field || ((responder as? NSText)?.delegate as AnyObject?) === field
        } ?? false
        guard editing != searchFieldExpanded else {
            return
        }
        DLog("Filter field \(editing ? "takes" : "gives back") the row")
        searchFieldExpanded = editing
        guard let controls, let searchTrailing else {
            return
        }
        let trailing = editing ? 0 : -(controls.fittingSize.width + Self.gap)
        let animate = view.window?.isVisible == true && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard animate else {
            searchTrailing.constant = trailing
            controls.isHidden = editing
            controls.alphaValue = 1
            return
        }
        // The field grows over the controls as they fade, or shrinks back as they reappear.
        // Hidden once covered, so they can't be clicked or reached by VoiceOver.
        controls.isHidden = false
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            searchTrailing.animator().constant = trailing
            controls.animator().alphaValue = editing ? 0 : 1
        } completionHandler: { [weak self] in
            guard let self, self.searchFieldExpanded == editing else {
                return
            }
            controls.isHidden = editing
            controls.alphaValue = 1
        }
    }

    /// Between the field and the controls, and between the controls.
    private static let gap: CGFloat = 6
    /// The tags toggle and the buttons.
    private var controls: NSStackView?
    /// The field's trailing edge: before the controls, or at the end of the row.
    private var searchTrailing: NSLayoutConstraint?

    /// The search field on glass, where there is glass.
    private static func glass(around field: NSSearchField) -> NSView {
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView()
            glass.translatesAutoresizingMaskIntoConstraints = false
            // The field keeps its bezel's layout (see iTermBorderlessSearchFieldCell) without
            // drawing it: the glass is its background.
            let height = field.intrinsicContentSize.height
            (field.cell as? iTermBorderlessSearchFieldCell)?.drawsBezel = false
            field.drawsBackground = false
            field.focusRingType = .none
            field.translatesAutoresizingMaskIntoConstraints = false
            glass.contentView = field
            glass.cornerRadius = height / 2
            glass.heightAnchor.constraint(equalToConstant: height).isActive = true
            return glass
        }
        return field
    }

    private static func symbol(_ symbol: SFSymbol, _ description: String) -> NSImage? {
        NSImage(systemSymbolName: symbol.rawValue, accessibilityDescription: description)
    }

    /// The row above the list: the filter field, the tags toggle and the buttons.
    private(set) var bar: NSView?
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
        fixSegmentWidths()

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
        actionsMenu.addItem(.separator())
        // A global setting, here because its effect is on this list.
        actionsMenu.addItem(SettingsMenuItem(title: String(localized: "Settings.ProfileList.AddBonjourHosts",
                                                           defaultValue: "Add Bonjour Hosts to Profiles",
                                                           comment: "Menu item under the profile list in Settings, with a checkmark when on: hosts found on the local network with Bonjour get profiles"),
                                             isOn: { iTermPreferences.bool(forKey: kPreferenceKeyAddBonjourHostsToProfiles) }) {
            let on = !iTermPreferences.bool(forKey: kPreferenceKeyAddBonjourHostsToProfiles)
            DLog("Add Bonjour hosts: \(on)")
            iTermPreferences.setBool(on, forKey: kPreferenceKeyAddBonjourHostsToProfiles)
            // The classic window's panes update their controls on this.
            NotificationCenter.default.post(name: NSNotification.Name(kPreferenceDidChangeFromOtherPanel),
                                            object: nil,
                                            userInfo: [kPreferenceDidChangeFromOtherPanelKeyUserInfoKey: kPreferenceKeyAddBonjourHostsToProfiles])
        })
    }

    @objc private func buttonClicked(_ sender: Any?) {
        press(Segment(rawValue: buttons.selectedSegment))
    }

    /// Does what clicking a segment does. (The actions segment shows its menu instead.)
    func press(_ segment: Segment?) {
        switch segment {
        case .add:
            actions?.addProfile()
            didAdd?()
        case .remove:
            actions?.removeProfile()
        case .actions:
            showActionsMenu()
        case nil:
            break
        }
    }

    /// What search results for the Bonjour setting (in the actions menu) show.
    static let bonjourSearchIdentifier = "profileList.addBonjourHosts"

    /// Opens the actions menu, as when a click on the actions segment reaches the action instead
    /// of opening its menu, or search finds what's in it.
    func showActionsMenu() {
        guard buttons.window != nil else {
            return
        }
        actionsMenu.popUp(positioning: nil, at: actionsMenuLocation, in: buttons)
    }

    /// Where the actions menu opens, in the buttons' coordinates: below the actions segment.
    var actionsMenuLocation: NSPoint {
        // The segments' widths add up to the control's (fixSegmentWidths).
        let x = (0..<Segment.actions.rawValue).reduce(CGFloat(0)) { $0 + buttons.width(forSegment: $1) }
        // Below the control.
        let y = buttons.isFlipped ? buttons.bounds.maxY + 4 : buttons.bounds.minY - 4
        return NSPoint(x: x, y: y)
    }

    /// Gives each segment the width it autosizes to. An autosized segment's width(forSegment:) is
    /// 0, which leaves nothing to place the actions menu by. Each width is found from how much the
    /// control's width changes when that segment is given a known width.
    private func fixSegmentWidths() {
        let natural = buttons.intrinsicContentSize.width
        let known: CGFloat = 100
        let widths = (0..<buttons.segmentCount).map { segment -> CGFloat in
            buttons.setWidth(known, forSegment: segment)
            defer {
                buttons.setWidth(0, forSegment: segment)
            }
            return known - (buttons.intrinsicContentSize.width - natural)
        }
        DLog("Profile list segment widths: \(widths)")
        for (segment, width) in widths.enumerated() {
            buttons.setWidth(width, forSegment: segment)
        }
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
        // The profile being edited stays listed even if an edit (its name, its tags) means the
        // filter no longer matches it, until the filter changes.
        if listView.selectedGuid != nil {
            listView.lockSelection()
        }
        didSelect?(listView.selectedGuid)
    }

    func profileTableFilterDidChange(_ profileListView: ProfileListView!) {
        // The new filter applies to the profile being edited too, then it's kept listed while
        // edits might stop the filter matching it.
        if let profileListView {
            profileListView.unlockSelection()
            profileListView.reloadData()
            if profileListView.selectedGuid != nil {
                profileListView.lockSelection()
            }
        }
        updateButtons()
    }

    func profileTableTagsVisibilityDidChange(_ profileListView: ProfileListView!) {
        updateTagsToggle()
    }

    // Implementing this is what has Return in the filter field choose a lone match. Like the
    // classic window, choosing it is all that happens; a double click does nothing more.
    func profileTableRowSelected(_ profileTable: Any!) {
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

    func storedValue(of setting: SettingReference) -> Any? {
        switch setting.scope {
        case .global:
            return iTermUserDefaults.userDefaults().object(forKey: setting.name)
        case .profile:
            return profile?[setting.name]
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
    /// The view moved to another window, or out of one.
    var windowDidChange: ((NSWindow?) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        windowDidChange?(window)
    }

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

/// A menu item that runs a closure. With `isOn`, it shows a checkmark when that's true, checked
/// each time the menu opens.
final class SettingsMenuItem: NSMenuItem, NSMenuItemValidation {
    private let perform: () -> Void
    private let isOn: (() -> Bool)?

    init(title: String, isOn: (() -> Bool)? = nil, perform: @escaping () -> Void) {
        self.perform = perform
        self.isOn = isOn
        super.init(title: title, action: #selector(run(_:)), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    @objc private func run(_ sender: Any?) {
        perform()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if let isOn {
            menuItem.state = isOn() ? .on : .off
        }
        return true
    }
}
