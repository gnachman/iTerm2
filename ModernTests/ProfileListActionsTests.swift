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
        for segment in SettingsProfileListViewController.Segment.allCases {
            XCTAssertTrue(list.isEnabled(segment), "\(segment)")
        }
        let descriptions = (0..<list.buttons.segmentCount).map { list.buttons.image(forSegment: $0)?.accessibilityDescription }
        XCTAssertEqual(descriptions, ["New Profile", "Delete Profile", "Other Actions…"])
        XCTAssertTrue(list.buttons.menu(forSegment: SettingsProfileListViewController.Segment.actions.rawValue) === list.actionsMenu)
        // The tags toggle is at the left of the bar, the buttons at the right.
        let bar = try XCTUnwrap(list.tagsToggle.superview as? NSStackView)
        XCTAssertTrue(bar.arrangedSubviews.first === list.tagsToggle)
        XCTAssertTrue(bar.arrangedSubviews.last === list.buttons)
        XCTAssertEqual(list.tagsToggle.image(forSegment: 0)?.accessibilityDescription, "Tags")

        let titles = list.actionsMenu.items.map { $0.isSeparatorItem ? "---" : $0.title }
        XCTAssertEqual(list.actionsMenu.items.first { $0.title == "Duplicate Profile" }?.keyEquivalent, "=")
        XCTAssertEqual(titles, ["Set as Default", "---", "Duplicate Profile", "Bulk Copy from Selected Profile…", "---",
                                "Save Profile as JSON…", "Save All Profiles as JSON…", "---", "Import JSON Profiles…"])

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
            // The bar under the list stays as tall as its buttons rather than taking up the slack.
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
