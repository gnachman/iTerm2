//
//  iTermMenuTrackingWatchdog.swift
//  iTerm2
//
//  Watches a menu-bar tracking session that iTerm2 started on its own by pressing one of its
//  menus through accessibility, and ends the session if it gets stuck. A menu tracking session
//  runs a nested event loop on the main thread; if it never ends, iTerm2 stops taking keyboard
//  and mouse input in every window even though it keeps drawing (issue 13290).
//
//  Whether a menu-bar menu is open comes from the main menu's highlighted item. The session is
//  ended when either:
//  - iTerm2 isn't the active app. macOS closes an app's menus when another app activates, so a
//    session still running then can't be reached by the user.
//  - The menu hasn't opened within `appearanceDeadline` of the press.
//  The watchdog stops, without touching the menu bar, once the menu has opened and then closed,
//  or when another menu-bar menu is open: that menu belongs to the user.
//

import AppKit

@objc(iTermMenuTrackingWatchdog)
final class MenuTrackingWatchdog: NSObject {
    enum MenuBarState: Equatable {
        case closed
        case watchedMenuOpen
        case otherMenuOpen
    }

    struct Environment {
        var now: () -> TimeInterval
        var isAppActive: () -> Bool
        var menuBarState: () -> MenuBarState
        var cancelTracking: () -> Void
    }

    static let defaultAppearanceDeadline: TimeInterval = 2
    static let pollInterval: TimeInterval = 0.25

    private let environment: Environment
    private let appearanceDeadline: TimeInterval
    private var startTime: TimeInterval?
    private var hasAppeared = false
    private var timer: Timer?
    @objc private(set) var isFinished = false

    init(environment: Environment,
         appearanceDeadline: TimeInterval = MenuTrackingWatchdog.defaultAppearanceDeadline) {
        self.environment = environment
        self.appearanceDeadline = appearanceDeadline
    }

    // Watches a submenu of the main menu that was just pressed.
    @objc
    convenience init(menu: NSMenu) {
        let mainMenu = NSApp.mainMenu
        let watchedItem = menu.supermenu?.items.first { $0.submenu === menu }
        let environment = Environment(
            now: { ProcessInfo.processInfo.systemUptime },
            isAppActive: { NSApp.isActive },
            menuBarState: {
                MenuTrackingWatchdog.menuBarState(highlightedItem: mainMenu?.highlightedItem,
                                                  watchedItem: watchedItem)
            },
            cancelTracking: {
                // The press tracks the whole menu bar, not just this submenu. In issue 13290,
                // closing the submenu alone left the event loop running, so cancel both.
                menu.cancelTrackingWithoutAnimation()
                mainMenu?.cancelTrackingWithoutAnimation()
            })
        self.init(environment: environment)
    }

    deinit {
        stop()
    }

    static func menuBarState(highlightedItem: NSMenuItem?, watchedItem: NSMenuItem?) -> MenuBarState {
        guard let highlightedItem else {
            return .closed
        }
        return highlightedItem === watchedItem ? .watchedMenuOpen : .otherMenuOpen
    }

    // Call right after pressing the menu. The timer is registered in the common modes so it runs
    // inside the menu's event-tracking loop.
    @objc
    func start() {
        begin()
        let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // Entry points below are internal so tests can drive the watchdog without a run loop.

    func begin() {
        startTime = environment.now()
        DLog("Watching menu tracking")
    }

    @objc
    func tick() {
        guard !isFinished, let startTime else {
            return
        }
        if !environment.isAppActive() {
            DLog("App is inactive while the watched menu may be tracking. Cancel tracking.")
            cancel()
            return
        }
        let state = environment.menuBarState()
        DLog("Menu bar state \(state), appeared before: \(hasAppeared)")
        switch state {
        case .watchedMenuOpen:
            hasAppeared = true
        case .otherMenuOpen:
            DLog("Another menu-bar menu is open. It is the user’s, so stop watching.")
            stop()
        case .closed:
            if hasAppeared {
                DLog("Watched menu closed")
                stop()
            } else if environment.now() - startTime >= appearanceDeadline {
                DLog("Watched menu never opened. Cancel tracking.")
                cancel()
            }
        }
    }

    private func cancel() {
        RLog("Ending a stuck menu tracking session that iTerm2 started")
        stop()
        environment.cancelTracking()
    }

    private func stop() {
        isFinished = true
        timer?.invalidate()
        timer = nil
    }
}
