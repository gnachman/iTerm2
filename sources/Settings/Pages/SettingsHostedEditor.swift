//
//  SettingsHostedEditor.swift
//  iTerm2
//
//  A classic editor (a view controller with its own XIB, like the Actions list) shown in a page
//  of the new Settings window as a custom view. Mark its node fillsHeight(minimum:) so the
//  editor takes the height the window has to spare.
//

import AppKit

final class SettingsHostedEditor: NSView, SettingsFormCustomView, SettingsFormStretchingView {
    let viewController: NSViewController
    /// Kept alive with the editor: its delegate, say, which it holds weakly.
    let owner: AnyObject?
    private let install: (NSView) -> Void
    private let onRefresh: ((SettingsNodeContext) -> Void)?
    private let alternatesRows: Bool
    private var installed = false

    /// `install` puts the view controller's view in the view it's given, as the classic window
    /// does with its container view. It runs once this view has a size, since the editor's
    /// subviews resize from the size they first get. `refresh` runs when the page's settings or
    /// profile change, after the editor is installed. `alternatesRows` shades every other row of
    /// its tables, as the new window's own lists do.
    init(viewController: NSViewController, owner: AnyObject? = nil,
         alternatesRows: Bool = false,
         install: @escaping (NSView) -> Void,
         refresh: ((SettingsNodeContext) -> Void)? = nil) {
        self.viewController = viewController
        self.owner = owner
        self.alternatesRows = alternatesRows
        self.install = install
        self.onRefresh = refresh
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        guard !installed, bounds.width > 0, bounds.height > 0 else {
            return
        }
        installed = true
        DLog("Install \(type(of: viewController)) in \(bounds)")
        autoresizesSubviews = true
        install(self)
        viewController.view.frame = bounds
        viewController.view.autoresizingMask = [.width, .height]
        SettingsListButtons.replaceSquareButtons(in: self)
        if alternatesRows {
            for table in Self.tableViews(in: self) {
                table.usesAlternatingRowBackgroundColors = true
            }
        }
        if let lastContext {
            onRefresh?(lastContext)
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            // The editor's undo is for what it shows: not to be done from another page.
            window?.undoManager?.removeAllActions(withTarget: viewController)
        }
        super.viewWillMove(toWindow: newWindow)
    }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        // Most editors show their own model and keep themselves up to date.
        lastContext = context
        if installed {
            onRefresh?(context)
        }
    }

    private weak var lastContext: SettingsNodeContext?

    private static func tableViews(in view: NSView) -> [NSTableView] {
        view.subviews.flatMap { subview -> [NSTableView] in
            (subview as? NSTableView).map { [$0] } ?? tableViews(in: subview)
        }
    }
}

/// Settings › Actions: actions that key bindings, the Touch Bar, triggers and the like can run.
/// The classic Shortcuts pane's Actions tab, in the new window.
final class ActionsPage: SettingsPage {
    static let identifier = "actions"
    /// As wide as Snippets, which looks the same, so going between them doesn't resize the window.
    static let prefersWideWindow = true
    static let title = LocalizedStringResource("Settings.Navigation.Actions",
                                               defaultValue: "Actions",
                                               comment: "Title of the Actions page (actions that key bindings, triggers and the like can run) in the Settings sidebar")
    static let scope = SettingReference.Scope.global

    init() {}

    func define() -> [SettingsNode] {
        [
            .section([
                .custom(id: "actions.editor", edits: [SettingReference(scope: .global, name: kPreferenceKeyActions)]) { _ in
                    let controller = iTermActionsEditingViewController()
                    controller.profileType = .all
                    return SettingsHostedEditor(viewController: controller, alternatesRows: true) { container in
                        controller.defineControls(inContainer: nil, containerView: container)
                    }
                }
                .displayName(Self.title)
                .fillsHeight(minimum: 300),
            ]),
        ]
    }
}

/// Settings › Snippets: saved text to send. The classic Shortcuts pane's Snippets tab, in the new
/// window.
final class SnippetsPage: SettingsPage {
    static let identifier = "snippets"
    /// A list, which is better wider.
    static let prefersWideWindow = true
    static let title = LocalizedStringResource("Settings.Navigation.Snippets",
                                               defaultValue: "Snippets",
                                               comment: "Title of the Snippets page (saved text to send) in the Settings sidebar")
    static let scope = SettingReference.Scope.global

    init() {}

    func define() -> [SettingsNode] {
        [
            .section([
                .custom(id: "snippets.editor", edits: [SettingReference(scope: .global, name: kPreferenceKeySnippets)]) { _ in
                    let controller = iTermSnippetsEditingViewController()
                    return SettingsHostedEditor(viewController: controller, alternatesRows: true) { container in
                        controller.defineControls(inContainer: nil, containerView: container)
                    }
                }
                .displayName(Self.title)
                .fillsHeight(minimum: 300),
            ]),
        ]
    }
}

/// Settings › Workgroups: groups of sessions that open together. The classic
/// Arrangements pane's Workgroups tab, in the new window. The editor has its own help.
final class WorkgroupsPage: SettingsPage {
    static let identifier = "workgroups"
    /// A list, which is better wider.
    static let prefersWideWindow = true
    static let title = LocalizedStringResource("Settings.Navigation.Arrangements.Workgroups",
                                               defaultValue: "Workgroups",
                                               comment: "Title of the Workgroups page in the Settings sidebar")
    static let scope = SettingReference.Scope.global

    init() {}

    func define() -> [SettingsNode] {
        [
            .section([
                .custom(id: "workgroups.editor") { _ in
                    let controller = iTermWorkgroupsEditingViewController()
                    return SettingsHostedEditor(viewController: controller) { container in
                        controller.defineControls(inContainerView: container)
                    }
                }
                .fillsHeight(minimum: 360),
            ]),
        ]
    }
}

/// Settings › Arrangements: saved window arrangements, a preview of the one
/// selected, and which opens by default. The classic Arrangements tab's editor
/// (WindowArrangementsEditor.xib), in the new window.
final class ArrangementsPage: SettingsPage {
    static let identifier = "arrangements"
    static let title = LocalizedStringResource("Settings.Navigation.Arrangements.Arrangements",
                                               defaultValue: "Arrangements",
                                               comment: "Title of the Arrangements page (saved window arrangements) in the Settings sidebar")
    static let scope = SettingReference.Scope.global

    init() {}

    func define() -> [SettingsNode] {
        [
            .section([
                .custom(id: "arrangements.editor") { _ in
                    let controller = WindowArrangements()
                    return SettingsHostedEditor(viewController: controller) { container in
                        controller.loadEditor(intoContainer: container)
                    }
                }
                .fillsHeight(minimum: 300),
            ]),
        ]
    }
}

/// Settings › Advanced: every advanced setting, with its own search field. The classic Advanced
/// pane's editor (iTermAdvancedSettingsViewController.xib), in the new window.
final class AdvancedPage: SettingsPage {
    static let identifier = "advanced"
    /// A list, which is better wider.
    static let prefersWideWindow = true
    static let title = LocalizedStringResource("Settings.Navigation.Advanced",
                                               defaultValue: "Advanced",
                                               comment: "Title of the Advanced page in the Settings sidebar")
    static let scope = SettingReference.Scope.global

    /// The editor shown, to search it.
    private weak var controller: iTermAdvancedSettingsViewController?

    init() {}

    /// One document per advanced setting, all named and identified alike, so search finds this
    /// page once whichever settings match (iTermAdvancedSettingsViewController's documents). The
    /// page's own search then shows them.
    func additionalSearchDocuments(context: SettingsNodeContext) -> [SettingsSearchDocument] {
        let name = String(localized: "AdvancedSettings.DisplayName",
                          defaultValue: "Advanced Preferences…",
                          comment: "Display name of the Advanced Preferences section in settings search")
        return iTermAdvancedSettingsViewController.sortedAdvancedSettings().compactMap { dict in
            guard let identifier = dict[kAdvancedSettingIdentifier] as? String,
                  let description = dict[kAdvancedSettingDescription] as? String,
                  let category = dict[kAdvancedSettingCategory] as? String else {
                DLog("Malformed advanced setting \(dict)")
                return nil
            }
            let phrases: [String] = [SettingsPathObjC.searchableDescription(ofAdvancedSetting: identifier, description: description),
                                     category,
                                     iTermAdvancedSettingsViewController.localizedCategory(category) ?? category]
            let document = iTermPreferencesSearchDocument(displayName: name,
                                                          identifier: Self.searchIdentifier,
                                                          keywordPhrases: phrases,
                                                          profileTypes: .all)
            document.queryIndependentScore = -1
            return SettingsSearchDocument(document: document, nodeIdentifier: nil)
        }
    }

    /// What every advanced setting's search document is identified by.
    static let searchIdentifier = "Advanced Preferences"

    /// Advanced has its own search field: it searches for what Settings searched for and shows
    /// the setting found.
    func revealSearchResult(key: String, query: String, context: PageContext) {
        controller?.revealAdvancedSetting(withIdentifier: key, query: query)
    }

    func define() -> [SettingsNode] {
        [
            .section([
                .custom(id: "advanced.editor") { [weak self] _ in
                    // Loads its view from its own nib when asked for it.
                    let controller = iTermAdvancedSettingsViewController()
                    self?.controller = controller
                    return SettingsHostedEditor(viewController: controller) { container in
                        container.addSubview(controller.view)
                    }
                }
                .fillsHeight(minimum: 320),
            ]),
        ]
    }
}

/// Settings › Pointer › Bindings: what clicks, taps and gestures do. The classic Bindings tab's
/// editor and edit panel (PointerBindingsEditor.xib), in the new window.
final class PointerBindingsPage: SettingsPage {
    static let identifier = "pointer.bindings"
    static let title = LocalizedStringResource("Settings.Navigation.Pointer.Bindings",
                                               defaultValue: "Bindings",
                                               comment: "Title of Pointer › Bindings in the Settings sidebar")
    static let scope = SettingReference.Scope.global

    init() {}

    func define() -> [SettingsNode] {
        [
            .section([
                .custom(id: "pointer.bindings.editor") { _ in
                    let bindings = PointerPrefsController()
                    // The editor isn't a view controller's: this one holds it once it's loaded.
                    let holder = NSViewController()
                    holder.view = NSView()
                    return SettingsHostedEditor(viewController: holder, owner: bindings, alternatesRows: true) { container in
                        bindings.loadEditor(intoContainer: container)
                        holder.view = bindings.editorView
                    }
                }
                .fillsHeight(minimum: 300),
            ]),
        ]
    }
}
