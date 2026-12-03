//
//  OpenQuicklyChangeProfileNameTests.swift
//  ModernTests
//
//  Open Quickly's “Change current session's profile” switches the session to
//  a shared profile. A session the user never renamed takes the new profile's
//  name; a session the user renamed for itself alone keeps that name. Nothing
//  is put on screen.
//

import XCTest
@testable import iTerm2SharedARC

// The Open Quickly window controller's private method that switches a
// session's profile, sent by name.
@objc private protocol OpenQuicklyChangeProfile {
    @objc(changeProfileOfSession:toProfile:)
    func changeProfile(of session: PTYSession, to profile: [AnyHashable: Any])
}

final class OpenQuicklyChangeProfileNameTests: XCTestCase {
    private var sharedGuids = [String]()
    private var sessions = [PTYSession]()

    override func tearDown() {
        for session in sessions {
            if let guid = session.profile?[KEY_GUID] as? String, !sharedGuids.contains(guid) {
                ProfileModel.sessionsInstance().removeProfile(withGuid: guid)
            }
        }
        for guid in sharedGuids {
            ProfileModel.sharedInstance().removeProfile(withGuid: guid)
        }
        sessions = []
        sharedGuids = []
        super.tearDown()
    }

    // Adds a profile with a unique name to the shared model.
    private func addSharedProfile(name: String) -> String {
        var profile = ProfileModel.sharedInstance().defaultBookmark() ?? [:]
        let guid = ProfileModel.freshGuid()!
        profile[KEY_GUID] = guid
        profile[KEY_NAME] = "OpenQuicklyChangeProfileNameTests \(name) \(guid)"
        profile.removeValue(forKey: KEY_ORIGINAL_GUID)
        ProfileModel.sharedInstance().addBookmark(profile)
        sharedGuids.append(guid)
        return guid
    }

    private func sharedProfile(_ guid: String) throws -> [AnyHashable: Any] {
        return try XCTUnwrap(ProfileModel.sharedInstance().bookmark(withGuid: guid))
    }

    // A session using the shared profile `guid` with no changes of its own.
    private func makeSession(profileGuid guid: String) throws -> PTYSession {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        session.profile = try sharedProfile(guid)
        sessions.append(session)
        XCTAssertFalse(session.isDivorced)
        return session
    }

    // The format the session's name as shown is built from.
    private func autoNameFormat(_ session: PTYSession) -> String? {
        return session.genericScope.value(forVariableName: iTermVariableKeySessionAutoNameFormat) as? String
    }

    private func changeProfileFromOpenQuickly(_ session: PTYSession, to guid: String) throws {
        let controller = iTermOpenQuicklyWindowController()
        let changer = unsafeBitCast(controller, to: OpenQuicklyChangeProfile.self)
        changer.changeProfile(of: session, to: try sharedProfile(guid))
    }

    func testASessionThatWasNeverRenamedTakesTheNewProfilesName() throws {
        let old = addSharedProfile(name: "B")
        let new = addSharedProfile(name: "P")
        let session = try makeSession(profileGuid: old)
        try changeProfileFromOpenQuickly(session, to: new)
        let newName = try sharedProfile(new)[KEY_NAME] as? String
        XCTAssertEqual(session.profile?[KEY_NAME] as? String, newName)
        // The session's name as shown comes from its auto name format.
        XCTAssertEqual(autoNameFormat(session), newName)
        XCTAssertEqual(session.originalProfile?[KEY_GUID] as? String, new)
    }

    func testADivorcedSessionThatWasNeverRenamedTakesTheNewProfilesName() throws {
        let old = addSharedProfile(name: "B")
        let new = addSharedProfile(name: "P")
        let session = try makeSession(profileGuid: old)
        session.setSessionSpecificProfileValues([KEY_INITIAL_TEXT: "echo hi"], reload: false)
        XCTAssertTrue(session.isDivorced)
        try changeProfileFromOpenQuickly(session, to: new)
        let newName = try sharedProfile(new)[KEY_NAME] as? String
        XCTAssertEqual(session.profile?[KEY_NAME] as? String, newName)
    }

    func testASessionRenamedForItselfKeepsItsName() throws {
        let old = addSharedProfile(name: "B")
        let new = addSharedProfile(name: "P")
        let session = try makeSession(profileGuid: old)
        session.setSessionSpecificProfileValues([KEY_NAME: "Renamed for this session"])
        XCTAssertTrue(session.isDivorced)
        let nameShownBefore = autoNameFormat(session)
        try changeProfileFromOpenQuickly(session, to: new)
        XCTAssertEqual(session.profile?[KEY_NAME] as? String, "Renamed for this session")
        XCTAssertEqual(autoNameFormat(session), nameShownBefore)
        XCTAssertEqual(session.originalProfile?[KEY_GUID] as? String, new)
    }
}
