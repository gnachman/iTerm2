//
//  ProfilesSessionViews.swift
//  iTerm2
//
//  The parts of Settings › Profiles › Session that aren't plain controls: the jobs that don't
//  need a prompt before closing, folders with whether they can be written to, the status bar's
//  editor, and how many sessions are keeping the Mac awake.
//

import AppKit

/// Jobs that can be running without closing asking first: an editable list with + and −.
final class JobsToIgnoreEditor: NSView, SettingsFormCustomView, NSTableViewDataSource, NSTableViewDelegate {
    private let table = NSTableView()
    private let buttons = NSSegmentedControl()
    private weak var context: SettingsNodeContext?
    private let setting = SettingReference(ProfileKey<[Any]>.jobsToIgnore)
    private var jobs = [String]()

    private enum Segment: Int {
        case add = 0
        case remove = 1
    }

    init(context: SettingsNodeContext) {
        self.context = context
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("job"))
        column.isEditable = true
        table.addTableColumn(column)
        table.headerView = nil
        table.dataSource = self
        table.delegate = self
        table.usesAlternatingRowBackgroundColors = true
        table.setAccessibilityLabel(String(localized: "Settings.Profiles.Session.JobsList",
                                           defaultValue: "Jobs that don’t need a prompt before closing",
                                           comment: "VoiceOver name of the list of jobs that can be running without closing asking first"))
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        buttons.segmentCount = 2
        buttons.trackingMode = .momentary
        buttons.setImage(NSImage(systemSymbolName: SFSymbol.plus.rawValue,
                                 accessibilityDescription: String(localized: "Settings.Profiles.Session.AddJob",
                                                                  defaultValue: "Add Job",
                                                                  comment: "VoiceOver name of the button that adds a job to the list")),
                         forSegment: Segment.add.rawValue)
        buttons.setImage(NSImage(systemSymbolName: SFSymbol.minus.rawValue,
                                 accessibilityDescription: String(localized: "Settings.Profiles.Session.RemoveJob",
                                                                  defaultValue: "Remove Job",
                                                                  comment: "VoiceOver name of the button that removes the selected job")),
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
            scroll.heightAnchor.constraint(equalToConstant: 96),
            buttons.leadingAnchor.constraint(equalTo: leadingAnchor),
            buttons.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: -1),
            buttons.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    /// Test hooks.
    var shownJobs: [String] { jobs }
    var tableView: NSTableView { table }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        table.isEnabled = enabled
        buttons.setEnabled(enabled, forSegment: Segment.add.rawValue)
        let stored = (context.value(of: setting) as? [Any] ?? []).compactMap { $0 as? String }
        // Leave a job being edited alone.
        if stored != jobs, table.editedRow < 0 {
            jobs = stored
            table.reloadData()
        }
        updateRemoveEnabled()
    }

    private func updateRemoveEnabled() {
        buttons.setEnabled(table.isEnabled && table.selectedRow >= 0, forSegment: Segment.remove.rawValue)
    }

    private func store() {
        DLog("Store jobs to ignore: \(jobs)")
        context?.set(jobs, for: setting)
        // As the classic window does after each change.
        NotificationCenter.default.post(name: .refreshTerminal, object: nil)
    }

    @objc private func buttonClicked(_ sender: NSSegmentedControl) {
        switch Segment(rawValue: sender.selectedSegment) {
        case .add:
            addJob()
        case .remove:
            removeJob()
        case .none:
            break
        }
    }

    func addJob() {
        window?.makeFirstResponder(nil)
        jobs.append(String(localized: "Settings.Profiles.Session.NewJob",
                           defaultValue: "Job Name",
                           comment: "Name of a job just added to the list, to be replaced by the user"))
        store()
        table.reloadData()
        let row = jobs.count - 1
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.editColumn(0, row: row, with: nil, select: true)
        updateRemoveEnabled()
    }

    func removeJob() {
        let row = table.selectedRow
        guard row >= 0, row < jobs.count else {
            return
        }
        // End editing first: the edited cell must not outlive its row.
        window?.makeFirstResponder(nil)
        jobs.remove(at: row)
        store()
        table.reloadData()
        updateRemoveEnabled()
    }

    // MARK: NSTableViewDataSource

    func numberOfRows(in tableView: NSTableView) -> Int {
        jobs.count
    }

    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        row < jobs.count ? jobs[row] : ""
    }

    func tableView(_ tableView: NSTableView, setObjectValue object: Any?, for tableColumn: NSTableColumn?, row: Int) {
        guard row < jobs.count, let name = object as? String else {
            return
        }
        jobs[row] = name
        store()
    }

    // MARK: NSTableViewDelegate

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateRemoveEnabled()
    }
}

/// A folder's path (typed, or chosen with Choose…), with whether it can be written to.
final class FolderChooser: NSView, SettingsFormCustomView, SettingsFormStretchingView, NSTextFieldDelegate {
    private let field = NSTextField()
    private let status = NSImageView()
    private let choose = NSButton()
    private weak var context: SettingsNodeContext?
    private let setting: SettingReference
    /// The folder an empty path means, if any.
    private let defaultFolder: String?

    init(context: SettingsNodeContext, setting: SettingReference, placeholder: String, defaultFolder: String?) {
        self.context = context
        self.setting = setting
        self.defaultFolder = defaultFolder
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        field.translatesAutoresizingMaskIntoConstraints = false
        field.placeholderString = placeholder
        field.delegate = self
        field.lineBreakMode = .byTruncatingMiddle
        field.cell?.isScrollable = true
        field.setContentHuggingPriority(.init(200), for: .horizontal)
        status.translatesAutoresizingMaskIntoConstraints = false
        status.setContentHuggingPriority(.required, for: .horizontal)
        choose.translatesAutoresizingMaskIntoConstraints = false
        choose.bezelStyle = .rounded
        choose.title = String(localized: "Settings.Profiles.Session.ChooseFolder",
                              defaultValue: "Choose…",
                              comment: "Button that picks a folder")
        choose.target = self
        choose.action = #selector(chooseFolder(_:))
        choose.setContentHuggingPriority(.required, for: .horizontal)
        let stack = NSStackView(views: [field, status, choose])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            status.widthAnchor.constraint(equalToConstant: 16),
            status.heightAnchor.constraint(equalToConstant: 16),
            field.widthAnchor.constraint(greaterThanOrEqualToConstant: 120),
        ])
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    /// Test hooks.
    var path: String { field.stringValue }
    var isWritableShown: Bool? {
        status.isHidden ? nil : status.image?.accessibilityDescription == Self.writableDescription
    }

    private static var writableDescription: String {
        String(localized: "Settings.Profiles.Session.FolderWritable",
               defaultValue: "The folder can be written to.",
               comment: "VoiceOver description of the check mark beside a folder that can be written to")
    }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        field.isEnabled = enabled
        choose.isEnabled = enabled
        if field.currentEditor() == nil {
            field.stringValue = (context.value(of: setting) as? String) ?? ""
        }
        updateStatus(enabled: enabled)
    }

    private func updateStatus(enabled: Bool) {
        status.isHidden = !enabled
        guard enabled else {
            return
        }
        let writable = isWritable(field.stringValue)
        status.image = writable
            ? NSImage(systemSymbolName: SFSymbol.checkmarkCircleFill.rawValue, accessibilityDescription: Self.writableDescription)
            : NSImage(systemSymbolName: SFSymbol.exclamationmarkTriangleFill.rawValue,
                      accessibilityDescription: String(localized: "Settings.Profiles.Session.FolderNotWritable",
                                                       defaultValue: "The folder can’t be written to.",
                                                       comment: "VoiceOver description of the warning beside a folder that can't be written to"))
        status.contentTintColor = writable ? .systemGreen : .systemYellow
        status.toolTip = status.image?.accessibilityDescription
    }

    private func isWritable(_ typed: String) -> Bool {
        let fileManager = FileManager.default
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return fileManager.directoryIsWritable((trimmed as NSString).expandingTildeInPath)
        }
        guard var path = defaultFolder else {
            return false
        }
        // Don't create the default folder to show this. Saving creates it, so check the nearest
        // folder that exists.
        while path.count > 1, !fileManager.itemIsDirectory(path) {
            path = (path as NSString).deletingLastPathComponent
        }
        return fileManager.directoryIsWritable(path)
    }

    func controlTextDidChange(_ obj: Notification) {
        context?.set(field.stringValue, for: setting)
        updateStatus(enabled: field.isEnabled)
    }

    @objc private func chooseFolder(_ sender: Any?) {
        guard let window = context?.window else {
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        let guid = (context as? PageContext)?.profileIdentifier
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let self, let path = panel.url?.path else {
                return
            }
            self.finishChoosing(path, profileGuid: guid)
        }
    }

    /// Stores the folder chosen for the profile `profileGuid`, unless another profile is shown
    /// by now (chosen in the Profiles window while the sheet was up).
    func finishChoosing(_ path: String, profileGuid: String?) {
        guard (context as? PageContext)?.profileIdentifier == profileGuid else {
            DLog("The profile changed while choosing a folder for \(setting); not storing \(path)")
            return
        }
        DLog("Choose folder \(path) for \(setting)")
        field.stringValue = path
        context?.set(path, for: setting)
        updateStatus(enabled: field.isEnabled)
    }
}

/// How many sessions are keeping the Mac awake.
final class SleepStatusLabel: NSTextField, SettingsFormCustomView {
    private var observer: NSObjectProtocol?

    init() {
        super.init(frame: .zero)
        isEditable = false
        isSelectable = false
        isBordered = false
        drawsBackground = false
        font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        textColor = .secondaryLabelColor
        lineBreakMode = .byWordWrapping
        maximumNumberOfLines = 0
        translatesAutoresizingMaskIntoConstraints = false
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        observer = NotificationCenter.default.addObserver(forName: SleepPreventionCoordinator.didChangeNotification,
                                                          object: nil,
                                                          queue: .main) { [weak self] _ in
            self?.update()
        }
        update()
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        update()
    }

    private func update() {
        let coordinator = SleepPreventionCoordinator.instance
        stringValue = Self.text(holding: coordinator.numberOfSessionsPreventingSleep,
                                requesting: coordinator.numberOfSessionsRequestingPreventSleep)
    }

    static func text(holding: Int, requesting: Int) -> String {
        if requesting == 0 {
            return String(localized: "Settings.Profiles.Session.NoSessionsPreventingSleep",
                          defaultValue: "No sessions are currently preventing sleep.",
                          comment: "Shown when no session is keeping the Mac awake")
        }
        if holding > 0 {
            return String.localizedStringWithFormat(String(localized: "Settings.Profiles.Session.SessionsPreventingSleep",
                                                           defaultValue: "%ld sessions are currently preventing sleep.",
                                                           comment: "How many sessions are keeping the Mac awake. %ld is the number."),
                                                    holding)
        }
        // They'd prevent sleep, but that's off while on battery.
        return String.localizedStringWithFormat(String(localized: "Settings.Profiles.Session.SessionsWouldPreventSleep",
                                                       defaultValue: "%ld sessions would prevent sleep, but it is disabled while on battery.",
                                                       comment: "How many sessions would keep the Mac awake but can't while it's on battery. %ld is the number."),
                                                requesting)
    }
}

/// The status bar's editor, in a sheet. Changes apply as they're made; Cancel puts back the
/// layout it started with.
enum StatusBarConfiguration {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { true }
    }

    /// The minimal tab style asks for the session's background color.
    private final class TabStyleDelegate: NSObject, PSMMinimalTabStyleDelegate {
        let background: NSColor

        init(background: NSColor) {
            self.background = background
        }

        func minimalTabStyleBackgroundColor() -> NSColor? {
            background
        }
    }

    /// The editor showing, kept until its sheet ends.
    private static var current: Editing?

    /// An editor in a sheet. Its window closing, or the app quitting, with the sheet up is a
    /// Cancel (a sheet's completion handler doesn't run then).
    private final class Editing: NSObject {
        let controller: iTermStatusBarSetupViewController
        let panel: NSPanel
        private let finish: (Bool) -> Void
        private var ended = false

        init(controller: iTermStatusBarSetupViewController, panel: NSPanel, window: NSWindow,
             finish: @escaping (Bool) -> Void) {
            self.controller = controller
            self.panel = panel
            self.finish = finish
            super.init()
            NotificationCenter.default.addObserver(self, selector: #selector(abandoned(_:)),
                                                   name: NSWindow.willCloseNotification, object: window)
            NotificationCenter.default.addObserver(self, selector: #selector(abandoned(_:)),
                                                   name: NSApplication.willTerminateNotification, object: nil)
        }

        @objc private func abandoned(_ notification: Notification) {
            end(ok: false)
            if let parent = panel.sheetParent {
                parent.endSheet(panel, returnCode: .cancel)
            }
        }

        func end(ok: Bool) {
            guard !ended else {
                return
            }
            ended = true
            NotificationCenter.default.removeObserver(self)
            finish(ok)
            if StatusBarConfiguration.current === self {
                StatusBarConfiguration.current = nil
            }
        }
    }

    /// Opens the editor, and the settings of the component with `componentIdentifier` in it if
    /// one is given (from a session's status bar), as the classic window does.
    static func begin(in context: SettingsNodeContext, componentIdentifier: String? = nil) {
        guard current == nil,
              let window = context.window,
              window.attachedSheet == nil,
              let page = context as? PageContext,
              let guid = page.profileIdentifier,
              let profile = page.profileModel.bookmark(withGuid: guid) else {
            DLog("Can't configure the status bar now")
            return
        }
        // Edits are written as they're made, so say now if they'll be lost. The sheet opens after
        // the warning is answered.
        ProfileDynamicWarning.showIfNeeded(for: profile, model: page.profileModel, window: window)
        // The warning's sheet can still be detaching now.
        let warningSheet = window.attachedSheet
        DispatchQueue.main.async { [weak context, weak warningSheet] in
            // Another sheet that opened meanwhile would put the editor behind it.
            guard let context, current == nil,
                  window.attachedSheet == nil || window.attachedSheet === warningSheet else {
                DLog("Not opening the status bar editor now")
                return
            }
            show(in: context, window: window, page: page, guid: guid, componentIdentifier: componentIdentifier)
        }
    }

    private static func show(in context: SettingsNodeContext, window: NSWindow, page: PageContext, guid: String,
                             componentIdentifier: String?) {
        guard let profile = page.profileModel.bookmark(withGuid: guid) else {
            return
        }
        let layout = SettingReference(ProfileKey<[String: Any]>.statusBarLayout)
        let dark = window.effectiveAppearance.it_isDark
        let background = sessionBackgroundColor(profile: profile, dark: dark)
        guard let controller = iTermStatusBarSetupViewController(
            layoutDictionary: (context.value(of: layout) as? [AnyHashable: Any]) ?? [:],
            darkBackground: NSAppearance.it_decorationsAreDark(withTerminalBackgroundColorIsDark: background.perceivedBrightness < 0.5),
            allowRainbow: true,
            profileType: NSDictionary.profileType(forCustomCommand: profile[KEY_CUSTOM_COMMAND])) else {
            return
        }
        let appearance = themeAppearance(window: window)
        let tabStyleDelegate = TabStyleDelegate(background: background)
        let tabStyle = iTermTheme.sharedInstance().tabStyle(with: tabStyleDelegate,
                                                            effectiveAppearance: window.effectiveAppearance)
        // As the classic pane does; the editor falls back to its own colors without them.
        controller.defaultTextColor = iTermTheme.sharedInstance().statusBarTextColor(forEffectiveAppearance: appearance,
                                                                                      marginColor: nil,
                                                                                      colorMap: colorMap(profile: profile, dark: dark),
                                                                                      tabStyle: tabStyle,
                                                                                      mainAndActive: true) ?? .textColor
        controller.defaultBackgroundColor = iTermTheme.sharedInstance().statusBarContainerBackgroundColor(
            forTabColor: tabColor(profile: profile, dark: dark),
            effectiveAppearance: appearance,
            tabStyle: tabStyle,
            sessionBackgroundColor: background,
            isFirstResponder: true,
            dimOnlyText: iTermPreferences.bool(forKey: kPreferenceKeyDimOnlyText),
            adjustedDimmingAmount: 0,
            transparencyAlpha: 1) ?? .windowBackgroundColor
        // By guid, not the profile selected, which can change while the sheet is up.
        let model = page.profileModel
        controller.applyBlock = { (dictionary: [AnyHashable: Any]?) in
            guard let dictionary, let current = model.bookmark(withGuid: guid) else {
                return
            }
            iTermProfilePreferences.setObject(dictionary, forKey: KEY_STATUS_BAR_LAYOUT, inProfile: current, model: model)
        }
        // What Cancel puts back: the profile's own layout (the editor's isn't loaded until its
        // view is), or none if it had none, rather than an empty one.
        let saved = profile[KEY_STATUS_BAR_LAYOUT] as? [AnyHashable: Any]
        let wasSet = saved != nil
        let panel = Panel(contentRect: controller.view.frame, styleMask: [.resizable], backing: .buffered, defer: false)
        panel.minSize = controller.view.frame.size
        panel.contentView = controller.view
        let editing = Editing(controller: controller, panel: panel, window: window) { ok in
            withExtendedLifetime(tabStyleDelegate) {}
            if !ok, let current = model.bookmark(withGuid: guid) {
                DLog("Status bar editor canceled; put back the layout")
                if wasSet, let saved {
                    iTermProfilePreferences.setObject(saved, forKey: KEY_STATUS_BAR_LAYOUT, inProfile: current, model: model)
                } else {
                    iTermProfilePreferences.setObjectsFrom([:], removingKeys: [KEY_STATUS_BAR_LAYOUT], inProfile: current, model: model)
                }
            }
        }
        current = editing
        window.beginSheet(panel) { [weak editing] _ in
            editing?.end(ok: controller.ok)
        }
        if let componentIdentifier {
            controller.configureStatusBarComponent(withIdentifier: componentIdentifier)
        }
    }

    private static func sessionBackgroundColor(profile: [AnyHashable: Any], dark: Bool) -> NSColor {
        let key = iTermProfilePreferences.amendedColorKey(KEY_BACKGROUND_COLOR, dark: dark, profile: profile)
        return (profile[key] as? [AnyHashable: Any] as NSDictionary?)?.colorValue() ?? .black
    }

    private static func tabColor(profile: [AnyHashable: Any], dark: Bool) -> NSColor? {
        guard iTermProfilePreferences.bool(forTabColorKey: KEY_USE_TAB_COLOR, dark: dark, profile: profile) else {
            return nil
        }
        return iTermProfilePreferences.color(forTabColorKey: KEY_TAB_COLOR, dark: dark, profile: profile)
    }

    private static func colorMap(profile: [AnyHashable: Any], dark: Bool) -> iTermColorMap {
        let map = iTermColorMap()
        map.mutingAmount = iTermProfilePreferences.float(forColorKey: KEY_CURSOR_BOOST, dark: dark, profile: profile)
        map.dimOnlyText = iTermPreferences.dimOnlyText()
        map.minimumContrast = iTermProfilePreferences.float(forColorKey: KEY_MINIMUM_CONTRAST, dark: dark, profile: profile)
        map.faintTextAlpha = iTermProfilePreferences.float(forColorKey: KEY_FAINT_TEXT_ALPHA, dark: dark, profile: profile)
        return map
    }

    /// The appearance the tab bar's theme draws in.
    private static func themeAppearance(window: NSWindow) -> NSAppearance {
        switch iTermPreferencesTabStyle(rawValue: iTermPreferences.int(forKey: kPreferenceKeyTabStyle)) {
        case .TAB_STYLE_DARK, .TAB_STYLE_DARK_HIGH_CONTRAST:
            return NSAppearance(named: .vibrantDark) ?? window.effectiveAppearance
        case .TAB_STYLE_LIGHT, .TAB_STYLE_LIGHT_HIGH_CONTRAST:
            return NSAppearance(named: .aqua) ?? window.effectiveAppearance
        default:
            return window.effectiveAppearance
        }
    }
}
