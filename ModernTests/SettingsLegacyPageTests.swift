//
//  SettingsLegacyPageTests.swift
//  ModernTests
//
//  Converted Settings pages running in the classic window through SettingsLegacyPageHost: the
//  pages are valid, they claim every control in their part of the XIB, their strings match the
//  XIB's, and their hooks run when the XIB's controls change.
//

import XCTest
@testable import iTerm2SharedARC

final class SettingsLegacyPageTests: XCTestCase {
    /// A converted page and the part of the classic window it defines.
    private struct Conversion {
        var page: SettingsPage.Type
        var container: AnyClass
        /// The label of the container's tab view item the page defines.
        var tabLabel: String
        /// The XIB holding the container, relative to the repository root.
        var xib = "sources/Settings/Base.lproj/PreferencePanel.xib"
        /// The page is the container's whole view (a profile pane, whose tab is in the Profiles
        /// pane's tab view), not one of its tabs.
        var isWholeView = false
        /// Strings the page shows on purpose that the XIB doesn't, and the XIB's that it replaces.
        var onlyInPage = Set<String>()
        var onlyInXib = Set<String>()
    }

    private let conversions = [
        Conversion(page: PointerGeneralPage.self, container: PointerPreferencesViewController.self, tabLabel: "General"),
        Conversion(page: AppearancePanesPage.self, container: AppearancePreferencesViewController.self, tabLabel: "Panes"),
        // The zoom slider has a section header, as the checkbox rows do.
        Conversion(page: ProfilesWebPage.self, container: ProfilesWebPreferencesViewController.self, tabLabel: "Web",
                   isWholeView: true, onlyInPage: ["Page Zoom", "Zoom Level:"], onlyInXib: ["Page Zoom:"]),
    ]

    private static let repositoryRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    func testCatalogPagesAreValid() {
        let tree = SettingsPageCatalog.all.map { SettingsCategory.page($0) }
        XCTAssertEqual(SettingsPageValidation.problems(in: tree, context: FakeSettingsConditionContext()), [])
        XCTAssertEqual(Set(conversions.map { $0.page.identifier }), Set(SettingsPageCatalog.all.map { $0.identifier }),
                       "Every catalog page should have a conversion here")
    }

    func testPagesClaimEveryControlInTheirTab() throws {
        try withConversions { conversion, container, tabView in
            let nodes = conversion.page.init().define()
            var claimed = [ObjectIdentifier: String]()
            for visit in nodes.bindingVisits {
                let node = visit.node
                let outletName = try XCTUnwrap(node.xibOutlet, "\(node.binding?.identifier ?? "?") has no outlet")
                let control = try XCTUnwrap(SettingsPanes.outlet(named: outletName, of: container), outletName)
                let info = try XCTUnwrap(container.safeInfo(forControl: control), "\(outletName) isn't bound")
                XCTAssertEqual(info.key, node.setting?.name, outletName)
                claimed[ObjectIdentifier(control)] = outletName
                if let stepperName = node.xibStepperOutlet {
                    let stepper = try XCTUnwrap(SettingsPanes.outlet(named: stepperName, of: container) as? NSStepper,
                                                stepperName)
                    XCTAssertTrue(info.associatedStepper === stepper, "\(stepperName) isn't the field's stepper")
                    if case .textField(_, .integer(let range, _), _) = node.kind {
                        XCTAssertEqual(stepper.minValue, Double(range.lowerBound), stepperName)
                        XCTAssertEqual(stepper.maxValue, Double(range.upperBound), stepperName)
                        XCTAssertEqual(info.range, NSRange(location: range.lowerBound, length: range.count), outletName)
                    }
                    claimed[ObjectIdentifier(stepper)] = stepperName
                }
            }
            let buttonIDs = Set(Self.buttonIdentifiers(in: nodes))
            for control in Self.controls(in: tabView) {
                // Controls inside other views' own machinery (iTermSlider's stepper) aren't the
                // container's.
                guard let action = control.action, control.target == nil || control.target === container else {
                    continue
                }
                if action == #selector(iTermPreferencesBaseViewController.settingChanged(_:)) {
                    XCTAssertNotNil(claimed[ObjectIdentifier(control)],
                                    "\(conversion.page.identifier): no node claims \(control)")
                } else {
                    let name = NSStringFromSelector(action)
                    XCTAssertTrue(buttonIDs.contains(String(name.dropLast())),
                                  "\(conversion.page.identifier): no button node named after \(name)")
                }
            }
        }
    }

    func testStringsMatchTheXib() throws {
        try XCTSkipUnless(Locale.preferredLanguages.first?.hasPrefix("en") == true, "The XIB's strings are English")
        try withConversions { conversion, container, tabView in
            let nodes = conversion.page.init().define()
            // Each control's title and tooltip, so swapped titles fail too.
            for visit in nodes.bindingVisits {
                let node = visit.node
                let outletName = try XCTUnwrap(node.xibOutlet)
                let control = try XCTUnwrap(SettingsPanes.outlet(named: outletName, of: container))
                if case .checkbox(let title, _, _) = node.kind {
                    XCTAssertEqual(((control as? NSButton)?.title).map(Self.normalized), Self.normalized(title.string), outletName)
                }
                XCTAssertEqual(control.toolTip.map(Self.normalized), node.toolTip.map { Self.normalized($0.string) }, outletName)
                if case .popup(_, .fixed(let items), _, _) = node.kind, let popup = control as? NSPopUpButton {
                    // Each tag's title, so swapped item titles fail.
                    let declared = items.compactMap { item -> String? in
                        guard case .value(let title, .tag(let tag)) = item.kind else {
                            return nil
                        }
                        return "\(tag)=\(Self.normalized(title.string))"
                    }
                    XCTAssertEqual(popup.itemArray.map { "\($0.tag)=\(Self.normalized($0.title))" }, declared, outletName)
                }
            }
            let resources = [conversion.page.title] +
                SettingsPageValidation.localizedResources(in: nodes, context: FakeSettingsConditionContext())
            // Display names are only for search, not shown.
            var displayNames = Set<String>()
            nodes.walk { visit in
                if case .localized(let name)? = visit.node.displayName {
                    displayNames.insert(Self.normalized(String(localized: name)))
                }
            }
            let pageStrings = Set(resources.map { Self.normalized(String(localized: $0)) }).subtracting(displayNames)
            let xibStrings = Set(([conversion.tabLabel] + Self.strings(in: tabView)).map(Self.normalized))
            XCTAssertEqual(pageStrings.subtracting(xibStrings), Set(conversion.onlyInPage.map(Self.normalized)),
                           "\(conversion.page.identifier): not in the XIB")
            XCTAssertEqual(xibStrings.subtracting(pageStrings), Set(conversion.onlyInXib.map(Self.normalized)),
                           "\(conversion.page.identifier): not in the page")
        }
    }

    /// The classic window shows the XIB's strings, translated by the XIB's catalog, while the new
    /// window shows the page's, translated by Localizable.xcstrings. Every string in the tab must
    /// be translated in the XIB's catalog too, into every language, or the classic window shows it
    /// in English.
    func testXibStringsAreTranslated() throws {
        for conversion in conversions {
            let nodes = conversion.page.init().define()
            // The languages the page's own strings are translated into.
            let pageKeys = ([conversion.page.title] +
                SettingsPageValidation.localizedResources(in: nodes, context: FakeSettingsConditionContext())).map(\.key)
            let languages = try Self.languages(of: pageKeys)
            XCTAssertFalse(languages.isEmpty, "\(conversion.page.identifier): its strings aren't translated")
            let outlets = nodes.bindingVisits.compactMap(\.node.xibOutlet)
            XCTAssertFalse(outlets.isEmpty, "\(conversion.page.identifier) has no outlets")
            let xibURL = Self.repositoryRoot.appendingPathComponent(conversion.xib)
            let xib = try XMLDocument(contentsOf: xibURL)
            // A Swift class's name is qualified by its module; the XIB names it without.
            let containerClass = NSStringFromClass(conversion.container).components(separatedBy: ".").last ?? ""
            // The tab holding the first outlet that's in one (some may be in a popover), or the
            // container's view for a page that's all of it.
            var found: XMLElement?
            var labelID: String?
            if conversion.isWholeView {
                let view = try xib.nodes(
                    forXPath: "//*[@customClass=\(Self.xpathLiteral(containerClass))]/connections/outlet[@property='view']/@destination"
                ).first?.stringValue ?? "?"
                found = try xib.nodes(forXPath: "//*[@id=\(Self.xpathLiteral(view))]").first as? XMLElement
                // Its tab is elsewhere (the Profiles pane's tab view).
                labelID = try (xib.nodes(forXPath: "//tabViewItem[@label=\(Self.xpathLiteral(conversion.tabLabel))]").first as? XMLElement)?
                    .attribute(forName: "id")?.stringValue
            }
            for outlet in outlets where found == nil {
                let property = "[@property=\(Self.xpathLiteral("_" + outlet)) or @property=\(Self.xpathLiteral(outlet))]"
                guard let destination = try xib.nodes(
                    forXPath: "//*[@customClass=\(Self.xpathLiteral(containerClass))]/connections/outlet\(property)/@destination"
                ).first?.stringValue else {
                    continue
                }
                found = try xib.nodes(forXPath: "//tabViewItem[@label=\(Self.xpathLiteral(conversion.tabLabel))]" +
                                      "[.//*[@id=\(Self.xpathLiteral(destination))]]").first as? XMLElement
            }
            let tab = try XCTUnwrap(found, "No tab \(conversion.tabLabel) of \(containerClass) holds any of \(outlets)")
            let catalogURL = xibURL.deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("mul.lproj")
                .appendingPathComponent(xibURL.deletingPathExtension().lastPathComponent + ".xcstrings")
            let catalog = try Self.catalogStrings(catalogURL)
            let page = conversion.page.identifier

            // Strings in the XIB must have entries whose English is current: a changed XIB string
            // whose catalog wasn't updated keeps its old translations.
            let tabID = tab.attribute(forName: "id")?.stringValue ?? "?"
            let strings = [("\(labelID ?? tabID).label", conversion.tabLabel)] + (try Self.localizableStrings(in: tab))
            XCTAssertGreaterThan(strings.count, 1, "\(page): found no strings in the tab")
            for (key, english) in strings {
                XCTAssertEqual(Self.catalogValue(catalog, key, "en"), english, "\(page): \(key) is stale or missing")
            }

            // Every entry for an object in the tab (whatever kind of string it is) must be
            // translated.
            var ids: Set<String> = [tabID]
            for case let element as XMLElement in try tab.nodes(forXPath: ".//*[@id]") {
                ids.insert(element.attribute(forName: "id")?.stringValue ?? "?")
            }
            // Entries Xcode marks stale are no longer in the XIB.
            let keys = Set(strings.map(\.0)).union(catalog.keys.filter { key in
                (catalog[key] as? [String: Any])?["extractionState"] as? String != "stale" &&
                    (key.split(separator: ".", maxSplits: 1).first.map { ids.contains(String($0)) } ?? false)
            })
            for key in keys.sorted() {
                let missing = languages.filter { language in
                    Self.catalogState(catalog, key, language) != "translated" ||
                        (Self.catalogValue(catalog, key, language) ?? "").isEmpty
                }
                XCTAssertEqual(missing, [], "\(page): \(key) is untranslated")
            }
        }
    }

    func testPointerHooksRunWhenXibControlsChange() throws {
        try withConversions { conversion, container, _ in
            guard conversion.page == PointerGeneralPage.self else {
                return
            }
            try checkClick(container: container, outlet: "cmdSelection", key: "CommandSelection",
                           posts: [.pointerPrefsSemanticHistoryEnabledChanged])
            try checkClick(container: container, outlet: "threeFingerEmulatesMiddle", key: "ThreeFingerEmulates",
                           posts: [.refreshTerminal, .pointerPrefsChanged])
        }
    }

    /// The margins' fields and steppers in the classic window keep the page's range (0 to 100),
    /// agree with each other, and redraw terminals.
    func testPanesMarginsInTheClassicWindow() throws {
        try withConversions { conversion, container, _ in
            guard conversion.page == AppearancePanesPage.self else {
                return
            }
            let field = try XCTUnwrap(SettingsPanes.outlet(named: "sideMargins", of: container) as? NSTextField)
            let stepper = try XCTUnwrap(SettingsPanes.outlet(named: "sideMarginsStepper", of: container) as? NSStepper)
            let key = "TerminalMargin"
            let original = iTermPreferences.object(forKey: key)
            defer {
                iTermPreferences.setObject(original, forKey: key)
            }
            var refreshes = 0
            let token = NotificationCenter.default.addObserver(forName: .refreshTerminal, object: nil, queue: nil) { _ in
                refreshes += 1
            }
            defer {
                NotificationCenter.default.removeObserver(token)
            }
            field.stringValue = "12"
            container.settingChanged(field)
            XCTAssertEqual(iTermPreferences.integer(forKey: key), 12)
            XCTAssertEqual(stepper.integerValue, 12)
            XCTAssertEqual(refreshes, 1)

            // Over the range: the most there is, in the field too.
            field.stringValue = "150"
            container.settingChanged(field)
            XCTAssertEqual(iTermPreferences.integer(forKey: key), AppearancePanesPage.maximumMargin)
            XCTAssertEqual(field.integerValue, AppearancePanesPage.maximumMargin)
            XCTAssertEqual(stepper.integerValue, AppearancePanesPage.maximumMargin)

            stepper.integerValue = 7
            container.settingChanged(stepper)
            XCTAssertEqual(iTermPreferences.integer(forKey: key), 7)
            XCTAssertEqual(field.integerValue, 7)
        }
    }

    /// The Web page in the classic window edits the profile the Profiles pane has selected, and
    /// its slider is found by search by its display name.
    func testWebPageEditsTheSelectedProfileInTheClassicWindow() throws {
        try withConversions { conversion, container, _ in
            guard conversion.page == ProfilesWebPage.self else {
                return
            }
            let pane = try XCTUnwrap(container as? iTermProfilePreferencesBaseViewController)
            func profileValue(_ key: String) -> Any? {
                iTermProfilePreferences.object(forKey: key, inProfile: pane.delegate?.profilePreferencesCurrentProfile())
            }
            XCTAssertEqual(pane.delegate?.profilePreferencesCurrentProfileGuid(), SettingsTestPanel.profileGuid)
            let devNull = try XCTUnwrap(SettingsPanes.outlet(named: "devNullMode", of: container) as? NSButton)
            let before = (profileValue("Dev Null Mode") as? Bool) ?? false
            devNull.performClick(nil)
            XCTAssertEqual(profileValue("Dev Null Mode") as? Bool, !before)

            let slider = try XCTUnwrap(SettingsPanes.outlet(named: "browserPageZoom", of: container) as? NSSlider)
            XCTAssertNil(slider.toolTip, "The slider had another slider's tooltip")
            slider.doubleValue = 150
            container.settingChanged(slider)
            XCTAssertEqual((profileValue("Browser Zoom") as? NSNumber)?.doubleValue, 150)

            let names = container.searchableViewControllerDocuments().map(\.displayName)
            XCTAssertTrue(names.contains(String(localized: "Settings.Profiles.Web.PageZoom.DisplayName",
                                                defaultValue: "Browser page zoom",
                                                comment: "Name of the web page zoom setting in Settings search results")),
                          "\(names)")
        }
    }

    // MARK: - Helpers

    private func checkClick(container: NSViewController, outlet: String, key: String,
                            posts names: [Notification.Name]) throws {
        let button = try XCTUnwrap(SettingsPanes.outlet(named: outlet, of: container) as? NSButton)
        let original = iTermPreferences.object(forKey: key)
        defer {
            iTermPreferences.setObject(original, forKey: key)
        }
        var posted = [Notification.Name]()
        let tokens = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { _ in posted.append(name) }
        }
        defer {
            tokens.forEach { NotificationCenter.default.removeObserver($0) }
        }
        let before = iTermPreferences.bool(forKey: key)
        button.performClick(nil)
        XCTAssertEqual(iTermPreferences.bool(forKey: key), !before, "\(outlet) should change \(key)")
        XCTAssertEqual(posted, names, outlet)
    }

    private func withConversions(_ body: (Conversion, iTermPreferencesBaseViewController, NSView) throws -> Void) throws {
        let result = SettingsTestPanel.withPanel(profileModel: SettingsTestPanel.makeProfileModel()) { panel in
            Result<Void, Error> {
                let panes = try XCTUnwrap(SettingsPanes.panes(of: panel))
                for conversion in conversions {
                    let container = try XCTUnwrap(panes.settings.first { type(of: $0) == conversion.container },
                                                  "\(conversion.container) isn't loaded")
                    if conversion.isWholeView {
                        try body(conversion, container, container.view)
                        continue
                    }
                    let tabView = try XCTUnwrap(SettingsPanes.outlet(named: "tabView", of: container) as? NSTabView)
                    let item = try XCTUnwrap(tabView.tabViewItems.first { $0.label == conversion.tabLabel })
                    try body(conversion, container, try XCTUnwrap(item.view))
                }
            }
        }
        try result.get()
    }

    private static func catalogStrings(_ url: URL) throws -> [String: Any] {
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        return try XCTUnwrap(json?["strings"] as? [String: Any], url.path)
    }

    /// The languages other than English that any of `keys` is translated into in
    /// Localizable.xcstrings.
    private static func languages(of keys: [String]) throws -> [String] {
        let strings = try catalogStrings(repositoryRoot.appendingPathComponent("xcstrings/Localizable.xcstrings"))
        var languages = Set<String>()
        for key in keys {
            if let localizations = (strings[key] as? [String: Any])?["localizations"] as? [String: Any] {
                languages.formUnion(localizations.keys)
            }
        }
        languages.remove("en")
        return languages.sorted()
    }

    /// The catalog keys and English of the strings Xcode extracts from the elements under `root`.
    /// A string is an attribute, or a child `<string key="…">` element when it's long or has
    /// characters an attribute can't hold. Xcode doesn't extract a pop-up button cell's title
    /// (it's the selected item's), a menu's title, or a table's data cells, so neither does this.
    private static func localizableStrings(in root: XMLElement) throws -> [(key: String, english: String)] {
        let suffixes = ["title": "title", "toolTip": "ibShadowedToolTip",
                        "placeholderString": "placeholderString", "label": "label"]
        var result = [(key: String, english: String)]()
        for case let element as XMLElement in try root.nodes(forXPath: ".//*[@id]") {
            // A table's data cells, but not the column itself (its header is handled below).
            let inTable = try !element.nodes(forXPath: "ancestor::tableColumn").isEmpty
            if element.name == "menu" || inTable {
                continue
            }
            let skipped: Set<String> = element.name == "popUpButtonCell" ? ["title"] : []
            let id = element.attribute(forName: "id")?.stringValue ?? "?"
            for (name, suffix) in suffixes.sorted(by: { $0.key < $1.key }) where !skipped.contains(name) {
                if let value = element.attribute(forName: name)?.stringValue, !value.isEmpty {
                    result.append(("\(id).\(suffix)", value))
                }
            }
            for child in element.elements(forName: "string") {
                if let name = child.attribute(forName: "key")?.stringValue, !skipped.contains(name),
                   let suffix = suffixes[name], let value = child.stringValue, !value.isEmpty {
                    result.append(("\(id).\(suffix)", value))
                }
            }
            // Children without IDs of their own, named by this element's.
            for child in element.elements(forName: "accessibility") {
                if let value = child.attribute(forName: "description")?.stringValue, !value.isEmpty {
                    result.append(("\(id).ibExternalAccessibilityDescription", value))
                }
            }
            if element.name == "tableColumn" {
                for child in element.elements(forName: "tableHeaderCell") {
                    if let value = child.attribute(forName: "title")?.stringValue, !value.isEmpty {
                        result.append(("\(id).headerCell.title", value))
                    }
                }
            }
        }
        return result
    }

    private static func catalogUnit(_ catalog: [String: Any], _ key: String, _ language: String) -> [String: Any]? {
        let localizations = (catalog[key] as? [String: Any])?["localizations"] as? [String: Any]
        return (localizations?[language] as? [String: Any])?["stringUnit"] as? [String: Any]
    }

    private static func catalogValue(_ catalog: [String: Any], _ key: String, _ language: String) -> String? {
        catalogUnit(catalog, key, language)?["value"] as? String
    }

    private static func catalogState(_ catalog: [String: Any], _ key: String, _ language: String) -> String? {
        catalogUnit(catalog, key, language)?["state"] as? String
    }

    /// A string as an XPath literal, which can't escape quotes, so one with both kinds is joined
    /// with concat().
    private static func xpathLiteral(_ string: String) -> String {
        if !string.contains("'") {
            return "'\(string)'"
        }
        if !string.contains("\"") {
            return "\"\(string)\""
        }
        return "concat('" + string.replacingOccurrences(of: "'", with: "', \"'\", '") + "')"
    }

    /// Some XIB strings have straight apostrophes where the page has curly ones.
    private static func normalized(_ string: String) -> String {
        string.replacingOccurrences(of: "’", with: "'")
    }

    private static func buttonIdentifiers(in nodes: [SettingsNode]) -> [String] {
        var result = [String]()
        nodes.walk { visit in
            if case .button = visit.node.kind, let id = visit.node.identifier {
                result.append(id)
            }
        }
        return result
    }

    private static func controls(in view: NSView) -> [NSControl] {
        view.subviews.flatMap { subview -> [NSControl] in
            if let control = subview as? NSControl {
                return [control]
            }
            return controls(in: subview)
        }
    }

    /// Button titles, labels, popup items and tooltips.
    private static func strings(in view: NSView) -> [String] {
        controls(in: view).flatMap { control -> [String] in
            let toolTip = control.toolTip.map { [$0] } ?? []
            switch control {
            case let popup as NSPopUpButton:
                return popup.itemArray.map(\.title) + toolTip
            case let button as NSButton:
                return (button.title.isEmpty ? [] : [button.title]) + toolTip
            case let field as NSTextField where !field.isEditable:
                return [field.stringValue] + toolTip
            default:
                return toolTip
            }
        }
    }
}
