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

    init(page: SettingsPage) {
        it_assert(type(of: page).scope == .global, "Only global pages are supported in the new Settings window so far")
        self.page = page
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let nodes = page.define()
        let problems = nodes.validate()
        it_assert(problems.isEmpty, "\(type(of: page).identifier): \(problems.joined(separator: "; "))")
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

        dependencies = form.dependencies
        observe()
        form.refresh(in: self)
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        form?.refresh(in: self)
        page.pageWillAppear(context: self)
    }

    override func viewWillDisappear() {
        page.commitPendingEdits(context: self)
        page.pageWillDisappear(context: self)
        super.viewWillDisappear()
    }

    /// Settings can change anywhere (another window, the API, a trigger), so watch everything the
    /// form shows or depends on.
    private func observe() {
        preferenceObserver = SettingsPreferenceObserver { [weak self] key in
            self?.preferenceDidChange(key: key)
        }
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
    var profileIdentifier: String? { nil }
    var profileType: ProfileType? { nil }
    var isEditingCurrentSession: Bool { false }
    var isEditingTmuxSession: Bool { false }

    func value(of setting: SettingReference) -> Any? {
        it_assert(setting.scope == .global, "\(setting): profile settings aren't supported in the new Settings window yet")
        return iTermPreferences.object(forKey: setting.name)
    }

    func set(_ value: Any?, for setting: SettingReference) {
        it_assert(setting.scope == .global, "\(setting): profile settings aren't supported in the new Settings window yet")
        iTermPreferences.setObject(value, forKey: setting.name)
        // The classic window's panes update their controls on this.
        NotificationCenter.default.post(name: NSNotification.Name(kPreferenceDidChangeFromOtherPanel),
                                        object: nil,
                                        userInfo: [kPreferenceDidChangeFromOtherPanelKeyUserInfoKey: setting.name])
    }

    func isTrue(_ state: SettingsStateID) -> Bool {
        SettingsStateRegistry.shared.isTrue(state)
    }

    func reveal(_ setting: SettingReference) {
        revealHandler?(.setting(setting))
    }

    /// Scrolls to the row with this node or binding (SettingsBinding.identifier) and highlights
    /// it for a moment, as when it's chosen from search results.
    func highlight(nodeIdentifier: String) {
        _ = view
        guard let control = form?.control(forNodeIdentifier: nodeIdentifier) else {
            DLog("No control for \(nodeIdentifier) on \(type(of: page).identifier)")
            return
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

    func showHelp(_ help: SettingsHelp, from view: NSView) {
        it_fatalError("Help isn't supported in the new Settings window yet")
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
