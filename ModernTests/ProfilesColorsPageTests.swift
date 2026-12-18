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

    /// The HDR brightness sliders stop only at their tick marks, as the classic window's do:
    /// whole numbers for the cursor, halves for text.
    func testHDRBrightnessSlidersSnapToTicks() throws {
        let controller = show(makeModel())
        for (key, ticks) in [(ProfileKey<Double>.hdrCursorBrightness, 15), (.hdrTextBrightness, 30)] {
            let slider = try XCTUnwrap(controller.form?.control(for: SettingReference(key)) as? NSSlider, key.name)
            XCTAssertEqual(slider.numberOfTickMarks, ticks, key.name)
            XCTAssertTrue(slider.allowsTickMarkValuesOnly, key.name)
        }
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
        // The Editing control chooses the mode.
        let editing = try XCTUnwrap(controller.form?.control(forNodeIdentifier: "colors.editedMode") as? NSSegmentedControl)
        XCTAssertTrue(editing.isEnabled)
        XCTAssertEqual(editing.selectedSegment, 1)
    }

    /// Turning separate colors on gives both modes the shared colors; turning them off keeps the
    /// mode being edited.
    func testTurningSeparateColorsOnAndOff() throws {
        let model = makeModel([KEY_FOREGROUND_COLOR: red])
        let controller = show(model)
        let separate = try checkbox(controller, .useSeparateColorsForLightAndDarkMode)
        let editing = try XCTUnwrap(controller.form?.control(forNodeIdentifier: "colors.editedMode") as? NSSegmentedControl)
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
        XCTAssertEqual(tab.alphaValue, 0.5, "A disabled well looks disabled")
        controller.editedAppearance = .dark
        XCTAssertTrue(tab.isEnabled)
        XCTAssertEqual(tab.alphaValue, 1)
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
        let preset = try XCTUnwrap(iTermColorPresets.preset(withName: name))
        let presetForeground = try XCTUnwrap(preset[KEY_FOREGROUND_COLOR])
        XCTAssertTrue(same(try profile(model)[KEY_FOREGROUND_COLOR], presetForeground))

        presets.menuWillOpen(menu)
        XCTAssertEqual(menu.items[index].state, .on)
        // As when hovering previews another preset, then the menu closes.
        iTermProfilePreferences.setObject(red, forKey: KEY_FOREGROUND_COLOR, inProfile: try profile(model), model: model)
        presets.menuDidClose(menu)
        XCTAssertTrue(same(try profile(model)[KEY_FOREGROUND_COLOR], presetForeground))
    }

    /// Checkboxes can be bound to expressions too, per mode.
    func testCheckboxExpressionBindings() throws {
        let model = makeModel([KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE: true])
        let controller = show(model)
        controller.editedAppearance = .dark
        let useTab = try XCTUnwrap(try checkbox(controller, .useTabColor) as? SettingsFormCheckbox)
        useTab.bindingDidChange?("user.tab")
        let bindings = try XCTUnwrap(try profile(model)[KEY_BINDINGS] as? [String: Any])
        XCTAssertEqual(bindings[KEY_USE_TAB_COLOR + COLORS_DARK_MODE_SUFFIX] as? String, "user.tab")
        XCTAssertEqual(useTab.expression, "user.tab")
        controller.editedAppearance = .light
        XCTAssertNil(useTab.expression)
    }

    /// A preset with light and dark colors, chosen for a profile without separate colors, turns
    /// them on, and each mode keeps the profile's other settings (such as minimum contrast).
    func testPresetWithModesTurnsSeparateColorsOn() throws {
        let model = makeModel([KEY_MINIMUM_CONTRAST: 0.5])
        let controller = show(model)
        let presets = try XCTUnwrap(controller.form?.control(forNodeIdentifier: "colors.presets") as? ColorPresetsButton)
        let name = try XCTUnwrap(presets.presetNames.first { model.presetHasMultipleModes($0) })
        let menu = try XCTUnwrap(presets.menu)
        menu.performActionForItem(at: try XCTUnwrap(menu.items.firstIndex { $0.identifier?.rawValue == name }))
        let stored = try profile(model)
        XCTAssertEqual(stored[KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE] as? Bool, true)
        XCTAssertEqual((stored[KEY_MINIMUM_CONTRAST + COLORS_DARK_MODE_SUFFIX] as? NSNumber)?.doubleValue, 0.5)
        let preset = try XCTUnwrap(iTermColorPresets.preset(withName: name))
        XCTAssertTrue(same(stored[KEY_FOREGROUND_COLOR + COLORS_DARK_MODE_SUFFIX],
                           try XCTUnwrap(preset[KEY_FOREGROUND_COLOR + COLORS_DARK_MODE_SUFFIX])))
    }

    /// Closing the presets menu without choosing removes a color a preview added.
    func testClosingThePresetsMenuRemovesPreviewedColors() throws {
        let model = makeModel()
        let controller = show(model)
        let presets = try XCTUnwrap(controller.form?.control(forNodeIdentifier: "colors.presets") as? ColorPresetsButton)
        let menu = try XCTUnwrap(presets.menu)
        XCTAssertNil(try profile(model)[KEY_TAB_COLOR])
        presets.menuWillOpen(menu)
        iTermProfilePreferences.setObject(red, forKey: KEY_TAB_COLOR, inProfile: try profile(model), model: model)
        presets.menuDidClose(menu)
        XCTAssertNil(try profile(model)[KEY_TAB_COLOR])
    }

    /// A color well leads its row, with its title just after it (like a checkbox), and the ANSI
    /// rows' two wells lead together.
    func testWellsLeadTheirTitles() throws {
        let controller = show(makeModel())
        controller.view.frame = NSRect(x: 0, y: 0, width: 600, height: 2000)
        controller.view.layoutSubtreeIfNeeded()
        func title(beside view: NSView, _ text: String) throws -> NSTextField {
            var row: NSView? = view
            while let candidate = row, !(candidate is SettingsFormRowView) {
                row = candidate.superview
            }
            let found = row?.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == text }
            return try XCTUnwrap(found, "No title \(text)")
        }
        let foreground = try well(controller, .foregroundColor)
        let label = try title(beside: foreground, "Foreground")
        let wellFrame = foreground.convert(foreground.bounds, to: nil)
        let labelFrame = label.convert(label.bounds, to: nil)
        XCTAssertLessThan(wellFrame.maxX, labelFrame.minX)
        XCTAssertLessThan(labelFrame.minX - wellFrame.maxX, 12, "The title is just after the well")
        XCTAssertEqual(wellFrame.midY, labelFrame.midY, accuracy: 1, "Centered beside its title")

        let black = try well(controller, .ansi0Color).convert(NSRect(x: 0, y: 0, width: 44, height: 22), to: nil)
        let brightBlack = try well(controller, .ansi8Color).convert(NSRect(x: 0, y: 0, width: 44, height: 22), to: nil)
        XCTAssertEqual(brightBlack.minX - black.maxX, SettingsFormRenderer.colorWellSpacing, accuracy: 1)
        XCTAssertEqual(black.minX, wellFrame.minX, accuracy: 1)
    }

    /// Sliders start a fixed margin after the widest title in their group, as string fields do,
    /// and the ones in a group line up. They stretch, but no wider than 200 points.
    func testSlidersStretch() throws {
        let controller = show(makeModel())
        controller.view.frame = NSRect(x: 0, y: 0, width: 1200, height: 2000)
        controller.view.layoutSubtreeIfNeeded()
        func frame(_ key: ProfileKey<Double>) throws -> NSRect {
            let slider = try XCTUnwrap(controller.form?.control(for: SettingReference(key)))
            return slider.convert(slider.bounds, to: nil)
        }
        let faint = try frame(.faintTextAlpha)
        let contrast = try frame(.minimumContrast)
        XCTAssertEqual(faint.minX, contrast.minX, accuracy: 1)
        XCTAssertEqual(faint.width, contrast.width, accuracy: 1)
        XCTAssertEqual(faint.width, SettingsFormRenderer.maximumSliderWidth, accuracy: 0.5)
        // At its widest, it stays at the row's end, with its field and stepper after it.
        let slider = try XCTUnwrap(controller.form?.control(for: SettingReference(ProfileKey<Double>.faintTextAlpha)))
        let row = try XCTUnwrap(slider.superview?.superview)
        let rowFrame = row.convert(row.bounds, to: nil)
        XCTAssertGreaterThan(faint.minX, rowFrame.midX)
        XCTAssertLessThan(rowFrame.maxX - faint.maxX, 120, "Only its field and stepper follow it")
    }

    /// A color a checkbox turns on is in the checkbox's row, just after its title, and the hue
    /// chart is beside the ANSI colors.
    func testInlineWellsAndTheHueChart() throws {
        let controller = show(makeModel())
        controller.view.frame = NSRect(x: 0, y: 0, width: 600, height: 2000)
        controller.view.layoutSubtreeIfNeeded()
        let box = try checkbox(controller, .useTabColor)
        let tab = try well(controller, .tabColor)
        XCTAssertTrue(tab.superview === box.superview, "Same row")
        let title = try XCTUnwrap(box.superview?.subviews.compactMap { $0 as? SettingsFormCheckboxTitle }.first)
        let titleFrame = title.convert(title.bounds, to: nil)
        let tabFrame = tab.convert(tab.bounds, to: nil)
        XCTAssertGreaterThan(tabFrame.minX, titleFrame.maxX)
        XCTAssertLessThan(tabFrame.minX - titleFrame.maxX, 16)

        let hue = try XCTUnwrap(controller.form?.control(forNodeIdentifier: "colors.hueVisualization"))
        let hueFrame = hue.convert(hue.bounds, to: nil)
        let bright = try well(controller, .ansi8Color)
        let brightFrame = bright.convert(bright.bounds, to: nil)
        XCTAssertGreaterThan(hueFrame.minX, brightFrame.maxX + 50, "At the right of the grid")
        XCTAssertFalse(hue.isHiddenOrHasHiddenAncestor)
    }

    /// A click opens a well's picker, including a click posted by software with no click count
    /// (as VoiceOver-free automation and VM testing post), but not a double-click's second click.
    func testClicksOpenTheColorPicker() throws {
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 200, height: 100),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let well = SettingsFormColorWell(frame: NSRect(x: 20, y: 20, width: 44, height: 22),
                                         colorSpace: NSColorSpace.sRGB)
        well.isContinuous = true
        window.contentView?.addSubview(well)
        window.orderFront(nil)
        defer {
            window.orderOut(nil)
        }
        var opened = 0
        well.willOpenPopover = { opened += 1 }
        let target = try XCTUnwrap(well.hitTest(well.convert(NSPoint(x: 22, y: 11), to: well.superview)))
        func click(count: Int) {
            let location = well.convert(NSPoint(x: 22, y: 11), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                                               timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                               eventNumber: 0, clickCount: count, pressure: 1)!
                if type == .leftMouseDown {
                    target.mouseDown(with: event)
                } else {
                    target.mouseUp(with: event)
                }
            }
        }
        click(count: 2)
        XCTAssertEqual(opened, 0, "A double-click's second click doesn't open it")
        click(count: 0)
        XCTAssertEqual(opened, 1)
    }

    /// The 8-bit colors checkbox is under the ANSI grid and the chart beside it, as wide as the
    /// box, so its title isn't squeezed onto two lines.
    func testHarmonizeCheckboxSpansTheBox() throws {
        let context = FakeSettingsConditionContext()
        context.profileType = .terminal
        let form = SettingsFormRenderer(context: context).render(ProfilesColorsPage().define())
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: SettingsWindowController.profilePageWidth, height: 3000),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = form.view
        form.refresh(in: context)
        window.layoutIfNeeded()
        defer {
            window.close()
        }
        let box = try XCTUnwrap(form.control(for: SettingReference(ProfileKey<Bool>.harmonize256Colors)))
        let chart = try XCTUnwrap(form.control(forNodeIdentifier: "colors.hueVisualization"))
        let title = try XCTUnwrap(box.superview?.subviews.lazy.compactMap { $0 as? SettingsFormCheckboxTitle }.first { $0.checkbox === box })
        let lineHeight = try XCTUnwrap(title.font).boundingRectForFont.height
        XCTAssertLessThan(title.frame.height, lineHeight * 1.8, "One line")
        let titleFrame = title.convert(title.bounds, to: nil)
        let chartFrame = chart.convert(chart.bounds, to: nil)
        XCTAssertLessThanOrEqual(titleFrame.maxY, chartFrame.minY, "Below the chart")
        XCTAssertGreaterThan(box.superview!.convert(box.superview!.bounds, to: nil).maxX, chartFrame.minX, "Under the chart too")
    }
}
