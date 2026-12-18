//
//  ManualAIModelsCoordinator.swift
//  iTerm2SharedARC
//
//  Shows the manual AI models sheet and saves what's done in it. Shared by the classic and new
//  Settings windows. Ported from GeneralPreferencesViewController's
//  iTermManualAIModelsPanelDelegate methods.
//

import AppKit

@objc(iTermManualAIModelsCoordinator)
final class ManualAIModelsCoordinator: NSObject, iTermManualAIModelsPanelDelegate {
    private let settings = AIModelSettings.shared
    private weak var parent: NSWindow?
    /// Kept while their sheets are up.
    private var panel: iTermManualAIModelsPanelController?
    private var editor: iTermManualAIModelEditorController?
    private var completion: (() -> Void)?

    /// Shows the sheet on `window`. `completion` runs once it's closed.
    @objc(presentInWindow:completion:)
    func present(in window: NSWindow?, completion: @escaping () -> Void) {
        guard let window, panel == nil else {
            return
        }
        settings.warnAboutLegacyGlobalHeadersIfNeeded()
        let configurations = settings.configurations.map { $0 as? [AnyHashable: Any] ?? [:] }
        guard let panel = iTermManualAIModelsPanelController(configurations: configurations,
                                                             defaultModelName: settings.defaultManualModelName,
                                                             economyModelName: settings.economyModelName,
                                                             selectedIndex: 0) else {
            return
        }
        panel.delegate = self
        self.panel = panel
        parent = window
        self.completion = completion
        window.beginSheet(panel.window) { [weak self] _ in
            guard let self else {
                return
            }
            self.panel = nil
            // A catch-all, so no edit can leave a window's model menu stale.
            NotificationCenter.default.post(name: AIModelSettings.didChange, object: nil)
            self.completion?()
            self.completion = nil
        }
    }

    private func isValid(_ row: Int, in panel: iTermManualAIModelsPanelController) -> Bool {
        guard row >= 0, row < panel.configurations.count else {
            NSSound.beep()
            return false
        }
        return true
    }

    private func rows(_ panel: iTermManualAIModelsPanelController) -> [NSDictionary] {
        (panel.configurations as NSArray).compactMap { $0 as? NSDictionary }
    }

    private func configuration(at index: Int, of panel: iTermManualAIModelsPanelController) -> NSDictionary {
        rows(panel)[index]
    }

    private func name(of configuration: NSDictionary) -> String? {
        configuration[kAIManualModelNameKey] as? String
    }

    private func updateDesignations(of panel: iTermManualAIModelsPanelController) {
        panel.defaultModelName = settings.defaultManualModelName
        panel.economyModelName = settings.economyModelName
    }

    private func save(_ panel: iTermManualAIModelsPanelController) {
        settings.saveConfigurations(rows(panel))
    }

    private func refreshWindows() {
        NotificationCenter.default.post(name: AIModelSettings.didChange, object: nil)
    }

    // MARK: - iTermManualAIModelsPanelDelegate

    func manualModelsPanelDone(_ panel: iTermManualAIModelsPanelController) {
        parent?.endSheet(panel.window, returnCode: .OK)
    }

    func manualModelsPanelAdd(_ panel: iTermManualAIModelsPanelController) {
        presentEditor(for: panel, base: nil, isEditing: false, editingIndex: -1)
    }

    func manualModelsPanel(_ panel: iTermManualAIModelsPanelController, editRow row: Int) {
        guard isValid(row, in: panel) else {
            return
        }
        presentEditor(for: panel, base: configuration(at: row, of: panel), isEditing: true, editingIndex: row)
    }

    func manualModelsPanel(_ panel: iTermManualAIModelsPanelController, duplicateRow row: Int) {
        guard isValid(row, in: panel) else {
            return
        }
        let copy = configuration(at: row, of: panel).mutableCopy() as! NSMutableDictionary
        copy[kAIManualModelKeySourceIDKey] = copy[kAIManualModelIDKey]
        copy[kAIManualModelIDKey] = UUID().uuidString
        let original = copy[kAIManualModelNameKey] as? String ?? String(localized: "AIManualModels.ManualModelDefault",
                                                                       defaultValue: "Manual model",
                                                                       comment: "Default name for a manual AI model with no name")
        copy[kAIManualModelNameKey] = String(format: String(localized: "AIManualModels.CopySuffix",
                                                            defaultValue: "%@ copy",
                                                            comment: "Name given to a duplicated manual AI model; %@ is the original name"),
                                             original)
        presentEditor(for: panel, base: copy, isEditing: false, editingIndex: -1)
    }

    func manualModelsPanel(_ panel: iTermManualAIModelsPanelController, deleteRow row: Int) {
        guard isValid(row, in: panel) else {
            return
        }
        let deleted = configuration(at: row, of: panel)
        // A key kept just for this model goes with it.
        if let id = deleted[kAIManualModelIDKey] as? String,
           AIModelCredentialObjC.kind(storedValue: deleted[kAIManualModelCredentialKey]) == .modelKey {
            AITermControllerObjC.setModelAPIKey(nil, forConfigurationID: id)
        }
        let deletedName = name(of: deleted)
        let deletingDefault = deletedName != nil && deletedName == settings.defaultManualModelName
        let deletingEconomy = deletedName != nil && deletedName == settings.economyModelName
        panel.configurations.removeObject(at: row)
        let nextIndex = min(row, panel.configurations.count - 1)
        save(panel)
        if deletingEconomy {
            settings.economyModelName = nil
        }
        if deletingDefault {
            // The next model becomes the default, or the vendor's recommended one with none.
            if let replacement = Self.replacementDefault(at: row, in: rows(panel)) {
                settings.selectAsDefault(configuration: replacement)
            } else {
                settings.selectAsDefault(provider: storedVendor)
            }
        } else {
            refreshWindows()
        }
        updateDesignations(of: panel)
        panel.reloadSelecting(nextIndex)
    }

    /// What becomes the default when the one at `row` is deleted from before `configurations`:
    /// the next entry that can be a default (an auto-discover entry can't), else the nearest one
    /// before it, else none, for the vendor's recommended model.
    static func replacementDefault(at row: Int, in configurations: [NSDictionary]) -> NSDictionary? {
        func usable(_ configuration: NSDictionary) -> Bool {
            !AIModelSettings.bool(in: configuration as? [AnyHashable: Any] ?? [:], forKey: kAIManualModelDynamicModelsKey)
        }
        let start = max(0, min(row, configurations.count))
        return configurations[start...].first(where: usable)
            ?? configurations[..<start].reversed().first(where: usable)
    }

    private var storedVendor: iTermAIVendor {
        iTermAIVendor(rawValue: iTermPreferences.unsignedInteger(forKey: kPreferenceKeyAIVendor)) ?? .openAI
    }

    func manualModelsPanel(_ panel: iTermManualAIModelsPanelController, setDefaultRow row: Int) {
        guard isValid(row, in: panel) else {
            return
        }
        save(panel)
        let rowName = name(of: configuration(at: row, of: panel))
        if rowName != nil, rowName == settings.defaultManualModelName {
            // Toggled off: the vendor's recommended model.
            settings.selectAsDefault(provider: storedVendor)
        } else {
            // This drops the economy designation if this row had it: a model can't be both.
            settings.selectAsDefault(configuration: configuration(at: row, of: panel))
        }
        updateDesignations(of: panel)
        panel.reloadSelecting(row)
    }

    func manualModelsPanel(_ panel: iTermManualAIModelsPanelController, setEconomyRow row: Int) {
        guard isValid(row, in: panel) else {
            return
        }
        save(panel)
        guard let rowName = name(of: configuration(at: row, of: panel)), !rowName.isEmpty else {
            NSSound.beep()
            return
        }
        if rowName == settings.economyModelName {
            // Toggled off.
            settings.economyModelName = nil
        } else {
            // The default can't also be the economy model. The toggle is disabled for the
            // default's row, so this is only defense in depth.
            if rowName == settings.defaultManualModelName {
                return
            }
            settings.economyModelName = rowName
        }
        panel.economyModelName = settings.economyModelName
        panel.reloadSelecting(row)
    }

    // MARK: - Editor

    /// Shows the add or edit sheet on the panel and saves what it makes.
    private func presentEditor(for panel: iTermManualAIModelsPanelController,
                               base: NSDictionary?,
                               isEditing: Bool,
                               editingIndex: Int) {
        guard let editor = iTermManualAIModelEditorController(configuration: (base ?? settings.newConfiguration()) as? [AnyHashable: Any] ?? [:],
                                                              isEditing: isEditing) else {
            return
        }
        self.editor = editor
        editor.beginSheetModal(for: panel.window, nameIsTaken: { name in
            for (index, other) in self.rows(panel).enumerated() where index != editingIndex {
                if (other[kAIManualModelNameKey] as? String) == name {
                    return true
                }
            }
            return false
        }, completion: { [weak self] result in
            guard let self else {
                return
            }
            self.editor = nil
            guard let result else {
                return
            }
            let resultDict = result as NSDictionary
            let nextIndex: Int
            if isEditing, editingIndex >= 0, editingIndex < panel.configurations.count {
                let oldName = self.name(of: self.configuration(at: editingIndex, of: panel))
                let editingDefault = oldName != nil && oldName == self.settings.defaultManualModelName
                // A renamed economy model stays the economy model.
                let editingEconomy = oldName != nil && oldName == self.settings.economyModelName
                panel.configurations[editingIndex] = resultDict.mutableCopy() as! NSMutableDictionary
                self.save(panel)
                if editingEconomy {
                    self.settings.economyModelName = self.name(of: resultDict)
                }
                if editingDefault {
                    self.settings.selectAsDefault(configuration: resultDict)
                } else {
                    self.refreshWindows()
                }
                nextIndex = editingIndex
            } else {
                panel.configurations.add(resultDict.mutableCopy())
                nextIndex = panel.configurations.count - 1
                self.save(panel)
                self.refreshWindows()
            }
            self.updateDesignations(of: panel)
            panel.reloadSelecting(nextIndex)
        })
    }
}
