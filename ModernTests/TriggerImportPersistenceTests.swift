//
//  TriggerImportPersistenceTests.swift
//  ModernTests
//
//  Opening a .it2triggers file (or an iterm2: URL holding triggers) and
//  choosing profiles adds the triggers to those profiles through
//  TriggerController.add(_:toProfileWithGUID:). The profile list is saved
//  to the user defaults only when the shared ProfileModel is flushed, so
//  the added triggers must reach the saved profile list, or they are lost
//  when the app quits.
//

import XCTest
@testable import iTerm2SharedARC

final class TriggerImportPersistenceTests: XCTestCase {
    private var savedProfileList: Any?
    private var addedGuids = [String]()

    override func setUp() {
        super.setUp()
        savedProfileList = iTermUserDefaults.userDefaults().object(forKey: KEY_NEW_BOOKMARKS)
    }

    override func tearDown() {
        for guid in addedGuids {
            ProfileModel.sharedInstance().removeProfile(withGuid: guid)
        }
        // Put the test host's saved profile list back exactly as it was, so
        // that neither the added profile nor its triggers stay behind.
        let defaults = iTermUserDefaults.userDefaults()
        if let savedProfileList {
            defaults.set(savedProfileList, forKey: KEY_NEW_BOOKMARKS)
        } else {
            defaults.removeObject(forKey: KEY_NEW_BOOKMARKS)
        }
        super.tearDown()
    }

    // Adds a new profile with no triggers to the shared model, saves the
    // profile list so that the saved list already holds the profile, and
    // returns its GUID.
    private func addProfile() -> String {
        var profile = ProfileModel.sharedInstance().defaultBookmark() ?? [:]
        let guid = ProfileModel.freshGuid()!
        profile[KEY_GUID] = guid
        profile[KEY_NAME] = "TriggerImportPersistenceTests \(guid)"
        profile[KEY_TRIGGERS] = []
        profile.removeValue(forKey: KEY_ORIGINAL_GUID)
        ProfileModel.sharedInstance().addBookmark(profile)
        addedGuids.append(guid)
        ProfileModel.sharedInstance().flush()
        return guid
    }

    // The Triggers array of the profile with `guid` as saved in the user
    // defaults, or nil if the saved profile list has no such profile.
    private func savedTriggers(guid: String) -> [[String: Any]]? {
        let list = iTermUserDefaults.userDefaults().object(forKey: KEY_NEW_BOOKMARKS) as? [[String: Any]] ?? []
        guard let profile = list.first(where: { ($0[KEY_GUID] as? String) == guid }) else {
            return nil
        }
        return profile[KEY_TRIGGERS] as? [[String: Any]] ?? []
    }

    func testImportedTriggersAreSavedToUserDefaults() throws {
        let guid = addProfile()
        XCTAssertEqual(savedTriggers(guid: guid)?.count, 0, "The profile is saved with no triggers before the import")
        let trigger = try XCTUnwrap(Trigger(fromUntrustedDict: [kTriggerActionKey: "BellTrigger",
                                                                kTriggerRegexKey: "^IMP_"]))

        TriggerController.add([trigger], toProfileWithGUID: guid)

        let saved = savedTriggers(guid: guid)
        XCTAssertNotNil(saved, "The saved profile list should contain the profile the triggers were imported into")
        let regexes = (saved ?? []).compactMap { $0[kTriggerRegexKey] as? String }
        XCTAssertEqual(regexes, ["^IMP_"])
        let actions = (saved ?? []).compactMap { $0[kTriggerActionKey] as? String }
        XCTAssertEqual(actions, ["BellTrigger"])
    }
}
