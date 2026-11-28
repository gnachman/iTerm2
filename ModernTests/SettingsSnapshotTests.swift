//
//  SettingsSnapshotTests.swift
//  ModernTests
//
//  The safety net for rewriting Settings in code (docs/settings-rewrite.md). It loads the
//  Settings window and records, for each pane, every setting's control (key, type, titles,
//  popup items and tags, attributes that used to be set in Interface Builder, Tab order) and
//  every other control, plus the search index and allSettings. The result must match the
//  golden files in ModernTests/Resources/SettingsSnapshots. A change that alters any of
//  this fails here; if the change is intended, regenerate the files and review the diff:
//
//    TEST_RUNNER_ITERM2_UPDATE_SETTINGS_SNAPSHOTS=1 tools/run_tests.expect \
//        ModernTests/SettingsSnapshotTests
//
//  Run against Development builds (as tools/run_tests.expect does): some advanced settings
//  exist only in DEBUG builds.
//
//  Skipped unless the app runs in English. Values that depend on the machine or on user
//  data (fonts, encodings, sounds, profiles, models) are left out; see SettingsSnapshotter.
//
//  Tab order (nextKeyView) is the key view loop as wired in the nib or in code. The window
//  is never shown, so a pane that relies on AppKit recalculating the loop records none.
//

import XCTest
@testable import iTerm2SharedARC

final class SettingsSnapshotTests: XCTestCase {
    private static let snapshotDirectory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("Resources/SettingsSnapshots")

    private var shouldUpdate: Bool {
        ProcessInfo.processInfo.environment["ITERM2_UPDATE_SETTINGS_SNAPSHOTS"] == "1"
    }

    func testSettingsMatchSnapshots() throws {
        // Titles and labels are recorded in English.
        try XCTSkipUnless(Bundle.main.preferredLocalizations.first == "en",
                          "Settings snapshots are recorded in English")
        let actual = Self.takeSnapshots()

        XCTAssertGreaterThan(actual.count, 10, "Expected a snapshot per pane")
        let directory = Self.snapshotDirectory
        if shouldUpdate {
            try write(actual, to: directory)
            return
        }
        let expected = try read(from: directory)
        if expected != actual {
            // Leave the actual output next to the repo for diffing.
            try write(actual, to: Self.actualDirectory)
        }
        for name in Set(expected.keys).union(actual.keys).sorted() {
            guard let expectedText = expected[name] else {
                XCTFail("New pane \(name) has no snapshot. \(Self.howToUpdate)")
                continue
            }
            guard let actualText = actual[name] else {
                XCTFail("Snapshot \(name) has no matching pane. \(Self.howToUpdate)")
                continue
            }
            if expectedText != actualText {
                XCTFail("\(name) differs from its snapshot. \(Self.firstDifference(expectedText, actualText)) \(Self.howToUpdate)")
            }
        }
    }

    /// The repo's tmp folder, which git ignores.
    private static let actualDirectory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("tmp/settings-snapshots-actual")

    /// Snapshots must not depend on global setting values (selected popup items, checkbox
    /// states), because they come from the shared test domain, which earlier tests may change.
    /// Profile values don't need this check: snapshots use a private profile model whose one
    /// profile has default values.
    func testSnapshotsDoNotDependOnSettingValues() throws {
        try XCTSkipUnless(Bundle.main.preferredLocalizations.first == "en",
                          "Settings snapshots are recorded in English")
        // The AI vendor decides which item the default-model popup selects. That popup is not a
        // setting, so Tab order can't name it by key.
        let keys = [kPreferenceKeyTabPosition, kPreferenceKeyHideTabBar, kPreferenceKeyAIVendor]
        // Raw values, so unset keys are restored as unset rather than as their defaults.
        let saved = keys.map { iTermUserDefaults.userDefaults().object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) {
                iTermPreferences.setObject(value, forKey: key)
                XCTAssertEqual(iTermUserDefaults.userDefaults().object(forKey: key) as? NSObject,
                               value as? NSObject,
                               "\(key) was not restored")
            }
        }
        let model = Self.makeProfileModel()
        let before = Self.takeSnapshots(profileModel: model)
        iTermPreferences.setInt(iTermPreferences.int(forKey: kPreferenceKeyTabPosition) == 0 ? 1 : 0,
                                forKey: kPreferenceKeyTabPosition)
        iTermPreferences.setBool(!iTermPreferences.bool(forKey: kPreferenceKeyHideTabBar),
                                 forKey: kPreferenceKeyHideTabBar)
        iTermPreferences.setUnsignedInteger(iTermPreferences.unsignedInteger(forKey: kPreferenceKeyAIVendor) == 0 ? 1 : 0,
                                            forKey: kPreferenceKeyAIVendor)
        let after = Self.takeSnapshots(profileModel: model)
        XCTAssertFalse(before.isEmpty)
        for name in before.keys.sorted() where before[name] != after[name] {
            XCTFail("\(name) changed with setting values. \(Self.firstDifference(before[name] ?? "", after[name] ?? ""))")
        }
    }

    private static let profileGuid = "SettingsSnapshotTestsProfile"

    /// A model of its own with one profile that has only a name and a guid, so every other value
    /// is its default. Snapshots then don't depend on the test domain's profiles or on what
    /// earlier tests did to them. (A model other than the shared one isn't saved.)
    private static func makeProfileModel() -> ProfileModel {
        let model = ProfileModel(name: "SettingsSnapshotTests")!
        model.addBookmark([KEY_GUID: profileGuid, KEY_NAME: "Default"])
        model.setDefaultByGuid(profileGuid)
        return model
    }

    private static func takeSnapshots(profileModel: ProfileModel = makeProfileModel()) -> [String: String] {
        var result = [String: String]()
        autoreleasepool {
            let panel = PreferencePanel(profileModel: profileModel,
                                        editCurrentSessionMode: false)
            _ = panel.window
            // Loading selects the shared model's default profile, which isn't in this model, so
            // nothing would be selected. (The real window fixes that when it's shown.)
            let profiles = panel.window?.contentView.flatMap {
                SettingsPanes.viewControllers(under: $0).compactMap { $0 as? ProfilePreferencesViewController }.first
            }
            profiles?.selectGuid(profileGuid)
            XCTAssertEqual(profiles?.selectedProfile()?[KEY_GUID] as? String, profileGuid,
                           "The snapshot profile should be selected")
            let snapshotter = SettingsSnapshotter(panel: panel)
            result = snapshotter.snapshots()
            XCTAssertEqual(snapshotter.missingOutlets, [],
                           "Update SettingsSnapshotter.outletsWithTextSetInCode")
            panel.close()
        }
        // Free the panel's objects so they don't affect later tests.
        SettingsPanes.turnRunLoop(until: { false }, maxTurns: 5)
        return result
    }

    private static let howToUpdate =
        "Actual output is in tmp/settings-snapshots-actual. If the change is intended, run with TEST_RUNNER_ITERM2_UPDATE_SETTINGS_SNAPSHOTS=1 and review the diff."

    private static func firstDifference(_ expected: String, _ actual: String) -> String {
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
        // Remove snapshots for panes that no longer exist.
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
}

/// Describes the Settings window as JSON text, one document per pane plus one for
/// allSettings. Only records things that don't depend on setting values (no states,
/// selections, enabled or hidden state) or on the machine (no frames, fonts or user data).
private final class SettingsSnapshotter {
    let panel: PreferencePanel
    /// The root views of all panes. A pane's walk stops at other panes' views.
    private var paneViews = Set<ObjectIdentifier>()

    init(panel: PreferencePanel) {
        self.panel = panel
    }

    /// Settings whose popup items come from the machine or from user data: installed keyboard
    /// layouts, the OS's encodings, installed sounds, connected screens, and title functions
    /// registered by scripts.
    private static let keysWithDynamicItems: Set<String> = [
        "KeyboardLocale",
        KEY_CHARACTER_ENCODING,
        KEY_BELL_SOUND,
        KEY_SCREEN,
        KEY_TITLE_COMPONENTS,
        // Items for shortcuts that a profile uses are renamed to include the profile's name.
        KEY_SHORTCUT,
    ]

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

    /// Views found for outletsWithTextSetInCode, and names that weren't found (so a renamed
    /// outlet fails the test instead of silently recording its text).
    private var viewsWithTextSetInCode = Set<ObjectIdentifier>()
    private(set) var missingOutlets = [String]()

    /// An Objective-C outlet ivar (_name), or an @objc property of a Swift view controller.
    private static func outlet(named name: String, of viewController: NSViewController) -> NSView? {
        if let ivar = class_getInstanceVariable(type(of: viewController), "_" + name) {
            return object_getIvar(viewController, ivar) as? NSView
        }
        if viewController.responds(to: NSSelectorFromString(name)) {
            return viewController.value(forKey: name) as? NSView
        }
        return nil
    }

    private func findViewsWithTextSetInCode(in viewControllers: [NSViewController]) {
        var expected = Self.outletsWithTextSetInCode
        for viewController in viewControllers {
            let className = String(describing: type(of: viewController))
            guard let names = expected.removeValue(forKey: className) else {
                continue
            }
            for name in names {
                // Read the instance variable directly. (KVC would call a method with the same
                // name if there is one, such as -[GeneralPreferencesViewController alwaysOpenLegend].)
                guard let view = Self.outlet(named: name, of: viewController) else {
                    missingOutlets.append("\(className).\(name)")
                    continue
                }
                viewsWithTextSetInCode.insert(ObjectIdentifier(view))
            }
        }
        for (className, names) in expected {
            missingOutlets += names.map { "\(className).\($0)" }
        }
    }

    /// Actions of popups that aren't settings and whose items come from user data or the
    /// machine: Ollama models found on the local server, the default AI model (which lists the
    /// user's manual models), and the Workgroups editor's profile and usage provider lists.
    private static let actionsWithDynamicItems: Set<String> = [
        "ollamaRegularModelChanged:",
        "ollamaBudgetModelChanged:",
        "defaultAIModelPopupDidChange:",
        "profileChanged:",
        "usageProviderChanged:",
    ]

    /// Popups that aren't settings and whose items come from the machine, from user data, or
    /// from the current value: the font pickers, color presets and workgroup presets (both
    /// include the user's own), and the popups in actionsWithDynamicItems.
    private static func hasDynamicItems(_ popup: NSPopUpButton) -> Bool {
        let className = String(describing: type(of: popup))
        if className == "Affordance" || className == "FontFamilyMemberPickerView" {
            return true
        }
        if let action = popup.action, actionsWithDynamicItems.contains(NSStringFromSelector(action)) {
            return true
        }
        let firstTitle = popup.itemTitles.first
        return firstTitle == "Color Presets…" || firstTitle == "Add Preset"
    }

    func snapshots() -> [String: String] {
        guard let contentView = panel.window?.contentView else {
            return [:]
        }
        var viewControllers = SettingsPanes.viewControllers(under: contentView)
        // Profile sub-tabs that don't apply to the selected profile (such as Web) have their
        // tabs removed, so the view walk can't reach them.
        let seen = Set(viewControllers.map { ObjectIdentifier($0) })
        for profiles in viewControllers.compactMap({ $0 as? ProfilePreferencesViewController }) {
            viewControllers += profiles.tabViewControllers().filter { !seen.contains(ObjectIdentifier($0)) }
        }
        let otherViewControllers = SettingsPanes.otherTabViewControllers(under: contentView)
        paneViews = Set((viewControllers.map { $0.view } + otherViewControllers.map { $0.view }).map { ObjectIdentifier($0) })
        findViewsWithTextSetInCode(in: viewControllers)
        let keyForControl = Self.keyForControl(in: viewControllers)
        var result = [String: String]()
        func add(_ document: [String: Any], for viewController: NSViewController) {
            var name = String(describing: type(of: viewController))
            if result[name] != nil {
                var i = 2
                while result["\(name)-\(i)"] != nil {
                    i += 1
                }
                name = "\(name)-\(i)"
            }
            result[name] = Self.json(document)
        }
        for viewController in viewControllers {
            add(pane(viewController, keyForControl: keyForControl), for: viewController)
        }
        for viewController in otherViewControllers {
            var others = [[String: Any]]()
            collectOtherControls(in: viewController.view,
                                 owner: viewController,
                                 claimed: [],
                                 keyForControl: keyForControl,
                                 into: &others)
            others.sort { Self.json($0) < Self.json($1) }
            var document: [String: Any] = ["otherControls": others]
            if let searchable = viewController as? iTermSearchableViewController {
                document["searchDocuments"] = Self.searchDocuments(of: searchable)
            }
            add(document, for: viewController)
        }
        result["_allSettings"] = Self.json(["settings": allSettings()])
        return result
    }

    private static func keyForControl(in viewControllers: [iTermPreferencesBaseViewController]) -> [ObjectIdentifier: String] {
        var result = [ObjectIdentifier: String]()
        for viewController in viewControllers {
            for case let (control as NSView, info as PreferenceInfo) in entries(of: viewController) {
                result[ObjectIdentifier(control)] = info.key
            }
        }
        return result
    }

    private static func entries(of viewController: iTermPreferencesBaseViewController) -> [(AnyObject, AnyObject)] {
        let keyMap = viewController.keyMap
        return (keyMap.keyEnumerator().allObjects as [AnyObject]).compactMap { control in
            keyMap.object(forKey: control).map { (control, $0 as AnyObject) }
        }
    }

    private func pane(_ viewController: iTermPreferencesBaseViewController,
                      keyForControl: [ObjectIdentifier: String]) -> [String: Any] {
        var settings = [[String: Any]]()
        var claimed = Set<ObjectIdentifier>()
        for case let (control as NSView, info as PreferenceInfo) in Self.entries(of: viewController) {
            claimed.insert(ObjectIdentifier(control))
            var entry: [String: Any] = ["key": info.key ?? "",
                                        "type": Self.name(of: info.type),
                                        "control": describe(control, key: info.key, keyForControl: keyForControl)]
            if info.range.length > 0 {
                entry["range"] = [info.range.location, info.range.location + info.range.length]
            }
            if let related = info.relatedView {
                entry["relatedView"] = describe(related, key: nil, keyForControl: keyForControl)
            }
            if info.associatedStepper != nil {
                entry["hasStepper"] = true
            }
            settings.append(entry)
        }
        settings.sort { Self.json($0) < Self.json($1) }

        var others = [[String: Any]]()
        collectOtherControls(in: viewController.view,
                             owner: viewController,
                             claimed: claimed,
                             keyForControl: keyForControl,
                             into: &others)
        // Sorted rather than in view-tree order, which would change when a pane is laid out in
        // code. Tab order (nextKeyView) records the order users see.
        others.sort { Self.json($0) < Self.json($1) }

        var result: [String: Any] = ["settings": settings, "otherControls": others]
        // The Profiles pane's documents are its sub-tabs' documents, which are recorded there.
        if !(viewController is ProfilePreferencesViewController),
           let searchable = viewController as? iTermSearchableViewController {
            result["searchDocuments"] = Self.searchDocuments(of: searchable)
        }
        return result
    }

    /// Controls and labels in the pane that aren't settings. Stops at
    /// other panes' views and at views whose contents are user data (tables, text views).
    private func collectOtherControls(in view: NSView,
                                      owner: NSViewController,
                                      claimed: Set<ObjectIdentifier>,
                                      keyForControl: [ObjectIdentifier: String],
                                      into result: inout [[String: Any]]) {
        if view !== owner.view, paneViews.contains(ObjectIdentifier(view)) {
            return
        }
        // Scrollers depend on the system's scroll bar setting.
        let isControlOrLabel = (view is NSControl && !(view is NSScroller)) || view is NSTableView || view is NSTextView
        if isControlOrLabel, !claimed.contains(ObjectIdentifier(view)) {
            result.append(describe(view, key: nil, keyForControl: keyForControl))
        }
        if view is NSTableView || view is NSOutlineView || view is NSTextView || view is NSCollectionView {
            return
        }
        // iTermSlider's inner stepper copies the slider's range at a time that varies from run
        // to run. The slider's range is recorded with its setting.
        if String(describing: type(of: view)) == "iTermSlider" {
            return
        }
        // iTermImageWell's overlay label says whether the profile has an image.
        if String(describing: type(of: view)) == "iTermImageWell" {
            return
        }
        for child in SettingsPanes.children(of: view) {
            collectOtherControls(in: child, owner: owner, claimed: claimed, keyForControl: keyForControl, into: &result)
        }
    }

    private static func searchDocuments(of searchable: iTermSearchableViewController) -> [[String: Any]] {
        searchable.searchableViewControllerDocuments().map {
            // A popup's items become its keywords, so dynamic items mean dynamic keywords.
            let keywords: Any = keysWithDynamicItems.contains($0.identifier) ? "dynamic" : $0.keywordPhrases
            return ["identifier": stable($0.identifier),
                    "displayName": $0.displayName,
                    "keywordPhrases": keywords,
                    "profileTypes": $0.profileTypes.rawValue] as [String: Any]
        }.sorted { json($0) < json($1) }
    }

    private func allSettings() -> [[String: Any]] {
        // allSettings comes from hash tables, so its order varies from run to run.
        panel.allSettings().map {
            ["path": $0.pathComponents.joined(separator: " > "),
             "key": $0.info.key ?? "",
             "isProfile": $0.isProfile] as [String: Any]
        }.sorted { Self.json($0) < Self.json($1) }
    }

    // MARK: - Describing views

    private func describe(_ view: NSView, key: String?, keyForControl: [ObjectIdentifier: String]) -> [String: Any] {
        var d: [String: Any] = ["class": String(describing: type(of: view))]
        func set(_ name: String, _ value: String?) {
            if let value, !value.isEmpty {
                d[name] = value
            }
        }
        let textIsSetInCode = viewsWithTextSetInCode.contains(ObjectIdentifier(view))
        var title: String?
        if let button = view as? NSButton, !(view is NSPopUpButton) {
            // An image-only button's title is an invisible Interface Builder placeholder.
            if button.imagePosition != .imageOnly {
                title = button.title
                set("title", button.title)
            }
            set("keyEquivalent", button.keyEquivalent)
            if button.hiddenFromActions {
                d["hiddenFromActions"] = true
            }
            if button.bezelStyle == .helpButton {
                d["helpButton"] = true
            }
        }
        if let helpButton = view as? PopoverHelpButton {
            set("helpText", helpButton.helpText)
        }
        if let field = view as? NSTextField {
            if field.isEditable {
                set("placeholder", field.placeholderString.map(Self.stable))
            } else {
                title = field.stringValue
                set("label", textIsSetInCode ? "<set in code>" : field.stringValue)
            }
        }
        if let popup = view as? NSPopUpButton {
            if let key, Self.keysWithDynamicItems.contains(key) {
                d["items"] = "dynamic"
            } else if key == nil, Self.hasDynamicItems(popup) {
                d["items"] = "dynamic"
            } else {
                let items = popup.menu?.items.map(Self.describe) ?? []
                // Key mapping presets come from a dictionary, so their order isn't fixed.
                d["items"] = popup.itemTitles.first == "Presets…" ? items.sorted() : items
            }
        }
        if let segmented = view as? NSSegmentedControl {
            d["segments"] = (0..<segmented.segmentCount).map { i -> String in
                let label = segmented.label(forSegment: i) ?? ""
                let tag = (segmented.cell as? NSSegmentedCell)?.tag(forSegment: i) ?? 0
                return "\(label) [\(tag)]"
            }
        }
        if let matrix = view as? NSMatrix {
            d["cells"] = matrix.cells.map { "\($0.title) [\($0.tag)]" }
        }
        if let slider = view as? NSSlider {
            d["range"] = [Self.format(slider.minValue), Self.format(slider.maxValue)]
            if slider.isContinuous {
                d["continuous"] = true
            }
            if slider.numberOfTickMarks > 0 {
                d["tickMarks"] = slider.numberOfTickMarks
            }
        }
        if let stepper = view as? NSStepper {
            d["range"] = [Self.format(stepper.minValue), Self.format(stepper.maxValue), Self.format(stepper.increment)]
        }
        if let table = view as? NSTableView {
            d["columns"] = table.tableColumns.map { "\($0.identifier.rawValue): \($0.headerCell.stringValue)" }
        }
        if view.responds(to: NSSelectorFromString("alphaAllowed")),
           let alphaAllowed = view.value(forKey: "alphaAllowed") as? Bool, alphaAllowed {
            d["alphaAllowed"] = true
        }
        if let control = view as? NSControl {
            if control.tag != 0 {
                d["tag"] = control.tag
            }
            if let action = control.action {
                d["action"] = NSStringFromSelector(action)
            }
            if let formatter = control.formatter {
                d["formatter"] = String(describing: type(of: formatter))
            }
        }
        if textIsSetInCode {
            d["toolTip"] = "<set in code>"
        } else {
            set("toolTip", view.toolTip)
        }
        set("accessibilityIdentifier", Self.stable(view.accessibilityIdentifier()))
        // A popup's accessibility label defaults to its title, which is the selected item (or,
        // for a pull-down, a title set in code that can reflect the setting's value).
        let popupTitles = (view as? NSPopUpButton).map { [$0.title, $0.titleOfSelectedItem ?? ""] } ?? []
        if let label = view.accessibilityLabel(), label != title, !popupTitles.contains(label),
           !Self.isDerivedFromImage(label, of: view) {
            set("accessibilityLabel", label)
        }
        if Self.isFocusable(view), let next = Self.nextFocusableKeyView(after: view) {
            d["nextKeyView"] = shortName(of: next, keyForControl: keyForControl)
        }
        return d
    }

    /// Views that can take keyboard focus: controls other than labels, and text views. Tab order
    /// is recorded only between these, because AppKit and runtime code sometimes insert other
    /// views (such as _NSCoreHostingView or NSVisualEffectView) into the key view loop, and not
    /// on every run.
    private static func isFocusable(_ view: NSView) -> Bool {
        if let field = view as? NSTextField {
            return field.isEditable || field.isSelectable && field.isBezeled
        }
        if let imageView = view as? NSImageView {
            return imageView.isEditable
        }
        return (view is NSControl && !(view is NSScroller)) || view is NSTextView
    }

    private static func nextFocusableKeyView(after view: NSView) -> NSView? {
        var next = view.nextKeyView
        for _ in 0..<20 {
            guard let candidate = next else {
                return nil
            }
            if candidate === view {
                return nil
            }
            if isFocusable(candidate) {
                return candidate
            }
            next = candidate.nextKeyView
        }
        return nil
    }

    /// A short, stable name for a view, used for Tab order.
    private func shortName(of view: NSView, keyForControl: [ObjectIdentifier: String]) -> String {
        if let key = keyForControl[ObjectIdentifier(view)] {
            return "key:\(key)"
        }
        let identifier = view.accessibilityIdentifier()
        if !identifier.isEmpty {
            return "id:\(Self.stable(identifier))"
        }
        let className = String(describing: type(of: view))
        if let popup = view as? NSPopUpButton {
            // Not the title, which is the selected item and depends on the setting's value.
            if let action = popup.action {
                return "\(className) \(NSStringFromSelector(action))"
            }
            return className
        }
        if let button = view as? NSButton, button.imagePosition != .imageOnly, !button.title.isEmpty {
            return "\(className) “\(button.title)”"
        }
        if let field = view as? NSTextField {
            let text = field.isEditable ? (field.placeholderString ?? "") : field.stringValue
            if !text.isEmpty {
                return "\(className) “\(text)”"
            }
        }
        return className
    }

    private static func describe(_ item: NSMenuItem) -> String {
        if item.isSeparatorItem {
            return "---"
        }
        var text = "\(item.title) [\(item.tag)]"
        // String popups store the represented object, not the tag.
        if let represented = item.representedObject as? String {
            text += " = “\(represented)”"
        } else if let represented = item.representedObject as? NSNumber {
            text += " = \(represented)"
        }
        if item.isHidden {
            text += " (hidden)"
        }
        return text
    }

    /// AppKit derives an accessibility label from a view's image (an SF Symbol's description,
    /// or the image's name or file name) when none is set. Those vary by OS, and images chosen
    /// in code often reflect a setting's value (a check mark or a warning sign). A label is
    /// treated as derived if it goes away when the image is removed.
    private static func isDerivedFromImage(_ label: String, of view: NSView) -> Bool {
        if let imageView = view as? NSImageView, let image = imageView.image {
            imageView.image = nil
            defer { imageView.image = image }
            return imageView.accessibilityLabel() != label
        }
        if let button = view as? NSButton, let image = button.image {
            button.image = nil
            defer { button.image = image }
            return button.accessibilityLabel() != label
        }
        return false
    }

    /// Formats numbers ourselves rather than relying on how JSONSerialization prints doubles.
    private static func format(_ value: Double) -> String {
        "\(value)"
    }

    private static func name(of type: PreferenceInfoType) -> String {
        switch type {
        case .checkbox: return "checkbox"
        case .invertedCheckbox: return "invertedCheckbox"
        case .integerTextField: return "integerTextField"
        case .unsignedIntegerTextField: return "unsignedIntegerTextField"
        case .doubleTextField: return "doubleTextField"
        case .stringTextField: return "stringTextField"
        case .popup: return "popup"
        case .unsignedIntegerPopup: return "unsignedIntegerPopup"
        case .slider: return "slider"
        case .tokenField: return "tokenField"
        case .matrix: return "matrix"
        case .colorWell: return "colorWell"
        case .radioButton: return "radioButton"
        case .stringPopup: return "stringPopup"
        case .passwordTextField: return "passwordTextField"
        case .segmentedControl: return "segmentedControl"
        case .stringTextView: return "stringTextView"
        @unknown default: return "unknown(\(type.rawValue))"
        }
    }

    /// Replaces parts of strings that change on every run: keyless searchable controls get a
    /// new UUID as their accessibility identifier (and search document identifier) every time
    /// the window loads, and the test app's Application Support folder name includes its pid.
    private static func stable(_ string: String) -> String {
        string.replacingOccurrences(
            of: "[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}",
            with: "<uuid>",
            options: .regularExpression)
        .replacingOccurrences(
            of: "Application Support/iterm2-tests[^/]*/",
            with: "Application Support/<test app>/",
            options: .regularExpression)
    }

    private static func json(_ object: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object,
                                                     options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8) else {
            // A fixed marker, so a failure shows up as a difference rather than as random text.
            return "JSON serialization failed\n"
        }
        return text + "\n"
    }
}
