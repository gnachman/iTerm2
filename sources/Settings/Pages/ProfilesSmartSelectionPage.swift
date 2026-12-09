//
//  ProfilesSmartSelectionPage.swift
//  iTerm2
//
//  Settings › Profiles › Smart Selection, in the new Settings window. (The classic window keeps
//  it in Profiles › Advanced, in a sheet.) The classic panel is shown in the page. Only terminal
//  profiles have it.
//

import AppKit

final class ProfilesSmartSelectionPage: SettingsPage {
    static let identifier = "profiles.smartSelection"
    /// A list, which is better wider.
    static let prefersWideWindow = true
    static let title = LocalizedStringResource("Settings.Navigation.Profiles.SmartSelection",
                                               defaultValue: "Smart Selection",
                                               comment: "Title of Profiles › Smart Selection in the Settings sidebar")
    static let scope = SettingReference.Scope.profile

    init() {}

    /// The rules' editor, whose playground the Playground section shows.
    private weak var editor: SmartSelectionEditor?

    func define() -> [SettingsNode] {
        [
            .section(LocalizedStringResource("Settings.Profiles.SmartSelection.Rules",
                                             defaultValue: "Rules",
                                             comment: "Header of the smart selection rules"), [
                .custom(id: "smartSelection.editor", edits: [SmartSelectionEditor.setting]) { [weak self] context in
                    let editor = SmartSelectionEditor(context: context)
                    self?.editor = editor
                    return editor
                }
                .searchKeywords([
                    LocalizedStringResource("Settings.Search.SmartSelection.Name", defaultValue: "Smart selection", comment: "Words that find a setting in Settings search, from what the classic Settings window said about it. Not shown."),
                ])
                .searchKeywords(verbatim: ["regular expression", "regex"])
                // The list takes the height the window has to spare.
                .fillsHeight(minimum: 0),
            ])
            .help(LocalizedStringResource("Settings.Profiles.SmartSelection.Help",
                                          defaultValue: "Quadruple-clicking selects the text around the click that best matches one of these rules, like a URL, an email address or a file path. A rule’s actions are offered in the context menu when you right-click text it matches.",
                                          comment: "Help for smart selection"),
                  learnMore: URL(string: "https://iterm2.com/smartselection.html")),
            // Tests every rule, whichever is selected, so not with the selected rule.
            .section(LocalizedStringResource("Settings.Profiles.SmartSelection.Playground",
                                             defaultValue: "Playground",
                                             comment: "Header of the text area for trying smart selection rules"), [
                .custom(id: "smartSelection.playground") { [weak self] _ in
                    self?.editor?.playground ?? SmartSelectionPlayground(views: [])
                },
            ]),
            // In the classic panel, beside the rules' controls: too long for them in many
            // languages.
            .section(LocalizedStringResource("Settings.Profiles.SmartSelection.Debugging",
                                             defaultValue: "Debugging",
                                             comment: "Header of settings for debugging smart selection"), [
                // Not a profile setting: it's for every profile, stored locally.
                .checkbox(LocalizedStringResource("Settings.Profiles.SmartSelection.Logging",
                                                  defaultValue: "Log debug info to Console.app",
                                                  comment: "Checkbox: smart selection explains what it matched in Console.app"),
                          synthetic: "smartSelection.logging",
                          get: { _ in SmartSelectionController.logDebugInfo() },
                          set: { _, on in SmartSelectionController.setLogDebugInfo(on) }),
            ]),
        ]
    }
}

/// The classic smart selection panel, in the page (see EmbeddedPanelLayout): the rules with
/// their controls, and the selected rule and the playground below.
final class SmartSelectionEditor: NSView, SettingsFormCustomView, SettingsFormFillingView, SettingsFormStretchingView, SmartSelectionDelegate {
    static let setting = SettingReference(scope: .profile, name: KEY_SMART_SELECTION_RULES)

    private weak var context: SettingsNodeContext?
    private let controller = SmartSelectionController(windowNibName: "SmartSelectionPanel")
    private var content: NSView?
    private var panelLayout: EmbeddedPanelLayout?
    private var shownGuid: String?
    /// The playground, which the page shows in a section of its own.
    private(set) var playground = SmartSelectionPlayground(views: [])

    init(context: SettingsNodeContext) {
        self.context = context
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        controller.delegate = self
        loadPanel()
        heightConstraint.isActive = true
        updateHeight()
        if let table = controller.value(forKey: "tableView_") as? NSTableView {
            NotificationCenter.default.addObserver(self, selector: #selector(selectionDidChange(_:)),
                                                   name: NSTableView.selectionDidChangeNotification,
                                                   object: table)
        } else {
            DLog("The smart selection panel has no table")
        }
    }

    private lazy var heightConstraint = heightAnchor.constraint(greaterThanOrEqualToConstant: panelLayout?.height ?? 0)
    /// The selected rule's height, as in the classic panel.
    private var fullDetailHeight: CGFloat = 0
    /// The note shown when no rule (or several) is selected, and where the panel puts it.
    private var noRuleNote: NSTextField?
    private var noRuleNoteFrame = NSRect.zero

    /// When nothing (or more than one) is selected: room for the note that says so, as in
    /// Triggers.
    private static let emptyDetailHeight: CGFloat = 60

    @objc private func selectionDidChange(_ notification: Notification) {
        // Once the panel has shown or hidden the rule's views.
        DispatchQueue.main.async { [weak self] in
            self?.updateHeight()
        }
    }

    /// As tall as the selected rule's views, or short with only the note.
    private func updateHeight() {
        guard let panelLayout else {
            return
        }
        let hasSelection = !((controller.value(forKey: "_detailView") as? NSView)?.isHidden ?? false)
        let height = hasSelection ? fullDetailHeight : Self.emptyDetailHeight
        if let noRuleNote {
            noRuleNote.frame.origin.y = hasSelection ? noRuleNoteFrame.minY : ((height - noRuleNote.frame.height) / 2).rounded()
        }
        guard height != panelLayout.detailHeight else {
            return
        }
        DLog("Smart selection detail height \(height)")
        panelLayout.detailHeight = height
        setMinimumHeight(panelLayout.height)
        needsLayout = true
    }

    // MARK: SettingsFormFillingView

    var minimumFillHeightDidChange: (() -> Void)?
    var minimumFillHeight: CGFloat { heightConstraint.constant }

    /// The panel's own height is the least it can be; the page may make it taller (the list
    /// takes the rest).
    private func setMinimumHeight(_ height: CGFloat) {
        guard heightConstraint.constant != height else {
            return
        }
        heightConstraint.constant = height
        minimumFillHeightDidChange?()
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    /// Test hook: the panel's controller.
    var smartSelectionController: SmartSelectionController { controller }

    private func loadPanel() {
        guard let content = controller.window?.contentView else {
            DLog("Couldn't load the smart selection panel")
            return
        }
        content.removeFromSuperview()
        content.translatesAutoresizingMaskIntoConstraints = true
        guard let rules = content.subviews.compactMap({ $0 as? NSScrollView }).min(by: { $0.frame.minX < $1.frame.minX }) else {
            DLog("The smart selection panel has no rules table")
            return
        }
        // The panel's views: the rules on the left with their controls under them, the selected
        // rule and the playground on the right. The sheet's title and Close give way to the
        // page's.
        SettingsListButtons.replaceSquareButtons(in: content)
        var detailViews = [NSView]()
        var bar = [NSView]()
        for view in content.subviews where view !== rules {
            if let button = view as? NSButton,
               [#selector(SmartSelectionController.help(_:)), #selector(SmartSelectionController.logDebugInfoChanged(_:))].contains(button.action) {
                // The page has these: help beside the section's title, and the checkbox below.
                button.isHidden = true
            } else if let button = view as? NSButton, button.action == NSSelectorFromString("closeSmartSelectionSheet:") {
                button.isHidden = true
            } else if view.frame.minY >= rules.frame.maxY {
                // The title.
                view.isHidden = true
            } else if view.frame.minX >= rules.frame.maxX {
                detailViews.append(view)
            } else if !view.isHidden {
                bar.append(view)
            }
        }
        // The selected rule's views, in one view that keeps their places, all as wide as the
        // rules: the form's fields stretch, and the controls after them go to its right edge.
        let form = controller.value(forKey: "_detailView") as? NSView
        form?.autoresizesSubviews = true
        let stretching = [controller.value(forKey: "_nameTextField") as? NSView,
                          (controller.value(forKey: "_regexTextView") as? NSView)?.enclosingScrollView,
                          controller.value(forKey: "_precisionButton") as? NSView]
        for view in stretching.compactMap({ $0 }) {
            view.autoresizingMask.remove([.minXMargin, .maxXMargin])
            view.autoresizingMask.insert(.width)
        }
        // The nib puts these bezels a few points past the fields' edge; line them up with it.
        if let precision = controller.value(forKey: "_precisionButton") as? NSView {
            precision.frame.size.width -= 4
        }
        if let actions = controller.value(forKey: "_actionsButton") as? NSButton {
            actions.frame.origin.x -= 7
            // Wide enough for its title in every language, keeping its right edge.
            let width = max(actions.frame.width, ceil(actions.cell?.cellSize.width ?? 0))
            actions.frame.origin.x -= width - actions.frame.width
            actions.frame.size.width = width
        }
        // Ends with “…” when a translation is longer than the playground is wide.
        if let label = controller.value(forKey: "_playgroundResultLabel") as? NSTextField {
            label.lineBreakMode = .byTruncatingTail
            label.cell?.truncatesLastVisibleLine = true
        }
        for key in ["_visualizationButton", "_actionsButton"] {
            if let view = controller.value(forKey: key) as? NSView {
                view.autoresizingMask.remove(.maxXMargin)
                view.autoresizingMask.insert(.minXMargin)
            }
        }
        // The playground goes to its own section, with the divider between it and the rule.
        let playgroundViews = [(controller.value(forKey: "_playgroundTextView") as? NSView)?.enclosingScrollView,
                               controller.value(forKey: "_playgroundResultLabel") as? NSView].compactMap { $0 }
        for divider in detailViews.compactMap({ $0 as? NSBox }) where divider.boxType == .separator {
            divider.removeFromSuperview()
        }
        detailViews.removeAll { view in playgroundViews.contains { $0 === view } || (view as? NSBox)?.boxType == .separator }
        playground = SmartSelectionPlayground(views: playgroundViews)
        let union = detailViews.map(\.frame).reduce(NSRect.null) { $0.union($1) }
        let detail = NSView(frame: union)
        detail.autoresizesSubviews = true
        for view in detailViews {
            view.removeFromSuperview()
            view.frame = view.frame.offsetBy(dx: -union.minX, dy: -union.minY)
            view.autoresizingMask.remove([.minXMargin, .maxXMargin])
            view.autoresizingMask.insert(.width)
            detail.addSubview(view)
        }
        content.addSubview(detail)
        addSubview(content)
        self.content = content
        // As tall as in the classic window's panel.
        fullDetailHeight = detail.frame.height
        noRuleNote = controller.value(forKey: "_noRuleSelected") as? NSTextField
        noRuleNoteFrame = noRuleNote?.frame ?? .zero
        // Placed by updateHeight(), not by the detail's height changing.
        noRuleNote?.autoresizingMask.remove([.minYMargin, .maxYMargin, .height])
        panelLayout = EmbeddedPanelLayout(content: content, list: rules, listHeight: rules.frame.height,
                                          detail: detail, detailInset: form?.frame.minX ?? 0, bar: bar)
    }

    override func layout() {
        super.layout()
        guard let content, bounds.width > 0 else {
            return
        }
        content.frame = bounds
        panelLayout?.layout(in: self)
        // Side by side or stacked depends on the width.
        if let panelLayout {
            setMinimumHeight(panelLayout.height)
        }
    }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        let guid = (context as? PageContext)?.profileIdentifier
        let stored = context.value(of: Self.setting) as? NSArray
        if guid != shownGuid {
            shownGuid = guid
            shownRules = stored
            controller.guid = guid
            controller.windowWillOpen()
            // Another profile's rules may be selected differently.
            selectionDidChange(Notification(name: NSTableView.selectionDidChangeNotification))
        } else if stored != shownRules {
            shownRules = stored
            // Changed elsewhere (the classic window, a script, a dynamic profile): the table
            // mustn't keep rows that are gone. The panel's own edits are shown already, and
            // reloading would reset the field being typed in. Checked once the panel is done:
            // it stores rules before it updates its table.
            DispatchQueue.main.async { [weak self] in
                guard let self else {
                    return
                }
                let table = self.controller.value(forKey: "tableView_") as? NSTableView
                let editingHere = (self.window?.firstResponder as? NSView)?.isDescendant(of: self) ?? false
                if table?.numberOfRows != self.controller.rules.count || !editingHere {
                    self.controller.reloadData()
                }
            }
        }
    }

    /// The rules last shown, to notice changes made elsewhere.
    private var shownRules: NSArray?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Its Actions sheet and links go to this window, not the panel it came from.
        controller.hostWindow = window
    }

    // MARK: Undo

    // Rule edits are undone with the window's other edits while the page shows the profile
    // they were made to (the controller forgets them when the profile changes).

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            window?.undoManager?.removeAllActions(withTarget: controller)
        }
        super.viewWillMove(toWindow: newWindow)
    }

    // MARK: SmartSelectionDelegate

    func smartSelectionChanged(_ controller: SmartSelectionController?) {
        // As the classic window does: the panel saved the rules to the profile.
        DLog("Smart selection rules changed")
        ProfileModel.sharedInstance().flush()
        NotificationCenter.default.post(name: NSNotification.Name(kReloadAllProfiles), object: nil)
    }
}

/// The classic panel's playground (its text and what the rules match in it), in a section of the
/// page.
final class SmartSelectionPlayground: NSView, SettingsFormCustomView, SettingsFormStretchingView {
    init(views: [NSView]) {
        let union = views.map(\.frame).reduce(NSRect.null) { $0.union($1) }
        super.init(frame: union.isNull ? .zero : NSRect(origin: .zero, size: union.size))
        translatesAutoresizingMaskIntoConstraints = false
        autoresizesSubviews = true
        for view in views {
            view.removeFromSuperview()
            view.frame = view.frame.offsetBy(dx: -union.minX, dy: -union.minY)
            view.autoresizingMask = [.width]
            addSubview(view)
        }
        heightAnchor.constraint(equalToConstant: union.isNull ? 0 : union.height).isActive = true
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {}
}
