//
//  SettingsPageViewController.swift
//  iTerm2
//
//  Shows one Settings page in the new Settings window (docs/settings-rewrite.md, “Pages are
//  lightweight objects”). It owns the NSViewController lifecycle, builds the page's views with
//  SettingsFormRenderer when first shown (so opening Settings builds only the page shown), keeps
//  them up to date as settings change, and is the page's PageContext.
//

import AppKit

final class SettingsPageViewController: NSViewController {
    let page: SettingsPage
    private(set) var form: SettingsForm?
    private var observations = [SettingsStateObservation]()
    private var preferenceObserver: SettingsPreferenceObserver?
    private var dependencies = SettingsConditionDependencies()
    /// Asks to show a setting or node that might be on another page.
    var revealHandler: ((SettingsRevealTarget) -> Void)?
    /// The row the last highlight(nodeIdentifier:) highlighted.
    private(set) weak var highlightedRow: NSView?

    /// Where profiles are, for a page of profile settings.
    let profileModel: ProfileModel
    /// The profile a page of profile settings edits (see select(profileGuid:)).
    private(set) var profileGuid: String?
    /// The session Edit Session edits (see select(profileGuid:session:)).
    private(set) var editedSession: SettingsEditedSession?
    private var profileObservers = [NSObjectProtocol]()
    /// The settings with light and dark variants on this page (appearanceVariants), by name.
    private(set) var appearanceVariantSettings = Set<String>()
    /// The variant edited when the profile has separate light and dark colors.
    var editedAppearance = SettingsAppearanceVariant.current {
        didSet {
            if editedAppearance != oldValue {
                DLog("Edit \(editedAppearance) colors")
                form?.refresh(in: self)
            }
        }
    }
    private var appearanceObservation: NSKeyValueObservation?

    init(page: SettingsPage, profileModel: ProfileModel = ProfileModel.sharedInstance()) {
        self.page = page
        self.profileModel = profileModel
        super.init(nibName: nil, bundle: nil)
    }

    deinit {
        profileObservers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    /// Whether setDeferringSideEffects stored something sessions haven't been told of.
    private var hasDeferredChanges = false
    /// Whether commitDeferredChangesSoon() has a commit due.
    private var isDeferredCommitScheduled = false

    /// Runs a block after a delay. Replaceable for tests.
    var scheduleDeferredCommit: (TimeInterval, @escaping () -> Void) -> Void = { delay, block in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: block)
    }

    private var isProfilePage: Bool { type(of: page).scope == .profile }

    /// Whether `responder` is in this page: one of its views, or a field editor editing one.
    func isEditingHere(_ responder: NSResponder?) -> Bool {
        var candidate = responder as? NSView
        if let editor = responder as? NSText, editor.isFieldEditor, let client = editor.delegate as? NSView {
            candidate = client
        }
        return candidate?.isDescendant(of: view) ?? false
    }

    /// Set while a warning about editing a dynamic profile is waiting to be shown, so a burst of
    /// changes (a slider drag) shows it once.
    private var dynamicWarningPending = false

    /// An edit to a dynamic profile that iTerm2 can't write back is lost when the profile is
    /// reloaded, so say so (after the change, as the classic window does).
    private func warnIfDynamicSoon() {
        guard !dynamicWarningPending else {
            return
        }
        dynamicWarningPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else {
                return
            }
            self.dynamicWarningPending = false
            if let profile = self.profile {
                ProfileDynamicWarning.showIfNeeded(for: profile, model: self.profileModel, window: self.view.window)
            }
        }
    }

    /// Stores edits in progress, as before the window closes.
    func commitPendingEdits() {
        guard isViewLoaded else {
            return
        }
        // A field that stores when editing ends (scrollback lines) stores now.
        if let window = view.window, isEditingHere(window.firstResponder) {
            window.makeFirstResponder(nil)
        }
        page.commitPendingEdits(context: self)
    }

    /// The profile changed without a notification (as a session's own profile does when the
    /// session changes it). Pages that aren't shown catch up when they are.
    func profileDidChangeElsewhere() {
        profilesDidChange()
    }

    /// Profile settings changed somewhere. Pages that aren't shown catch up when they are.
    private func profilesDidChange() {
        guard view.window != nil else {
            return
        }
        refresh(changed: dependencies.settings.filter { $0.scope == .profile })
    }

    /// The profile being edited, if it still exists.
    var profile: [AnyHashable: Any]? {
        profileGuid.flatMap { profileModel.bookmark(withGuid: $0) }
    }

    /// Edits a different profile. Text being typed is stored in the old one first. In Edit
    /// Session, `session` is the session whose profile it is.
    func select(profileGuid guid: String?, session: SettingsEditedSession? = nil) {
        it_assert(isProfilePage, "\(type(of: page).identifier) doesn't edit a profile")
        guard guid != profileGuid || session?.scope !== editedSession?.scope || session?.isTmux != editedSession?.isTmux else {
            return
        }
        if isViewLoaded {
            page.commitPendingEdits(context: self)
            commitDeferredChanges()
            // End editing on this page, but leave focus elsewhere (the profile list, its filter
            // field) alone.
            if let window = view.window, isEditingHere(window.firstResponder) {
                window.makeFirstResponder(nil)
            }
        }
        profileGuid = guid
        editedSession = session
        guard let form else {
            return
        }
        page.profileDidChange(context: self)
        form.refresh(in: self)
        page.settingsDidChange(form.dependencies.settings, context: self)
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let nodes = page.define()
        let problems = nodes.validate()
        it_assert(problems.isEmpty, "\(type(of: page).identifier): \(problems.joined(separator: "; "))")
        nodes.walk { visit in
            if visit.node.appearanceVariants {
                let settings = (visit.node.setting.map { [$0] } ?? []) + visit.node.additionalEdits
                appearanceVariantSettings.formUnion(settings.filter { $0.scope == .profile }.map(\.name))
            }
        }
        let form = SettingsFormRenderer(context: self).render(nodes)
        self.form = form

        let document = SettingsFlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(form.view)
        let inset: CGFloat = 20
        NSLayoutConstraint.activate([
            form.view.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: inset),
            form.view.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -inset),
            form.view.topAnchor.constraint(equalTo: document.topAnchor, constant: inset),
            form.view.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -inset),
        ])
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        // With “Always” show scroll bars, still none when there's nothing to scroll.
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.documentView = document
        NSLayoutConstraint.activate([
            document.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            document.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            document.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
        ])
        view = scrollView
        self.document = document

        // A view that takes the height the page has to spare.
        var filling: (identifier: String, minimum: CGFloat)?
        nodes.walk { visit in
            if let minimum = visit.node.fillsHeight, let identifier = visit.node.identifier {
                filling = (identifier, minimum)
            }
        }
        if let filling, let fill = form.control(forNodeIdentifier: filling.identifier) {
            let height = fill.heightAnchor.constraint(equalToConstant: filling.minimum)
            // Below a filling view's own least height (its constraints say so), not above it.
            height.priority = .init(999)
            height.isActive = true
            (fill as? SettingsFormFillingView)?.minimumFillHeightDidChange = { [weak self] in
                self?.view.needsLayout = true
            }
            fillHeight = (height, filling.minimum, fill)
            // The page is mostly a list with a scroll view of its own: the page doesn't scroll
            // too while it fits (the window keeps it tall enough; see requiredHeight).
            setScrollsVertically(false)
        }

        dependencies = form.dependencies
        observe()
        form.refresh(in: self)
    }

    /// Whether the profile edited has separate light and dark colors.
    private var usesSeparateColors: Bool {
        guard let profile else {
            return false
        }
        return iTermProfilePreferences.bool(forKey: KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE, inProfile: profile)
    }

    /// Turns separate light and dark colors on or off. Turning them on gives each mode the
    /// shared colors (keeping any it already has); turning them off keeps the mode being edited.
    private func setUsesSeparateColors(_ on: Bool, profile: [AnyHashable: Any]) {
        let keys = Array(appearanceVariantSettings)
        DLog("Separate light and dark colors: \(on)")
        let dark = editedAppearance == .dark
        let model = profileModel
        iTermDynamicProfileManager.sharedInstance().performAtomically {
            // Before the setting changes, or the copies would be made from defaults.
            let values = on
                ? ProfileColorModes.valuesForTurningModesOn(in: profile, keys: keys)
                : ProfileColorModes.valuesForTurningModesOff(in: profile, keys: keys, dark: dark)
            if !values.isEmpty {
                iTermProfilePreferences.setObjectsFrom(values, removingKeys: [], inProfile: profile, model: model)
            }
            if let updated = self.profile {
                iTermProfilePreferences.setObject(on, forKey: KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE,
                                                  inProfile: updated, model: model)
            }
        }
    }

    /// The page's content, in its scroll view.
    private var document: NSView?
    /// For a page with a view that fills its height: the least height of its scroll view's
    /// visible area that shows all of it, the filling view at its minimum. Nil for other pages,
    /// which scroll.
    private(set) var requiredHeight: CGFloat?
    var requiredHeightDidChange: (() -> Void)?

    private func setScrollsVertically(_ scrolls: Bool) {
        guard let scrollView = view as? NSScrollView, scrollView.hasVerticalScroller != scrolls else {
            return
        }
        scrollView.hasVerticalScroller = scrolls
        scrollView.verticalScrollElasticity = scrolls ? .automatic : .none
    }
    /// The height of the view that takes the height the page has to spare, and its least.
    private var fillHeight: (constraint: NSLayoutConstraint, minimum: CGFloat, view: NSView)?

    override func viewDidLayout() {
        super.viewDidLayout()
        updateFillHeight()
    }

    /// The filling view gets what's left of the visible height after the page's other content,
    /// and at least its minimum (then the page scrolls).
    private func updateFillHeight() {
        guard let (constraint, nodeMinimum, fill) = fillHeight, let document,
              let clip = (view as? NSScrollView)?.contentView, clip.bounds.height > 0 else {
            return
        }
        // The page's content is laid out after the scroll view it's in: measure it as it is now.
        // From its actual height: what it hosts may not let it be as short as asked.
        document.layoutSubtreeIfNeeded()
        let minimum = max(nodeMinimum, (fill as? SettingsFormFillingView)?.minimumFillHeight ?? 0)
        let others = document.frame.height - fill.frame.height
        let required = ceil(others + minimum)
        if required != requiredHeight {
            requiredHeight = required
            requiredHeightDidChange?()
        }
        // Scrolls only when it can't fit (a short screen, full screen): better than cut off.
        setScrollsVertically(clip.bounds.height + 0.5 < required)
        let target = max(minimum, floor(clip.bounds.height - others))
        guard abs(target - constraint.constant) >= 1 else {
            return
        }
        DLog("Fill height \(target) for \(type(of: page).identifier)")
        constraint.constant = target
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        if !appearanceVariantSettings.isEmpty, appearanceObservation == nil {
            // Shows the colors for the mode the app is in, now and as it changes.
            editedAppearance = .current
            appearanceObservation = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
                DispatchQueue.main.async {
                    self?.editedAppearance = .current
                }
            }
        }
        form?.refresh(in: self)
        page.pageWillAppear(context: self)
    }

    override func viewWillDisappear() {
        page.commitPendingEdits(context: self)
        commitDeferredChanges()
        page.pageWillDisappear(context: self)
        super.viewWillDisappear()
    }

    /// Settings can change anywhere (another window, the API, a trigger), so watch everything the
    /// form shows or depends on.
    private func observe() {
        preferenceObserver = SettingsPreferenceObserver { [weak self] key in
            self?.preferenceDidChange(key: key)
        }
        if isProfilePage {
            // A profile changed: this page's, through it or anywhere else, or the list of them.
            for name in [NSNotification.Name(kReloadAllProfiles), .reloadAddressBook] {
                profileObservers.append(NotificationCenter.default.addObserver(
                    forName: name, object: nil, queue: .main) { [weak self] _ in
                        self?.profilesDidChange()
                    })
            }
        }
        // The indicators of changed settings were turned on or off (here or in the classic
        // window).
        profileObservers.append(NotificationCenter.default.addObserver(
            forName: NSNotification.Name(iTermPreferencesDidToggleIndicateNonDefaultValues), object: nil, queue: .main) { [weak self] _ in
                self?.refresh(changed: [])
            })
        if !dependencies.states.isEmpty {
            observations.append(SettingsStateRegistry.shared.observe(dependencies.states) { [weak self] in
                self?.refresh(changed: [])
            })
        }
        if !dependencies.notifications.isEmpty {
            observations.append(SettingsStateObservation(notifications: dependencies.notifications) { [weak self] in
                self?.refresh(changed: [])
            })
        }
    }

    private func preferenceDidChange(key: String) {
        let setting = SettingReference(scope: .global, name: key)
        guard dependencies.settings.contains(setting) else {
            return
        }
        refresh(changed: [setting])
    }

    private func refresh(changed: Set<SettingReference>) {
        guard let form else {
            return
        }
        form.refresh(in: self)
        if !changed.isEmpty {
            page.settingsDidChange(changed, context: self)
        }
    }
}

/// What a page asked to show.
enum SettingsRevealTarget {
    case setting(SettingReference)
    case node(String)
}

extension SettingsPageViewController: PageContext {
    var window: NSWindow? { view.window }
    var profileIdentifier: String? { isProfilePage ? profileGuid : nil }
    var profileType: ProfileType? { isProfilePage ? (profile as NSDictionary?)?.profileType : nil }
    var isEditingCurrentSession: Bool { editedSession != nil }
    var isEditingTmuxSession: Bool { editedSession?.isTmux ?? false }

    func storedSetting(_ setting: SettingReference) -> SettingReference {
        guard setting.scope == .profile, appearanceVariantSettings.contains(setting.name), usesSeparateColors else {
            return setting
        }
        return SettingReference(scope: .profile,
                                name: ProfileColorModes.key(setting.name, dark: editedAppearance == .dark))
    }

    func value(of unresolved: SettingReference) -> Any? {
        let setting = storedSetting(unresolved)
        switch setting.scope {
        case .global:
            return iTermPreferences.object(forKey: setting.name)
        case .profile:
            it_assert(isProfilePage, "\(setting): a profile setting on a page of global settings")
            guard let profile else {
                return iTermProfilePreferences.defaultObject(forKey: setting.name)
            }
            return iTermProfilePreferences.object(forKey: setting.name, inProfile: profile)
        }
    }

    func storedValue(of unresolved: SettingReference) -> Any? {
        let setting = storedSetting(unresolved)
        switch setting.scope {
        case .global:
            return iTermUserDefaults.userDefaults().object(forKey: setting.name)
        case .profile:
            return profile?[setting.name]
        }
    }

    func set(_ value: Any?, for unresolved: SettingReference) {
        let setting = storedSetting(unresolved)
        if setting.scope == .profile {
            it_assert(isProfilePage, "\(setting): a profile setting on a page of global settings")
            guard let profile else {
                DLog("No profile to store \(setting) in")
                return
            }
            if setting.name == KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE, !appearanceVariantSettings.isEmpty {
                warnIfDynamicSoon()
                setUsesSeparateColors((value as? Bool) ?? false, profile: profile)
                return
            }
            // Saves the model and posts kReloadAllProfiles, which updates sessions and the
            // classic window, along with anything deferred.
            hasDeferredChanges = false
            warnIfDynamicSoon()
            if let value {
                iTermProfilePreferences.setObject(value, forKey: setting.name, inProfile: profile, model: profileModel)
            } else {
                iTermProfilePreferences.setObjectsFrom([:], removingKeys: [setting.name],
                                                                 inProfile: profile, model: profileModel)
            }
            return
        }
        iTermPreferences.setObject(value, forKey: setting.name)
        // The classic window's panes update their controls on this.
        NotificationCenter.default.post(name: NSNotification.Name(kPreferenceDidChangeFromOtherPanel),
                                        object: nil,
                                        userInfo: [kPreferenceDidChangeFromOtherPanelKeyUserInfoKey: setting.name])
    }

    func setDeferringSideEffects(_ value: Any?, for unresolved: SettingReference) {
        let setting = storedSetting(unresolved)
        guard setting.scope == .profile, let value, let profile,
              setting.name != KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE else {
            set(value, for: unresolved)
            return
        }
        warnIfDynamicSoon()
        DLog("Store \(setting) and tell sessions soon")
        iTermProfilePreferences.setObject(value, forKey: setting.name, inProfile: profile, model: profileModel,
                                          withSideEffects: false)
        // Saved now, so quitting doesn't lose it.
        profileModel.flush()
        hasDeferredChanges = true
        commitDeferredChangesSoon()
    }

    /// How often sessions are told of changes made while typing.
    private static let deferredCommitInterval: TimeInterval = 3

    /// Tells sessions of deferred changes in a few seconds, unless that's already due.
    private func commitDeferredChangesSoon() {
        guard !isDeferredCommitScheduled else {
            return
        }
        isDeferredCommitScheduled = true
        scheduleDeferredCommit(Self.deferredCommitInterval) { [weak self] in
            self?.isDeferredCommitScheduled = false
            self?.commitDeferredChanges()
        }
    }

    func commitDeferredChanges() {
        guard hasDeferredChanges else {
            return
        }
        hasDeferredChanges = false
        DLog("Commit deferred changes")
        iTermProfilePreferences.commit(profileModel)
    }

    func setProfileSettings(_ values: [SettingReference: Any?]) {
        guard let profile else {
            DLog("No profile to store \(values.keys) in")
            return
        }
        var changes = [String: Any]()
        var removals = [String]()
        for (unresolved, value) in values {
            let setting = storedSetting(unresolved)
            it_assert(setting.scope == .profile, "\(setting) isn't a profile setting")
            it_assert(setting.name != KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE,
                      "Separate light and dark colors are set on their own")
            if let value {
                changes[setting.name] = value
            } else {
                removals.append(setting.name)
            }
        }
        warnIfDynamicSoon()
        iTermProfilePreferences.setObjectsFrom(changes, removingKeys: removals, inProfile: profile, model: profileModel)
    }

    func isTrue(_ state: SettingsStateID) -> Bool {
        SettingsStateRegistry.shared.isTrue(state)
    }

    func reveal(_ setting: SettingReference) {
        revealHandler?(.setting(setting))
    }

    /// Scrolls to the row with this node or binding (SettingsBinding.identifier) and highlights
    /// it for a moment, as when it's chosen from search results.
    /// Tells the page what a search found on it and what was searched for.
    func revealSearchResult(key: String, query: String) {
        page.revealSearchResult(key: key, query: query, context: self)
    }

    func highlight(nodeIdentifier: String) {
        _ = view
        guard let control = form?.control(forNodeIdentifier: nodeIdentifier) else {
            DLog("No control for \(nodeIdentifier) on \(type(of: page).identifier)")
            return
        }
        // A control in a popover is shown by opening the popover (which puts it in a window).
        if let button = form?.popoverButton(containing: control) {
            view.layoutSubtreeIfNeeded()
            button.scrollToVisible(button.bounds)
            button.showPopover()
        }
        var row: NSView? = control
        while let candidate = row, !(candidate is SettingsFormRowView) {
            row = candidate.superview
        }
        guard let row else {
            return
        }
        view.layoutSubtreeIfNeeded()
        row.scrollToVisible(row.bounds)
        highlightedRow?.subviews.filter { $0 is SettingsHighlightView }.forEach { $0.removeFromSuperview() }

        let highlight = SettingsHighlightView()
        highlight.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(highlight, positioned: .below, relativeTo: nil)
        NSLayoutConstraint.activate([
            highlight.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 4),
            highlight.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -4),
            highlight.topAnchor.constraint(equalTo: row.topAnchor, constant: 2),
            highlight.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -2),
        ])
        highlightedRow = row
        // Fades after a moment, long enough to find it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak highlight] in
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.5
                highlight?.animator().alphaValue = 0
            }, completionHandler: {
                highlight?.removeFromSuperview()
            })
        }
    }

    func reveal(nodeIdentifier: String) {
        revealHandler?(.node(nodeIdentifier))
    }

    /// Shows help in a popover by its button, as the classic window's help buttons do. A page
    /// to learn more is linked at the end.
    func showHelp(_ help: SettingsHelp, from view: NSView) {
        guard view.window != nil, let markdown = SettingsHelpText.markdown(for: help) else {
            DLog("No help text for \(help)")
            return
        }
        view.it_showInformativeMessage(withMarkdown: markdown)
    }

    func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }
}

/// Calls a closure with the key of every global setting that changes. iTermBaseNotification
/// allows one subscription per owner, so this object is the owner.
private final class SettingsPreferenceObserver: NSObject {
    init(_ handler: @escaping (String) -> Void) {
        super.init()
        iTermPreferenceDidChangeNotification.subscribe(self) { notification in
            handler(notification.key)
        }
    }
}

/// A scroll view's document view that lays out from the top.
final class SettingsFlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// The tint behind a row that search revealed.
final class SettingsHighlightView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 6
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.25).cgColor
    }

    // Clicks go to the row's controls.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
