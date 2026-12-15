//
//  SettingsWindowTests.swift
//  ModernTests
//
//  The new Settings window: its navigation tree, the grouped-form renderer, the page host, and
//  the window's sidebar and placeholders.
//

import XCTest
@testable import iTerm2SharedARC

final class SettingsWindowTests: XCTestCase {
    // MARK: - Navigation

    func testNavigationTreeIsValid() {
        let tree = SettingsNavigation.tree
        XCTAssertEqual(SettingsPageValidation.problems(in: tree, context: FakeSettingsConditionContext()), [])
        let pagesInTree = Set(tree.flatMap(\.pages).map { $0.page.identifier })
        XCTAssertEqual(pagesInTree, Set((SettingsPageCatalog.all + SettingsPageCatalog.newWindowOnly).map { $0.identifier }),
                       "Every converted page should be in the new window, and only those")
    }

    /// A placeholder finds its tab in the classic window by a setting's key, through the classic
    /// window's search, so the key must be one the search knows.
    func testClassicLocationsUseSearchableKeys() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/SettingsSnapshots/_allSettings.json")
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        let settings = try XCTUnwrap(json?["settings"] as? [[String: Any]])
        let known = Set(settings.compactMap { $0["key"] as? String })
        for place in SettingsNavigation.tree.flatMap(\.allPlaces) {
            if case .classic(.setting(let key)) = place.content {
                XCTAssertTrue(known.contains(key), "\(place.identifier): \(key) isn't a searchable setting")
            }
        }
    }

    func testWithoutColon() {
        XCTAssertEqual(SettingsFormRenderer.withoutColon("Focus:"), "Focus")
        XCTAssertEqual(SettingsFormRenderer.withoutColon("Focus :"), "Focus")
        XCTAssertEqual(SettingsFormRenderer.withoutColon("Focus\u{00A0}:"), "Focus")
        XCTAssertEqual(SettingsFormRenderer.withoutColon("焦点："), "焦点")
        XCTAssertEqual(SettingsFormRenderer.withoutColon("Focus"), "Focus")
        XCTAssertEqual(SettingsFormRenderer.withoutColon("Time: 5"), "Time: 5")
    }

    /// The window behaves as the classic panel does: Escape closes it, it comes to the active
    /// Space, it doesn't take main from the terminal window, it stays open when iTerm2 isn't
    /// active, and it keeps the hotkey window open.
    func testWindowBehavesAsTheClassicPanel() throws {
        let controller = SettingsWindowController(tree: SettingsNavigation.tree, persistent: false)
        let window = try XCTUnwrap(controller.window)
        defer { window.close() }
        XCTAssertTrue(window is NSPanel)
        XCTAssertFalse(window.hidesOnDeactivate)
        XCTAssertFalse(window.canBecomeMain)
        XCTAssertTrue(window.collectionBehavior.contains(.moveToActiveSpace))
        // iTermHotKeyController asks by this selector.
        XCTAssertTrue(window.responds(to: NSSelectorFromString("autoHidesHotKeyWindow")))
        XCTAssertEqual((window as? SettingsWindow)?.autoHidesHotKeyWindow(), false)
        window.orderFront(nil)
        XCTAssertTrue(window.isVisible)
        // What Escape sends up the responder chain.
        window.cancelOperation(nil)
        XCTAssertFalse(window.isVisible)
    }

    /// Adding a profile shows its name on General, ready to be typed over, as the classic window
    /// does, whatever page was showing.
    func testAddingAProfileShowsItsName() throws {
        let model = SettingsTestPanel.makeProfileModel()
        let controller = SettingsWindowController(tree: SettingsNavigation.tree, persistent: false, profileModel: model)
        defer { controller.close() }
        controller.select(identifierPath: ["profiles", ProfilesColorsPage.identifier])
        let count = model.numberOfBookmarks()
        controller.content.profileList.press(.add)
        XCTAssertEqual(model.numberOfBookmarks(), count + 1)
        XCTAssertEqual(controller.selectedPlace?.identifier, ProfilesGeneralPage.identifier)
        let page = try XCTUnwrap(controller.content.shown as? SettingsPageViewController)
        let name = try XCTUnwrap(page.form?.control(for: SettingReference(ProfileKey<String>.name)) as? NSTextField)
        let responder = controller.window?.firstResponder
        XCTAssertTrue(responder === name || ((responder as? NSText)?.delegate as AnyObject?) === name)
    }

    /// Settings has the classic window's indicator of unsaved changes to settings loaded from a
    /// custom folder; Edit Session doesn't, as in the classic window.
    func testSettingsHasTheUnsavedSettingsIndicator() throws {
        try XCTSkipUnless(SettingsWindowController.allowsTitlebarAccessories && UserDefaultsUnsavedController.allowed)
        let settings = SettingsWindowController(tree: SettingsNavigation.tree, persistent: false)
        defer { settings.close() }
        let accessory = try XCTUnwrap(settings.unsavedSettingsAccessory)
        XCTAssertTrue(settings.window?.titlebarAccessoryViewControllers.contains(accessory) ?? false)
        let editSession = SettingsWindowController(tree: SettingsNavigation.editSessionTree, kind: .editSession,
                                                   persistent: false)
        defer { editSession.close() }
        XCTAssertNil(editSession.unsavedSettingsAccessory)
        XCTAssertFalse(editSession.window?.titlebarAccessoryViewControllers.contains { $0 is UserDefaultsUnsavedController } ?? true)
    }

    /// Configuring a status bar component (from a session's status bar) shows the profile's
    /// status bar settings in the new window and opens the status bar editor at that component,
    /// as the classic window did; with the status bar off, it only shows the settings.
    func testConfiguringAStatusBarComponentOpensTheEditor() throws {
        let model = SettingsTestPanel.makeProfileModel(values: [KEY_SHOW_STATUS_BAR: true])
        let guid = SettingsTestPanel.profileGuid
        let controller = SettingsWindowController(tree: SettingsNavigation.tree, persistent: false, profileModel: model)
        defer {
            controller.close()
        }
        var opened = [(String?, String?)]()
        controller.beginStatusBarConfiguration = { context, component in
            opened.append(((context as? PageContext)?.profileIdentifier, component))
        }
        controller.configureStatusBar(componentIdentifier: "com.iterm2.git", profileGuid: guid)
        XCTAssertEqual(controller.selectedPlace?.identifier, ProfilesUIElementsPage.identifier)
        XCTAssertEqual(opened.map(\.0), [guid])
        XCTAssertEqual(opened.map(\.1), ["com.iterm2.git"])

        let profile = try XCTUnwrap(model.bookmark(withGuid: guid))
        iTermProfilePreferences.setObject(false, forKey: KEY_SHOW_STATUS_BAR, inProfile: profile, model: model)
        controller.configureStatusBar(componentIdentifier: nil, profileGuid: guid)
        XCTAssertEqual(opened.count, 1, "No editor for a status bar that's off")
    }

    /// A session whose profile was deleted doesn't open the editor on whichever profile is
    /// chosen, which it would change.
    func testConfiguringTheStatusBarOfADeletedProfileOpensNoEditor() throws {
        let model = SettingsTestPanel.makeProfileModel(values: [KEY_SHOW_STATUS_BAR: true])
        let controller = SettingsWindowController(tree: SettingsNavigation.tree, persistent: false, profileModel: model)
        defer {
            controller.close()
        }
        var opened = 0
        controller.beginStatusBarConfiguration = { _, _ in
            opened += 1
        }
        controller.configureStatusBar(componentIdentifier: nil, profileGuid: SettingsTestPanel.profileGuid)
        XCTAssertEqual(opened, 1)
        controller.configureStatusBar(componentIdentifier: "com.iterm2.git", profileGuid: "deleted")
        XCTAssertEqual(opened, 1)
    }

    /// A sheet open in Settings is left alone: the page under it doesn't change and no editor
    /// opens behind it, as in the classic window.
    func testConfiguringTheStatusBarLeavesAnOpenSheetAlone() throws {
        let model = SettingsTestPanel.makeProfileModel(values: [KEY_SHOW_STATUS_BAR: true])
        let controller = SettingsWindowController(tree: SettingsNavigation.tree, persistent: false, profileModel: model)
        defer {
            controller.close()
        }
        var opened = 0
        controller.beginStatusBarConfiguration = { _, _ in
            opened += 1
        }
        let window = try XCTUnwrap(controller.window)
        controller.select(identifierPath: ["profiles", ProfilesGeneralPage.identifier])
        // A sheet attaches only to a window on screen.
        window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        window.orderBack(nil)
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                             styleMask: [.titled], backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        window.beginSheet(sheet)
        defer {
            window.endSheet(sheet)
        }
        XCTAssertNotNil(window.attachedSheet)
        controller.configureStatusBar(componentIdentifier: nil, profileGuid: SettingsTestPanel.profileGuid)
        XCTAssertEqual(opened, 0)
        XCTAssertEqual(controller.selectedPlace?.identifier, ProfilesGeneralPage.identifier)
    }

    /// The unsaved settings indicator lines up with the traffic lights, though this window's
    /// title bar is taller than the classic window's.
    func testUnsavedSettingsIndicatorIsCenteredOnTheWindowButtons() throws {
        try XCTSkipUnless(SettingsWindowController.allowsTitlebarAccessories && UserDefaultsUnsavedController.allowed)
        let settings = SettingsWindowController(tree: SettingsNavigation.tree, persistent: false)
        defer { settings.close() }
        let window = try XCTUnwrap(settings.window)
        let accessory = try XCTUnwrap(settings.unsavedSettingsAccessory)
        let close = try XCTUnwrap(window.standardWindowButton(.closeButton))
        window.layoutIfNeeded()
        close.superview?.layoutSubtreeIfNeeded()
        accessory.view.layoutSubtreeIfNeeded()
        let indicator = try XCTUnwrap(accessory.indicatorView)
        let indicatorFrame = indicator.convert(indicator.bounds, to: nil)
        let closeFrame = close.convert(close.bounds, to: nil)
        XCTAssertEqual(indicatorFrame.midY, closeFrame.midY, accuracy: 1)
        // It must still take clicks there.
        // The frame view has no superview, so it takes points in window coordinates.
        let frameView = try XCTUnwrap(window.contentView?.superview)
        let hit = frameView.hitTest(NSPoint(x: indicatorFrame.midX, y: indicatorFrame.midY))
        XCTAssertTrue(hit?.isDescendant(of: indicator) ?? false, "\(String(describing: hit))")
    }

    /// The title names a nonstandard defaults suite, as the classic window's does, and the
    /// window uses it.
    func testTitleNamesTheSuite() {
        XCTAssertEqual(SettingsWindowController.settingsTitle(suiteName: nil), "Settings")
        XCTAssertEqual(SettingsWindowController.settingsTitle(suiteName: ""), "Settings")
        XCTAssertEqual(SettingsWindowController.settingsTitle(suiteName: "iterm2-alt5"), "Settings: iterm2-alt5")
        let controller = SettingsWindowController(tree: SettingsNavigation.tree, persistent: false)
        defer { controller.window?.close() }
        XCTAssertEqual(controller.window?.title,
                       SettingsWindowController.settingsTitle(suiteName: iTermUserDefaults.customSuiteName()))
    }

    // MARK: - Renderer

    func testPointerPageRendersGroups() throws {
        let context = FakeSettingsConditionContext()
        let form = SettingsFormRenderer(context: context).render(PointerGeneralPage().define())
        form.refresh(in: context)
        let headers = Self.groupHeaders(in: form.view)
        XCTAssertEqual(headers, ["Clicks", "Focus", "Mouse Reporting"])
        XCTAssertEqual(Self.views(of: SettingsFormCheckbox.self, in: form.view).count, 9)
        let popup = try XCTUnwrap(form.control(for: SettingReference(GlobalKey<Int>.quickLookHoverMode)) as? NSPopUpButton)
        XCTAssertEqual(popup.itemArray.map(\.tag), [0, 1, 2])
        XCTAssertNotNil(form.control(forNodeIdentifier: "configureQuickLook") as? NSButton)
        // The row's label lost its colon.
        XCTAssertTrue(Self.labels(in: form.view).contains("Preview links on hover"))
        XCTAssertFalse(Self.labels(in: form.view).contains { $0.hasSuffix(":") })
    }

    /// Groups stand out from the window by their shade, as in System Settings, not by a border.
    func testGroupsAreShadedWithoutBorders() throws {
        let context = FakeSettingsConditionContext()
        let form = SettingsFormRenderer(context: context).render(PointerGeneralPage().define())
        let boxes = Self.views(of: NSBox.self, in: form.view).filter { $0.boxType == .custom }
        // Clicks, Focus, Mouse Reporting, and the untitled group of loose controls.
        XCTAssertEqual(boxes.count, 4)
        for box in boxes {
            XCTAssertEqual(box.borderColor, SettingsFormRenderer.groupBorderColor)
            XCTAssertEqual(box.fillColor, SettingsFormRenderer.groupFillColor)
        }
        // A border only with Increase Contrast. (NSAppearance(named:) can't make the
        // high-contrast appearances unless Increase Contrast is on, so this asks directly.)
        XCTAssertEqual(SettingsFormRenderer.groupBorderColor(increaseContrast: false), .clear)
        XCTAssertEqual(SettingsFormRenderer.groupBorderColor(increaseContrast: true), .separatorColor)
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let appearance = try XCTUnwrap(NSAppearance(named: name))
            var resolvedFill: NSColor?
            var resolvedWindow: NSColor?
            var resolvedBorder: NSColor?
            appearance.performAsCurrentDrawingAppearance {
                resolvedFill = SettingsFormRenderer.groupFillColor.usingColorSpace(.deviceRGB)
                resolvedWindow = NSColor.windowBackgroundColor.usingColorSpace(.deviceRGB)
                resolvedBorder = SettingsFormRenderer.groupBorderColor.usingColorSpace(.deviceRGB)
            }
            let fill = try XCTUnwrap(resolvedFill)
            let window = try XCTUnwrap(resolvedWindow)
            if !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
                XCTAssertEqual(try XCTUnwrap(resolvedBorder).alphaComponent, 0, "\(name.rawValue) shouldn't have a border")
            }
            // Composite the translucent fill over the window background. Both are gray, so
            // brightness stands in for each channel.
            let a = fill.alphaComponent
            let shaded = fill.brightnessComponent * a + window.brightnessComponent * (1 - a)
            if name == .darkAqua {
                XCTAssertGreaterThan(shaded, window.brightnessComponent + 0.02, "Groups should be lighter than the window in dark mode")
            } else {
                XCTAssertLessThan(shaded, window.brightnessComponent - 0.02, "Groups should be darker than the window in light mode")
            }
        }
    }

    func testCheckboxStoresValueAndRunsOnChange() throws {
        let context = FakeSettingsConditionContext()
        let setting = SettingReference(GlobalKey<Bool>.commandSelection)
        context.values[setting] = false
        let form = SettingsFormRenderer(context: context).render(PointerGeneralPage().define())
        form.refresh(in: context)
        let toggle = try XCTUnwrap(form.control(for: setting) as? NSButton)
        XCTAssertEqual(toggle.state, .off)
        var posted = 0
        let token = NotificationCenter.default.addObserver(forName: .pointerPrefsSemanticHistoryEnabledChanged,
                                                           object: nil, queue: nil) { _ in posted += 1 }
        defer {
            NotificationCenter.default.removeObserver(token)
        }
        toggle.performClick(nil)
        XCTAssertEqual(context.values[setting] as? Bool, true)
        XCTAssertEqual(posted, 1)
    }

    /// A checkbox leads its title, and clicking the title clicks the box unless it's disabled.
    func testClickingACheckboxTitleClicksIt() throws {
        let context = FakeSettingsConditionContext()
        let parent = SettingReference(GlobalKey<Bool>.focusFollowsMouse)
        let child = SettingReference(GlobalKey<Bool>.ffmIncludingSubviews)
        context.values[parent] = false
        context.values[child] = false
        let form = SettingsFormRenderer(context: context).render(PointerGeneralPage().define())
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = form.view
        form.view.layoutSubtreeIfNeeded()
        form.refresh(in: context)
        let titles = Self.views(of: SettingsFormCheckboxTitle.self, in: form.view)
        let parentBox = try XCTUnwrap(form.control(for: parent) as? NSButton)
        let parentTitle = try XCTUnwrap(titles.first { $0.checkbox === parentBox })
        XCTAssertEqual(parentBox.title, "")
        XCTAssertEqual(parentBox.accessibilityLabel(), parentTitle.stringValue)
        XCTAssertFalse(parentTitle.isAccessibilityElement())

        func mouse(_ type: NSEvent.EventType, at view: NSView, inside: Bool = true) throws -> NSEvent {
            let center = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
            let point = inside ? center : NSPoint(x: -100, y: -100)
            return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                                    timestamp: 0, windowNumber: window.windowNumber,
                                                    context: nil, eventNumber: 0, clickCount: 1,
                                                    pressure: 1))
        }
        func click(_ title: SettingsFormCheckboxTitle, releasedInside: Bool = true) throws {
            title.mouseDown(with: try mouse(.leftMouseDown, at: title))
            title.mouseDragged(with: try mouse(.leftMouseDragged, at: title, inside: releasedInside))
            title.mouseUp(with: try mouse(.leftMouseUp, at: title, inside: releasedInside))
        }

        // Dragging off before letting go cancels.
        try click(parentTitle, releasedInside: false)
        XCTAssertEqual(context.values[parent] as? Bool, false)
        XCTAssertEqual(parentBox.state, .off)

        // Disabled while its parent is off.
        let childBox = try XCTUnwrap(form.control(for: child) as? NSButton)
        let childTitle = try XCTUnwrap(titles.first { $0.checkbox === childBox })
        try click(childTitle)
        XCTAssertEqual(context.values[child] as? Bool, false)

        try click(parentTitle)
        XCTAssertEqual(context.values[parent] as? Bool, true)
        XCTAssertEqual(parentBox.state, .on)
        form.refresh(in: context)
        try click(childTitle)
        XCTAssertEqual(context.values[child] as? Bool, true)
    }

    // MARK: Number fields

    func testIntegerParsing() {
        let range = 0...100
        func parse(_ text: String) -> [String] {
            let result = SettingsFormRenderer.integer(in: text, range: range)
            return ["\(result.value)", result.rewrite ? "rewrite" : "keep"]
        }
        XCTAssertEqual(parse("12"), ["12", "keep"])
        XCTAssertEqual(parse(""), ["0", "keep"])
        XCTAssertEqual(parse("007"), ["7", "keep"])
        XCTAssertEqual(parse("150"), ["100", "rewrite"])
        XCTAssertEqual(parse("1a2"), ["12", "rewrite"])
        XCTAssertEqual(parse("-5"), ["5", "rewrite"])
        XCTAssertEqual(parse("99999999999999999999999"), ["100", "rewrite"])
        // Under the range: stored clamped, left as typed (it may become 15).
        let small = SettingsFormRenderer.integer(in: "1", range: 10...100)
        XCTAssertEqual(small.value, 10)
        XCTAssertFalse(small.rewrite)
    }

    private func panesForm(margin: Int = 5) -> (SettingsForm, FakeSettingsConditionContext, SettingsFormTextField, NSStepper) {
        let context = FakeSettingsConditionContext()
        context.values[SettingReference(GlobalKey<Int>.terminalMargin)] = margin
        context.values[SettingReference(GlobalKey<Int>.terminalVMargin)] = 2
        let form = SettingsFormRenderer(context: context).render(AppearancePanesPage().define())
        form.refresh(in: context)
        let field = form.control(for: SettingReference(GlobalKey<Int>.terminalMargin)) as! SettingsFormTextField
        let stepper = field.superview!.subviews.compactMap { $0 as? NSStepper }.first!
        return (form, context, field, stepper)
    }

    private func type(_ text: String, in field: SettingsFormTextField) {
        field.stringValue = text
        field.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
    }

    func testNumberFieldShowsAndStoresAsItsTyped() throws {
        let (form, context, field, stepper) = panesForm(margin: 5)
        // The form owns what the controls do.
        defer { withExtendedLifetime(form) {} }
        let setting = SettingReference(GlobalKey<Int>.terminalMargin)
        XCTAssertEqual(field.stringValue, "5")
        XCTAssertEqual(stepper.integerValue, 5)
        XCTAssertEqual(stepper.minValue, 0)
        XCTAssertEqual(stepper.maxValue, Double(AppearancePanesPage.maximumMargin))

        var refreshes = 0
        let token = NotificationCenter.default.addObserver(forName: .refreshTerminal, object: nil, queue: nil) { _ in
            refreshes += 1
        }
        defer {
            NotificationCenter.default.removeObserver(token)
        }
        type("12", in: field)
        XCTAssertEqual(context.values[setting] as? Int, 12)
        XCTAssertEqual(stepper.integerValue, 12)
        XCTAssertEqual(refreshes, 1)

        // Out of range or not a number: what's stored is shown.
        type("150", in: field)
        XCTAssertEqual(context.values[setting] as? Int, AppearancePanesPage.maximumMargin)
        XCTAssertEqual(field.stringValue, "\(AppearancePanesPage.maximumMargin)")
        type("3x", in: field)
        XCTAssertEqual(context.values[setting] as? Int, 3)
        XCTAssertEqual(field.stringValue, "3")

        // Empty stores 0 but stays empty while being edited.
        type("", in: field)
        XCTAssertEqual(context.values[setting] as? Int, 0)
    }

    func testStepperStoresAndUpdatesTheField() throws {
        let (form, context, field, stepper) = panesForm(margin: 5)
        // The form owns what the controls do.
        defer { withExtendedLifetime(form) {} }
        stepper.integerValue = 6
        stepper.sendAction(stepper.action, to: stepper.target)
        XCTAssertEqual(context.values[SettingReference(GlobalKey<Int>.terminalMargin)] as? Int, 6)
        XCTAssertEqual(field.stringValue, "6")
    }

    /// A value stored before the range existed is shown as it is until it's edited.
    func testNumberFieldShowsAStoredValueOutOfRange() {
        let (form, _, field, stepper) = panesForm(margin: 150)
        defer { withExtendedLifetime(form) {} }
        XCTAssertEqual(field.stringValue, "150")
        XCTAssertEqual(stepper.integerValue, AppearancePanesPage.maximumMargin)
    }

    /// While the user types, a refresh doesn't replace what they typed with the same number (which
    /// would move the insertion point), but a change made elsewhere does show.
    func testNumberFieldBeingEditedKeepsItsText() throws {
        let (form, context, field, _) = panesForm(margin: 5)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 500),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = form.view
        XCTAssertTrue(window.makeFirstResponder(field))
        XCTAssertTrue(field.isBeingEdited)
        field.currentEditor()?.string = "05"
        form.refresh(in: context)
        XCTAssertEqual(field.currentEditor()?.string, "05", "Refreshing replaced the same number")
        context.values[SettingReference(GlobalKey<Int>.terminalMargin)] = 9
        form.refresh(in: context)
        XCTAssertEqual(field.stringValue, "9")
    }

    /// When editing ends the field shows the number stored, written plainly.
    func testNumberFieldShowsTheStoredNumberWhenEditingEnds() throws {
        let (form, context, field, _) = panesForm(margin: 5)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 500),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = form.view
        for (typed, shown) in [("", "0"), ("007", "7")] {
            XCTAssertTrue(window.makeFirstResponder(field))
            let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
            editor.selectAll(nil)
            editor.insertText(typed, replacementRange: editor.selectedRange())
            if typed.isEmpty {
                editor.deleteBackward(nil)
            }
            XCTAssertEqual(field.stringValue, typed)
            XCTAssertTrue(window.makeFirstResponder(nil))
            XCTAssertEqual(field.stringValue, shown, "after typing “\(typed)”")
            XCTAssertEqual(context.values[SettingReference(GlobalKey<Int>.terminalMargin)] as? Int, Int(shown))
        }
    }

    func testNumberFieldAndStepperAreNamedAndDimTogether() throws {
        let (form, context, field, stepper) = panesForm()
        XCTAssertEqual(field.accessibilityLabel(), "Side margins")
        XCTAssertEqual(stepper.accessibilityLabel(), "Side margins")
        // The even-if-one-pane checkbox depends on per-pane title bars.
        context.values[SettingReference(GlobalKey<Bool>.showPaneTitles)] = false
        form.refresh(in: context)
        let refinement = try XCTUnwrap(form.control(for: SettingReference(GlobalKey<Bool>.showPaneTitlesEvenIfOnlyOnePane)) as? NSButton)
        XCTAssertFalse(refinement.isEnabled)
        XCTAssertTrue(field.isEnabled && stepper.isEnabled)
    }

    func testRefinementIsEnabledOnlyWhenItsParentIsOn() throws {
        let context = FakeSettingsConditionContext()
        let parent = SettingReference(GlobalKey<Bool>.focusFollowsMouse)
        let child = SettingReference(GlobalKey<Bool>.ffmIncludingSubviews)
        context.values[parent] = false
        let form = SettingsFormRenderer(context: context).render(PointerGeneralPage().define())
        form.refresh(in: context)
        let childCheckbox = try XCTUnwrap(form.control(for: child) as? NSButton)
        XCTAssertFalse(childCheckbox.isEnabled)
        try XCTUnwrap(form.control(for: parent) as? NSButton).performClick(nil)
        // The page host refreshes the form when a setting changes; the fake context doesn't.
        form.refresh(in: context)
        XCTAssertTrue(childCheckbox.isEnabled)
    }

    func testPopupShowsAndStoresTags() throws {
        let context = FakeSettingsConditionContext()
        let setting = SettingReference(GlobalKey<Int>.quickLookHoverMode)
        context.values[setting] = 2
        let form = SettingsFormRenderer(context: context).render(PointerGeneralPage().define())
        form.refresh(in: context)
        let popup = try XCTUnwrap(form.control(for: setting) as? NSPopUpButton)
        XCTAssertEqual(popup.selectedItem?.tag, 2)
        popup.selectItem(withTag: 1)
        popup.sendAction(popup.action, to: popup.target)
        XCTAssertEqual(context.values[setting] as? Int, 1)
        // A value not in the menu selects nothing rather than a wrong item.
        context.values[setting] = 7
        form.refresh(in: context)
        XCTAssertNil(popup.selectedItem)
    }

    func testSamplePage() throws {
        let page = SampleSettingsPage()
        let context = FakeSettingsConditionContext()
        let gate = SettingReference(GlobalKey<Bool>.focusFollowsMouse)
        let inverted = SettingReference(GlobalKey<Bool>.commandSelection)
        let string = SettingReference(GlobalKey<String>.menuBarItemString)
        context.values[gate] = true
        context.values[inverted] = true
        context.values[string] = "b"
        let form = SettingsFormRenderer(context: context).render(page.define())
        form.refresh(in: context)

        // Inverted checkboxes show and store the opposite.
        let invertedCheckbox = try XCTUnwrap(form.control(for: inverted) as? NSButton)
        XCTAssertEqual(invertedCheckbox.state, .off)
        invertedCheckbox.performClick(nil)
        XCTAssertEqual(context.values[inverted] as? Bool, false)

        // Synthetic bindings read and write through their closures.
        let synthetic = try XCTUnwrap(form.control(forNodeIdentifier: "sample.synthetic") as? NSButton)
        XCTAssertEqual(synthetic.state, .off)
        synthetic.performClick(nil)
        XCTAssertEqual(page.syntheticValue, true)

        // String popups store the item's string.
        let popup = try XCTUnwrap(form.control(for: string) as? NSPopUpButton)
        XCTAssertEqual(popup.titleOfSelectedItem, "Bee")
        popup.selectItem(at: 0)
        popup.sendAction(popup.action, to: popup.target)
        XCTAssertEqual(context.values[string] as? String, "a")

        // willChange can refuse a change, and the control goes back.
        page.allowChange = false
        popup.selectItem(at: 1)
        popup.sendAction(popup.action, to: popup.target)
        XCTAssertEqual(context.values[string] as? String, "a")
        XCTAssertEqual(popup.titleOfSelectedItem, "Ay")

        // Buttons run their actions with the context.
        let button = try XCTUnwrap(form.control(forNodeIdentifier: "sample.button") as? NSButton)
        button.performClick(nil)
        XCTAssertTrue(page.buttonContext === context)

        // Visibility: the gated group disappears entirely when its only rows are hidden.
        let gated = try XCTUnwrap(form.items.first { $0.visit.node.identifier == "sample.gatedLabel" })
        XCTAssertTrue(gated.isVisible)
        XCTAssertTrue(Self.groupHeaders(in: form.view).contains("Gated"))
        context.values[gate] = false
        form.refresh(in: context)
        XCTAssertFalse(gated.isVisible)
        XCTAssertFalse(Self.groupHeaders(in: form.view).contains("Gated"))
        // keepsSpaceWhenHidden hides the control (so it takes no clicks) but keeps its row.
        let kept = try XCTUnwrap(form.items.first { $0.visit.node.identifier == "sample.keptButton" })
        XCTAssertFalse(kept.isVisible)
        XCTAssertTrue(kept.control.isHiddenOrHasHiddenAncestor)
        let keptRow = try XCTUnwrap(kept.control.superview?.superview as? SettingsFormRowView)
        XCTAssertFalse(keptRow.isHidden)

        // A row's title shared by several controls dims with its main control.
        let shared = try XCTUnwrap(Self.views(of: NSTextField.self, in: form.view).first { $0.stringValue == "Shared" })
        XCTAssertEqual(shared.textColor, .disabledControlTextColor)
        context.values[gate] = true
        form.refresh(in: context)
        XCTAssertEqual(shared.textColor, .labelColor)
    }

    /// Long titles (as in some translations) wrap beside their control instead of being clipped
    /// or pushing it out of the page.
    func testLongTitlesWrap() throws {
        let page = LongTitlePage()
        let host = SettingsPageViewController(page: page)
        host.view.frame = NSRect(x: 0, y: 0, width: SettingsWindowController.pageWidth, height: 400)
        host.view.layoutSubtreeIfNeeded()
        let form = try XCTUnwrap(host.form)
        form.view.layoutSubtreeIfNeeded()
        let toggle = try XCTUnwrap(form.control(for: SettingReference(GlobalKey<Bool>.focusFollowsMouse)))
        let label = try XCTUnwrap(Self.views(of: NSTextField.self, in: form.view).first { $0.stringValue == LongTitlePage.longTitle })
        let labelFrame = label.convert(label.bounds, to: form.view)
        let toggleFrame = toggle.convert(toggle.bounds, to: form.view)
        XCTAssertLessThanOrEqual(toggleFrame.maxX, labelFrame.minX, "The title overlaps its checkbox")
        XCTAssertLessThanOrEqual(labelFrame.maxX, form.view.bounds.maxX, "The title is pushed out of the page")
        // The box is beside the title's first line, not its middle.
        XCTAssertGreaterThan(toggleFrame.minY, labelFrame.midY, "The checkbox isn't beside the first line")
        let oneLine = label.font.map { NSLayoutManager().defaultLineHeight(for: $0) } ?? 16
        XCTAssertGreaterThan(labelFrame.height, oneLine * 1.5, "The title didn't wrap")
        // All of the text fits in the label's frame.
        let needed = label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: labelFrame.width, height: .greatestFiniteMagnitude)).height ?? 0
        XCTAssertLessThanOrEqual(needed, labelFrame.height + 1, "The title is clipped")
    }

    func testControlsHaveAccessibilityLabels() throws {
        let context = FakeSettingsConditionContext()
        let form = SettingsFormRenderer(context: context).render(PointerGeneralPage().define())
        let toggle = try XCTUnwrap(form.control(for: SettingReference(GlobalKey<Bool>.focusFollowsMouse)))
        XCTAssertEqual(toggle.accessibilityLabel(), "Focus follows mouse")
        let popup = try XCTUnwrap(form.control(for: SettingReference(GlobalKey<Int>.quickLookHoverMode)))
        XCTAssertEqual(popup.accessibilityLabel(), "Preview links on hover")
    }

    // MARK: - Page host

    func testPageHostWritesAndFollowsPreferences() throws {
        let key = "CommandSelection"
        let original = iTermPreferences.object(forKey: key)
        defer {
            iTermPreferences.setObject(original, forKey: key)
        }
        iTermPreferences.setBool(false, forKey: key)
        let host = SettingsPageViewController(page: PointerGeneralPage())
        _ = host.view
        let form = try XCTUnwrap(host.form)
        let toggle = try XCTUnwrap(form.control(for: SettingReference(GlobalKey<Bool>.commandSelection)) as? NSButton)
        XCTAssertEqual(toggle.state, .off)

        // The classic window's panes are told about changes made here.
        var classicKeys = [String]()
        let token = NotificationCenter.default.addObserver(forName: NSNotification.Name(kPreferenceDidChangeFromOtherPanel),
                                                           object: nil, queue: nil) { notification in
            if let changed = notification.userInfo?[kPreferenceDidChangeFromOtherPanelKeyUserInfoKey] as? String {
                classicKeys.append(changed)
            }
        }
        defer {
            NotificationCenter.default.removeObserver(token)
        }
        toggle.performClick(nil)
        XCTAssertTrue(iTermPreferences.bool(forKey: key))
        XCTAssertEqual(classicKeys, [key])

        // Changes made elsewhere show up.
        iTermPreferences.setBool(false, forKey: key)
        XCTAssertEqual(toggle.state, .off)
    }

    /// A page host and its observers go away with it, rather than refreshing forever.
    func testPageHostIsFreed() {
        weak var weakHost: SettingsPageViewController?
        autoreleasepool {
            let host = SettingsPageViewController(page: PointerGeneralPage())
            _ = host.view
            weakHost = host
        }
        XCTAssertNil(weakHost)
    }

    // MARK: - Window

    private var sampleTree: [SettingsCategory] {
        [
            .category("a", "Settings.Test.A", [
                .page(PointerGeneralPage.self),
                SettingsCategory(identifier: "a.b", title: "Settings.Test.B", content: .classic(.setting("X"))),
            ]),
            SettingsCategory(identifier: "c", title: "Settings.Test.C", content: .classic(.pane(.advanced))),
        ]
    }

    func testWindowShowsFirstPageAndBuildsOnlyIt() throws {
        let controller = SettingsWindowController(tree: sampleTree, persistent: false)
        XCTAssertEqual(controller.selectedPlace?.identifier, PointerGeneralPage.identifier)
        XCTAssertEqual(controller.sidebar.rows, ["a", "  " + PointerGeneralPage.identifier, "  a.b", "c"])
        XCTAssertEqual(Array(controller.content.pages.keys), [PointerGeneralPage.identifier])

        controller.select(identifierPath: ["c"])
        XCTAssertEqual(controller.selectedPlace?.identifier, "c")
        XCTAssertEqual(controller.sidebar.rows, ["a", "c"])
        // Coming back reuses the page already built.
        let built = controller.content.pages[PointerGeneralPage.identifier]
        controller.select(identifierPath: ["a", PointerGeneralPage.identifier])
        XCTAssertTrue(controller.content.pages[PointerGeneralPage.identifier] === built)
    }

    /// Dismissing a link (like the donate message) hides the others for the same key, as when
    /// both Settings windows are loaded.
    func testHidingALinkHidesOthersForItsKey() {
        let key = "NoSyncTestDismissableLink.\(UUID().uuidString)"
        defer {
            iTermUserDefaults.userDefaults().removeObject(forKey: key)
        }
        let url = URL(string: "https://example.com/")!
        let first = DismissableLinkViewController(userDefaultsKey: key, text: "Link", url: url, clickToHide: false)
        let second = DismissableLinkViewController(userDefaultsKey: key, text: "Link", url: url, clickToHide: false)
        let other = DismissableLinkViewController(userDefaultsKey: key + ".other", text: "Link", url: url, clickToHide: false)
        _ = first.view
        _ = second.view
        _ = other.view
        XCTAssertFalse(second.view.isHidden)
        first.hide(self)
        XCTAssertTrue(first.view.isHidden)
        XCTAssertTrue(second.view.isHidden)
        XCTAssertFalse(other.view.isHidden)
        // One made afterwards starts hidden.
        let later = DismissableLinkViewController(userDefaultsKey: key, text: "Link", url: url, clickToHide: false)
        XCTAssertTrue(later.view.isHidden)
    }

    /// The donate message is in the title bar, as in the classic window, sized to leave room for
    /// the title and every page's path.
    func testWindowHasTheDonateMessage() throws {
        try XCTSkipUnless(SettingsWindowController.allowsTitlebarAccessories, "No titlebar accessories in debug builds on macOS 26.0")
        let controller = SettingsWindowController(tree: sampleTree, persistent: false)
        let window = try XCTUnwrap(controller.window)
        let donate = try XCTUnwrap(controller.donateAccessory)
        XCTAssertTrue(window.titlebarAccessoryViewControllers.contains { $0 === donate })
        XCTAssertEqual(donate.layoutAttribute, .right)
        XCTAssertEqual(SettingsWindowController.titlePaths(in: sampleTree),
                       ["Settings.Test.A › General", "Settings.Test.A › Settings.Test.B", "Settings.Test.C"]
                        .map { $0.replacingOccurrences(of: "General", with: String(localized: PointerGeneralPage.title)) })
        // The real tree's paths leave room for a message.
        let paths = SettingsWindowController.titlePaths(in: SettingsNavigation.tree)
        XCTAssertEqual(paths.count, SettingsNavigation.tree.flatMap(\.allPlaces).filter {
            if case .categories = $0.content { return false }
            return true
        }.count)
        let roomy = SettingsWindowController.maxDonateTextWidth(windowWidth: window.frame.width, title: window.title, paths: paths,
                                                                navigationWidth: controller.navigationControl.fittingSize.width)
        XCTAssertGreaterThan(roomy, DismissableLinkViewController.width(of: "Donate"))
        // A longer path leaves less.
        let tighter = SettingsWindowController.maxDonateTextWidth(windowWidth: window.frame.width, title: window.title,
                                                                  paths: paths + [String(repeating: "Long ", count: 20)],
                                                                  navigationWidth: controller.navigationControl.fittingSize.width)
        XCTAssertLessThan(tighter, roomy)
    }

    private var deepTree: [SettingsCategory] {
        [
            .category("x", "Settings.Test.X", [
                .category("x.y", "Settings.Test.Y", [
                    SettingsCategory(identifier: "x.y.z", title: "Settings.Test.Z", content: .classic(.pane(.general))),
                ]),
                SettingsCategory(identifier: "x.w", title: "Settings.Test.W", content: .classic(.pane(.keys))),
            ]),
            SettingsCategory(identifier: "v", title: "Settings.Test.V", content: .classic(.pane(.advanced))),
        ]
    }

    /// The sidebar is an outline with only the way to the selection expanded.
    func testOnlyTheWayToTheSelectionIsExpanded() {
        let controller = SettingsWindowController(tree: deepTree, persistent: false)
        controller.select(identifierPath: ["x", "x.y", "x.y.z"])
        XCTAssertEqual(controller.sidebar.rows, ["x", "  x.y", "    x.y.z", "  x.w", "v"])
        XCTAssertEqual(controller.sidebar.highlightedPlace?.identifier, "x.y.z")
        controller.select(identifierPath: ["v"])
        XCTAssertEqual(controller.sidebar.rows, ["x", "v"])
        controller.select(identifierPath: ["x", "x.w"])
        XCTAssertEqual(controller.sidebar.rows, ["x", "  x.y", "  x.w", "v"])
    }

    /// On screen, rows grow and shrink into place; the outline ends up the same, even when the
    /// selection changes again before the first change finishes.
    func testAnimatedChangesSettle() throws {
        let controller = SettingsWindowController(tree: deepTree, persistent: false)
        let window = try XCTUnwrap(controller.window)
        window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        window.orderFront(nil)
        defer {
            window.orderOut(nil)
        }
        XCTAssertTrue(window.isVisible)
        controller.select(identifierPath: ["x", "x.w"])
        settle(controller, rows: ["x", "  x.y", "  x.w", "v"])
        // Changed again mid-animation: the first change ends as it would have, and the second
        // still animates (x's rows go smoothly, not all at once).
        controller.select(identifierPath: ["x", "x.y", "x.y.z"])
        controller.select(identifierPath: ["v"])
        XCTAssertTrue(controller.sidebar.isAnimatingRows)
        settle(controller, rows: ["x", "v"])
        controller.select(identifierPath: ["x", "x.y", "x.y.z"])
        settle(controller, rows: ["x", "  x.y", "    x.y.z", "  x.w", "v"])
        XCTAssertEqual(controller.sidebar.highlightedPlace?.identifier, "x.y.z")
        controller.select(identifierPath: ["v"])
        settle(controller, rows: ["x", "v"])
        XCTAssertEqual(controller.sidebar.highlightedPlace?.identifier, "v")
    }

    private func settle(_ controller: SettingsWindowController, rows: [String],
                        file: StaticString = #filePath, line: UInt = #line) {
        let done = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            controller.sidebar.rows == rows && controller.sidebar.rowsAreFullHeight
        }, object: nil)
        if XCTWaiter.wait(for: [done], timeout: 10) != .completed {
            XCTFail("Rows are \(controller.sidebar.rows)", file: file, line: line)
        }
    }

    /// The sidebar's search field scrolls to follow typing (made in code, it wouldn't).
    func testSearchFieldScrollsToTheInsertionPoint() throws {
        let controller = SettingsWindowController(tree: deepTree, persistent: false)
        let window = try XCTUnwrap(controller.window)
        let field = controller.sidebar.searchField
        XCTAssertTrue(window.makeFirstResponder(field))
        let textView = try XCTUnwrap(field.currentEditor() as? NSTextView)
        textView.insertText(String(repeating: "ABCDEFGHIJKLMNOPQRSTUVWXYZ", count: 3),
                            replacementRange: NSRange(location: NSNotFound, length: 0))
        let layoutManager = try XCTUnwrap(textView.layoutManager)
        let container = try XCTUnwrap(textView.textContainer)
        layoutManager.ensureLayout(for: container)
        // As typing does once the window is on screen.
        textView.scrollRangeToVisible(textView.selectedRange())
        let clip = try XCTUnwrap(textView.superview as? NSClipView)
        let end = layoutManager.usedRect(for: container).maxX + textView.textContainerOrigin.x
        XCTAssertGreaterThan(end, clip.bounds.width + 50)
        XCTAssertLessThanOrEqual(end, clip.bounds.maxX + 2, "The end of the text is scrolled into view")
    }

    /// Rows coming or going show as one block: whole rows, then one cut off, then none.
    func testRowsAreRevealedAsABlock() {
        XCTAssertEqual(SettingsSidebarViewController.revealedHeights(count: 4, fraction: 0), [0, 0, 0, 0])
        XCTAssertEqual(SettingsSidebarViewController.revealedHeights(count: 4, fraction: 0.625), [1, 1, 0.5, 0])
        XCTAssertEqual(SettingsSidebarViewController.revealedHeights(count: 4, fraction: 1), [1, 1, 1, 1])
    }

    /// A category has a chevron saying selecting it opens it, pointing right while it's closed
    /// and down while it's open; a page has none.
    func testCategoriesHaveChevrons() throws {
        let controller = SettingsWindowController(tree: deepTree, persistent: false)
        // On screen, so rows keep their cells and opening or closing a category updates them.
        let window = try XCTUnwrap(controller.window)
        window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        window.orderFront(nil)
        defer {
            window.orderOut(nil)
        }
        let sidebar = controller.sidebar
        controller.select(identifierPath: ["v"])
        settle(controller, rows: ["x", "v"])
        XCTAssertEqual(sidebar.showsChevron(["x"]), true)
        XCTAssertEqual(sidebar.chevronPointsDown(["x"]), false)
        XCTAssertEqual(sidebar.showsChevron(["v"]), false)
        XCTAssertNil(sidebar.chevronPointsDown(["v"]))
        // Opening, then closing, a category whose row is on screen.
        controller.select(identifierPath: ["x", "x.w"])
        settle(controller, rows: ["x", "  x.y", "  x.w", "v"])
        XCTAssertEqual(sidebar.chevronPointsDown(["x"]), true)
        XCTAssertEqual(sidebar.chevronPointsDown(["x", "x.y"]), false)
        XCTAssertEqual(sidebar.showsChevron(["x", "x.w"]), false)
        controller.select(identifierPath: ["v"])
        settle(controller, rows: ["x", "v"])
        XCTAssertEqual(sidebar.chevronPointsDown(["x"]), false)
        controller.select(identifierPath: ["x", "x.y", "x.y.z"])
        settle(controller, rows: ["x", "  x.y", "    x.y.z", "  x.w", "v"])
        XCTAssertEqual(sidebar.chevronPointsDown(["x"]), true)
        XCTAssertEqual(sidebar.chevronPointsDown(["x", "x.y"]), true)
    }

    /// With legacy scroll bars, the sidebar's rows are as wide whether or not there's enough to
    /// scroll, so chevrons don't move when the scroll bar appears. Overlay scroll bars take no room.
    func testSidebarKeepsRoomForALegacyScrollBar() {
        func clipWidth(style: NSScroller.Style, documentHeight: CGFloat) -> CGFloat {
            let scrollView = SettingsSidebarScrollView(frame: NSRect(x: 0, y: 0, width: 220, height: 300))
            scrollView.hasVerticalScroller = true
            scrollView.autohidesScrollers = true
            scrollView.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: documentHeight))
            scrollView.scrollerStyle = style
            scrollView.tile()
            return scrollView.contentView.frame.width
        }
        let legacy = NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
        XCTAssertEqual(clipWidth(style: .legacy, documentHeight: 100), 220 - legacy, accuracy: 0.5)
        XCTAssertEqual(clipWidth(style: .legacy, documentHeight: 1000), 220 - legacy, accuracy: 0.5)
        XCTAssertEqual(clipWidth(style: .overlay, documentHeight: 100), 220, accuracy: 0.5)
    }

    /// While rows come or go, a chevron turns part way, and ends pointing where it should.
    func testChevronsTurnWithTheRows() throws {
        let controller = SettingsWindowController(tree: deepTree, persistent: false)
        let window = try XCTUnwrap(controller.window)
        window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        window.orderFront(nil)
        defer {
            window.orderOut(nil)
        }
        let sidebar = controller.sidebar
        controller.select(identifierPath: ["v"])
        settle(controller, rows: ["x", "v"])
        controller.select(identifierPath: ["x", "x.w"])
        if sidebar.isAnimatingRows {
            // Not turned all the way yet.
            XCTAssertEqual(sidebar.chevronPointsDown(["x"]), false)
        }
        settle(controller, rows: ["x", "  x.y", "  x.w", "v"])
        XCTAssertEqual(sidebar.chevronPointsDown(["x"]), true)
    }

    /// Choosing a category selects the page last visited in it, or else its first, at any depth.
    func testChoosingACategorySelectsItsLastPage() {
        let controller = SettingsWindowController(tree: deepTree, persistent: false)
        controller.select(identifierPath: ["v"])
        // As clicking X: its first page, through Y.
        controller.sidebar.userSelect(row: 0)
        XCTAssertEqual(controller.sidebar.selectedPath, ["x", "x.y", "x.y.z"])
        XCTAssertEqual(controller.sidebar.rows, ["x", "  x.y", "    x.y.z", "  x.w", "v"])
        XCTAssertTrue(controller.content.shown is SettingsPlaceholderViewController)
        controller.select(identifierPath: ["x", "x.w"])
        controller.select(identifierPath: ["v"])
        controller.sidebar.userSelect(row: 0)
        XCTAssertEqual(controller.sidebar.selectedPath, ["x", "x.w"])
        // Y remembers Z (its only page) though X's last was W.
        controller.select(identifierPath: ["x", "x.y"])
        XCTAssertEqual(controller.sidebar.selectedPath, ["x", "x.y", "x.y.z"])
        XCTAssertEqual(controller.window?.subtitle, "Settings.Test.X › Settings.Test.Y › Settings.Test.Z")
    }

    /// Rows don't leave room for the triangles they don't have, and a level's pages and
    /// categories line up.
    func testRowsDontLeaveRoomForTriangles() throws {
        let controller = SettingsWindowController(tree: deepTree, persistent: false)
        controller.select(identifierPath: ["x", "x.w"])
        let outline = try XCTUnwrap(controller.sidebar.outlineViewForTesting)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        // x (a category) and v (a page) are both top level.
        let x = outline.frameOfCell(atColumn: 0, row: 0)
        let v = outline.frameOfCell(atColumn: 0, row: outline.numberOfRows - 1)
        XCTAssertEqual(x.minX, v.minX)
        // x.y (a category) and x.w (a page) are both one level in.
        XCTAssertEqual(outline.frameOfCell(atColumn: 0, row: 1).minX, outline.frameOfCell(atColumn: 0, row: 2).minX)
        // Without reclaiming the triangle's room, rows started about 28pt in.
        XCTAssertLessThan(x.minX, 20)
    }

    /// The up and down arrows pass over the categories the selection is in (selecting one would
    /// only select the same page again, so the up arrow would be stuck).
    func testArrowsPassOverTheCategoriesTheSelectionIsIn() {
        let tree = [SettingsCategory(identifier: "v", title: "Settings.Test.V", content: .classic(.pane(.advanced)))] + deepTree.filter { $0.identifier != "v" }
        let controller = SettingsWindowController(tree: tree, persistent: false)
        let sidebar = controller.sidebar
        sidebar.select(identifierPath: ["x", "x.y", "x.y.z"])
        sidebar.move(by: -1)
        XCTAssertEqual(sidebar.selectedPath, ["v"])
        XCTAssertEqual(sidebar.rows, ["v", "x"])
        sidebar.move(by: 1)
        XCTAssertEqual(sidebar.selectedPath, ["x", "x.y", "x.y.z"])
        sidebar.move(by: 1)
        XCTAssertEqual(sidebar.selectedPath, ["x", "x.w"])
        // Nothing further down.
        sidebar.move(by: 1)
        XCTAssertEqual(sidebar.selectedPath, ["x", "x.w"])
    }

    /// Before the window selects its (perhaps saved) place, a change of profile doesn't select
    /// one, which would be saved over the saved one.
    func testProfileChangeBeforeAnythingIsSelectedSelectsNothing() {
        let sidebar = SettingsSidebarViewController(tree: deepTree)
        var selected = [[String]]()
        sidebar.didSelect = { selected.append($0.identifierPath) }
        sidebar.placeVisibilityDidChange()
        XCTAssertEqual(selected, [])
        XCTAssertEqual(sidebar.selectedPath, [])
    }

    /// There are no disclosure triangles, and nothing but the selection expands or collapses.
    func testOnlySelectingExpands() {
        let controller = SettingsWindowController(tree: deepTree, persistent: false)
        let sidebar = controller.sidebar
        let outline = SettingsSidebarOutlineView()
        XCTAssertEqual(outline.frameOfOutlineCell(atRow: 0), .zero)
        XCTAssertFalse(sidebar.outlineView(outline, shouldExpandItem: "x"))
        XCTAssertFalse(sidebar.outlineView(outline, shouldCollapseItem: "x"))
    }

    private func navigationEnabled(_ controller: SettingsWindowController) -> [Bool] {
        (0..<2).map { controller.navigationControl.isEnabled(forSegment: $0) }
    }

    /// Back and forward go through the places selected, categories too, as in System Settings.
    func testBackAndForwardGoThroughHistory() throws {
        let controller = SettingsWindowController(tree: sampleTree, persistent: false)
        let toolbar = try XCTUnwrap(controller.window?.toolbar)
        let item = try XCTUnwrap(toolbar.items.first)
        XCTAssertTrue(item.view === controller.navigationControl)
        XCTAssertTrue(item.isNavigational)
        XCTAssertEqual(controller.navigationControl.image(forSegment: 0)?.accessibilityDescription, "Back")
        XCTAssertEqual(controller.navigationControl.image(forSegment: 1)?.accessibilityDescription, "Forward")

        XCTAssertEqual(navigationEnabled(controller), [false, false])
        controller.select(identifierPath: ["a", "a.b"])
        controller.select(identifierPath: ["c"])
        XCTAssertEqual(navigationEnabled(controller), [true, false])

        controller.goBack()
        XCTAssertEqual(controller.selectedPlace?.identifier, "a.b")
        XCTAssertEqual(controller.sidebar.rows, ["a", "  " + PointerGeneralPage.identifier, "  a.b", "c"])
        XCTAssertEqual(navigationEnabled(controller), [true, true])
        controller.goBack()
        XCTAssertEqual(controller.selectedPlace?.identifier, PointerGeneralPage.identifier)
        XCTAssertEqual(navigationEnabled(controller), [false, true])

        controller.goForward()
        controller.goForward()
        XCTAssertEqual(controller.selectedPlace?.identifier, "c")
        XCTAssertEqual(controller.sidebar.rows, ["a", "c"])
        XCTAssertEqual(navigationEnabled(controller), [true, false])

        // Going somewhere new drops what was ahead.
        controller.goBack()
        controller.select(identifierPath: ["a", PointerGeneralPage.identifier])
        XCTAssertEqual(navigationEnabled(controller), [true, false])
        // Choosing the page already selected isn't a step.
        controller.select(identifierPath: ["a", PointerGeneralPage.identifier])
        controller.goBack()
        XCTAssertEqual(controller.selectedPlace?.identifier, "a.b")
    }

    /// The window can be made wider than pages were made for (not narrower), and the profile
    /// list's divider can be dragged, within limits, and is remembered.
    func testWiderWindowAndResizableProfileList() throws {
        let key = "NoSyncSettingsProfileListWidth"
        iTermUserDefaults.userDefaults().removeObject(forKey: key)
        defer {
            iTermUserDefaults.userDefaults().removeObject(forKey: key)
        }
        let controller = SettingsWindowController(tree: SettingsNavigation.tree, persistent: false,
                                                  profileModel: SettingsTestPanel.makeProfileModel())
        let window = try XCTUnwrap(controller.window)
        controller.select(identifierPath: ["profiles", ProfilesGeneralPage.identifier])
        window.layoutIfNeeded()
        let minimumWidth = window.contentMinSize.width
        let list = controller.content.profileList.view
        let page = try XCTUnwrap(controller.content.shown).view
        let pageWidth = page.frame.width
        XCTAssertEqual(list.frame.width, SettingsProfileListViewController.width, accuracy: 1)

        window.setContentSize(NSSize(width: minimumWidth + 300, height: 700))
        window.layoutIfNeeded()
        XCTAssertEqual(window.contentRect(forFrameRect: window.frame).width, minimumWidth + 300, accuracy: 1)
        XCTAssertEqual(page.frame.width, pageWidth + 300, accuracy: 1, "The page gets the width")

        func all(_ view: NSView) -> [NSView] {
            view.subviews + view.subviews.flatMap(all)
        }
        let divider = try XCTUnwrap(all(controller.content.view).compactMap { $0 as? SettingsVerticalSeparator }.first)
        divider.didDrag?(80)
        divider.didFinishDragging?()
        window.layoutIfNeeded()
        XCTAssertEqual(list.frame.width, SettingsProfileListViewController.width + 80, accuracy: 1)
        XCTAssertEqual(iTermUserDefaults.userDefaults().double(forKey: key),
                       SettingsContentViewController.minimumProfileColumnWidth + 80, accuracy: 1)
        // Never narrower than it was made, nor leaving the page narrower than it was made.
        divider.didDrag?(-1000)
        window.layoutIfNeeded()
        XCTAssertEqual(list.frame.width, SettingsProfileListViewController.width, accuracy: 1)
        divider.didDrag?(5000)
        divider.didFinishDragging?()
        window.layoutIfNeeded()
        XCTAssertGreaterThanOrEqual(page.frame.width + 1, SettingsWindowController.profilePageWidth)
        // A wide list doesn't stop the window getting narrow again: the list gives way.
        window.setContentSize(NSSize(width: minimumWidth, height: 700))
        window.layoutIfNeeded()
        XCTAssertEqual(window.contentRect(forFrameRect: window.frame).width, minimumWidth, accuracy: 1)
        XCTAssertGreaterThanOrEqual(page.frame.width + 1, SettingsWindowController.profilePageWidth)
    }

    /// ⌘[ and ⌘] go back and forward, ahead of the main menu (whose items for them are about
    /// terminal windows).
    func testCommandBracketsGoBackAndForward() throws {
        let controller = SettingsWindowController(tree: sampleTree, persistent: false)
        let window = try XCTUnwrap(controller.window)
        controller.select(identifierPath: ["a", "a.b"])
        controller.select(identifierPath: ["c"])
        func press(_ characters: String, _ flags: NSEvent.ModifierFlags = .command) throws -> Bool {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                                       timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                       characters: characters, charactersIgnoringModifiers: characters,
                                                       isARepeat: false, keyCode: characters == "[" ? 33 : 30))
            return window.performKeyEquivalent(with: event)
        }
        XCTAssertTrue(try press("["))
        XCTAssertEqual(controller.selectedPlace?.identifier, "a.b")
        XCTAssertTrue(try press("]"))
        XCTAssertEqual(controller.selectedPlace?.identifier, "c")
        // Other modifiers are left for the menu.
        XCTAssertFalse(try press("[", [.command, .shift]))
        XCTAssertEqual(controller.selectedPlace?.identifier, "c")
    }

    func testUnknownSelectionFallsBackToTheFirstPage() {
        let controller = SettingsWindowController(tree: sampleTree, persistent: false)
        controller.select(identifierPath: ["c"])
        controller.select(identifierPath: ["nonexistent"])
        XCTAssertEqual(controller.selectedPlace?.identifier, PointerGeneralPage.identifier)
        // Nothing is inside a page.
        controller.select(identifierPath: ["c"])
        controller.select(identifierPath: ["c", PointerGeneralPage.identifier])
        XCTAssertEqual(controller.selectedPlace?.identifier, PointerGeneralPage.identifier)
        controller.select(identifierPath: ["c"])
        controller.select(identifierPath: ["a", "nonexistent"])
        XCTAssertEqual(controller.selectedPlace?.identifier, PointerGeneralPage.identifier)
    }

    func testPlaceholderOpensTheClassicWindow() throws {
        let controller = SettingsWindowController(tree: sampleTree, persistent: false)
        var opened = [SettingsClassicLocation]()
        controller.openClassic = { opened.append($0) }
        for (path, expected) in [(["a", "a.b"], SettingsClassicLocation.setting("X")),
                                 (["c"], .pane(.advanced))] {
            controller.select(identifierPath: path)
            let placeholder = try XCTUnwrap(controller.content.shown as? SettingsPlaceholderViewController)
            _ = placeholder.view
            try XCTUnwrap(placeholder.button).performClick(nil)
            XCTAssertEqual(opened.last, expected)
        }
    }

    // MARK: - Helpers

    private static func views<T: NSView>(of type: T.Type, in view: NSView) -> [T] {
        view.subviews.flatMap { subview -> [T] in
            ((subview as? T).map { [$0] } ?? []) + views(of: type, in: subview)
        }
    }

    /// The titles above visible groups' boxes, in order.
    private static func groupHeaders(in view: NSView) -> [String] {
        guard let stack = view as? NSStackView else {
            return []
        }
        return stack.arrangedSubviews.compactMap { group -> String? in
            guard !group.isHidden, let groupStack = group as? NSStackView,
                  let header = groupStack.arrangedSubviews.first as? NSTextField else {
                return nil
            }
            return header.stringValue
        }
    }

    private static func labels(in view: NSView) -> [String] {
        views(of: NSTextField.self, in: view).filter { !$0.isEditable }.map(\.stringValue)
    }

    /// The sidebar is wide enough for its titles in bold (a selected row's), and no narrower than
    /// its usual width.
    func testSidebarFitsItsTitles() {
        XCTAssertGreaterThanOrEqual(SettingsWindowController.sidebarWidth(for: SettingsNavigation.tree),
                                    SettingsWindowController.minimumSidebarWidth)
        let long = SettingsCategory(identifier: "test.long",
                                    title: LocalizedStringResource(stringLiteral: String(repeating: "Navigation Shortcuts ", count: 3)),
                                    content: .classic(.setting("AI Safety Check")),
                                    icon: nil)
        XCTAssertGreaterThan(SettingsWindowController.sidebarWidth(for: SettingsNavigation.tree + [long]), 300)
    }
}

/// A page using what the renderer supports beyond Pointer > General.
private final class SampleSettingsPage: SettingsPage {
    static let identifier = "test.sample"
    static let title = t("Settings.Test.Sample", "Sample")
    static let scope = SettingReference.Scope.global

    var syntheticValue = false
    var allowChange = true
    var buttonContext: SettingsNodeContext?

    init() {}

    func define() -> [SettingsNode] {
        [
            .section(t("Settings.Test.Section", "Section"), [
                .checkbox(t("Settings.Test.Inverted", "Inverted"), .commandSelection, inverted: true),
                .checkbox(t("Settings.Test.Synthetic", "Synthetic"), synthetic: "sample.synthetic",
                          get: { [weak self] _ in self?.syntheticValue ?? false },
                          set: { [weak self] _, value in self?.syntheticValue = value }),
                .row(t("Settings.Test.Popup", "Popup:"), .popup(.menuBarItemString, [
                    .item(t("Settings.Test.Ay", "Ay"), value: "a"),
                    .item(t("Settings.Test.Bee", "Bee"), value: "b"),
                ]).willChange { [weak self] _, _ in self?.allowChange ?? true }),
                .button(t("Settings.Test.Button", "Button"), id: "sample.button") { [weak self] context in
                    self?.buttonContext = context
                },
                .row(t("Settings.Test.Shared", "Shared:"), [
                    .popup(.quickLookHoverMode, [.item(t("Settings.Test.Ay", "Ay"), tag: 0)])
                        .enabled(when: .setting(.focusFollowsMouse, .isOn)),
                    .button(t("Settings.Test.SharedButton", "More"), id: "sample.sharedButton") { _ in },
                ]),
                .button(t("Settings.Test.Kept", "Kept"), id: "sample.keptButton") { _ in }
                    .keepsSpaceWhenHidden()
                    .visible(when: .setting(.focusFollowsMouse, .isOn)),
            ]),
            .section(t("Settings.Test.Gated", "Gated"), [
                .label(t("Settings.Test.GatedLabel", "Shown when focus follows mouse")).id("sample.gatedLabel"),
            ]).visible(when: .setting(.focusFollowsMouse, .isOn)),
        ]
    }
}

private func t(_ key: StaticString, _ english: String.LocalizationValue) -> LocalizedStringResource {
    LocalizedStringResource(key, defaultValue: english)
}

private final class LongTitlePage: SettingsPage {
    static let identifier = "test.longTitle"
    static let title = t("Settings.Test.LongTitlePage", "Long")
    static let scope = SettingReference.Scope.global
    static let longTitle = String(repeating: "A long title that goes on and on ", count: 8)

    init() {}

    func define() -> [SettingsNode] {
        [.checkbox(LocalizedStringResource("Settings.Test.LongTitle", defaultValue: String.LocalizationValue(Self.longTitle)),
                   .focusFollowsMouse)]
    }
}
