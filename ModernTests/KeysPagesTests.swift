//
//  KeysPagesTests.swift
//  ModernTests
//
//  The new Settings window's Keys › Navigation Shortcuts, Remap Modifiers and System pages.
//

import XCTest
@testable import iTerm2SharedARC

final class KeysPagesTests: XCTestCase {
    private func render(_ page: SettingsPage, _ context: FakeSettingsConditionContext) -> SettingsForm {
        XCTAssertEqual(page.define().validate(), [], "\(type(of: page))")
        let form = SettingsFormRenderer(context: context).render(page.define())
        form.refresh(in: context)
        return form
    }

    func testPagesValidate() {
        for page in [KeysNavigationShortcutsPage(), KeysRemapModifiersPage(), KeysSystemPage()] as [SettingsPage] {
            XCTAssertEqual(page.define().validate(), [], "\(type(of: page))")
        }
    }

    /// A modifier goes with one navigation shortcut at most: choosing one another uses takes it
    /// from that one.
    func testNavigationModifiersAreUnique() throws {
        let context = FakeSettingsConditionContext()
        let window = SettingReference(GlobalKey<Int>.switchWindowModifier)
        let tab = SettingReference(GlobalKey<Int>.switchTabModifier)
        context.values[window] = 4
        context.values[tab] = 5
        let form = render(KeysNavigationShortcutsPage(), context)
        let tabPopup = try XCTUnwrap(form.control(for: tab) as? NSPopUpButton)
        tabPopup.selectItem(withTag: 4)
        _ = tabPopup.target?.perform(tabPopup.action, with: tabPopup)
        XCTAssertEqual(context.values[tab] as? Int, 4)
        XCTAssertEqual(context.values[window] as? Int, 9, "The window shortcut gave up ⌘")
    }

    /// Reset to Defaults is for when something is remapped.
    func testResetIsEnabledOnlyWhenRemapped() throws {
        let context = FakeSettingsConditionContext()
        for (key, value) in [(GlobalKey<Int>.leftControl, 11), (.rightControl, 12), (.leftOption, 2), (.rightOption, 3),
                             (.leftCommand, 7), (.rightCommand, 8), (.functionKeyRemapping, 10)] {
            context.values[SettingReference(key)] = value
        }
        let form = render(KeysRemapModifiersPage(), context)
        let reset = try XCTUnwrap(form.control(forNodeIdentifier: "keys.remap.reset") as? NSButton)
        XCTAssertFalse(reset.isEnabled)
        context.values[SettingReference(GlobalKey<Int>.leftOption)] = 7
        form.refresh(in: context)
        XCTAssertTrue(reset.isEnabled)
    }

    /// A remapped key's title stands out, as in the classic window.
    func testRemappedKeyTitleIsHighlighted() throws {
        let context = FakeSettingsConditionContext()
        let leftControl = SettingReference(GlobalKey<Int>.leftControl)
        context.values[leftControl] = 11
        let form = SettingsFormRenderer(context: context).render(KeysRemapModifiersPage().define())
        form.refresh(in: context)
        let popup = try XCTUnwrap(form.control(for: leftControl))
        let title = try XCTUnwrap(popup.superview?.superview?.subviews.compactMap { $0 as? NSTextField }.first {
            $0.stringValue.hasPrefix("Remap left control")
        })
        XCTAssertEqual(title.textColor, .labelColor)
        context.values[leftControl] = 12
        form.refresh(in: context)
        XCTAssertEqual(title.textColor, NSColor.it_blue())
    }
}
