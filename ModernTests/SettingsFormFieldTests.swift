//
//  SettingsFormFieldTests.swift
//  ModernTests
//
//  Popups and number fields in the new Settings window.
//

import Carbon
import XCTest
import UniformTypeIdentifiers
@testable import iTerm2SharedARC

final class SettingsFormFieldTests: XCTestCase {
    // MARK: - Popups

    /// Items may share a title (input sources often do) and are still all there to choose.
    func testPopupKeepsItemsThatShareATitle() {
        let popup = SettingsFormPopUpButton()
        popup.setItems([
            SettingsPopupItem(kind: .value(title: .verbatim("Hiragana"), value: .string("com.example.one"))),
            SettingsPopupItem(kind: .value(title: .verbatim("Hiragana"), value: .string("com.example.two"))),
            SettingsPopupItem(kind: .value(title: .verbatim("Romaji"), value: .string("com.example.three"))),
        ])
        XCTAssertEqual(popup.itemArray.compactMap { $0.representedObject as? String },
                       ["com.example.one", "com.example.two", "com.example.three"])
    }

    // MARK: - Number fields

    private let idlePeriod = SettingReference(ProfileKey<Double>.idlePeriod)
    private let transparency = SettingReference(ProfileKey<Double>.transparency)

    private func render(_ page: SettingsPage, _ context: FakeSettingsConditionContext) -> (NSWindow, SettingsForm) {
        let form = SettingsFormRenderer(context: context).render(page.define())
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 600, height: 800),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = form.view
        form.refresh(in: context)
        return (window, form)
    }

    private func type(_ text: String, in field: SettingsFormTextField) {
        field.stringValue = text
        field.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
    }

    /// Large and fractional numbers read as typed: no exponent, and nothing a field can't read.
    func testDecimalText() {
        XCTAssertEqual(SettingsFormRenderer.decimalText(2147483647), "2147483647")
        XCTAssertEqual(SettingsFormRenderer.decimalText(1234567), "1234567")
        XCTAssertEqual(SettingsFormRenderer.decimalText(0.5), "0.5")
        XCTAssertEqual(SettingsFormRenderer.decimalText(60), "60")
        for value in [2147483647.0, 1234567, 0.25, 1] {
            XCTAssertEqual(SettingsFormRenderer.sliderValue(in: SettingsFormRenderer.decimalText(value),
                                                            range: 0...Double(Int32.max), percentage: false),
                           value)
        }
    }

    /// The Other Modifiers rows' titles are bold while their keys are pressed, as in the classic
    /// window.
    /// With indicators on, a changed setting gets a bar the same distance before every kind of
    /// control: checkbox, slider and segmented control here.
    func testNonDefaultIndicatorSitsBeforeTheControl() throws {
        let wasOn = iTermPreferences.bool(forKey: kPreferenceKeyIndicateNonDefaultValues)
        iTermPreferences.setBool(true, forKey: kPreferenceKeyIndicateNonDefaultValues)
        defer { iTermPreferences.setBool(wasOn, forKey: kPreferenceKeyIndicateNonDefaultValues) }
        let blur = SettingReference(ProfileKey<Bool>.blur)
        let transparency = SettingReference(ProfileKey<Double>.transparency)
        let sourceMode = SettingReference(ProfileKey<Int>.backgroundImageSourceMode)
        let context = FakeSettingsConditionContext()
        context.values[blur] = true
        context.values[transparency] = 0.5
        context.values[sourceMode] = 1
        let (window, form) = render(ProfilesBackgroundPage(), context)
        defer { window.close() }
        form.view.layoutSubtreeIfNeeded()
        for setting in [blur, transparency, sourceMode] {
            let control = try XCTUnwrap(form.control(for: setting), setting.name)
            let bar = try XCTUnwrap(form.nonDefaultIndicator(for: control), setting.name)
            XCTAssertFalse(bar.isHidden, setting.name)
            let barFrame = form.view.convert(bar.frame, from: bar.superview)
            let controlFrame = form.view.convert(control.alignmentRect(forFrame: control.frame), from: control.superview)
            XCTAssertEqual(barFrame.width, 2, setting.name)
            XCTAssertEqual(controlFrame.minX - barFrame.maxX, 6, accuracy: 0.5, setting.name)
            XCTAssertEqual(barFrame.minY, controlFrame.minY, accuracy: 0.5, setting.name)
            XCTAssertEqual(barFrame.height, controlFrame.height, accuracy: 0.5, setting.name)
        }
        // Back at its default, the bar goes.
        context.values[blur] = nil
        form.refresh(in: context)
        let checkbox = try XCTUnwrap(form.control(for: blur))
        XCTAssertEqual(form.nonDefaultIndicator(for: checkbox)?.isHidden, true)
    }

    /// A new profile's settings count as defaults, as in the classic window: a new profile comes
    /// from DefaultBookmark.plist, which turns on some settings that are off in the defaults
    /// table (issue 11998). Numbers count as equal within a small epsilon.
    func testNonDefaultIndicatorUsesTheNewProfileDefaults() throws {
        let wasOn = iTermPreferences.bool(forKey: kPreferenceKeyIndicateNonDefaultValues)
        iTermPreferences.setBool(true, forKey: kPreferenceKeyIndicateNonDefaultValues)
        defer { iTermPreferences.setBool(wasOn, forKey: kPreferenceKeyIndicateNonDefaultValues) }
        let visualBell = SettingReference(ProfileKey<Bool>.visualBell)
        let context = FakeSettingsConditionContext()
        context.values[visualBell] = true
        let (window, form) = render(ProfilesTerminalPage(), context)
        defer { window.close() }
        let checkbox = try XCTUnwrap(form.control(for: visualBell))
        XCTAssertTrue(form.nonDefaultIndicator(for: checkbox)?.isHidden ?? true, "On, as in a new profile")
        context.values[visualBell] = false
        form.refresh(in: context)
        XCTAssertEqual(form.nonDefaultIndicator(for: checkbox)?.isHidden, false)

        let transparency = SettingReference(ProfileKey<Double>.transparency)
        let defaultTransparency = try XCTUnwrap(iTermProfilePreferences.defaultObject(forKey: transparency.name) as? Double)
        context.values[transparency] = defaultTransparency + 0.0001
        let (backgroundWindow, backgroundForm) = render(ProfilesBackgroundPage(), context)
        defer { backgroundWindow.close() }
        let slider = try XCTUnwrap(backgroundForm.control(for: transparency))
        XCTAssertTrue(backgroundForm.nonDefaultIndicator(for: slider)?.isHidden ?? true)
    }

    /// A new profile's directory is the home folder, which counts as the default.
    func testNonDefaultIndicatorTreatsTheHomeFolderAsTheDefaultDirectory() throws {
        let wasOn = iTermPreferences.bool(forKey: kPreferenceKeyIndicateNonDefaultValues)
        iTermPreferences.setBool(true, forKey: kPreferenceKeyIndicateNonDefaultValues)
        defer { iTermPreferences.setBool(wasOn, forKey: kPreferenceKeyIndicateNonDefaultValues) }
        let directory = SettingReference(ProfileKey<String>.workingDirectory)
        let context = FakeSettingsConditionContext()
        context.values[SettingReference(ProfileKey<String>.customDirectory)] = "Yes"
        context.values[directory] = NSHomeDirectory()
        let (window, form) = render(ProfilesGeneralPage(), context)
        defer { window.close() }
        let field = try XCTUnwrap(form.control(for: directory))
        XCTAssertTrue(form.nonDefaultIndicator(for: field)?.isHidden ?? true)
        context.values[directory] = "/tmp"
        form.refresh(in: context)
        XCTAssertEqual(form.nonDefaultIndicator(for: field)?.isHidden, false)
    }

    /// A custom profile icon can be any image NSImage opens, PDFs included, as in the classic
    /// window. PDF isn't a kind of public.image, so it has to be listed.
    func testProfileIconAcceptsPDFs() {
        func allowed(_ type: UTType) -> Bool {
            ProfileIconChooser.allowedContentTypes.contains { type.conforms(to: $0) }
        }
        XCTAssertTrue(allowed(.pdf))
        XCTAssertTrue(allowed(.png))
    }

    /// The directory is evaluated before the session is fully set up, so completion leaves out
    /// variables that aren't known yet, and user variables, as the classic field does.
    func testDirectoryCompletionLeavesOutVariablesNotYetKnown() {
        let excluded: Set<String> = [iTermVariableKeySessionTTY, iTermVariableKeySessionUsername,
                                     iTermVariableKeySessionHostname, iTermVariableKeySessionName,
                                     iTermVariableKeySessionJob, iTermVariableKeySessionProcessTitle,
                                     iTermVariableKeySessionPath, iTermVariableKeySessionJobPid]
        let everything = iTermVariableHistory.pathSource(for: .session)("")
        XCTAssertFalse(everything.isDisjoint(with: excluded), "Some of these are offered elsewhere")
        let offered = ProfilesGeneralPage.directoryPathSource("")
        XCTAssertTrue(offered.isDisjoint(with: excluded), "\(offered.intersection(excluded))")
        XCTAssertFalse(offered.contains { $0.hasPrefix("user.") })
    }

    /// A synthetic control shows the indicator when it shows something other than it would with
    /// every setting it reads at its default.
    func testNonDefaultIndicatorForSyntheticControls() throws {
        let wasOn = iTermPreferences.bool(forKey: kPreferenceKeyIndicateNonDefaultValues)
        iTermPreferences.setBool(true, forKey: kPreferenceKeyIndicateNonDefaultValues)
        defer { iTermPreferences.setBool(wasOn, forKey: kPreferenceKeyIndicateNonDefaultValues) }
        let context = FakeSettingsConditionContext()
        let (window, form) = render(ProfilesBackgroundPage(), context)
        defer { window.close() }
        let checkbox = try XCTUnwrap(form.control(forNodeIdentifier: "window.useBackgroundImage"))
        XCTAssertNil(form.nonDefaultIndicator(for: checkbox))
        context.values[SettingReference(ProfileKey<String>.backgroundImageLocation)] = "/tmp/image.png"
        form.refresh(in: context)
        XCTAssertEqual(form.nonDefaultIndicator(for: checkbox)?.isHidden, false)
    }

    /// The profile icon (a custom view) shows the indicator when it isn't the default kind.
    func testNonDefaultIndicatorForTheProfileIcon() throws {
        let wasOn = iTermPreferences.bool(forKey: kPreferenceKeyIndicateNonDefaultValues)
        iTermPreferences.setBool(true, forKey: kPreferenceKeyIndicateNonDefaultValues)
        defer { iTermPreferences.setBool(wasOn, forKey: kPreferenceKeyIndicateNonDefaultValues) }
        let icon = SettingReference(ProfileKey<Int>.icon)
        let context = FakeSettingsConditionContext()
        let (window, form) = render(ProfilesGeneralPage(), context)
        defer { window.close() }
        let chooser = try XCTUnwrap(form.control(forNodeIdentifier: "general.icon"))
        XCTAssertNil(form.nonDefaultIndicator(for: chooser))
        context.values[icon] = Int(iTermProfileIcon.automatic.rawValue)
        form.refresh(in: context)
        XCTAssertEqual(form.nonDefaultIndicator(for: chooser)?.isHidden, false)
    }

    /// The leader isn't a setting, so its row says it reads the leader's change notification;
    /// setting one shows the indicator, and the page refreshes when it changes.
    func testNonDefaultIndicatorForTheLeader() throws {
        let wasOn = iTermPreferences.bool(forKey: kPreferenceKeyIndicateNonDefaultValues)
        iTermPreferences.setBool(true, forKey: kPreferenceKeyIndicateNonDefaultValues)
        let leader = iTermKeyMappings.leader
        defer {
            iTermPreferences.setBool(wasOn, forKey: kPreferenceKeyIndicateNonDefaultValues)
            iTermKeyMappings.leader = leader
        }
        iTermKeyMappings.leader = nil
        let page = KeysKeyBindingsPage()
        XCTAssertEqual(page.define().validate(), [])
        let context = FakeSettingsConditionContext()
        let (window, form) = render(page, context)
        defer { window.close() }
        XCTAssertTrue(form.dependencies.notifications.contains(NSNotification.Name(iTermKeyMappingsLeaderDidChange)))
        let field = try XCTUnwrap(form.control(forNodeIdentifier: "keys.leader"))
        XCTAssertNil(form.nonDefaultIndicator(for: field))
        iTermKeyMappings.leader = iTermKeystroke(virtualKeyCode: 11, hasKeyCode: true, modifierFlags: .control,
                                                 character: 0x62, modifiedCharacter: 0x02)
        form.refresh(in: context)
        XCTAssertEqual(form.nonDefaultIndicator(for: field)?.isHidden, false)
    }

    /// A profile with no tags, stored as an empty list, has the default (a placeholder).
    func testNoTagsIsTheDefault() throws {
        let wasOn = iTermPreferences.bool(forKey: kPreferenceKeyIndicateNonDefaultValues)
        iTermPreferences.setBool(true, forKey: kPreferenceKeyIndicateNonDefaultValues)
        defer { iTermPreferences.setBool(wasOn, forKey: kPreferenceKeyIndicateNonDefaultValues) }
        let tags = SettingReference(ProfileKey<[Any]>.tags)
        let context = FakeSettingsConditionContext()
        context.values[tags] = [Any]()
        let (window, form) = render(ProfilesGeneralPage(), context)
        defer { window.close() }
        let field = try XCTUnwrap(form.control(for: tags))
        XCTAssertNil(form.nonDefaultIndicator(for: field))
        context.values[tags] = ["linux"]
        form.refresh(in: context)
        XCTAssertEqual(form.nonDefaultIndicator(for: field)?.isHidden, false)
    }

    func testModifierRowTitlesAreBoldWhileTheirKeysArePressed() throws {
        let (window, form) = render(ProfilesModifierKeysPage(), FakeSettingsConditionContext())
        defer { window.close() }
        let left = try XCTUnwrap(form.title(for: SettingReference(ProfileKey<Int>.leftControlKey)))
        let right = try XCTUnwrap(form.title(for: SettingReference(ProfileKey<Int>.rightControlKey)))
        func isBold(_ label: NSTextField) -> Bool {
            label.font.map { NSFontManager.shared.traits(of: $0).contains(.boldFontMask) } ?? false
        }
        func press(_ flags: NSEvent.ModifierFlags, keyCode: Int = kVK_Control) throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: flags,
                                                       timestamp: 0, windowNumber: 0, context: nil, characters: "",
                                                       charactersIgnoringModifiers: "", isARepeat: false,
                                                       keyCode: UInt16(keyCode)))
            iTermFlagsChangedNotification.notification(event: event).post()
        }
        try press([.control, .leftControl])
        XCTAssertTrue(isBold(left))
        XCTAssertFalse(isBold(right))
        try press([])
        XCTAssertFalse(isBold(left))
        // A key released in another app isn't seen: leaving iTerm2 makes the title regular.
        try press([.control, .leftControl])
        XCTAssertTrue(isBold(left))
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        XCTAssertFalse(isBold(left))
        try press([])

        // fn follows only fn's own events.
        let fn = try XCTUnwrap(form.title(for: SettingReference(ProfileKey<Int>.functionKey)))
        XCTAssertFalse(isBold(fn))
        try press([.function], keyCode: kVK_Function)
        XCTAssertTrue(isBold(fn))
        // Another key's event, with or without the function flag, doesn't say whether fn is pressed.
        try press([.function, .control, .leftControl])
        XCTAssertTrue(isBold(fn))
        try press([])
        XCTAssertTrue(isBold(fn))
        try press([], keyCode: kVK_Function)
        XCTAssertFalse(isBold(fn))
        // fn released in another app isn't seen: the title is regular after leaving and stays
        // so on returning, through other keys' events, until fn's next event.
        try press([.function], keyCode: kVK_Function)
        XCTAssertTrue(isBold(fn))
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        XCTAssertFalse(isBold(fn))
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        XCTAssertFalse(isBold(fn))
        try press([.control, .leftControl])
        XCTAssertFalse(isBold(fn))
        try press([], keyCode: kVK_Function)
        XCTAssertFalse(isBold(fn))
    }

    /// A text field's context menu offers to reset it to its default when it holds something
    /// else, as the classic window's does, and choosing that stores the default.
    func testContextMenuResetsToTheDefault() throws {
        let badge = SettingReference(ProfileKey<String>.badgeText)
        let context = FakeSettingsConditionContext()
        context.values[badge] = "foo"
        let (window, form) = render(ProfilesGeneralPage(), context)
        defer { window.close() }
        let field = try XCTUnwrap(form.control(for: badge) as? SettingsFormTextField)
        // The field editor asks its delegate (the field) by this selector.
        XCTAssertTrue(field.responds(to: NSSelectorFromString("textView:menu:forEvent:atIndex:")))
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [],
                                                     timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                     eventNumber: 0, clickCount: 1, pressure: 1))
        let menu = try XCTUnwrap(field.textView(NSTextView(), menu: NSMenu(), for: event, at: 0))
        let item = try XCTUnwrap(menu.items.first)
        XCTAssertEqual(item.title, "Reset to Empty Default")
        XCTAssertTrue(menu.items[1].isSeparatorItem)
        NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item)
        XCTAssertEqual(context.values[badge] as? String, "")
        XCTAssertEqual(field.stringValue, "")
        // At its default, there's nothing to reset.
        let again = try XCTUnwrap(field.textView(NSTextView(), menu: NSMenu(), for: event, at: 0))
        XCTAssertTrue(again.items.isEmpty)
    }

    /// The terminal type combo box offers “Reset to …” too, as the classic window's does.
    func testComboBoxContextMenuResetsToTheDefault() throws {
        let terminalType = SettingReference(ProfileKey<String>.terminalType)
        let defaultType = try XCTUnwrap(iTermProfilePreferences.defaultObject(forKey: terminalType.name) as? String)
        let context = FakeSettingsConditionContext()
        context.values[terminalType] = "vt100"
        let (window, form) = render(ProfilesTerminalPage(), context)
        defer { window.close() }
        let box = try XCTUnwrap(form.control(for: terminalType) as? SettingsFormComboBox)
        XCTAssertTrue(box.responds(to: NSSelectorFromString("textView:menu:forEvent:atIndex:")))
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [],
                                                     timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                     eventNumber: 0, clickCount: 1, pressure: 1))
        let menu = try XCTUnwrap(box.textView(NSTextView(), menu: NSMenu(), for: event, at: 0))
        let item = try XCTUnwrap(menu.items.first)
        XCTAssertEqual(item.title, "Reset to \(defaultType)")
        NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item)
        XCTAssertEqual(context.values[terminalType] as? String, defaultType)
    }

    /// The custom window and tab title fields complete variables and warn when a title uses a
    /// session's variables directly, as the classic window's do.
    func testCustomTitleFieldsCompleteAndWarn() throws {
        let context = FakeSettingsConditionContext()
        let page = ProfilesWindowPage()
        let (window, form) = render(page, context)
        defer { window.close() }
        for setting in [SettingReference(ProfileKey<String>.customWindowTitle), SettingReference(ProfileKey<String>.customTabTitle)] {
            let field = try XCTUnwrap(form.control(for: setting) as? NSTextField, setting.name)
            let delegate = try XCTUnwrap(field.delegate as? iTermFunctionCallTextFieldDelegate, setting.name)
            XCTAssertTrue(delegate.canWarnAboutContextMistake, setting.name)
            XCTAssertFalse(delegate.contextMistakeText?.isEmpty ?? true, setting.name)
        }
        withExtendedLifetime(page) {}
    }

    /// The log filename completes the variables a session has when its log starts, as the
    /// classic window's does.
    func testLogFilenameCompletesVariables() throws {
        let context = FakeSettingsConditionContext()
        let page = ProfilesLogsPage()
        let (window, form) = render(page, context)
        defer { window.close() }
        let field = try XCTUnwrap(form.control(for: SettingReference(ProfileKey<String>.logFilenameFormat)) as? NSTextField)
        XCTAssertNotNil(field.delegate as? iTermFunctionCallTextFieldDelegate)
        XCTAssertTrue(ProfilesLogsPage.logFilenameVariables.contains(iTermVariableKeySessionProfileName))
        XCTAssertTrue(ProfilesLogsPage.logFilenameVariables.contains("iterm2.pid"))
        withExtendedLifetime(page) {}
    }

    func testDecimalFieldShowsLargeNumbersWithoutAnExponent() throws {
        let context = FakeSettingsConditionContext()
        context.values[idlePeriod] = 1234567.0
        let (window, form) = render(ProfilesSessionPage(), context)
        defer { window.close() }
        let field = try XCTUnwrap(form.control(for: idlePeriod) as? SettingsFormTextField)
        XCTAssertEqual(field.stringValue, "1234567")
    }

    /// A refresh while the user is typing something not yet in range leaves it alone, unless the
    /// value changed elsewhere.
    func testDecimalFieldKeepsWhatIsBeingTyped() throws {
        let context = FakeSettingsConditionContext()
        context.values[idlePeriod] = 60.0
        // Enables the field.
        context.values[SettingReference(ProfileKey<Bool>.sendCodeWhenIdle)] = true
        let (window, form) = render(ProfilesSessionPage(), context)
        defer { window.close() }
        let field = try XCTUnwrap(form.control(for: idlePeriod) as? SettingsFormTextField)
        XCTAssertTrue(window.makeFirstResponder(field))
        XCTAssertTrue(field.isBeingEdited)
        type("", in: field)
        form.refresh(in: context)
        XCTAssertEqual(field.stringValue, "")
        type("90", in: field)
        XCTAssertEqual(context.values[idlePeriod] as? Double, 90)
        form.refresh(in: context)
        XCTAssertEqual(field.stringValue, "90")
        context.values[idlePeriod] = 120.0
        form.refresh(in: context)
        XCTAssertEqual(field.stringValue, "120")
    }

    func testSliderFieldKeepsWhatIsBeingTyped() throws {
        let context = FakeSettingsConditionContext()
        context.values[transparency] = 0.5
        let (window, form) = render(ProfilesBackgroundPage(), context)
        defer { window.close() }
        let slider = try XCTUnwrap(form.control(for: transparency))
        let field = try XCTUnwrap(slider.superview?.subviews.compactMap { $0 as? SettingsFormTextField }.first)
        XCTAssertEqual(field.stringValue, "50")
        XCTAssertTrue(window.makeFirstResponder(field))
        type("", in: field)
        form.refresh(in: context)
        XCTAssertEqual(field.stringValue, "")
        context.values[transparency] = 0.25
        form.refresh(in: context)
        XCTAssertEqual(field.stringValue, "25")
    }
}
