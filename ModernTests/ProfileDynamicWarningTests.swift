//
//  ProfileDynamicWarningTests.swift
//  ModernTests
//
//  When editing a dynamic profile warns that the edits will be lost: not for a session's own
//  profile (Edit Session), which is a copy that's never reloaded from the file.
//

import XCTest
@testable import iTerm2SharedARC

final class ProfileDynamicWarningTests: XCTestCase, iTermWarningHandler {
    private var shown = [String?]()

    override func setUp() {
        super.setUp()
        iTermWarning.setWarningHandler(self)
    }

    override func tearDown() {
        // nil, though declared nonnull, is how alerts are shown again.
        _ = (iTermWarning.self as AnyObject).perform(#selector(iTermWarning.setWarningHandler(_:)), with: nil)
        super.tearDown()
    }

    func warningWouldShow(_ alert: NSAlert, identifier: String?) -> NSApplication.ModalResponse {
        shown.append(identifier)
        // Cancel.
        return .alertThirdButtonReturn
    }

    private let dynamicProfile: [AnyHashable: Any] = [KEY_GUID: "ProfileDynamicWarningTests",
                                                      KEY_NAME: "Dynamic",
                                                      KEY_DYNAMIC_PROFILE: true]

    func testWarnsForASharedDynamicProfile() {
        let model = ProfileModel(name: "ProfileDynamicWarningTests")!
        ProfileDynamicWarning.showIfNeeded(for: dynamicProfile, model: model, window: nil)
        XCTAssertEqual(shown, ["NoSyncDynamicProfileChangeWillBeLost"])
    }

    /// A session's profile keeps its dynamic flag when it's divorced, but its edits aren't lost.
    func testDoesNotWarnForASessionsProfile() {
        ProfileDynamicWarning.showIfNeeded(for: dynamicProfile, model: ProfileModel.sessionsInstance(), window: nil)
        XCTAssertEqual(shown, [])
    }

    func testDoesNotWarnForARewritableProfile() {
        var profile = dynamicProfile
        profile[KEY_DYNAMIC_PROFILE_REWRITABLE] = true
        ProfileDynamicWarning.showIfNeeded(for: profile, model: ProfileModel(name: "ProfileDynamicWarningTests")!, window: nil)
        XCTAssertEqual(shown, [])
    }
}
