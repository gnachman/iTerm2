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
    }

    private let conversions = [
        Conversion(page: PointerGeneralPage.self, container: PointerPreferencesViewController.self, tabLabel: "General"),
    ]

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
            }
            let buttonIDs = Set(Self.buttonIdentifiers(in: nodes))
            for control in Self.controls(in: tabView) {
                guard let action = control.action else {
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
            let pageStrings = Set(resources.map { Self.normalized(String(localized: $0)) })
            let xibStrings = Set(([conversion.tabLabel] + Self.strings(in: tabView)).map(Self.normalized))
            XCTAssertEqual(pageStrings.subtracting(xibStrings), [], "\(conversion.page.identifier): not in the XIB")
            XCTAssertEqual(xibStrings.subtracting(pageStrings), [], "\(conversion.page.identifier): not in the page")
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
                    let tabView = try XCTUnwrap(SettingsPanes.outlet(named: "tabView", of: container) as? NSTabView)
                    let item = try XCTUnwrap(tabView.tabViewItems.first { $0.label == conversion.tabLabel })
                    try body(conversion, container, try XCTUnwrap(item.view))
                }
            }
        }
        try result.get()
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
