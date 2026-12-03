//
//  ProfilesColorsPageTests.swift
//  ModernTests
//
//  The new Settings window's Profiles › Colors page: its colors, light and dark variants, the
//  rules for what's enabled and shown, expression bindings, and color presets.
//

import XCTest
@testable import iTerm2SharedARC

final class ProfilesColorsPageTests: XCTestCase {
    private let guid = "ProfilesColorsPageTests"

    private static func color(_ red: Double, _ green: Double, _ blue: Double) -> [String: Any] {
        ["Color Space": "sRGB", "Red Component": red, "Green Component": green, "Blue Component": blue,
         "Alpha Component": 1.0]
    }
    private let red = color(1, 0, 0)
    private let green = color(0, 1, 0)
    private let blue = color(0, 0, 1)

    private func makeModel(_ values: [String: Any] = [:]) -> ProfileModel {
        let model = ProfileModel(name: "ProfilesColorsPageTests")!
        var profile: [String: Any] = [KEY_GUID: guid, KEY_NAME: "Colors"]
        profile.merge(values) { _, new in new }
        model.addBookmark(profile)
        model.setDefaultByGuid(guid)
        return model
    }

    private func show(_ model: ProfileModel) -> SettingsPageViewController {
        let nodes = ProfilesColorsPage().define()
        XCTAssertEqual(nodes.validate(), [])
        let controller = SettingsPageViewController(page: ProfilesColorsPage(), profileModel: model)
        controller.select(profileGuid: guid)
        controller.editedAppearance = .light
        _ = controller.view
        return controller
    }

    private func profile(_ model: ProfileModel) throws -> [AnyHashable: Any] {
        try XCTUnwrap(model.bookmark(withGuid: guid))
    }

    private func well(_ controller: SettingsPageViewController, _ key: ProfileKey<[String: Any]>) throws -> SettingsFormColorWell {
        try XCTUnwrap(controller.form?.control(for: SettingReference(key)) as? SettingsFormColorWell)
    }

    private func checkbox(_ controller: SettingsPageViewController, _ key: ProfileKey<Bool>) throws -> NSButton {
        try XCTUnwrap(controller.form?.control(for: SettingReference(key)) as? NSButton)
    }

    private func same(_ a: Any?, _ b: [String: Any]) -> Bool {
        guard let a = (a as? NSDictionary)?.colorValue(), let b = (b as NSDictionary).colorValue() else {
            return false
        }
        return a.isEqual(b)
    }

    private func choose(_ color: [String: Any], in well: SettingsFormColorWell) {
        well.color = (color as NSDictionary).colorValue()
        well.onAction?()
    }

    func testWellsShowAndStoreColors() throws {
        let model = makeModel([KEY_FOREGROUND_COLOR: red])
        let controller = show(model)
        let foreground = try well(controller, .foregroundColor)
        XCTAssertTrue(same(foreground.color.map { ($0 as NSColor).dictionaryValuePreservingColorSpace }, red))
        choose(blue, in: foreground)
        XCTAssertTrue(same(try profile(model)[KEY_FOREGROUND_COLOR], blue))
        XCTAssertTrue(try well(controller, .badgeColor).alphaAllowed)
        XCTAssertFalse(foreground.alphaAllowed)
    }

    /// With separate colors, the page shows and edits the variant for the mode chosen in Editing.
    func testEditingAModeShowsAndEditsItsColors() throws {
        let model = makeModel([KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE: true,
                               KEY_FOREGROUND_COLOR: green,
                               KEY_FOREGROUND_COLOR + COLORS_LIGHT_MODE_SUFFIX: red,
                               KEY_FOREGROUND_COLOR + COLORS_DARK_MODE_SUFFIX: blue])
        let controller = show(model)
        let foreground = try well(controller, .foregroundColor)
        XCTAssertTrue(same(foreground.color?.dictionaryValuePreservingColorSpace, red))
        controller.editedAppearance = .dark
        XCTAssertTrue(same(foreground.color?.dictionaryValuePreservingColorSpace, blue))
        choose(green, in: foreground)
        let stored = try profile(model)
        XCTAssertTrue(same(stored[KEY_FOREGROUND_COLOR + COLORS_DARK_MODE_SUFFIX], green))
        XCTAssertTrue(same(stored[KEY_FOREGROUND_COLOR + COLORS_LIGHT_MODE_SUFFIX], red))
        XCTAssertTrue(same(stored[KEY_FOREGROUND_COLOR], green), "The shared color is left alone")
        // The Editing menu chooses the mode.
        let editing = try XCTUnwrap(controller.form?.control(forNodeIdentifier: "colors.editedMode") as? NSPopUpButton)
        XCTAssertTrue(editing.isEnabled)
        XCTAssertEqual(editing.selectedTag(), 1)
    }

    /// Turning separate colors on gives both modes the shared colors; turning them off keeps the
    /// mode being edited.
    func testTurningSeparateColorsOnAndOff() throws {
        let model = makeModel([KEY_FOREGROUND_COLOR: red])
        let controller = show(model)
        let separate = try checkbox(controller, .useSeparateColorsForLightAndDarkMode)
        let editing = try XCTUnwrap(controller.form?.control(forNodeIdentifier: "colors.editedMode") as? NSPopUpButton)
        XCTAssertFalse(editing.isEnabled)
        separate.performClick(nil)
        var stored = try profile(model)
        XCTAssertEqual(stored[KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE] as? Bool, true)
        XCTAssertTrue(same(stored[KEY_FOREGROUND_COLOR + COLORS_LIGHT_MODE_SUFFIX], red))
        XCTAssertTrue(same(stored[KEY_FOREGROUND_COLOR + COLORS_DARK_MODE_SUFFIX], red))
        XCTAssertTrue(editing.isEnabled)

        controller.editedAppearance = .dark
        choose(blue, in: try well(controller, .foregroundColor))
        separate.performClick(nil)
        stored = try profile(model)
        XCTAssertEqual(stored[KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE] as? Bool, false)
        XCTAssertTrue(same(stored[KEY_FOREGROUND_COLOR], blue))
    }

    /// A color with a switch is enabled only while its switch is on, in the mode being edited.
    func testColorsFollowTheirSwitchesInEachMode() throws {
        let model = makeModel([KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE: true,
                               KEY_USE_TAB_COLOR + COLORS_LIGHT_MODE_SUFFIX: false,
                               KEY_USE_TAB_COLOR + COLORS_DARK_MODE_SUFFIX: true])
        let controller = show(model)
        let tab = try well(controller, .tabColor)
        XCTAssertFalse(tab.isEnabled)
        controller.editedAppearance = .dark
        XCTAssertTrue(tab.isEnabled)
        XCTAssertEqual(try checkbox(controller, .useTabColor).state, .on)
    }

    /// Context-aware cursor color chooses a box cursor's colors, so its wells are disabled then.
    func testCursorColorsWithContextAwareColor() throws {
        let model = makeModel([KEY_SMART_CURSOR_COLOR: true, KEY_CURSOR_TYPE: ITermCursorType.CURSOR_BOX.rawValue])
        var controller = show(model)
        XCTAssertFalse(try well(controller, .cursorColor).isEnabled)
        XCTAssertFalse(try well(controller, .cursorTextColor).isEnabled)
        let underline = makeModel([KEY_SMART_CURSOR_COLOR: true, KEY_CURSOR_TYPE: ITermCursorType.CURSOR_UNDERLINE.rawValue])
        controller = show(underline)
        XCTAssertTrue(try well(controller, .cursorColor).isEnabled)
    }

    /// A browser profile has only the light and dark mode settings and the tab and pane colors.
    func testBrowserProfilesShowOnlyWhatAppliesToThem() throws {
        let model = makeModel([KEY_CUSTOM_COMMAND: kProfilePreferenceCommandTypeBrowserValue])
        let controller = show(model)
        XCTAssertTrue(try well(controller, .foregroundColor).isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(try well(controller, .ansi0Color).isHiddenOrHasHiddenAncestor)
        XCTAssertFalse(try well(controller, .tabColor).isHiddenOrHasHiddenAncestor)
        XCTAssertFalse(try checkbox(controller, .useSeparateColorsForLightAndDarkMode).isHiddenOrHasHiddenAncestor)
    }

    /// An expression binding is stored under the color's stored name (its variant, with separate
    /// colors), and choosing a color drops a palette's binding of it.
    func testExpressionBindings() throws {
        let palette = iTermProfilePreferences.paletteBindingValue(withExpression: "i:1")
        let model = makeModel([KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE: true,
                               KEY_BINDINGS: [KEY_BACKGROUND_COLOR + COLORS_LIGHT_MODE_SUFFIX: palette]])
        let controller = show(model)
        let background = try well(controller, .backgroundColor)
        XCTAssertEqual(background.expression, "i:1")
        choose(red, in: background)
        XCTAssertNil((try profile(model)[KEY_BINDINGS] as? [String: Any])?[KEY_BACKGROUND_COLOR + COLORS_LIGHT_MODE_SUFFIX])

        let foreground = try well(controller, .foregroundColor)
        foreground.bindingDidChange?("user.fg")
        let bindings = try XCTUnwrap(try profile(model)[KEY_BINDINGS] as? [String: Any])
        XCTAssertEqual(bindings[KEY_FOREGROUND_COLOR + COLORS_LIGHT_MODE_SUFFIX] as? String, "user.fg")
        XCTAssertEqual(foreground.expression, "user.fg")
    }

    /// The presets menu lists the built-in presets, applies one, checks the one the colors match,
    /// and puts back the colors from before it opened when it closes without a choice.
    func testColorPresets() throws {
        let model = makeModel()
        let controller = show(model)
        let presets = try XCTUnwrap(controller.form?.control(forNodeIdentifier: "colors.presets") as? ColorPresetsButton)
        let name = "Tango Dark"
        XCTAssertTrue(presets.presetNames.contains(name))
        let menu = try XCTUnwrap(presets.menu)
        let index = try XCTUnwrap(menu.items.firstIndex { $0.identifier?.rawValue == name })
        menu.performActionForItem(at: index)
        let preset = try XCTUnwrap(iTermColorPresets.presetWithName(name))
        let presetForeground = try XCTUnwrap(preset[KEY_FOREGROUND_COLOR])
        XCTAssertTrue(same(try profile(model)[KEY_FOREGROUND_COLOR], presetForeground))

        presets.menuWillOpen(menu)
        XCTAssertEqual(menu.items[index].state, .on)
        // As when hovering previews another preset, then the menu closes.
        iTermProfilePreferences.setObject(red, forKey: KEY_FOREGROUND_COLOR, inProfile: try profile(model), model: model)
        presets.menuDidClose(menu)
        XCTAssertTrue(same(try profile(model)[KEY_FOREGROUND_COLOR], presetForeground))
    }
}
