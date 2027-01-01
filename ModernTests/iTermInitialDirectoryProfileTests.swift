//
//  iTermInitialDirectoryProfileTests.swift
//  ModernTests
//
//  Characterization tests for +[iTermInitialDirectory initialDirectoryFromProfile:objectType:],
//  which reads a profile's initial directory settings: the directory type (Home, Custom, Recycle or
//  Advanced), the custom directory, and, for Advanced, the option and directory for new windows,
//  tabs and split panes. Each test sets profile values and observes the mode and the custom
//  directory format chosen.
//
//  The class method is sent by its selector through an @objc protocol, so that the call is the
//  same whether Swift sees the method as an Objective-C factory (imported as an initializer) or as
//  a Swift class method.
//

import XCTest
@testable import iTerm2SharedARC

// The factory, sent to the class object by its selector.
@objc private protocol InitialDirectoryFactory {
    @objc(initialDirectoryFromProfile:objectType:)
    func initialDirectoryProfileTestsMake(fromProfile profile: NSDictionary?, objectType: Int) -> NSObject?
}

final class iTermInitialDirectoryProfileTests: XCTestCase {
    private func directory(fromProfile profile: NSDictionary?,
                           objectType: iTermObjectType,
                           file: StaticString = #filePath,
                           line: UInt = #line) throws -> iTermInitialDirectory {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString("iTermInitialDirectory"), file: file, line: line)
        let made = (cls as AnyObject).initialDirectoryProfileTestsMake?(fromProfile: profile,
                                                                        objectType: objectType.rawValue)
        return try XCTUnwrap(made as? iTermInitialDirectory, file: file, line: line)
    }

    // A profile with every Advanced directory and the custom directory set to different values, so
    // that a test sees which one was read.
    private func advancedProfile(option: String) -> NSMutableDictionary {
        NSMutableDictionary(dictionary: [
            KEY_CUSTOM_DIRECTORY: kProfilePreferenceInitialDirectoryAdvancedValue,
            KEY_WORKING_DIRECTORY: "/custom",
            KEY_AWDS_WIN_OPTION: option,
            KEY_AWDS_WIN_DIRECTORY: "/window/",
            KEY_AWDS_TAB_OPTION: option,
            KEY_AWDS_TAB_DIRECTORY: "~/tab",
            KEY_AWDS_PANE_OPTION: option,
            KEY_AWDS_PANE_DIRECTORY: #"/pane \(session.path)"#
        ])
    }

    private let allObjectTypes: [iTermObjectType] = [.windowObject, .tabObject, .paneObject]

    // MARK: - Directory type

    func testEmptyProfileIsHome() throws {
        let directory = try directory(fromProfile: [:], objectType: .windowObject)
        XCTAssertEqual(directory.mode, .home)
        XCTAssertNil(directory.customDirectoryFormat)
    }

    func testNilProfileIsHome() throws {
        let directory = try directory(fromProfile: nil, objectType: .tabObject)
        XCTAssertEqual(directory.mode, .home)
        XCTAssertNil(directory.customDirectoryFormat)
    }

    func testHomeIgnoresCustomDirectory() throws {
        let directory = try directory(fromProfile: [KEY_CUSTOM_DIRECTORY: kProfilePreferenceInitialDirectoryHomeValue,
                                                    KEY_WORKING_DIRECTORY: "/custom"],
                                      objectType: .paneObject)
        XCTAssertEqual(directory.mode, .home)
        XCTAssertNil(directory.customDirectoryFormat)
    }

    func testRecycleIgnoresCustomDirectory() throws {
        let directory = try directory(fromProfile: [KEY_CUSTOM_DIRECTORY: kProfilePreferenceInitialDirectoryRecycleValue,
                                                    KEY_WORKING_DIRECTORY: "/custom"],
                                      objectType: .windowObject)
        XCTAssertEqual(directory.mode, .recycle)
        XCTAssertNil(directory.customDirectoryFormat)
    }

    // The custom directory is kept exactly as stored: a tilde, spaces, a decomposed accent, an
    // expression and a trailing slash are all left alone.
    func testCustomReadsWorkingDirectoryUnchanged() throws {
        let path = "~/a b/e\u{0301}/\\(user.home)/"
        for objectType in allObjectTypes {
            let directory = try directory(fromProfile: [KEY_CUSTOM_DIRECTORY: kProfilePreferenceInitialDirectoryCustomValue,
                                                        KEY_WORKING_DIRECTORY: path,
                                                        KEY_AWDS_WIN_DIRECTORY: "/window",
                                                        KEY_AWDS_TAB_DIRECTORY: "/tab",
                                                        KEY_AWDS_PANE_DIRECTORY: "/pane"],
                                          objectType: objectType)
            XCTAssertEqual(directory.mode, .custom)
            XCTAssertEqual(directory.customDirectoryFormat.map { Array($0.utf16) }, Array(path.utf16))
        }
    }

    // The working directory's default is the empty string, which is kept rather than made nil.
    func testCustomWithoutWorkingDirectoryIsEmptyString() throws {
        let directory = try directory(fromProfile: [KEY_CUSTOM_DIRECTORY: kProfilePreferenceInitialDirectoryCustomValue],
                                      objectType: .windowObject)
        XCTAssertEqual(directory.mode, .custom)
        XCTAssertEqual(directory.customDirectoryFormat, "")
    }

    // MARK: - Advanced

    func testAdvancedWindowReadsWindowDirectory() throws {
        let directory = try directory(fromProfile: advancedProfile(option: kProfilePreferenceInitialDirectoryCustomValue),
                                      objectType: .windowObject)
        XCTAssertEqual(directory.mode, .custom)
        XCTAssertEqual(directory.customDirectoryFormat, "/window/")
    }

    func testAdvancedTabReadsTabDirectory() throws {
        let directory = try directory(fromProfile: advancedProfile(option: kProfilePreferenceInitialDirectoryCustomValue),
                                      objectType: .tabObject)
        XCTAssertEqual(directory.mode, .custom)
        XCTAssertEqual(directory.customDirectoryFormat, "~/tab")
    }

    func testAdvancedPaneReadsPaneDirectory() throws {
        let directory = try directory(fromProfile: advancedProfile(option: kProfilePreferenceInitialDirectoryCustomValue),
                                      objectType: .paneObject)
        XCTAssertEqual(directory.mode, .custom)
        XCTAssertEqual(directory.customDirectoryFormat, #"/pane \(session.path)"#)
    }

    // Each kind of object reads its own option: here only the tab's is Recycle.
    func testAdvancedReadsEachObjectTypesOwnOption() throws {
        let profile = advancedProfile(option: kProfilePreferenceInitialDirectoryHomeValue)
        profile[KEY_AWDS_TAB_OPTION] = kProfilePreferenceInitialDirectoryRecycleValue
        XCTAssertEqual(try directory(fromProfile: profile, objectType: .windowObject).mode, .home)
        XCTAssertEqual(try directory(fromProfile: profile, objectType: .tabObject).mode, .recycle)
        XCTAssertEqual(try directory(fromProfile: profile, objectType: .paneObject).mode, .home)

        profile[KEY_AWDS_TAB_OPTION] = kProfilePreferenceInitialDirectoryHomeValue
        profile[KEY_AWDS_PANE_OPTION] = kProfilePreferenceInitialDirectoryRecycleValue
        XCTAssertEqual(try directory(fromProfile: profile, objectType: .tabObject).mode, .home)
        XCTAssertEqual(try directory(fromProfile: profile, objectType: .paneObject).mode, .recycle)

        profile[KEY_AWDS_PANE_OPTION] = kProfilePreferenceInitialDirectoryHomeValue
        profile[KEY_AWDS_WIN_OPTION] = kProfilePreferenceInitialDirectoryRecycleValue
        XCTAssertEqual(try directory(fromProfile: profile, objectType: .windowObject).mode, .recycle)
        XCTAssertEqual(try directory(fromProfile: profile, objectType: .paneObject).mode, .home)
    }

    func testAdvancedRecycleHasNoCustomDirectory() throws {
        for objectType in allObjectTypes {
            let directory = try directory(fromProfile: advancedProfile(option: kProfilePreferenceInitialDirectoryRecycleValue),
                                          objectType: objectType)
            XCTAssertEqual(directory.mode, .recycle)
            XCTAssertNil(directory.customDirectoryFormat)
        }
    }

    func testAdvancedHomeHasNoCustomDirectory() throws {
        for objectType in allObjectTypes {
            let directory = try directory(fromProfile: advancedProfile(option: kProfilePreferenceInitialDirectoryHomeValue),
                                          objectType: objectType)
            XCTAssertEqual(directory.mode, .home)
            XCTAssertNil(directory.customDirectoryFormat)
        }
    }

    // The options default to Home.
    func testAdvancedWithoutOptionsIsHome() throws {
        let directory = try directory(fromProfile: [KEY_CUSTOM_DIRECTORY: kProfilePreferenceInitialDirectoryAdvancedValue,
                                                    KEY_WORKING_DIRECTORY: "/custom"],
                                      objectType: .tabObject)
        XCTAssertEqual(directory.mode, .home)
        XCTAssertNil(directory.customDirectoryFormat)
    }

    // An Advanced custom directory has no default, so the format is nil, not the working directory.
    func testAdvancedCustomWithoutDirectoryIsNil() throws {
        let directory = try directory(fromProfile: [KEY_CUSTOM_DIRECTORY: kProfilePreferenceInitialDirectoryAdvancedValue,
                                                    KEY_WORKING_DIRECTORY: "/custom",
                                                    KEY_AWDS_PANE_OPTION: kProfilePreferenceInitialDirectoryCustomValue],
                                      objectType: .paneObject)
        XCTAssertEqual(directory.mode, .custom)
        XCTAssertNil(directory.customDirectoryFormat)
    }
}
