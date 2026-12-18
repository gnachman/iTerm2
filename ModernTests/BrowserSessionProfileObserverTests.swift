//
//  BrowserSessionProfileObserverTests.swift
//  ModernTests
//
//  A browser session reads the settings that belong to it alone (zoom,
//  triggers, Instant Replay) through the profile observer that the session
//  makes for its browser. These tests check that the observer reports the session's current
//  profile whatever replaced it: an edit for this session alone, an edit to the
//  shared profile it follows, or a switch to another profile (Edit Session >
//  Use Selected Profile, Change Profile). Deleting
//  the shared profile changes nothing, because the session keeps its own copy.
//

import XCTest
@testable import iTerm2SharedARC

@MainActor
final class BrowserSessionProfileObserverTests: XCTestCase {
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
            for guid in sessionGuids {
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

    // Adds a profile to the shared model with the given browser zoom.
    private func addSharedProfile(zoom: Double) -> String {
        var profile = ProfileModel.sharedInstance().defaultBookmark() ?? [:]
        let guid = ProfileModel.freshGuid()!
        profile[KEY_GUID] = guid
        profile[KEY_NAME] = "BrowserSessionProfileObserverTests \(guid)"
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

    // A session using the shared profile `guid`, divorced the way becoming a
    // browser divorces it: by clearing a terminal-only key for this session.
    private func makeBrowserLikeSession(profileGuid guid: String) throws -> PTYSession {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        session.profile = try sharedProfile(guid)
        sessions.append(session)
        session.setSessionSpecificProfileValues([KEY_INITIAL_TEXT: NSNull()], reload: false)
        XCTAssertTrue(session.isDivorced, "Clearing a key for this session divorces it")
        if let divorcedGuid = session.profile?[KEY_GUID] as? String {
            sessionGuids.insert(divorcedGuid)
        }
        return session
    }

    // The observer delivers its callbacks in tasks on the main actor. A task
    // enqueued after them runs after them, so waiting for it means every
    // callback already enqueued has run.
    private func drainMainActor() async {
        let drained = expectation(description: "main actor drained")
        Task { @MainActor in
            drained.fulfill()
        }
        await fulfillment(of: [drained], timeout: 30)
    }

    private struct Call: Equatable {
        var old: Double
        var new: Double
    }

    // Switching the session to another profile with a different zoom is reported.
    func testSwitchingToAnotherProfileReportsTheNewProfilesValue() async throws {
        let first = addSharedProfile(zoom: 150)
        let second = addSharedProfile(zoom: 175)
        let session = try makeBrowserLikeSession(profileGuid: first)
        let observer = session.makeBrowserProfileObserver()
        XCTAssertEqual(observer.value(KEY_BROWSER_ZOOM) as Double, 150)
        var calls = [Call]()
        observer.observeDouble(key: KEY_BROWSER_ZOOM) { old, new in
            calls.append(Call(old: old, new: new))
        }

        XCTAssertTrue(session.setProfile(try sharedProfile(second), preservingName: false))
        await drainMainActor()

        XCTAssertEqual(observer.value(KEY_BROWSER_ZOOM) as Double, 175,
                       "The observer reads the profile the session switched to")
        XCTAssertEqual(calls, [Call(old: 150, new: 175)])
    }

    // After a switch, edits to the new profile reach the observer: an edit to
    // the shared profile the session now follows, then an edit for this session
    // alone.
    func testEditsAfterSwitchingProfilesAreReported() async throws {
        let first = addSharedProfile(zoom: 150)
        let second = addSharedProfile(zoom: 175)
        let session = try makeBrowserLikeSession(profileGuid: first)
        let observer = session.makeBrowserProfileObserver()
        var calls = [Call]()
        observer.observeDouble(key: KEY_BROWSER_ZOOM) { old, new in
            calls.append(Call(old: old, new: new))
        }
        XCTAssertTrue(session.setProfile(try sharedProfile(second), preservingName: false))
        XCTAssertFalse(session.isDivorced, "Switching to a shared profile remarries the session")
        await drainMainActor()
        calls.removeAll()

        try editShared(guid: second, zoom: 200, session: session)
        await drainMainActor()
        XCTAssertEqual(observer.value(KEY_BROWSER_ZOOM) as Double, 200,
                       "An edit to the shared profile the session follows is seen")
        XCTAssertEqual(calls, [Call(old: 175, new: 200)])

        session.setSessionSpecificProfileValues([KEY_BROWSER_ZOOM: 225])
        await drainMainActor()
        XCTAssertEqual(observer.value(KEY_BROWSER_ZOOM) as Double, 225,
                       "An edit for this session alone is seen")
        XCTAssertEqual(calls, [Call(old: 175, new: 200), Call(old: 200, new: 225)])
    }

    // The owner's scenario: the shared profile of a divorced browser session is
    // deleted, and then the session is edited through Edit Session. Nothing is
    // reported at the deletion, and the edit is reported.
    func testEditForThisSessionAfterItsSharedProfileIsDeletedIsReported() async throws {
        let first = addSharedProfile(zoom: 150)
        let session = try makeBrowserLikeSession(profileGuid: first)
        let observer = session.makeBrowserProfileObserver()
        var calls = [Call]()
        observer.observeDouble(key: KEY_BROWSER_ZOOM) { old, new in
            calls.append(Call(old: old, new: new))
        }

        ProfileModel.sharedInstance().removeProfile(withGuid: first)
        XCTAssertNil(ProfileModel.sharedInstance().bookmark(withGuid: first))
        session.reloadProfile()
        await drainMainActor()
        XCTAssertEqual(observer.value(KEY_BROWSER_ZOOM) as Double, 150,
                       "The session keeps its own copy of the deleted profile")
        XCTAssertEqual(calls, [], "Deleting the shared profile changes nothing for the session")

        session.setSessionSpecificProfileValues([KEY_BROWSER_ZOOM: 300])
        await drainMainActor()
        XCTAssertEqual(observer.value(KEY_BROWSER_ZOOM) as Double, 300)
        XCTAssertEqual(calls, [Call(old: 150, new: 300)])
    }

    // A switch to a profile with the same zoom reports nothing for the zoom.
    func testSwitchingToAProfileWithTheSameValueReportsNothing() async throws {
        let first = addSharedProfile(zoom: 150)
        let second = addSharedProfile(zoom: 150)
        let session = try makeBrowserLikeSession(profileGuid: first)
        let observer = session.makeBrowserProfileObserver()
        var calls = [Call]()
        observer.observeDouble(key: KEY_BROWSER_ZOOM) { old, new in
            calls.append(Call(old: old, new: new))
        }

        XCTAssertTrue(session.setProfile(try sharedProfile(second), preservingName: false))
        await drainMainActor()
        XCTAssertEqual(calls, [])
        XCTAssertEqual(observer.value(KEY_BROWSER_ZOOM) as Double, 150)
    }

    // The browser user state, which every browser session of the same user shares, gets an
    // observer of the profile the session had when its browser was created, found by GUID.
    // It keeps observing that profile after the session switches to another one.
    func testSharedStateObserverKeepsObservingTheProfileTheSessionHadAtCreation() throws {
        let first = addSharedProfile(zoom: 150)
        let second = addSharedProfile(zoom: 175)
        let session = try makeBrowserLikeSession(profileGuid: first)
        let divorcedGuid = try XCTUnwrap(session.profile?[KEY_GUID] as? String)
        let observer = session.makeBrowserSharedStateProfileObserver()

        XCTAssertTrue(session.setProfile(try sharedProfile(second), preservingName: false))
        XCTAssertEqual(observer.value(KEY_BROWSER_ZOOM) as Double, 150,
                       "The observer still reads the session's earlier copy of its profile")

        var copy = try XCTUnwrap(ProfileModel.sessionsInstance().bookmark(withGuid: divorcedGuid))
        copy[KEY_BROWSER_ZOOM] = 125
        ProfileModel.sessionsInstance().setBookmark(copy, withGuid: divorcedGuid)
        XCTAssertEqual(observer.value(KEY_BROWSER_ZOOM) as Double, 125,
                       "An edit to that copy is seen")
    }
}

// The session-backed observer on its own, with a stand-in for the session.
@MainActor
final class SessionProfileObserverTests: XCTestCase {
    // Stands in for a session: holds a profile and tells observers when it is replaced.
    private final class FakeSession {
        var profile: [AnyHashable: Any]?
        init(_ profile: [AnyHashable: Any]?) {
            self.profile = profile
        }
        func replaceProfile(_ profile: [AnyHashable: Any]?) {
            self.profile = profile
            iTermSessionProfileObserver.profileMayHaveChanged(for: self)
        }
    }

    private func drainMainActor() async {
        let drained = expectation(description: "main actor drained")
        Task { @MainActor in
            drained.fulfill()
        }
        await fulfillment(of: [drained], timeout: 30)
    }

    func testBoolCallbackGetsOldAndNewValues() async {
        let session = FakeSession([KEY_INSTANT_REPLAY: false])
        let observer = iTermSessionProfileObserver(changesFrom: session) { [weak session] in
            session?.profile
        }
        var calls = [[Bool]]()
        observer.observeBool(key: KEY_INSTANT_REPLAY) { old, new in
            calls.append([old, new])
        }
        session.replaceProfile([KEY_INSTANT_REPLAY: true])
        await drainMainActor()
        XCTAssertEqual(calls, [[false, true]])
        XCTAssertTrue(observer.value(KEY_INSTANT_REPLAY) as Bool)
    }

    // A notice from another object is not about this observer's session.
    func testANoticeFromAnotherSenderIsIgnored() async {
        let session = FakeSession([KEY_BROWSER_ZOOM: 150])
        let other = FakeSession([KEY_BROWSER_ZOOM: 150])
        let observer = iTermSessionProfileObserver(changesFrom: session) { [weak session] in
            session?.profile
        }
        var count = 0
        observer.observeDouble(key: KEY_BROWSER_ZOOM) { _, _ in count += 1 }
        session.profile = [KEY_BROWSER_ZOOM: 175]
        other.replaceProfile([KEY_BROWSER_ZOOM: 200])
        await drainMainActor()
        XCTAssertEqual(count, 0)
    }

    // A key removed from the profile is reported as changing to its default.
    func testAKeyRemovedFromTheProfileIsReportedAsItsDefault() async {
        let session = FakeSession([KEY_BROWSER_EXTENSION_ACTIVE_IDS: ["a", "b"]])
        let observer = iTermSessionProfileObserver(changesFrom: session) { [weak session] in
            session?.profile
        }
        var calls = [[[String]?]]()
        observer.observeStringArray(key: KEY_BROWSER_EXTENSION_ACTIVE_IDS) { old, new in
            calls.append([old, new])
        }
        session.replaceProfile([:])
        await drainMainActor()
        XCTAssertEqual(calls, [[["a", "b"], []]], "the default is an empty list")

        // Nothing changed since, so another notice reports nothing.
        session.replaceProfile([:])
        await drainMainActor()
        XCTAssertEqual(calls.count, 1)
    }

    // Once the session is gone the observer keeps reading the profile the session last had,
    // so an object that outlives the session does not fall back to every key's default.
    func testTheLastProfileIsKeptAfterTheSessionIsGone() {
        var session: FakeSession? = FakeSession([KEY_BROWSER_ZOOM: 150])
        let observer = iTermSessionProfileObserver(changesFrom: session!) { [weak session] in
            session?.profile
        }
        session = nil
        XCTAssertEqual(observer.value(KEY_BROWSER_ZOOM) as Double, 150)
    }

    // With no profile at all, each key reads its default.
    func testNoProfileReadsDefaults() {
        let session = FakeSession(nil)
        let observer = iTermSessionProfileObserver(changesFrom: session) { [weak session] in
            session?.profile
        }
        XCTAssertEqual(observer.value(KEY_BROWSER_ZOOM) as Double, 100, "the default zoom")
        XCTAssertFalse(observer.value(KEY_INSTANT_REPLAY) as Bool)
        XCTAssertNil(observer.value(KEY_TRIGGERS) as [[AnyHashable: Any]]?)
    }
}
