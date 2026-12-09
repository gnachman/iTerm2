//
//  StatusBarTriggersComponentTests.swift
//  ModernTests
//
//  The status bar’s Triggers Menu is empty when the session has no triggers.
//  With “Remove components with empty values” on, it is hidden then and shown
//  otherwise, and it follows changes to the session’s triggers. Issue 13273.
//

import XCTest
@testable import iTerm2SharedARC

final class StatusBarTriggersComponentTests: XCTestCase {
    private let trigger: [String: Any] = ["action": "BellTrigger", "regex": "x"]
    private var parents = [iTermHeadlessWindowController]()

    override func tearDown() {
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
}
