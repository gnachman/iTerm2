//
//  iTermProfilesMenuJournalTests.swift
//  ModernTests
//
//  Tests of the Profiles menu in the menu bar as it follows changes to the
//  list of profiles. ProfileModel records each change as journal entries,
//  and iTermProfilesMenuController replays them on the menu. These tests use
//  a profile model of their own and a menu that is never shown, and check
//  that the menu lists the profiles in the model's order after each change.
//

import XCTest
@testable import iTerm2SharedARC

// A profile model that keeps the journal entries it records instead of
// posting them, so that a test can replay them on its own menu. A model
// made with init(name:) never posts its journal; it discards the entries
// when it would post them, so this subclass copies them out first.
private final class JournalRecordingProfileModel: ProfileModel {
    private var entries = [BookmarkJournalEntry]()

    override func postChangeNotification() {
        // ProfileModel keeps the entries in its journal_ instance variable
        // and has no accessor for them. A journal that cannot be read this
        // way fails the running test with the reason, rather than leaving
        // the menu empty and failing later on the order of its items.
        let value = self.value(forKey: "journal_")
        if let journal = value as? [BookmarkJournalEntry] {
            entries.append(contentsOf: journal)
        } else {
            XCTFail("ProfileModel's journal_ is \(String(describing: value)), not an array of BookmarkJournalEntry")
        }
        super.postChangeNotification()
    }

    // The entries recorded since the last call, in the form of the change
    // notification's user info.
    func takeJournal() -> [AnyHashable: Any] {
        defer {
            entries.removeAll()
        }
        return ["array": entries]
    }
}

final class iTermProfilesMenuJournalTests: XCTestCase {
    // The menu's first item stands for the fixed items at the top of the
    // real Profiles menu, which the journal must leave alone.
    private let skip: Int32 = 1
    private var model: JournalRecordingProfileModel!
    private var menu: NSMenu!
    private let params = iTermProfileModelJournalParams()

    override func setUp() {
        super.setUp()
        model = JournalRecordingProfileModel(name: "iTermProfilesMenuJournalTests")
        model.menuController = iTermProfilesMenuController()
        menu = NSMenu(title: "Profiles")
        menu.addItem(withTitle: "Fixed", action: nil, keyEquivalent: "")
    }

    override func tearDown() {
        model = nil
        menu = nil
        super.tearDown()
    }

    private func profile(_ name: String, tags: [String] = []) -> [AnyHashable: Any] {
        return [KEY_NAME: name, KEY_GUID: "guid-" + name, KEY_TAGS: tags]
    }

    // Replays what the model recorded since the last call on the menu.
    private func apply() {
        iTermProfilesMenuController.applyJournal(model.takeJournal(),
                                                 to: menu,
                                                 startingAtItem: skip,
                                                 params: params)
    }

    // Adds the profiles at the end of the model, in the order given, and
    // builds the menu from them.
    private func start(with profiles: [[AnyHashable: Any]]) {
        for profile in profiles {
            model.addBookmark(profile)
        }
        apply()
    }

    private func rename(_ name: String, to newName: String) throws {
        let guid = "guid-" + name
        var changed = try XCTUnwrap(model.bookmark(withGuid: guid))
        changed[KEY_NAME] = newName
        model.setBookmark(changed, withGuid: guid)
    }

    // The profile items of a menu, from the given item to the first
    // separator, skipping tag submenus. Each item that opens a profile is
    // followed by its Option alternate, which is written with a trailing
    // "+alt" so that a test sees that the pair stays together.
    private func profileItems(in menu: NSMenu, from start: Int = 0) -> [String] {
        return menu.items.dropFirst(start)
            .prefix { !$0.isSeparatorItem }
            .filter { $0.submenu == nil }
            .map { $0.isAlternate ? $0.title + "+alt" : $0.title }
    }

    private func topLevelProfiles() -> [String] {
        return profileItems(in: menu, from: numericCast(skip))
    }

    private func submenu(_ title: String) throws -> NSMenu {
        return try XCTUnwrap(menu.item(withTitle: title)?.submenu)
    }

    // MARK: - Additions

    // A profile added in sorted order between two others goes between them
    // in the menu, as in Settings.
    func testAddingInTheMiddleGoesToItsPlace() {
        start(with: [profile("A"), profile("C")])
        XCTAssertEqual(topLevelProfiles(), ["A", "A+alt", "C", "C+alt"])

        model.addBookmark(profile("B"), inSortedOrder: true)
        apply()

        XCTAssertEqual(topLevelProfiles(), ["A", "A+alt", "B", "B+alt", "C", "C+alt"])
        XCTAssertEqual(menu.item(at: 0)?.title, "Fixed")
    }

    // MARK: - Edits

    // ProfileModel records an edit as a removal and an addition at the same
    // index, so the edited profile keeps its place.
    func testRenamingTheFirstProfileKeepsItFirst() throws {
        start(with: [profile("A"), profile("B"), profile("C")])

        try rename("A", to: "A2")
        apply()

        XCTAssertEqual(topLevelProfiles(), ["A2", "A2+alt", "B", "B+alt", "C", "C+alt"])
    }

    // After an edit in the middle, a later addition still goes to its place.
    func testRenamingThenAddingKeepsOrder() throws {
        start(with: [profile("A"), profile("B"), profile("C"), profile("D")])

        try rename("C", to: "C2")
        apply()
        XCTAssertEqual(topLevelProfiles(), ["A", "A+alt", "B", "B+alt", "C2", "C2+alt", "D", "D+alt"])

        model.addBookmark(profile("Aa"), inSortedOrder: true)
        apply()
        XCTAssertEqual(topLevelProfiles(),
                       ["A", "A+alt", "Aa", "Aa+alt", "B", "B+alt", "C2", "C2+alt", "D", "D+alt"])
    }

    // MARK: - Removals

    // After the first profile is removed, an addition and an edit still put
    // each profile at its place in the model.
    func testRemovingTheFirstProfileThenAddingAndRenaming() throws {
        start(with: [profile("A"), profile("B"), profile("C"), profile("D")])

        model.removeProfile(withGuid: "guid-A")
        apply()
        XCTAssertEqual(topLevelProfiles(), ["B", "B+alt", "C", "C+alt", "D", "D+alt"])

        model.addBookmark(profile("Ca"), inSortedOrder: true)
        apply()
        XCTAssertEqual(topLevelProfiles(), ["B", "B+alt", "C", "C+alt", "Ca", "Ca+alt", "D", "D+alt"])

        try rename("C", to: "C2")
        apply()
        XCTAssertEqual(topLevelProfiles(),
                       ["B", "B+alt", "C2", "C2+alt", "Ca", "Ca+alt", "D", "D+alt"])
    }

    // After two profiles are deleted, an edit of a later one keeps its place.
    func testRemovingTwoProfilesThenRenaming() throws {
        start(with: [profile("A"), profile("B"), profile("C"), profile("D"), profile("E")])

        model.removeProfile(withGuid: "guid-A")
        model.removeProfile(withGuid: "guid-B")
        apply()
        XCTAssertEqual(topLevelProfiles(), ["C", "C+alt", "D", "D+alt", "E", "E+alt"])

        try rename("D", to: "D2")
        apply()
        XCTAssertEqual(topLevelProfiles(), ["C", "C+alt", "D2", "D2+alt", "E", "E+alt"])
    }

    // After a profile in the middle is removed, an addition before it still
    // goes to its place.
    func testRemovingAProfileInTheMiddleThenAdding() {
        start(with: [profile("A"), profile("B"), profile("C"), profile("D")])

        model.removeProfile(withGuid: "guid-C")
        apply()
        XCTAssertEqual(topLevelProfiles(), ["A", "A+alt", "B", "B+alt", "D", "D+alt"])

        model.addBookmark(profile("Aa"), inSortedOrder: true)
        apply()
        XCTAssertEqual(topLevelProfiles(), ["A", "A+alt", "Aa", "Aa+alt", "B", "B+alt", "D", "D+alt"])
    }

    // Removing several profiles in one call, as the app does when Bonjour
    // hosts go away, records one removal per profile, highest index first.
    // The menu is then ready for a later addition.
    func testRemovingSeveralProfilesThenAdding() {
        start(with: [profile("A"), profile("B"), profile("C"), profile("D"), profile("E")])

        model.removeBookmarks(atIndices: [2, 3])
        apply()
        XCTAssertEqual(topLevelProfiles(), ["A", "A+alt", "B", "B+alt", "E", "E+alt"])

        model.addBookmark(profile("Aa"), inSortedOrder: true)
        apply()
        XCTAssertEqual(topLevelProfiles(), ["A", "A+alt", "Aa", "Aa+alt", "B", "B+alt", "E", "E+alt"])
    }

    // MARK: - Tag submenus

    // A tagged profile is listed in its tag's submenu, and an addition in
    // the middle of that submenu goes to its place there.
    func testAddingInTheMiddleOfATagSubmenu() throws {
        start(with: [profile("A", tags: ["t"]), profile("C", tags: ["t"]), profile("Z")])
        XCTAssertEqual(profileItems(in: try submenu("t")), ["A", "A+alt", "C", "C+alt"])

        model.addBookmark(profile("B", tags: ["t"]), inSortedOrder: true)
        apply()

        XCTAssertEqual(profileItems(in: try submenu("t")), ["A", "A+alt", "B", "B+alt", "C", "C+alt"])
        XCTAssertEqual(topLevelProfiles(), ["Z", "Z+alt"])
    }

    // An edit of the first profile in a tag submenu keeps it first there.
    func testRenamingTheFirstProfileOfATagSubmenuKeepsItFirst() throws {
        start(with: [profile("A", tags: ["t"]), profile("B", tags: ["t"]), profile("Z")])

        try rename("A", to: "A2")
        apply()

        XCTAssertEqual(profileItems(in: try submenu("t")), ["A2", "A2+alt", "B", "B+alt"])
        XCTAssertEqual(topLevelProfiles(), ["Z", "Z+alt"])
    }
}
