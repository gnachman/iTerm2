//
//  StatusBarTriggersComponentTests.swift
//  ModernTests
//
//  The status bar’s Triggers Menu is empty when the session has no triggers.
//  With “Remove components with empty values” on, it is hidden then and shown
//  otherwise, and it follows changes to the session’s triggers. Issue 13273.
//  The menu leaves out malformed triggers, and its other items still show and
//  toggle their own triggers.
//

import XCTest
@testable import iTerm2SharedARC

final class StatusBarTriggersComponentTests: XCTestCase {
    private let trigger: [String: Any] = ["action": "BellTrigger", "regex": "x"]
    private var parents = [iTermHeadlessWindowController]()

    private var sessions = [PTYSession]()

    override func tearDown() {
        // Toggling a trigger gives the session a profile of its own.
        for session in sessions where session.isDivorced {
            if let guid = session.profile?[KEY_GUID] as? String {
                ProfileModel.sessionsInstance().removeProfile(withGuid: guid)
            }
        }
        sessions = []
        parents = []
        super.tearDown()
    }

    private func profile(triggers: [[String: Any]], removeEmpty: Bool) throws -> [AnyHashable: Any] {
        var profile = try XCTUnwrap(ProfileModel.sharedInstance()?.defaultBookmark())
        let component: [String: Any] = ["class": "iTermStatusBarTriggersComponent",
                                        "configuration": ["knobs": [String: Any]()]]
        let advanced: [String: Any] = ["remove empty components": removeEmpty]
        profile[KEY_STATUS_BAR_LAYOUT] = ["components": [component],
                                          "advanced configuration": advanced] as [String: Any]
        profile[KEY_SHOW_STATUS_BAR] = true
        profile[KEY_TRIGGERS] = triggers
        return profile
    }

    private func makeSession(_ profile: [AnyHashable: Any]) throws -> PTYSession {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        sessions.append(session)
        session.profile = profile
        // Gives the session its view, which the status bar’s colors come from.
        let frame = NSRect(x: 0, y: 0, width: 800, height: 400)
        let parent = iTermHeadlessWindowController(frame: frame)
        parents.append(parent)
        session.setScreenSize(frame.size, parent: parent)
        session.setPreferencesFromAddressBookEntry(profile)
        let controller = try XCTUnwrap(session.statusBarViewController)
        controller.view.frame = NSRect(x: 0, y: 0, width: 800, height: 22)
        return session
    }

    // Does the layout only if something asked for one, as AppKit would.
    private func menuIsVisible(_ session: PTYSession) throws -> Bool {
        let controller = try XCTUnwrap(session.statusBarViewController)
        controller.view.layoutSubtreeIfNeeded()
        return controller.visibleComponents.contains { $0 is StatusBarTriggersComponent }
    }

    func testMenuIsShownWhenThereAreTriggers() throws {
        let session = try makeSession(try profile(triggers: [trigger], removeEmpty: true))
        XCTAssertTrue(try menuIsVisible(session))
    }

    func testMenuIsHiddenWhenThereAreNoTriggers() throws {
        let session = try makeSession(try profile(triggers: [], removeEmpty: true))
        XCTAssertFalse(try menuIsVisible(session))
    }

    func testMenuIsShownWithoutTriggersWhenEmptyComponentsAreKept() throws {
        let session = try makeSession(try profile(triggers: [], removeEmpty: false))
        XCTAssertTrue(try menuIsVisible(session))
    }

    func testMenuFollowsChangesToTriggers() throws {
        let without = try profile(triggers: [], removeEmpty: true)
        let with = try profile(triggers: [trigger], removeEmpty: true)
        let session = try makeSession(without)
        XCTAssertFalse(try menuIsVisible(session))

        session.profile = with
        XCTAssertTrue(try menuIsVisible(session))

        session.profile = without
        XCTAssertFalse(try menuIsVisible(session))
    }
    // MARK: - Malformed triggers

    private func component(_ session: PTYSession) throws -> StatusBarTriggersComponent {
        let controller = try XCTUnwrap(session.statusBarViewController)
        controller.view.layoutSubtreeIfNeeded()
        return try XCTUnwrap(controller.visibleComponents.compactMap { $0 as? StatusBarTriggersComponent }.first)
    }

    private func triggerItems(_ session: PTYSession) throws -> [NSMenuItem] {
        let component = try component(session)
        let dataSource = try XCTUnwrap(component.delegate?.statusBarComponentTriggersDataSource(component))
        return component.makeMenu(dataSource: dataSource).items.filter { $0.target === component }
    }

    private func disabledFlags(_ session: PTYSession) throws -> [Bool] {
        let triggers = try XCTUnwrap(session.profile?[KEY_TRIGGERS] as? [[String: Any]])
        return triggers.map { ($0["disabled"] as? Bool) ?? false }
    }

    func testItemAfterMalformedTriggerShowsAndTogglesItsOwnTrigger() throws {
        let triggers: [[String: Any]] = [
            ["action": "BellTrigger", "regex": "first"],
            ["action": "NoSuchTrigger", "regex": "malformed"],
            ["action": "BellTrigger", "regex": "third", "disabled": true],
            ["action": "BellTrigger", "regex": "fourth"]]
        let session = try makeSession(try profile(triggers: triggers, removeEmpty: false))
        XCTAssertEqual(try disabledFlags(session), [false, false, true, false])

        let items = try triggerItems(session)
        XCTAssertEqual(items.count, 3)
        XCTAssertTrue(items[0].title.hasSuffix("first"))
        XCTAssertTrue(items[1].title.hasSuffix("third"))
        XCTAssertTrue(items[2].title.hasSuffix("fourth"))
        XCTAssertEqual(items.map(\.state), [.on, .off, .on])

        try component(session).toggleTrigger(items[1])
        XCTAssertEqual(try disabledFlags(session), [false, false, false, false])

        try component(session).toggleTrigger(try triggerItems(session)[2])
        XCTAssertEqual(try disabledFlags(session), [false, false, false, true])
    }
}
