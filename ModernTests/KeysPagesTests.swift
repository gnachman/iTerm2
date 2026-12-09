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
        for page in [KeysNavigationShortcutsPage(), KeysRemapModifiersPage(), KeysSystemPage(),
                     KeysHotkeyPage()] as [SettingsPage] {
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

    /// Remapping follows whether anything is remapped both ways: Reset to Defaults stops it, so
    /// its event taps don't outlive the last remapping, and remapping a key starts it.
    func testRemappingFollowsTheSettings() throws {
        let remapper = FakeModifierRemapper()
        let saved = KeysRemapModifiersPage.remapper
        KeysRemapModifiersPage.remapper = remapper
        defer {
            KeysRemapModifiersPage.remapper = saved
        }
        let context = FakeSettingsConditionContext()
        let leftOption = SettingReference(GlobalKey<Int>.leftOption)
        context.values[leftOption] = 7
        let form = render(KeysRemapModifiersPage(), context)

        remapper.isRemappingModifiers = true
        remapper.isAnyModifierRemapped = false
        let reset = try XCTUnwrap(form.control(forNodeIdentifier: "keys.remap.reset") as? NSButton)
        XCTAssertTrue(reset.isEnabled)
        reset.performClick(nil)
        XCTAssertEqual(context.values[leftOption] as? Int, 2)
        XCTAssertFalse(remapper.isRemappingModifiers)

        remapper.isAnyModifierRemapped = true
        let popup = try XCTUnwrap(form.control(for: leftOption) as? NSPopUpButton)
        popup.selectItem(withTag: 7)
        _ = popup.target?.perform(popup.action, with: popup)
        XCTAssertTrue(remapper.isRemappingModifiers)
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

    /// Turning the hotkey on with none set gives it ⌥Space, and the recorder shows it.
    func testEnablingTheHotkeyGivesItOne() throws {
        let context = FakeSettingsConditionContext()
        let enabled = SettingReference(GlobalKey<Bool>.hotkey)
        let character = SettingReference(GlobalKey<Int>.hotkeyChar)
        context.values[enabled] = false
        context.values[character] = 0
        context.values[SettingReference(GlobalKey<Int>.hotkeyCode)] = 0
        context.values[SettingReference(GlobalKey<Int>.hotkeyModifiers)] = 0
        let form = SettingsFormRenderer(context: context).render(KeysHotkeyPage().define())
        form.refresh(in: context)
        let checkbox = try XCTUnwrap(form.control(for: enabled) as? NSButton)
        let recorder = try XCTUnwrap(form.control(forNodeIdentifier: "keys.hotkey.shortcut") as? HotkeyRecorderField)
        XCTAssertFalse(recorder.input.isEnabled)
        checkbox.performClick(nil)
        XCTAssertEqual(context.values[character] as? Int, 32)
        XCTAssertEqual(context.values[SettingReference(GlobalKey<Int>.hotkeyCode)] as? Int, kVK_Space)
        XCTAssertEqual(context.values[SettingReference(GlobalKey<Int>.hotkeyModifiers)] as? Int,
                       Int(NSEvent.ModifierFlags.option.rawValue))
        XCTAssertTrue(recorder.input.isEnabled)
        XCTAssertTrue(recorder.isAppHotkey)
        XCTAssertFalse(recorder.input.stringValue.isEmpty)
    }

    /// The warning that a profile uses the same shortcut shows only then.
    func testOverloadedShortcutWarning() throws {
        let context = FakeSettingsConditionContext()
        context.values[SettingReference(GlobalKey<Bool>.hotkey)] = true
        context.states = [KeysHotkeyPage.shortcutIsOverloaded]
        let form = SettingsFormRenderer(context: context).render(KeysHotkeyPage().define())
        form.refresh(in: context)
        let recorder = try XCTUnwrap(form.control(forNodeIdentifier: "keys.hotkey.shortcut"))
        var root: NSView = recorder
        while let parent = root.superview {
            root = parent
        }
        func labels(in view: NSView) -> [NSTextField] {
            ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap(labels(in:))
        }
        let warning = try XCTUnwrap(labels(in: root).first { $0.stringValue.contains("A profile also uses") })
        XCTAssertFalse(warning.isHiddenOrHasHiddenAncestor)
        context.states = []
        form.refresh(in: context)
        XCTAssertTrue(warning.isHiddenOrHasHiddenAncestor)
    }
}

/// Says whether anything is remapped as told, and notes whether remapping is on.
private final class FakeModifierRemapper: ModifierRemapping {
    var isAnyModifierRemapped = false
    var isRemappingModifiers = false
}
