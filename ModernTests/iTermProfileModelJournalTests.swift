//
//  iTermProfileModelJournalTests.swift
//  ModernTests
//
//  Characterization tests for BookmarkJournalEntry, one record of a change to
//  the list of profiles (an add, a removal, the removal of every profile, or
//  a new default profile), and for iTermProfileModelJournalParams, which
//  tells the profiles menu which selectors and target its items use.
//

import XCTest
@testable import iTerm2SharedARC

// A menu controller that does nothing. The journal never calls it; a model
// must still return one.
private final class FakeMenuController: NSObject, iTermProfileModelMenuController {
    func addBookmark(_ b: [AnyHashable: Any],
                     to menu: NSMenu,
                     startingAtItem skip: Int32,
                     withTags tags: [Any]?,
                     params: iTermProfileModelJournalParams,
                     atPos theIndex: Int32,
                     identifier: String?) {
    }
}

// A profile model with no profiles. The journal only keeps a reference to it.
private final class FakeModel: NSObject, iTermProfileModelJournalModel {
    private let controller = FakeMenuController()

    func profile(withGuid guid: String) -> [AnyHashable: Any] {
        return [:]
    }

    func menuController() -> any iTermProfileModelMenuController {
        return controller
    }
}

final class iTermProfileModelJournalTests: XCTestCase {
    private let model = FakeModel()

    private func profile(guid: Any? = "guid-1", tags: Any? = ["a", "b"]) -> [AnyHashable: Any] {
        var result: [AnyHashable: Any] = [KEY_NAME: "Name"]
        if let guid {
            result[KEY_GUID] = guid
        }
        if let tags {
            result[KEY_TAGS] = tags
        }
        return result
    }

    // MARK: - The kinds of entry

    func testEachActionIsRecorded() {
        for action in [JOURNAL_ADD, JOURNAL_REMOVE, JOURNAL_REMOVE_ALL, JOURNAL_SET_DEFAULT] {
            let entry = BookmarkJournalEntry.journal(with: action,
                                                     bookmark: profile(),
                                                     model: model,
                                                     index: 2,
                                                     identifier: nil)
            XCTAssertEqual(entry.action, action)
            let shortEntry = BookmarkJournalEntry.journal(with: action,
                                                          bookmark: profile(),
                                                          model: model,
                                                          identifier: nil)
            XCTAssertEqual(shortEntry.action, action)
        }
    }

    // MARK: - The factory with an index

    func testFactoryWithIndexRecordsTheProfile() {
        let entry = BookmarkJournalEntry.journal(with: JOURNAL_ADD,
                                                 bookmark: profile(),
                                                 model: model,
                                                 index: 7,
                                                 identifier: nil)
        XCTAssertEqual(entry.guid, "guid-1")
        XCTAssertEqual(entry.tags as? [String], ["a", "b"])
        XCTAssertTrue(entry.model === model)
    }

    // The entry keeps the index ProfileModel passed, which the profiles
    // menus use to put the profile's item at its place.
    func testFactoryWithIndexStoresTheIndex() {
        for index: Int32 in [7, -1, 0] {
            let entry = BookmarkJournalEntry.journal(with: JOURNAL_ADD,
                                                     bookmark: profile(),
                                                     model: model,
                                                     index: index,
                                                     identifier: nil)
            XCTAssertEqual(entry.index, index)
        }
    }

    // ProfileModel records the removal of every profile with no profile.
    func testNoProfileGivesNoGuidAndNoTags() {
        let entry = BookmarkJournalEntry.journal(with: JOURNAL_REMOVE_ALL,
                                                 bookmark: nil,
                                                 model: model,
                                                 index: 3,
                                                 identifier: nil)
        XCTAssertNil(entry.guid)
        XCTAssertEqual(entry.tags.count, 0)
        XCTAssertTrue(entry.model === model)
    }

    func testProfileWithoutTagsGivesNoTags() {
        let entry = BookmarkJournalEntry.journal(with: JOURNAL_ADD,
                                                 bookmark: profile(tags: nil),
                                                 model: model,
                                                 index: 0,
                                                 identifier: nil)
        XCTAssertEqual(entry.tags.count, 0)
        XCTAssertEqual(entry.guid, "guid-1")
    }

    func testProfileWithoutGuidGivesNoGuid() {
        let entry = BookmarkJournalEntry.journal(with: JOURNAL_ADD,
                                                 bookmark: profile(guid: nil),
                                                 model: model,
                                                 index: 0,
                                                 identifier: nil)
        XCTAssertNil(entry.guid)
        XCTAssertEqual(entry.tags as? [String], ["a", "b"])
    }

    // The entry keeps its own copy of the GUID, so changing the profile's
    // mutable string afterwards does not change the entry.
    func testGuidIsCopied() {
        let guid = NSMutableString(string: "guid-1")
        let entry = BookmarkJournalEntry.journal(with: JOURNAL_ADD,
                                                 bookmark: profile(guid: guid),
                                                 model: model,
                                                 index: 0,
                                                 identifier: nil)
        guid.setString("changed")
        XCTAssertEqual(entry.guid, "guid-1")
    }

    // The entry keeps the tags the profile had when the entry was made, even
    // when the profile's mutable array changes afterwards.
    func testTagsAreCopied() {
        let tags = NSMutableArray(array: ["a", "b"])
        let entry = BookmarkJournalEntry.journal(with: JOURNAL_ADD,
                                                 bookmark: profile(tags: tags),
                                                 model: model,
                                                 index: 0,
                                                 identifier: nil)
        tags.add("c")
        XCTAssertEqual(entry.tags as? [String], ["a", "b"])
    }

    // The tags are kept as they are, whatever their class.
    func testTagsKeepTheirElements() {
        let element = NSObject()
        let entry = BookmarkJournalEntry.journal(with: JOURNAL_ADD,
                                                 bookmark: profile(tags: [element, 3] as [Any]),
                                                 model: model,
                                                 index: 0,
                                                 identifier: nil)
        XCTAssertEqual(entry.tags.count, 2)
        XCTAssertTrue((entry.tags.first as AnyObject?) === element)
        XCTAssertEqual(entry.tags.last as? Int, 3)
    }

    // The identifier argument is accepted and not stored: the entry's
    // private identifier property stays nil.
    func testIdentifierIsNotStored() {
        let entry = BookmarkJournalEntry.journal(with: JOURNAL_ADD,
                                                 bookmark: profile(),
                                                 model: model,
                                                 index: 0,
                                                 identifier: "menu-id")
        XCTAssertNil(entry.value(forKey: "identifier"))
        let shortEntry = BookmarkJournalEntry.journal(with: JOURNAL_ADD,
                                                      bookmark: profile(),
                                                      model: model,
                                                      identifier: "menu-id")
        XCTAssertNil(shortEntry.value(forKey: "identifier"))
    }

    // Each call makes a new entry of exactly this class.
    func testEachCallMakesANewEntry() {
        let first = BookmarkJournalEntry.journal(with: JOURNAL_ADD,
                                                 bookmark: profile(),
                                                 model: model,
                                                 index: 0,
                                                 identifier: nil)
        let second = BookmarkJournalEntry.journal(with: JOURNAL_ADD,
                                                  bookmark: profile(),
                                                  model: model,
                                                  index: 0,
                                                  identifier: nil)
        XCTAssertFalse(first === second)
        XCTAssertTrue(type(of: first) == BookmarkJournalEntry.self)
        XCTAssertTrue(type(of: second) == BookmarkJournalEntry.self)
    }

    // MARK: - The factory without an index

    func testFactoryWithoutIndexRecordsTheProfile() {
        let entry = BookmarkJournalEntry.journal(with: JOURNAL_REMOVE,
                                                 bookmark: profile(guid: "guid-2", tags: ["x"]),
                                                 model: model,
                                                 identifier: nil)
        XCTAssertEqual(entry.action, JOURNAL_REMOVE)
        XCTAssertEqual(entry.index, 0)
        XCTAssertEqual(entry.guid, "guid-2")
        XCTAssertEqual(entry.tags as? [String], ["x"])
        XCTAssertTrue(entry.model === model)
        XCTAssertTrue(type(of: entry) == BookmarkJournalEntry.self)
    }

    // MARK: - iTermProfileModelJournalParams

    // The target as an object, so that a test can compare it by identity.
    private func targetObject(_ params: iTermProfileModelJournalParams) -> AnyObject? {
        return params.target.map { $0 as AnyObject }
    }

    // A selector that was never set is NULL. Each is read into an optional
    // so that a NULL selector reads as nil.
    func testParamsStartEmpty() {
        let params = iTermProfileModelJournalParams()
        let selector: Selector? = params.selector
        let alternateSelector: Selector? = params.alternateSelector
        let openAllSelector: Selector? = params.openAllSelector
        let alternateOpenAllSelector: Selector? = params.alternateOpenAllSelector
        XCTAssertNil(selector)
        XCTAssertNil(alternateSelector)
        XCTAssertNil(openAllSelector)
        XCTAssertNil(alternateOpenAllSelector)
        XCTAssertNil(targetObject(params))
    }

    func testParamsKeepWhatIsSet() {
        let params = iTermProfileModelJournalParams()
        let target = NSObject()
        params.selector = #selector(NSObject.description)
        params.alternateSelector = #selector(NSObject.debugDescription)
        params.openAllSelector = #selector(NSObject.copy)
        params.alternateOpenAllSelector = #selector(NSObject.mutableCopy)
        params.target = target
        XCTAssertEqual(params.selector, #selector(NSObject.description))
        XCTAssertEqual(params.alternateSelector, #selector(NSObject.debugDescription))
        XCTAssertEqual(params.openAllSelector, #selector(NSObject.copy))
        XCTAssertEqual(params.alternateOpenAllSelector, #selector(NSObject.mutableCopy))
        XCTAssertTrue(targetObject(params) === target)
    }

    // The params do not keep their target alive.
    func testParamsHoldTheirTargetWeakly() {
        let params = iTermProfileModelJournalParams()
        autoreleasepool {
            let target = NSObject()
            params.target = target
            XCTAssertTrue(targetObject(params) === target)
        }
        autoreleasepool {
            XCTAssertNil(targetObject(params))
        }
    }
}
