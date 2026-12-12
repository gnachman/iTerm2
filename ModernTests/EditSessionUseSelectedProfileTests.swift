//
//  EditSessionUseSelectedProfileTests.swift
//  ModernTests
//
//  Edit Session › Use Selected Profile (EditSessionProfileActions.useProfile). After it, the
//  session follows the profile it switched to: later edits to that profile reach the session,
//  including settings the two profiles had different values for. The session keeps a name the
//  user gave it and its protection from automatic profile switching.
//

import XCTest
@testable import iTerm2SharedARC

@MainActor
final class EditSessionUseSelectedProfileTests: XCTestCase {
    private var sharedGuids = [String]()
    private var sessionGuids = Set<String>()
    private var sessions = [PTYSession]()
    /// What Edit Session was shown for.
    private var editedGuids = [String]()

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

    private func addSharedProfile(name: String, lines: Int) -> String {
        var profile = ProfileModel.sharedInstance().defaultBookmark() ?? [:]
        let guid = ProfileModel.freshGuid()!
        profile[KEY_GUID] = guid
        profile[KEY_NAME] = "EditSessionUseSelectedProfileTests \(name) \(guid)"
        profile.removeValue(forKey: KEY_ORIGINAL_GUID)
        profile[KEY_CUSTOM_COMMAND] = kProfilePreferenceCommandTypeLoginShellValue
        profile[KEY_SCROLLBACK_LINES] = lines
        ProfileModel.sharedInstance().addBookmark(profile)
        sharedGuids.append(guid)
        return guid
    }

    private func shared(_ guid: String) throws -> [AnyHashable: Any] {
        try XCTUnwrap(ProfileModel.sharedInstance().bookmark(withGuid: guid))
    }

    private func makeSession(profileGuid guid: String) throws -> PTYSession {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        session.profile = try shared(guid)
        sessions.append(session)
        return session
    }

    private func remember(_ session: PTYSession) {
        if let guid = session.profile?[KEY_GUID] as? String {
            sessionGuids.insert(guid)
        }
    }

    private func lines(_ session: PTYSession) -> Int {
        Int(iTermProfilePreferences.int(forKey: KEY_SCROLLBACK_LINES, inProfile: session.profile))
    }

    /// Switches as Use Selected Profile does, then reloads as the session's window does when
    /// profiles change, so a later reload keeps the switch.
    private func useSelectedProfile(_ session: PTYSession, guid: String) {
        EditSessionProfileActions.useProfile(guid: guid, for: session) { [weak self] _, guid in
            self?.editedGuids.append(guid)
        }
        remember(session)
        session.reloadProfile()
        remember(session)
    }

    private func editShared(_ guid: String, lines: Int, session: PTYSession) throws {
        var profile = try shared(guid)
        profile[KEY_SCROLLBACK_LINES] = lines
        ProfileModel.sharedInstance().setBookmark(profile, withGuid: guid)
        session.reloadProfile()
        remember(session)
    }

    /// The bug: an edit to the chosen profile, for a setting the old one had a different value
    /// for, didn't reach the session.
    func testEditToChosenProfileReachesTheSession() throws {
        let old = addSharedProfile(name: "A", lines: 1000)
        let new = addSharedProfile(name: "B", lines: 2000)
        let session = try makeSession(profileGuid: old)
        useSelectedProfile(session, guid: new)
        XCTAssertEqual(lines(session), 2000, "The session takes the chosen profile's settings")
        XCTAssertEqual(session.originalProfile?[KEY_GUID] as? String, new, "It follows the chosen profile")
        try editShared(new, lines: 3000, session: session)
        XCTAssertEqual(lines(session), 3000, "An edit to the chosen profile reaches the session")
    }

    /// A session protected from automatic profile switching stays protected, and still follows
    /// the chosen profile's other settings.
    func testKeepsProtectionFromAutomaticSwitching() throws {
        let old = addSharedProfile(name: "A", lines: 1000)
        let new = addSharedProfile(name: "B", lines: 2000)
        let session = try makeSession(profileGuid: old)
        session.setSessionSpecificProfileValues([KEY_PREVENT_APS: true])
        remember(session)
        useSelectedProfile(session, guid: new)
        XCTAssertTrue(iTermProfilePreferences.bool(forKey: KEY_PREVENT_APS, inProfile: session.profile))
        try editShared(new, lines: 3000, session: session)
        XCTAssertEqual(lines(session), 3000)
    }

    /// A name the user gave the session is kept; otherwise it takes the chosen profile's.
    func testName() throws {
        let old = addSharedProfile(name: "A", lines: 1000)
        let new = addSharedProfile(name: "B", lines: 2000)
        let plain = try makeSession(profileGuid: old)
        useSelectedProfile(plain, guid: new)
        XCTAssertEqual(plain.profile?[KEY_NAME] as? String, try shared(new)[KEY_NAME] as? String)

        let renamed = try makeSession(profileGuid: old)
        renamed.setSessionSpecificProfileValues([KEY_NAME: "Mine"])
        remember(renamed)
        useSelectedProfile(renamed, guid: new)
        XCTAssertEqual(renamed.profile?[KEY_NAME] as? String, "Mine")
        // Its title shows the name, as renaming it made it.
        let components = iTermTitleComponents(rawValue: UInt(iTermProfilePreferences.unsignedInteger(forKey: KEY_TITLE_COMPONENTS, inProfile: renamed.profile)))
        XCTAssertFalse(components.isDisjoint(with: [.sessionName, .profileAndSessionName, .temporarySessionName, .custom]),
                       "The title shows the session's name")
        // Still, after the chosen profile is edited.
        try editShared(new, lines: 3000, session: renamed)
        XCTAssertEqual(renamed.profile?[KEY_NAME] as? String, "Mine")
        XCTAssertEqual(lines(renamed), 3000)
    }

    /// Edit Session edits the session's own copy of its profile afterwards: one the session uses,
    /// so edits made there reach it.
    func testSessionHasAnEditableCopy() throws {
        let old = addSharedProfile(name: "A", lines: 1000)
        let new = addSharedProfile(name: "B", lines: 2000)
        let session = try makeSession(profileGuid: old)
        useSelectedProfile(session, guid: new)
        XCTAssertTrue(session.isDivorced)
        let guid = try XCTUnwrap(session.profile?[KEY_GUID] as? String)
        XCTAssertNotNil(ProfileModel.sessionsInstance().bookmark(withGuid: guid))
        XCTAssertEqual(editedGuids.last, guid, "Edit Session edits the session's copy")
        XCTAssertEqual(session.originalProfile?[KEY_GUID] as? String, new)
        try editShared(new, lines: 3000, session: session)
        XCTAssertEqual(lines(session), 3000, "Still following the chosen profile")
    }

    /// Gives a session a name with a value from a URL in it, as opening an ssh: URL does.
    private func makeSessionWithSubstitutedName(profileGuid: String) throws -> (session: PTYSession, name: String, format: String) {
        let session = try makeSession(profileGuid: profileGuid)
        let values = SubstitutedProfileName.profileValues(name: "ssh $$USER$$",
                                                          profile: session.profile,
                                                          substitutions: ["$$USER$$": #"\(f())"#])
        session.setSessionSpecificProfileValues(values)
        remember(session)
        return (session, #"ssh \(f())"#, #"ssh \\(f())"#)
    }

    private func autoNameFormat(_ session: PTYSession) -> String? {
        session.genericScope.value(forVariableName: "autoNameFormat") as? String
    }

    /// The kept name must not become an interpolated string that calls functions.
    func testSubstitutedNameStaysEscaped() throws {
        let old = addSharedProfile(name: "A", lines: 1000)
        let new = addSharedProfile(name: "B", lines: 2000)
        let (session, name, format) = try makeSessionWithSubstitutedName(profileGuid: old)
        XCTAssertEqual(autoNameFormat(session), format)
        useSelectedProfile(session, guid: new)
        XCTAssertEqual(session.profile?[KEY_NAME] as? String, name)
        XCTAssertEqual(autoNameFormat(session), format)
        try editShared(new, lines: 3000, session: session)
        XCTAssertEqual(autoNameFormat(session), format)
    }

    /// As a program changing the session's profile with a control sequence does.
    func testSubstitutedNameStaysEscapedWhenSwitchPreservesName() throws {
        let old = addSharedProfile(name: "A", lines: 1000)
        let new = addSharedProfile(name: "B", lines: 2000)
        let (session, name, format) = try makeSessionWithSubstitutedName(profileGuid: old)
        XCTAssertTrue(session.setProfile(try shared(new), preservingName: true))
        remember(session)
        XCTAssertEqual(session.profile?[KEY_NAME] as? String, name)
        session.reloadProfile()
        XCTAssertNotEqual(autoNameFormat(session), name)
        XCTAssertTrue([format, try shared(new)[KEY_NAME] as? String].contains(autoNameFormat(session)))
    }

    /// The path for a session that has closed.
    func testSubstitutedNameStaysEscapedInSessionProfile() throws {
        let old = addSharedProfile(name: "A", lines: 1000)
        let new = addSharedProfile(name: "B", lines: 2000)
        let (session, name, format) = try makeSessionWithSubstitutedName(profileGuid: old)
        let guid = try XCTUnwrap(session.profile?[KEY_GUID] as? String)
        ProfileModel.sessionsInstance().setProfilePreservingGuidWithGuid(guid, fromProfile: try shared(new), overrides: [:])
        let profile = try XCTUnwrap(ProfileModel.sessionsInstance().bookmark(withGuid: guid))
        XCTAssertEqual(profile[KEY_NAME] as? String, name)
        XCTAssertEqual(SubstitutedProfileName.format(forName: name, profile: profile), format)
    }
}
