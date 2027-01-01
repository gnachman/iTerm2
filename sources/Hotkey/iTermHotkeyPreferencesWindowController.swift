//
//  iTermHotkeyPreferencesWindowController.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 5/24/16.
//

import AppKit

// The sheet that configures a profile's dedicated hotkey window: its hotkey,
// a double-tapped modifier that also opens it, whether it is pinned (stays
// open when it loses keyboard focus), whether it reopens when the app is
// activated, animates and floats, and what a click on the Dock icon does. It
// is the File's Owner of iTermHotkeyPreferencesWindowController.xib, which
// also holds the Additional Hotkeys panel, a second sheet with a table of
// further hotkeys for the same window.
//
// Assign a model before use. Assigning it fills the controls from it, and
// each control writes its value into the model as soon as the user changes
// it. The callers copy the model into the profile when the sheet ends with
// OK, and ignore it when it ends with Cancel.
@objc(iTermHotkeyPreferencesWindowController)
class iTermHotkeyPreferencesWindowController: NSWindowController, iTermShortcutInputViewDelegate,
                                              NSTableViewDelegate, NSTableViewDataSource {
    // The xib connects the controls by these key-value coding names.
    @IBOutlet @objc(_hotKey) var hotKey: iTermShortcutInputView?
    @IBOutlet @objc(_ok) var okButton: NSButton?
    @IBOutlet @objc(_explanation) var explanation: NSTextField?
    @IBOutlet @objc(_duplicateWarning) var duplicateWarning: NSTextField?
    @IBOutlet @objc(_duplicateWarningForModifierActivation) var duplicateWarningForModifierActivation: NSTextField?

    @IBOutlet @objc(_activateWithModifier) var activateWithModifier: NSButton?
    @IBOutlet @objc(_modifierActivation) var modifierActivation: NSPopUpButton?

    // Check boxes.
    @IBOutlet @objc(_pinned) var pinned: NSButton?
    @IBOutlet @objc(_showAutoHiddenWindowOnAppActivation) var showAutoHiddenWindowOnAppActivation: NSButton?
    @IBOutlet @objc(_animate) var animate: NSButton?
    @IBOutlet @objc(_floats) var floats: NSButton?

    // Radio buttons.
    @IBOutlet @objc(_doNotShowOnDockClick) var doNotShowOnDockClick: NSButton?
    @IBOutlet @objc(_alwaysShowOnDockClick) var alwaysShowOnDockClick: NSButton?
    @IBOutlet @objc(_showIfNoWindowsOpenOnDockClick) var showIfNoWindowsOpenOnDockClick: NSButton?

    @IBOutlet @objc(_editAdditionalButton) var editAdditionalButton: NSButton?
    @IBOutlet @objc(_removeAdditional) var removeAdditional: NSButton?
    @IBOutlet @objc(_editAdditionalWindow) var editAdditionalWindow: NSPanel?
    @IBOutlet @objc(_tableView) var tableView: NSTableView?

    // The rows of the additional hotkeys table. It holds a value only while
    // the Additional Hotkeys sheet is open. It is exposed to the Objective-C
    // runtime so that key-value coding can reach it.
    @objc(_mutableShortcuts) private var mutableShortcuts: [iTermShortcut]?

    // An explanation set before the nib is loaded, shown once it is.
    private var pendingExplanation: String?

    private var modelStorage: iTermHotkeyPreferencesModel?

    // The settings being edited. Assigning it loads the window and fills the
    // controls from it. The controls then change it as the user uses them.
    @objc var model: iTermHotkeyPreferencesModel? {
        get {
            return modelStorage
        }
        set {
            _ = window
            modelStorage = newValue
            modelDidChange()
            updateViewsEnabled()
        }
    }

    // The hotkeys of other profiles, each an iTermHotKeyDescriptor
    // dictionary. A hotkey of this profile that is among them gets a warning.
    @objc var descriptorsInUseByOtherProfiles: [[AnyHashable: Any]]?

    @objc convenience init() {
        self.init(windowNibName: NSStringFromClass(Self.self))
    }

    override func awakeFromNib() {
        hotKey?.leaderAllowed = false
        hotKey?.purpose = .hotkey
        if let pendingExplanation {
            explanation?.stringValue = pendingExplanation
            self.pendingExplanation = nil
        }
    }

    // MARK: - APIs

    @objc(setExplanation:)
    func setExplanation(_ explanation: String) {
        if let field = self.explanation {
            field.stringValue = explanation
        } else {
            pendingExplanation = explanation
        }
    }

    // Shows the Additional Hotkeys panel as a sheet on `window`. When it
    // closes, the model's alternate shortcuts are the rows that were
    // recorded, and `completion` runs. Nothing happens when the sheet closes
    // after this controller has gone away.
    @objc(editAdditionalHotKeysInWindow:completion:)
    func editAdditionalHotKeys(in window: NSWindow?, completion: (() -> Void)?) {
        // Loads the nib, which has the panel.
        _ = self.window
        mutableShortcuts = model?.alternateShortcuts ?? []
        tableView?.reloadData()
        if let editAdditionalWindow {
            window?.beginSheet(editAdditionalWindow) { [weak self] _ in
                guard let self else {
                    return
                }
                // A row that was added but never recorded is not assigned.
                model?.alternateShortcuts = mutableShortcuts?.filter { $0.isAssigned }
                mutableShortcuts = nil
                completion?()
            }
        }
        updateAdditionalHotKeysViews()
    }

    // MARK: - Private

    // A control that is not loaded reads as off.
    private func isOn(_ button: NSButton?) -> Bool {
        return button?.state == .on
    }

    private func isOff(_ button: NSButton?) -> Bool {
        return (button?.state ?? .off) == .off
    }

    private func isInUseByOtherProfiles(_ descriptor: [AnyHashable: Any]?) -> Bool {
        guard let descriptor else {
            return false
        }
        // The descriptors are dictionaries of numbers. NSArray compares them
        // with -isEqual:, which a Swift array of [AnyHashable: Any] cannot
        // do because its elements are not Equatable.
        return (descriptorsInUseByOtherProfiles as NSArray?)?.contains(descriptor) ?? false
    }

    private func updateViewsEnabled() {
        let hotKeyAssigned = model?.hotKeyAssigned ?? false
        let buttons = [pinned, showAutoHiddenWindowOnAppActivation, animate, floats, doNotShowOnDockClick,
                       alwaysShowOnDockClick, showIfNoWindowsOpenOnDockClick]
        for button in buttons {
            button?.isEnabled = hotKeyAssigned
        }
        // A main hotkey that is not assigned, and a modifier activation that
        // is not on, have no descriptor, and no descriptor means no
        // duplicate.
        duplicateWarning?.isHidden = !isInUseByOtherProfiles(model?.primaryShortcut?.descriptor)
        duplicateWarningForModifierActivation?.isHidden = !isInUseByOtherProfiles(modifierActivationDescriptor)
        showAutoHiddenWindowOnAppActivation?.isEnabled = hotKeyAssigned && isOff(pinned)
        modifierActivation?.isEnabled = isOn(activateWithModifier)
        editAdditionalButton?.isEnabled = model?.primaryShortcut?.isAssigned ?? false
    }

    private var modifierActivationDescriptor: [AnyHashable: Any]? {
        guard let model, model.hasModifierActivation else {
            return nil
        }
        return NSDictionary.descriptor(with: model.modifierActivation)
    }

    private func modelDidChange() {
        let model = self.model
        activateWithModifier?.state = model?.hasModifierActivation == true ? .on : .off
        // The tag is the enum's raw value. Converting its bits keeps a raw
        // value above Int.max, which only a hand-edited profile could hold,
        // from trapping.
        modifierActivation?.selectItem(withTag: Int(bitPattern: model?.modifierActivation.rawValue ?? 0))
        hotKey?.shortcut = model?.primaryShortcut

        let autoHide = model?.autoHide ?? false
        pinned?.state = autoHide ? .off : .on
        showAutoHiddenWindowOnAppActivation?.isEnabled = autoHide
        showAutoHiddenWindowOnAppActivation?.state = model?.showAutoHiddenWindowOnAppActivation == true ? .on : .off
        animate?.state = model?.animate == true ? .on : .off
        floats?.state = model?.floats == true ? .on : .off

        switch model?.dockPreference ?? .doNotShow {
        case .doNotShow:
            doNotShowOnDockClick?.state = .on
        case .alwaysShow:
            alwaysShowOnDockClick?.state = .on
        case .showIfNoOtherWindowsOpen:
            showIfNoWindowsOpenOnDockClick?.state = .on
        @unknown default:
            break
        }
        updateViewsEnabled()
    }

    private func updateAdditionalHotKeysViews() {
        removeAdditional?.isEnabled = (tableView?.numberOfSelectedRows ?? 0) > 0
    }

    // MARK: - Actions

    @IBAction @objc(settingChanged:)
    func settingChanged(_ sender: Any?) {
        if let model {
            model.hasModifierActivation = isOn(activateWithModifier)
            // The menu items' tags are the enum's raw values. With no item
            // selected the tag is -1, stored as its bit pattern. An imported
            // Objective-C enum accepts any raw value, so the fallback is never
            // used.
            let tag = modifierActivation?.selectedTag() ?? 0
            model.modifierActivation = iTermHotKeyModifierActivation(rawValue: UInt(bitPattern: tag)) ?? .control

            model.autoHide = isOff(pinned)
            model.showAutoHiddenWindowOnAppActivation = isOn(showAutoHiddenWindowOnAppActivation)
            model.animate = isOn(animate)
            model.floats = isOn(floats)

            if isOn(showIfNoWindowsOpenOnDockClick) {
                model.dockPreference = .showIfNoOtherWindowsOpen
            } else if isOn(alwaysShowOnDockClick) {
                model.dockPreference = .alwaysShow
            } else {
                model.dockPreference = .doNotShow
            }
        }
        modelDidChange()
    }

    // Ends the sheet that holds the button, which is either this window or
    // the Additional Hotkeys panel, with the OK return code.
    @IBAction @objc(ok:)
    func ok(_ sender: Any?) {
        guard let sheet = (sender as? NSView)?.window else {
            return
        }
        sheet.sheetParent?.endSheet(sheet, returnCode: .OK)
    }

    @IBAction @objc(cancel:)
    func cancel(_ sender: Any?) {
        guard let window else {
            return
        }
        window.sheetParent?.endSheet(window, returnCode: .cancel)
    }

    @IBAction @objc(editAdditionalHotKeys:)
    func editAdditionalHotKeys(_ sender: Any?) {
        editAdditionalHotKeys(in: window, completion: nil)
    }

    @IBAction @objc(addAdditionalShortcut:)
    func addAdditionalShortcut(_ sender: Any?) {
        mutableShortcuts?.append(iTermShortcut())
        tableView?.reloadData()
        updateAdditionalHotKeysViews()
    }

    @IBAction @objc(removeAdditionalShortcut:)
    func removeAdditionalShortcut(_ sender: Any?) {
        if var shortcuts = mutableShortcuts, let selection = tableView?.selectedRowIndexes {
            for index in selection.reversed() {
                shortcuts.remove(at: index)
            }
            mutableShortcuts = shortcuts
        }
        tableView?.reloadData()
        updateAdditionalHotKeysViews()
    }

    // MARK: - iTermShortcutInputViewDelegate

    // The hotkey field sends a key press, or nil when its clear button is
    // clicked. Clearing the main hotkey makes the first additional hotkey the
    // main one, if there is one.
    @objc(shortcutInputView:didReceiveKeyPressEvent:)
    func shortcutInputView(_ view: iTermShortcutInputView?, didReceiveKeyPress event: NSEvent?) {
        if event == nil, let model, let first = model.alternateShortcuts?.first {
            model.primaryShortcut = first
            view?.stringValue = first.stringValue
            model.alternateShortcuts = Array(model.alternateShortcuts?.dropFirst() ?? [])
            modelDidChange()
        } else {
            model?.primaryShortcut = event.map { iTermShortcut(event: $0) }
            modelDidChange()
        }
        updateViewsEnabled()
    }

    // MARK: - NSTableViewDelegate

    @objc(tableViewSelectionDidChange:)
    func tableViewSelectionDidChange(_ notification: Notification) {
        removeAdditional?.isEnabled = tableView?.selectedRow != -1
        updateAdditionalHotKeysViews()
    }

    // MARK: - NSTableViewDataSource

    @objc(numberOfRowsInTableView:)
    func numberOfRows(in tableView: NSTableView) -> Int {
        return mutableShortcuts?.count ?? 0
    }

    @objc(tableView:objectValueForTableColumn:row:)
    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        return iTermAdditionalHotKeyObjectValue.objectValue(shortcut: mutableShortcuts?[row],
                                                            inUseDescriptors: descriptorsInUseByOtherProfiles as NSArray?)
    }
}
