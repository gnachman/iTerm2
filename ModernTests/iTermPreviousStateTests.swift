//
//  iTermPreviousStateTests.swift
//  ModernTests
//
//  Characterization tests for iTermPreviousState, which remembers which app
//  was in front when a hotkey window opened, so that hiding the hotkey window
//  can bring that app back. Bringing an app to the front would take focus
//  from whoever is using this Mac, so no test here lets the state find a
//  running app to switch to: the restoring tests use a process ID that no
//  process has, and the tests that record a real app never restore it.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermPreviousStateTests: XCTestCase {
    // macOS gives out process IDs below 100,000, so no process has this one.
    private let missingProcessID = NSNumber(value: Int32.max)

    // A running app other than the test host, with a bundle identifier. The
    // Dock and Finder always run, so there is always one.
    private func otherRunningApp() throws -> NSRunningApplication {
        let mainBundleID = Bundle.main.bundleIdentifier
        let app = NSWorkspace.shared.runningApplications.first { app in
            app.processIdentifier > 0 &&
                app.processIdentifier != getpid() &&
                app.bundleIdentifier != nil &&
                app.bundleIdentifier != mainBundleID
        }
        return try XCTUnwrap(app)
    }

    // The Objective-C initializer's result is optional in Swift and the
    // Swift one's is not, so the state goes through an optional either way.
    private func makeState(runningApp: NSRunningApplication?) throws -> iTermPreviousState {
        let state: iTermPreviousState? = iTermPreviousState(runningApp: runningApp)
        return try XCTUnwrap(state)
    }

    // A state for another app, set up so that restoring it touches nothing
    // outside the state: its process ID names no process, and it records that
    // this app was not active, so the menu bar and Dock are left alone.
    private func stateForMissingProcess() throws -> iTermPreviousState {
        let state = try makeState(runningApp: try otherRunningApp())
        state.previouslyActiveAppPID = missingProcessID
        state.itermWasActiveWhenHotkeyOpened = false
        return state
    }

    // MARK: - Initializers

    func testInitWithAnotherAppRecordsItsProcessIDAndBundleID() throws {
        let app = try otherRunningApp()
        let state = try makeState(runningApp: app)
        XCTAssertEqual(state.previouslyActiveAppPID?.int32Value, app.processIdentifier)
        XCTAssertEqual(state.previouslyActiveAppBundleID, app.bundleIdentifier)
    }

    // The state never switches back to this app, so it records no process ID
    // for it, but it still records the bundle identifier.
    func testInitWithThisAppRecordsNoProcessID() throws {
        let state = try makeState(runningApp: NSRunningApplication.current)
        XCTAssertNil(state.previouslyActiveAppPID)
        XCTAssertEqual(state.previouslyActiveAppBundleID, try XCTUnwrap(Bundle.main.bundleIdentifier))
    }

    // With no app there is no bundle identifier, which is not this app's, so
    // the state records process ID 0.
    func testInitWithNoAppRecordsProcessIDZero() throws {
        let state = try makeState(runningApp: nil)
        XCTAssertEqual(state.previouslyActiveAppPID, NSNumber(value: 0))
        XCTAssertNil(state.previouslyActiveAppBundleID)
    }

    func testInitRecordsWhetherThisAppIsActive() throws {
        let wasActive = NSApp?.isActive ?? false
        let state = try makeState(runningApp: try otherRunningApp())
        XCTAssertEqual(state.itermWasActiveWhenHotkeyOpened, wasActive)
    }

    // The plain initializer records the frontmost app. The person using this
    // Mac can switch apps while the test runs, so the test skips when the
    // frontmost app changed around the initializer.
    func testPlainInitRecordsTheFrontmostApp() throws {
        let before = NSWorkspace.shared.frontmostApplication
        let state = iTermPreviousState()
        let after = NSWorkspace.shared.frontmostApplication
        let frontmost = try XCTUnwrap(before)
        try XCTSkipIf(after?.processIdentifier != frontmost.processIdentifier,
                      "The frontmost app changed while the test ran")
        XCTAssertEqual(state.previouslyActiveAppBundleID, frontmost.bundleIdentifier)
        if frontmost.bundleIdentifier == Bundle.main.bundleIdentifier {
            XCTAssertNil(state.previouslyActiveAppPID)
        } else {
            XCTAssertEqual(state.previouslyActiveAppPID?.int32Value, frontmost.processIdentifier)
        }
    }

    // MARK: - Description

    func testDescription() throws {
        let app = try otherRunningApp()
        let state = try makeState(runningApp: app)
        state.itermWasActiveWhenHotkeyOpened = true
        let expected = String(format: "<iTermPreviousState: %p itermWasActive=1 other app pid=%d, bundleID=%@>",
                              state, app.processIdentifier, try XCTUnwrap(app.bundleIdentifier))
        XCTAssertEqual(state.description, expected)
    }

    func testDescriptionWithNothingRecorded() throws {
        let state = try makeState(runningApp: NSRunningApplication.current)
        state.previouslyActiveAppBundleID = nil
        state.itermWasActiveWhenHotkeyOpened = false
        let expected = String(format: "<iTermPreviousState: %p itermWasActive=0 other app pid=(null), bundleID=(null)>",
                              state)
        XCTAssertEqual(state.description, expected)
    }

    // MARK: - suppressHideApp

    func testSuppressHideAppRecordsThatThisAppWasActive() throws {
        let state = try stateForMissingProcess()
        state.suppressHideApp()
        XCTAssertTrue(state.itermWasActiveWhenHotkeyOpened)
    }

    // MARK: - restorePreviouslyActiveApp

    func testRestoreWithNoProcessIDDoesNothing() throws {
        let state = try stateForMissingProcess()
        state.previouslyActiveAppPID = nil
        XCTAssertFalse(state.restorePreviouslyActiveApp())
        XCTAssertNil(state.previouslyActiveAppPID)
    }

    // A process that is gone is not switched to, and the state forgets it.
    func testRestoreOfMissingProcessForgetsIt() throws {
        let state = try stateForMissingProcess()
        XCTAssertFalse(state.restorePreviouslyActiveApp())
        XCTAssertNil(state.previouslyActiveAppPID)
    }

    // MARK: - restoreAllowingAppSwitch:

    // Without permission to switch apps the state does not try, so it keeps
    // the process ID for a later restore.
    func testRestoreNotAllowingAppSwitchKeepsTheProcessID() throws {
        let state = try stateForMissingProcess()
        XCTAssertFalse(state.restoreAllowingAppSwitch(false))
        XCTAssertEqual(state.previouslyActiveAppPID, missingProcessID)
    }

    // With permission it tries, which uses up the process ID.
    func testRestoreAllowingAppSwitchTriesToSwitch() throws {
        let state = try stateForMissingProcess()
        XCTAssertFalse(state.restoreAllowingAppSwitch(true))
        XCTAssertNil(state.previouslyActiveAppPID)
    }

    // MARK: - indexOfFrontNonHotKeyTerminal

    // A private method that nothing calls today. It is reached through
    // key-value coding because no header declares it. The test host has no
    // terminal window that is key, so the answer is -1 whether or not the
    // test host is the active app.
    func testIndexOfFrontNonHotKeyTerminalWithNoKeyTerminal() throws {
        let state = try stateForMissingProcess()
        let index = try XCTUnwrap(state.value(forKey: "indexOfFrontNonHotKeyTerminal") as? NSNumber)
        XCTAssertEqual(index.intValue, -1)
    }
}
