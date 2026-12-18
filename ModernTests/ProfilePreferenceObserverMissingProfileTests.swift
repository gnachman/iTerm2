//
//  ProfilePreferenceObserverMissingProfileTests.swift
//  ModernTests
//
//  An iTermProfilePreferenceObserver outlives its profile when the profile is deleted while a
//  browser session still uses it. Its value(_:) accessors must then read the defaults, as
//  iTermProfilePreferences gives them for a nil profile, rather than stop the app.
//

import XCTest
@testable import iTerm2SharedARC

@MainActor
final class ProfilePreferenceObserverMissingProfileTests: XCTestCase {
    // An observer over the shared model for a GUID that no profile in it has, which is what an
    // observer looks like after its profile was deleted.
    private func observerOfMissingProfile() throws -> iTermProfilePreferenceObserver {
        let model = try XCTUnwrap(ProfileModel.sharedInstance())
        let guid = UUID().uuidString
        XCTAssertNil(model.bookmark(withGuid: guid))
        return iTermProfilePreferenceObserver(guid: guid, model: model)
    }

    func testDictionaryArrayValueOfMissingProfileIsTheDefault() throws {
        let observer = try observerOfMissingProfile()
        let actual: [[AnyHashable: Any]]? = observer.value(KEY_TRIGGERS)
        let expected = iTermProfilePreferences.object(forKey: KEY_TRIGGERS, inProfile: nil) as? [[AnyHashable: Any]]
        XCTAssertEqual(actual.map { $0 as NSArray }, expected.map { $0 as NSArray })
        XCTAssertNil(actual, "triggers have no default")
    }

    func testStringArrayValueOfMissingProfileIsTheDefault() throws {
        let observer = try observerOfMissingProfile()
        let actual: [String]? = observer.value(KEY_BROWSER_EXTENSION_ACTIVE_IDS)
        let expected = iTermProfilePreferences.object(forKey: KEY_BROWSER_EXTENSION_ACTIVE_IDS,
                                                      inProfile: nil) as? [String]
        XCTAssertEqual(actual, expected)
        XCTAssertEqual(actual, [])
    }

    func testStringValueOfMissingProfileIsTheDefault() throws {
        let observer = try observerOfMissingProfile()
        let actual: String? = observer.value(KEY_BROWSER_EXTENSIONS_ROOT)
        XCTAssertEqual(actual, iTermProfilePreferences.string(forKey: KEY_BROWSER_EXTENSIONS_ROOT, inProfile: nil))
        // The default is the BrowserExtensions folder in the application support directory.
        XCTAssertEqual(actual.map { ($0 as NSString).lastPathComponent }, "BrowserExtensions")
    }

    func testDoubleValueOfMissingProfileIsTheDefault() throws {
        let observer = try observerOfMissingProfile()
        let actual: Double = observer.value(KEY_BROWSER_ZOOM)
        XCTAssertEqual(actual, iTermProfilePreferences.double(forKey: KEY_BROWSER_ZOOM, inProfile: nil))
        XCTAssertEqual(actual, 100)
    }

    func testBoolValueOfMissingProfileIsTheDefault() throws {
        let observer = try observerOfMissingProfile()
        let actual: Bool = observer.value(KEY_TRIGGERS_USE_INTERPOLATED_STRINGS)
        XCTAssertEqual(actual, iTermProfilePreferences.bool(forKey: KEY_TRIGGERS_USE_INTERPOLATED_STRINGS, inProfile: nil))
        XCTAssertFalse(actual)
    }
}
