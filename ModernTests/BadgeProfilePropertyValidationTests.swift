//
//  BadgeProfilePropertyValidationTests.swift
//  ModernTests
//
//  The Python API sets a session's profile properties through
//  -[PTYSession handleSetProfilePropertyForAssignments:scriptHistoryEntry:],
//  which refuses any value that +[iTermProfilePreferences valueIsLegal:forKey:]
//  does not accept. That method refuses every value for a key that has no
//  validation block, so each key the API can set needs one. These tests cover
//  the badge's font, maximum size and margins: profile.py sends the font as a
//  string and the sizes and margins as JSON numbers, and the Settings window
//  stores the sizes and margins as floating-point numbers.
//

import XCTest
@testable import iTerm2SharedARC

final class BadgeProfilePropertyValidationTests: XCTestCase {
    private var sharedGuids = [String]()
    private var sessions = [PTYSession]()

    private static let numericBadgeKeys = [
        KEY_BADGE_MAX_HEIGHT,
        KEY_BADGE_MAX_WIDTH,
        KEY_BADGE_RIGHT_MARGIN,
        KEY_BADGE_TOP_MARGIN,
    ]

    override func tearDown() {
        for session in sessions {
            if session.isDivorced, let guid = session.profile?[KEY_GUID] as? String {
                ProfileModel.sessionsInstance().removeProfile(withGuid: guid)
            }
        }
        sessions.removeAll()
        for guid in sharedGuids {
            ProfileModel.sharedInstance().removeProfile(withGuid: guid)
        }
        sharedGuids.removeAll()
        super.tearDown()
    }

    // Decodes JSON text the way the API server decodes a property's value
    // before it reaches the session, so the values tested have the same
    // classes as the values a script sends.
    private func decoded(_ json: String) throws -> Any {
        return try JSONSerialization.jsonObject(with: Data(json.utf8), options: [.fragmentsAllowed])
    }

    // MARK: - valueIsLegal:forKey:

    func testBadgeFontAcceptsAStringAndRefusesADictionary() throws {
        XCTAssertTrue(iTermProfilePreferences.valueIsLegal(try decoded("\"Helvetica\""), forKey: KEY_BADGE_FONT),
                      "A font name, as profile.py sends it, is legal for the badge font")
        XCTAssertFalse(iTermProfilePreferences.valueIsLegal(try decoded("{\"a\": 1}"), forKey: KEY_BADGE_FONT),
                       "A dictionary is not legal for the badge font")
        XCTAssertFalse(iTermProfilePreferences.valueIsLegal(try decoded("12"), forKey: KEY_BADGE_FONT),
                       "A number is not legal for the badge font")
    }

    func testBadgeMaxHeightAcceptsNumbersAndRefusesOtherTypes() throws {
        try assertAcceptsNumbersAndRefusesOtherTypes(KEY_BADGE_MAX_HEIGHT)
    }

    func testBadgeMaxWidthAcceptsNumbersAndRefusesOtherTypes() throws {
        try assertAcceptsNumbersAndRefusesOtherTypes(KEY_BADGE_MAX_WIDTH)
    }

    func testBadgeRightMarginAcceptsNumbersAndRefusesOtherTypes() throws {
        try assertAcceptsNumbersAndRefusesOtherTypes(KEY_BADGE_RIGHT_MARGIN)
    }

    func testBadgeTopMarginAcceptsNumbersAndRefusesOtherTypes() throws {
        try assertAcceptsNumbersAndRefusesOtherTypes(KEY_BADGE_TOP_MARGIN)
    }

    // An integer is what profile.py's type hints ask for, and a fraction is
    // what the Settings window stores, so both must be legal. A dictionary or
    // a string must not be.
    private func assertAcceptsNumbersAndRefusesOtherTypes(_ key: String,
                                                          file: StaticString = #filePath,
                                                          line: UInt = #line) throws {
        XCTAssertTrue(iTermProfilePreferences.valueIsLegal(try decoded("10"), forKey: key),
                      "An integer is legal for \(key)", file: file, line: line)
        XCTAssertTrue(iTermProfilePreferences.valueIsLegal(try decoded("0.25"), forKey: key),
                      "A floating-point number is legal for \(key)", file: file, line: line)
        XCTAssertFalse(iTermProfilePreferences.valueIsLegal(try decoded("{\"a\": 1}"), forKey: key),
                       "A dictionary is not legal for \(key)", file: file, line: line)
        XCTAssertFalse(iTermProfilePreferences.valueIsLegal(try decoded("\"10\""), forKey: key),
                       "A string is not legal for \(key)", file: file, line: line)
    }

    // When a program asks to change profile properties with a control
    // sequence, the session accepts only values that valueIsLegal:forKey:
    // accepts, and the prompt that asks the user names each property by its
    // description. A key without one is named “(null)” when it is the only
    // property being changed.
    func testBadgeKeysHaveDescriptions() {
        for key in [KEY_BADGE_FONT] + Self.numericBadgeKeys {
            XCTAssertNotNil(iTermProfilePreferences.description(forKey: key),
                            "\(key) has a description for the prompt that asks to change it")
        }
    }

    // MARK: - The session's handler for the API

    // A new shared profile and a session that uses it. The session is
    // synthetic, so it has no window and runs no program.
    private func makeSession() -> PTYSession {
        var profile = ProfileModel.sharedInstance().defaultBookmark() ?? [:]
        let guid = ProfileModel.freshGuid()!
        profile[KEY_GUID] = guid
        profile[KEY_NAME] = "BadgeProfilePropertyValidationTests \(guid)"
        profile.removeValue(forKey: KEY_ORIGINAL_GUID)
        for key in [KEY_BADGE_FONT] + Self.numericBadgeKeys {
            profile.removeValue(forKey: key)
        }
        ProfileModel.sharedInstance().addBookmark(profile)
        sharedGuids.append(guid)

        let session = PTYSession(synthetic: false)!
        session.profile = ProfileModel.sharedInstance().bookmark(withGuid: guid)
        sessions.append(session)
        return session
    }

    private func set(_ assignments: [(String, String)],
                     on session: PTYSession) throws -> ITMSetProfilePropertyResponse_Status {
        let tuples = try assignments.map { key, json in
            iTermTuple<NSString, AnyObject>(object: key as NSString,
                                            andObject: try decoded(json) as AnyObject)
        }
        return session.handleSetProfileProperty(forAssignments: tuples, scriptHistoryEntry: nil)
    }

    func testSessionRefusesABadgeFontOfTheWrongTypeAndAcceptsAString() throws {
        let session = makeSession()

        XCTAssertEqual(try set([(KEY_BADGE_FONT, "{\"a\": 1}")], on: session), .requestMalformed,
                       "A dictionary is refused as the badge font")
        XCTAssertNil(session.profile?[KEY_BADGE_FONT], "A refused value does not reach the profile")

        XCTAssertEqual(try set([(KEY_BADGE_FONT, "\"Helvetica\"")], on: session), .ok,
                       "A font name is accepted as the badge font")
        XCTAssertEqual(session.profile?[KEY_BADGE_FONT] as? String, "Helvetica",
                       "The accepted font name is in the session's profile")
    }

    func testSessionAcceptsBadgeSizesAndMargins() throws {
        let session = makeSession()
        let values = [
            (KEY_BADGE_MAX_HEIGHT, "0.25"),
            (KEY_BADGE_MAX_WIDTH, "0.5"),
            (KEY_BADGE_RIGHT_MARGIN, "12"),
            (KEY_BADGE_TOP_MARGIN, "7"),
        ]

        XCTAssertEqual(try set(values, on: session), .ok,
                       "Numbers are accepted for the badge's sizes and margins")
        for (key, json) in values {
            let expected = try XCTUnwrap(try decoded(json) as? NSNumber)
            XCTAssertEqual(session.profile?[key] as? NSNumber, expected,
                           "The accepted value of \(key) is in the session's profile")
        }
    }
}
