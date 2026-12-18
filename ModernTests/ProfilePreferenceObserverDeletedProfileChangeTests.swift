//
//  ProfilePreferenceObserverDeletedProfileChangeTests.swift
//  ModernTests
//
//  What an iTermProfilePreferenceObserver tells its observers when a change notification
//  arrives for its profile after the profile has been removed from the model. The observer
//  then reads each key's default, so an observer whose last value differs from the default is
//  told the value changed to the default, and to nil for a key that has no default.
//

import XCTest
@testable import iTerm2SharedARC

@MainActor
final class ProfilePreferenceObserverDeletedProfileChangeTests: XCTestCase {
    private var guids = [String]()

    override func tearDown() async throws {
        await MainActor.run {
            for guid in guids {
                ProfileModel.sharedInstance().removeProfile(withGuid: guid)
            }
            guids = []
        }
        try await super.tearDown()
    }

    // Adds a profile to the shared model with a zoom other than the default (100) and one
    // trigger (triggers have no default).
    private func addProfile() -> String {
        let guid = UUID().uuidString
        var profile = ProfileModel.sharedInstance().defaultBookmark() ?? [:]
        profile[KEY_GUID] = guid
        profile[KEY_NAME] = "ProfilePreferenceObserverDeletedProfileChangeTests \(guid)"
        profile[KEY_BROWSER_ZOOM] = 150
        profile[KEY_TRIGGERS] = [["regex": "x"]]
        ProfileModel.sharedInstance().addBookmark(profile)
        guids.append(guid)
        return guid
    }

    private func postChange(_ guid: String) {
        NotificationCenter.default.post(name: NSNotification.Name(iTermProfileDidChange), object: guid)
    }

    func testChangeNotificationAfterTheProfileIsRemovedReportsTheDefault() throws {
        let guid = addProfile()
        let model = try XCTUnwrap(ProfileModel.sharedInstance())
        let observer = iTermProfilePreferenceObserver(guid: guid, model: model)
        var calls = [(old: NSNumber?, new: NSNumber?)]()
        observer.objcObserve(key: KEY_BROWSER_ZOOM) { old, new in
            calls.append((old as? NSNumber, new as? NSNumber))
        }

        model.removeProfile(withGuid: guid)
        XCTAssertNil(model.bookmark(withGuid: guid))
        postChange(guid)

        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls.first?.old, 150)
        XCTAssertEqual(calls.first?.new, 100, "the default zoom")

        // A second notification reports nothing: the default is now the last value.
        postChange(guid)
        XCTAssertEqual(calls.count, 1)
    }

    func testChangeNotificationAfterTheProfileIsRemovedReportsNilForAKeyWithNoDefault() throws {
        let guid = addProfile()
        let model = try XCTUnwrap(ProfileModel.sharedInstance())
        let observer = iTermProfilePreferenceObserver(guid: guid, model: model)
        var calls = [(old: NSArray?, new: AnyObject?)]()
        observer.objcObserve(key: KEY_TRIGGERS) { old, new in
            calls.append((old as? NSArray, new))
        }

        model.removeProfile(withGuid: guid)
        postChange(guid)

        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls.first?.old, [["regex": "x"]] as NSArray)
        XCTAssertNil(calls.first?.new as Any?, "triggers have no default")

        postChange(guid)
        XCTAssertEqual(calls.count, 1)
    }

    func testChangeNotificationForAKeyAlreadyAtItsDefaultReportsNothing() throws {
        let guid = addProfile()
        let model = try XCTUnwrap(ProfileModel.sharedInstance())
        let observer = iTermProfilePreferenceObserver(guid: guid, model: model)
        var count = 0
        observer.objcObserve(key: KEY_TRIGGERS_USE_INTERPOLATED_STRINGS) { _, _ in count += 1 }

        model.removeProfile(withGuid: guid)
        postChange(guid)
        XCTAssertEqual(count, 0)
    }
}
