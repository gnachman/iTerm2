//
//  SettingsStateSnapshotTests.swift
//  ModernTests
//
//  The second half of the safety net for rewriting Settings in code (docs/settings-rewrite.md,
//  SettingsSnapshotTests is the first). It records which controls are disabled or hidden and
//  which tabs are present, then how that changes when each checkbox is toggled the way a user
//  would (set it, then settingChanged:), and when the profile is a browser profile. The result
//  must match the golden files in ModernTests/Resources/SettingsStateSnapshots:
//
//    TEST_RUNNER_ITERM2_UPDATE_SETTINGS_STATE_SNAPSHOTS=1 tools/run_tests.expect \
//        ModernTests/SettingsStateSnapshotTests
//
//  Every profile checkbox except those in profileKeysNotToToggle is toggled; they write to the
//  test's private profile model. Global checkboxes are toggled only if they are in
//  globalKeysToToggle, because some have side effects on the test app (its activation policy,
//  the API server, hotkeys). Every global setting is pinned to its default while recording, so
//  the result doesn't depend on what earlier tests left in the shared test domain. (Advanced
//  settings aren't pinned; a few, such as generativeAIAllowed, affect recorded state.) Skipped
//  before macOS 26, where some controls are enabled or hidden differently.
//
//  The baseline applies every shouldBeEnabled rule once (some controls get their enabled state
//  only when a dependency changes, never at load). After that, state changes only through the
//  real wiring (dependency registrations, observers, change handlers), so a conversion that
//  drops a dependency registration changes the result. Each pane also records the dependencies
//  its settings register.
//

import XCTest
@testable import iTerm2SharedARC

final class SettingsStateSnapshotTests: XCTestCase, iTermWarningHandler {
    /// Global checkboxes that are safe to toggle in the test app and that other controls
    /// depend on. Add to this list with care: toggling runs the setting's change handler.
    static let globalKeysToToggle: Set<String> = [
        kPreferenceKeyFocusFollowsMouse,
        kPreferenceKeyPreserveWindowSizeWhenTabBarVisibilityChanges,
        kPreferenceKeyShowPaneTitles,
        kPreferenceKeyLionStyleFullscreen,
    ]

    /// Profile checkboxes not to toggle: Send Alerts To Companion records in global defaults that
    /// alerts were ever enabled (and can't be clicked without a paired phone anyway), and Has
    /// Hotkey opens the hotkey sheet when the profile has no hotkey.
    static let profileKeysNotToToggle: Set<String> = [
        KEY_SEND_ALERTS_TO_COMPANION,
        KEY_HAS_HOTKEY,
    ]

    private let goldenFiles = SettingsGoldenFiles(directoryName: "SettingsStateSnapshots",
                                                  updateVariable: "ITERM2_UPDATE_SETTINGS_STATE_SNAPSHOTS")
    private var warnings = [String]()

    override func setUpWithError() throws {
        try XCTSkipUnless(Bundle.main.preferredLocalizations.first == "en",
                          "Settings snapshots are recorded in English")
        // Some controls are enabled or hidden only on macOS 26 and later.
        guard #available(macOS 26, *) else {
            throw XCTSkip("Settings state snapshots are recorded on macOS 26 or later")
        }
        iTermWarning.setWarningHandler(self)
    }

    override func tearDown() {
        _ = (iTermWarning.self as AnyObject).perform(#selector(iTermWarning.setWarningHandler(_:)), with: nil)
        super.tearDown()
    }

    // A toggle that shows a warning gets the first button, and the warning is recorded.
    func warningWouldShow(_ alert: NSAlert, identifier: String?) -> NSApplication.ModalResponse {
        warnings.append([alert.messageText, alert.informativeText].filter { !$0.isEmpty }.joined(separator: ": "))
        return .alertFirstButtonReturn
    }

    func testEnabledAndHiddenStateMatchesSnapshots() throws {
        // Pin every global setting to its default for the duration of the test, then restore
        // each one exactly as it was in the test suite's own domain (unset keys become unset
        // again, even if a toggle wrote them). Reading the suite's domain, rather than through
        // NSUserDefaults, ignores values inherited from the global domain.
        let keys = iTermPreferences.defaultValueMap().keys.sorted()
        let suiteName = try XCTUnwrap(iTermUserDefaults.customSuiteName())
        func rawValues() -> [String: Any] {
            iTermUserDefaults.userDefaults().persistentDomain(forName: suiteName) ?? [:]
        }
        let saved = rawValues()
        for key in keys where saved[key] != nil {
            iTermPreferences.setObject(nil, forKey: key)
        }
        defer {
            let current = rawValues()
            for key in keys where (current[key] as? NSObject) != (saved[key] as? NSObject) {
                iTermPreferences.setObject(saved[key] as? NSObject, forKey: key)
            }
        }
        let terminal = SettingsTestPanel.withPanel(profileModel: SettingsTestPanel.makeProfileModel()) { panel in
            SettingsStateRecorder(panel: panel,
                                  globalKeysToToggle: Self.globalKeysToToggle,
                                  profileKeysNotToToggle: Self.profileKeysNotToToggle,
                                  takeWarnings: { [unowned self] in
                                      defer { warnings = [] }
                                      return warnings
                                  }).record()
        }
        let browserModel = SettingsTestPanel.makeProfileModel(values: [
            KEY_CUSTOM_COMMAND: kProfilePreferenceCommandTypeBrowserValue
        ])
        let browser = SettingsTestPanel.withPanel(profileModel: browserModel) { panel in
            SettingsStateRecorder(panel: panel, globalKeysToToggle: [], takeWarnings: { [] }).baseline()
        }
        let actual = SettingsStateRecorder.documents(terminal: terminal, browserStates: browser)
        XCTAssertGreaterThan(actual.count, 10, "Expected a document per pane")
        XCTAssertEqual(terminal.missingOutlets, [], "Update the outlet lists in SettingsTestSupport.swift")
        try goldenFiles.check(actual)
    }
}

/// Records enabled, hidden and tab state for a loaded Settings window.
private final class SettingsStateRecorder {
    /// Disabled and hidden control IDs and present tabs, per pane.
    struct PaneState: Equatable {
        var disabled = Set<String>()
        var hidden = Set<String>()
        var tabs = [String: [String]]()
    }

    struct Result {
        var baseline: [String: PaneState]
        /// Pane -> setting key -> keys its shouldBeEnabled rule registers as dependencies.
        var dependencies: [String: [String: [String]]]
        var missingOutlets: [String]
        /// Toggle label (such as “Blinking Cursor=on”) -> pane -> state with the toggle applied.
        var toggled: [String: [String: PaneState]]
        /// Toggle label -> notes (warnings shown, state not restored).
        var notes: [String: [String]]
    }

    private let panel: PreferencePanel
    private let globalKeysToToggle: Set<String>
    private let profileKeysNotToToggle: Set<String>
    private let takeWarnings: () -> [String]
    private var viewsWithTextSetInCode = Set<ObjectIdentifier>()
    private var viewsWithMachineDependentState = Set<ObjectIdentifier>()
    private(set) var missingOutlets = [String]()

    /// Controls whose enabled or hidden state depends on the machine: the AI controls (enabled
    /// once an AI plugin check finishes, asynchronously); the window restoration warning and
    /// “restore windows to the same Spaces” (they follow the system setting “Close windows when
    /// quitting an application”); the browser plugin buttons (which one shows depends on whether
    /// the plugin is installed); loading shell integration automatically (it depends on the
    /// user's login shell); the warning that the offscreen command line needs shell
    /// integration (hidden once any command history has been recorded, which a test that ran
    /// earlier in the same process may have done); and checking for test releases and the
    /// nightly build notice (they follow the update feed in the built Info.plist, which is
    /// nightly for a development build but not after a beta or release build). Their state isn't
    /// recorded.
    static let outletsWithMachineDependentState: [String: [String]] = [
        "GeneralPreferencesViewController": [
            "openAIAPIKey", "resetAIPrompt", "aiSafetyCheck", "automaticallyUpdateAIModels",
            "updateAIModelsNowButton", "manualAIConfiguration", "aiVendor",
            "warningButton", "restoreWindowsToSameSpaces",
            "checkTestRelease", "nightlyBuildNotice",
        ],
        "ProfilesGeneralPreferencesViewController": [
            "downloadBrowserPluginButton", "revealBrowserPlugin",
            "loadShellIntegrationAutomatically", "reasonShellIntegrationDisabledLabel",
        ],
        "ProfilesTerminalPreferencesViewController": [
            "shellIntegrationRequiredButton",
        ],
    ]

    /// Settings whose enabled state depends on the machine: preferring the integrated GPU is
    /// possible only on a Mac with more than one GPU.
    static let keysWithMachineDependentState: Set<String> = ["preferIntegratedGPU"]
    private var panes = [(name: String, viewController: NSViewController, controls: [(id: String, view: NSView)], tabViews: [(id: String, tabView: NSTabView)])]()

    init(panel: PreferencePanel,
         globalKeysToToggle: Set<String>,
         profileKeysNotToToggle: Set<String> = [],
         takeWarnings: @escaping () -> [String]) {
        self.panel = panel
        self.globalKeysToToggle = globalKeysToToggle
        self.profileKeysNotToToggle = profileKeysNotToToggle
        self.takeWarnings = takeWarnings
        discoverPanes()
    }

    // MARK: - Discovery

    private func discoverPanes() {
        guard let found = SettingsPanes.panes(of: panel) else {
            return
        }
        let allViewControllers = found.settings as [NSViewController] + found.others
        let textSetInCode = SettingsPanes.views(for: SettingsPanes.outletsWithTextSetInCode, in: allViewControllers)
        let machineDependent = SettingsPanes.views(for: Self.outletsWithMachineDependentState, in: allViewControllers)
        viewsWithTextSetInCode = textSetInCode.views
        viewsWithMachineDependentState = machineDependent.views
        missingOutlets = textSetInCode.missing + machineDependent.missing
        var names = Set<String>()
        for viewController in found.settings as [NSViewController] + found.others {
            var name = String(describing: type(of: viewController))
            if names.contains(name) {
                var i = 2
                while names.contains("\(name)-\(i)") {
                    i += 1
                }
                name = "\(name)-\(i)"
            }
            names.insert(name)
            var keyForControl = [ObjectIdentifier: String]()
            var views = [NSView]()
            if let settings = viewController as? iTermPreferencesBaseViewController {
                for (control, info) in SettingsPanes.entries(of: settings) {
                    if Self.keysWithMachineDependentState.contains(info.key ?? "") {
                        continue
                    }
                    keyForControl[ObjectIdentifier(control)] = info.key ?? ""
                    views.append(control)
                }
            }
            let walk = SettingsPanes.controls(in: viewController.view, owner: viewController, paneViews: found.paneViews)
            // Ties (a key with more than one control) are broken by view-tree order, so their
            // numbering is stable.
            var order = [ObjectIdentifier: Int]()
            for (i, view) in walk.enumerated() {
                order[ObjectIdentifier(view)] = i
            }
            // Controls outside the walk (in sheets or popovers) are ordered by name.
            views.sort {
                let lhs = (keyForControl[ObjectIdentifier($0)] ?? "", order[ObjectIdentifier($0)] ?? Int.max, self.name(of: $0))
                let rhs = (keyForControl[ObjectIdentifier($1)] ?? "", order[ObjectIdentifier($1)] ?? Int.max, self.name(of: $1))
                return lhs < rhs
            }
            let claimed = Set(views.map { ObjectIdentifier($0) })
            views += walk.filter { !claimed.contains(ObjectIdentifier($0)) }
            views.removeAll { viewsWithMachineDependentState.contains(ObjectIdentifier($0)) }
            var counts = [String: Int]()
            let controls = views.map { view -> (id: String, view: NSView) in
                let base = keyForControl[ObjectIdentifier(view)].map { "key:\($0)" } ?? self.name(of: view)
                counts[base, default: 0] += 1
                let count = counts[base]!
                return (count == 1 ? base : "\(base) #\(count)", view)
            }
            let tabViews = Self.tabViews(in: viewController.view, owner: viewController, paneViews: found.paneViews)
                .enumerated().map { ("tabView \($0.offset + 1)", $0.element) }
            panes.append((name, viewController, controls, tabViews))
        }
    }

    private static func tabViews(in view: NSView, owner: NSViewController, paneViews: Set<ObjectIdentifier>) -> [NSTabView] {
        if view !== owner.view, paneViews.contains(ObjectIdentifier(view)) {
            return []
        }
        var result = [NSTabView]()
        if let tabView = view as? NSTabView {
            result.append(tabView)
        }
        if view is NSTableView || view is NSTextView || view is NSCollectionView {
            return result
        }
        for child in SettingsPanes.children(of: view) {
            result += tabViews(in: child, owner: owner, paneViews: paneViews)
        }
        return result
    }

    /// A name for a control that isn't a setting: its class, visible text, action and
    /// accessibility identifier.
    private func name(of view: NSView) -> String {
        var parts = [String(describing: type(of: view))]
        if view is NSPopUpButton || viewsWithTextSetInCode.contains(ObjectIdentifier(view)) {
            // Not a popup's title (the selected item) or text set from a value or the machine.
        } else if let button = view as? NSButton, button.imagePosition != .imageOnly, !button.title.isEmpty {
            parts.append("“\(button.title)”")
        } else if let field = view as? NSTextField {
            let text = field.isEditable ? (field.placeholderString ?? "") : field.stringValue
            if !text.isEmpty {
                parts.append("“\(SettingsPanes.stable(text))”")
            }
        }
        if let action = (view as? NSControl)?.action {
            parts.append(NSStringFromSelector(action))
        }
        let identifier = view.accessibilityIdentifier()
        if !identifier.isEmpty {
            parts.append("id:\(SettingsPanes.stable(identifier))")
        }
        return parts.joined(separator: " ")
    }

    // MARK: - State

    /// Lets work queued during loading run, then applies every shouldBeEnabled rule once. Some
    /// controls (those with custom update blocks) get their enabled state only when a dependency
    /// changes, never at load; without this the baseline would show their nib state and depend on
    /// the order observers run in.
    func baseline() -> [String: PaneState] {
        settle()
        for pane in panes {
            (pane.viewController as? iTermPreferencesBaseViewController)?.updateEnabledState()
        }
        return states()
    }

    func states() -> [String: PaneState] {
        var result = [String: PaneState]()
        for pane in panes {
            var state = PaneState()
            for (id, view) in pane.controls {
                if let control = view as? NSControl, !control.isEnabled {
                    state.disabled.insert(id)
                }
                if Self.isHidden(view, below: pane.viewController.view) {
                    state.hidden.insert(id)
                }
            }
            for (id, tabView) in pane.tabViews {
                state.tabs[id] = tabView.tabViewItems.map { $0.label }
            }
            result[pane.name] = state
        }
        return result
    }

    /// Hidden itself or below a hidden view, up to the pane's root. (An unselected tab's view
    /// isn't in the view tree, so it doesn't count as hidden.)
    private static func isHidden(_ view: NSView, below root: NSView) -> Bool {
        var current: NSView? = view
        while let candidate = current {
            if candidate.isHidden {
                return true
            }
            if candidate === root {
                return false
            }
            current = candidate.superview
        }
        return false
    }

    // MARK: - Toggling

    private struct Toggle {
        var key: String
        var button: NSButton
        var viewController: iTermPreferencesBaseViewController
    }

    private func toggles() -> [Toggle] {
        var result = [Toggle]()
        for pane in panes {
            guard let viewController = pane.viewController as? iTermPreferencesBaseViewController else {
                continue
            }
            let isProfilePane = viewController is iTermProfilePreferencesBaseViewController
            for (control, info) in SettingsPanes.entries(of: viewController) {
                guard info.type == .checkbox || info.type == .invertedCheckbox,
                      let button = control as? NSButton,
                      let key = info.key,
                      isProfilePane ? !profileKeysNotToToggle.contains(key) : globalKeysToToggle.contains(key) else {
                    continue
                }
                result.append(Toggle(key: key, button: button, viewController: viewController))
            }
        }
        return result.sorted { ($0.key, name(of: $0.button)) < ($1.key, name(of: $1.button)) }
    }

    /// Lets work that a change scheduled on the main queue run, without waiting.
    private func settle() {
        SettingsPanes.turnRunLoop(until: { false }, maxTurns: 3)
    }

    func record() -> Result {
        let baseline = self.baseline()
        var toggled = [String: [String: PaneState]]()
        var notes = [String: [String]]()
        var labels = Set<String>()
        for toggle in toggles() {
            let original = toggle.button.state
            let flipped: NSControl.StateValue = original == .on ? .off : .on
            var label = "\(toggle.key)=\(flipped == .on ? "on" : "off")"
            // A key with more than one checkbox (rare) gets numbered.
            var i = 2
            while labels.contains(label) {
                label = "\(toggle.key)=\(flipped == .on ? "on" : "off") #\(i)"
                i += 1
            }
            labels.insert(label)
            _ = takeWarnings()
            toggle.button.state = flipped
            toggle.viewController.settingChanged(toggle.button)
            settle()
            toggled[label] = states()
            var labelNotes = takeWarnings().map { "warning: \($0)" }
            toggle.button.state = original
            toggle.viewController.settingChanged(toggle.button)
            settle()
            labelNotes += takeWarnings().map { "warning when restoring: \($0)" }
            let restored = states()
            if restored != baseline {
                let differences = restored.keys.sorted().compactMap { pane -> String? in
                    guard let before = baseline[pane], let after = restored[pane],
                          let diff = Self.difference(from: before, to: after) else {
                        return nil
                    }
                    return "\(pane): \(SettingsGoldenFiles.json(diff).replacingOccurrences(of: "\n", with: " "))"
                }
                labelNotes.append("toggling back did not restore the original state: " + differences.joined(separator: "; "))
            }
            if !labelNotes.isEmpty {
                notes[label] = labelNotes
            }
        }
        return Result(baseline: baseline,
                      dependencies: dependencies(),
                      missingOutlets: missingOutlets,
                      toggled: toggled,
                      notes: notes)
    }

    private func dependencies() -> [String: [String: [String]]] {
        var result = [String: [String: [String]]]()
        for pane in panes {
            guard let viewController = pane.viewController as? iTermPreferencesBaseViewController else {
                continue
            }
            var paneDependencies = [String: [String]]()
            for (_, info) in SettingsPanes.entries(of: viewController) where !info.shouldBeEnabledDependencies.isEmpty {
                let key = info.key ?? ""
                paneDependencies[key] = Array(Set(paneDependencies[key] ?? []).union(info.shouldBeEnabledDependencies)).sorted()
            }
            if !paneDependencies.isEmpty {
                result[pane.name] = paneDependencies
            }
        }
        return result
    }

    // MARK: - Output

    /// One document per pane: its baseline, and for each toggle (and for a browser profile)
    /// what changed in that pane. A `_toggles` document lists the toggles and notes about them.
    static func documents(terminal: Result, browserStates: [String: PaneState]) -> [String: String] {
        var result = [String: String]()
        for (paneName, baseline) in terminal.baseline {
            var changes = [String: Any]()
            for (label, states) in terminal.toggled {
                if let state = states[paneName], let diff = difference(from: baseline, to: state) {
                    changes[label] = diff
                }
            }
            if let state = browserStates[paneName], let diff = difference(from: baseline, to: state) {
                changes["browser profile"] = diff
            }
            var document: [String: Any] = ["baseline": describe(baseline)]
            if let dependencies = terminal.dependencies[paneName] {
                document["dependencies"] = dependencies
            }
            if !changes.isEmpty {
                document["changes"] = changes
            }
            // The suffix keeps names distinct from SettingsSnapshots' files: the test bundle
            // copies both folders' files into one Resources folder.
            result[paneName + ".state"] = SettingsGoldenFiles.json(document)
        }
        result["_toggles.state"] = SettingsGoldenFiles.json([
            "toggled": terminal.toggled.keys.sorted(),
            "notes": terminal.notes,
        ])
        return result
    }

    private static func describe(_ state: PaneState) -> [String: Any] {
        var result = [String: Any]()
        if !state.disabled.isEmpty {
            result["disabled"] = state.disabled.sorted()
        }
        if !state.hidden.isEmpty {
            result["hidden"] = state.hidden.sorted()
        }
        if !state.tabs.isEmpty {
            result["tabs"] = state.tabs
        }
        return result
    }

    private static func difference(from before: PaneState, to after: PaneState) -> [String: Any]? {
        var result = [String: Any]()
        func add(_ name: String, _ values: Set<String>) {
            if !values.isEmpty {
                result[name] = values.sorted()
            }
        }
        add("disabled", after.disabled.subtracting(before.disabled))
        add("enabled", before.disabled.subtracting(after.disabled))
        add("hidden", after.hidden.subtracting(before.hidden))
        add("shown", before.hidden.subtracting(after.hidden))
        let changedTabs = after.tabs.filter { before.tabs[$0.key] != $0.value }
        if !changedTabs.isEmpty {
            result["tabs"] = changedTabs
        }
        return result.isEmpty ? nil : result
    }
}
