//
//  SettingsWindowController.swift
//  iTerm2
//
//  The new Settings window (docs/settings-rewrite.md, “Window and navigation”), shown instead of
//  the classic one when the useNewSettingsWindow advanced setting is on. A sidebar shows one level
//  of SettingsNavigation.tree at a time: choosing a category replaces the list with its places,
//  and the categories above are stacked at the top as “‹ Parent” rows that go back. The page is
//  on the right, built the first time it's shown. Places whose pages haven't been converted show
//  a placeholder that opens the classic window there.
//

import AppKit

final class SettingsWindowController: NSWindowController {
    /// The width of a page (not counting the sidebar).
    static let pageWidth: CGFloat = 715
    static let sidebarWidth: CGFloat = 220
    private static let selectionKey = "NoSyncSettingsWindowSelection"

    private let tree: [SettingsCategory]
    /// Whether the selection and frame are saved (not in tests).
    private let persistent: Bool
    let sidebar: SettingsSidebarViewController
    let content: SettingsContentViewController
    /// For places only some profiles have, such as Profiles › Web.
    private let profileConditions: SettingsProfileConditionContext
    private static let profileKey = "NoSyncSettingsWindowProfile"
    /// Asks to open the classic window at a place.
    var openClassic: ((SettingsClassicLocation) -> Void)?

    /// `search` finds settings; by default, in the classic window's index.
    init(tree: [SettingsCategory], persistent: Bool = true, search: SettingsSearching? = nil,
         profileModel: ProfileModel = ProfileModel.sharedInstance()) {
        self.tree = tree
        self.persistent = persistent
        sidebar = SettingsSidebarViewController(tree: tree)
        content = SettingsContentViewController(profileModel: profileModel)
        profileConditions = SettingsProfileConditionContext(model: profileModel)
        let conditions = profileConditions
        // As in the classic window, search finds settings for the type of profile chosen.
        sidebar.search = search ?? ClassicSettingsSearch(tree: tree, profileTypes: { conditions.profileType ?? .all })
        let height: CGFloat = 600
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0,
                                                  width: Self.sidebarWidth + Self.pageWidth,
                                                  height: height),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered,
                              defer: true)
        window.titlebarAppearsTransparent = false
        window.isReleasedWhenClosed = false
        window.title = String(localized: "Settings.Window.Title",
                              defaultValue: "Settings",
                              comment: "Title of the new Settings window")
        super.init(window: window)
        window.delegate = self

        let split = NSSplitViewController()
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.canCollapse = false
        sidebarItem.minimumThickness = Self.sidebarWidth
        sidebarItem.maximumThickness = Self.sidebarWidth
        let contentItem = NSSplitViewItem(viewController: content)
        contentItem.minimumThickness = Self.pageWidth
        contentItem.maximumThickness = Self.pageWidth
        split.addSplitViewItem(sidebarItem)
        split.addSplitViewItem(contentItem)
        window.contentViewController = split
        // Fixed width, resizable height.
        window.setContentSize(NSSize(width: Self.sidebarWidth + Self.pageWidth, height: height))
        window.contentMinSize = NSSize(width: Self.sidebarWidth + Self.pageWidth, height: 300)
        window.contentMaxSize = NSSize(width: Self.sidebarWidth + Self.pageWidth, height: .greatestFiniteMagnitude)
        window.center()
        if persistent {
            window.setFrameAutosaveName("NoSyncNewSettingsWindow")
        }

        addDonateAccessory()

        sidebar.didSelect = { [weak self] place in
            self?.show(place)
        }
        sidebar.didChooseResult = { [weak self] result in
            self?.reveal(result)
        }
        content.openClassic = { [weak self] location in
            self?.openClassic?(location)
        }
        sidebar.isPlaceVisible = { [weak self] place in
            guard let self, let condition = place.visibleCondition else {
                return true
            }
            return condition.evaluate(in: self.profileConditions)
        }
        content.didSelectProfile = { [weak self] guid in
            self?.profileDidChange(guid)
        }
        // The chosen profile's type can change (its command, through the API or a dynamic profile
        // reload), and some places are only for some types.
        for name in [NSNotification.Name(kReloadAllProfiles), .reloadAddressBook] {
            profileObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
                [weak self] _ in
                self?.profilesDidChange()
            })
        }
        let savedProfile = persistent ? iTermUserDefaults.userDefaults().string(forKey: Self.profileKey) : nil
        content.profileList.select(guid: savedProfile)
        profileConditions.profileGuid = content.profileGuid
        lastProfileType = profileConditions.profileType
        let saved = persistent ? iTermUserDefaults.userDefaults().stringArray(forKey: Self.selectionKey) : nil
        sidebar.select(identifierPath: saved ?? [])
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    /// The place being shown.
    var selectedPlace: SettingsCategory? { content.place }

    /// Shows the place with this identifier path (outermost category first).
    func select(identifierPath: [String]) {
        sidebar.select(identifierPath: identifierPath)
    }

    /// The donate message at the right of the title bar, as in the classic window. Hiding it in
    /// either window hides it in both (DismissableLinkViewController).
    private(set) var donateAccessory: DonateViewController?

    /// Same as the classic window: titlebar accessories throw a constraint exception in debug
    /// builds on macOS 26.0 (FB20421695).
    static var allowsTitlebarAccessories: Bool {
#if ITERM_DEBUG
        if #available(macOS 26.1, *) {
        } else if #available(macOS 26, *) {
            return false
        }
#endif
        return true
    }

    private func addDonateAccessory() {
        guard let window else {
            return
        }
        guard Self.allowsTitlebarAccessories else {
            return
        }
        let vc = DonateViewController(maxTextWidth: Self.maxDonateTextWidth(windowWidth: window.frame.width,
                                                                             title: window.title,
                                                                             paths: Self.titlePaths(in: tree)))
        window.addTitlebarAccessoryViewController(vc)
        donateAccessory = vc
    }

    /// The widest donate message that leaves the title bar's text untruncated. Unlike the classic
    /// window's, the title isn't centered: “Settings – Pointer › General” starts just past the
    /// sidebar, and the path changes with the page, so this leaves room for the longest.
    static func maxDonateTextWidth(windowWidth: CGFloat, title: String, paths: [String]) -> CGFloat {
        let font = NSFont.titleBarFont(ofSize: 0)
        let widestPath = paths.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        let titleWidth = ("\(title) – " as NSString).size(withAttributes: [.font: font]).width + widestPath
        // The title's inset from the sidebar (15pt, and a point to spare).
        let titleInset: CGFloat = 16
        return windowWidth - sidebarWidth - titleInset - titleWidth - DonateViewController.overhead
    }

    /// The path to the page, such as “Pointer › General”, shown as the window's subtitle.
    static func titlePath(_ places: [SettingsCategory]) -> String {
        let separator = String(localized: "Settings.Window.PathSeparator",
                               defaultValue: " › ",
                               comment: "Between the parts of a path to a page in the Settings window's subtitle, as in “Pointer › General”")
        return places.map(\.title.string).joined(separator: separator)
    }

    /// The paths to every page and placeholder.
    static func titlePaths(in tree: [SettingsCategory], above: [SettingsCategory] = []) -> [String] {
        tree.flatMap { place -> [String] in
            if case .categories(let children) = place.content {
                return titlePaths(in: children, above: above + [place])
            }
            return [titlePath(above + [place])]
        }
    }

    /// Shows a search result's page with the setting highlighted, or, for a page that's still
    /// only in the classic window, its placeholder, whose button opens the classic window to the
    /// setting.
    func reveal(_ result: SettingsSearchResult) {
        sidebar.select(identifierPath: result.identifierPath)
        content.reveal(result)
    }

    // MARK: Find

    /// Find focuses the search field, as in the classic window. (Other find actions, such as Use
    /// Selection for Find, don't apply.)
    @objc func performFindPanelAction(_ sender: Any?) {
        guard canFocusSearchField(for: sender) else {
            DLog("Ignore find panel action from \(String(describing: sender))")
            return
        }
        sidebar.focusSearchField()
    }

    private func canFocusSearchField(for sender: Any?) -> Bool {
        if let item = sender as? NSValidatedUserInterfaceItem, item.tag != NSFindPanelAction.showFindPanel.rawValue {
            return false
        }
        return sidebar.search != nil
    }

    /// Text fields' field editor, which passes Find to this controller instead of claiming it.
    private lazy var fieldEditor = SettingsFieldEditor()

    func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? {
        client is NSTextField ? fieldEditor : nil
    }

    private var profileObservers = [NSObjectProtocol]()
    /// The chosen profile's type when places' visibility was last updated.
    private var lastProfileType: ProfileType?

    deinit {
        profileObservers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    /// Profiles changed. Only a change to the chosen profile's type matters here (this runs for
    /// every change, such as each step of a slider drag).
    private func profilesDidChange() {
        // A deleted chosen profile has no type. The list chooses another and says so.
        guard let guid = profileConditions.profileGuid,
              content.profileList.model.bookmark(withGuid: guid) != nil,
              profileConditions.profileType != lastProfileType else {
            return
        }
        lastProfileType = profileConditions.profileType
        sidebar.placeVisibilityDidChange()
    }

    /// A different profile was chosen: places only some profiles have may come or go, and
    /// search results are for its type.
    private func profileDidChange(_ guid: String?) {
        profileConditions.profileGuid = guid
        lastProfileType = profileConditions.profileType
        if persistent, let guid {
            iTermUserDefaults.userDefaults().set(guid, forKey: Self.profileKey)
        }
        sidebar.placeVisibilityDidChange()
    }

    private func show(_ location: SettingsSidebarViewController.Selection) {
        content.show(location.place, profileScoped: location.path.contains { $0.isProfileScoped })
        window?.subtitle = Self.titlePath(location.path)
        if persistent {
            iTermUserDefaults.userDefaults().set(location.identifierPath, forKey: Self.selectionKey)
        }
    }
}

extension SettingsWindowController: NSMenuItemValidation, NSWindowDelegate {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(performFindPanelAction(_:)) {
            return canFocusSearchField(for: menuItem)
        }
        return true
    }
}

/// A field editor that leaves Find to the window controller: a text view would claim it even
/// though it has no find panel, which disables Find while a text field is being edited (as the
/// classic window's iTermPrefsFieldEditor works around too).
final class SettingsFieldEditor: NSTextView {
    init() {
        super.init(frame: .zero)
        isFieldEditor = true
        isRichText = false
    }

    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        super.init(frame: frameRect, textContainer: container)
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    private var controller: SettingsWindowController? {
        usesFindBar || usesFindPanel ? nil : window?.windowController as? SettingsWindowController
    }

    override func performFindPanelAction(_ sender: Any?) {
        if let controller {
            controller.performFindPanelAction(sender)
            return
        }
        super.performFindPanelAction(sender)
    }

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(performFindPanelAction(_:)), let controller {
            return controller.validateMenuItem(menuItem)
        }
        return super.validateMenuItem(menuItem)
    }
}

private extension LocalizedStringResource {
    var string: String { String(localized: self) }
}

// MARK: - Sidebar

/// One level of the navigation tree at a time, with the categories above it as back rows.
final class SettingsSidebarViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    struct Selection {
        var place: SettingsCategory
        /// The categories above the place and the place, outermost first.
        var path: [SettingsCategory]
        var identifierPath: [String] { path.map(\.identifier) }
    }

    private let tree: [SettingsCategory]
    /// The categories entered, outermost first. The list shows the last one's places.
    private(set) var stack = [SettingsCategory]()
    private let backRows = NSStackView()
    /// Back rows removed by the last reload, kept until the next one: the one pressed is still
    /// running its action when it's removed.
    private var retiredBackRows = [NSView]()
    private let tableView = SettingsSidebarTableView()
    /// The path to the page shown, so returning to a category shows it again.
    private var shownPath = [String]()
    /// Set while the sidebar changes the table's selection itself, so that isn't taken as the
    /// user choosing a place.
    private var selectingProgrammatically = false
    var didSelect: ((Selection) -> Void)?

    // Search: the field at the top, and results in place of the navigation while it has a query.
    let searchField = NSSearchField()
    let results: SettingsSearchResultsViewController
    private var placesScrollView: NSScrollView?
    /// Finds settings. Nil turns search off.
    var search: SettingsSearching?
    var didChooseResult: ((SettingsSearchResult) -> Void)?
    var isSearching: Bool { !query.isEmpty }
    private var query: String {
        searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    init(tree: [SettingsCategory]) {
        self.tree = tree
        results = SettingsSearchResultsViewController(tree: tree)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    /// The places listed now.
    var places: [SettingsCategory] {
        guard let category = stack.last, case .categories(let children) = category.content else {
            return tree.filter(isVisible)
        }
        return children.filter(isVisible)
    }

    /// Whether a place is listed: some are only for some profiles (Profiles › Web is only for
    /// browser profiles).
    var isPlaceVisible: ((SettingsCategory) -> Bool)?

    private func isVisible(_ place: SettingsCategory) -> Bool {
        isPlaceVisible?(place) ?? true
    }

    /// The profile chosen changed, so places may have come or gone. If the page shown went, the
    /// first place in its category is shown instead.
    func placeVisibilityDidChange() {
        _ = view
        var level = tree
        var shownIsVisible = true
        for identifier in shownPath {
            guard let place = level.first(where: { $0.identifier == identifier }) else {
                break
            }
            shownIsVisible = shownIsVisible && isVisible(place)
            level = place.isCategory ? children(of: place) : []
        }
        if !shownIsVisible {
            select(identifierPath: shownPath)
        } else {
            let highlighted = highlightedPlace
            reload()
            if let highlighted, places.contains(where: { $0.identifier == highlighted.identifier }) {
                highlight(highlighted)
            }
        }
        if isSearching {
            updateSearch()
        }
    }

    /// Whether every place on an identifier path is listed.
    private func isPathVisible(_ result: SettingsSearchResult) -> Bool {
        var level = tree
        for identifier in result.identifierPath {
            guard let place = level.first(where: { $0.identifier == identifier }) else {
                return false
            }
            if !isVisible(place) {
                return false
            }
            level = children(of: place)
        }
        return true
    }

    private func children(of place: SettingsCategory) -> [SettingsCategory] {
        if case .categories(let children) = place.content {
            return children
        }
        return []
    }

    override func loadView() {
        backRows.orientation = .vertical
        backRows.alignment = .leading
        backRows.spacing = 2
        backRows.translatesAutoresizingMaskIntoConstraints = false

        tableView.style = .sourceList
        tableView.allowsEmptySelection = false
        tableView.headerView = nil
        tableView.rowSizeStyle = .default
        tableView.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("place")))
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(tableViewClicked(_:))
        tableView.onEnter = { [weak self] in
            self?.enterSelectedCategory()
        }
        tableView.onBack = { [weak self] in
            guard let self, !self.stack.isEmpty else {
                return
            }
            self.goBack(to: self.stack.count - 1)
        }
        let scrollView = NSScrollView()
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        // With “Always” show scroll bars, still none when there's nothing to scroll.
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        placesScrollView = scrollView

        // The field's placeholder is the system's localized “Search”.
        searchField.sendsSearchStringImmediately = true
        searchField.target = self
        searchField.action = #selector(searchFieldChanged(_:))
        searchField.delegate = self
        searchField.setAccessibilityIdentifier("settingsSearch")
        searchField.translatesAutoresizingMaskIntoConstraints = false

        addChild(results)
        let resultsView = results.view
        resultsView.translatesAutoresizingMaskIntoConstraints = false
        resultsView.isHidden = true
        results.didChoose = { [weak self] result in
            self?.didChooseResult?(result)
        }
        results.returnToSearchField = { [weak self] in
            guard let self else {
                return
            }
            self.view.window?.makeFirstResponder(self.searchField)
        }

        let view = NSView()
        view.addSubview(searchField)
        view.addSubview(backRows)
        view.addSubview(scrollView)
        view.addSubview(resultsView)
        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            searchField.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 10),
            searchField.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -10),
            backRows.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 8),
            backRows.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 10),
            backRows.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -10),
            scrollView.topAnchor.constraint(equalTo: backRows.bottomAnchor, constant: 4),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            resultsView.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 8),
            resultsView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            resultsView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            resultsView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        self.view = view
    }

    // MARK: Search

    @objc private func searchFieldChanged(_ sender: Any?) {
        updateSearch()
    }

    /// Searches for `query`, as typing it in the search field does, for tests.
    func setQuery(_ query: String) {
        _ = view
        searchField.stringValue = query
        updateSearch()
    }

    /// Shows the results for the query, or the navigation again once it's cleared.
    private func updateSearch() {
        let searching = isSearching && search != nil
        // The list is about to hide (the field's clear button can do that while it has focus).
        let focusNavigation = !searching && results.hasKeyboardFocus
        results.view.isHidden = !searching
        backRows.isHidden = searching
        placesScrollView?.isHidden = searching
        if searching, let search {
            // Not results in places the profile chosen doesn't have.
            results.show(search.results(for: query).filter(isPathVisible))
        } else {
            results.clear()
            // Back where the page shown is (a result may have moved there).
            reload()
            if let id = shownPath.dropFirst(stack.count).first,
               let place = places.first(where: { $0.identifier == id }) {
                highlight(place)
            }
            if focusNavigation {
                view.window?.makeFirstResponder(tableView)
            }
        }
    }

    /// Focuses the search field, as Find does.
    func focusSearchField() {
        guard let window = view.window else {
            return
        }
        if let editor = window.firstResponder as? NSText, editor.delegate === searchField {
            // Already editing it. Refocusing would end and restart editing.
            editor.selectAll(nil)
            return
        }
        window.makeFirstResponder(searchField)
    }

    /// In the search field, the down arrow moves to the results and Return chooses the first.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === searchField, isSearching else {
            return false
        }
        switch commandSelector {
        case #selector(NSResponder.moveDown(_:)):
            results.focusFirst()
            return true
        case #selector(NSResponder.insertNewline(_:)):
            results.choose(row: 0)
            return true
        default:
            return false
        }
    }

    /// Shows the place at `identifierPath`, entering its categories. Falls back to the first page
    /// if the path doesn't lead to a place (it may have been saved by a different version).
    func select(identifierPath: [String]) {
        _ = view
        var categories = [SettingsCategory]()
        var level = tree
        var place: SettingsCategory?
        for identifier in identifierPath {
            // Nothing is inside a page, so a path that goes on past one is wrong.
            if let found = place, !found.isCategory {
                place = nil
                break
            }
            guard let found = level.first(where: { $0.identifier == identifier }) else {
                place = nil
                break
            }
            if case .categories(let children) = found.content {
                categories.append(found)
                level = children
            }
            place = found
        }
        if let place, case .categories = place.content {
            enter(categories)
            return
        }
        if let place, !isVisible(place) || categories.contains(where: { !isVisible($0) }) {
            // Not for the profile chosen: the first place in the nearest category that is.
            let visibleCategories = Array(categories.prefix { isVisible($0) })
            if visibleCategories.isEmpty {
                stack = []
                reload()
                if let first = places.first {
                    choose(first)
                }
            } else {
                enter(visibleCategories)
            }
            return
        }
        if let place {
            stack = categories
            reload()
            choose(place)
            return
        }
        stack = []
        reload()
        if let first = places.first {
            choose(first)
        }
    }

    /// Enters `categories` (outermost first) and shows the page within them that's already
    /// shown, if any, or else the first.
    private func enter(_ categories: [SettingsCategory]) {
        stack = categories
        reload()
        let ids = categories.map(\.identifier)
        if shownPath.count > ids.count, Array(shownPath.prefix(ids.count)) == ids,
           let current = places.first(where: { $0.identifier == shownPath[ids.count] }) {
            if current.isCategory {
                // The page is further in; leave it shown and highlight the way to it.
                highlight(current)
            } else {
                choose(current)
            }
            return
        }
        if let first = places.first {
            choose(first)
        }
    }

    /// Chooses a place in the current list, as clicking it does: enters a category, or shows a
    /// page.
    func choose(_ place: SettingsCategory) {
        if case .categories = place.content {
            enter(stack + [place])
            return
        }
        highlight(place)
        let selection = Selection(place: place, path: stack + [place])
        guard selection.identifierPath != shownPath else {
            return
        }
        shownPath = selection.identifierPath
        didSelect?(selection)
    }

    private func highlight(_ place: SettingsCategory) {
        guard let row = places.firstIndex(where: { $0.identifier == place.identifier }) else {
            return
        }
        selectingProgrammatically = true
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        selectingProgrammatically = false
    }

    /// Return or the right arrow enters the highlighted category.
    private func enterSelectedCategory() {
        let row = tableView.selectedRow
        guard row >= 0, row < places.count, places[row].isCategory else {
            return
        }
        choose(places[row])
    }

    private func reload() {
        retiredBackRows = backRows.arrangedSubviews
        for view in retiredBackRows {
            backRows.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for (index, category) in stack.enumerated() {
            let format = String(localized: "Settings.Sidebar.Back",
                                defaultValue: "‹ %@",
                                comment: "A row at the top of the Settings sidebar that goes back to a category. %@ is the category, such as General.")
            let button = SettingsFormButton(title: String(format: format, String(localized: category.title)))
            button.isBordered = false
            button.contentTintColor = .controlAccentColor
            button.setAccessibilityIdentifier("back:" + category.identifier)
            button.setAccessibilityLabel(String(
                format: String(localized: "Settings.Sidebar.BackAccessibility",
                               defaultValue: "Back to %@",
                               comment: "VoiceOver label of a row at the top of the Settings sidebar that goes back to a category. %@ is the category, such as General."),
                String(localized: category.title)))
            button.onAction = { [weak self] in
                self?.goBack(to: index)
            }
            backRows.addArrangedSubview(button)
        }
        selectingProgrammatically = true
        tableView.reloadData()
        selectingProgrammatically = false
    }

    /// Goes back to the list holding the category at `index` in the stack, with the category
    /// highlighted. The page shown doesn't change.
    func goBack(to index: Int) {
        guard index < stack.count else {
            return
        }
        let category = stack[index]
        stack = Array(stack.prefix(index))
        reload()
        highlight(category)
        // The back row pressed is gone, so keyboard focus moves to the list.
        view.window?.makeFirstResponder(tableView)
    }

    /// The back rows' titles, outermost first.
    var backRowTitles: [String] {
        backRows.arrangedSubviews.compactMap { ($0 as? NSButton)?.title }
    }

    /// A click enters a category. (A page is shown when the selection changes.)
    @objc private func tableViewClicked(_ sender: Any?) {
        let row = tableView.clickedRow
        guard row >= 0, row < places.count, places[row].isCategory else {
            return
        }
        choose(places[row])
    }

    /// The user moved the selection, by clicking or with the keyboard. A page is shown; a
    /// category is only highlighted, so the arrow keys can move past it (Return, the right arrow
    /// or a click enters it).
    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = tableView.selectedRow
        guard !selectingProgrammatically, row >= 0, row < places.count, !places[row].isCategory else {
            return
        }
        choose(places[row])
    }

    /// Selects a row as the user would, for tests.
    func userSelect(row: Int) {
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    }

    /// The highlighted row's place.
    var highlightedPlace: SettingsCategory? {
        let row = tableView.selectedRow
        return row >= 0 && row < places.count ? places[row] : nil
    }

    /// Presses Return in the list, for tests.
    func pressReturn() {
        enterSelectedCategory()
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        places.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let place = places[row]
        let cell = NSTableCellView()
        let label = NSTextField(labelWithString: String(localized: place.title))
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        cell.textField = label
        var constraints = [
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -4),
        ]
        if let icon = place.icon, let image = NSImage(systemSymbolName: icon.rawValue, accessibilityDescription: nil) {
            let imageView = NSImageView(image: image)
            imageView.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(imageView)
            cell.imageView = imageView
            constraints += [
                imageView.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                imageView.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                imageView.widthAnchor.constraint(equalToConstant: 18),
                label.leadingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: 6),
            ]
        } else {
            constraints.append(label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4))
        }
        if case .categories = place.content,
           let image = NSImage(systemSymbolName: SFSymbol.chevronRight.rawValue, accessibilityDescription: nil) {
            // Choosing a category shows its places.
            let chevron = NSImageView(image: image)
            chevron.contentTintColor = .tertiaryLabelColor
            chevron.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(chevron)
            constraints += [
                chevron.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
                chevron.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                label.trailingAnchor.constraint(lessThanOrEqualTo: chevron.leadingAnchor, constant: -4),
            ]
        }
        NSLayoutConstraint.activate(constraints)
        cell.setAccessibilityIdentifier("place:" + place.identifier)
        return cell
    }
}

/// The sidebar's list, with keys for entering and leaving categories.
private final class SettingsSidebarTableView: NSTableView {
    var onEnter: (() -> Void)?
    var onBack: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        switch event.specialKey {
        case .carriageReturn?, .enter?, .rightArrow?:
            onEnter?()
        case .leftArrow?:
            onBack?()
        default:
            super.keyDown(with: event)
        }
    }
}

private extension SettingsCategory {
    var isCategory: Bool {
        if case .categories = content {
            return true
        }
        return false
    }
}

// MARK: - Content

/// The page being shown, or a placeholder for a page that's still only in the classic window.
/// Pages under Profiles have the list of profiles on their left, and edit the profile chosen
/// there.
final class SettingsContentViewController: NSViewController {
    private(set) var place: SettingsCategory?
    /// Pages already built, by identifier, so coming back to one doesn't build it again.
    private(set) var pages = [String: SettingsPageViewController]()
    private var current: NSViewController?
    var openClassic: ((SettingsClassicLocation) -> Void)?
    let profileList: SettingsProfileListViewController
    /// The profile chosen changed.
    var didSelectProfile: ((String?) -> Void)?
    private let profileColumn = NSStackView()
    private let pageArea = NSView()
    private let noProfile = NSTextField(labelWithString: String(
        localized: "Settings.ProfileList.NoneSelected",
        defaultValue: "No profile selected.",
        comment: "Shown in Settings in place of a page of profile settings when no profile is chosen in the list"))
    /// Whether the place shown is under Profiles.
    private(set) var isProfileScoped = false

    init(profileModel: ProfileModel = ProfileModel.sharedInstance()) {
        profileList = SettingsProfileListViewController(model: profileModel)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        addChild(profileList)
        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        separator.widthAnchor.constraint(equalToConstant: 1).isActive = true
        profileColumn.orientation = .horizontal
        profileColumn.spacing = 0
        profileColumn.alignment = .height
        profileColumn.setViews([profileList.view, separator], in: .leading)
        profileColumn.isHidden = true
        profileList.didSelect = { [weak self] guid in
            self?.profileDidChange(guid)
        }

        noProfile.textColor = .secondaryLabelColor
        noProfile.alignment = .center
        noProfile.isHidden = true
        noProfile.translatesAutoresizingMaskIntoConstraints = false
        pageArea.addSubview(noProfile)

        profileColumn.translatesAutoresizingMaskIntoConstraints = false
        pageArea.translatesAutoresizingMaskIntoConstraints = false
        let view = NSView()
        view.addSubview(profileColumn)
        view.addSubview(pageArea)
        // The page starts after the profile list when it's shown, else at the leading edge.
        pageAfterProfiles = pageArea.leadingAnchor.constraint(equalTo: profileColumn.trailingAnchor)
        pageAtLeadingEdge = pageArea.leadingAnchor.constraint(equalTo: view.leadingAnchor)
        NSLayoutConstraint.activate([
            profileColumn.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            // The list and its separator.
            profileColumn.widthAnchor.constraint(equalToConstant: SettingsProfileListViewController.width + 1),
            profileColumn.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            profileColumn.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            pageAtLeadingEdge!,
            pageArea.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            pageArea.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            pageArea.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            noProfile.centerXAnchor.constraint(equalTo: pageArea.centerXAnchor),
            noProfile.centerYAnchor.constraint(equalTo: pageArea.centerYAnchor),
        ])
        self.view = view
    }

    private var pageAfterProfiles: NSLayoutConstraint?
    private var pageAtLeadingEdge: NSLayoutConstraint?

    /// The profile chosen in the list.
    var profileGuid: String? { profileList.selectedGuid }

    /// Highlights a search result on the page shown (SettingsWindowController.reveal shows it
    /// first). A placeholder's button opens the classic window to the setting instead of the page.
    func reveal(_ result: SettingsSearchResult) {
        guard place?.identifier == result.identifierPath.last else {
            return
        }
        if let page = current as? SettingsPageViewController {
            if let binding = result.bindingIdentifier {
                page.highlight(nodeIdentifier: binding)
            }
        } else if let placeholder = current as? SettingsPlaceholderViewController {
            // With whichever profile is chosen when the button is pressed.
            placeholder.openClassic = { [weak self] in
                guard let self else {
                    return
                }
                self.openClassic?(self.classicLocation(.setting(result.key)))
            }
        }
    }

    /// The page or placeholder shown.
    var shown: NSViewController? { current }

    /// The classic window's place for a placeholder, with the profile chosen if it's under
    /// Profiles.
    private func classicLocation(_ location: SettingsClassicLocation) -> SettingsClassicLocation {
        guard isProfileScoped, let guid = profileGuid else {
            return location
        }
        return .inProfile(guid, location)
    }

    /// Shows a place. `profileScoped` says it's under Profiles, so the profile list is shown too.
    func show(_ place: SettingsCategory, profileScoped: Bool = false) {
        _ = view
        self.place = place
        isProfileScoped = profileScoped
        profileColumn.isHidden = !profileScoped
        pageAtLeadingEdge?.isActive = !profileScoped
        pageAfterProfiles?.isActive = profileScoped
        let next: NSViewController
        switch place.content {
        case .page(let type):
            if let existing = pages[type.identifier] {
                next = existing
            } else {
                let made = SettingsPageViewController(page: type.init(), profileModel: profileList.model)
                pages[type.identifier] = made
                next = made
            }
            if type.scope == .profile {
                (next as? SettingsPageViewController)?.select(profileGuid: profileGuid)
            }
        case .classic(let location):
            let placeholder = SettingsPlaceholderViewController(place: place)
            placeholder.openClassic = { [weak self] in
                guard let self else {
                    return
                }
                self.openClassic?(self.classicLocation(location))
            }
            next = placeholder
        case .categories:
            it_fatalError("\(place.identifier) is a category, not a page")
        }
        defer {
            updateNoProfile()
        }
        guard next !== current else {
            return
        }
        if let current {
            current.view.removeFromSuperview()
            current.removeFromParent()
        }
        addChild(next)
        next.view.translatesAutoresizingMaskIntoConstraints = false
        pageArea.addSubview(next.view)
        NSLayoutConstraint.activate([
            next.view.leadingAnchor.constraint(equalTo: pageArea.leadingAnchor),
            next.view.trailingAnchor.constraint(equalTo: pageArea.trailingAnchor),
            next.view.topAnchor.constraint(equalTo: pageArea.topAnchor),
            next.view.bottomAnchor.constraint(equalTo: pageArea.bottomAnchor),
        ])
        current = next
    }

    /// With no profile chosen, a page under Profiles has nothing to edit.
    private func updateNoProfile() {
        let none = isProfileScoped && profileGuid == nil
        noProfile.isHidden = !none
        current?.view.isHidden = none
    }

    private func profileDidChange(_ guid: String?) {
        if let page = current as? SettingsPageViewController, type(of: page.page).scope == .profile {
            page.select(profileGuid: guid)
        }
        updateNoProfile()
        didSelectProfile?(guid)
    }
}

/// Says a page is still only in the classic window, with a button that opens it there.
final class SettingsPlaceholderViewController: NSViewController {
    let place: SettingsCategory
    var openClassic: (() -> Void)?
    private(set) var button: SettingsFormButton?

    init(place: SettingsCategory) {
        self.place = place
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let message = NSTextField(wrappingLabelWithString: String(
            localized: "Settings.Placeholder.Message",
            defaultValue: "This page isn’t in the new Settings window yet.",
            comment: "Shown in the new Settings window in place of a page that's still only in the classic Settings window"))
        message.alignment = .center
        message.textColor = .secondaryLabelColor
        let button = SettingsFormButton(title: String(
            localized: "Settings.Placeholder.OpenClassic",
            defaultValue: "Open in Classic Settings",
            comment: "Button that opens the classic Settings window at the page that isn't in the new window yet"))
        button.bezelStyle = .rounded
        button.setAccessibilityIdentifier("openInClassicSettings")
        button.onAction = { [weak self] in
            self?.openClassic?()
        }
        self.button = button
        let stack = NSStackView(views: [message, button])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        let view = NSView()
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 40),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -40),
        ])
        self.view = view
    }
}
