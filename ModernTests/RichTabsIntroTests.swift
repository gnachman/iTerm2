//
//  RichTabsIntroTests.swift
//  ModernTests
//
//  The page that introduces rich tabs, and choosing which profiles to turn
//  them on in.
//

import XCTest
@testable import iTerm2SharedARC

final class RichTabsIntroTests: XCTestCase {
    private func profile(_ guid: String,
                         on: Bool? = nil,
                         dynamic: Bool = false,
                         rewritable: Bool = false) -> [AnyHashable: Any] {
        var result: [AnyHashable: Any] = [KEY_GUID: guid, KEY_NAME: "Name of \(guid)"]
        if let on {
            result[KEY_SHOW_RICH_TAB_CONTENT] = on
        }
        if dynamic {
            result[KEY_DYNAMIC_PROFILE] = true
        }
        if rewritable {
            result[KEY_DYNAMIC_PROFILE_REWRITABLE] = true
        }
        return result
    }

    func testPlanChangesOnlyProfilesWithRichTabsOff() {
        let plan = RichTabsActivation.plan(for: [profile("unset"), profile("off", on: false), profile("on", on: true)])
        XCTAssertEqual(plan, .init(change: ["unset", "off"], unwritable: []))
    }

    // Writing to a dynamic profile that isn't rewritable would be undone the
    // next time it's loaded.
    func testPlanLeavesUnwritableDynamicProfilesAlone() {
        let plan = RichTabsActivation.plan(for: [profile("fixed", dynamic: true),
                                                 profile("rewritable", dynamic: true, rewritable: true),
                                                 profile("fixedButOn", on: true, dynamic: true)])
        XCTAssertEqual(plan, .init(change: ["rewritable"], unwritable: ["Name of fixed"]))
    }

    // Each profile goes back to exactly what it had, and the tab bar to where it was.
    func testRevertRestoresProfilesAndTabPosition() throws {
        let positionKey = try XCTUnwrap(kPreferenceKeyTabPosition)
        let position = iTermPreferences.integer(forKey: positionKey)
        defer { iTermPreferences.setInteger(position, forKey: positionKey) }
        iTermPreferences.setInteger(Int(PSMTabPosition.bottomTab.rawValue), forKey: positionKey)

        let model = try XCTUnwrap(ProfileModel(name: "RichTabsIntroTests"))
        model.addBookmark(profile("unset"))
        model.addBookmark(profile("off", on: false))
        let guids = ["unset", "off"]
        let original = RichTabsOriginalSettings(guids: guids, model: model)
        XCTAssertFalse(original.tabBarWasVertical)

        RichTabsActivation.turnOn(guids: guids, in: model)
        RichTabsOriginalSettings.moveTabsToLeft()
        for guid in guids {
            XCTAssertTrue(RichTabsActivation.isOn(inProfile: try XCTUnwrap(model.bookmark(withGuid: guid))))
        }
        XCTAssertEqual(RichTabsOriginalSettings.currentTabPosition, PSMTabPosition.leftTab)

        original.restore(in: model)
        XCTAssertNil(model.bookmark(withGuid: "unset")?[KEY_SHOW_RICH_TAB_CONTENT])
        XCTAssertEqual(model.bookmark(withGuid: "off")?[KEY_SHOW_RICH_TAB_CONTENT] as? Bool, false)
        XCTAssertEqual(RichTabsOriginalSettings.currentTabPosition, PSMTabPosition.bottomTab)
    }

    // There's nothing to offer when the tabs are already in a vertical list.
    func testFollowUpOffersLeftSideOnlyForHorizontalTabs() throws {
        let positionKey = try XCTUnwrap(kPreferenceKeyTabPosition)
        let position = iTermPreferences.integer(forKey: positionKey)
        defer { iTermPreferences.setInteger(position, forKey: positionKey) }
        let model = try XCTUnwrap(ProfileModel(name: "RichTabsIntroTests"))

        func buttonCount(_ position: PSMTabPosition) throws -> Int {
            iTermPreferences.setInteger(Int(position.rawValue), forKey: positionKey)
            let controller = RichTabsFollowUpWindowController(
                profileGUID: "", original: RichTabsOriginalSettings(guids: [], model: model), model: model, completion: nil)
            func count(_ view: NSView) -> Int {
                return (view is NSButton ? 1 : 0) + view.subviews.reduce(0) { $0 + count($1) }
            }
            return count(try XCTUnwrap(controller.window?.contentView))
        }
        XCTAssertEqual(try buttonCount(PSMTabPosition.topTab), 3)
        XCTAssertEqual(try buttonCount(PSMTabPosition.leftTab), 2)
        XCTAssertEqual(try buttonCount(PSMTabPosition.rightTab), 2)
    }

    // Writes a dynamic profile to a temporary folder and loads it. Returns the
    // path to its file.
    private func loadDynamicProfile(guid: String, rewritable: Bool, on: Bool? = nil) throws -> String {
        var profile: [String: Any] = [KEY_GUID: guid,
                                      KEY_NAME: "Dynamic \(guid)",
                                      KEY_DYNAMIC_PROFILE_REWRITABLE: rewritable]
        if let on {
            profile[KEY_SHOW_RICH_TAB_CONTENT] = on
        }
        return try loadDynamicProfiles([profile])
    }

    private func loadDynamicProfiles(_ profiles: [[String: Any]]) throws -> String {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("RichTabsIntroTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let manager = try XCTUnwrap(iTermDynamicProfileManager.sharedInstance())
        // Teardown blocks run last to first, so this reload uses the original folder.
        addTeardownBlock {
            manager.reloadDynamicProfiles()
            try FileManager.default.removeItem(at: folder)
        }
        pinAdvancedSetting("DynamicProfilesPath", to: folder.path)
        let file = folder.appendingPathComponent("profiles.json")
        try JSONSerialization.data(withJSONObject: ["Profiles": profiles]).write(to: file)
        manager.reloadDynamicProfiles()
        for profile in profiles {
            XCTAssertNotNil(ProfileModel.sharedInstance()?.bookmark(withGuid: profile[KEY_GUID] as? String))
        }
        return file.path
    }

    private func profileOnDisk(_ path: String) throws -> [AnyHashable: Any] {
        let profiles = iTermDynamicProfileManager.sharedInstance()?.profiles(inFile: path, fileType: nil)
        return try XCTUnwrap(profiles?.first)
    }

    // Sets or removes the default profile's value for the rest of the test.
    // Dynamic profiles here inherit from that profile.
    private func setRichTabsInDefaultProfile(_ value: Bool?) throws {
        let model = try XCTUnwrap(ProfileModel.sharedInstance())
        let guid = try XCTUnwrap(model.defaultProfile()?[KEY_GUID] as? String)
        func set(_ value: Any?) {
            guard let profile = model.bookmark(withGuid: guid) else {
                return
            }
            model.setObject(value, forKey: KEY_SHOW_RICH_TAB_CONTENT, inBookmark: profile)
        }
        let saved = model.bookmark(withGuid: guid)?[KEY_SHOW_RICH_TAB_CONTENT]
        addTeardownBlock { set(saved) }
        set(value)
    }

    // Otherwise rich tabs would come back on when the file is next loaded.
    func testRevertRemovesKeyFromDynamicProfileFile() throws {
        for inherited in [nil, false] as [Bool?] {
            try setRichTabsInDefaultProfile(inherited)
            let guid = "RichTabsIntroTests-\(UUID().uuidString)"
            let path = try loadDynamicProfile(guid: guid, rewritable: true)
            let model = try XCTUnwrap(ProfileModel.sharedInstance())
            let original = RichTabsOriginalSettings(guids: [guid], model: model)

            RichTabsActivation.turnOn(guids: [guid], in: model)
            XCTAssertEqual(try profileOnDisk(path)[KEY_SHOW_RICH_TAB_CONTENT] as? Bool, true)

            original.restore(in: model)
            XCTAssertNil(try profileOnDisk(path)[KEY_SHOW_RICH_TAB_CONTENT])
            iTermDynamicProfileManager.sharedInstance()?.reloadDynamicProfiles()
            XCTAssertFalse(RichTabsActivation.isOn(guid: guid))
        }
    }

    // The file says only what the profile doesn't inherit, even though the
    // profile is changed before its parent.
    func testRevertWithParentLeavesDynamicProfileFileAlone() throws {
        try setRichTabsInDefaultProfile(false)
        let guid = "RichTabsIntroTests-\(UUID().uuidString)"
        let path = try loadDynamicProfile(guid: guid, rewritable: true)
        let model = try XCTUnwrap(ProfileModel.sharedInstance())
        let parent = try XCTUnwrap(model.defaultProfile()?[KEY_GUID] as? String)
        let guids = [guid, parent]
        let original = RichTabsOriginalSettings(guids: guids, model: model)

        RichTabsActivation.turnOn(guids: guids, in: model)
        XCTAssertNil(try profileOnDisk(path)[KEY_SHOW_RICH_TAB_CONTENT])
        original.restore(in: model)
        XCTAssertNil(try profileOnDisk(path)[KEY_SHOW_RICH_TAB_CONTENT])
        XCTAssertFalse(RichTabsActivation.isOn(guid: guid))
    }

    // Chooses the first button in every alert.
    private final class WarningHandler: NSObject, iTermWarningHandler {
        var identifiers = [String?]()
        var text = [String]()
        var silenceable = [Bool]()

        func warningWouldShow(_ alert: NSAlert, identifier: String?) -> NSApplication.ModalResponse {
            identifiers.append(identifier)
            text.append(alert.messageText + "\n" + alert.informativeText)
            silenceable.append(alert.showsSuppressionButton)
            return .alertFirstButtonReturn
        }
    }

    private func handleWarnings() -> WarningHandler {
        let handler = WarningHandler()
        let saved = iTermWarning.warningHandler()
        iTermWarning.setWarningHandler(handler)
        addTeardownBlock { iTermWarning.setWarningHandler(saved) }
        return handler
    }

    private final class Revealed {
        var guids = [String]()
    }

    // Records which profiles' settings would be revealed instead of opening Settings.
    private func recordRevealed() -> Revealed {
        let revealed = Revealed()
        let saved = RichTabsFollowUpWindowController.revealSetting
        RichTabsFollowUpWindowController.revealSetting = { revealed.guids.append($0) }
        addTeardownBlock { RichTabsFollowUpWindowController.revealSetting = saved }
        return revealed
    }

    private func descendants<T: NSView>(_ type: T.Type, of view: NSView?) -> [T] {
        guard let view else {
            return []
        }
        return [view as? T].compactMap { $0 } + view.subviews.flatMap { descendants(type, of: $0) }
    }

    private func click(_ action: String, in window: NSWindow?) throws {
        let button = try XCTUnwrap(descendants(NSButton.self, of: window?.contentView).first {
            $0.action == NSSelectorFromString(action)
        })
        button.performClick(nil)
    }

    private func drainMainQueue() {
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 10)
    }

    private func turnOnAllProfiles() throws {
        let controller = RichTabsIntroWindowController(profileGUID: nil, completion: nil)
        let popUp = try XCTUnwrap(descendants(NSPopUpButton.self, of: controller.window?.contentView).first)
        popUp.selectItem(at: 0)
        XCTAssertNil(popUp.selectedItem?.representedObject)
        try click("turnOn:", in: controller.window)
    }

    // A dynamic profile that can't be written still gets rich tabs when its
    // parent does, so it isn't reported as skipped.
    func testAllProfilesIncludesDynamicProfilesThatInherit() throws {
        try setRichTabsInDefaultProfile(nil)
        let guid = "RichTabsIntroTests-\(UUID().uuidString)"
        _ = try loadDynamicProfile(guid: guid, rewritable: false)
        let handler = handleWarnings()
        let revealed = recordRevealed()

        try turnOnAllProfiles()
        XCTAssertTrue(RichTabsActivation.isOn(guid: guid))
        XCTAssertEqual(handler.text, [])

        try click("revert:", in: RichTabsFollowUpWindowController.current?.window)
        XCTAssertFalse(RichTabsActivation.isOn(guid: guid))
        drainMainQueue()
        XCTAssertEqual(revealed.guids, [])
    }

    func testAllProfilesReportsDynamicProfilesThatStayOff() throws {
        try setRichTabsInDefaultProfile(nil)
        let guid = "RichTabsIntroTests-\(UUID().uuidString)"
        _ = try loadDynamicProfile(guid: guid, rewritable: false, on: false)
        let handler = handleWarnings()
        _ = recordRevealed()

        try turnOnAllProfiles()
        XCTAssertFalse(RichTabsActivation.isOn(guid: guid))
        XCTAssertEqual(handler.text.count, 1)
        XCTAssertTrue(handler.text.first?.contains("Dynamic \(guid)") ?? false)
        try click("revert:", in: RichTabsFollowUpWindowController.current?.window)
    }

    // It says so when a dynamic profile's file can't be changed.
    func testTurnOnReportsUnwritableFile() throws {
        try setRichTabsInDefaultProfile(nil)
        let guid = "RichTabsIntroTests-\(UUID().uuidString)"
        let path = try loadDynamicProfile(guid: guid, rewritable: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: path)
        let handler = handleWarnings()
        let controller = RichTabsIntroWindowController(profileGUID: guid, completion: nil)

        try click("turnOn:", in: controller.window)
        XCTAssertEqual(handler.identifiers, ["NoSyncDynamicProfileChangeWillBeLost",
                                             "NoSyncCouldNotMarkDynamicProfileRewritable"])
        XCTAssertEqual(handler.silenceable, [false, false])
        XCTAssertTrue(handler.text.last?.contains(path) ?? false)
        XCTAssertFalse(RichTabsActivation.isOn(guid: guid))
        XCTAssertNil(RichTabsFollowUpWindowController.current)
    }

    // The child is first in the file, but it inherits from the other one.
    func testAllProfilesIncludesNestedDynamicProfiles() throws {
        try setRichTabsInDefaultProfile(nil)
        let parent = "RichTabsIntroTests-parent-\(UUID().uuidString)"
        let child = "RichTabsIntroTests-child-\(UUID().uuidString)"
        _ = try loadDynamicProfiles([[KEY_GUID: child, KEY_NAME: child, KEY_DYNAMIC_PROFILE_PARENT_GUID: parent],
                                     [KEY_GUID: parent, KEY_NAME: parent]])
        let handler = handleWarnings()
        _ = recordRevealed()

        try turnOnAllProfiles()
        XCTAssertTrue(RichTabsActivation.isOn(guid: parent))
        XCTAssertTrue(RichTabsActivation.isOn(guid: child))
        XCTAssertEqual(handler.text, [])

        try click("revert:", in: RichTabsFollowUpWindowController.current?.window)
        XCTAssertFalse(RichTabsActivation.isOn(guid: parent))
        XCTAssertFalse(RichTabsActivation.isOn(guid: child))
    }

    func testDynamicProfileOrder() {
        func order(_ profiles: [[AnyHashable: Any]], defaultGUID: String? = nil) -> [String?] {
            return DynamicProfileOrder.parentsFirst(profiles, defaultProfileGUID: defaultGUID).map { $0[KEY_GUID] as? String }
        }
        func child(_ guid: String, parentGUID: String? = nil, parentName: String? = nil) -> [AnyHashable: Any] {
            var result = profile(guid)
            result[KEY_DYNAMIC_PROFILE_PARENT_GUID] = parentGUID
            result[KEY_DYNAMIC_PROFILE_PARENT_NAME] = parentName
            return result
        }
        XCTAssertEqual(order([profile("a"), profile("b"), profile("c")]), ["a", "b", "c"])
        XCTAssertEqual(order([child("a", parentGUID: "b"), child("b", parentName: "Name of c"), profile("c")]), ["c", "b", "a"])
        XCTAssertEqual(order([profile("a"), profile("b")], defaultGUID: "b"), ["b", "a"])
        XCTAssertEqual(order([child("a", parentGUID: "regular"), profile("b")]), ["a", "b"])
        // Nothing is lost when there's no right order.
        XCTAssertEqual(order([child("a", parentGUID: "b"), child("b", parentGUID: "a"), child("c", parentGUID: "c")]), ["b", "a", "c"])
    }

    private func makeParent() -> NSWindow {
        let parent = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 700, height: 500),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        parent.orderFront(nil)
        return parent
    }

    // Settings opens after the user is done with the window that led here.
    func testRevealsSettingOnceEverythingIsClosed() throws {
        try setRichTabsInDefaultProfile(true)
        let model = try XCTUnwrap(ProfileModel.sharedInstance())
        let guid = try XCTUnwrap(model.defaultProfile()?[KEY_GUID] as? String)
        let original = RichTabsOriginalSettings(guids: [], model: model)
        let revealed = recordRevealed()

        RichTabsFollowUpWindowController.present(over: nil, profileGUID: guid, original: original, model: model, completion: nil)
        drainMainQueue()
        XCTAssertEqual(revealed.guids, [])
        try click("done:", in: RichTabsFollowUpWindowController.current?.window)
        drainMainQueue()
        XCTAssertEqual(revealed.guids, [guid])

        let parent = makeParent()
        RichTabsFollowUpWindowController.present(over: parent, profileGUID: guid, original: original, model: model, completion: nil)
        try click("done:", in: RichTabsFollowUpWindowController.current?.window)
        drainMainQueue()
        XCTAssertEqual(revealed.guids, [guid])
        parent.close()
        drainMainQueue()
        XCTAssertEqual(revealed.guids, [guid, guid])
    }

    // Such as What's New, where you can turn on rich tabs in one profile and
    // then another.
    func testRevealsOnlyTheLastSetting() throws {
        try setRichTabsInDefaultProfile(true)
        let model = try XCTUnwrap(ProfileModel.sharedInstance())
        let first = try XCTUnwrap(model.defaultProfile()?[KEY_GUID] as? String)
        let second = "RichTabsIntroTests-\(UUID().uuidString)"
        _ = try loadDynamicProfile(guid: second, rewritable: false, on: true)
        let original = RichTabsOriginalSettings(guids: [], model: model)
        let revealed = recordRevealed()
        let parent = makeParent()
        for guid in [first, second] {
            RichTabsFollowUpWindowController.present(over: parent, profileGUID: guid, original: original, model: model, completion: nil)
            try click("done:", in: RichTabsFollowUpWindowController.current?.window)
        }
        parent.close()
        drainMainQueue()
        XCTAssertEqual(revealed.guids, [second])
    }

    // The window that opens at launch may still be open when the Claude Code
    // installer asks for one. The installer needs to know how it ended.
    func testOpenWindowMovesToNewParent() throws {
        let key = RichTabsIntroWindowController.hasBeenShownKey
        let shown = iTermUserDefaults.userDefaults().object(forKey: key)
        defer { iTermUserDefaults.userDefaults().set(shown, forKey: key) }
        let guid = try XCTUnwrap(ProfileModel.sharedInstance()?.defaultProfile()?[KEY_GUID] as? String)
        let revealed = recordRevealed()

        // Move it before turning on rich tabs, and then after.
        for movesFollowUp in [false, true] {
            revealed.guids = []
            try setRichTabsInDefaultProfile(nil)
            var firstResults = [Bool]()
            var results = [Bool]()
            RichTabsIntroWindowController.present(over: nil, profileGUID: guid) { firstResults.append($0) }
            let standalone = try XCTUnwrap(RichTabsIntroWindowController.current?.window)
            if movesFollowUp {
                try click("turnOn:", in: standalone)
            }
            let parent = makeParent()
            RichTabsIntroWindowController.present(over: parent, profileGUID: guid) { results.append($0) }
            XCTAssertNotNil(parent.attachedSheet)
            XCTAssertFalse(standalone.isVisible)
            if !movesFollowUp {
                try click("turnOn:", in: parent.attachedSheet)
            }
            XCTAssertEqual(results, [])
            let followUp = try XCTUnwrap(RichTabsFollowUpWindowController.current?.window)
            XCTAssertTrue(followUp.sheetParent === parent)
            try click("done:", in: followUp)
            drainMainQueue()
            XCTAssertEqual(results, [true])
            XCTAssertEqual(firstResults, [true])
            XCTAssertEqual(revealed.guids, [])
            parent.close()
            drainMainQueue()
            XCTAssertEqual(revealed.guids, [guid])
        }
    }

    // AppKit doesn't end a sheet when its parent closes.
    func testClosingParentFinishesSheets() throws {
        try setRichTabsInDefaultProfile(true)
        let model = try XCTUnwrap(ProfileModel.sharedInstance())
        let guid = try XCTUnwrap(model.defaultProfile()?[KEY_GUID] as? String)
        let revealed = recordRevealed()
        let key = RichTabsIntroWindowController.hasBeenShownKey
        let shown = iTermUserDefaults.userDefaults().object(forKey: key)
        defer { iTermUserDefaults.userDefaults().set(shown, forKey: key) }

        var results = [Bool]()
        let introParent = makeParent()
        RichTabsIntroWindowController.present(over: introParent, profileGUID: guid) { results.append($0) }
        XCTAssertNotNil(introParent.attachedSheet)
        introParent.close()
        XCTAssertEqual(results, [false])
        XCTAssertNil(introParent.attachedSheet)

        let followUpParent = makeParent()
        RichTabsFollowUpWindowController.present(over: followUpParent,
                                                 profileGUID: guid,
                                                 original: RichTabsOriginalSettings(guids: [], model: model),
                                                 model: model) { results.append($0) }
        XCTAssertNotNil(RichTabsFollowUpWindowController.current)
        followUpParent.close()
        XCTAssertEqual(results, [false, true])
        XCTAssertNil(RichTabsFollowUpWindowController.current)
        XCTAssertNil(followUpParent.attachedSheet)
        drainMainQueue()
        XCTAssertEqual(revealed.guids, [guid])
    }

    // One click on Turn On is enough, even though marking the profile as
    // rewritable only changes its file.
    func testTurnOnAfterMarkingDynamicProfileRewritable() throws {
        try setRichTabsInDefaultProfile(nil)
        let guid = "RichTabsIntroTests-\(UUID().uuidString)"
        let path = try loadDynamicProfile(guid: guid, rewritable: false)
        let handler = handleWarnings()
        let revealed = recordRevealed()

        let controller = RichTabsIntroWindowController(profileGUID: guid, completion: nil)
        try click("turnOn:", in: controller.window)

        XCTAssertEqual(handler.identifiers, ["NoSyncDynamicProfileChangeWillBeLost"])
        // A remembered Cancel would make the button do nothing.
        XCTAssertEqual(handler.silenceable, [false])
        XCTAssertTrue(RichTabsActivation.isOn(guid: guid))
        let onDisk = try profileOnDisk(path)
        XCTAssertEqual(onDisk[KEY_SHOW_RICH_TAB_CONTENT] as? Bool, true)
        XCTAssertEqual(onDisk[KEY_DYNAMIC_PROFILE_REWRITABLE] as? Bool, true)

        RichTabsFollowUpWindowController.current?.window?.close()
        drainMainQueue()
        XCTAssertEqual(revealed.guids, [guid])
    }

    // A window can follow a profile that was deleted. Selecting nothing would
    // leave All Profiles selected.
    func testDeletedProfileFallsBackToDefaultProfile() throws {
        let model = try XCTUnwrap(ProfileModel(name: "RichTabsIntroTests"))
        model.addBookmark(profile("default"))
        model.addBookmark(profile("other"))
        model.setDefaultByGuid("default")
        XCTAssertEqual(RichTabsIntroWindowController.existingProfileGUID("other", in: model), "other")
        XCTAssertEqual(RichTabsIntroWindowController.existingProfileGUID("deleted", in: model), "default")
        XCTAssertEqual(RichTabsIntroWindowController.existingProfileGUID(nil, in: model), "default")

        let controller = RichTabsIntroWindowController(profileGUID: "deleted", completion: nil)
        let popUp = descendants(NSPopUpButton.self, of: controller.window?.contentView).first
        let selected = popUp?.selectedItem?.representedObject as? String
        XCTAssertNotNil(selected)
        XCTAssertEqual(selected, ProfileModel.sharedInstance()?.defaultProfile()?[KEY_GUID] as? String)
    }

    func testUnknownProfileIsNotOn() {
        XCTAssertFalse(RichTabsActivation.isOn(guid: nil))
        XCTAssertFalse(RichTabsActivation.isOn(guid: "no such profile"))
    }

    // Existing users see it once. New users never do, even on their second launch.
    func testPresentsAtLaunchOnceForExistingUsers() {
        let key = RichTabsIntroWindowController.hasBeenShownKey
        let defaults = iTermUserDefaults.userDefaults()
        let shown = defaults.object(forKey: key)
        defer { defaults.set(shown, forKey: key) }

        for version in ["3.5.14", "3.6.2", "3.7.10beta3", "3.7.dev"] {
            defaults.removeObject(forKey: key)
            XCTAssertTrue(RichTabsIntroWindowController.shouldPresentAtLaunch(previousVersion: version, aiAllowed: true), version)
            RichTabsIntroWindowController.suppressAtLaunch()
            XCTAssertFalse(RichTabsIntroWindowController.shouldPresentAtLaunch(previousVersion: version, aiAllowed: true), version)
        }

        defaults.removeObject(forKey: key)
        XCTAssertFalse(RichTabsIntroWindowController.shouldPresentAtLaunch(previousVersion: nil, aiAllowed: true))
        XCTAssertFalse(RichTabsIntroWindowController.shouldPresentAtLaunch(previousVersion: "3.7.0", aiAllowed: true))
    }

    // Nothing is recorded, so it can still be shown if AI becomes allowed.
    func testDoesNotPresentAtLaunchWhenAIIsDisabled() {
        let key = RichTabsIntroWindowController.hasBeenShownKey
        let defaults = iTermUserDefaults.userDefaults()
        let shown = defaults.object(forKey: key)
        defer { defaults.set(shown, forKey: key) }

        defaults.removeObject(forKey: key)
        XCTAssertFalse(RichTabsIntroWindowController.shouldPresentAtLaunch(previousVersion: "3.7.0", aiAllowed: false))
        XCTAssertTrue(RichTabsIntroWindowController.shouldPresentAtLaunch(previousVersion: "3.7.0", aiAllowed: true))

        // Someone new to iTerm2 is still recorded as new.
        XCTAssertFalse(RichTabsIntroWindowController.shouldPresentAtLaunch(previousVersion: nil, aiAllowed: false))
        XCTAssertFalse(RichTabsIntroWindowController.shouldPresentAtLaunch(previousVersion: "3.7.0", aiAllowed: true))
    }

    // Every page of the What's New window, including this one, has a dot.
    func testWhatsNewHasADotForEveryPage() throws {
        // Loading the window records that it was shown.
        let key = "NoSyncOnboardingWindowHasBeenShown34"
        let defaults = iTermUserDefaults.userDefaults()
        let shown = defaults.object(forKey: key)
        defer { defaults.set(shown, forKey: key) }

        // By name because its header isn't visible to Swift.
        let name = "iTermOnboardingWindowController"
        let controllerClass = try XCTUnwrap(NSClassFromString(name) as? NSWindowController.Type)
        let controller = controllerClass.init(windowNibName: name)
        let window = try XCTUnwrap(controller.window)
        defer { window.orderOut(nil) }
        XCTAssertFalse(window.isVisible, "Loading the nib should not show the panel until explicitly presented")
        XCTAssertFalse(window.isKeyWindow)
        let pages = try XCTUnwrap((controller.value(forKey: "_pageController") as? NSPageController)?.arrangedObjects)
        let dots = try XCTUnwrap(controller.value(forKey: "_pageIndicators") as? [NSView])
        XCTAssertEqual(pages.count, 6)
        XCTAssertEqual(Set(dots).count, pages.count)
    }

    func testButtonCallsHandler() throws {
        var calls = 0
        let view = RichTabsIntroView(turnOnHandler: { calls += 1 })
        let button = try XCTUnwrap(view.subviews.compactMap { $0 as? NSButton }.first)
        button.performClick(nil)
        XCTAssertEqual(calls, 1)
        XCTAssertFalse(RichTabsIntroView(turnOnHandler: nil).subviews.contains { $0 is NSButton })
    }

    // The description and button stay inside the page and don't overlap.
    func testContentFits() {
        let view = RichTabsIntroView(turnOnHandler: {})
        for (index, subview) in view.subviews.enumerated() {
            XCTAssertTrue(view.bounds.contains(subview.frame), "\(subview)")
            for other in view.subviews[(index + 1)...] {
                XCTAssertFalse(subview.frame.intersects(other.frame), "\(subview) overlaps \(other)")
            }
        }
        for field in view.subviews.compactMap({ $0 as? NSTextField }) {
            let needed = field.sizeThatFits(NSSize(width: field.frame.width, height: .greatestFiniteMagnitude))
            XCTAssertLessThanOrEqual(needed.height, field.frame.height, field.stringValue)
        }
    }

    // The description fits its space in every translation, with the path to
    // the setting in the longer of its usual forms.
    func testDescriptionFitsInEveryLanguage() throws {
        let field = try XCTUnwrap(RichTabsIntroView(turnOnHandler: nil).subviews
            .compactMap { $0 as? NSTextField }
            .min { $0.frame.minY < $1.frame.minY })
        var checked = 0
        for language in Bundle.main.localizations {
            guard let path = Bundle.main.path(forResource: language, ofType: "lproj"),
                  let format = Bundle(path: path)?.localizedString(forKey: "RichTabsIntro.Detail", value: "", table: nil),
                  format.contains("%@") else {
                continue
            }
            checked += 1
            field.stringValue = format.replacingOccurrences(of: "%@", with: "Settings › Profiles › Windows & Tabs")
            let needed = field.sizeThatFits(NSSize(width: field.frame.width, height: .greatestFiniteMagnitude))
            XCTAssertLessThanOrEqual(needed.height, field.frame.height, language)
        }
        XCTAssertGreaterThan(checked, 1)
    }
}
