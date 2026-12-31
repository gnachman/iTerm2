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
    /// The keys under which the shared profile model saves itself in the test host's user
    /// defaults, which every test host reads at launch.
    private static let savedProfileKeys = [KEY_NEW_BOOKMARKS, KEY_DEFAULT_GUID, KEY_DEFAULT_BROWSER_GUID,
                                           "NoSyncSortedGUIDs"]
    private var savedDefaults = [String: Any]()
    private var savedProfiles = [[AnyHashable: Any]]()
    private var savedDefaultGuid: String?

    override func setUp() {
        super.setUp()
        iTermWarning.setWarningHandler(self)
        // Importing adds to the shared model and saves it, so both are put back afterwards.
        let defaults = iTermUserDefaults.userDefaults()
        savedDefaults = [:]
        for key in Self.savedProfileKeys {
            savedDefaults[key] = defaults.object(forKey: key)
        }
        guard let model = ProfileModel.sharedInstance() else {
            XCTFail("There is no shared profile model")
            return
        }
        savedProfiles = model.bookmarks() ?? []
        savedDefaultGuid = model.defaultBookmark()?[KEY_GUID] as? String
    }

    override func tearDown() {
        // nil goes back to real alerts.
        _ = (iTermWarning.self as AnyObject).perform(#selector(iTermWarning.setWarningHandler(_:)), with: nil)
        restoreSharedModel()
        super.tearDown()
    }

    /// Puts the shared model back as it was in setUp, in memory and in user defaults, so later
    /// tests in this host and later test hosts see what they would have without this test.
    private func restoreSharedModel() {
        guard let model = ProfileModel.sharedInstance() else {
            XCTFail("There is no shared profile model")
            return
        }
        let currentDefaultGuid = model.defaultBookmark()?[KEY_GUID] as? String
        if !((model.bookmarks() ?? []) as NSArray).isEqual(to: savedProfiles) || currentDefaultGuid != savedDefaultGuid {
            // Removing all profiles, unlike removing one, never copies a profile's tags, so it
            // works even when a profile with bad tags was left behind.
            model.removeAllBookmarks()
            for profile in savedProfiles {
                model.addBookmark(profile)
            }
            if let savedDefaultGuid {
                model.setDefaultByGuid(savedDefaultGuid)
            }
        }
        let defaults = iTermUserDefaults.userDefaults()
        for key in Self.savedProfileKeys {
            if let value = savedDefaults[key] {
                defaults.set(value, forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
        }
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

    /// Adding or duplicating a profile saves the model, so the new profile survives quitting even
    /// if nothing else is edited first.
    func testAddAndDuplicateSaveTheModel() throws {
        let model = try XCTUnwrap(SaveRecordingProfileModel(name: "ProfileListActionsTests"))
        model.addBookmark([KEY_GUID: "a", KEY_NAME: "Alpha"])
        model.setDefaultByGuid("a")
        let (actions, listView) = makeActions(model)

        model.savedGuids = []
        let added = actions.addProfile()
        XCTAssertEqual(model.savedGuids, [["a", added]])

        listView.selectRow(byGuid: "a")
        model.savedGuids = []
        actions.duplicateProfile()
        let copy = try XCTUnwrap(listView.selectedGuid)
        XCTAssertEqual(model.savedGuids, [["a", added, copy]])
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

    /// ProfileModel copies a profile's Tags with -[NSArray initWithArray:] when the profile is
    /// added, which raises for anything that is not an array, and the app crashes on exceptions. A
    /// file holding such a profile, or one whose Tags array holds something other than strings, is
    /// rejected before anything is added. A profile with a valid Tags array is imported with its
    /// tags as they were. A Tags of null means no tags, which testImportTreatsANullTagsAsNoTags
    /// covers.
    func testImportChecksTags() throws {
        let (actions, _) = makeActions(makeModel())
        let model = try XCTUnwrap(ProfileModel.sharedInstance())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: directory)
        }
        // tearDown puts the shared model and its saved copy back as they were. Without the fix an
        // import can raise partway and leave a profile with bad tags in the model; the valid file
        // is imported first so that its save never includes such a profile.
        let before = model.numberOfBookmarks()

        let goodGuid = UUID().uuidString
        let goodURL = directory.appendingPathComponent("good.json")
        try #"{"Profiles": [{"Name": "Tagged", "Guid": "\#(goodGuid)", "Tags": ["work", "home"]}]}"#
            .write(to: goodURL, atomically: true, encoding: .utf8)
        XCTAssertNoThrow(try actions.importJSONProfiles(from: goodURL))
        XCTAssertEqual(model.bookmark(withGuid: goodGuid)?[KEY_TAGS] as? [String], ["work", "home"])
        model.removeProfile(withGuid: goodGuid)

        for (name, tags) in [("mixed", #"["work", 1]"#),
                             ("string", #""work""#),
                             ("number", "7"),
                             ("dictionary", #"{"a": "b"}"#)] {
            for (form, template) in [("single", #"{"Name": "Bad", "Guid": "GUID", "Tags": TAGS}"#),
                                     ("list", #"{"Profiles": [{"Name": "Bad", "Guid": "GUID", "Tags": TAGS}]}"#)] {
                let guid = UUID().uuidString
                let url = directory.appendingPathComponent("\(name)-\(form).json")
                try template.replacingOccurrences(of: "GUID", with: guid)
                    .replacingOccurrences(of: "TAGS", with: tags)
                    .write(to: url, atomically: true, encoding: .utf8)
                var threw = false
                let exception = ObjCTryImpl {
                    do {
                        try actions.importJSONProfiles(from: url)
                    } catch {
                        threw = true
                    }
                }
                XCTAssertNil(exception, "\(name) \(form)")
                XCTAssertTrue(threw, "\(name) \(form)")
                XCTAssertNil(model.bookmark(withGuid: guid), "\(name) \(form)")
            }
        }
        XCTAssertEqual(model.numberOfBookmarks(), before)
    }

    /// Imports the file at `url` the way the Import JSON Profiles menu item does, returning the
    /// Objective-C exception it raised, if any, and whether it threw a Swift error.
    private func importCatchingExceptions(_ actions: ProfileListActions, _ url: URL) -> (exception: (any Error)?, threw: Bool) {
        var threw = false
        let exception = ObjCTryImpl {
            do {
                try actions.importJSONProfiles(from: url)
            } catch {
                threw = true
            }
        }
        return (exception, threw)
    }

    /// A JSON null means the value is absent, and user defaults refuse to store NSNull, so a
    /// profile that kept one could not be saved. Imported profiles lose every null, at the top
    /// level, inside a nested dictionary and inside an array, keep everything else, and are saved.
    func testImportRemovesNulls() throws {
        let (actions, _) = makeActions(makeModel())
        let model = try XCTUnwrap(ProfileModel.sharedInstance())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: directory)
        }
        // tearDown puts the shared model and its saved copy back as they were.
        let profile = #"{"Name": "Nulls", "Guid": "GUID", "Badge Text": null, "#
            + #""Ansi 0 Color": {"Red Component": 0.5, "Alpha Component": null}, "#
            + #""Bound Hosts": ["a", null, "b"], "Working Directory": "/kept"}"#
        for (form, template) in [("single", profile),
                                 ("list", #"{"Profiles": [PROFILE]}"#.replacingOccurrences(of: "PROFILE", with: profile))] {
            let guid = UUID().uuidString
            let url = directory.appendingPathComponent("\(form).json")
            try template.replacingOccurrences(of: "GUID", with: guid).write(to: url, atomically: true, encoding: .utf8)
            let (exception, threw) = importCatchingExceptions(actions, url)
            XCTAssertNil(exception, form)
            XCTAssertFalse(threw, form)

            let imported = try XCTUnwrap(model.bookmark(withGuid: guid) as? [String: Any], form)
            let saved = (iTermUserDefaults.userDefaults().array(forKey: KEY_NEW_BOOKMARKS) as? [[String: Any]])?
                .first { $0[KEY_GUID] as? String == guid }
            XCTAssertNotNil(saved, "\(form): the profile was not saved")
            for (place, result) in [("model", imported)] + (saved.map { [("saved", $0)] } ?? []) {
                let what = "\(form) \(place)"
                XCTAssertEqual(result[KEY_NAME] as? String, "Nulls", what)
                XCTAssertNil(result["Badge Text"], what)
                XCTAssertEqual(result["Working Directory"] as? String, "/kept", what)
                let color = try XCTUnwrap(result["Ansi 0 Color"] as? [String: Any], what)
                XCTAssertEqual(color["Red Component"] as? Double, 0.5, what)
                XCTAssertNil(color["Alpha Component"], what)
                XCTAssertEqual(result["Bound Hosts"] as? [String], ["a", "b"], what)
            }
        }
    }

    /// A Tags of null is absent, like any other null, so the profile is imported without tags,
    /// as a Dynamic Profile with a null Tags is. ProfileModel gives a profile added without Tags
    /// an empty list.
    func testImportTreatsANullTagsAsNoTags() throws {
        let (actions, _) = makeActions(makeModel())
        let model = try XCTUnwrap(ProfileModel.sharedInstance())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: directory)
        }
        // tearDown puts the shared model and its saved copy back as they were.
        for (form, template) in [("single", #"{"Name": "No tags", "Guid": "GUID", "Tags": null}"#),
                                 ("list", #"{"Profiles": [{"Name": "No tags", "Guid": "GUID", "Tags": null}]}"#)] {
            let guid = UUID().uuidString
            let url = directory.appendingPathComponent("\(form).json")
            try template.replacingOccurrences(of: "GUID", with: guid).write(to: url, atomically: true, encoding: .utf8)
            let (exception, threw) = importCatchingExceptions(actions, url)
            XCTAssertNil(exception, form)
            XCTAssertFalse(threw, form)
            let imported = try XCTUnwrap(model.bookmark(withGuid: guid), form)
            XCTAssertEqual(imported[KEY_NAME] as? String, "No tags", form)
            XCTAssertEqual(imported[KEY_TAGS] as? [String], [], form)
        }
    }

    /// A profile whose Name is null has no name once its nulls are removed, so the file is
    /// rejected as missing one and nothing in it is added.
    func testImportRejectsANullName() throws {
        let (actions, _) = makeActions(makeModel())
        let model = try XCTUnwrap(ProfileModel.sharedInstance())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: directory)
        }
        let before = model.numberOfBookmarks()
        for (form, template) in [("single", #"{"Name": null, "Guid": "GUID"}"#),
                                 ("list", #"{"Profiles": [{"Name": null, "Guid": "GUID"}]}"#)] {
            let guid = UUID().uuidString
            let url = directory.appendingPathComponent("\(form).json")
            try template.replacingOccurrences(of: "GUID", with: guid).write(to: url, atomically: true, encoding: .utf8)
            let (exception, threw) = importCatchingExceptions(actions, url)
            XCTAssertNil(exception, form)
            XCTAssertTrue(threw, form)
            XCTAssertNil(model.bookmark(withGuid: guid), form)
        }
        XCTAssertEqual(model.numberOfBookmarks(), before)
    }

    /// In the new window, the profile being edited stays listed and selected when an edit (a
    /// rename) means the filter no longer matches it; a new filter still applies to it.
    func testEditedProfileStaysListedUnderAFilter() throws {
        let model = makeModel()
        let list = SettingsProfileListViewController(model: model)
        _ = list.view
        let listView = try XCTUnwrap(list.listView)
        list.select(guid: "a")
        let field = try XCTUnwrap(list.searchField)
        field.stringValue = "Alp"
        listView.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        XCTAssertEqual(listView.selectedGuid, "a")
        model.setObject("Zed", forKey: KEY_NAME, inBookmark: try XCTUnwrap(model.bookmark(withGuid: "a")))
        NotificationCenter.default.post(name: .reloadAddressBook, object: nil)
        XCTAssertEqual(listView.selectedGuid, "a", "Still listed and selected after the rename")
        // A new filter that doesn't match hides it.
        field.stringValue = "Bet"
        listView.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        XCTAssertNotEqual(listView.selectedGuid, "a")
    }

    // MARK: - The new window's buttons

    /// Shows the new window's list in a window, laid out and drawn.
    private func showList(_ list: SettingsProfileListViewController) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: SettingsProfileListViewController.width, height: 500),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = list.view
        window.orderFront(nil)
        list.view.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        return window
    }

    private func cell(_ list: SettingsProfileListViewController, guid: String) throws -> ProfileListCellView {
        let listView = try XCTUnwrap(list.listView)
        let table = try XCTUnwrap(listView.tableView())
        let row = try XCTUnwrap((0..<table.numberOfRows).first {
            listView.dataSource().profile(at: Int32($0))?[KEY_GUID] as? String == guid
        })
        return try XCTUnwrap(table.view(atColumn: 0, row: row, makeIfNecessary: true) as? ProfileListCellView)
    }

    /// In the new window, a profile's tags show under its name, and the default profile's star
    /// is at the right rather than before the name. The list is drawn plainly: no border and no
    /// background of its own, with a thin line between the tags and the profiles.
    func testNewWindowListRows() throws {
        let list = SettingsProfileListViewController(model: makeModel())
        let window = showList(list)
        defer {
            window.orderOut(nil)
        }
        let listView = try XCTUnwrap(list.listView)
        let scrollView = try XCTUnwrap(listView.tableView().enclosingScrollView)
        XCTAssertEqual(scrollView.borderType, .noBorder)
        XCTAssertFalse(scrollView.drawsBackground)
        XCTAssertEqual(listView.tagsSplitView.dividerStyle, .thin)

        let alpha = try cell(list, guid: "a")
        XCTAssertEqual(alpha.tagsShown, ["work"])
        XCTAssertTrue(alpha.showsStar)
        XCTAssertFalse(alpha.textField?.stringValue.contains("★") ?? true)
        alpha.layoutSubtreeIfNeeded()
        XCTAssertEqual(alpha.starFrame.maxX, alpha.bounds.maxX - 4, accuracy: 1)
        XCTAssertGreaterThan(alpha.fittingSize.height, try cell(list, guid: "b").fittingSize.height,
                             "A row with tags is taller")
        let beta = try cell(list, guid: "b")
        XCTAssertEqual(beta.tagsShown, [])
        XCTAssertFalse(beta.showsStar)
    }

    /// Tags that don't fit, including one long one, draw without trouble.
    func testManyTagsDraw() {
        let cell = ProfileListCellView(name: NSAttributedString(string: "Name"),
                                       tags: ["work", "production-database-cluster", "x", "y"],
                                       filter: "work",
                                       tagFont: NSFont.systemFont(ofSize: 10),
                                       showsStar: true)
        cell.frame = NSRect(x: 0, y: 0, width: 150, height: cell.fittingSize.height)
        cell.layoutSubtreeIfNeeded()
        let rep = cell.bitmapImageRepForCachingDisplay(in: cell.bounds)
        XCTAssertNotNil(rep)
        if let rep {
            cell.cacheDisplay(in: cell.bounds, to: rep)
        }
        XCTAssertEqual(cell.tagsShown.count, 4)
    }

    /// A row is laid out by hand, because the Profiles tool shows these rows in terminal windows,
    /// which must not engage AppKit's layout engine (it would turn stale frames into a minimum
    /// window size). Its size and layout still follow its contents.
    func testCellDoesNotEngageTheLayoutEngine() throws {
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 300, height: 200),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer {
            window.close()
        }
        let font = NSFont.systemFont(ofSize: 13)
        let longName = NSAttributedString(string: String(repeating: "A long profile name ", count: 6),
                                          attributes: [.font: font])
        let tagged = ProfileListCellView(name: longName,
                                         tags: ["work"],
                                         filter: "",
                                         tagFont: NSFont.systemFont(ofSize: 10),
                                         showsStar: true)
        let plain = ProfileListCellView(name: NSAttributedString(string: "Name", attributes: [.font: font]),
                                        tags: [],
                                        filter: "",
                                        tagFont: NSFont.systemFont(ofSize: 10),
                                        showsStar: false)
        XCTAssertGreaterThan(tagged.fittingSize.height, plain.fittingSize.height, "A row with tags is taller")
        tagged.frame = NSRect(x: 0, y: 0, width: 200, height: tagged.fittingSize.height)
        plain.frame = NSRect(x: 0, y: 100, width: 200, height: plain.fittingSize.height)
        window.contentView?.addSubview(tagged)
        window.contentView?.addSubview(plain)
        window.layoutIfNeeded()
        window.displayIfNeeded()
        XCTAssertFalse(LayoutEngineTestSupport.engineEngaged(in: window))

        // The name is cut short 4 points before the star, which is 4 points from the right edge
        // and on the name's baseline.
        let name = try XCTUnwrap(tagged.textField)
        let nameRect = name.alignmentRect(forFrame: name.frame)
        XCTAssertEqual(tagged.starFrame.maxX, tagged.bounds.maxX - 4, accuracy: 1)
        XCTAssertEqual(nameRect.maxX, tagged.starFrame.minX - 4, accuracy: 0.5)
        XCTAssertLessThan(nameRect.width, name.intrinsicContentSize.width)
        XCTAssertEqual(nameRect.minY + name.firstBaselineOffsetFromTop,
                       tagged.starFrame.minY + tagged.starBaselineOffsetFromTop,
                       accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(tagged.tagsFrame.minY, nameRect.maxY)
        XCTAssertEqual(tagged.tagsFrame.maxY, tagged.bounds.maxY - 4, accuracy: 0.5)

        // Resizing the cell in place lays it out again.
        tagged.setFrameSize(NSSize(width: 150, height: tagged.frame.height))
        window.layoutIfNeeded()
        XCTAssertEqual(tagged.starFrame.maxX, 150 - 4, accuracy: 1)
        XCTAssertEqual(name.alignmentRect(forFrame: name.frame).maxX, tagged.starFrame.minX - 4, accuracy: 0.5)
        XCTAssertEqual(tagged.tagsFrame.maxX, 150 - 4, accuracy: 0.5)
        XCTAssertFalse(LayoutEngineTestSupport.engineEngaged(in: window))
    }

    /// Other profile lists show tags the same way, but keep the default profile's star before
    /// its name.
    func testOtherListsShowTagsWithTheStarBeforeTheName() throws {
        let (_, listView) = makeActions(makeModel())
        let table = try XCTUnwrap(listView.tableView())
        let row = try XCTUnwrap((0..<table.numberOfRows).first {
            listView.dataSource().profile(at: Int32($0))?[KEY_GUID] as? String == "a"
        })
        let view = try XCTUnwrap(table.delegate?.tableView?(table, viewFor: table.tableColumns[0], row: row) as? ProfileListCellView)
        XCTAssertEqual(view.tagsShown, ["work"])
        XCTAssertFalse(view.showsStar)
        let text = try XCTUnwrap(view.textField?.stringValue)
        XCTAssertTrue(text.hasPrefix("★ "), text)
    }

    func testNewWindowListHasTheButtonsAndMenu() throws {
        let model = makeModel()
        let list = SettingsProfileListViewController(model: model)
        _ = list.view
        list.select(guid: "a")
        for segment in SettingsProfileListViewController.Segment.allCases {
            XCTAssertTrue(list.isEnabled(segment), "\(segment)")
        }
        let descriptions = (0..<list.buttons.segmentCount).map { list.buttons.image(forSegment: $0)?.accessibilityDescription }
        XCTAssertEqual(descriptions, ["New Profile", "Delete Profile", "Other Actions…"])
        XCTAssertTrue(list.buttons.menu(forSegment: SettingsProfileListViewController.Segment.actions.rawValue) === list.actionsMenu)
        // The tags toggle, then the buttons, after the filter field.
        let controls = try XCTUnwrap(list.tagsToggle.superview as? NSStackView)
        XCTAssertEqual(controls.arrangedSubviews.map { ObjectIdentifier($0) },
                       [ObjectIdentifier(list.tagsToggle), ObjectIdentifier(list.buttons)])
        XCTAssertTrue(controls.superview === list.searchArea?.superview)
        XCTAssertEqual(list.tagsToggle.image(forSegment: 0)?.accessibilityDescription, "Tags")

        let titles = list.actionsMenu.items.map { $0.isSeparatorItem ? "---" : $0.title }
        XCTAssertEqual(list.actionsMenu.items.first { $0.title == "Duplicate Profile" }?.keyEquivalent, "=")
        XCTAssertEqual(titles, ["Set as Default", "---", "Duplicate Profile", "Bulk Copy from Selected Profile…", "---",
                                "Save Profile as JSON…", "Save All Profiles as JSON…", "---", "Import JSON Profiles…",
                                "---", "Add Bonjour Hosts to Profiles"])

        var chosen = [String?]()
        list.didSelect = { chosen.append($0) }
        XCTAssertTrue(list.buttons.target === list)
        XCTAssertNotNil(list.buttons.action)
        list.press(.add)
        XCTAssertEqual(model.numberOfBookmarks(), 3)
        XCTAssertEqual(chosen.last ?? nil, list.selectedGuid)
        XCTAssertNotEqual(list.selectedGuid, "a")

        // Duplicating from the menu.
        let duplicate = try XCTUnwrap(list.actionsMenu.items.first { $0.title == "Duplicate Profile" })
        _ = (duplicate.target as AnyObject).perform(duplicate.action, with: duplicate)
        XCTAssertEqual(model.numberOfBookmarks(), 4)
    }

    func testTagsToggleShowsTags() throws {
        let list = SettingsProfileListViewController(model: makeModel())
        _ = list.view
        let listView = try XCTUnwrap(list.listView)
        XCTAssertFalse(listView.tagsVisible)
        XCTAssertFalse(list.tagsToggle.isSelected(forSegment: 0))
        list.view.frame = NSRect(x: 0, y: 0, width: 200, height: 400)
        list.view.layoutSubtreeIfNeeded()
        listView.setTagsOpen(true, animated: false)
        XCTAssertTrue(list.tagsToggle.isSelected(forSegment: 0))
        // Above the profiles, each as wide as the list, so names aren't squeezed.
        XCTAssertTrue(listView.tagsAbove)
        let profiles = try XCTUnwrap(listView.tableView().enclosingScrollView)
        XCTAssertEqual(profiles.frame.width, listView.bounds.width, accuracy: 0.5)
        XCTAssertGreaterThan(listView.tagsFraction, 0)

        // It keeps working: closing, then opening and closing again (the split view may keep a
        // hidden pane's size, which once stopped it reopening).
        for _ in 0..<3 {
            listView.setTagsOpen(false, animated: false)
            XCTAssertFalse(listView.tagsVisible)
            XCTAssertFalse(list.tagsToggle.isSelected(forSegment: 0))
            XCTAssertEqual(profiles.frame.height, listView.bounds.height, accuracy: 0.5)
            listView.setTagsOpen(true, animated: false)
            XCTAssertTrue(listView.tagsVisible)
            XCTAssertTrue(list.tagsToggle.isSelected(forSegment: 0))
            XCTAssertLessThan(profiles.frame.height, listView.bounds.height - 50)
        }
    }

    /// Dragging the divider between the tags and the profiles resizes both: making the tags
    /// smaller makes the profile list taller, filling the space.
    func testDraggingTheTagsDividerResizesTheList() throws {
        let list = SettingsProfileListViewController(model: makeModel())
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 500),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer {
            window.close()
        }
        // As the Settings window holds it: in a column, as tall as the window.
        let content = try XCTUnwrap(window.contentView)
        list.view.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(list.view)
        NSLayoutConstraint.activate([
            list.view.topAnchor.constraint(equalTo: content.topAnchor),
            list.view.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            list.view.leadingAnchor.constraint(equalTo: content.leadingAnchor),
        ])
        list.view.layoutSubtreeIfNeeded()
        let listView = try XCTUnwrap(list.listView)
        listView.setTagsOpen(true, animated: false)
        list.view.layoutSubtreeIfNeeded()
        let split = try XCTUnwrap(listView.subviews.compactMap { $0 as? NSSplitView }.first)
        let tags = split.arrangedSubviews[0]
        let profiles = split.arrangedSubviews[1]
        // Down, then back up past where it started.
        for position in [CGFloat(300), 100, 60] {
            split.setPosition(position, ofDividerAt: 0)
            list.view.layoutSubtreeIfNeeded()
            let frames = "tags=\(tags.frame) profiles=\(profiles.frame)"
            XCTAssertEqual(tags.frame.height, position, accuracy: 1, frames)
            XCTAssertEqual(profiles.frame.height, split.bounds.height - position - split.dividerThickness,
                           accuracy: 1, frames)
            // The row above the list stays as tall as what's in it rather than taking up the slack.
            let bar = try XCTUnwrap(list.bar)
            XCTAssertEqual(bar.frame.height, bar.fittingSize.height, accuracy: 1)
        }
    }

    /// Tags reopen at the size they were left at, but never so big the list has no room.
    func testTagsReopenAtTheSizeTheyWereLeftAt() throws {
        let list = SettingsProfileListViewController(model: makeModel())
        _ = list.view
        let listView = try XCTUnwrap(list.listView)
        list.view.frame = NSRect(x: 0, y: 0, width: 200, height: 500)
        list.view.layoutSubtreeIfNeeded()
        XCTAssertNil(listView.tagsTableView().headerView, "One column needs no header")
        listView.setTagsOpen(true, animated: false)
        let tags = try XCTUnwrap(listView.tagsTableView().enclosingScrollView?.superview)
        let defaultHeight = tags.frame.height
        listView.tagsFraction = 0.5
        let leftAt = tags.frame.height
        XCTAssertGreaterThan(leftAt, defaultHeight + 20)
        listView.setTagsOpen(false, animated: false)
        listView.setTagsOpen(true, animated: false)
        XCTAssertEqual(tags.frame.height, leftAt, accuracy: 1)

        // In a short window the list keeps some room.
        listView.setTagsOpen(false, animated: false)
        list.view.frame = NSRect(x: 0, y: 0, width: 200, height: 220)
        list.view.layoutSubtreeIfNeeded()
        listView.setTagsOpen(true, animated: false)
        let profiles = try XCTUnwrap(listView.tableView().enclosingScrollView)
        XCTAssertTrue(listView.tagsVisible)
        XCTAssertGreaterThan(tags.frame.height, 20)
        XCTAssertGreaterThanOrEqual(profiles.frame.height, 50)

        // Squeezed to fit isn't what they were left at: in a tall window again, they're as before.
        listView.setTagsOpen(false, animated: false)
        list.view.frame = NSRect(x: 0, y: 0, width: 200, height: 500)
        list.view.layoutSubtreeIfNeeded()
        listView.setTagsOpen(true, animated: false)
        XCTAssertEqual(tags.frame.height, leftAt, accuracy: 1)
    }

    /// The search menu's items work though the field isn't inside the list (and so isn't in its
    /// responder chain).
    func testSearchSyntaxHelpIsTargeted() throws {
        let list = SettingsProfileListViewController(model: makeModel())
        _ = list.view
        let field = try XCTUnwrap(list.searchField)
        let menu = try XCTUnwrap((field.cell as? NSSearchFieldCell)?.searchMenuTemplate)
        let help = try XCTUnwrap(menu.items.last)
        let action = try XCTUnwrap(help.action)
        XCTAssertTrue((help.target as? NSObject)?.responds(to: action) ?? false)
    }

    /// The filter field is moved out of the list (to line up with the sidebar's) and still filters.
    func testSearchFieldFiltersTheList() throws {
        let list = SettingsProfileListViewController(model: makeModel())
        _ = list.view
        let listView = try XCTUnwrap(list.listView)
        let field = try XCTUnwrap(list.searchField)
        XCTAssertTrue(field === listView.searchField)
        XCTAssertFalse(field.isDescendant(of: listView))
        XCTAssertTrue(field.isDescendant(of: list.view))
        // The placeholder is centered on what the field is on.
        list.view.frame = NSRect(x: 0, y: 0, width: 200, height: 400)
        list.view.layoutSubtreeIfNeeded()
        let area = try XCTUnwrap(list.searchArea)
        XCTAssertEqual(field.convert(field.bounds, to: nil).midY, area.convert(area.bounds, to: nil).midY, accuracy: 0.5)
        XCTAssertNil(listView.tableView().headerView, "One column needs no header")
        // The list starts where the search field does: no divider for the hidden tags.
        let table = try XCTUnwrap(listView.tableView().enclosingScrollView)
        XCTAssertEqual(table.convert(table.bounds, to: nil).minX, area.convert(area.bounds, to: nil).minX, accuracy: 0.5)
        XCTAssertEqual(listView.numberOfRows, 2)
        field.stringValue = "Beta"
        NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
        XCTAssertEqual(listView.numberOfRows, 1)
        // + is off while filtering (a new profile might not match).
        XCTAssertFalse(list.isEnabled(.add))
    }

    /// Typing in the borderless search field on glass puts the text where it's drawn when not
    /// editing: after the magnifying glass, not on top of it.
    func testEditingTheSearchFieldKeepsTextClearOfTheIcon() throws {
        let list = SettingsProfileListViewController(model: makeModel())
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 400),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer {
            window.close()
        }
        window.contentView = list.view
        list.view.layoutSubtreeIfNeeded()
        let field = try XCTUnwrap(list.searchField)
        let cell = try XCTUnwrap(field.cell as? NSSearchFieldCell)
        let textRect = cell.searchTextRect(forBounds: field.bounds)
        XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor())
        let editorFrame = editor.convert(editor.bounds, to: field)
        XCTAssertGreaterThanOrEqual(editorFrame.minX, textRect.minX - 0.5)
        XCTAssertLessThanOrEqual(editorFrame.maxX, textRect.maxX + 0.5)

        // Typing more than fits scrolls to keep the insertion point in view.
        let textView = try XCTUnwrap(editor as? NSTextView)
        textView.insertText(String(repeating: "ABCDEFGHIJKLMNOPQRSTUVWXYZ", count: 3),
                            replacementRange: NSRange(location: NSNotFound, length: 0))
        let clip = try XCTUnwrap(textView.enclosingScrollView?.contentView ?? textView.superview as? NSClipView)
        let layoutManager = try XCTUnwrap(textView.layoutManager)
        let container = try XCTUnwrap(textView.textContainer)
        layoutManager.ensureLayout(for: container)
        // As typing does once the window is on screen.
        textView.scrollRangeToVisible(textView.selectedRange())
        let used = layoutManager.usedRect(for: container)
        let endX = used.maxX + textView.textContainerOrigin.x
        let visible = textView.convert(clip.bounds, from: clip)
        XCTAssertGreaterThan(endX, visible.width + 50, "One long line, not cut off at the field's width")
        XCTAssertLessThanOrEqual(endX, visible.maxX + 2, "The end of the text is scrolled into view")
        XCTAssertLessThanOrEqual(clip.convert(clip.bounds, to: field).maxX, textRect.maxX + 0.5,
                                 "The text is clipped before the cancel button")
    }

    /// ⌘= duplicates, as in the classic window (a segment's menu wouldn't handle it itself).
    func testDuplicateKeyEquivalent() throws {
        let model = makeModel()
        let list = SettingsProfileListViewController(model: model)
        _ = list.view
        list.select(guid: "a")
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                                   timestamp: 0, windowNumber: 0, context: nil,
                                                   characters: "=", charactersIgnoringModifiers: "=",
                                                   isARepeat: false, keyCode: 24))
        XCTAssertTrue(list.view.performKeyEquivalent(with: event))
        XCTAssertEqual(model.numberOfBookmarks(), 3)
    }

    func testRemoveIsDisabledForTheLastProfile() {
        let model = ProfileModel(name: "ProfileListActionsTests.one")!
        model.addBookmark([KEY_GUID: "only", KEY_NAME: "Only"])
        let list = SettingsProfileListViewController(model: model)
        _ = list.view
        list.select(guid: "only")
        XCTAssertFalse(list.isEnabled(.remove))
        // A profile added elsewhere (an import) enables it without a change of selection.
        model.addBookmark([KEY_GUID: "another", KEY_NAME: "Another"])
        NotificationCenter.default.post(name: .reloadAddressBook, object: nil)
        XCTAssertEqual(list.selectedGuid, "only")
        XCTAssertTrue(list.isEnabled(.remove))
    }
}
