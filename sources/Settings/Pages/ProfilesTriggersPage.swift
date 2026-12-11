//
//  ProfilesTriggersPage.swift
//  iTerm2
//
//  Settings › Profiles › Triggers, in the new Settings window. (The classic window keeps them in
//  Profiles › Advanced, in a sheet.) The classic triggers panel is shown in the page.
//

import AppKit

final class ProfilesTriggersPage: SettingsPage {
    static let identifier = "profiles.triggers"
    /// A list, which is better wider.
    static let prefersWideWindow = true
    static let title = LocalizedStringResource("Settings.Navigation.Profiles.Triggers",
                                               defaultValue: "Triggers",
                                               comment: "Title of Profiles › Triggers in the Settings sidebar")
    static let scope = SettingReference.Scope.profile

    init() {}

    func define() -> [SettingsNode] {
        [
            .section(LocalizedStringResource("Settings.Profiles.Triggers.Section",
                                             defaultValue: "Triggers",
                                             comment: "Header of the list of triggers"), [
                .custom(id: "triggers.editor", edits: TriggersEditor.edited) { context in
                    TriggersEditor(context: context)
                }
                .searchKeywords(verbatim: ["regular expression", "regex"])
                // The list takes the height the window has to spare.
                .fillsHeight(minimum: 0),
            ])
            .help(LocalizedStringResource("Settings.Profiles.Triggers.Help",
                                          defaultValue: "Triggers watch for text matching a regular expression to arrive in a terminal session, or for pages and text in a browser session, and then perform an action in response.",
                                          comment: "Help for triggers"),
                  learnMore: URL(string: "https://iterm2.com/documentation-triggers.html")),
            .section([
                // In the classic panel, beside the list's controls: too long for them in many
                // languages.
                .checkbox(LocalizedStringResource("Settings.Profiles.Triggers.InterpolatedStrings",
                                                  defaultValue: "Use interpolated strings for parameters",
                                                  comment: "Checkbox: trigger parameters are interpolated strings (with \\(expressions))"),
                          .triggersUseInterpolatedStrings)
                    // Not offered to Toggle Setting, which changes settings through the classic
                    // window (whose triggers editor has it, out of its reach).
                    .hiddenFromActions(),
                .checkbox(LocalizedStringResource("Settings.Profiles.Triggers.InteractiveApps",
                                                  defaultValue: "Enabled in interactive apps",
                                                  comment: "Checkbox: triggers also run while a full-screen app (like an editor) is running"),
                          .enableTriggersInInteractiveApps)
                    .visible(when: .profileType(.terminal)),
            ]),
        ]
    }
}

/// The classic triggers panel, in the page: the triggers above and the one selected below. Each
/// change is stored as it's made, and can be undone.
final class TriggersEditor: NSView, SettingsFormCustomView, SettingsFormFillingView, SettingsFormStretchingView, TriggerDelegate {
    static let edited: [SettingReference] = [KEY_TRIGGERS, KEY_TRIGGERS_USE_INTERPOLATED_STRINGS].map {
        SettingReference(scope: .profile, name: $0)
    }

    private weak var context: SettingsNodeContext?
    private var controller: TriggerController?
    /// The triggers this editor stored last, to tell its own changes from others'.
    private var lastStored: NSArray?
    private var shownGuid: String?
    private var shownBrowserMode: Bool?
    private var shownInterpolated: Bool?

    init(context: SettingsNodeContext) {
        self.context = context
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightConstraint.isActive = true
    }

    private lazy var heightConstraint = heightAnchor.constraint(greaterThanOrEqualToConstant: 560)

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
    var triggerController: TriggerController? { controller }

    /// Loads the panel for a profile type, moving its content into this view.
    private func loadPanel(browserMode: Bool) {
        controller?.window?.contentView?.removeFromSuperview()
        subviews.forEach { $0.removeFromSuperview() }
        guard let controller = TriggerController(inBrowserMode: browserMode),
              let content = controller.window?.contentView else {
            DLog("Couldn't load the triggers panel")
            return
        }
        controller.delegate = self
        controller.hostWindow = window
        self.controller = controller
        content.removeFromSuperview()
        // Sized in layout(), once there's a size: its subviews resize with it from the size it
        // was made at, so it mustn't pass through an empty frame.
        content.translatesAutoresizingMaskIntoConstraints = true
        addSubview(content)
        self.content = content
        adapted = false
        needsLayout = true
        shownGuid = nil
    }

    private var content: NSView?
    private var adapted = false
    private var panelLayout: EmbeddedPanelLayout?

    override func layout() {
        super.layout()
        guard let content, bounds.width > 0, bounds.height > 0 else {
            return
        }
        content.frame = bounds
        if !adapted {
            adapted = true
            adapt(content)
        }
        panelLayout?.layout(in: self)
        // Side by side or stacked depends on the width.
        if let panelLayout {
            setMinimumHeight(panelLayout.height)
        }
        // The note that nothing is selected, in the middle of the short space left for it,
        // wrapping if it must.
        if let note = controller?.value(forKey: "_noTriggerSelected") as? NSTextField, let detail = note.superview {
            note.lineBreakMode = .byWordWrapping
            note.maximumNumberOfLines = 0
            note.cell?.wraps = true
            note.cell?.isScrollable = false
            let width = max(0, detail.bounds.width - 2 * EmbeddedPanelLayout.margin)
            let height = ceil(note.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 1000)).height ?? note.frame.height)
            note.frame = NSRect(x: EmbeddedPanelLayout.margin,
                                y: max(0, round((detail.bounds.height - height) / 2)),
                                width: width,
                                height: height)
        }
    }

    /// The panel was made for a sheet: it has its own title and Close button, and shows the
    /// triggers beside the selected one.
    private func adapt(_ content: NSView) {
        guard let split = content.subviews.compactMap({ $0 as? NSSplitView }).first,
              split.subviews.count == 2 else {
            DLog("The triggers panel has no split view")
            return
        }
        SettingsListButtons.replaceSquareButtons(in: content)
        var bar = [NSView]()
        for view in content.subviews where view !== split {
            if let button = view as? NSButton, button.action == NSSelectorFromString("closeTriggersSheet:") {
                button.isHidden = true
            } else if let label = view as? NSTextField, !label.isEditable, label.frame.minY >= split.frame.maxY {
                // The panel's title. The page has its own.
                label.isHidden = true
            } else if let button = view as? NSButton,
                      button.bezelStyle == .helpButton || button.action == #selector(TriggerController.toggleUseInterpolatedStrings(_:)) {
                // The page has these: help beside the section's title, and the checkbox below.
                button.isHidden = true
            } else if !view.isHidden {
                bar.append(view)
            }
        }
        let list = split.subviews[0]
        let detail = split.subviews[1]
        let layout = EmbeddedPanelLayout(content: content, list: list, listHeight: 200,
                                         detail: detail, detailInset: EmbeddedPanelLayout.margin, bar: bar)
        split.removeFromSuperview()
        panelLayout = layout
        setMinimumHeight(layout.height)
        NotificationCenter.default.addObserver(self, selector: #selector(selectionDidChange(_:)),
                                               name: NSTableView.selectionDidChangeNotification,
                                               object: list.subviews.lazy.compactMap { ($0 as? NSClipView)?.documentView }.first)
        updateHeightSoon()
    }

    /// When nothing (or more than one) is selected: room for the note that says so.
    private static let emptyDetailHeight: CGFloat = 60

    @objc private func selectionDidChange(_ notification: Notification) {
        updateHeightSoon()
    }

    /// The selected trigger's editor changes once the panel has handled the change.
    private func updateHeightSoon() {
        DispatchQueue.main.async { [weak self] in
            self?.updateHeight()
        }
    }

    /// As tall as the selected trigger's editor, which depends on its action.
    private func updateHeight() {
        guard let panelLayout else {
            return
        }
        var height = Self.emptyDetailHeight
        if let editor = (controller?.value(forKey: "_detailViewController") as? NSViewController)?.view,
           !editor.isHidden {
            height = max(height, ceil(editor.fittingSize.height))
        }
        guard height != panelLayout.detailHeight else {
            return
        }
        DLog("Triggers editor detail height \(height)")
        panelLayout.detailHeight = height
        setMinimumHeight(panelLayout.height)
        needsLayout = true
    }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        let browserMode = context.profileType == .browser
        if browserMode != shownBrowserMode || controller == nil {
            shownBrowserMode = browserMode
            loadPanel(browserMode: browserMode)
        }
        let guid = (context as? PageContext)?.profileIdentifier
        if guid != shownGuid {
            // Undo is for the profile shown: it would change another one unseen.
            clearUndo(window?.undoManager)
            shownGuid = guid
            lastStored = nil
            shownInterpolated = context.value(of: Self.edited[1]) as? Bool ?? false
            controller?.guid = guid
            controller?.windowWillOpen()
            updateHeightSoon()
            return
        }
        // Another change (undo, a script, another window): show it. The editor's own changes
        // are already shown.
        // The checkbox for this is the page's: the panel's own (hidden) one makes new triggers'
        // default parameters.
        let interpolated = context.value(of: Self.edited[1]) as? Bool ?? false
        if interpolated != shownInterpolated {
            shownInterpolated = interpolated
            controller?.useInterpolatedStringsDidChange()
        }
        let stored = context.value(of: Self.edited[0]) as? NSArray
        if stored != lastStored {
            lastStored = stored
            controller?.profileDidChange()
            updateHeightSoon()
        }
    }

    // MARK: Undo

    // Edits are undone while the page shows the profile they were made to. Leaving the page or
    // choosing another profile forgets them.

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            clearUndo(window?.undoManager)
            (context as? PageContext)?.commitDeferredChanges()
        }
        NotificationCenter.default.removeObserver(self, name: NSText.didEndEditingNotification, object: nil)
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        if let newWindow {
            NotificationCenter.default.addObserver(self, selector: #selector(textDidEndEditing(_:)),
                                                   name: NSText.didEndEditingNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(windowDidResignKey(_:)),
                                                   name: NSWindow.didResignKeyNotification, object: newWindow)
        }
        super.viewWillMove(toWindow: newWindow)
    }

    /// Settings went to the background (to try a trigger in a terminal, say) with a field still
    /// focused: sessions get what was typed now.
    @objc private func windowDidResignKey(_ notification: Notification) {
        DLog("Window resigned key; commit trigger edits")
        (context as? PageContext)?.commitDeferredChanges()
    }

    /// The type of the event being handled. Replaceable for tests.
    var currentEventType: () -> NSEvent.EventType? = { NSApp.currentEvent?.type }

    /// Whether a change comes from typing in one of the panel's fields. Buttons and menus don't
    /// take focus from a field, so the event says whether it was typed.
    private var isTyping: Bool {
        guard currentEventType() == .keyDown,
              let editor = window?.firstResponder as? NSText, editor.isFieldEditor,
              let client = editor.delegate as? NSView else {
            return false
        }
        return client.isDescendant(of: self)
    }

    /// Typing in one of the panel's fields ended: sessions get what was typed.
    @objc private func textDidEndEditing(_ notification: Notification) {
        guard let editor = notification.object as? NSText,
              let client = editor.delegate as? NSView, client.isDescendant(of: self) else {
            return
        }
        (context as? PageContext)?.commitDeferredChanges()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Its sheets and alerts go to this window, not the panel it came from.
        controller?.hostWindow = window
    }

    private func clearUndo(_ undoManager: UndoManager?) {
        undoManager?.removeAllActions(withTarget: self)
    }

    /// Stores a value, so that undoing restores the one it replaces.
    private func store(_ value: Any?, for setting: SettingReference) {
        guard let context else {
            return
        }
        let previous = context.value(of: setting)
        DLog("Store \(setting.name)")
        // Before storing: storing refreshes the page, which mustn't reload the panel (and the
        // field being typed in) for this editor's own change.
        if setting == Self.edited[0] {
            lastStored = value as? NSArray
        }
        if isTyping, let page = context as? PageContext {
            // Saved now, but sessions get it every few seconds and when the edit ends, not on
            // every keystroke.
            page.setDeferringSideEffects(value, for: setting)
        } else {
            context.set(value, for: setting)
        }
        guard let undoManager = window?.undoManager else {
            return
        }
        undoManager.registerUndo(withTarget: self) { editor in
            editor.store(previous, for: setting)
            // The panel shows what was restored.
            editor.lastStored = nil
            editor.controller?.profileDidChange()
        }
        undoManager.setActionName(String(localized: "Settings.Profiles.Triggers.EditUndo",
                                         defaultValue: "Edit Triggers",
                                         comment: "Name of the undoable action of editing triggers"))
    }

    // MARK: TriggerDelegate

    func triggerChanged(_ controller: TriggerController, newValue value: [Any]) {
        store(value, for: Self.edited[0])
        // A different action has different parameters.
        updateHeightSoon()
    }

    func triggerSetUseInterpolatedStrings(_ useInterpolatedStrings: Bool) {
        store(useInterpolatedStrings, for: Self.edited[1])
    }

    func triggersCloseSheet() {
        // There's no sheet; the panel is in the page.
    }
}
