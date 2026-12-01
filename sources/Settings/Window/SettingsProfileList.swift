//
//  SettingsProfileList.swift
//  iTerm2
//
//  The list of profiles on the left of the new Settings window's content area, shown for pages
//  under Profiles (docs/settings-rewrite.md, “Window and navigation”). The pages edit the
//  profile chosen here. It's the classic window's ProfileListView, with its filter field and tags.
//

import AppKit

final class SettingsProfileListViewController: NSViewController, ProfileListViewDelegate {
    static let width: CGFloat = 200

    let model: ProfileModel
    private(set) var listView: ProfileListView?
    private let tagsButton = SettingsFormButton(title: "")
    /// The profile chosen changed (nil when none is, as when the filter hides them all).
    var didSelect: ((String?) -> Void)?

    init(model: ProfileModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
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
        listView.translatesAutoresizingMaskIntoConstraints = false
        listView.setAccessibilityIdentifier("profileList")
        self.listView = listView

        tagsButton.bezelStyle = .rounded
        tagsButton.controlSize = .small
        tagsButton.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        tagsButton.translatesAutoresizingMaskIntoConstraints = false
        tagsButton.setAccessibilityIdentifier("toggleTags")
        tagsButton.onAction = { [weak self] in
            self?.listView?.toggleTags()
        }
        updateTagsButton()

        let bar = NSStackView(views: [NSView(), tagsButton])
        bar.orientation = .horizontal
        bar.spacing = 4
        bar.edgeInsets = NSEdgeInsets(top: 4, left: 6, bottom: 6, right: 6)
        bar.translatesAutoresizingMaskIntoConstraints = false
        self.bar = bar

        let view = NSView()
        view.addSubview(listView)
        view.addSubview(bar)
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(equalToConstant: Self.width),
            listView.topAnchor.constraint(equalTo: view.topAnchor, constant: 8),
            listView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            listView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bar.topAnchor.constraint(equalTo: listView.bottomAnchor),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        self.view = view
    }

    /// The bar under the list, for buttons that act on profiles.
    private(set) var bar: NSStackView?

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

    private func updateTagsButton() {
        let visible = listView?.tagsVisible ?? false
        tagsButton.title = visible
            ? String(localized: "Settings.ProfileList.HideTags",
                     defaultValue: "< Tags",
                     comment: "Button under the profile list in Settings that hides the list of tags")
            : String(localized: "Settings.ProfileList.ShowTags",
                     defaultValue: "Tags >",
                     comment: "Button under the profile list in Settings that shows a list of tags to filter profiles by")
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
        didSelect?(listView.selectedGuid)
    }

    func profileTableTagsVisibilityDidChange(_ profileListView: ProfileListView!) {
        updateTagsButton()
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

    func isTrue(_ state: SettingsStateID) -> Bool {
        SettingsStateRegistry.shared.isTrue(state)
    }

    var profileType: ProfileType? { (profile as NSDictionary?)?.profileType }
    var isEditingCurrentSession: Bool { false }
    var isEditingTmuxSession: Bool { false }
}
