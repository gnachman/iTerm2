//
//  ProfileTableRowTests.swift
//  ModernTests
//
//  Characterization tests for ProfileTableRow, one row of the profile list
//  that Settings and the Profiles window show. A row keeps only its profile's
//  GUID and the model it came from, and looks the profile up again whenever
//  it is asked, because the model replaces a profile's dictionary each time
//  the profile changes. ProfileModelWrapper sorts rows with sort descriptors
//  whose keys are the list's column identifiers (name, shortcut and command),
//  so those keys are read through key-value coding.
//

import XCTest
@testable import iTerm2SharedARC

final class ProfileTableRowTests: XCTestCase {
    // The values of the profile most tests look at. Each key holds a
    // different value, so a getter that read the wrong key would be seen.
    private let rowGUID = "ProfileTableRowTests-row"
    private let rowName = "Row Name"
    private let rowShortcut = "R"
    private let rowCommand = "/bin/row-command"

    // A second profile, added first, so that a row that found the wrong
    // profile would most likely find this one.
    private let otherGUID = "ProfileTableRowTests-other"

    // A model of its own for each test, which is never saved.
    private func makeEmptyModel() throws -> ProfileModel {
        return try XCTUnwrap(ProfileModel(name: "ProfileTableRowTests"))
    }

    private func makeModel() throws -> ProfileModel {
        let model = try makeEmptyModel()
        model.addBookmark([KEY_GUID: otherGUID, KEY_NAME: "Other Name", KEY_SHORTCUT: "O",
                           KEY_COMMAND_LINE: "/bin/other-command"])
        model.addBookmark([KEY_GUID: rowGUID, KEY_NAME: rowName, KEY_SHORTCUT: rowShortcut,
                           KEY_COMMAND_LINE: rowCommand])
        return model
    }

    // The dictionary the model holds for a GUID, as the model's own object:
    // rawData is the model's array of profiles, and reading its elements as
    // AnyObject keeps each dictionary's identity.
    private func modelsProfileObject(_ model: ProfileModel, guid: String) -> AnyObject? {
        return (model.rawData() ?? []).map { $0 as AnyObject }.first { profile in
            ((profile as? NSDictionary)?[KEY_GUID] as? String) == guid
        }
    }

    // Makes a row the way ProfileModelWrapper does, from a profile and the
    // model that holds it. The initializer's profile parameter is a Swift
    // dictionary or an NSDictionary depending on the class's declaration;
    // argumentForProfileParameter is overloaded on its result type so that
    // this line compiles against either declaration.
    private func makeRow(_ profile: NSDictionary?, model: ProfileModel?) -> ProfileTableRow {
        return ProfileTableRow(bookmark: argumentForProfileParameter(profile),
                               underlyingModel: model)
    }

    private func makeRow(guid: String, model: ProfileModel) throws -> ProfileTableRow {
        let profile = try XCTUnwrap(modelsProfileObject(model, guid: guid) as? NSDictionary)
        return makeRow(profile, model: model)
    }

    // The row's profile, read through key-value coding as the table's
    // callers see the object.
    private func bookmarkObject(_ row: ProfileTableRow) -> AnyObject? {
        return row.value(forKey: "bookmark") as AnyObject?
    }

    // MARK: - bookmark

    func testBookmarkIsTheModelsOwnProfileObject() throws {
        let model = try makeModel()
        let row = try makeRow(guid: rowGUID, model: model)
        let expected = try XCTUnwrap(modelsProfileObject(model, guid: rowGUID))
        let actual = try XCTUnwrap(bookmarkObject(row))
        XCTAssertTrue(actual === expected,
                      "The row returns the dictionary the model holds, not a copy of it")
        XCTAssertEqual((actual as? NSDictionary)?[KEY_NAME] as? String, rowName)
    }

    func testBookmarkReadsTheProfileTheModelHoldsNow() throws {
        let model = try makeModel()
        let row = try makeRow(guid: rowGUID, model: model)
        model.setBookmark([KEY_GUID: rowGUID, KEY_NAME: "Renamed", KEY_SHORTCUT: rowShortcut,
                           KEY_COMMAND_LINE: rowCommand],
                          withGuid: rowGUID)
        let current = try XCTUnwrap(modelsProfileObject(model, guid: rowGUID))
        XCTAssertTrue(bookmarkObject(row) === current,
                      "The row looks its profile up by GUID each time it is asked")
        XCTAssertEqual(row.name, "Renamed")
    }

    func testEverythingIsNilOnceTheProfileIsRemoved() throws {
        let model = try makeModel()
        let row = try makeRow(guid: rowGUID, model: model)
        model.removeProfile(withGuid: rowGUID)
        XCTAssertNil(bookmarkObject(row))
        XCTAssertNil(row.name)
        XCTAssertNil(row.shortcut)
        XCTAssertNil(row.command)
        XCTAssertNil(row.guid)
        XCTAssertEqual(row.default().intValue, 2, "A row with no profile is not the default")
    }

    func testRowMadeFromNoProfileHasNoBookmark() throws {
        let model = try makeModel()
        let row = makeRow(nil, model: model)
        XCTAssertNil(bookmarkObject(row), "With no GUID the model finds no profile")
        XCTAssertNil(row.name)
        XCTAssertNil(row.guid)
    }

    func testRowMadeFromAProfileWithoutAGUIDHasNoBookmark() throws {
        let model = try makeModel()
        let row = makeRow([KEY_NAME: rowName] as NSDictionary, model: model)
        XCTAssertNil(bookmarkObject(row))
        XCTAssertNil(row.name)
    }

    func testRowMadeWithoutAModelHasNoBookmark() throws {
        let model = try makeModel()
        let profile = try XCTUnwrap(modelsProfileObject(model, guid: rowGUID) as? NSDictionary)
        let row = makeRow(profile, model: nil)
        XCTAssertNil(bookmarkObject(row))
        XCTAssertNil(row.name)
    }

    func testRowFindsItsProfileByGUIDInTheModelItWasGiven() throws {
        // The dictionary passed in only supplies the GUID: the row reads the
        // profile with that GUID from the model, not the dictionary itself.
        let model = try makeModel()
        let row = makeRow([KEY_GUID: rowGUID, KEY_NAME: "Not In The Model"] as NSDictionary,
                          model: model)
        XCTAssertEqual(row.name, rowName)
    }

    // MARK: - name, shortcut, command, guid

    func testName() throws {
        let row = try makeRow(guid: rowGUID, model: try makeModel())
        XCTAssertEqual(row.name, rowName)
    }

    func testShortcut() throws {
        let row = try makeRow(guid: rowGUID, model: try makeModel())
        XCTAssertEqual(row.shortcut, rowShortcut)
    }

    func testCommand() throws {
        let row = try makeRow(guid: rowGUID, model: try makeModel())
        XCTAssertEqual(row.command, rowCommand)
    }

    func testGuid() throws {
        let row = try makeRow(guid: rowGUID, model: try makeModel())
        XCTAssertEqual(row.guid, rowGUID)
    }

    func testMissingShortcutIsNil() throws {
        let model = try makeEmptyModel()
        model.addBookmark([KEY_GUID: rowGUID, KEY_NAME: rowName])
        let row = try makeRow(guid: rowGUID, model: model)
        XCTAssertNil(row.shortcut)
    }

    // MARK: - default

    // The shared model's default profile decides, whichever model the row
    // came from: a row is the default when its profile has the same GUID.
    func testDefaultIsOneForTheSharedModelsDefaultProfile() throws {
        let sharedDefault = try XCTUnwrap(ProfileModel.sharedInstance()?.defaultBookmark(),
                                          "The test host has a default profile")
        let defaultGUID = try XCTUnwrap(sharedDefault[KEY_GUID] as? String)
        let model = try makeEmptyModel()
        model.addBookmark([KEY_GUID: defaultGUID, KEY_NAME: "Copy of the default"])
        let row = try makeRow(guid: defaultGUID, model: model)
        XCTAssertEqual(row.default(), NSNumber(value: 1))
    }

    func testDefaultIsTwoForAnyOtherProfile() throws {
        let row = try makeRow(guid: rowGUID, model: try makeModel())
        XCTAssertEqual(row.default(), NSNumber(value: 2))
    }

    // MARK: - Key-value coding, the door the sort descriptors use

    func testColumnKeysThroughKeyValueCoding() throws {
        let row = try makeRow(guid: rowGUID, model: try makeModel())
        XCTAssertEqual(row.value(forKey: "name") as? String, rowName)
        XCTAssertEqual(row.value(forKey: "shortcut") as? String, rowShortcut)
        XCTAssertEqual(row.value(forKey: "command") as? String, rowCommand)
        XCTAssertEqual(row.value(forKey: "guid") as? String, rowGUID)
        XCTAssertEqual(row.value(forKey: "default") as? NSNumber, NSNumber(value: 2))
    }

    // Three profiles whose names, shortcuts and commands each sort in a
    // different order, added in an order that is neither ascending nor
    // descending for any of them.
    private func makeSortingModel() throws -> ProfileModel {
        let model = try makeEmptyModel()
        model.addBookmark([KEY_GUID: "g1", KEY_NAME: "Bravo", KEY_SHORTCUT: "Z",
                           KEY_COMMAND_LINE: "/bin/m"])
        model.addBookmark([KEY_GUID: "g2", KEY_NAME: "Charlie", KEY_SHORTCUT: "X",
                           KEY_COMMAND_LINE: "/bin/z"])
        model.addBookmark([KEY_GUID: "g3", KEY_NAME: "Alpha", KEY_SHORTCUT: "Y",
                           KEY_COMMAND_LINE: "/bin/a"])
        return model
    }

    // Sorts rows the way -[ProfileModelWrapper sort] does, with
    // -[NSMutableArray sortUsingDescriptors:], and returns their GUIDs.
    private func sortedGUIDs(key: String, ascending: Bool) throws -> [String] {
        let model = try makeSortingModel()
        let rows = NSMutableArray()
        for guid in ["g1", "g2", "g3"] {
            rows.add(try makeRow(guid: guid, model: model))
        }
        rows.sort(using: [NSSortDescriptor(key: key, ascending: ascending)])
        return rows.map { (($0 as? ProfileTableRow)?.guid) ?? "" }
    }

    func testSortingByName() throws {
        XCTAssertEqual(try sortedGUIDs(key: "name", ascending: true), ["g3", "g1", "g2"])
        XCTAssertEqual(try sortedGUIDs(key: "name", ascending: false), ["g2", "g1", "g3"])
    }

    func testSortingByShortcut() throws {
        XCTAssertEqual(try sortedGUIDs(key: "shortcut", ascending: true), ["g2", "g3", "g1"])
        XCTAssertEqual(try sortedGUIDs(key: "shortcut", ascending: false), ["g1", "g3", "g2"])
    }

    func testSortingByCommand() throws {
        XCTAssertEqual(try sortedGUIDs(key: "command", ascending: true), ["g3", "g1", "g2"])
        XCTAssertEqual(try sortedGUIDs(key: "command", ascending: false), ["g2", "g1", "g3"])
    }

    // The same door through the class that makes and sorts the rows.
    func testProfileModelWrapperSortsAndFindsRows() throws {
        let model = try makeSortingModel()
        let wrapper = try XCTUnwrap(ProfileModelWrapper(model: model, profileTypes: .all))
        wrapper.sortDescriptors = [NSSortDescriptor(key: "shortcut", ascending: true)]
        wrapper.sort()
        let order = (0..<wrapper.numberOfBookmarks).map {
            wrapper.profile(at: $0)?[KEY_GUID] as? String
        }
        XCTAssertEqual(order, ["g2", "g3", "g1"])
        // -indexOfProfileWithGuid: compares each row's guid.
        XCTAssertEqual(wrapper.indexOfProfile(withGuid: "g1"), 2)
        XCTAssertEqual(wrapper.indexOfProfile(withGuid: "missing"), -1)
    }
}

// The argument the row's initializer takes for its profile, for each of the
// two types the initializer's declaration may give that parameter.
private func argumentForProfileParameter(_ profile: NSDictionary?) -> NSDictionary? {
    return profile
}

private func argumentForProfileParameter(_ profile: NSDictionary?) -> [AnyHashable: Any]? {
    return profile as? [AnyHashable: Any]
}
