//
//  ProfilesTextPageTests.swift
//  ModernTests
//
//  The new Settings window's Profiles › Text page, and what the window's renderer gained for it:
//  segmented controls, popovers, decimal number fields and values shown while disabled.
//

import XCTest
@testable import iTerm2SharedARC
import BetterFontPicker

final class ProfilesTextPageTests: XCTestCase {
    private let guid = "ProfilesTextPageTests"

    private func makeModel(_ values: [String: Any] = [:]) -> ProfileModel {
        let model = ProfileModel(name: "ProfilesTextPageTests")!
        var profile: [String: Any] = [KEY_GUID: guid, KEY_NAME: "Text", KEY_NORMAL_FONT: "Menlo-Regular 12"]
        profile.merge(values) { _, new in new }
        model.addBookmark(profile)
        model.setDefaultByGuid(guid)
        return model
    }

    private func show(_ model: ProfileModel, page: SettingsPage = ProfilesTextPage()) -> SettingsPageViewController {
        XCTAssertEqual(page.define().validate(), [])
        let controller = SettingsPageViewController(page: page, profileModel: model)
        controller.select(profileGuid: guid)
        _ = controller.view
        return controller
    }

    private func profile(_ model: ProfileModel) throws -> [AnyHashable: Any] {
        try XCTUnwrap(model.bookmark(withGuid: guid))
    }

    private func control<T>(_ controller: SettingsPageViewController, _ key: ProfileKey<T>) throws -> NSView {
        try XCTUnwrap(controller.form?.control(for: SettingReference(key)))
    }

    private func node(_ controller: SettingsPageViewController, _ id: String) throws -> NSView {
        try XCTUnwrap(controller.form?.control(forNodeIdentifier: id))
    }

    /// The cursor's shape is a segmented control; a shadow is only for the thin shapes.
    func testCursorShape() throws {
        let model = makeModel([KEY_CURSOR_TYPE: ITermCursorType.CURSOR_BOX.rawValue])
        let controller = show(model, page: ProfilesCursorPage())
        let shape = try XCTUnwrap(try control(controller, ProfileKey<Int>.cursorType) as? SettingsFormSegmentedControl)
        XCTAssertEqual(shape.segmentCount, 3)
        XCTAssertEqual(shape.tag(forSegment: shape.selectedSegment), ITermCursorType.CURSOR_BOX.rawValue)
        let shadow = try XCTUnwrap(try control(controller, ProfileKey<Bool>.cursorShadow) as? NSButton)
        XCTAssertFalse(shadow.isEnabled)
        shape.selectedSegment = 0
        shape.onAction?()
        XCTAssertEqual(try profile(model)[KEY_CURSOR_TYPE] as? Int, ITermCursorType.CURSOR_UNDERLINE.rawValue)
        XCTAssertTrue(shadow.isEnabled)
    }

    /// Unicode 9 widths are on unless the profile says version 8, and turning them off stores 8.
    func testUnicodeWidths() throws {
        let model = makeModel()
        let controller = show(model)
        let box = try XCTUnwrap(try node(controller, "text.unicode9") as? NSButton)
        XCTAssertEqual(box.state, .on)
        box.performClick(nil)
        XCTAssertEqual(try profile(model)[KEY_UNICODE_VERSION] as? Int, 8)
        box.performClick(nil)
        XCTAssertEqual(try profile(model)[KEY_UNICODE_VERSION] as? Int, 9)
    }

    /// The non-ASCII font's settings show only while the profile uses one.
    func testNonASCIIFontSettingsFollowTheirCheckbox() throws {
        let model = makeModel([KEY_USE_NONASCII_FONT: false])
        let controller = show(model)
        let picker = try node(controller, "text.nonASCIIFont")
        XCTAssertTrue(picker.isHiddenOrHasHiddenAncestor)
        (try control(controller, ProfileKey<Bool>.useNonASCIIFont) as? NSButton)?.performClick(nil)
        XCTAssertFalse(picker.isHiddenOrHasHiddenAncestor)
        XCTAssertFalse(try node(controller, "text.specialExceptions").isHiddenOrHasHiddenAncestor)
    }

    /// The font chooser shows the profile's font and stores a new one; the options button for a
    /// font's alternates is there only with ligatures on.
    func testFontChooser() throws {
        let model = makeModel()
        let controller = show(model)
        let picker = try XCTUnwrap(try node(controller, "text.font") as? ProfileFontPicker)
        XCTAssertEqual(picker.font?.pointSize, 12)
        XCTAssertFalse(picker.hasOptionsButton)
        let font = try XCTUnwrap(NSFont(name: "Menlo-Regular", size: 15))
        picker.fontPickerCompositeView(FontPickerCompositeView(frame: .zero), didSelectFont: font)
        XCTAssertEqual(try profile(model)[KEY_NORMAL_FONT] as? String, font.stringValue)
        let ligatures = try XCTUnwrap(try control(controller, ProfileKey<Bool>.asciiLigatures) as? NSButton)
        XCTAssertTrue(ligatures.isEnabled, "Menlo's ligatures are optional")
        ligatures.performClick(nil)
        XCTAssertTrue(picker.hasOptionsButton)
        ligatures.performClick(nil)
        XCTAssertFalse(picker.hasOptionsButton)
    }

    /// Choosing a profile whose font has options (a stylistic set, contextual alternates) after
    /// one without them shows the options, so changing the font doesn't lose them.
    func testFontOptionsSurviveChoosingAnotherProfile() throws {
        // A font that comes with macOS and has a stylistic set (19, selector 38), which Core Text
        // keeps only for a font that has it.
        let fontWithOptions = "EuphemiaUCAS 12 {\"featureSettings\":[{\"CTFeatureTypeIdentifier\":35,\"CTFeatureSelectorIdentifier\":38}]}"
        let model = makeModel([KEY_ASCII_LIGATURES: false])
        model.addBookmark([KEY_GUID: "withOptions", KEY_NAME: "With Options",
                           KEY_ASCII_LIGATURES: true, KEY_NORMAL_FONT: fontWithOptions])
        let controller = show(model)
        let picker = try XCTUnwrap(try node(controller, "text.font") as? ProfileFontPicker)
        XCTAssertFalse(picker.hasOptionsButton)
        controller.select(profileGuid: "withOptions")
        XCTAssertTrue(picker.hasOptionsButton)
        let settings = picker.font?.fontDescriptor.fontAttributes[.featureSettings] as? [[String: Any]]
        XCTAssertEqual(settings?.count, 1, "\(String(describing: picker.font?.stringValue))")
    }

    /// Spacing is a slider shown as a percentage and stored as a fraction, from 50% to 200%.
    func testSpacing() throws {
        let model = makeModel([KEY_HORIZONTAL_SPACING: 1.25])
        let controller = show(model)
        let slider = try XCTUnwrap(try control(controller, ProfileKey<Double>.horizontalSpacing) as? NSSlider)
        XCTAssertEqual(slider.minValue, 0.5)
        XCTAssertEqual(slider.maxValue, 2)
        let field = try XCTUnwrap(slider.superview?.subviews.compactMap { $0 as? SettingsFormTextField }.first)
        XCTAssertEqual(field.stringValue, "125")
        field.stringValue = "150"
        field.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        XCTAssertEqual((try profile(model)[KEY_HORIZONTAL_SPACING] as? NSNumber)?.doubleValue ?? 0, 1.5, accuracy: 0.001)
    }

    /// At the page's width, the font chooser has room for its options button (for a font's
    /// stylistic sets and contextual alternates) when ligatures are on.
    func testFontChooserFitsItsOptionsButton() throws {
        let model = makeModel([KEY_ASCII_LIGATURES: true, KEY_NORMAL_FONT: "Menlo-Regular 12"])
        let controller = show(model)
        controller.view.frame = NSRect(x: 0, y: 0, width: SettingsWindowController.profilePageWidth, height: 2000)
        controller.view.layoutSubtreeIfNeeded()
        let picker = try XCTUnwrap(try node(controller, "text.font") as? ProfileFontPicker)
        XCTAssertTrue(picker.hasOptionsButton)
        picker.layoutSubtreeIfNeeded()
        let contentEnd = picker.subviews.flatMap(\.subviews).map(\.frame.maxX).max() ?? 0
        XCTAssertLessThanOrEqual(contentEnd, picker.bounds.width + 0.5, "Everything fits in the chooser")
        let rowEnd = try XCTUnwrap(picker.superview).bounds.width
        XCTAssertLessThanOrEqual(picker.frame.maxX, rowEnd, "The chooser fits in its row")
    }

    /// Smooth blink's settings are in a popover, enabled only for a smoothly blinking cursor; its
    /// fields take decimal numbers, and a preset sets all six.
    func testSmoothBlinkPopover() throws {
        let model = makeModel([KEY_BLINKING_CURSOR: true, KEY_CURSOR_SMOOTH_BLINK: false])
        let controller = show(model, page: ProfilesCursorPage())
        let button = try XCTUnwrap(try node(controller, "text.smoothBlink") as? SettingsFormPopoverButton)
        XCTAssertFalse(button.isEnabled)
        (try control(controller, ProfileKey<Bool>.cursorSmoothBlink) as? NSButton)?.performClick(nil)
        XCTAssertTrue(button.isEnabled)

        let field = try XCTUnwrap(try control(controller, ProfileKey<Double>.cursorBlinkFadeInDuration) as? SettingsFormTextField)
        XCTAssertTrue(field.isDescendant(of: button.popoverContent), "In the popover")
        field.stringValue = "0.75"
        field.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        XCTAssertEqual((try profile(model)[KEY_CURSOR_BLINK_FADE_IN_DURATION] as? NSNumber)?.doubleValue, 0.75)
        field.stringValue = "abc"
        field.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        XCTAssertEqual((try profile(model)[KEY_CURSOR_BLINK_FADE_IN_DURATION] as? NSNumber)?.doubleValue, 0.75,
                       "Not a number isn't stored")

        // Shown, closed and shown again, its controls go with it.
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 600, height: 800),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = controller.view
        window.orderFront(nil)
        defer {
            window.orderOut(nil)
        }
        for _ in 0..<2 {
            button.performClick(nil)
            XCTAssertTrue(button.isShowingPopover)
            XCTAssertNotNil(field.window)
            button.performClick(nil)
            // Closing animates; wait for it to finish (the delegate hears it closed) rather than
            // for a set time.
            let closed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !button.hasPopover },
                                                   object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 10), .completed)
        }

        let presets = try XCTUnwrap(try node(controller, "text.blinkPresets") as? CursorBlinkPresetsButton)
        XCTAssertEqual(presets.itemTitle(at: 1), CursorBlinkPresetsButton.name(ofPreset: 0))
        let menu = try XCTUnwrap(presets.menu)
        let breathing = try XCTUnwrap(iTermCursorBlinkFadePreset.preset(withTag: 0))
        menu.performActionForItem(at: 1)
        let stored = try profile(model)
        XCTAssertEqual((stored[KEY_CURSOR_BLINK_FADE_IN_DURATION] as? NSNumber)?.doubleValue, breathing.fadeInDuration)
        XCTAssertEqual((stored[KEY_CURSOR_BLINK_HIDDEN_DWELL] as? NSNumber)?.doubleValue, breathing.hiddenDwell)
        presets.menuWillOpen(menu)
        XCTAssertEqual(menu.items[1].state, .on)
    }

    /// A search result in a popover opens the popover and highlights its row there.
    func testRevealingASettingInAPopoverOpensIt() throws {
        let model = makeModel([KEY_BLINKING_CURSOR: true, KEY_CURSOR_SMOOTH_BLINK: true])
        let controller = show(model, page: ProfilesCursorPage())
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 600, height: 800),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = controller.view
        window.orderFront(nil)
        defer {
            window.orderOut(nil)
        }
        let button = try XCTUnwrap(try node(controller, "text.smoothBlink") as? SettingsFormPopoverButton)
        XCTAssertFalse(button.isShowingPopover)
        controller.highlight(nodeIdentifier: SettingsBinding.setting(SettingReference(ProfileKey<Double>.cursorBlinkHiddenDwell)).identifier)
        XCTAssertTrue(button.isShowingPopover)
        let row = try XCTUnwrap(controller.highlightedRow)
        XCTAssertTrue(row.isDescendant(of: button.popoverContent))
        button.performClick(nil)
    }

    /// Cursor's “Cursor Color” link shows the cursor's color on Colors, highlighted.
    func testCursorColorLink() throws {
        let model = SettingsTestPanel.makeProfileModel()
        let controller = SettingsWindowController(tree: SettingsNavigation.tree, persistent: false, profileModel: model)
        defer {
            controller.close()
        }
        controller.select(identifierPath: ["profiles", ProfilesCursorPage.identifier])
        let page = try XCTUnwrap(controller.content.shown as? SettingsPageViewController)
        let link = try XCTUnwrap(page.form?.control(forNodeIdentifier: "cursor.colorLink") as? SettingsLink)
        link.performClick(nil)
        XCTAssertEqual(controller.selectedPlace?.identifier, ProfilesColorsPage.identifier)
        let colors = try XCTUnwrap(controller.content.shown as? SettingsPageViewController)
        let well = try XCTUnwrap(colors.form?.control(for: SettingReference(ProfileKey<[String: Any]>.cursorColor)))
        let row = try XCTUnwrap(colors.highlightedRow)
        XCTAssertTrue(well.isDescendant(of: row), "The cursor color is highlighted")
    }

    /// A decimal field keeps what's typed in range, and makes too big a number the largest.
    func testDecimalFieldClampsTooBigANumber() throws {
        let model = makeModel([KEY_BLINKING_CURSOR: true, KEY_CURSOR_SMOOTH_BLINK: true])
        let controller = show(model, page: ProfilesCursorPage())
        let field = try XCTUnwrap(try control(controller, ProfileKey<Double>.cursorBlinkVisibleDwell) as? SettingsFormTextField)
        field.stringValue = "75"
        field.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        XCTAssertEqual((try profile(model)[KEY_CURSOR_BLINK_VISIBLE_DWELL] as? NSNumber)?.doubleValue, 60)
        XCTAssertEqual(field.stringValue, "60")
    }

    /// A disabled control can show a value of its own instead of the stored one, which is kept.
    func testWhenDisabledShowsItsValue() throws {
        let context = FakeSettingsConditionContext()
        let setting = SettingReference(ProfileKey<Bool>.asciiLigatures)
        let gate = SettingReference(ProfileKey<Bool>.useNonASCIIFont)
        context.values[setting] = true
        context.values[gate] = false
        let nodes: [SettingsNode] = [
            .checkbox("Test", .asciiLigatures)
                .enabled(when: .setting(.useNonASCIIFont, .isOn))
                .whenDisabled(showValue: false),
        ]
        let form = SettingsFormRenderer(context: context).render(nodes)
        form.refresh(in: context)
        let box = try XCTUnwrap(form.control(for: setting) as? NSButton)
        XCTAssertFalse(box.isEnabled)
        XCTAssertEqual(box.state, .off)
        context.values[gate] = true
        form.refresh(in: context)
        XCTAssertEqual(box.state, .on)
        XCTAssertEqual(context.values[setting] as? Bool, true)
    }
}
