//
//  SettingsWindowController.swift
//  iTerm2
//
//  The new Settings window (docs/settings-rewrite.md, “Window and navigation”), shown instead of
//  the classic one when the useNewSettingsWindow advanced setting is on. The sidebar is an
//  outline of SettingsNavigation.tree in which only the way to the selection is expanded.
//  Choosing a category selects the page last visited in it, or else its first page. Back and
//  forward buttons in the title bar go through the places selected, as in System Settings. The
//  page is on the right, built the first time it's shown. Places whose pages haven't been
//  converted show a placeholder that opens the classic window there.
//

import AppKit

final class SettingsWindowController: NSWindowController {
    /// Settings, or Edit Session, which edits one session's own profile (DECIDED 2026-12-01).
    enum Kind {
        case settings
        case editSession

        fileprivate var selectionKey: String {
            switch self {
            case .settings: "NoSyncSettingsWindowSelection"
            case .editSession: "NoSyncEditSessionWindowSelection"
            }
        }

        fileprivate var frameName: String {
            switch self {
            case .settings: "NoSyncNewSettingsWindow"
            case .editSession: "NoSyncNewEditSessionWindow"
            }
        }
    }

    /// The width of a page (not counting the sidebar) in Edit Session, which has no profile list.
    static let pageWidth: CGFloat = 715
    /// The width of a page beside the profile list in Settings.
    static let profilePageWidth: CGFloat = 514

    /// The width of the window's content beside the sidebar. Settings is wider than Edit Session,
    /// for the profile list beside pages under Profiles; other pages take its whole width.
    static func contentWidth(_ kind: Kind) -> CGFloat {
        switch kind {
        case .settings:
            profilePageWidth + SettingsProfileListViewController.width + SettingsContentViewController.separatorWidth
        case .editSession:
            pageWidth
        }
    }
    static let minimumSidebarWidth: CGFloat = 220

    /// Wide enough for every place's title in the sidebar, in the bold a selected row uses, at its
    /// level, with room for a scroller where scrollers take space (a mouse rather than a trackpad).
    /// Measured from the sidebar's cells: the outline indents 13 points a level from 12, a title's
    /// text starts 28 points into its cell, a category's chevron takes 20 more, and the outline
    /// ends 16 points past the cells.
    static func sidebarWidth(for tree: [SettingsCategory]) -> CGFloat {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        func widest(_ places: [SettingsCategory], level: Int) -> CGFloat {
            places.map { place -> CGFloat in
                let text = (String(localized: place.title) as NSString).size(withAttributes: [.font: font]).width
                var needed = 12 + 13 * CGFloat(level) + 28 + ceil(text) + 2 + 4 + 16
                if case .categories(let children) = place.content {
                    needed += 20
                    return max(needed, widest(children, level: level + 1))
                }
                return needed
            }.max() ?? 0
        }
        let scroller = NSScroller.preferredScrollerStyle == .legacy
            ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
            : 0
        return max(minimumSidebarWidth, ceil(widest(tree, level: 0) + scroller))
    }

    /// This window's sidebar's width (sidebarWidth(for:)).
    let sidebarWidth: CGFloat
    /// The height of the window's content when it opens without a saved frame: enough for the
    /// tallest page (Edit Session's General page) without scrolling.
    static let defaultHeight: CGFloat = 740

    let kind: Kind
    private let tree: [SettingsCategory]
    /// Whether the selection and frame are saved (not in tests).
    fileprivate let persistent: Bool
    /// Counts window resizes for pages, so a resize's end is ignored once another has started.
    private var resizeGeneration = 0
    /// The kind of page the window's width is for (see frameForRememberedWidth).
    fileprivate var widthKind: WidthKind?
    let sidebar: SettingsSidebarViewController
    let content: SettingsContentViewController
    /// For places only some profiles have, such as Profiles › Web.
    private let profileConditions: SettingsProfileConditionContext
    private static let profileKey = "NoSyncSettingsWindowProfile"
    /// Asks to open the classic window at a place.
    var openClassic: ((SettingsClassicLocation) -> Void)?

    /// The window is closing. Edit Session's controller is discarded then, as the classic Edit
    /// Session panel is.
    var didClose: (() -> Void)?

    /// The Settings window's title, which names the defaults suite when it isn't the standard
    /// one (as when run with `-suite`), as the classic window's does.
    static func settingsTitle(suiteName: String?) -> String {
        guard let suiteName, !suiteName.isEmpty else {
            return String(localized: "Settings.Window.Title",
                          defaultValue: "Settings",
                          comment: "Title of the new Settings window")
        }
        return String(localized: "Settings.Window.TitleWithSuite",
                      defaultValue: "Settings: \(suiteName)",
                      comment: "Title of the Settings window when iTerm2 uses a settings suite other than the standard one; the parameter is the suite’s name")
    }

    /// `search` finds settings; by default, in the tree's pages. Edit Session has no
    /// profile list: `edit(profileGuid:selectGeneral:)` says which profile it edits.
    init(tree: [SettingsCategory], kind: Kind = .settings, persistent: Bool = true,
         search: SettingsSearching? = nil, profileModel: ProfileModel = ProfileModel.sharedInstance()) {
        self.kind = kind
        self.tree = tree
        self.persistent = persistent
        sidebarWidth = Self.sidebarWidth(for: tree)
        sidebar = SettingsSidebarViewController(tree: tree)
        content = SettingsContentViewController(profileModel: profileModel,
                                                showsProfileList: kind == .settings)
        profileConditions = SettingsProfileConditionContext(model: profileModel)
        let conditions = profileConditions
        // As in the classic window, search finds settings for the type of profile chosen.
        let profileTypes = { conditions.profileType ?? .all }
        switch kind {
        case .settings:
            sidebar.search = search ?? PagesSettingsSearch(tree: tree, profileTypes: profileTypes)
        case .editSession:
            sidebar.search = search ?? PagesSettingsSearch(tree: tree, editingSession: true, profileTypes: profileTypes)
        }
        let height = Self.defaultHeight
        let contentWidth = Self.contentWidth(kind)
        let window = SettingsWindow(contentRect: NSRect(x: 0, y: 0,
                                                  width: sidebarWidth + contentWidth,
                                                  height: height),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered,
                              defer: true)
        window.titlebarAppearsTransparent = false
        window.isReleasedWhenClosed = false
        // Tab moves between controls in reading order. Pages are built in code with no key view
        // loop of their own, and they change as rows show and hide.
        window.autorecalculatesKeyViewLoop = true
        switch kind {
        case .settings:
            window.title = Self.settingsTitle(suiteName: iTermUserDefaults.customSuiteName())
        case .editSession:
            // The classic Edit Session panel's title, and its translations.
            window.title = String(localized: "PreferencePanel.EditSessionWindowTitle",
                                  defaultValue: "Edit Session",
                                  comment: "Window title when editing the current session's settings")
        }
        super.init(window: window)
        window.delegate = self
        window.keyEquivalentHandler = { [weak self] event in
            self?.handleKeyEquivalent(event) ?? false
        }
        content.profileList.didAdd = { [weak self] in
            self?.showNameOfAddedProfile()
        }

        let split = NSSplitViewController()
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.canCollapse = false
        sidebarItem.minimumThickness = sidebarWidth
        sidebarItem.maximumThickness = sidebarWidth
        let contentItem = NSSplitViewItem(viewController: content)
        // At least as wide as pages were made for; wider makes fields wider and wraps less.
        contentItem.minimumThickness = contentWidth
        split.addSplitViewItem(sidebarItem)
        split.addSplitViewItem(contentItem)
        window.contentViewController = split
        let width = sidebarWidth + contentWidth
        window.setContentSize(NSSize(width: width, height: height))
        window.contentMinSize = NSSize(width: width, height: SettingsContentViewController.minimumContentHeight)
        window.center()
        if persistent {
            window.setFrameAutosaveName(kind.frameName)
            // A frame saved when the window was narrower (as it was once fixed) grows to the
            // least width, keeping its place and height.
            let saved = window.contentRect(forFrameRect: window.frame)
            if saved.width < width {
                DLog("Saved frame is \(saved.width) wide; using \(width)")
                window.setContentSize(NSSize(width: width, height: saved.height))
            }
        }

        // The profile list's search field lines up with the sidebar's.
        if kind == .settings, let searchArea = content.profileList.searchArea {
            let aligned = searchArea.centerYAnchor.constraint(equalTo: sidebar.searchField.centerYAnchor)
            aligned.priority = .defaultHigh
            aligned.isActive = true
        }

        addNavigationToolbar()
        addDonateAccessory()
        addUnsavedSettingsAccessory()

        sidebar.didSelect = { [weak self] place in
            self?.show(place)
        }
        sidebar.historyDidChange = { [weak self] in
            self?.updateNavigationButtons()
        }
        sidebar.didChooseResult = { [weak self] result in
            self?.reveal(result)
        }
        content.openClassic = { [weak self] location in
            self?.openClassic?(location)
        }
        content.revealTarget = { [weak self] target in
            self?.reveal(target)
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
        // A session's own profile changes without those (it's in a model that doesn't post them):
        // its colors from escape sequences, its badge, or a script setting a property. The
        // session says so with its profile's guid, as the classic window hears it.
        profileObservers.append(NotificationCenter.default.addObserver(forName: NSNotification.Name(kSessionProfileDidChange),
                                                                       object: nil,
                                                                       queue: .main) { [weak self] notification in
            guard let self, let guid = notification.object as? String, guid == self.profileGuid else {
                return
            }
            DLog("Session profile \(guid) changed")
            self.profileDidChangeElsewhere()
        })
        if kind == .settings {
            let savedProfile = persistent ? iTermUserDefaults.userDefaults().string(forKey: Self.profileKey) : nil
            content.profileList.select(guid: savedProfile)
        }
        profileConditions.profileGuid = content.profileGuid
        lastProfileType = profileConditions.profileType
        let saved = persistent ? iTermUserDefaults.userDefaults().stringArray(forKey: kind.selectionKey) : nil
        sidebar.select(identifierPath: saved ?? [])
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    /// The place being shown.
    var selectedPlace: SettingsCategory? { content.place }

    // MARK: Edit Session

    /// The profile Edit Session edits (a session's own profile), or the one chosen in Settings'
    /// list.
    var profileGuid: String? { content.profileGuid }

    /// When Edit Session opens on its General page, typing goes to the session's name rather
    /// than to search: it's what's most often changed there.
    func focusSessionName() {
        guard kind == .editSession,
              let page = content.shown as? SettingsPageViewController,
              let field = page.form?.control(forNodeIdentifier: EditSessionGeneralPage.sessionNameIdentifier) else {
            return
        }
        DLog("Focus the session's name")
        window?.makeFirstResponder(field)
    }

    /// A profile was just added: shows its name, ready to be typed over, as the classic window
    /// does.
    func showNameOfAddedProfile() {
        guard let place = Self.place(forKey: KEY_NAME, in: tree) else {
            DLog("No place for the profile name")
            return
        }
        DLog("Show the added profile's name")
        sidebar.select(identifierPath: place.identifierPath)
        guard let page = content.shown as? SettingsPageViewController,
              let field = page.form?.control(for: SettingReference(ProfileKey<String>.name)) else {
            return
        }
        window?.makeFirstResponder(field)
    }

    /// Edits a session's own profile in Edit Session, at its General page if `selectGeneral`.
    func edit(profileGuid guid: String, session: SettingsEditedSession = SettingsEditedSession(),
              selectGeneral: Bool) {
        it_assert(kind == .editSession, "Only Edit Session edits a fixed profile")
        content.edit(profileGuid: guid, session: session)
        if selectGeneral, let general = tree.first {
            sidebar.select(identifierPath: [general.identifier])
        }
    }

    /// Shows a profile's hotkey window settings.
    func configureHotkey(profileGuid guid: String) {
        selectProfile(guid: guid)
        sidebar.select(identifierPath: ["profiles", ProfilesHotkeyPage.identifier])
    }

    /// Shows a profile's settings at its General page.
    func editProfile(guid: String) {
        selectProfile(guid: guid)
        sidebar.select(identifierPath: ["profiles", ProfilesGeneralPage.identifier])
    }

    /// Chooses the profile that profile pages edit, in the profile list.
    func selectProfile(guid: String) {
        it_assert(kind == .settings, "Only Settings chooses profiles")
        content.profileList.select(guid: guid)
        if content.profileList.selectedGuid != guid {
            // The list's search hid it.
            content.profileList.listView?.clearSearchField()
            content.profileList.select(guid: guid)
        }
    }

    /// Where a setting is in `tree`, by its key: the page with its control, or the page that
    /// edits it as a whole (such as Actions' table), or nil if no page has it (it's only in the
    /// classic window, or nowhere). A synthetic control or custom view whose id is the key counts,
    /// as in search.
    static func place(forKey key: String, in tree: [SettingsCategory]) -> SettingsKeyPlace? {
        for location in tree.flatMap(\.pages) {
            let nodes = location.page.init().define()
            var found: SettingsKeyPlace?
            nodes.walk { visit in
                guard found == nil else {
                    return
                }
                guard let binding = visit.node.binding else {
                    if visit.node.identifier == key {
                        found = SettingsKeyPlace(identifierPath: location.identifierPath,
                                                 nodeIdentifier: key,
                                                 scope: location.page.scope)
                    }
                    return
                }
                if let reference = binding.reference {
                    if reference.name == key {
                        found = SettingsKeyPlace(identifierPath: location.identifierPath,
                                                 nodeIdentifier: binding.identifier,
                                                 scope: reference.scope)
                    }
                } else if binding.identifier == key {
                    found = SettingsKeyPlace(identifierPath: location.identifierPath,
                                             nodeIdentifier: binding.identifier,
                                             scope: location.page.scope)
                }
            }
            if let found {
                return found
            }
            if let setting = nodes.editedSettings.first(where: { $0.name == key }) {
                return SettingsKeyPlace(identifierPath: location.identifierPath, nodeIdentifier: nil, scope: setting.scope)
            }
        }
        return nil
    }

    /// Shows the page with a setting, by its key, and highlights its control if it has one. A
    /// profile setting is shown for `profileGuid` if given (Settings only; Edit Session's
    /// profile is fixed), or else for the profile chosen. If there's no such profile (it was
    /// deleted), the page is shown for the profile chosen, without a highlight that would say
    /// it's the one meant. Returns false, doing nothing, if this window doesn't have it.
    @discardableResult
    func reveal(settingKey key: String, profileGuid: String? = nil) -> Bool {
        guard let place = Self.place(forKey: key, in: tree) else {
            DLog("No place for \(key)")
            return false
        }
        var highlights = true
        if place.scope == .profile, let profileGuid, kind == .settings {
            if content.profileList.model.bookmark(withGuid: profileGuid) != nil {
                selectProfile(guid: profileGuid)
            } else {
                DLog("No profile \(profileGuid) to reveal \(key) in")
                highlights = false
            }
        }
        DLog("Reveal \(key) at \(place)")
        sidebar.select(identifierPath: place.identifierPath)
        if highlights, let nodeIdentifier = place.nodeIdentifier {
            (content.shown as? SettingsPageViewController)?.highlight(nodeIdentifier: nodeIdentifier)
        }
        return true
    }

    /// Shows a profile's status bar settings and opens the status bar editor, at a component's
    /// settings if one is given, as the classic window does. Settings chooses `profileGuid`;
    /// Edit Session shows the profile it edits. With the status bar off, it only shows them.
    func configureStatusBar(componentIdentifier: String?, profileGuid: String?) {
        // As the classic window does: a sheet that's open (the key binding editor, a folder
        // chooser) is left alone, and the page under it isn't changed.
        guard window?.attachedSheet == nil else {
            DLog("A sheet is open; not configuring the status bar")
            return
        }
        guard reveal(settingKey: KEY_SHOW_STATUS_BAR, profileGuid: profileGuid),
              let page = content.shown as? SettingsPageViewController else {
            DLog("No status bar settings to show")
            return
        }
        // reveal shows the profile already chosen if `profileGuid` is gone, and the editor
        // mustn't change that one.
        if kind == .settings, let profileGuid, page.profileIdentifier != profileGuid {
            DLog("The profile \(profileGuid) is gone; not opening the status bar editor")
            return
        }
        guard page.value(of: SettingReference(ProfileKey<Bool>.showStatusBar)) as? Bool == true else {
            DLog("The status bar is off; not opening its editor")
            return
        }
        beginStatusBarConfiguration(page, componentIdentifier)
    }

    /// Opens the status bar editor. Replaceable for tests.
    var beginStatusBarConfiguration: (SettingsNodeContext, String?) -> Void = { context, componentIdentifier in
        StatusBarConfiguration.begin(in: context, componentIdentifier: componentIdentifier)
    }

    /// Settings and Edit Session can both be open, and open in the same place at first: moves
    /// this window down and right of `other` if it would cover it.
    func moveAside(from other: NSWindow?) {
        guard let window, let other, other.isVisible else {
            return
        }
        let bounds = (other.screen ?? NSScreen.main)?.visibleFrame
        let frame = Self.frame(window.frame, avoiding: other.frame, within: bounds)
        if frame != window.frame {
            DLog("Move \(kind) window aside from \(other.frame) to \(frame)")
            window.setFrame(frame, display: false)
        }
    }

    /// `frame`, moved down and right of `other` if their top-left corners are close together, or
    /// up and left if that would leave `bounds` (the screen's visible frame), or not at all if
    /// neither fits.
    static func frame(_ frame: NSRect, avoiding other: NSRect, within bounds: NSRect? = nil) -> NSRect {
        let step: CGFloat = 24
        guard abs(frame.minX - other.minX) < step, abs(frame.maxY - other.maxY) < step else {
            return frame
        }
        for direction: CGFloat in [1, -1] {
            let moved = frame.offsetBy(dx: other.minX + direction * step - frame.minX,
                                       dy: other.maxY - direction * step - frame.maxY)
            if bounds.map({ $0.contains(moved) }) ?? true {
                return moved
            }
        }
        return frame
    }

    /// The session's own values shown on Edit Session's General page changed (its tmux pane's
    /// title or window's name). Other pages don't show them.
    func sessionValuesDidChange() {
        content.sessionValuesDidChange()
    }

    /// The profile changed somewhere the page wouldn't hear of it (a session's own profile
    /// changes without a notification), so show its values again.
    func profileDidChangeElsewhere() {
        content.profileDidChangeElsewhere()
    }

    /// Shows the place with this identifier path (outermost category first).
    func select(identifierPath: [String]) {
        sidebar.select(identifierPath: identifierPath)
    }

    // MARK: Back and forward

    private static let navigationItemIdentifier = NSToolbarItem.Identifier("settingsNavigation")
    private static let optionsItemIdentifier = NSToolbarItem.Identifier("settingsOptions")

    private enum NavigationSegment: Int {
        case back, forward
    }
    /// Back and forward, at the left of the title bar, as in System Settings.
    let navigationControl = NSSegmentedControl()

    private func addNavigationToolbar() {
        guard let window else {
            return
        }
        navigationControl.segmentCount = 2
        navigationControl.trackingMode = .momentary
        navigationControl.segmentStyle = .separated
        let back = String(localized: "Settings.Window.Back",
                          defaultValue: "Back",
                          comment: "Button in the Settings window's title bar that goes back to the last page shown")
        let forward = String(localized: "Settings.Window.Forward",
                             defaultValue: "Forward",
                             comment: "Button in the Settings window's title bar that goes forward again after going back")
        for (segment, symbol, label) in [(NavigationSegment.back, SFSymbol.chevronLeft, back),
                                         (.forward, .chevronRight, forward)] {
            navigationControl.setImage(NSImage(systemSymbolName: symbol.rawValue, accessibilityDescription: label),
                                       forSegment: segment.rawValue)
            navigationControl.setToolTip(label, forSegment: segment.rawValue)
        }
        navigationControl.target = self
        navigationControl.action = #selector(navigationClicked(_:))
        navigationControl.setAccessibilityIdentifier("settingsNavigation")

        let toolbar = NSToolbar(identifier: "NoSyncSettingsWindowToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbarStyle = .unified
        window.toolbar = toolbar
        updateNavigationButtons()
    }

    @objc private func navigationClicked(_ sender: Any?) {
        switch NavigationSegment(rawValue: navigationControl.selectedSegment) {
        case .back:
            goBack()
        case .forward:
            goForward()
        case nil:
            break
        }
    }

    /// ⌘[ and ⌘] go back and forward, as in Safari and the Finder. (The main menu's items for
    /// them are about terminal windows, so they don't apply here.)
    private func handleKeyEquivalent(_ event: NSEvent) -> Bool {
        // Not Caps Lock, which doesn't change what the keys mean.
        guard event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
              window?.attachedSheet == nil else {
            return false
        }
        switch event.charactersIgnoringModifiers {
        case "[":
            DLog("Back")
            goBack()
            return true
        case "]":
            DLog("Forward")
            goForward()
            return true
        default:
            return false
        }
    }

    func goBack() {
        sidebar.back()
    }

    func goForward() {
        sidebar.forward()
    }

    private func updateNavigationButtons() {
        navigationControl.setEnabled(sidebar.canGoBack, forSegment: NavigationSegment.back.rawValue)
        navigationControl.setEnabled(sidebar.canGoForward, forSegment: NavigationSegment.forward.rawValue)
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
        // From the narrowest the window can be, since it can be made narrower than it is.
        let narrowest = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: window.contentMinSize.width, height: 100)).width
        let maxTextWidth = Self.maxDonateTextWidth(windowWidth: narrowest,
                                                   title: window.title,
                                                   paths: Self.titlePaths(in: tree),
                                                   navigationWidth: navigationControl.fittingSize.width + Self.optionsItemWidth,
                                                   sidebarWidth: sidebarWidth)
        let vc = DonateViewController(maxTextWidth: maxTextWidth)
        window.addTitlebarAccessoryViewController(vc)
        donateAccessory = vc
    }

    /// The indicator that settings loaded from a custom folder or URL have unsaved changes, with
    /// a menu to save them, as in the classic window. Not in Edit Session, as there.
    private(set) var unsavedSettingsAccessory: UserDefaultsUnsavedController?

    private func addUnsavedSettingsAccessory() {
        guard kind == .settings, Self.allowsTitlebarAccessories, UserDefaultsUnsavedController.allowed,
              let window else {
            return
        }
        let vc = UserDefaultsUnsavedController()
        // The toolbar makes the title bar taller than the classic window's.
        vc.alignsWithWindowButtons = true
        window.addTitlebarAccessoryViewController(vc)
        unsavedSettingsAccessory = vc
    }

    /// The widest donate message that leaves the title bar's text untruncated. Unlike the classic
    /// window's, the title isn't centered: it starts past the sidebar and the back and forward
    /// buttons, with the path to the place (“Pointer › General”) as its subtitle, which changes
    /// with the place, so this leaves room for the longest.
    static func maxDonateTextWidth(windowWidth: CGFloat, title: String, paths: [String],
                                   navigationWidth: CGFloat,
                                   sidebarWidth: CGFloat = minimumSidebarWidth) -> CGFloat {
        let font = NSFont.titleBarFont(ofSize: 0)
        // The subtitle's font is smaller; measuring it in the title's leaves some to spare.
        let widths = ([title] + paths).map { ($0 as NSString).size(withAttributes: [.font: font]).width }
        let titleWidth = widths.max() ?? 0
        // Around the back and forward buttons and the title.
        let insets: CGFloat = 40
        return windowWidth - sidebarWidth - navigationWidth - insets - titleWidth - DonateViewController.overhead
    }

    /// The path to the page, such as “Pointer › General”, as text. Under Profiles, the profile
    /// chosen follows Profiles: “Profiles › Default › General”.
    static func titlePath(_ places: [SettingsCategory], profileName: String? = nil) -> String {
        let separator = String(localized: "Settings.Window.PathSeparator",
                               defaultValue: " › ",
                               comment: "Between the parts of a path to a page in Settings, as in “Pointer › General”")
        var parts = places.map(\.title.string)
        if let profileName, let index = places.firstIndex(where: \.isProfileScoped) {
            parts.insert(profileName, at: index + 1)
        }
        return parts.joined(separator: separator)
    }

    /// The path to the place shown.
    private var shownPath = [SettingsCategory]()

    /// The name of the profile the pages under Profiles edit, where it's chosen from the list
    /// (Edit Session edits the session's).
    private var chosenProfileName: String? {
        guard kind == .settings,
              let guid = profileConditions.profileGuid,
              let profile = content.profileList.model.bookmark(withGuid: guid) else {
            return nil
        }
        return iTermProfilePreferences.string(forKey: KEY_NAME, inProfile: profile)
    }

    private func updateSubtitle() {
        window?.subtitle = Self.titlePath(shownPath, profileName: chosenProfileName)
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
    /// Shows the page with a setting's control (by its key, not a light or dark variant's) or a
    /// node, and highlights it, as a link on a page asks.
    func reveal(_ target: SettingsRevealTarget) {
        var found: (path: [String], identifier: String)?
        for location in tree.flatMap(\.pages) where found == nil {
            location.page.init().define().walk { visit in
                guard found == nil else {
                    return
                }
                switch target {
                case .setting(let setting):
                    if let binding = visit.node.binding, binding.reference == setting {
                        found = (location.identifierPath, binding.identifier)
                    }
                case .node(let identifier):
                    if visit.node.identifier == identifier {
                        found = (location.identifierPath, identifier)
                    }
                }
            }
        }
        guard let found else {
            DLog("Nowhere to reveal \(target)")
            return
        }
        DLog("Reveal \(found.identifier) at \(found.path)")
        sidebar.select(identifierPath: found.path)
        (content.shown as? SettingsPageViewController)?.highlight(nodeIdentifier: found.identifier)
    }

    func reveal(_ result: SettingsSearchResult) {
        sidebar.select(identifierPath: result.identifierPath)
        content.reveal(result, query: sidebar.query)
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
        // The chosen profile may have been renamed.
        updateSubtitle()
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
        updateSubtitle()
        if persistent, kind == .settings, let guid {
            iTermUserDefaults.userDefaults().set(guid, forKey: Self.profileKey)
        }
        // Places and search results depend only on the profile's type.
        guard profileConditions.profileType != lastProfileType else {
            return
        }
        lastProfileType = profileConditions.profileType
        sidebar.placeVisibilityDidChange()
    }

    private func show(_ location: SettingsSidebarViewController.Selection) {
        // The page first, already laid out at the width it will have, and then the window
        // resizes around it.
        let frame = frameForRememberedWidth(for: location.place)
        content.show(location.place, profileScoped: location.path.contains { $0.isProfileScoped })
        if let frame {
            resize(to: frame)
        }
        shownPath = location.path
        updateSubtitle()
        if persistent {
            iTermUserDefaults.userDefaults().set(location.identifierPath, forKey: kind.selectionKey)
        }
    }
}

extension SettingsWindowController: NSToolbarDelegate {
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.navigationItemIdentifier, Self.optionsItemIdentifier]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.navigationItemIdentifier, Self.optionsItemIdentifier]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        if itemIdentifier == Self.optionsItemIdentifier {
            return makeOptionsItem()
        }
        guard itemIdentifier == Self.navigationItemIdentifier else {
            return nil
        }
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.view = navigationControl
        item.isNavigational = true
        item.label = String(localized: "Settings.Window.BackForward",
                            defaultValue: "Back/Forward",
                            comment: "Name of the back and forward buttons in the Settings window's title bar")
        return item
    }
}

// MARK: Options menu

extension SettingsWindowController {
    /// Room the options menu takes in the title bar, for the donate message to leave.
    static let optionsItemWidth: CGFloat = 44

    /// A menu beside back and forward: the search's options, and (in Settings) switching to the
    /// classic window. Edit Session has no classic counterpart to switch to: it follows Settings.
    fileprivate func makeOptionsItem() -> NSToolbarItem {
        let title = String(localized: "Settings.Window.Options",
                           defaultValue: "Options",
                           comment: "Name of the menu in the Settings window's title bar with options such as showing indicators for non-default values")
        let menu = NSMenu(title: title)
        let indicators = NSMenuItem(title: String(localized: "PreferencePanel.ShowIndicatorsForNonDefaultValues",
                                                  defaultValue: "Show indicators for non-default values",
                                                  comment: "Search options menu item to show indicators for non-default values"),
                                    action: #selector(toggleIndicateNonDefaultValues(_:)),
                                    keyEquivalent: "")
        indicators.target = self
        menu.addItem(indicators)
        if kind == .settings {
            menu.addItem(.separator())
            let classic = NSMenuItem(title: String(localized: "Settings.Window.UseClassicSettings",
                                                   defaultValue: "Use Classic Settings",
                                                   comment: "Menu item in the new Settings window's title bar that switches to the classic Settings window"),
                                     action: #selector(switchToClassicWindow(_:)),
                                     keyEquivalent: "")
            classic.target = self
            menu.addItem(classic)
        }
        let item = NSMenuToolbarItem(itemIdentifier: Self.optionsItemIdentifier)
        item.menu = menu
        item.image = NSImage(systemSymbolName: SFSymbol.ellipsisCircle.rawValue, accessibilityDescription: title)
        item.label = title
        item.toolTip = title
        item.showsIndicator = false
        item.isNavigational = true
        return item
    }

    @objc fileprivate func toggleIndicateNonDefaultValues(_ sender: Any?) {
        sidebar.toggleIndicateNonDefaultValues(sender)
    }

    @objc fileprivate func switchToClassicWindow(_ sender: Any?) {
        SettingsRouter.switchToClassicWindow()
    }
}

extension SettingsWindowController: NSMenuItemValidation, NSWindowDelegate {
    func windowDidEndLiveResize(_ notification: Notification) {
        content.windowDidEndLiveResize()
        if persistent, let widthKind, let window {
            DLog("Remember width \(window.frame.width) for \(widthKind)")
            iTermUserDefaults.userDefaults().set(Double(window.frame.width), forKey: widthKind.key)
        }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(performFindPanelAction(_:)) {
            return canFocusSearchField(for: menuItem)
        }
        if menuItem.action == #selector(toggleIndicateNonDefaultValues(_:)) {
            return sidebar.validateMenuItem(menuItem)
        }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        content.commitPendingEdits()
        didClose?()
    }

    /// Shell › Close (⌘W), as in the classic window.
    @objc(closeCurrentSession:)
    func closeCurrentSession(_ sender: Any?) {
        DLog("Close \(kind) window")
        close()
    }

    /// Shell › Close Terminal Window (⇧⌘W). The classic window doesn't answer it.
    @objc(closeTerminalWindow:)
    func closeTerminalWindow(_ sender: Any?) {
        DLog("Close \(kind) window")
        close()
    }
}

/// A field editor that leaves Find to the window controller: a text view would claim it even
/// though it has no find panel, which disables Find while a text field is being edited (as the
/// classic window's iTermPrefsFieldEditor works around too).
/// Where a setting is in the new window (SettingsWindowController.place(forKey:in:)).
struct SettingsKeyPlace {
    /// The page.
    let identifierPath: [String]
    /// The control to highlight, or nil when the page as a whole edits the setting.
    let nodeIdentifier: String?
    let scope: SettingReference.Scope
}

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

/// The navigation tree as an outline in which only the way to the selection is expanded. Pages
/// are selected; choosing a category selects the page last visited in it, or else its first.
final class SettingsSidebarViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate, NSSearchFieldDelegate, NSMenuItemValidation {
    @objc func toggleIndicateNonDefaultValues(_ sender: Any?) {
        let on = !iTermPreferences.bool(forKey: kPreferenceKeyIndicateNonDefaultValues)
        DLog("Indicate non-default values: \(on)")
        iTermPreferences.setBool(on, forKey: kPreferenceKeyIndicateNonDefaultValues)
        NotificationCenter.default.post(name: NSNotification.Name(iTermPreferencesDidToggleIndicateNonDefaultValues), object: nil)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(toggleIndicateNonDefaultValues(_:)) {
            menuItem.state = iTermPreferences.bool(forKey: kPreferenceKeyIndicateNonDefaultValues) ? .on : .off
        }
        return true
    }

    struct Selection {
        var place: SettingsCategory
        /// The categories above the place and the place, outermost first.
        var path: [SettingsCategory]
        var identifierPath: [String] { path.map(\.identifier) }
    }

    /// A row of the outline: a place listed for the profile chosen. Rebuilt when places come or go.
    final class Node {
        let place: SettingsCategory
        /// The categories above the place and the place, outermost first.
        let path: [SettingsCategory]
        let children: [Node]

        init(place: SettingsCategory, path: [SettingsCategory], children: [Node]) {
            self.place = place
            self.path = path
            self.children = children
        }

        var identifierPath: [String] { path.map(\.identifier) }
        var selection: Selection { Selection(place: place, path: path) }

        static let spacerPrefix = "sidebar.gap:"
        /// A gap between groups of places.
        var isSpacer: Bool { place.identifier.hasPrefix(Self.spacerPrefix) }
    }

    private let tree: [SettingsCategory]
    private var roots = [Node]()
    private let outlineView = SettingsSidebarOutlineView()
    /// The selected place's identifier path.
    private(set) var selectedPath = [String]()
    /// Set while the sidebar changes the outline itself, so that isn't taken as the user choosing
    /// a place.
    private var changingOutline = false
    var didSelect: ((Selection) -> Void)?

    // History, for the back and forward buttons: the places selected.
    private var history = [[String]]()
    /// The current place's index in `history`.
    private var historyIndex = -1
    /// Whether back or forward became possible or impossible.
    var historyDidChange: (() -> Void)?
    var canGoBack: Bool { historyIndex > 0 }
    var canGoForward: Bool { historyIndex >= 0 && historyIndex < history.count - 1 }

    // Search: the field at the top, and results in place of the navigation while it has a query.
    let searchField = NSSearchField()
    let results: SettingsSearchResultsViewController
    private var placesScrollView: NSScrollView?
    /// Finds settings. Nil turns search off.
    var search: SettingsSearching? {
        didSet {
            if let searchObserver {
                NotificationCenter.default.removeObserver(searchObserver)
            }
            searchObserver = search.map { search in
                // A search being shown is run again when it may find something else.
                NotificationCenter.default.addObserver(forName: .settingsSearchIndexDidChange,
                                                       object: search,
                                                       queue: .main) { [weak self] _ in
                    guard let self, self.isSearching else {
                        return
                    }
                    self.updateSearch()
                }
            }
        }
    }
    private var searchObserver: NSObjectProtocol?
    var didChooseResult: ((SettingsSearchResult) -> Void)?
    var isSearching: Bool { !query.isEmpty }
    /// What's being searched for.
    var query: String {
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

    /// Whether a place is listed: some are only for some profiles (Profiles › Web is only for
    /// browser profiles).
    var isPlaceVisible: ((SettingsCategory) -> Bool)?

    private func isVisible(_ place: SettingsCategory) -> Bool {
        isPlaceVisible?(place) ?? true
    }

    private func buildNodes(_ places: [SettingsCategory], above: [SettingsCategory] = []) -> [Node] {
        var result = [Node]()
        var previousGroup: Int?
        for place in places.filter(isVisible) {
            // A gap between groups: a row that can't be chosen.
            if let group = place.sidebarGroup, let previousGroup, group != previousGroup {
                let spacer = SettingsCategory(identifier: Node.spacerPrefix + (above + [place]).map(\.identifier).joined(separator: "/"),
                                              title: LocalizedStringResource(stringLiteral: ""),
                                              content: .categories([]))
                result.append(Node(place: spacer, path: above + [spacer], children: []))
            }
            previousGroup = place.sidebarGroup
            let path = above + [place]
            result.append(Node(place: place, path: path, children: buildNodes(children(of: place), above: path)))
        }
        return result
    }

    private func children(of place: SettingsCategory) -> [SettingsCategory] {
        if case .categories(let children) = place.content {
            return children
        }
        return []
    }

    /// The listed node at an identifier path.
    private func node(at identifierPath: [String]) -> Node? {
        var level = roots
        var found: Node?
        for identifier in identifierPath {
            guard let next = level.first(where: { $0.place.identifier == identifier }) else {
                return nil
            }
            found = next
            level = next.children
        }
        return found
    }

    /// The place last visited in each category, by the category's identifier path.
    private var lastVisited = [[String]: String]()

    /// The page to select for a node: the node if it's a page, or for a category, the page last
    /// visited in it, or else its first. A category with nothing listed in it is selected itself.
    private func page(for node: Node) -> Node {
        guard node.place.isCategory else {
            return node
        }
        let remembered = lastVisited[node.identifierPath].flatMap { identifier in
            node.children.first { $0.place.identifier == identifier }
        }
        guard let child = remembered ?? node.children.first else {
            return node
        }
        return page(for: child)
    }

    private func firstPage(in nodes: [Node]) -> Node? {
        nodes.first.map(page(for:))
    }

    /// The page to select for an identifier path (see page(for:)): of the place there if it's
    /// listed, or else of the innermost listed category on the path (a place may not be for the
    /// profile chosen), or else the first page of all (a path saved by a different version may
    /// lead nowhere).
    private func resolve(_ identifierPath: [String]) -> Node? {
        if !identifierPath.isEmpty, let node = node(at: identifierPath) {
            return page(for: node)
        }
        var deepest: Node?
        var level = roots
        for identifier in identifierPath {
            guard let next = level.first(where: { $0.place.identifier == identifier }), next.place.isCategory else {
                break
            }
            deepest = next
            level = next.children
        }
        // Only when the path is right but for places not listed now.
        if let deepest, tree.containsPath(identifierPath) {
            return page(for: deepest)
        }
        return firstPage(in: roots)
    }

    /// The profile chosen changed, so places may have come or gone. If the place selected went,
    /// the first page in its category is selected instead.
    func placeVisibilityDidChange() {
        _ = view
        reloadNodes()
        // Nothing is selected yet (the window is choosing its profile before its place): leave
        // that to whoever selects the place, which may have been saved.
        guard !selectedPath.isEmpty else {
            return
        }
        if node(at: selectedPath) == nil, let replacement = resolve(selectedPath) {
            show(replacement)
            // Back shouldn't return to a place that isn't listed.
            replaceCurrentHistoryEntry()
        }
        if isSearching {
            updateSearch()
        }
    }

    /// Rebuilds the outline if the places listed changed.
    private func reloadNodes() {
        let rebuilt = buildNodes(tree)
        if !roots.isEmpty, Self.identifierPaths(rebuilt) == Self.identifierPaths(roots) {
            return
        }
        // The outline doesn't own its items: keep the old ones until it has let go of them.
        let old = roots
        roots = rebuilt
        changingOutline = true
        outlineView.reloadData()
        changingOutline = false
        withExtendedLifetime(old) {}
        // Not animated: everything was collapsed by the reload, and sliding it all back in would
        // look like a change.
        syncOutline(animated: false)
    }

    private static func identifierPaths(_ nodes: [Node]) -> [[String]] {
        nodes.flatMap { [$0.identifierPath] + identifierPaths($0.children) }
    }

    /// Whether every place on a search result's path is listed.
    private func isPathVisible(_ result: SettingsSearchResult) -> Bool {
        node(at: result.identifierPath) != nil
    }

    override func loadView() {
        outlineView.style = .sourceList
        outlineView.allowsEmptySelection = false
        outlineView.headerView = nil
        outlineView.rowSizeStyle = .default
        outlineView.floatsGroupRows = false
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("place"))
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.setAccessibilityIdentifier("settingsSidebar")
        outlineView.onMove = { [weak self] delta in
            self?.move(by: delta)
        }
        let scrollView = SettingsSidebarScrollView()
        scrollView.documentView = outlineView
        scrollView.hasVerticalScroller = true
        // With “Always” show scroll bars, still none when there's nothing to scroll (but its
        // room is kept).
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        placesScrollView = scrollView

        // The field's placeholder is the system's localized “Search”.
        searchField.sendsSearchStringImmediately = true
        // Scroll to follow typing (a search field made in code doesn't).
        searchField.cell?.isScrollable = true
        searchField.target = self
        searchField.action = #selector(searchFieldChanged(_:))
        searchField.delegate = self
        searchField.setAccessibilityIdentifier("settingsSearch")
        // As in the classic window's search field. (A plain item: the field copies the menu.)
        let searchMenu = NSMenu()
        let indicators = NSMenuItem(title: String(localized: "PreferencePanel.ShowIndicatorsForNonDefaultValues",
                                                  defaultValue: "Show indicators for non-default values",
                                                  comment: "Search options menu item to show indicators for non-default values"),
                                    action: #selector(toggleIndicateNonDefaultValues(_:)),
                                    keyEquivalent: "")
        indicators.target = self
        searchMenu.addItem(indicators)
        searchField.searchMenuTemplate = searchMenu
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
        view.addSubview(scrollView)
        view.addSubview(resultsView)
        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            searchField.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 10),
            searchField.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -10),
            scrollView.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 8),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            resultsView.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 8),
            resultsView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            resultsView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            resultsView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        self.view = view
        reloadNodes()
        scrollerStyleObserver = NotificationCenter.default.addObserver(
            forName: NSScroller.preferredScrollerStyleDidChangeNotification,
            object: nil,
            queue: .main) { [weak self] _ in
                self?.updateChevronMargins()
            }
    }

    private var scrollerStyleObserver: NSObjectProtocol?

    deinit {
        if let scrollerStyleObserver {
            NotificationCenter.default.removeObserver(scrollerStyleObserver)
        }
        if let searchObserver {
            NotificationCenter.default.removeObserver(searchObserver)
        }
        // Block observers stay registered until they're removed.
        keyObservers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    /// Where a chevron ends, from the row's trailing edge. With legacy scroll bars, their room
    /// (kept even while hidden) already sets the chevrons off from the edge, so they go right up
    /// to it; otherwise the image ends 6 points short. (The chevron's view has about 2 points
    /// on each side of the image, for room to turn.)
    static var chevronTrailingConstant: CGFloat {
        NSScroller.preferredScrollerStyle == .legacy ? 2 : -4
    }

    private func updateChevronMargins() {
        let constant = Self.chevronTrailingConstant
        for row in 0..<outlineView.numberOfRows {
            let cell = outlineView.view(atColumn: 0, row: row, makeIfNecessary: false) as? SettingsSidebarCellView
            cell?.chevronTrailing?.constant = constant
        }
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
        placesScrollView?.isHidden = searching
        if searching, let search {
            // Not results in places the profile chosen doesn't have.
            results.show(search.results(for: query).filter(isPathVisible))
        } else {
            results.clear()
            // Back where the place selected is (a result may have moved there).
            syncOutline()
            if focusNavigation {
                view.window?.makeFirstResponder(outlineView)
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

    // MARK: Selection

    /// Selects the place at `identifierPath`. For a category, that's the page last visited in it,
    /// or else its first. A path to a place that isn't listed selects the first page in its
    /// category (see resolve).
    func select(identifierPath: [String]) {
        _ = view
        guard let node = resolve(identifierPath) else {
            return
        }
        show(node)
        recordHistory()
    }

    /// Selects a node: expands the way to it, collapses the rest, and says so.
    private func show(_ node: Node) {
        // An animation under way ends against the selection it started for.
        finishRowAnimation()
        let changed = node.identifierPath != selectedPath
        selectedPath = node.identifierPath
        for depth in 1..<max(1, selectedPath.count) {
            lastVisited[Array(selectedPath.prefix(depth))] = selectedPath[depth]
        }
        // The page first: building it takes a moment, which would otherwise hold up the
        // sidebar's animation once it had started.
        if changed {
            didSelect?(node.selection)
        }
        syncOutline()
    }

    /// Expands the categories on the way to the selection (and the selection, if it's a
    /// category), collapses every other, and selects its row.
    ///
    /// Once the window is on screen, rows slide rather than jump: the rows that are going are
    /// covered up from the bottom as the ones that are coming are uncovered from the top, so
    /// everything below them moves together. (NSOutlineView's own animations move rows on
    /// different schedules, so text overlaps while they move, and don't animate collapsing.)
    private func syncOutline(animated: Bool = true) {
        finishRowAnimation()
        guard animated, outlineView.window?.isVisible == true,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            changingOutline = true
            // Select first: a category holding the selected row won't collapse.
            expandToSelection(outlineView)
            collapseOthers(outlineView)
            selectRowForSelection()
            changingOutline = false
            updateChevrons()
            scrollToSelection()
            return
        }
        let before = visibleNodes()
        let after = listedNodes(roots)
        let beforeIDs = Set(before.map(ObjectIdentifier.init))
        let afterIDs = Set(after.map(ObjectIdentifier.init))
        let arriving = after.filter { !beforeIDs.contains(ObjectIdentifier($0)) }
        let leaving = before.filter { !afterIDs.contains(ObjectIdentifier($0)) }
        // The coming rows start with no height, so expanding moves nothing yet.
        for node in arriving {
            heightFractions[ObjectIdentifier(node)] = 0
        }
        changingOutline = true
        expandToSelection(outlineView)
        changingOutline = false
        guard !arriving.isEmpty || !leaving.isEmpty else {
            updateChevrons()
            scrollToSelection()
            return
        }
        // Chevrons turn as their rows come or go.
        let turning = turningChevrons()
        for node in leaving {
            heightFractions[ObjectIdentifier(node)] = 1
        }
        // Lay out and draw the new page now. Its first frame is slow, and the animation would
        // otherwise lose that time and start most of the way through.
        outlineView.window?.displayIfNeeded()
        let arrivingRuns = Self.runs(of: arriving, in: after)
        let leavingRuns = Self.runs(of: leaving, in: before)
        rowAnimation = SettingsSidebarRowAnimation(duration: 0.25) { [weak self] progress in
            guard let self else {
                return
            }
            for run in arrivingRuns {
                reveal(run, progress)
            }
            for run in leavingRuns {
                reveal(run, 1 - progress)
            }
            for (chevron, from, to) in turning {
                chevron.openness = from + (to - from) * progress
            }
            noteHeights(of: arriving + leaving)
        } completion: { [weak self] in
            self?.rowAnimationDidFinish()
        }
    }

    /// Shows the top `fraction` of a run of rows as one block: the rows above the edge are whole,
    /// those below have no height, and only the one at the edge is cut off. (Growing every row a
    /// little at once would show a slice of each, mostly the blank above its text.)
    private func reveal(_ run: [Node], _ fraction: CGFloat) {
        for (node, height) in zip(run, Self.revealedHeights(count: run.count, fraction: fraction)) {
            heightFractions[ObjectIdentifier(node)] = height
        }
    }

    /// How much of each of `count` rows shows when the top `fraction` of them does.
    static func revealedHeights(count: Int, fraction: CGFloat) -> [CGFloat] {
        let edge = fraction * CGFloat(count)
        return (0..<count).map { min(1, max(0, edge - CGFloat($0))) }
    }

    /// Splits nodes into runs that are next to each other in `list`.
    private static func runs(of nodes: [Node], in list: [Node]) -> [[Node]] {
        let ids = Set(nodes.map(ObjectIdentifier.init))
        var runs = [[Node]]()
        var current = [Node]()
        for node in list {
            if ids.contains(ObjectIdentifier(node)) {
                current.append(node)
            } else if !current.isEmpty {
                runs.append(current)
                current = []
            }
        }
        if !current.isEmpty {
            runs.append(current)
        }
        return runs
    }

    /// The rows animating, by node, with how much of a row's height each has (0 to 1).
    private var heightFractions = [ObjectIdentifier: CGFloat]()
    private var rowAnimation: SettingsSidebarRowAnimation?

    /// Ends a row animation now, as if it had run to the end.
    private func finishRowAnimation() {
        rowAnimation?.finish()
    }

    private func rowAnimationDidFinish() {
        rowAnimation = nil
        // The rows that went have no height left, so collapsing them moves nothing.
        changingOutline = true
        collapseOthers(outlineView)
        selectRowForSelection()
        changingOutline = false
        let animated = heightFractions.keys
        heightFractions.removeAll()
        let rows = IndexSet((0..<outlineView.numberOfRows).filter { row in
            (outlineView.item(atRow: row) as? Node).map { animated.contains(ObjectIdentifier($0)) } ?? false
        })
        noteHeights(rows)
        scrollToSelection()
    }

    private func noteHeights(of nodes: [Node]) {
        noteHeights(IndexSet(nodes.map { outlineView.row(forItem: $0) }.filter { $0 >= 0 }))
    }

    private func noteHeights(_ rows: IndexSet) {
        guard !rows.isEmpty else {
            return
        }
        // Each step of the animation is set directly, without AppKit animating it again.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            outlineView.noteHeightOfRows(withIndexesChanged: rows)
        }
    }

    /// The rows listed now.
    private func visibleNodes() -> [Node] {
        (0..<outlineView.numberOfRows).compactMap { outlineView.item(atRow: $0) as? Node }
    }

    /// The rows listed once the categories on the way to the selection are open and the rest
    /// closed.
    private func listedNodes(_ nodes: [Node]) -> [Node] {
        nodes.flatMap { node -> [Node] in
            [node] + (isOpen(node) ? listedNodes(node.children) : [])
        }
    }

    /// Test hook: whether rows are growing or shrinking.
    var isAnimatingRows: Bool {
        rowAnimation != nil
    }

    /// Test hook: whether every row is its full height (no animation is under way).
    var rowsAreFullHeight: Bool {
        (0..<outlineView.numberOfRows).allSatisfy { row in
            outlineView.item(atRow: row).map { outlineView.rect(ofRow: row).height == fullHeight(of: $0) } ?? true
        }
    }

    /// The gap between groups of places.
    static let groupGap: CGFloat = 12

    private func fullHeight(of item: Any) -> CGFloat {
        (item as? Node)?.isSpacer == true ? Self.groupGap : outlineView.rowHeight
    }

    func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
        guard let node = item as? Node, let fraction = heightFractions[ObjectIdentifier(node)] else {
            return fullHeight(of: item)
        }
        // A row can't have no height at all.
        return max(0.1, fullHeight(of: node) * fraction)
    }

    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        (item as? Node)?.isSpacer != true
    }

    /// Titles dim while the window isn't key, but the selected one's. Set here, for every row,
    /// rather than left to drawing: rows drawn again later (for any reason) came back bright
    /// while others stayed dim.
    private func titleColor(selected: Bool) -> NSColor {
        (view.window?.isKeyWindow ?? true) || selected ? .labelColor : .secondaryLabelColor
    }

    private var keyObservers = [NSObjectProtocol]()

    override func viewDidAppear() {
        super.viewDidAppear()
        guard keyObservers.isEmpty, let window = view.window else {
            return
        }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            keyObservers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                self?.updateTitleColors()
            })
        }
        updateTitleColors()
    }

    private func updateTitleColors() {
        for row in 0..<outlineView.numberOfRows {
            guard let cell = outlineView.view(atColumn: 0, row: row, makeIfNecessary: false) as? NSTableCellView else {
                continue
            }
            cell.textField?.textColor = titleColor(selected: outlineView.selectedRowIndexes.contains(row))
        }
    }


    /// Expanded categories not on the way to the selection (not those inside them, which go
    /// with them).
    private func categoriesToCollapse(_ nodes: [Node]) -> [Node] {
        nodes.flatMap { node -> [Node] in
            guard node.place.isCategory else {
                return []
            }
            if selectedPath.starts(with: node.identifierPath) {
                return categoriesToCollapse(node.children)
            }
            return outlineView.isItemExpanded(node) ? [node] : []
        }
    }

    private func collapseOthers(_ outline: NSOutlineView) {
        for node in categoriesToCollapse(roots) {
            outline.collapseItem(node, collapseChildren: true)
        }
    }

    private func expandToSelection(_ outline: NSOutlineView) {
        func expand(_ nodes: [Node]) {
            for node in nodes where node.place.isCategory && selectedPath.starts(with: node.identifierPath) {
                if !outlineView.isItemExpanded(node) {
                    outline.expandItem(node)
                }
                expand(node.children)
            }
        }
        expand(roots)
        selectRowForSelection()
    }

    private func scrollToSelection() {
        guard let node = node(at: selectedPath) else {
            return
        }
        let row = outlineView.row(forItem: node)
        if row >= 0 {
            outlineView.scrollRowToVisible(row)
        }
    }

    private func selectRowForSelection() {
        guard let node = node(at: selectedPath) else {
            return
        }
        let row = outlineView.row(forItem: node)
        if row >= 0 {
            outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        updateTitleColors()
        guard !changingOutline, let node = outlineView.item(atRow: outlineView.selectedRow) as? Node else {
            return
        }
        show(page(for: node))
        recordHistory()
    }

    /// The up or down arrow: selects the next row in that direction, passing over the categories
    /// the selection is in (which would only select it again).
    func move(by delta: Int) {
        // Not through rows on their way out.
        finishRowAnimation()
        var row = outlineView.selectedRow + delta
        while row >= 0, row < outlineView.numberOfRows,
              let node = outlineView.item(atRow: row) as? Node,
              node.isSpacer || (node.place.isCategory && selectedPath.starts(with: node.identifierPath)) {
            // Nor gaps between groups, which can't be chosen.
            row += delta
        }
        guard row >= 0, row < outlineView.numberOfRows, let node = outlineView.item(atRow: row) as? Node else {
            return
        }
        show(page(for: node))
        recordHistory()
    }

    /// Selects a row as the user would, for tests.
    func userSelect(row: Int) {
        outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    }

    /// The selected place.
    var highlightedPlace: SettingsCategory? {
        node(at: selectedPath)?.place
    }

    /// The rows shown, as identifiers indented two spaces a level, for tests.
    var rows: [String] {
        (0..<outlineView.numberOfRows).compactMap { row in
            guard let node = outlineView.item(atRow: row) as? Node else {
                return nil
            }
            return String(repeating: "  ", count: outlineView.level(forRow: row)) + node.place.identifier
        }
    }

    var outlineViewForTesting: NSOutlineView? { outlineView }

    /// Whether a place is listed (whether or not its category is expanded).
    func isListed(_ identifierPath: [String]) -> Bool {
        node(at: identifierPath) != nil
    }

    // MARK: History

    private func recordHistory() {
        if historyIndex >= 0, historyIndex < history.count, history[historyIndex] == selectedPath {
            return
        }
        history = Array(history.prefix(historyIndex + 1))
        history.append(selectedPath)
        historyIndex = history.count - 1
        historyDidChange?()
    }

    /// Puts the place selected now in place of the current history entry (it went, and was
    /// replaced), dropping any steps that became repeats, so back and forward always go
    /// somewhere.
    private func replaceCurrentHistoryEntry() {
        guard historyIndex >= 0, historyIndex < history.count else {
            return
        }
        history[historyIndex] = selectedPath
        var deduplicated = [[String]]()
        var newIndex = 0
        for (i, entry) in history.enumerated() {
            if entry != deduplicated.last {
                deduplicated.append(entry)
            }
            if i == historyIndex {
                newIndex = deduplicated.count - 1
            }
        }
        history = deduplicated
        historyIndex = newIndex
        historyDidChange?()
    }

    /// Goes back to the place selected before.
    func back() {
        _ = view
        guard canGoBack else {
            return
        }
        historyIndex -= 1
        restoreHistory()
    }

    func forward() {
        _ = view
        guard canGoForward else {
            return
        }
        historyIndex += 1
        restoreHistory()
    }

    /// Selects the place at historyIndex, or what replaces it if it isn't listed now.
    private func restoreHistory() {
        if let node = resolve(history[historyIndex]) {
            show(node)
            replaceCurrentHistoryEntry()
        }
        historyDidChange?()
    }

    // MARK: NSOutlineViewDataSource

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        (item as? Node)?.children.count ?? roots.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        (item as? Node)?.children[index] ?? roots[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let node = item as? Node else {
            return false
        }
        return node.place.isCategory && !node.children.isEmpty
    }

    // MARK: NSOutlineViewDelegate

    private static let iconWidth: CGFloat = 18
    private static let iconGap: CGFloat = 6

    /// Only the selection expands and collapses categories (not the arrow keys, say).
    func outlineView(_ outlineView: NSOutlineView, shouldExpandItem item: Any) -> Bool {
        changingOutline
    }

    func outlineView(_ outlineView: NSOutlineView, shouldCollapseItem item: Any) -> Bool {
        changingOutline
    }

    /// The chevrons of the rows on screen whose category is opening or closing: how open each
    /// is now, and how open it's going to be. Only rows already on screen, so cells aren't made
    /// afresh (a new cell starts where it should be).
    private func turningChevrons() -> [(chevron: SettingsSidebarChevron, from: CGFloat, to: CGFloat)] {
        (0..<outlineView.numberOfRows).compactMap { row in
            guard let node = outlineView.item(atRow: row) as? Node,
                  let cell = outlineView.view(atColumn: 0, row: row, makeIfNecessary: false) as? SettingsSidebarCellView,
                  let chevron = cell.chevron else {
                return nil
            }
            let target: CGFloat = isOpen(node) ? 1 : 0
            return chevron.openness == target ? nil : (chevron, chevron.openness, target)
        }
    }

    /// Turns the chevrons to where they're going, without animating.
    private func updateChevrons() {
        for turning in turningChevrons() {
            turning.chevron.openness = turning.to
        }
    }

    /// Whether a place's row is open: a category on the way to the selection, or the selection.
    private func isOpen(_ node: Node) -> Bool {
        node.place.isCategory && selectedPath.starts(with: node.identifierPath)
    }

    private func cell(_ identifierPath: [String]) -> SettingsSidebarCellView? {
        guard let node = node(at: identifierPath) else {
            return nil
        }
        let row = outlineView.row(forItem: node)
        guard row >= 0 else {
            return nil
        }
        return outlineView.view(atColumn: 0, row: row, makeIfNecessary: false) as? SettingsSidebarCellView
    }

    /// Test hook: whether a place's row shows the chevron that says selecting it opens it, or nil
    /// if the row has no cell. Only rows already on screen, so the cell isn't made afresh.
    func showsChevron(_ identifierPath: [String]) -> Bool? {
        cell(identifierPath).map { $0.chevron != nil }
    }

    /// Test hook: whether a place's chevron points down (its category is open), or nil if its
    /// row has no cell or no chevron.
    func chevronPointsDown(_ identifierPath: [String]) -> Bool? {
        cell(identifierPath)?.chevron.map { $0.openness == 1 }
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? Node else {
            return nil
        }
        if node.isSpacer {
            let gap = NSView()
            gap.setAccessibilityElement(false)
            return gap
        }
        let place = node.place
        let cell = SettingsSidebarCellView()
        // While a row grows or shrinks (see syncOutline), its content stays put at the top and
        // is cut off below, rather than spilling onto the rows around it.
        if #available(macOS 14, *) {
            cell.clipsToBounds = true
        }
        let content = NSLayoutGuide()
        cell.addLayoutGuide(content)
        let label = NSTextField(labelWithString: String(localized: place.title))
        label.lineBreakMode = .byTruncatingTail
        label.textColor = titleColor(selected: outlineView.selectedRowIndexes.contains(outlineView.row(forItem: node)))
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        cell.textField = label
        var constraints = [
            content.topAnchor.constraint(equalTo: cell.topAnchor),
            content.heightAnchor.constraint(equalToConstant: outlineView.rowHeight),
            label.centerYAnchor.constraint(equalTo: content.centerYAnchor),
        ]
        if place.isCategory, !node.children.isEmpty,
           let image = NSImage(systemSymbolName: SFSymbol.chevronRight.rawValue, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold)) {
            // Says selecting it opens it (there are no disclosure triangles), and points down
            // once it's open.
            let chevron = SettingsSidebarChevron(image: image)
            chevron.translatesAutoresizingMaskIntoConstraints = false
            chevron.openness = isOpen(node) ? 1 : 0
            cell.addSubview(chevron)
            cell.chevron = chevron
            let trailing = chevron.trailingAnchor.constraint(equalTo: cell.trailingAnchor,
                                                             constant: Self.chevronTrailingConstant)
            cell.chevronTrailing = trailing
            constraints += [
                trailing,
                chevron.centerYAnchor.constraint(equalTo: content.centerYAnchor),
                label.trailingAnchor.constraint(lessThanOrEqualTo: chevron.leadingAnchor, constant: -4),
            ]
        } else {
            constraints.append(label.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -4))
        }
        if let icon = place.icon, let image = NSImage(systemSymbolName: icon.rawValue, accessibilityDescription: nil) {
            let imageView = NSImageView(image: image)
            imageView.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(imageView)
            cell.imageView = imageView
            constraints += [
                imageView.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                imageView.centerYAnchor.constraint(equalTo: content.centerYAnchor),
                imageView.widthAnchor.constraint(equalToConstant: Self.iconWidth),
                label.leadingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: Self.iconGap),
            ]
        } else {
            // Below the top level, places have no icons. Their text goes where an icon's would
            // be followed by text, so each level's text is a step right of its parent's.
            let leading = node.path.count > 1 ? Self.iconWidth + Self.iconGap + 4 : 4
            constraints.append(label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: leading))
        }
        NSLayoutConstraint.activate(constraints)
        cell.setAccessibilityIdentifier("place:" + place.identifier)
        return cell
    }
}

/// Runs a sidebar row animation: calls `step` each frame with how far along it is (0 to 1, eased),
/// then `completion`.
final class SettingsSidebarRowAnimation {
    /// Frames to run for. It steps a frame's worth each frame rather than following the clock,
    /// so a stall (the main thread busy with something else) doesn't make it skip ahead; but
    /// when frames come late it catches up, at most two frames' worth at a time, so a slow
    /// machine doesn't drag it out.
    private let frames: Int
    private var progress: CGFloat = 0
    private var start: CFTimeInterval?
    private let step: (CGFloat) -> Void
    private var completion: (() -> Void)?
    private var timer: Timer?

    init(duration: CFTimeInterval, step: @escaping (CGFloat) -> Void, completion: @escaping () -> Void) {
        frames = max(1, Int((duration * 60).rounded()))
        self.step = step
        self.completion = completion
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        // Also while the mouse is down.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    deinit {
        timer?.invalidate()
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let start = self.start ?? now
        self.start = start
        let frame = 1 / CGFloat(frames)
        let onTime = CGFloat((now - start) * 60 + 1) * frame
        progress = max(progress + frame, min(onTime, progress + 2 * frame))
        let t = progress
        if t >= 1 {
            finish()
            return
        }
        step(Self.ease(t))
    }

    /// Jumps to the end.
    func finish() {
        guard let completion else {
            return
        }
        self.completion = nil
        timer?.invalidate()
        timer = nil
        step(1)
        completion()
    }

    /// Fast, then slowing to a stop, so it moves as soon as it's clicked.
    private static func ease(_ t: CGFloat) -> CGFloat {
        1 - pow(1 - t, 3)
    }
}

/// The sidebar's scroll view. With legacy scroll bars, rows leave room for the scroll bar even
/// while it's hidden, so the chevrons don't move left when the list grows enough to scroll.
final class SettingsSidebarScrollView: NSScrollView {
    /// The room kept for a hidden scroll bar.
    var reservedScrollerWidth: CGFloat {
        guard scrollerStyle == .legacy, hasVerticalScroller,
              verticalScroller?.isHidden ?? true else {
            return 0
        }
        return NSScroller.scrollerWidth(for: verticalScroller?.controlSize ?? .regular, scrollerStyle: .legacy)
    }

    override func tile() {
        super.tile()
        let reserved = reservedScrollerWidth
        guard reserved > 0 else {
            return
        }
        var frame = contentView.frame
        frame.size.width = max(0, frame.width - reserved)
        if userInterfaceLayoutDirection == .rightToLeft {
            frame.origin.x += reserved
        }
        contentView.frame = frame
    }
}

/// A row in the sidebar: a place's icon and title, and for a category, a chevron.
final class SettingsSidebarCellView: NSTableCellView {
    var chevron: SettingsSidebarChevron?
    var chevronTrailing: NSLayoutConstraint?
}

/// A category's chevron: pointing right while it's closed, down while it's open, and turning
/// in between.
final class SettingsSidebarChevron: NSView {
    private let imageView: NSImageView

    /// 0 when closed (pointing right), 1 when open (pointing down).
    var openness: CGFloat = 0 {
        didSet {
            placeImage()
        }
    }

    init(image: NSImage) {
        imageView = NSImageView(image: image)
        imageView.contentTintColor = .tertiaryLabelColor
        super.init(frame: NSRect(origin: .zero, size: image.size))
        addSubview(imageView)
        placeImage()
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    /// Room for the image pointing either way.
    override var intrinsicContentSize: NSSize {
        let size = imageView.image?.size ?? .zero
        let side = max(size.width, size.height)
        return NSSize(width: side, height: side)
    }

    override func layout() {
        super.layout()
        placeImage()
    }

    private func placeImage() {
        let size = imageView.image?.size ?? .zero
        // A frame set while turned would be the turned image's bounding box.
        imageView.frameCenterRotation = 0
        imageView.frame = NSRect(x: ((bounds.width - size.width) / 2).rounded(),
                                 y: ((bounds.height - size.height) / 2).rounded(),
                                 width: size.width,
                                 height: size.height)
        // Clockwise, from right to down.
        imageView.frameCenterRotation = (isFlipped ? 90 : -90) * openness
    }
}

/// The sidebar's outline, without disclosure triangles: selecting a category is the only way to
/// expand it. (Hiding them through the delegate's shouldShowOutlineCellForItem would also stop
/// the sidebar from collapsing categories.)
final class SettingsSidebarOutlineView: NSOutlineView {
    /// The up or down arrow (-1 or 1). The sidebar moves the selection itself: the row next to
    /// the selection may be a category it's in, which would select the same page again.
    var onMove: ((Int) -> Void)?

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch event.specialKey {
        case .upArrow? where modifiers.isEmpty:
            onMove?(-1)
        case .downArrow? where modifiers.isEmpty:
            onMove?(1)
        default:
            super.keyDown(with: event)
        }
    }

    override func frameOfOutlineCell(atRow row: Int) -> NSRect {
        .zero
    }

    /// Rows start where the triangle would have been, rather than leaving room for it. Every
    /// row leaves the same room (leaves too, so they line up with categories), so this takes
    /// the width of the first triangle there is.
    override func frameOfCell(atColumn column: Int, row: Int) -> NSRect {
        var frame = super.frameOfCell(atColumn: column, row: row)
        let reclaimed = min(triangleWidth, frame.minX)
        frame.origin.x -= reclaimed
        frame.size.width += reclaimed
        return frame
    }

    private var triangleWidth: CGFloat {
        for row in 0..<numberOfRows {
            let width = super.frameOfOutlineCell(atRow: row).width
            if width > 0 {
                return width
            }
        }
        return 0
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

private extension Array where Element == SettingsCategory {
    /// Whether every identifier on the path names a place inside the one before (listed or not).
    func containsPath(_ identifierPath: [String]) -> Bool {
        var level = self
        for (index, identifier) in identifierPath.enumerated() {
            guard let place = level.first(where: { $0.identifier == identifier }) else {
                return false
            }
            if case .categories(let children) = place.content {
                level = children
            } else {
                return index == identifierPath.count - 1
            }
        }
        return true
    }
}

// MARK: - Content

/// The page being shown, or a placeholder for a page that's still only in the classic window.
/// Pages under Profiles have the list of profiles on their left, and edit the profile chosen
/// there.
final class SettingsContentViewController: NSViewController {
    /// The line between the profile list and the page.
    static let separatorWidth: CGFloat = 1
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

    /// Whether pages under Profiles have the list to choose a profile from (Settings), or edit
    /// one given profile (Edit Session).
    let showsProfileList: Bool
    /// The profile edited when there's no list.
    private var fixedProfileGuid: String?
    /// The session whose profile that is.
    private var editedSession: SettingsEditedSession?

    init(profileModel: ProfileModel = ProfileModel.sharedInstance(), showsProfileList: Bool = true) {
        profileList = SettingsProfileListViewController(model: profileModel)
        self.showsProfileList = showsProfileList
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        profileColumn.orientation = .horizontal
        profileColumn.spacing = 0
        profileColumn.alignment = .height
        profileColumn.isHidden = true
        if showsProfileList {
            addChild(profileList)
            let separator = SettingsVerticalSeparator()
            separator.translatesAutoresizingMaskIntoConstraints = false
            separator.widthAnchor.constraint(equalToConstant: Self.separatorWidth).isActive = true
            // Dragging it gives the list more room, or the page.
            separator.willDrag = { [weak self] in
                guard let self else {
                    return
                }
                self.widthWhenDragStarted = self.profileColumn.frame.width
            }
            separator.didDrag = { [weak self] offset in
                self?.resizeProfileColumn(offsetFromStart: offset)
            }
            separator.didFinishDragging = { [weak self] in
                self?.saveProfileColumnWidth()
            }
            // The list takes the column's width, which the divider changes.
            profileColumn.distribution = .fill
            profileList.view.setContentHuggingPriority(.init(249), for: .horizontal)
            separator.setContentHuggingPriority(.required, for: .horizontal)
            profileColumn.addArrangedSubview(profileList.view)
            profileColumn.addArrangedSubview(separator)
            profileList.didSelect = { [weak self] guid in
                self?.profileDidChange(guid)
            }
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

            profileColumn.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            profileColumn.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            pageAtLeadingEdge!,
            pageArea.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            pageArea.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            pageArea.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            noProfile.centerXAnchor.constraint(equalTo: pageArea.centerXAnchor),
            noProfile.centerYAnchor.constraint(equalTo: pageArea.centerYAnchor),
        ])
        // The list and its separator: as wide as it was made to be, or more, leaving room for a
        // page at least as wide as profile pages were made to be. Only while it's shown.
        profileColumnWidthAtMost = profileColumn.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor,
                                                                        constant: -SettingsWindowController.profilePageWidth)
        self.view = view
    }

    private var profileColumnWidthAtMost: NSLayoutConstraint?

    /// The profile column's width constraints apply only while it's shown, so a hidden one
    /// doesn't make the window wider.
    private func setProfileColumnShown(_ shown: Bool) {
        profileColumn.isHidden = !shown
        profileColumnWidth.isActive = shown
        profileColumnWidthAtMost?.isActive = shown
    }

    /// The profile list and its separator's least width (as it was made to be).
    static let minimumProfileColumnWidth = SettingsProfileListViewController.width + separatorWidth
    private static let profileColumnWidthKey = "NoSyncSettingsProfileListWidth"

    /// The profile column's width, which dragging its separator changes.
    private lazy var profileColumnWidth: NSLayoutConstraint = {
        let saved = CGFloat(iTermUserDefaults.userDefaults().double(forKey: Self.profileColumnWidthKey))
        let constraint = profileColumn.widthAnchor.constraint(equalToConstant: max(Self.minimumProfileColumnWidth, saved))
        // The page keeps at least its own width, before the list gets what it asked for; and
        // the list never makes the window wider or stops it getting narrower (window sizing
        // wins above windowSizeStayPut).
        constraint.priority = .init(NSLayoutConstraint.Priority.windowSizeStayPut.rawValue - 1)
        return constraint
    }()


    /// The column's width when the divider's drag began.
    private var widthWhenDragStarted: CGFloat?

    /// From the width when the drag began, so the divider stays under the mouse, even after
    /// going past either limit and back.
    private func resizeProfileColumn(offsetFromStart offset: CGFloat) {
        let start = widthWhenDragStarted ?? profileColumn.frame.width
        let widest = view.bounds.width - SettingsWindowController.profilePageWidth
        let width = min(max(Self.minimumProfileColumnWidth, start + offset),
                        max(Self.minimumProfileColumnWidth, widest))
        profileColumnWidth.constant = width
    }

    private func saveProfileColumnWidth() {
        widthWhenDragStarted = nil
        // What was asked for: the frame may not have caught up yet.
        DLog("Profile list width \(profileColumnWidth.constant)")
        iTermUserDefaults.userDefaults().set(Double(profileColumnWidth.constant), forKey: Self.profileColumnWidthKey)
    }

    /// A page asked to show a setting or node, perhaps on another page.
    var revealTarget: ((SettingsRevealTarget) -> Void)?
    private var pageAfterProfiles: NSLayoutConstraint?
    private var pageAtLeadingEdge: NSLayoutConstraint?

    /// The profile chosen in the list, or the one given when there's no list.
    var profileGuid: String? { showsProfileList ? profileList.selectedGuid : fixedProfileGuid }

    /// Edits this session's profile, when there's no list to choose one from.
    func edit(profileGuid guid: String, session: SettingsEditedSession) {
        it_assert(!showsProfileList, "The profile list chooses the profile")
        _ = view
        guard guid != fixedProfileGuid || session.scope !== editedSession?.scope
                || session.isTmux != editedSession?.isTmux else {
            // Opened again for the same session: show its values again, as the classic window
            // does, since some (the tab and window titles) change without telling it.
            profileDidChangeElsewhere()
            return
        }
        fixedProfileGuid = guid
        editedSession = session
        profileDidChange(guid)
    }

    /// Edit Session's General page shows the session's own values; refreshes it if it's shown.
    func sessionValuesDidChange() {
        if let page = current as? SettingsPageViewController, page.page is EditSessionGeneralPage {
            page.profileDidChangeElsewhere()
        }
    }

    /// Stores edits in progress on the page shown.
    func commitPendingEdits() {
        (current as? SettingsPageViewController)?.commitPendingEdits()
    }

    /// Shows the edited profile's values again on the page shown. (Others catch up when shown.)
    func profileDidChangeElsewhere() {
        (current as? SettingsPageViewController)?.profileDidChangeElsewhere()
    }

    /// Highlights a search result on the page shown (SettingsWindowController.reveal shows it
    /// first). A placeholder's button opens the classic window to the setting instead of the page.
    func reveal(_ result: SettingsSearchResult, query: String) {
        guard place?.identifier == result.identifierPath.last else {
            return
        }
        if result.bindingIdentifier == SettingsProfileListViewController.bonjourSearchIdentifier {
            // Once the page is shown: the menu tracks until it's closed.
            DispatchQueue.main.async { [weak self] in
                self?.profileList.showActionsMenu()
            }
            return
        }
        if let page = current as? SettingsPageViewController {
            if let binding = result.bindingIdentifier {
                page.highlight(nodeIdentifier: binding)
            }
            // A page with a search of its own (Advanced) searches for the same thing.
            page.revealSearchResult(key: result.key, query: query)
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
    /// A category shows nothing (not even the profile list) until a page in it is chosen.
    func show(_ place: SettingsCategory, profileScoped: Bool = false) {
        _ = view
        self.place = place
        if case .categories = place.content {
            isProfileScoped = false
            setProfileColumnShown(false)
            pageAtLeadingEdge?.isActive = true
            pageAfterProfiles?.isActive = false
            if let current {
                // Store what's being typed before the page goes.
                (current as? SettingsPageViewController)?.commitPendingEdits()
                current.view.removeFromSuperview()
                current.removeFromParent()
            }
            current = nil
            updateNoProfile()
            updateMinimumHeight()
            return
        }
        isProfileScoped = profileScoped
        let showsList = profileScoped && showsProfileList
        setProfileColumnShown(showsList)
        pageAtLeadingEdge?.isActive = !showsList
        pageAfterProfiles?.isActive = showsList
        let next: NSViewController
        switch place.content {
        case .page(let type):
            if let existing = pages[type.identifier] {
                next = existing
            } else {
                let made = SettingsPageViewController(page: type.init(), profileModel: profileList.model)
                made.revealHandler = { [weak self] target in
                    self?.revealTarget?(target)
                }
                pages[type.identifier] = made
                next = made
            }
            if type.scope == .profile {
                (next as? SettingsPageViewController)?.select(profileGuid: profileGuid, session: editedSession)
            }
        case .classic(let location):
            let placeholder = SettingsPlaceholderViewController(place: place, inEditSession: !showsProfileList)
            placeholder.openClassic = { [weak self] in
                guard let self else {
                    return
                }
                self.openClassic?(self.classicLocation(location))
            }
            next = placeholder
        case .categories:
            it_fatalError("\(place.identifier) was handled above")
        }
        defer {
            updateNoProfile()
        }
        guard next !== current else {
            return
        }
        if let current {
            // Store what's being typed before the page goes.
            (current as? SettingsPageViewController)?.commitPendingEdits()
            current.view.removeFromSuperview()
            current.removeFromParent()
        }
        addChild(next)
        next.view.translatesAutoresizingMaskIntoConstraints = false
        pageArea.addSubview(next.view)
        let trailing = next.view.trailingAnchor.constraint(equalTo: pageArea.trailingAnchor)
        NSLayoutConstraint.activate([
            next.view.leadingAnchor.constraint(equalTo: pageArea.leadingAnchor),
            trailing,
            next.view.topAnchor.constraint(equalTo: pageArea.topAnchor),
            next.view.bottomAnchor.constraint(equalTo: pageArea.bottomAnchor),
        ])
        pageTrailing = trailing
        pageWidthWhileResizing?.isActive = false
        pageWidthWhileResizing = nil
        current = next
        if let page = next as? SettingsPageViewController {
            page.requiredHeightDidChange = { [weak self, weak page] in
                guard let self, let page, page === self.current else {
                    return
                }
                self.updateMinimumHeight()
            }
        }
        updateMinimumHeight()
    }

    /// The window's least height when it shows no page that needs more.
    static let minimumContentHeight: CGFloat = 300

    private var pageTrailing: NSLayoutConstraint?
    private var pageWidthWhileResizing: NSLayoutConstraint?

    /// While the window animates to another width, the page keeps the width it will have at the
    /// end (`change` more than now), so it doesn't reflow on every frame. What doesn't fit yet is
    /// cut off by the window's edge.
    func holdPageWidth(changingBy change: CGFloat) {
        guard let page = current?.view, let pageTrailing else {
            return
        }
        view.layoutSubtreeIfNeeded()
        let width = page.frame.width + change
        DLog("Hold the page at width \(width) while the window resizes")
        pageTrailing.isActive = false
        pageWidthWhileResizing?.isActive = false
        let held = page.widthAnchor.constraint(equalToConstant: width)
        // Below required, so it can't push the window wider.
        held.priority = .init(999)
        held.isActive = true
        pageWidthWhileResizing = held
        view.layoutSubtreeIfNeeded()
    }

    /// The window has its new width: the page follows it again.
    func releasePageWidth() {
        guard let held = pageWidthWhileResizing else {
            return
        }
        held.isActive = false
        pageWidthWhileResizing = nil
        pageTrailing?.isActive = true
    }

    /// After the user resized the window: what a list page needs may have changed with its width.
    func windowDidEndLiveResize() {
        updateMinimumHeight()
    }

    private var minimumHeightUpdatePending = false

    /// A page that fills its height with a list doesn't scroll while it fits, so the window
    /// keeps it tall enough (as far as the screen allows; the page scrolls if it can't fit).
    /// Other pages scroll, and the window can be as short as usual. Done after layout settles,
    /// since it may resize the window.
    private func updateMinimumHeight() {
        guard !minimumHeightUpdatePending else {
            return
        }
        minimumHeightUpdatePending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else {
                return
            }
            self.minimumHeightUpdatePending = false
            self.applyMinimumHeight()
        }
    }

    private func applyMinimumHeight() {
        guard let window = view.window, let contentView = window.contentView else {
            return
        }
        // Not while the user drags the window's edge: the height mustn't jump under them.
        // (The window calls this again when the resize ends.)
        guard !window.inLiveResize else {
            return
        }
        view.layoutSubtreeIfNeeded()
        var minimum = Self.minimumContentHeight
        if let page = current as? SettingsPageViewController,
           !page.view.isHidden,
           let required = page.requiredHeight {
            // The window's content is that much taller than the page area.
            minimum = max(minimum, ceil(contentView.frame.height - pageArea.frame.height + required))
        }
        if let visible = window.screen?.visibleFrame {
            // No taller than the screen can show, title bar and all.
            let chrome = window.frame.height - window.contentRect(forFrameRect: window.frame).height
            minimum = min(minimum, max(Self.minimumContentHeight, floor(visible.height - chrome)))
        }
        if window.contentMinSize.height != minimum {
            DLog("Minimum content height \(minimum)")
            window.contentMinSize = NSSize(width: window.contentMinSize.width, height: minimum)
        }
        let content = window.contentRect(forFrameRect: window.frame)
        guard content.height < minimum,
              !window.styleMask.contains(.fullScreen),
              !window.inLiveResize else {
            return
        }
        // Taller, keeping the top where it is, and on the screen.
        var frame = window.frameRect(forContentRect: NSRect(x: content.minX, y: content.maxY - minimum,
                                                            width: content.width, height: minimum))
        if let visible = window.screen?.visibleFrame {
            frame.origin.y = max(visible.minY, min(frame.minY, visible.maxY - frame.height))
        }
        window.setFrame(frame, display: true)
    }

    /// With no profile chosen, a page under Profiles has nothing to edit.
    private func updateNoProfile() {
        let none = isProfileScoped && profileGuid == nil
        noProfile.isHidden = !none
        current?.view.isHidden = none
        // A hidden page needs no height.
        updateMinimumHeight()
    }

    private func profileDidChange(_ guid: String?) {
        if let page = current as? SettingsPageViewController, type(of: page.page).scope == .profile {
            page.select(profileGuid: guid, session: editedSession)
        }
        updateNoProfile()
        didSelectProfile?(guid)
    }
}

/// Says a page is still only in the classic window, with a button that opens it there.
final class SettingsPlaceholderViewController: NSViewController {
    let place: SettingsCategory
    /// In Edit Session, whose button opens the classic Edit Session panel.
    let inEditSession: Bool
    var openClassic: (() -> Void)?
    private(set) var button: SettingsFormButton?
    private(set) var message: NSTextField?

    init(place: SettingsCategory, inEditSession: Bool = false) {
        self.place = place
        self.inEditSession = inEditSession
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let messageText = inEditSession
            ? String(localized: "Settings.Placeholder.EditSession.Message",
                     defaultValue: "This page isn’t in the new Edit Session window yet.",
                     comment: "Shown in the new Edit Session window in place of a page that's still only in the classic Edit Session window")
            : String(localized: "Settings.Placeholder.Message",
                     defaultValue: "This page isn’t in the new Settings window yet.",
                     comment: "Shown in the new Settings window in place of a page that's still only in the classic Settings window")
        let buttonTitle = inEditSession
            ? String(localized: "Settings.Placeholder.EditSession.OpenClassic",
                     defaultValue: "Open in Classic Edit Session",
                     comment: "Button that opens the classic Edit Session window at the page that isn't in the new Edit Session window yet")
            : String(localized: "Settings.Placeholder.OpenClassic",
                     defaultValue: "Open in Classic Settings",
                     comment: "Button that opens the classic Settings window at the page that isn't in the new window yet")
        let message = NSTextField(wrappingLabelWithString: messageText)
        message.alignment = .center
        message.textColor = .secondaryLabelColor
        self.message = message
        let button = SettingsFormButton(title: buttonTitle)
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

/// A vertical line the width of the view, in the system's separator color.
final class SettingsVerticalSeparator: NSView {
    /// With these, it's a divider that can be dragged sideways (by its line and a few points to
    /// its left, which are inside its column), by this much from where the drag started.
    var willDrag: (() -> Void)?
    var didDrag: ((CGFloat) -> Void)?
    var didFinishDragging: (() -> Void)?
    private var dragStartX: CGFloat?

    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        bounds.intersection(dirtyRect).fill(using: .sourceOver)
    }

    /// Wider than the line to grab: to its left, inside the column (the page is to its right).
    private var grabRect: NSRect { NSRect(x: bounds.minX - 4, y: bounds.minY, width: bounds.width + 4, height: bounds.height) }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard didDrag != nil, let superview else {
            return super.hitTest(point)
        }
        return grabRect.contains(convert(point, from: superview)) ? self : nil
    }

    override func resetCursorRects() {
        if didDrag != nil {
            addCursorRect(grabRect, cursor: .resizeLeftRight)
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard didDrag != nil else {
            super.mouseDown(with: event)
            return
        }
        dragStartX = event.locationInWindow.x
        willDrag?()
        // Through the drag, wherever the pointer goes.
        NSCursor.resizeLeftRight.push()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragStartX, let didDrag else {
            return
        }
        didDrag(event.locationInWindow.x - dragStartX)
    }

    override func mouseUp(with event: NSEvent) {
        guard dragStartX != nil else {
            return
        }
        dragStartX = nil
        NSCursor.pop()
        didFinishDragging?()
        window?.invalidateCursorRects(for: self)
    }
}

/// The Settings window, which handles some key equivalents itself before the main menu sees them.
/// A panel, as the classic window is: Escape closes it, it leaves the terminal window main
/// (so the Window menu and the current session stay the terminal's), and the hotkey window's
/// check for panels keeps it from hiding when Settings becomes key.
final class SettingsWindow: NSPanel {
    var keyEquivalentHandler: ((NSEvent) -> Bool)?

    override init(contentRect: NSRect, styleMask style: NSWindow.StyleMask,
                  backing backingStoreType: NSWindow.BackingStoreType, defer flag: Bool) {
        super.init(contentRect: contentRect, styleMask: style, backing: backingStoreType, defer: flag)
        // A panel made in code hides when iTerm2 isn't active; the classic one (from a nib's
        // window) doesn't.
        hidesOnDeactivate = false
        // Comes to the Space you're on, rather than taking you to the one it was opened on.
        collectionBehavior.insert(.moveToActiveSpace)
    }

    /// The hotkey window stays open while Settings or Edit Session is key, as with the classic
    /// window (iTermHotKeyController asks).
    @objc func autoHidesHotKeyWindow() -> Bool {
        false
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if keyEquivalentHandler?(event) == true {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

// MARK: - Remembered widths

extension SettingsWindowController {
    /// Pages that are better wider (lists), and forms, which look silly too wide: the window
    /// remembers a width for each, and takes it when the page shown changes kind.
    enum WidthKind: CustomStringConvertible {
        case wide
        case form

        var key: String {
            switch self {
            case .wide: "NoSyncSettingsWindowWideWidth"
            case .form: "NoSyncSettingsWindowFormWidth"
            }
        }

        var description: String {
            switch self {
            case .wide: "wide"
            case .form: "form"
            }
        }

        init?(_ place: SettingsCategory) {
            guard case .page(let page) = place.content else {
                return nil
            }
            self = page.prefersWideWindow ? .wide : .form
        }
    }

    /// The window's width for a kind of page: as last left, or by default as wide as is useful
    /// for a list (but no wider than the screen), or the least width for a form.
    func rememberedWidth(_ widthKind: WidthKind) -> CGFloat? {
        guard let window else {
            return nil
        }
        let narrowest = window.frameRect(forContentRect: NSRect(origin: .zero, size: window.contentMinSize)).width
        let screen = (window.screen ?? NSScreen.main)?.visibleFrame
        let width: CGFloat
        if let saved = iTermUserDefaults.userDefaults().object(forKey: widthKind.key) as? Double {
            width = CGFloat(saved)
        } else {
            switch widthKind {
            case .wide:
                width = min(1400, (screen?.width ?? 1400) - 2 * 40)
            case .form:
                width = narrowest
            }
        }
        return min(max(narrowest, width), screen?.width ?? width)
    }

    /// The window's frame for a page of another kind than the last, or nil to leave it as is.
    fileprivate func frameForRememberedWidth(for place: SettingsCategory) -> NSRect? {
        guard persistent, kind == .settings, let window, let newKind = WidthKind(place), newKind != widthKind,
              let width = rememberedWidth(newKind) else {
            return nil
        }
        widthKind = newKind
        var frame = window.frame
        guard abs(frame.width - width) >= 1 else {
            return nil
        }
        DLog("Width \(width) for a \(newKind) page")
        frame.size.width = width
        // Kept on the screen, moving left if it must.
        if let screen = (window.screen ?? NSScreen.main)?.visibleFrame, frame.maxX > screen.maxX {
            frame.origin.x = max(screen.minX, screen.maxX - frame.width)
        }
        return frame
    }

    /// Animates to the frame, in half the system's usual time, with the page already at its
    /// final width.
    private func resize(to frame: NSRect) {
        guard let window else {
            return
        }
        guard window.isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            window.setFrame(frame, display: true)
            return
        }
        resizeGeneration += 1
        let generation = resizeGeneration
        content.holdPageWidth(changingBy: frame.width - window.frame.width)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = window.animationResizeTime(frame) / 2
            window.animator().setFrame(frame, display: true)
        } completionHandler: { [weak self] in
            // Not if another page started its own resize since.
            guard let self, generation == self.resizeGeneration else {
                return
            }
            self.content.releasePageWidth()
        }
    }
}
