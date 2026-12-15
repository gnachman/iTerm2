//
//  ProfileChangeNotificationNilTests.swift
//  ModernTests
//
//  Each test sets up one observer of a profile change notification and posts the notification
//  without the value that observer reads (the journal, or the session profile's GUID). Under
//  tools/run_tests.expect -nullability, a nil passed where a nonnull argument is declared is
//  reported by this test, and not by whichever later test first posts the notification.
//

import XCTest
@testable import iTerm2SharedARC

final class ProfileChangeNotificationNilTests: XCTestCase {
    private var sessions = [PTYSession]()

    override func tearDown() {
        for session in sessions {
            let task = session.shell as AnyObject as? iTermTask
            session.terminate()
            if let task {
                TaskNotifier.sharedInstance().deregister(task)
            }
        }
        sessions = []
        super.tearDown()
    }

    // ProfileModel always attaches its journal under "array", but tests that stand in for the
    // model post the notification with no user info. iTermAPIHelper observes it from the moment
    // its shared instance exists, and must treat a missing journal as no changed profiles.
    //
    // The shared instance this creates stays for the rest of the test process, because there is
    // no way to discard it and -init is unavailable. That is acceptable because other tests
    // create the same instance in some processes already, and in unit tests it starts no server.
    func testAPIHelperAcceptsProfileChangeWithoutJournal() {
        XCTAssertNotNil(iTermAPIHelper.sharedInstance())
        NotificationCenter.default.post(name: .reloadAddressBook, object: nil, userInfo: nil)
    }

    // A tmux client session compares the GUID a session hotkey change notification names with
    // its own profile's GUID. A profile can lack a GUID, and the comparison must not be given
    // the missing GUID as its argument.
    func testTmuxClientWithoutProfileGUIDAcceptsSessionHotkeyChange() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        sessions.append(session)
        session.view = SessionView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        var profile = ProfileModel.sharedInstance().defaultBookmark() ?? [:]
        profile.removeValue(forKey: KEY_GUID)
        session.profile = profile
        session.setTmuxPane(1)
        XCTAssertTrue(session.isTmuxClient)
        XCTAssertNil(session.profile?[KEY_GUID])

        NotificationCenter.default.post(name: NSNotification.Name(kProfileSessionHotkeyDidChange),
                                        object: "ProfileChangeNotificationNilTests-guid")
    }
}
