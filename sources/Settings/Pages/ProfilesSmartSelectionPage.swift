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
    static let title = LocalizedStringResource("Settings.Navigation.Profiles.SmartSelection",
                                               defaultValue: "Smart Selection",
                                               comment: "Title of Profiles › Smart Selection in the Settings sidebar")
    static let scope = SettingReference.Scope.profile

    init() {}

    func define() -> [SettingsNode] {
        [
            .section([
                .custom(id: "smartSelection.editor", edits: [SmartSelectionEditor.setting]) { context in
                    SmartSelectionEditor(context: context)
                },
            ])
            .help(LocalizedStringResource("Settings.Profiles.SmartSelection.Help",
                                          defaultValue: "Quadruple-clicking selects the text around the click that best matches one of these rules, like a URL, an email address or a file path. A rule’s actions are offered in the context menu when you right-click text it matches.",
                                          comment: "Help for smart selection"),
                  learnMore: URL(string: "https://iterm2.com/smartselection.html")),
        ]
    }
}

/// The classic smart selection panel, in the page: the rules above and the one selected below
/// (the classic sheet shows them side by side, which a page is too narrow for).
final class SmartSelectionEditor: NSView, SettingsFormCustomView, SettingsFormStretchingView, SmartSelectionDelegate {
    static let setting = SettingReference(scope: .profile, name: KEY_SMART_SELECTION_RULES)
    /// The panel's margin: its views are 20 points from its edges.
    private static let margin: CGFloat = 20
    private static let rulesHeight: CGFloat = 220
    private static let gap: CGFloat = 12

    private weak var context: SettingsNodeContext?
    private let controller = SmartSelectionController(windowNibName: "SmartSelectionPanel")
    private var content: NSView?
    private var rules: NSView?
    /// The selected rule's views, moved into one view to keep their places relative to each
    /// other.
    private var detail: NSView?
    /// Below the rules: the add, remove, Load Defaults and logging controls.
    private var bottomHeight: CGFloat = 0
    private var shownGuid: String?

    init(context: SettingsNodeContext) {
        self.context = context
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        controller.delegate = self
        loadPanel()
        let detailHeight = detail?.frame.height ?? 0
        heightAnchor.constraint(equalToConstant: Self.rulesHeight + Self.gap + detailHeight + bottomHeight).isActive = true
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
        // The panel's views: the rules on the left, the selected rule on the right, and controls
        // along the bottom. The sheet's title, Close and help buttons give way to the page's.
        var detailViews = [NSView]()
        var bottomTop: CGFloat = 0
        for view in content.subviews where view !== rules {
            if let button = view as? NSButton,
               [NSSelectorFromString("closeSmartSelectionSheet:"), #selector(SmartSelectionController.help(_:))].contains(button.action) {
                button.isHidden = true
            } else if view.frame.minY >= rules.frame.maxY {
                view.isHidden = true
            } else if view.frame.minX >= rules.frame.maxX {
                detailViews.append(view)
            } else {
                bottomTop = max(bottomTop, view.frame.maxY)
            }
        }
        bottomHeight = bottomTop + Self.gap
        let union = detailViews.map(\.frame).reduce(NSRect.null) { $0.union($1) }
        let detail = NSView(frame: union)
        for view in detailViews {
            view.removeFromSuperview()
            view.frame = view.frame.offsetBy(dx: -union.minX, dy: -union.minY)
            detail.addSubview(view)
        }
        content.addSubview(detail)
        addSubview(content)
        self.content = content
        self.rules = rules
        self.detail = detail
    }

    override func layout() {
        super.layout()
        guard let content, let rules, let detail, bounds.width > 0 else {
            return
        }
        // The panel's margins on the left and right fall outside the page's column.
        content.frame = NSRect(x: -Self.margin, y: 0, width: bounds.width + 2 * Self.margin, height: bounds.height)
        let width = bounds.width
        // The rule's views start 2 points left of their box, like the table's.
        let detailInset = (detail.subviews.map(\.frame.minX).min() ?? 0)
        detail.frame.origin = NSPoint(x: Self.margin - detailInset, y: bottomHeight)
        rules.frame = NSRect(x: Self.margin,
                             y: detail.frame.maxY + Self.gap,
                             width: width,
                             height: bounds.height - detail.frame.maxY - Self.gap)
    }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        let guid = (context as? PageContext)?.profileIdentifier
        let stored = context.value(of: Self.setting) as? NSArray
        if guid != shownGuid {
            shownGuid = guid
            shownRules = stored
            controller.guid = guid
            controller.windowWillOpen()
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
