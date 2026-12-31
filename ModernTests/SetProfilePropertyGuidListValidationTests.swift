//
//  SetProfilePropertyGuidListValidationTests.swift
//  ModernTests
//
//  A Python API script can set properties of a shared profile by naming its
//  GUID in a SetProfileProperty request. Each value arrives as JSON and must
//  have the type its key expects: Tags, for example, is a list of strings.
//  A value of the wrong type must be refused with RequestMalformed and leave
//  every profile unchanged, because storing it makes later readers of the
//  profile raise an exception (a string where Tags expects an array) and the
//  app crashes on uncaught exceptions.
//

import XCTest
@testable import iTerm2SharedARC

final class SetProfilePropertyGuidListValidationTests: XCTestCase {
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
        addedGuids = []
        // Setting a profile property saves the shared profile list to the
        // user defaults. Put the test host's saved list back exactly as it
        // was, so that the added profile does not stay behind.
        let defaults = iTermUserDefaults.userDefaults()
        if let savedProfileList {
            defaults.set(savedProfileList, forKey: KEY_NEW_BOOKMARKS)
        } else {
            defaults.removeObject(forKey: KEY_NEW_BOOKMARKS)
        }
        super.tearDown()
    }

    // Adds a profile with the given name and tags to the shared model and
    // returns its GUID.
    private func addProfile(name: String, tags: [String]) -> String {
        var profile = ProfileModel.sharedInstance().defaultBookmark() ?? [:]
        let guid = ProfileModel.freshGuid()!
        profile[KEY_GUID] = guid
        profile[KEY_NAME] = name
        profile[KEY_TAGS] = tags
        profile.removeValue(forKey: KEY_ORIGINAL_GUID)
        ProfileModel.sharedInstance().addBookmark(profile)
        addedGuids.append(guid)
        return guid
    }

    private func profile(guid: String) -> [AnyHashable: Any]? {
        return ProfileModel.sharedInstance().bookmark(withGuid: guid)
    }

    // Sends a SetProfileProperty request that targets the profile with
    // `guid` and assigns each key its JSON-encoded value, in order. Returns
    // the status the handler answered with, or nil if it never answered.
    // An Objective-C exception raised while handling the request fails the
    // test instead of ending the test host.
    private func setProperties(_ assignments: [(key: String, json: String)],
                               guid: String,
                               file: StaticString = #filePath,
                               line: UInt = #line) throws -> ITMSetProfilePropertyResponse_Status? {
        let request = ITMSetProfilePropertyRequest()
        request.guidList.guidsArray.add(guid)
        for (key, json) in assignments {
            let assignment = ITMSetProfilePropertyRequest_Assignment()
            assignment.key = key
            assignment.jsonValue = json
            request.assignmentsArray.add(assignment)
        }
        let helper = try XCTUnwrap(iTermAPIHelper.sharedInstance())
        var status: ITMSetProfilePropertyResponse_Status?
        let error = ObjCTryImpl {
            helper.apiServerSetProfileProperty(request) { response in
                status = response?.status
            }
        }
        XCTAssertNil(error, "Setting the profile's properties raised an exception", file: file, line: line)
        return status
    }

    // A legal Tags list is applied to the profile.
    func testLegalTagsListIsApplied() throws {
        let guid = addProfile(name: "SetProfilePropertyGuidListValidationTests legal", tags: ["before"])

        let status = try setProperties([(KEY_TAGS, #"["work", "home"]"#)], guid: guid)

        XCTAssertEqual(status, .ok)
        XCTAssertEqual(profile(guid: guid)?[KEY_TAGS] as? [String], ["work", "home"])
    }

    // A key with no validation block is stored as given. Sync Title is such a
    // key: it is deprecated and has no validation block, and the Python API's
    // set_sync_title still sends it.
    func testKeyWithoutKnownTypeIsApplied() throws {
        // The table is read as an NSDictionary because Swift cannot cast its values, which are
        // Objective-C blocks, to Swift closures.
        let validationBlocks = iTermProfilePreferences.validationBlocks() as NSDictionary
        XCTAssertNil(validationBlocks[KEY_SYNC_TITLE_DEPRECATED],
                     "Sync Title has no validation block, so the request takes the path for keys of unknown type")
        let guid = addProfile(name: "SetProfilePropertyGuidListValidationTests sync title", tags: [])

        let status = try setProperties([(KEY_SYNC_TITLE_DEPRECATED, "true")], guid: guid)

        XCTAssertEqual(status, .ok)
        XCTAssertEqual(profile(guid: guid)?[KEY_SYNC_TITLE_DEPRECATED] as? Bool, true)
    }

    // A Tags list holding something other than strings is refused and the
    // profile keeps its tags.
    func testMixedTagsListIsRefused() throws {
        let guid = addProfile(name: "SetProfilePropertyGuidListValidationTests mixed", tags: ["before"])

        let status = try setProperties([(KEY_TAGS, #"["work", 1]"#)], guid: guid)

        XCTAssertEqual(status, .requestMalformed)
        XCTAssertEqual(profile(guid: guid)?[KEY_TAGS] as? [String], ["before"])
    }

    // Tags given as a single string is refused, and so is the whole request:
    // the legal Name assignment that comes before it is not applied either.
    func testStringTagsIsRefusedAndNothingIsChanged() throws {
        let name = "SetProfilePropertyGuidListValidationTests string"
        let guid = addProfile(name: name, tags: ["before"])

        let status = try setProperties([(KEY_NAME, #""Renamed""#),
                                        (KEY_TAGS, #""work""#)],
                                       guid: guid)

        XCTAssertEqual(status, .requestMalformed)
        XCTAssertEqual(profile(guid: guid)?[KEY_NAME] as? String, name)
        XCTAssertEqual(profile(guid: guid)?[KEY_TAGS] as? [String], ["before"])
    }
}
