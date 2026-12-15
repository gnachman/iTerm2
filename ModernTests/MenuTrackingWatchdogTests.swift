//
//  MenuTrackingWatchdogTests.swift
//  iTerm2
//
//  Issue 13290: a Downloads menu that iTerm2 pressed on its own could leave the app stuck in the
//  menu's tracking loop, ignoring all input. The watchdog ends such a session. These test its
//  decisions with a fake clock and a fake menu bar, so no real menu opens. Whether AppKit reports
//  the open menu the way the watchdog expects can only be checked with a real menu bar.
//

import XCTest
@testable import iTerm2SharedARC

final class MenuTrackingWatchdogTests: XCTestCase {
    private var now: TimeInterval = 100
    private var appActive = true
    private var menuBar = MenuTrackingWatchdog.MenuBarState.closed
    private var cancelCount = 0

    private func makeWatchdog() -> MenuTrackingWatchdog {
        let environment = MenuTrackingWatchdog.Environment(
            now: { [unowned self] in now },
            isAppActive: { [unowned self] in appActive },
            menuBarState: { [unowned self] in menuBar },
            cancelTracking: { [unowned self] in cancelCount += 1 })
        let watchdog = MenuTrackingWatchdog(environment: environment, appearanceDeadline: 2)
        watchdog.begin()
        return watchdog
    }

    func testCancelsWhenMenuNeverAppears() {
        let watchdog = makeWatchdog()
        now += 1
        watchdog.tick()
        XCTAssertEqual(cancelCount, 0, "Still within the deadline")
        now += 1
        watchdog.tick()
        XCTAssertEqual(cancelCount, 1)
        XCTAssertTrue(watchdog.isFinished)
    }

    func testCancelsWhenAppBecomesInactiveWhileTracking() {
        let watchdog = makeWatchdog()
        menuBar = .watchedMenuOpen
        watchdog.tick()
        appActive = false
        watchdog.tick()
        XCTAssertEqual(cancelCount, 1)
        XCTAssertTrue(watchdog.isFinished)
    }

    func testCancelsOnlyOnce() {
        let watchdog = makeWatchdog()
        appActive = false
        watchdog.tick()
        watchdog.tick()
        now += 10
        watchdog.tick()
        XCTAssertEqual(cancelCount, 1)
    }

    // An open menu is not stuck, however long the user keeps it open.
    func testDoesNotCancelWhileWatchedMenuStaysOpen() {
        let watchdog = makeWatchdog()
        menuBar = .watchedMenuOpen
        watchdog.tick()
        now += 60
        watchdog.tick()
        XCTAssertEqual(cancelCount, 0)
        XCTAssertFalse(watchdog.isFinished)
    }

    // After the menu has appeared, the user may move to another menu in the same session. That
    // menu is theirs, so the watchdog must stop rather than close it later.
    func testStopsWithoutCancellingWhenUserMovesToAnotherMenu() {
        let watchdog = makeWatchdog()
        menuBar = .watchedMenuOpen
        watchdog.tick()
        menuBar = .otherMenuOpen
        watchdog.tick()
        XCTAssertTrue(watchdog.isFinished)
        appActive = false
        now += 10
        watchdog.tick()
        XCTAssertEqual(cancelCount, 0)
    }

    // Once the menu has closed, the timer must not keep running until the next app switch.
    func testStopsWhenWatchedMenuCloses() {
        let watchdog = makeWatchdog()
        menuBar = .watchedMenuOpen
        watchdog.tick()
        menuBar = .closed
        watchdog.tick()
        XCTAssertTrue(watchdog.isFinished)
        XCTAssertEqual(cancelCount, 0)
    }

    // If the user opens a menu before ours appears, the press lost to them. Leave their menu alone.
    func testDoesNotCancelUsersMenuOpenedBeforeOursAppeared() {
        let watchdog = makeWatchdog()
        menuBar = .otherMenuOpen
        now += 5
        watchdog.tick()
        XCTAssertTrue(watchdog.isFinished)
        XCTAssertEqual(cancelCount, 0)
    }

    // A refused press must not replace the watchdog of a menu iTerm2 already pressed, or that
    // session would go unwatched.
    func testPressKeepsLiveWatchdog() {
        let manager = FileTransferManager()
        let live = makeWatchdog()
        manager.menuTrackingWatchdogForTesting = live
        XCTAssertFalse(manager.pressMenu(forTesting: NSMenu(title: "Downloads"), accessibilityIdentifier: "QA.NoSuchMenu"))
        XCTAssertTrue(manager.menuTrackingWatchdogForTesting === live)
        XCTAssertFalse(live.isFinished)
    }

    // A menu that closed since the watchdog's last poll must not hold up the next press.
    func testPressRefreshesWatchdogWhoseMenuClosed() {
        let manager = FileTransferManager()
        let previous = makeWatchdog()
        menuBar = .watchedMenuOpen
        previous.tick()
        menuBar = .closed
        manager.menuTrackingWatchdogForTesting = previous
        _ = manager.pressMenu(forTesting: NSMenu(title: "Downloads"), accessibilityIdentifier: "QA.NoSuchMenu")
        XCTAssertTrue(previous.isFinished)
        XCTAssertEqual(cancelCount, 0)
    }

    // Checks only the mapping from the main menu's highlighted item to a state.
    func testClassifiesMenuBarState() {
        let mainMenu = NSMenu(title: "Main")
        let watchedItem = mainMenu.addItem(withTitle: "Downloads", action: nil, keyEquivalent: "")
        let otherItem = mainMenu.addItem(withTitle: "Shell", action: nil, keyEquivalent: "")
        XCTAssertEqual(MenuTrackingWatchdog.menuBarState(highlightedItem: nil, watchedItem: watchedItem), .closed)
        XCTAssertEqual(MenuTrackingWatchdog.menuBarState(highlightedItem: watchedItem, watchedItem: watchedItem), .watchedMenuOpen)
        XCTAssertEqual(MenuTrackingWatchdog.menuBarState(highlightedItem: otherItem, watchedItem: watchedItem), .otherMenuOpen)
    }
}
