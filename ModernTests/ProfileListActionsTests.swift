//
//  ProfileListActionsTests.swift
//  ModernTests
//
//  What the buttons and menu under a Settings profile list do (ProfileListActions), which both
//  Settings windows use, and the new window's buttons.
//

import XCTest
@testable import iTerm2SharedARC

@MainActor
final class ProfileListActionsTests: XCTestCase, iTermWarningHandler {
    private var warnings = [String]()
    private var answer = NSApplication.ModalResponse.alertFirstButtonReturn

    override func setUp() {
        super.setUp()
        iTermWarning.setWarningHandler(self)
    }

    override func tearDown() {
        // nil goes back to real alerts.
        _ = (iTermWarning.self as AnyObject).perform(#selector(iTermWarning.setWarningHandler(_:)), with: nil)
        super.tearDown()
    }

    func warningWouldShow(_ alert: NSAlert, identifier: String?) -> NSApplication.ModalResponse {
        warnings.append(alert.informativeText)
        return answer
    }

    private func makeModel() -> ProfileModel {
        let model = ProfileModel(name: "ProfileListActionsTests")!
        model.addBookmark([KEY_GUID: "a", KEY_NAME: "Alpha", KEY_TAGS: ["work"], KEY_SHORTCUT: "A",
                           "Transparency": 0.25])
        model.addBookmark([KEY_GUID: "b", KEY_NAME: "Beta", KEY_HAS_HOTKEY: true])
        model.setDefaultByGuid("a")
        return model
    }

    private func makeActions(_ model: ProfileModel) -> (ProfileListActions, ProfileListView) {
        let listView = ProfileListView(frame: NSRect(x: 0, y: 0, width: 200, height: 300), model: model,
                                       font: nil, profileTypes: .all)!
        return (ProfileListActions(model: model, listView: listView) { nil }, listView)
    }

    func testAddMakesAProfileLikeTheDefaultAndSelectsIt() throws {
        let model = makeModel()
        let (actions, listView) = makeActions(model)
        let guid = actions.addProfile()
        let added = try XCTUnwrap(model.bookmark(withGuid: guid))
        XCTAssertEqual(added[KEY_NAME] as? String, "New Profile")
        XCTAssertEqual((added["Transparency"] as? NSNumber)?.doubleValue, 0.25, "It copies the default profile")
        XCTAssertEqual(added[KEY_TAGS] as? [String], [])
        XCTAssertEqual(added[KEY_SHORTCUT] as? String, "")
        XCTAssertEqual(listView.selectedGuid, guid)
        XCTAssertEqual(model.numberOfBookmarks(), 3)
    }

    func testDuplicateCopiesTheSelectedProfile() throws {
        let model = makeModel()
        let (actions, listView) = makeActions(model)
        listView.selectRow(byGuid: "b")
        actions.duplicateProfile()
        let copyGuid = try XCTUnwrap(listView.selectedGuid)
        XCTAssertNotEqual(copyGuid, "b")
        let copy = try XCTUnwrap(model.bookmark(withGuid: copyGuid))
        XCTAssertEqual(copy[KEY_NAME] as? String, "Copy of Beta")
        XCTAssertEqual(copy[KEY_HAS_HOTKEY] as? Bool, false, "No second hotkey window with the same hotkey")
        XCTAssertEqual(copy[KEY_DEFAULT_BOOKMARK] as? String, "No")
    }

    func testRemoveAsksAndSelectsTheProfileBefore() {
        let model = makeModel()
        let (actions, listView) = makeActions(model)
        listView.selectRow(byGuid: "b")
        XCTAssertTrue(actions.canRemove)

        answer = .alertSecondButtonReturn  // Cancel
        actions.removeProfile()
        XCTAssertNotNil(model.bookmark(withGuid: "b"))
        XCTAssertEqual(warnings, ["Delete profile Beta?"])

        answer = .alertFirstButtonReturn  // Delete
        actions.removeProfile()
        XCTAssertNil(model.bookmark(withGuid: "b"))
        XCTAssertEqual(listView.selectedGuid, "a")
        // The last profile can't be removed.
        XCTAssertFalse(actions.canRemove)
    }

    func testJSON() throws {
        let profile: [AnyHashable: Any] = [KEY_GUID: "a", KEY_NAME: "Alpha", "Transparency": 0.5]
        let json = try ProfileListActions.json(for: profile)
        let parsed = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(parsed[KEY_NAME] as? String, "Alpha")
        let (all, errors) = ProfileListActions.json(forProfiles: [profile, [KEY_GUID: "b", KEY_NAME: "Beta"]])
        XCTAssertEqual(errors, 0)
        let document = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(all.utf8)) as? [String: Any])
        XCTAssertEqual((document["Profiles"] as? [[String: Any]])?.compactMap { $0[KEY_NAME] as? String }, ["Alpha", "Beta"])
    }

    /// Malformed files are rejected before anything is added.
    func testImportRejectsMalformedJSON() throws {
        let (actions, _) = makeActions(makeModel())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: directory)
        }
        let before = ProfileModel.sharedInstance().numberOfBookmarks()
        for (name, text) in [("array", "[1, 2]"),
                             ("noName", #"{"Guid": "x"}"#),
                             // If all-or-nothing broke, this guid can't collide with a real profile.
                             ("badProfiles", #"{"Profiles": [{"Name": "Ok", "Guid": "\#(UUID().uuidString)"}, {"Name": "No guid"}]}"#)] {
            let url = directory.appendingPathComponent(name + ".json")
            try text.write(to: url, atomically: true, encoding: .utf8)
            XCTAssertThrowsError(try actions.importJSONProfiles(from: url), name)
        }
        XCTAssertEqual(ProfileModel.sharedInstance().numberOfBookmarks(), before)
    }

    // MARK: - The new window's buttons

    func testNewWindowListHasTheButtonsAndMenu() throws {
        let model = makeModel()
        let list = SettingsProfileListViewController(model: model)
        _ = list.view
        list.select(guid: "a")
        XCTAssertTrue(list.removeButton.isEnabled)
        XCTAssertTrue(list.actionsButton.isEnabled)
        XCTAssertTrue(list.addButton.isEnabled)
        XCTAssertEqual(list.addButton.accessibilityLabel(), "New Profile")
        XCTAssertEqual(list.removeButton.accessibilityLabel(), "Delete Profile")
        let titles = try XCTUnwrap(list.actionsButton.menu).items.dropFirst().map { $0.isSeparatorItem ? "---" : $0.title }
        XCTAssertEqual(list.actionsButton.menu?.items.first { $0.title == "Duplicate Profile" }?.keyEquivalent, "=")
        XCTAssertEqual(titles, ["Set as Default", "---", "Duplicate Profile", "Bulk Copy from Selected Profile…", "---",
                                "Save Profile as JSON…", "Save All Profiles as JSON…", "---", "Import JSON Profiles…"])

        var chosen = [String?]()
        list.didSelect = { chosen.append($0) }
        list.addButton.performClick(nil)
        XCTAssertEqual(model.numberOfBookmarks(), 3)
        XCTAssertEqual(chosen.last ?? nil, list.selectedGuid)
        XCTAssertNotEqual(list.selectedGuid, "a")

        // Duplicating from the menu.
        let duplicate = try XCTUnwrap(list.actionsButton.menu?.items.first { $0.title == "Duplicate Profile" })
        _ = (duplicate.target as AnyObject).perform(duplicate.action, with: duplicate)
        XCTAssertEqual(model.numberOfBookmarks(), 4)
    }

    func testRemoveIsDisabledForTheLastProfile() {
        let model = ProfileModel(name: "ProfileListActionsTests.one")!
        model.addBookmark([KEY_GUID: "only", KEY_NAME: "Only"])
        let list = SettingsProfileListViewController(model: model)
        _ = list.view
        list.select(guid: "only")
        XCTAssertFalse(list.removeButton.isEnabled)
        // A profile added elsewhere (an import) enables it without a change of selection.
        model.addBookmark([KEY_GUID: "another", KEY_NAME: "Another"])
        NotificationCenter.default.post(name: .reloadAddressBook, object: nil)
        XCTAssertEqual(list.selectedGuid, "only")
        XCTAssertTrue(list.removeButton.isEnabled)
    }
}
