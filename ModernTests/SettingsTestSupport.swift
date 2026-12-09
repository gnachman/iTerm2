//
//  SettingsTestSupport.swift
//  ModernTests
//
//  Helpers shared by tests that load the Settings window.
//

import AppKit
import XCTest
@testable import iTerm2SharedARC

enum SettingsPanes {
    /// Every settings pane view controller whose view is in the subtree of `view`, in view-tree
    /// order. Descends into unselected tab view items, whose views aren't in the subview tree.
    static func viewControllers(under view: NSView) -> [iTermPreferencesBaseViewController] {
        var result = [iTermPreferencesBaseViewController]()
        if let viewController = view.nextResponder as? iTermPreferencesBaseViewController {
            result.append(viewController)
        }
        for child in children(of: view) {
            result += viewControllers(under: child)
        }
        return result
    }

    /// View controllers of tab view items that aren't settings base view controllers (such as
    /// Advanced and Arrangements), in view-tree order.
    static func otherTabViewControllers(under view: NSView) -> [NSViewController] {
        var result = [NSViewController]()
        if let tabView = view as? NSTabView {
            for item in tabView.tabViewItems {
                if let itemView = item.view,
                   let viewController = itemView.nextResponder as? NSViewController,
                   !(viewController is iTermPreferencesBaseViewController) {
                    result.append(viewController)
                }
            }
        }
        for child in children(of: view) {
            result += otherTabViewControllers(under: child)
        }
        return result
    }

    /// The views to visit below `view`: a tab view's item views (selected or not) instead of
    /// its subviews, and every other view's subviews.
    static func children(of view: NSView) -> [NSView] {
        if let tabView = view as? NSTabView {
            return tabView.tabViewItems.compactMap { $0.view }
        }
        return view.subviews
    }

    /// Lets the run loop turn until `condition` holds, up to a fixed number of turns (not a
    /// time limit). Each turn polls once: it handles whatever is ready (main-queue blocks,
    /// sources, timers that are due) without waiting. Returns whether `condition` held.
    @discardableResult
    static func turnRunLoop(until condition: () -> Bool, maxTurns: Int = 100) -> Bool {
        for _ in 0..<maxTurns where !condition() {
            RunLoop.current.run(mode: .default, before: Date())
        }
        return condition()
    }

    /// An Objective-C outlet ivar (_name), or an @objc property of a Swift view controller.
    /// Reads the ivar directly: KVC would call a method with the same name if there is one (such
    /// as -[GeneralPreferencesViewController alwaysOpenLegend]).
    static func outlet(named name: String, of viewController: NSViewController) -> NSView? {
        if let ivar = class_getInstanceVariable(type(of: viewController), "_" + name) {
            return object_getIvar(viewController, ivar) as? NSView
        }
        if viewController.responds(to: NSSelectorFromString(name)) {
            return viewController.value(forKey: name) as? NSView
        }
        return nil
    }

    /// Resolves `outlets` (pane class name -> outlet names) to views. Names that aren't found
    /// are returned too, so a renamed outlet can fail a test instead of being ignored.
    static func views(for outlets: [String: [String]],
                      in viewControllers: [NSViewController]) -> (views: Set<ObjectIdentifier>, missing: [String]) {
        var expected = outlets
        var views = Set<ObjectIdentifier>()
        var missing = [String]()
        for viewController in viewControllers {
            let className = String(describing: type(of: viewController))
            guard let names = expected.removeValue(forKey: className) else {
                continue
            }
            for name in names {
                if let view = outlet(named: name, of: viewController) {
                    views.insert(ObjectIdentifier(view))
                } else {
                    missing.append("\(className).\(name)")
                }
            }
        }
        for (className, names) in expected {
            missing += names.map { "\(className).\($0)" }
        }
        return (views, missing.sorted())
    }

    /// Outlets (by pane class and outlet name) whose text the code sets from a setting, a
    /// profile, or the machine: the reason shell integration can't load (depends on the login
    /// shell), the legend under “Always open a window” (depends on hotkey windows and scripts),
    /// the AI key hint and prompt warning, the custom locale (guessed from the Mac's region),
    /// the background image label (“Image:” or “Folder:”), and the sleep prevention status.
    /// Their text and tooltips are recorded as “<set in code>”.
    static let outletsWithTextSetInCode: [String: [String]] = [
        "GeneralPreferencesViewController": ["alwaysOpenLegend", "mainAIAPIKeyHint", "aiPromptWarning"],
        "ProfilesGeneralPreferencesViewController": ["reasonShellIntegrationDisabledLabel"],
        "ProfilesTerminalPreferencesViewController": ["localeName"],
        "ProfilesWindowPreferencesViewController": ["backgroundImageLabel"],
        "ProfilesSessionPreferencesViewController": ["sleepStatus"],
    ]

    struct Panes {
        /// Settings pane view controllers, including profile sub-tabs whose tabs are removed
        /// because they don't apply to the selected profile (such as Web).
        var settings: [iTermPreferencesBaseViewController]
        /// Other tab panes, such as Advanced and Arrangements.
        var others: [NSViewController]
        /// The root views of all panes. A pane's walk stops at other panes' views.
        var paneViews: Set<ObjectIdentifier>
    }

    static func panes(of panel: PreferencePanel) -> Panes? {
        guard let contentView = panel.window?.contentView else {
            return nil
        }
        var settings = viewControllers(under: contentView)
        let seen = Set(settings.map { ObjectIdentifier($0) })
        for profiles in settings.compactMap({ $0 as? ProfilePreferencesViewController }) {
            settings += profiles.tabViewControllers().filter { !seen.contains(ObjectIdentifier($0)) }
        }
        let others = otherTabViewControllers(under: contentView)
        let paneViews = Set((settings.map { $0.view } + others.map { $0.view }).map { ObjectIdentifier($0) })
        return Panes(settings: settings, others: others, paneViews: paneViews)
    }

    /// (control, PreferenceInfo) pairs from a pane's keyMap.
    static func entries(of viewController: iTermPreferencesBaseViewController) -> [(NSView, PreferenceInfo)] {
        let keyMap = viewController.keyMap
        return (keyMap.keyEnumerator().allObjects as [AnyObject]).compactMap { control in
            guard let view = control as? NSView, let info = keyMap.object(forKey: control) as? PreferenceInfo else {
                return nil
            }
            return (view, info)
        }
    }

    /// Controls, labels, tables and text views in a pane, in view-tree order. Stops at other
    /// panes' views and doesn't look inside views whose contents are user data or internals.
    static func controls(in view: NSView, owner: NSViewController, paneViews: Set<ObjectIdentifier>) -> [NSView] {
        if view !== owner.view, paneViews.contains(ObjectIdentifier(view)) {
            return []
        }
        var result = [NSView]()
        // Scrollers depend on the system's scroll bar setting.
        if (view is NSControl && !(view is NSScroller)) || view is NSTableView || view is NSTextView {
            result.append(view)
        }
        // Don't look inside tables and text views (user data) or buttons (AppKit's own subviews,
        // such as NSButtonTextField, which vary by OS version).
        if view is NSTableView || view is NSOutlineView || view is NSTextView || view is NSCollectionView || view is NSButton {
            return result
        }
        let className = String(describing: type(of: view))
        // iTermSlider's inner stepper copies the slider's range at a time that varies from run
        // to run (the slider's range is recorded with its setting), and iTermImageWell's
        // overlay label says whether the profile has an image.
        if className == "iTermSlider" || className == "iTermImageWell" {
            return result
        }
        for child in children(of: view) {
            result += controls(in: child, owner: owner, paneViews: paneViews)
        }
        return result
    }

    /// Replaces parts of strings that change on every run: keyless searchable controls get a
    /// new UUID as their accessibility identifier (and search document identifier) every time
    /// the window loads, and the test app's Application Support folder name includes its pid.
    static func stable(_ string: String) -> String {
        string.replacingOccurrences(
            of: "[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}",
            with: "<uuid>",
            options: .regularExpression)
        .replacingOccurrences(
            of: "Application Support/iterm2-tests[^/]*/",
            with: "Application Support/<test app>/",
            options: .regularExpression)
    }
}

/// Loads Settings windows on a private profile model for tests.
enum SettingsTestPanel {
    static let profileGuid = "SettingsSnapshotTestsProfile"

    /// A model of its own with one profile that has only a name, a guid, and `values`, so every
    /// other value is its default. Tests then don't depend on the test domain's profiles or on
    /// what earlier tests did to them. (A model other than the shared one isn't saved.)
    static func makeProfileModel(values: [String: Any] = [:]) -> ProfileModel {
        let model = ProfileModel(name: "SettingsSnapshotTests")!
        var profile: [String: Any] = [KEY_GUID: profileGuid, KEY_NAME: "Default"]
        profile.merge(values) { _, new in new }
        model.addBookmark(profile)
        model.setDefaultByGuid(profileGuid)
        return model
    }

    /// Loads a Settings window for `profileModel` with its profile selected, runs `body`, then
    /// closes the window and lets the run loop free its objects.
    static func withPanel<T>(profileModel: ProfileModel, _ body: (PreferencePanel) -> T) -> T {
        let result = autoreleasepool { () -> T in
            let panel = PreferencePanel(profileModel: profileModel, editCurrentSessionMode: false)
            _ = panel.window
            // Loading selects the shared model's default profile, which isn't in this model, so
            // nothing would be selected. (The real window fixes that when it's shown.)
            let profiles = panel.window?.contentView.flatMap {
                SettingsPanes.viewControllers(under: $0).compactMap { $0 as? ProfilePreferencesViewController }.first
            }
            profiles?.selectGuid(profileGuid)
            XCTAssertEqual(profiles?.selectedProfile()?[KEY_GUID] as? String, profileGuid,
                           "The test profile should be selected")
            let result = body(panel)
            panel.close()
            return result
        }
        // Free the panel's objects so they don't affect later tests.
        SettingsPanes.turnRunLoop(until: { false }, maxTurns: 5)
        return result
    }
}

/// A directory of golden JSON files, one per name.
struct SettingsGoldenFiles {
    /// Under ModernTests/Resources.
    let directoryName: String
    /// The environment variable (without the TEST_RUNNER_ prefix) that rewrites the files.
    let updateVariable: String

    private var directory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/" + directoryName)
    }

    /// The repo's tmp folder, which git ignores.
    private var actualDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("tmp/" + directoryName + "-actual")
    }

    private var howToUpdate: String {
        "Actual output is in tmp/\(directoryName)-actual. If the change is intended, run with TEST_RUNNER_\(updateVariable)=1 and review the diff."
    }

    /// Rewrites the files if the update variable is set; otherwise fails for each difference.
    func check(_ actual: [String: String]) throws {
        if ProcessInfo.processInfo.environment[updateVariable] == "1" {
            try write(actual, to: directory)
            return
        }
        let expected = try read(from: directory)
        if expected != actual {
            // Leave the actual output next to the repo for diffing.
            try write(actual, to: actualDirectory)
        }
        for name in Set(expected.keys).union(actual.keys).sorted() {
            guard let expectedText = expected[name] else {
                XCTFail("\(name) has no golden file. \(howToUpdate)")
                continue
            }
            guard let actualText = actual[name] else {
                XCTFail("Golden file \(name) has no match. \(howToUpdate)")
                continue
            }
            if expectedText != actualText {
                XCTFail("\(name) differs from its golden file. \(Self.firstDifference(expectedText, actualText)) \(howToUpdate)")
            }
        }
    }

    static func firstDifference(_ expected: String, _ actual: String) -> String {
        let expectedLines = expected.components(separatedBy: "\n")
        let actualLines = actual.components(separatedBy: "\n")
        for i in 0..<max(expectedLines.count, actualLines.count) {
            let e = i < expectedLines.count ? expectedLines[i] : "<end>"
            let a = i < actualLines.count ? actualLines[i] : "<end>"
            if e != a {
                return "First difference at line \(i + 1): expected \(e.trimmingCharacters(in: .whitespaces)) but got \(a.trimmingCharacters(in: .whitespaces))."
            }
        }
        return ""
    }

    private func read(from directory: URL) throws -> [String: String] {
        let files = try FileManager.default.contentsOfDirectory(at: directory,
                                                                includingPropertiesForKeys: nil)
        var result = [String: String]()
        for file in files where file.pathExtension == "json" {
            result[file.deletingPathExtension().lastPathComponent] = try String(contentsOf: file, encoding: .utf8)
        }
        return result
    }

    private func write(_ snapshots: [String: String], to directory: URL) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        // Remove files for names that no longer exist.
        for file in try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        where file.pathExtension == "json" {
            if snapshots[file.deletingPathExtension().lastPathComponent] == nil {
                try fileManager.removeItem(at: file)
            }
        }
        for (name, text) in snapshots {
            try text.write(to: directory.appendingPathComponent(name + ".json"),
                           atomically: true,
                           encoding: .utf8)
        }
    }

    /// Stable JSON text: sorted keys, pretty printed.
    static func json(_ object: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object,
                                                     options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8) else {
            // A fixed marker, so a failure shows up as a difference rather than as random text.
            return "JSON serialization failed\n"
        }
        return text + "\n"
    }
}

/// A condition, node and page context with values set by the test. set(_:for:) stores into
/// `values`; reveals are recorded.
final class FakeSettingsConditionContext: PageContext {
    var values = [SettingReference: Any]()
    var states = Set<SettingsStateID>()
    var profileType: ProfileType? = .terminal
    var window: NSWindow?
    var isEditingCurrentSession = false
    var isEditingTmuxSession = false
    var profileIdentifier: String?
    var editedSession: SettingsEditedSession?
    var editedAppearance = SettingsAppearanceVariant.light
    var profileModel: ProfileModel = ProfileModel.sharedInstance()
    var revealed = [String]()

    func value(of setting: SettingReference) -> Any? {
        values[setting]
    }

    func storedValue(of setting: SettingReference) -> Any? {
        values[setting]
    }

    func isTrue(_ state: SettingsStateID) -> Bool {
        states.contains(state)
    }

    func set(_ value: Any?, for setting: SettingReference) {
        values[setting] = value
    }

    func reveal(_ setting: SettingReference) {
        revealed.append(setting.name)
    }

    func reveal(nodeIdentifier: String) {
        revealed.append(nodeIdentifier)
    }

    func showHelp(_ help: SettingsHelp, from view: NSView) {}
    func open(_ url: URL) {}
}
