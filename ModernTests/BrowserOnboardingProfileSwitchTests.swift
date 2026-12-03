//
//  BrowserOnboardingProfileSwitchTests.swift
//  ModernTests
//
//  The browser's onboarding pages offer to switch the session to the browser
//  profile. After that switch the session must follow the profile it switched
//  to: an edit to the new profile in Settings reaches the session, and an edit
//  to the profile the session had before does not. The switch keeps a name the
//  user gave the session and otherwise takes the new profile's name.
//

import XCTest
@testable import iTerm2SharedARC

@MainActor
final class BrowserOnboardingProfileSwitchTests: XCTestCase {
    private var sharedGuids = [String]()
    private var sessionGuids = Set<String>()
    private var sessions = [PTYSession]()

    override func tearDown() async throws {
        await MainActor.run {
            for session in sessions {
                if let guid = session.profile?[KEY_GUID] as? String {
                    sessionGuids.insert(guid)
                }
            }
            for guid in sessionGuids where !sharedGuids.contains(guid) {
                ProfileModel.sessionsInstance().removeProfile(withGuid: guid)
            }
            for guid in sharedGuids {
                ProfileModel.sharedInstance().removeProfile(withGuid: guid)
            }
            sessions = []
            sessionGuids = []
            sharedGuids = []
        }
        try await super.tearDown()
    }

    // Adds a profile to the shared model with the given name and browser zoom.
    private func addSharedProfile(name: String, zoom: Double) -> String {
        var profile = ProfileModel.sharedInstance().defaultBookmark() ?? [:]
        let guid = ProfileModel.freshGuid()!
        profile[KEY_GUID] = guid
        profile[KEY_NAME] = "BrowserOnboardingProfileSwitchTests \(name) \(guid)"
        profile.removeValue(forKey: KEY_ORIGINAL_GUID)
        profile[KEY_BROWSER_ZOOM] = zoom
        ProfileModel.sharedInstance().addBookmark(profile)
        sharedGuids.append(guid)
        return guid
    }

    private func sharedProfile(_ guid: String) throws -> [AnyHashable: Any] {
        return try XCTUnwrap(ProfileModel.sharedInstance().bookmark(withGuid: guid))
    }

    // Edits the shared profile as Settings does and has the session reload, as
    // the session's window does when Settings posts its reload notification.
    private func editShared(guid: String, zoom: Double, session: PTYSession) throws {
        var profile = try sharedProfile(guid)
        profile[KEY_BROWSER_ZOOM] = zoom
        ProfileModel.sharedInstance().setBookmark(profile, withGuid: guid)
        session.reloadProfile()
    }

    // A session using the shared profile `guid` with no changes of its own.
    private func makeSession(profileGuid guid: String) throws -> PTYSession {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        session.profile = try sharedProfile(guid)
        sessions.append(session)
        XCTAssertFalse(session.isDivorced)
        return session
    }

    // A session using the shared profile `guid`, divorced the way becoming a
    // browser divorces it: by clearing a terminal-only key for this session.
    private func makeDivorcedSession(profileGuid guid: String) throws -> PTYSession {
        let session = try makeSession(profileGuid: guid)
        session.setSessionSpecificProfileValues([KEY_INITIAL_TEXT: NSNull()], reload: false)
        XCTAssertTrue(session.isDivorced, "Clearing a key for this session divorces it")
        rememberSessionGuid(session)
        return session
    }

    private func rememberSessionGuid(_ session: PTYSession) {
        if let guid = session.profile?[KEY_GUID] as? String {
            sessionGuids.insert(guid)
        }
    }

    private func zoom(_ session: PTYSession) -> Double {
        return iTermProfilePreferences.double(forKey: KEY_BROWSER_ZOOM, inProfile: session.profile)
    }

    // Switches as the onboarding page does, then reloads as the session's
    // window does whenever any profile changes, so the test also shows that a
    // later reload keeps the switch.
    private func switchFromOnboarding(_ session: PTYSession, to guid: String) {
        session.switchToProfileFromBrowserOnboarding(guid: guid)
        rememberSessionGuid(session)
        session.reloadProfile()
        rememberSessionGuid(session)
    }

    // The bug's own scenario: after the switch, an edit to the new profile for
    // a key the old profile had a different value for reaches the session.
    private func checkEditToNewProfileReachesSession(_ session: PTYSession,
                                                     newGuid: String) throws {
        switchFromOnboarding(session, to: newGuid)
        XCTAssertEqual(zoom(session), 175, "The session takes the new profile's zoom")
        XCTAssertEqual(session.originalProfile?[KEY_GUID] as? String, newGuid,
                       "The session follows the profile it switched to")

        try editShared(guid: newGuid, zoom: 200, session: session)
        XCTAssertEqual(zoom(session), 200,
                       "An edit to the profile the session switched to reaches the session")
    }

    func testEditToNewProfileAfterOnboardingSwitchReachesTheSession() throws {
        let old = addSharedProfile(name: "A", zoom: 150)
        let new = addSharedProfile(name: "B", zoom: 175)
        let session = try makeSession(profileGuid: old)
        try checkEditToNewProfileReachesSession(session, newGuid: new)
    }

    func testEditToNewProfileAfterOnboardingSwitchReachesADivorcedSession() throws {
        let old = addSharedProfile(name: "A", zoom: 150)
        let new = addSharedProfile(name: "B", zoom: 175)
        let session = try makeDivorcedSession(profileGuid: old)
        try checkEditToNewProfileReachesSession(session, newGuid: new)
    }

    // After the switch, an edit to the profile the session had before, for a
    // key the new profile sets differently, does not reach the session.
    func testEditToOldProfileAfterOnboardingSwitchDoesNotReachTheSession() throws {
        let old = addSharedProfile(name: "A", zoom: 150)
        let new = addSharedProfile(name: "B", zoom: 175)
        let session = try makeDivorcedSession(profileGuid: old)
        switchFromOnboarding(session, to: new)
        XCTAssertEqual(zoom(session), 175)

        try editShared(guid: old, zoom: 125, session: session)
        XCTAssertEqual(zoom(session), 175,
                       "An edit to the profile the session left does not reach the session")
    }

    // A session the user never renamed takes the new profile's name.
    func testOnboardingSwitchTakesTheNewProfilesName() throws {
        let old = addSharedProfile(name: "A", zoom: 150)
        let new = addSharedProfile(name: "B", zoom: 175)
        let session = try makeDivorcedSession(profileGuid: old)
        switchFromOnboarding(session, to: new)
        XCTAssertEqual(session.profile?[KEY_NAME] as? String,
                       try sharedProfile(new)[KEY_NAME] as? String)
    }

    // A session the user renamed for itself alone keeps that name.
    func testOnboardingSwitchKeepsANameGivenToTheSession() throws {
        let old = addSharedProfile(name: "A", zoom: 150)
        let new = addSharedProfile(name: "B", zoom: 175)
        let session = try makeSession(profileGuid: old)
        session.setSessionSpecificProfileValues([KEY_NAME: "Renamed for this session"])
        XCTAssertTrue(session.isDivorced)
        rememberSessionGuid(session)
        switchFromOnboarding(session, to: new)
        XCTAssertEqual(session.profile?[KEY_NAME] as? String, "Renamed for this session")
        XCTAssertEqual(zoom(session), 175)
    }
}
