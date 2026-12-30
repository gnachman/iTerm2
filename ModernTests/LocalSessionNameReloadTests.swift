//
//  LocalSessionNameReloadTests.swift
//  ModernTests
//
//  A session renamed for itself alone keeps the title a program set after the
//  rename when its profile reloads for an unrelated reason, like a font size
//  change. Renaming it again, even to the name it already has, shows the name.
//  Issue 13329.
//

import XCTest
@testable import iTerm2SharedARC

final class LocalSessionNameReloadTests: XCTestCase {
    private var sharedGuid: String?
    private var sessions = [PTYSession]()

    override func tearDown() {
        for session in sessions {
            if let guid = session.profile?[KEY_GUID] as? String, guid != sharedGuid {
                ProfileModel.sessionsInstance().removeProfile(withGuid: guid)
            }
        }
        if let sharedGuid {
            ProfileModel.sharedInstance().removeProfile(withGuid: sharedGuid)
        }
        sessions = []
        sharedGuid = nil
        super.tearDown()
    }

    // A session using a new shared profile, renamed “Chat” for itself alone,
    // after which a program set its title to “NightShift”.
    private func makeRenamedSessionWithProgramTitle() throws -> PTYSession {
        var profile = ProfileModel.sharedInstance().defaultBookmark() ?? [:]
        let guid = ProfileModel.freshGuid()!
        profile[KEY_GUID] = guid
        profile[KEY_NAME] = "LocalSessionNameReloadTests \(guid)"
        profile.removeValue(forKey: KEY_ORIGINAL_GUID)
        // Show the session's name, so a program's title never changes the profile later.
        profile[KEY_TITLE_COMPONENTS] = iTermTitleComponents.sessionName.rawValue
        ProfileModel.sharedInstance().addBookmark(profile)
        sharedGuid = guid

        let session = try XCTUnwrap(PTYSession(synthetic: false))
        session.profile = try XCTUnwrap(ProfileModel.sharedInstance().bookmark(withGuid: guid))
        sessions.append(session)
        session.didInitializeSession(withName: "Chat")
        session.setSessionSpecificProfileValues([KEY_NAME: "Chat"])
        XCTAssertTrue(session.isDivorced)
        XCTAssertEqual(autoNameFormat(session), "Chat")

        session.screenSetIconName("NightShift")
        XCTAssertEqual(autoNameFormat(session), "NightShift")
        return session
    }

    private func autoNameFormat(_ session: PTYSession) -> String? {
        return session.genericScope.value(forVariableName: iTermVariableKeySessionAutoNameFormat) as? String
    }

    // Runs the session's iterm2.set_name method, which `it2 session set-name` uses.
    private func setNameFromAPI(_ session: PTYSession, _ name: String) throws {
        let registry = try XCTUnwrap(session.objectMethodRegistry())
        let signature = iTermFunctionSignatureFromNamespaceAndNameAndArguments("iterm2", "set_name", ["name"])
        let method = try XCTUnwrap(registry.method(withSignature: signature))
        var called = false
        method.call(withArguments: ["name": name]) { _, error in
            XCTAssertNil(error)
            called = true
        }
        XCTAssertTrue(called)
    }

    func testAnUnrelatedProfileChangeKeepsTheProgramsTitle() throws {
        let session = try makeRenamedSessionWithProgramTitle()
        session.setSessionSpecificProfileValues([KEY_INITIAL_TEXT: "echo LocalSessionNameReloadTests"])
        XCTAssertEqual(autoNameFormat(session), "NightShift")
    }

    func testReloadingTheProfileKeepsTheProgramsTitle() throws {
        let session = try makeRenamedSessionWithProgramTitle()
        session.reloadProfile()
        XCTAssertEqual(autoNameFormat(session), "NightShift")
    }

    func testRenamingToANewNameShowsIt() throws {
        let session = try makeRenamedSessionWithProgramTitle()
        session.setSessionSpecificProfileValues([KEY_NAME: "Review"])
        XCTAssertEqual(autoNameFormat(session), "Review")
    }

    func testSetNameToTheSameNameShowsIt() throws {
        let session = try makeRenamedSessionWithProgramTitle()
        try setNameFromAPI(session, "Chat")
        XCTAssertEqual(autoNameFormat(session), "Chat")
    }

    func testSetNameToANewNameShowsIt() throws {
        let session = try makeRenamedSessionWithProgramTitle()
        try setNameFromAPI(session, "Review")
        XCTAssertEqual(autoNameFormat(session), "Review")
    }

    func testPoppingTheLastTitleShowsTheLocalNameAgain() throws {
        let session = try makeRenamedSessionWithProgramTitle()
        session.popIconTitle()
        XCTAssertEqual(autoNameFormat(session), "Chat")
    }

    func testSetNameToTheSharedProfilesNameShowsIt() throws {
        let session = try makeRenamedSessionWithProgramTitle()
        let sharedName = try XCTUnwrap(session.originalProfile?[KEY_NAME] as? String)
        try setNameFromAPI(session, sharedName)
        XCTAssertEqual(autoNameFormat(session), sharedName)
    }

    // AppleScript's “set name of session”.
    func testAppleScriptSetNameToTheSameNameShowsIt() throws {
        let session = try makeRenamedSessionWithProgramTitle()
        session.perform(NSSelectorFromString("setName:"), with: "Chat")
        XCTAssertEqual(autoNameFormat(session), "Chat")
    }

    func testPoppingTheLastTitleShowsTheLocalNameEvenWithATriggerTitle() throws {
        let session = try makeRenamedSessionWithProgramTitle()
        session.triggerSideEffectSetTitle("Trigger title")
        session.screenSetIconName("NightShift")
        session.popIconTitle()
        XCTAssertEqual(autoNameFormat(session), "Chat")
    }

    // A split pane made from a renamed session has its name, as the profile it starts with.
    func testANewSplitPaneKeepsTheProgramsTitle() throws {
        let parent = try makeRenamedSessionWithProgramTitle()
        let child = try XCTUnwrap(PTYSession(synthetic: false))
        sessions.append(child)
        child.profile = try XCTUnwrap(parent.profile)
        child.didInitializeSession(withName: "Chat")
        child.inheritDivorce(from: parent, decree: "LocalSessionNameReloadTests")
        child.screenSetIconName("vim")
        child.setSessionSpecificProfileValues([KEY_INITIAL_TEXT: "echo LocalSessionNameReloadTests"])
        XCTAssertEqual(autoNameFormat(child), "vim")
    }
}
