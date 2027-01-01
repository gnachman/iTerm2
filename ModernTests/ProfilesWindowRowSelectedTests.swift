//
//  ProfilesWindowRowSelectedTests.swift
//  ModernTests
//
//  Tests for choosing a row in the Profiles window (Profiles > Open
//  Profiles) by double-clicking it or pressing Return in its search field.
//  The list then sends -profileTableRowSelected: to the window controller,
//  which opens every selected profile once, in the list's top-to-bottom
//  order: in new tabs of the current window, or in new windows when Shift
//  is held.
//
//  Opening a profile would open windows, so the tests replace three methods
//  while they run: the controller's current terminal becomes a stand-in
//  object, the session launcher's launch method notes each launch instead
//  of making a session, and the application's modifier flags report the
//  keys the test chooses.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

// The controller's list delegate method, sent by selector as the list
// sends it.
@objc private protocol ProfilesWindowRowSelectedSelectors {
    @objc(profileTableRowSelected:)
    func profilesWindowRowSelected(_ profileTable: Any?)
}

// One launch the controller asked for: the profile's GUID and whether it
// was to open in the current window (a tab) or in no window (a new window).
private struct ProfilesWindowLaunch: Equatable {
    var guid: String?
    var inCurrentTerminal: Bool
}

private enum ProfilesWindowRowSelectedRecording {
    static var launches = [ProfilesWindowLaunch]()
    static var terminal: NSObject?
    static var modifierFlags = NSEvent.ModifierFlags()
}

extension iTermController {
    // Exchanged with -currentTerminal while a test records launches.
    @objc func profilesWindowRowSelectedTest_currentTerminal() -> AnyObject? {
        return ProfilesWindowRowSelectedRecording.terminal
    }
}

extension iTermSessionLauncher {
    // Exchanged with +launchBookmark:inTerminal:respectTabbingMode:completion:
    // while a test records launches.
    @objc(profilesWindowRowSelectedTest_launchBookmark:inTerminal:respectTabbingMode:completion:)
    class func profilesWindowRowSelectedTestLaunch(_ bookmark: NSDictionary?,
                                                   inTerminal terminal: AnyObject?,
                                                   respectTabbingMode: Bool,
                                                   completion: AnyObject?) {
        let inCurrentTerminal = terminal != nil && terminal === ProfilesWindowRowSelectedRecording.terminal
        ProfilesWindowRowSelectedRecording.launches.append(
            ProfilesWindowLaunch(guid: bookmark?[KEY_GUID] as? String,
                                 inCurrentTerminal: inCurrentTerminal))
    }
}

extension iTermApplication {
    // Exchanged with -it_modifierFlags while a test chooses the modifier
    // keys the controller sees.
    @objc func profilesWindowRowSelectedTest_modifierFlags() -> UInt {
        return ProfilesWindowRowSelectedRecording.modifierFlags.rawValue
    }
}

final class ProfilesWindowRowSelectedTests: XCTestCase {
    private var savedProfileList: Any?
    private var addedGuids = [String]()
    private var controller: NSWindowController?

    override func setUp() {
        super.setUp()
        savedProfileList = iTermUserDefaults.userDefaults().object(forKey: KEY_NEW_BOOKMARKS)
        ProfilesWindowRowSelectedRecording.launches = []
        ProfilesWindowRowSelectedRecording.terminal = nil
        ProfilesWindowRowSelectedRecording.modifierFlags = []
    }

    override func tearDown() {
        controller?.close()
        controller = nil
        for guid in addedGuids {
            ProfileModel.sharedInstance()?.removeProfile(withGuid: guid)
        }
        addedGuids = []
        // Put the test host's saved profile list back exactly as it was.
        let defaults = iTermUserDefaults.userDefaults()
        if let savedProfileList {
            defaults.set(savedProfileList, forKey: KEY_NEW_BOOKMARKS)
        } else {
            defaults.removeObject(forKey: KEY_NEW_BOOKMARKS)
        }
        ProfilesWindowRowSelectedRecording.launches = []
        ProfilesWindowRowSelectedRecording.terminal = nil
        ProfilesWindowRowSelectedRecording.modifierFlags = []
        super.tearDown()
    }

    // MARK: - Helpers

    private func makeController() throws -> NSWindowController {
        let controllerClass = try XCTUnwrap(NSClassFromString("iTermProfilesWindowController") as? NSWindowController.Type)
        let controller = controllerClass.init(windowNibName: "ProfilesWindow")
        self.controller = controller
        return controller
    }

    private func listView(in view: NSView) -> ProfileListView? {
        if let list = view as? ProfileListView {
            return list
        }
        for subview in view.subviews {
            if let found = listView(in: subview) {
                return found
            }
        }
        return nil
    }

    // Adds a profile to the shared model and returns its GUID. tearDown
    // removes it.
    private func addProfile() throws -> String {
        let model = try XCTUnwrap(ProfileModel.sharedInstance())
        var profile = model.defaultBookmark() ?? [:]
        let guid = try XCTUnwrap(ProfileModel.freshGuid())
        profile[KEY_GUID] = guid
        profile[KEY_NAME] = "ProfilesWindowRowSelectedTests \(guid)"
        profile.removeValue(forKey: KEY_ORIGINAL_GUID)
        profile.removeValue(forKey: KEY_PREVENT_TAB)
        model.addBookmark(profile)
        addedGuids.append(guid)
        return guid
    }

    // Selects the rows of three new profiles in `list` and returns their
    // GUIDs in the list's top-to-bottom order. The three are chosen so that
    // the unordered set of selected GUIDs the list also offers enumerates
    // them in a different order, so that a launch order taken from that set
    // cannot pass for the list's order by chance.
    private func selectThreeProfiles(in list: ProfileListView) throws -> [String] {
        let table = try XCTUnwrap(list.tableView())
        let dataSource = try XCTUnwrap(list.dataSource())
        for _ in 0..<20 {
            let guids = try (0..<3).map { _ in try addProfile() }
            list.reloadData()
            var rows = IndexSet()
            for guid in guids {
                let row = Int(dataSource.indexOfProfile(withGuid: guid))
                XCTAssertGreaterThanOrEqual(row, 0)
                rows.insert(row)
            }
            table.selectRowIndexes(rows, byExtendingSelection: false)
            let ordered = try XCTUnwrap(list.orderedSelectedGuids() as? [String])
            XCTAssertEqual(Set(ordered), Set(guids))
            // Key-value coding hands back the list's NSSet as it is, where
            // the typed property would bridge it to a Swift Set, which
            // enumerates the same GUIDs in another order.
            let set = try XCTUnwrap(list.value(forKey: #keyPath(ProfileListView.selectedGuids)) as? NSSet)
            let setOrder = set.compactMap { $0 as? String }
            if setOrder != ordered {
                return ordered
            }
        }
        XCTFail("No three profiles were found whose set order differs from the list order")
        return []
    }

    // Chooses a row of the Profiles window with three profiles selected
    // while `modifiers` are held, and returns the selected GUIDs in list
    // order and the launches the controller asked for.
    private func chooseRow(withModifiers modifiers: NSEvent.ModifierFlags) throws -> (guids: [String], launches: [ProfilesWindowLaunch]) {
        let controller = try makeController()
        let contentView = try XCTUnwrap(controller.window?.contentView)
        let list = try XCTUnwrap(listView(in: contentView))
        let guids = try selectThreeProfiles(in: list)
        ProfilesWindowRowSelectedRecording.terminal = NSObject()
        ProfilesWindowRowSelectedRecording.modifierFlags = modifiers
        let launcherMetaclass: AnyClass = try XCTUnwrap(object_getClass(iTermSessionLauncher.self))
        var bodyError: Error?
        try withExchangedMethod(iTermController.self,
                                #selector(getter: iTermController.currentTerminal),
                                #selector(iTermController.profilesWindowRowSelectedTest_currentTerminal)) {
            do {
                try withExchangedMethod(launcherMetaclass,
                                        NSSelectorFromString("launchBookmark:inTerminal:respectTabbingMode:completion:"),
                                        #selector(iTermSessionLauncher.profilesWindowRowSelectedTestLaunch(_:inTerminal:respectTabbingMode:completion:))) {
                    do {
                        try withExchangedMethod(iTermApplication.self,
                                                NSSelectorFromString("it_modifierFlags"),
                                                #selector(iTermApplication.profilesWindowRowSelectedTest_modifierFlags)) {
                            (controller as AnyObject).profilesWindowRowSelected?(list)
                        }
                    } catch {
                        bodyError = error
                    }
                }
            } catch {
                bodyError = error
            }
        }
        if let bodyError {
            throw bodyError
        }
        return (guids, ProfilesWindowRowSelectedRecording.launches)
    }

    // MARK: - Tests

    // Without Shift, each selected profile opens once, in a new tab of the
    // current window, from the top of the list down.
    func testChoosingARowOpensEachSelectedProfileOnceInATabInListOrder() throws {
        let (guids, launches) = try chooseRow(withModifiers: [])
        XCTAssertEqual(guids.count, 3)
        XCTAssertEqual(launches, guids.map { ProfilesWindowLaunch(guid: $0, inCurrentTerminal: true) })
    }

    // With Shift, each selected profile opens once, in a new window of its
    // own, from the top of the list down.
    func testChoosingARowWithShiftOpensEachSelectedProfileOnceInANewWindowInListOrder() throws {
        let (guids, launches) = try chooseRow(withModifiers: [.shift])
        XCTAssertEqual(guids.count, 3)
        XCTAssertEqual(launches, guids.map { ProfilesWindowLaunch(guid: $0, inCurrentTerminal: false) })
    }
}
