//
//  SettingPopupView.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 10/29/25.
//

import Foundation
import SearchableComboListView

private extension SearchableComboViewGroup {
    /// The checkboxes a Toggle Setting action can turn on and off, grouped by where they are in
    /// the new Settings window (SettingsToggleCatalog).
    static func fromSettings(_ entries: [SettingsToggleCatalog.Entry]) -> [SearchableComboViewGroup] {
        var nextTag = 1
        let groups = Dictionary(grouping: entries) { $0.pathComponents }
        return groups.keys.map { pathComponents in
            let items = groups[pathComponents]!.map { entry -> SearchableComboViewItem in
                defer {
                    nextTag += 1
                }
                return SearchableComboViewItem(entry.label,
                                               tag: nextTag,
                                               identifier: SettingPopupView.identifier(for: entry))
            }.sorted { lhs, rhs in
                lhs.label.localizedCaseInsensitiveCompare(rhs.label) == .orderedAscending
            }
            return SearchableComboViewGroup(pathComponents.joined(separator: " > "),
                                            items: items)
        }.sorted { lhs, rhs in
            lhs.label < rhs.label
        }
    }
}


@objc(iTermSettingPopupView)
class SettingPopupView: NSView {
    @objc private(set) var comboView: SearchableComboView? = nil
    @IBOutlet var delegate: SearchableComboViewDelegate? {
        set {
            comboView?.delegate = newValue
        }
        get {
            return comboView?.delegate
        }
    }

    init() {
        super.init(frame: NSRect.zero)
        reloadData()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        reloadData()
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        reloadData()
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        comboView?.frame = self.bounds
    }

    /// Each item's identifier (a Toggle Setting action's parameter), by its setting.
    private var identifiers = [SettingKey: String]()

    private struct SettingKey: Hashable {
        var key: String
        var isProfile: Bool
    }

    fileprivate static func identifier(for entry: SettingsToggleCatalog.Entry) -> String {
        iTermKeyBindingAction.toggleSettingParameter(forKey: entry.key,
                                                     isProfile: entry.isProfile,
                                                     label: entry.label)
    }

    /// The setting a Toggle Setting action's parameter names, ignoring its label (which was the
    /// setting's name when the action was made).
    private static func settingKey(forIdentifier identifier: String) -> SettingKey? {
        guard let data = identifier.data(using: .utf8),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let key = dict["key"] as? String else {
            return nil
        }
        return SettingKey(key: key, isProfile: (dict["isProfile"] as? NSNumber)?.boolValue ?? false)
    }

    /// A Toggle Setting action's parameter naming a setting the picker doesn't offer (one the
    /// classic window did, say). It stays the action's parameter until another setting is chosen
    /// or the action changes, so editing something else about the binding doesn't erase it.
    private var unofferedIdentifier: String?

    /// The name an action's parameter gives its setting.
    private static func label(forIdentifier identifier: String) -> String? {
        guard let data = identifier.data(using: .utf8),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }
        return dict["label"] as? String
    }

    /// Forgets a parameter naming a setting the picker doesn't offer (when the action changes).
    @objc func forgetUnofferedSetting() {
        unofferedIdentifier = nil
    }

    @objc func reloadData() {
        let identifier = selectedIdentifier
        comboView?.removeFromSuperview()
        let defaultTitle = String(localized: "SettingPopup.SelectSetting",
                                  defaultValue: "Select Setting…",
                                  comment: "Placeholder of the setting picker in the key binding editor’s Toggle Setting action before a setting is chosen")
        let entries = SettingsToggleCatalog.entries()
        identifiers = Dictionary(entries.map { (SettingKey(key: $0.key, isProfile: $0.isProfile), Self.identifier(for: $0)) },
                                 uniquingKeysWith: { first, _ in first })
        let newComboView = SearchableComboView(SearchableComboViewGroup.fromSettings(entries),
                                               defaultTitle: defaultTitle)
        // SearchableComboView only shows its default title after a failed selection, so a
        // freshly made one is blank. Show the placeholder until something is selected.
        newComboView.setTitle(defaultTitle)
        newComboView.frame = self.bounds
        newComboView.delegate = comboView?.delegate
        addSubview(newComboView)
        comboView = newComboView
        if let identifier = identifier {
            _ = select(identifier: identifier)
        }
    }

    @objc var selectedTitle: String? {
        return comboView?.selectedItem?.title
    }

    @objc var selectedIdentifier: String? {
        return comboView?.selectedItem?.identifier.map { $0 as NSString as String } ?? unofferedIdentifier
    }

    @objc(selectItemWithTitle:) func select(title: String) {
        _ = comboView?.selectItem(withTitle: title)
    }

    /// Selects the item for a Toggle Setting action's parameter: the same setting, even if the
    /// action was made when it had another name (or in the classic Settings window).
    @discardableResult
    @objc(selectItemWithIdentifier:) func select(identifier: String) -> Bool {
        let current = Self.settingKey(forIdentifier: identifier).flatMap { identifiers[$0] } ?? identifier
        let found = comboView?.selectItem(withIdentifier: NSUserInterfaceItemIdentifier(current)) ?? false
        if found || identifier.isEmpty {
            unofferedIdentifier = nil
        } else {
            DLog("Toggle Setting parameter names a setting not offered: \(identifier)")
            unofferedIdentifier = identifier
            if let label = Self.label(forIdentifier: identifier) {
                comboView?.setTitle(label)
            }
        }
        return found
    }
}
