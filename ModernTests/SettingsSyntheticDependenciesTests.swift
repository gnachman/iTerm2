//
//  SettingsSyntheticDependenciesTests.swift
//  ModernTests
//
//  A synthetic binding's value comes from a closure, so a page knows to show it again after a
//  change elsewhere only if the node says what the closure reads (.reads). Otherwise the control
//  stays fresh only when some other node happens to depend on the same setting.
//

import XCTest
@testable import iTerm2SharedARC

/// Answers every question with nothing, and notes which settings were asked about.
private final class RecordingContext: SettingsNodeContext {
    var read = Set<SettingReference>()

    var window: NSWindow? { nil }
    func set(_ value: Any?, for setting: SettingReference) {}
    func value(of setting: SettingReference) -> Any? {
        read.insert(setting)
        return nil
    }
    func storedValue(of setting: SettingReference) -> Any? {
        read.insert(setting)
        return nil
    }
    func isTrue(_ state: SettingsStateID) -> Bool { false }
    var profileType: ProfileType? { nil }
    var isEditingCurrentSession: Bool { false }
    var isEditingTmuxSession: Bool { false }
}

final class SettingsSyntheticDependenciesTests: XCTestCase {
    /// Every global setting a synthetic binding reads is listed in its node's `.reads`. (Profile
    /// settings needn't be: a profile page reads everything again when its profile changes.)
    func testSyntheticBindingsDeclareTheGlobalSettingsTheyRead() {
        let pages = (SettingsNavigation.tree + SettingsNavigation.editSessionTree).flatMap(\.pages)
        var undeclared = [String]()
        var checked = 0
        for place in pages {
            place.page.init().define().walk { visit in
                guard case .synthetic(let id, let get, _) = visit.node.binding else {
                    return
                }
                checked += 1
                let context = RecordingContext()
                _ = get(context)
                let missing = context.read
                    .filter { $0.scope == .global }
                    .subtracting(visit.node.valueDependencies.settings)
                for setting in missing.sorted(by: { $0.name < $1.name }) {
                    undeclared.append("\(place.page.identifier) \(id): \(setting.name)")
                }
            }
        }
        XCTAssertGreaterThan(checked, 0)
        XCTAssertEqual(undeclared, [], "Add these to the node's .reads")
    }

    /// What a synthetic binding reads is among what its page watches.
    func testFormWatchesWhatASyntheticReads() {
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 600, height: 800),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer {
            window.close()
        }
        let controller = SettingsPageViewController(page: ClipboardPage())
        window.contentView = controller.view
        window.layoutIfNeeded()
        let dependencies = try? XCTUnwrap(controller.form?.dependencies)
        XCTAssertTrue(dependencies?.notifications.contains(PasteboardReporter.configurationDidChange) ?? false)
    }
}
