//
//  SettingsProfileColumnTests.swift
//  ModernTests
//
//  Pages under Profiles in the new Settings window: the profile list beside them, editing the
//  profile chosen, places only some profiles have, and sliders (Profiles › Web's page zoom).
//

import XCTest
@testable import iTerm2SharedARC

final class SettingsProfileColumnTests: XCTestCase {
    private let terminalGuid = "SettingsProfileColumnTests.terminal"
    private let browserGuid = "SettingsProfileColumnTests.browser"

    /// A model of its own: a terminal profile (the default) and a browser profile.
    private func makeModel() -> ProfileModel {
        let model = ProfileModel(name: "SettingsProfileColumnTests")!
        model.addBookmark([KEY_GUID: terminalGuid, KEY_NAME: "Terminal"])
        model.addBookmark([KEY_GUID: browserGuid, KEY_NAME: "Browser",
                           KEY_CUSTOM_COMMAND: kProfilePreferenceCommandTypeBrowserValue])
        model.setDefaultByGuid(terminalGuid)
        return model
    }

    private final class NoSearch: SettingsSearching {
        func results(for query: String) -> [SettingsSearchResult] { [] }
    }

    private func makeController(_ model: ProfileModel) -> SettingsWindowController {
        SettingsWindowController(tree: SettingsNavigation.tree, persistent: false, search: NoSearch(),
                                 profileModel: model)
    }

    /// With nothing saved, the window opens to General › Startup; afterwards, to where it was left.
    func testOpensWhereItWasLeft() {
        let key = "NoSyncSettingsWindowSelection"
        let defaults = iTermUserDefaults.userDefaults()
        let saved = defaults.object(forKey: key)
        defer {
            defaults.set(saved, forKey: key)
        }
        defaults.removeObject(forKey: key)
        let model = makeModel()
        let first = SettingsWindowController(tree: SettingsNavigation.tree, search: NoSearch(), profileModel: model)
        XCTAssertEqual(first.selectedPlace?.identifier, GeneralStartupPage.identifier)
        first.select(identifierPath: ["profiles", ProfilesColorsPage.identifier])
        first.close()
        let second = SettingsWindowController(tree: SettingsNavigation.tree, search: NoSearch(), profileModel: model)
        XCTAssertEqual(second.selectedPlace?.identifier, ProfilesColorsPage.identifier)
        second.close()
    }

    /// Lists and forms each have a width of their own: the window takes it when the page
    /// changes kind, and remembers the width the user leaves it at.
    func testListsAndFormsHaveTheirOwnWidths() throws {
        let defaults = iTermUserDefaults.userDefaults()
        let keys = ["NoSyncSettingsWindowSelection", SettingsWindowController.WidthKind.wide.key,
                    SettingsWindowController.WidthKind.form.key]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) {
                defaults.set(value, forKey: key)
            }
        }
        keys.forEach { defaults.removeObject(forKey: $0) }
        let controller = SettingsWindowController(tree: SettingsNavigation.tree, search: NoSearch(), profileModel: makeModel())
        defer {
            controller.close()
        }
        let window = try XCTUnwrap(controller.window)
        let form = try XCTUnwrap(controller.rememberedWidth(.form))
        let wide = try XCTUnwrap(controller.rememberedWidth(.wide))
        XCTAssertGreaterThan(wide, form)
        XCTAssertEqual(window.frame.width, form, accuracy: 1, "General › Startup is a form")
        controller.select(identifierPath: [AdvancedPage.identifier])
        XCTAssertEqual(window.frame.width, wide, accuracy: 1)
        // The user makes it narrower.
        window.setFrame(NSRect(origin: window.frame.origin, size: NSSize(width: form + 50, height: window.frame.height)),
                        display: false)
        controller.windowDidEndLiveResize(Notification(name: NSWindow.didEndLiveResizeNotification, object: window))
        controller.select(identifierPath: ["general", GeneralStartupPage.identifier])
        XCTAssertEqual(window.frame.width, form, accuracy: 1)
        controller.select(identifierPath: [AdvancedPage.identifier])
        XCTAssertEqual(window.frame.width, form + 50, accuracy: 1, "As the user left it")
    }

    private func isShown(_ view: NSView) -> Bool {
        !view.isHiddenOrHasHiddenAncestor
    }

    func testProfileListIsShownOnlyUnderProfiles() {
        let controller = makeController(makeModel())
        controller.select(identifierPath: ["profiles", "profiles.general"])
        XCTAssertTrue(isShown(controller.content.profileList.view))
        XCTAssertTrue(controller.content.isProfileScoped)
        controller.select(identifierPath: ["appearance", AppearancePanesPage.identifier])
        XCTAssertFalse(isShown(controller.content.profileList.view))
        // The page is narrower beside the list (and the list and its separator take no more).
        controller.select(identifierPath: ["profiles", "profiles.general"])
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(controller.content.shown?.view.frame.width, SettingsWindowController.profilePageWidth)
        controller.select(identifierPath: ["appearance", AppearancePanesPage.identifier])
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(controller.content.shown?.view.frame.width, SettingsWindowController.contentWidth(.settings))
    }

    /// The profile list's search field lines up with the sidebar's, with the tags toggle and the
    /// buttons after it on the same line, all inside the list's column, and the field keeps a
    /// usable width.
    func testSearchFieldsLineUp() throws {
        let controller = makeController(makeModel())
        controller.select(identifierPath: ["profiles", "profiles.general"])
        let window = try XCTUnwrap(controller.window)
        window.contentView?.layoutSubtreeIfNeeded()
        let sidebarField = controller.sidebar.searchField
        let area = try XCTUnwrap(controller.content.profileList.searchArea)
        let sidebarFrame = sidebarField.convert(sidebarField.bounds, to: nil)
        let areaFrame = area.convert(area.bounds, to: nil)
        XCTAssertEqual(areaFrame.midY, sidebarFrame.midY, accuracy: 0.5)
        XCTAssertEqual(areaFrame.height, sidebarFrame.height, accuracy: 0.5)
        let list = controller.content.profileList
        let columnFrame = list.view.convert(list.view.bounds, to: nil)
        var previous = areaFrame
        for control in [list.tagsToggle, list.buttons] {
            let frame = control.convert(control.bounds, to: nil)
            XCTAssertEqual(frame.midY, areaFrame.midY, accuracy: 1)
            XCTAssertGreaterThan(frame.minX, previous.maxX)
            previous = frame
        }
        XCTAssertLessThanOrEqual(previous.maxX, columnFrame.maxX - 8)
        XCTAssertGreaterThanOrEqual(areaFrame.width, 80)
    }

    /// Under Profiles, the path in the title bar names the profile chosen after Profiles, and
    /// follows the choice; elsewhere it doesn't name one.
    func testPathNamesTheProfile() throws {
        let model = makeModel()
        let controller = makeController(model)
        controller.select(identifierPath: ["profiles", "profiles.general"])
        controller.content.profileList.select(guid: terminalGuid)
        func parts() -> [String] {
            controller.window?.subtitle.components(separatedBy: " › ") ?? []
        }
        XCTAssertEqual(parts().count, 3, "\(parts())")
        XCTAssertEqual(parts().dropFirst().first, "Terminal")
        controller.content.profileList.select(guid: browserGuid)
        XCTAssertEqual(parts().count, 3, "\(parts())")
        XCTAssertEqual(parts().dropFirst().first, "Browser")
        // Renamed while it's shown.
        let browser = try XCTUnwrap(model.bookmark(withGuid: browserGuid))
        model.setObject("Renamed", forKey: KEY_NAME, inBookmark: browser)
        NotificationCenter.default.post(name: .reloadAddressBook, object: nil)
        XCTAssertEqual(parts().dropFirst().first, "Renamed")
        controller.select(identifierPath: ["appearance", AppearancePanesPage.identifier])
        XCTAssertFalse(controller.window?.subtitle.contains("Browser") ?? true)
    }

    /// Runs what's already queued on the main queue.
    private func drainMainQueue() {
        let done = expectation(description: "main queue")
        DispatchQueue.main.async {
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
    }

    /// While the filter field is being typed in, it takes the whole row, hiding the tags toggle
    /// and the buttons, and gives it back after.
    func testFilterFieldTakesTheRowWhileEditing() throws {
        let controller = makeController(makeModel())
        controller.select(identifierPath: ["profiles", "profiles.general"])
        let window = try XCTUnwrap(controller.window)
        let list = controller.content.profileList
        let field = try XCTUnwrap(list.searchField)
        let area = try XCTUnwrap(list.searchArea)
        window.contentView?.layoutSubtreeIfNeeded()
        let narrow = area.frame.width
        XCTAssertTrue(window.makeFirstResponder(field))
        drainMainQueue()
        XCTAssertTrue(list.searchFieldExpanded)
        XCTAssertTrue(list.tagsToggle.isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(list.buttons.isHiddenOrHasHiddenAncestor)
        window.contentView?.layoutSubtreeIfNeeded()
        let columnWidth = list.view.bounds.width
        XCTAssertGreaterThan(area.frame.width, narrow)
        XCTAssertEqual(area.frame.width, columnWidth - 20, accuracy: 1)
        XCTAssertTrue(window.makeFirstResponder(list.listView?.tableView()))
        drainMainQueue()
        XCTAssertFalse(list.searchFieldExpanded)
        XCTAssertFalse(list.tagsToggle.isHiddenOrHasHiddenAncestor)
        XCTAssertFalse(list.buttons.isHiddenOrHasHiddenAncestor)
        window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(area.frame.width, narrow, accuracy: 1)
    }

    /// Return in the filter field chooses the one profile it matches, as in the classic window.
    func testReturnInTheFilterChoosesALoneMatch() throws {
        let model = makeModel()
        model.addBookmark([KEY_GUID: "other", KEY_NAME: "Zanzibar"])
        let controller = makeController(model)
        let list = controller.content.profileList
        let listView = try XCTUnwrap(list.listView)
        listView.reloadData()
        let field = try XCTUnwrap(list.searchField)
        field.stringValue = "Zanzibar"
        listView.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        XCTAssertEqual(listView.numberOfRows, 1)
        listView.deselectAll()
        XCTAssertNil(listView.selectedGuid)
        let handled = listView.control(field, textView: NSTextView(),
                                       doCommandBy: #selector(NSResponder.insertNewline(_:)))
        XCTAssertTrue(handled)
        XCTAssertEqual(listView.selectedGuid, "other")
    }

    /// Renaming a profile chosen from a filtered list so that the filter no longer matches it
    /// keeps it listed and chosen while it's being edited, as in the classic window.
    func testRenamingAFilteredProfileKeepsItChosen() throws {
        let model = makeModel()
        model.addBookmark([KEY_GUID: "zebra1", KEY_NAME: "Zebra One"])
        model.addBookmark([KEY_GUID: "zebra2", KEY_NAME: "Zebra Two"])
        let controller = makeController(model)
        let list = controller.content.profileList
        let listView = try XCTUnwrap(list.listView)
        listView.reloadData()
        let field = try XCTUnwrap(list.searchField)
        field.stringValue = "Zebra"
        listView.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        XCTAssertEqual(listView.numberOfRows, 2)
        // Through the table's selection notification, as a click does.
        listView.selectRow(byGuid: "zebra2")
        XCTAssertEqual(listView.selectedGuid, "zebra2")
        let profile = try XCTUnwrap(model.bookmark(withGuid: "zebra2"))
        iTermProfilePreferences.setObject("Quagga", forKey: KEY_NAME, inProfile: profile, model: model)
        listView.reloadData()
        XCTAssertEqual(listView.selectedGuid, "zebra2", "The profile being edited stays chosen")
    }

    /// Choosing another profile of the same type leaves the sidebar alone (rebuilding it would
    /// collapse it and slide it all back in).
    func testChoosingAProfileOfTheSameTypeDoesntRebuildTheSidebar() throws {
        let model = makeModel()
        model.addBookmark([KEY_GUID: "other", KEY_NAME: "Other"])
        let controller = makeController(model)
        controller.content.profileList.listView?.reloadData()
        controller.select(identifierPath: ["profiles", "profiles.general"])
        let outline = try XCTUnwrap(controller.sidebar.outlineViewForTesting)
        let item = try XCTUnwrap(outline.item(atRow: 0) as AnyObject?)
        controller.content.profileList.select(guid: "other")
        XCTAssertTrue(outline.item(atRow: 0) as AnyObject? === item)
        // A browser profile lists Web, so that does.
        controller.content.profileList.select(guid: browserGuid)
        XCTAssertFalse(outline.item(atRow: 0) as AnyObject? === item)
    }

    /// When a place in the history goes (Web, after choosing a terminal profile), its
    /// replacement doesn't leave a step that goes nowhere.
    func testHistoryHasNoRepeatsAfterAPlaceGoes() {
        let controller = makeController(makeModel())
        controller.content.profileList.select(guid: browserGuid)
        controller.select(identifierPath: ["profiles", "profiles.general"])
        controller.select(identifierPath: ["profiles", ProfilesWebPage.identifier])
        controller.content.profileList.select(guid: terminalGuid)
        XCTAssertEqual(controller.selectedPlace?.identifier, "profiles.general")
        // Back skips the General it was replaced with.
        controller.goBack()
        XCTAssertNotEqual(controller.selectedPlace?.identifier, "profiles.general")
    }

    func testTheDefaultProfileIsChosenFirst() {
        let controller = makeController(makeModel())
        XCTAssertEqual(controller.content.profileGuid, terminalGuid)
    }

    /// Web is only for browser profiles. Choosing a terminal profile on it moves to Profiles ›
    /// General.
    func testWebIsListedOnlyForBrowserProfiles() {
        let controller = makeController(makeModel())
        controller.select(identifierPath: ["profiles", "profiles.general"])
        XCTAssertFalse(controller.sidebar.isListed(["profiles", ProfilesWebPage.identifier]))

        controller.content.profileList.select(guid: browserGuid)
        XCTAssertTrue(controller.sidebar.isListed(["profiles", ProfilesWebPage.identifier]))
        controller.select(identifierPath: ["profiles", ProfilesWebPage.identifier])
        XCTAssertEqual(controller.selectedPlace?.identifier, ProfilesWebPage.identifier)

        controller.content.profileList.select(guid: terminalGuid)
        XCTAssertEqual(controller.selectedPlace?.identifier, "profiles.general")
        XCTAssertFalse(controller.sidebar.isListed(["profiles", ProfilesWebPage.identifier]))

        // Asking for it with a terminal profile chosen shows the first place in Profiles.
        controller.select(identifierPath: ["profiles", ProfilesWebPage.identifier])
        XCTAssertEqual(controller.selectedPlace?.identifier, "profiles.general")
    }

    /// The Web page edits the profile chosen, and shows another's values when it changes.
    func testPageEditsTheProfileChosen() throws {
        let model = makeModel()
        let controller = makeController(model)
        controller.content.profileList.select(guid: browserGuid)
        controller.select(identifierPath: ["profiles", ProfilesWebPage.identifier])
        let page = try XCTUnwrap(controller.content.shown as? SettingsPageViewController)
        XCTAssertEqual(page.profileGuid, browserGuid)
        let devNull = SettingReference(ProfileKey<Bool>.devNullMode)
        let checkbox = try XCTUnwrap(page.form?.control(for: devNull) as? NSButton)
        XCTAssertEqual(checkbox.state, .off)
        checkbox.performClick(nil)
        let browser = try XCTUnwrap(model.bookmark(withGuid: browserGuid))
        XCTAssertEqual(iTermProfilePreferences.object(forKey: devNull.name, inProfile: browser) as? Bool, true)
        let terminal = try XCTUnwrap(model.bookmark(withGuid: terminalGuid))
        XCTAssertNotEqual(iTermProfilePreferences.object(forKey: devNull.name, inProfile: terminal) as? Bool, true,
                          "Only the profile chosen changes")

        // Another browser profile shows its own value.
        model.addBookmark([KEY_GUID: "other", KEY_NAME: "Other",
                           KEY_CUSTOM_COMMAND: kProfilePreferenceCommandTypeBrowserValue])
        controller.content.profileList.listView?.reloadData()
        controller.content.profileList.select(guid: "other")
        XCTAssertEqual(page.profileGuid, "other")
        XCTAssertEqual(checkbox.state, .off)
    }

    /// A change to the profile made elsewhere shows on the page.
    func testPageFollowsChangesMadeElsewhere() throws {
        let model = makeModel()
        let controller = makeController(model)
        controller.content.profileList.select(guid: browserGuid)
        controller.select(identifierPath: ["profiles", ProfilesWebPage.identifier])
        let page = try XCTUnwrap(controller.content.shown as? SettingsPageViewController)
        let checkbox = try XCTUnwrap(page.form?.control(for: SettingReference(ProfileKey<Bool>.instantReplay)) as? NSButton)
        let browser = try XCTUnwrap(model.bookmark(withGuid: browserGuid))
        let before = checkbox.state
        iTermProfilePreferences.setObject(NSNumber(value: before == .off), forKey: "Instant Replay",
                                          inProfile: browser, model: model)
        XCTAssertNotEqual(checkbox.state, before)
    }

    /// A placeholder under Profiles opens the classic window with the same profile chosen. (Every
    /// page under Profiles is converted, so this one is made up.)
    func testPlaceholderUnderProfilesOpensTheClassicWindowAtTheProfile() throws {
        let tree: [SettingsCategory] = [
            .category("profiles", "Profiles", profileScoped: true, [
                .page(ProfilesGeneralPage.self),
                SettingsCategory(identifier: "profiles.placeholder", title: "Placeholder",
                                 content: .classic(.pane(.profiles)), icon: nil),
            ]),
        ]
        let controller = SettingsWindowController(tree: tree, persistent: false, search: NoSearch(),
                                                  profileModel: makeModel())
        var opened = [SettingsClassicLocation]()
        controller.openClassic = { opened.append($0) }
        controller.select(identifierPath: ["profiles", "profiles.placeholder"])
        let placeholder = try XCTUnwrap(controller.content.shown as? SettingsPlaceholderViewController)
        _ = placeholder.view
        placeholder.button?.performClick(nil)
        XCTAssertEqual(opened, [.inProfile(terminalGuid, .pane(.profiles))])
    }

    /// Choosing a profile with the keyboard keeps focus in the list; text being edited on the
    /// page is ended (and stored) first.
    func testChoosingAProfileLeavesFocusInTheList() throws {
        let model = makeModel()
        model.addBookmark([KEY_GUID: "other", KEY_NAME: "Other",
                           KEY_CUSTOM_COMMAND: kProfilePreferenceCommandTypeBrowserValue])
        let controller = makeController(model)
        controller.content.profileList.listView?.reloadData()
        controller.content.profileList.select(guid: browserGuid)
        controller.select(identifierPath: ["profiles", ProfilesWebPage.identifier])
        let window = try XCTUnwrap(controller.window)
        let table = try XCTUnwrap(controller.content.profileList.listView?.tableView())
        XCTAssertTrue(window.makeFirstResponder(table))
        controller.content.profileList.select(guid: "other")
        XCTAssertTrue(window.firstResponder === table, "Choosing a profile took focus from the list")

        // A field on the page being edited stops being edited.
        let page = try XCTUnwrap(controller.content.shown as? SettingsPageViewController)
        let slider = try XCTUnwrap(page.form?.control(for: SettingReference(ProfileKey<Double>.browserZoom)))
        let field = try XCTUnwrap(slider.superview?.subviews.compactMap { $0 as? SettingsFormTextField }.first)
        XCTAssertTrue(window.makeFirstResponder(field))
        XCTAssertTrue(page.isEditingHere(window.firstResponder))
        controller.content.profileList.select(guid: browserGuid)
        XCTAssertFalse(page.isEditingHere(window.firstResponder))
    }

    /// When the chosen profile is deleted elsewhere, the default profile is chosen.
    func testDeletingTheChosenProfileChoosesTheDefault() throws {
        let model = makeModel()
        let controller = makeController(model)
        controller.content.profileList.select(guid: browserGuid)
        controller.select(identifierPath: ["profiles", ProfilesWebPage.identifier])
        model.removeProfile(withGuid: browserGuid)
        controller.content.profileList.listView?.reloadData()
        XCTAssertEqual(controller.content.profileGuid, terminalGuid)
        XCTAssertEqual(controller.selectedPlace?.identifier, "profiles.general")
    }

    /// If the chosen profile becomes a terminal profile, Web goes.
    func testAChangeOfTypeUpdatesThePlaces() throws {
        let model = makeModel()
        let controller = makeController(model)
        controller.content.profileList.select(guid: browserGuid)
        controller.select(identifierPath: ["profiles", ProfilesWebPage.identifier])
        let browser = try XCTUnwrap(model.bookmark(withGuid: browserGuid))
        iTermProfilePreferences.setObject("No", forKey: KEY_CUSTOM_COMMAND, inProfile: browser, model: model)
        XCTAssertEqual(controller.selectedPlace?.identifier, "profiles.general")
        XCTAssertFalse(controller.sidebar.isListed(["profiles", ProfilesWebPage.identifier]))
    }

    // MARK: - Sliders

    private func sliderForm(range: ClosedRange<Double>, value: Double)
        -> (SettingsForm, FakeSettingsConditionContext, NSSlider, SettingsFormTextField, NSStepper) {
        let context = FakeSettingsConditionContext()
        let setting = SettingReference(ProfileKey<Double>.transparency)
        context.values[setting] = value
        let nodes: [SettingsNode] = [.row("Settings.Test.Slider", .slider(ProfileKey<Double>.transparency, range: range))]
        let form = SettingsFormRenderer(context: context).render(nodes)
        form.refresh(in: context)
        let slider = form.control(for: setting) as! NSSlider
        let field = slider.superview!.subviews.compactMap { $0 as? SettingsFormTextField }.first!
        let stepper = slider.superview!.subviews.compactMap { $0 as? NSStepper }.first!
        return (form, context, slider, field, stepper)
    }

    func testSliderFieldAndStepperAgree() {
        let (form, context, slider, field, stepper) = sliderForm(range: 5...500, value: 100)
        defer { withExtendedLifetime(form) {} }
        let setting = SettingReference(ProfileKey<Double>.transparency)
        XCTAssertEqual(slider.doubleValue, 100)
        XCTAssertEqual(field.stringValue, "100")
        XCTAssertEqual(stepper.doubleValue, 100)

        slider.doubleValue = 250
        slider.sendAction(slider.action, to: slider.target)
        XCTAssertEqual(context.values[setting] as? Double, 250)
        XCTAssertEqual(field.stringValue, "250")
        XCTAssertEqual(stepper.doubleValue, 250)

        stepper.doubleValue = 251
        stepper.sendAction(stepper.action, to: stepper.target)
        XCTAssertEqual(context.values[setting] as? Double, 251)
        XCTAssertEqual(slider.doubleValue, 251)

        // Typing: stored once it's a number in range.
        func type(_ text: String) {
            field.stringValue = text
            field.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        }
        type("3")
        XCTAssertEqual(context.values[setting] as? Double, 251, "3 is under the range")
        type("30")
        XCTAssertEqual(context.values[setting] as? Double, 30)
        XCTAssertEqual(slider.doubleValue, 30)
        type("30x")
        XCTAssertEqual(context.values[setting] as? Double, 30)
        type("1000")
        XCTAssertEqual(context.values[setting] as? Double, 30)
    }

    /// A range within 0–1 is shown and typed as a percentage.
    func testSliderShowsAFractionAsAPercentage() {
        let (form, context, _, field, stepper) = sliderForm(range: 0...1, value: 0.25)
        defer { withExtendedLifetime(form) {} }
        XCTAssertEqual(field.stringValue, "25")
        XCTAssertEqual(stepper.increment, 0.01)
        field.stringValue = "40"
        field.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        XCTAssertEqual(context.values[SettingReference(ProfileKey<Double>.transparency)] as? Double, 0.4)
    }

    func testSliderValueParsing() {
        XCTAssertEqual(SettingsFormRenderer.sliderValue(in: "12.5", range: 5...500, percentage: false), 12.5)
        XCTAssertNil(SettingsFormRenderer.sliderValue(in: "", range: 5...500, percentage: false))
        XCTAssertNil(SettingsFormRenderer.sliderValue(in: "-10", range: -50...50, percentage: false))
        XCTAssertNil(SettingsFormRenderer.sliderValue(in: "1.2.3", range: 0...500, percentage: false))
        XCTAssertNil(SettingsFormRenderer.sliderValue(in: "501", range: 5...500, percentage: false))
        XCTAssertEqual(SettingsFormRenderer.sliderValue(in: "50", range: 0...1, percentage: true), 0.5)
    }
}
