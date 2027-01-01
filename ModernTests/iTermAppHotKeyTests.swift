//
//  iTermAppHotKeyTests.swift
//  ModernTests
//
//  Characterization tests for iTermAppHotKey, the hotkey that shows or hides
//  the whole app. It remembers the app that was last deactivated, as the
//  workspace notification center reports it, and when this app becomes
//  active it saves that app as the one to switch back to. A press while this
//  app is active switches back to that app when the key window is full
//  screen and hides this app otherwise; a press while this app is inactive
//  activates it and opens a window if it has none.
//
//  Nothing here hides, activates or opens anything for real: while a test
//  runs, the methods that would (NSApplication's -hide:,
//  NSRunningApplication's -activateWithOptions: and iTermController's
//  -newWindow:) are exchanged for ones that only record the call, and
//  NSApplication's -isActive and -keyWindow, iTermController's
//  -numberOfTerminals and the secure keyboard entry controller's -isEnabled
//  are exchanged for ones that return what the test chose. The test host
//  does not take focus from the person using the Mac either way, because
//  activating the current application does nothing in a test host.
//
//  The notifications the hotkey observes are posted through the centers it
//  observes them on, which deliver them synchronously. The system's own
//  notifications arrive only while the run loop runs, which these tests never
//  let it do.
//

import XCTest
@testable import iTerm2SharedARC

// Declares the selector iTermBaseHotKey sends to its subclass when the
// hotkey is pressed. The base class declares it only in its implementation
// file, so Swift cannot see it, and a test sends it through Swift's dynamic
// lookup on AnyObject.
@objc private protocol iTermAppHotKeyTestPressing {
    @objc(hotKeyPressedWithSiblings:)
    func appHotKeyTest_hotKeyPressed(withSiblings siblings: [iTermBaseHotKey]) -> [iTermBaseHotKey]?
}

// What the exchanged methods return and record while a test runs.
private enum AppHotKeyTestFakes {
    static var isActive = false
    static var keyWindow: NSWindow?
    static var numberOfTerminals: Int32 = 1
    static var hideCount = 0
    static var newWindowCount = 0
    static var activatedProcessIDs: [pid_t] = []

    static func reset() {
        isActive = false
        keyWindow = nil
        numberOfTerminals = 1
        hideCount = 0
        newWindowCount = 0
        activatedProcessIDs = []
    }
}

extension NSApplication {
    @objc fileprivate func appHotKeyTest_isActive() -> Bool {
        return AppHotKeyTestFakes.isActive
    }

    @objc fileprivate func appHotKeyTest_keyWindow() -> NSWindow? {
        return AppHotKeyTestFakes.keyWindow
    }

    @objc fileprivate func appHotKeyTest_hide(_ sender: Any?) {
        AppHotKeyTestFakes.hideCount += 1
    }
}

extension NSRunningApplication {
    // Records which app would have been activated and reports that it was
    // not.
    @objc fileprivate func appHotKeyTest_activate(options: NSApplication.ActivationOptions) -> Bool {
        AppHotKeyTestFakes.activatedProcessIDs.append(processIdentifier)
        return false
    }
}

extension iTermController {
    @objc fileprivate func appHotKeyTest_numberOfTerminals() -> Int32 {
        return AppHotKeyTestFakes.numberOfTerminals
    }

    @objc fileprivate func appHotKeyTest_newWindow(_ sender: Any?) {
        AppHotKeyTestFakes.newWindowCount += 1
    }
}

extension iTermSecureKeyboardEntryController {
    // Secure keyboard entry that another app turns on would keep the hotkey
    // from switching back to that app, so tests see it off.
    @objc fileprivate func appHotKeyTest_isEnabled() -> Bool {
        return false
    }
}

// A window that reports itself full screen without ever being shown.
private final class AppHotKeyTestFullScreenWindow: NSWindow {
    override var styleMask: NSWindow.StyleMask {
        get {
            return super.styleMask.union(.fullScreen)
        }
        set {
            super.styleMask = newValue
        }
    }
}

final class iTermAppHotKeyTests: XCTestCase {
    override func setUp() {
        super.setUp()
        AppHotKeyTestFakes.reset()
    }

    override func tearDown() {
        AppHotKeyTestFakes.reset()
        super.tearDown()
    }

    // MARK: - Helpers

    private func makeHotKey() -> iTermAppHotKey {
        return iTermAppHotKey(shortcuts: [],
                              hasModifierActivation: false,
                              modifierActivation: .control)
    }

    private func makeWindow(fullScreen: Bool) -> NSWindow {
        let rect = NSRect(x: 0, y: 0, width: 100, height: 100)
        let window: NSWindow
        if fullScreen {
            window = AppHotKeyTestFullScreenWindow(contentRect: rect,
                                                   styleMask: [.titled],
                                                   backing: .buffered,
                                                   defer: true)
        } else {
            window = NSWindow(contentRect: rect,
                              styleMask: [.titled],
                              backing: .buffered,
                              defer: true)
        }
        window.isReleasedWhenClosed = false
        return window
    }

    // Sends the press selector and returns its result, which is nil when
    // the hotkey handled none of its siblings.
    private func press(_ hotKey: iTermAppHotKey) throws -> [iTermBaseHotKey]? {
        // The method is looked up first, so that a missing method fails the
        // test while a nil result from the method is returned as it is.
        let pressing = hotKey as AnyObject
        let method = try XCTUnwrap(pressing.appHotKeyTest_hotKeyPressed)
        return method([])
    }

    private func postWorkspaceDeactivation(of app: NSRunningApplication) {
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didDeactivateApplicationNotification,
                                                   object: NSWorkspace.shared,
                                                   userInfo: [NSWorkspace.applicationUserInfoKey: app])
    }

    private func postAppBecameActive() {
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
    }

    private func dock() throws -> NSRunningApplication {
        return try XCTUnwrap(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first)
    }

    // Runs body with every fake in place, exchanging each method back
    // afterward.
    private func withFakes(_ body: () throws -> Void) throws {
        let exchanges: [(AnyClass, Selector, Selector)] = [
            (NSApplication.self,
             NSSelectorFromString("isActive"),
             #selector(NSApplication.appHotKeyTest_isActive)),
            (NSApplication.self,
             NSSelectorFromString("keyWindow"),
             #selector(NSApplication.appHotKeyTest_keyWindow)),
            (NSApplication.self,
             NSSelectorFromString("hide:"),
             #selector(NSApplication.appHotKeyTest_hide(_:))),
            (NSRunningApplication.self,
             NSSelectorFromString("activateWithOptions:"),
             #selector(NSRunningApplication.appHotKeyTest_activate(options:))),
            (iTermController.self,
             NSSelectorFromString("numberOfTerminals"),
             #selector(iTermController.appHotKeyTest_numberOfTerminals)),
            (iTermController.self,
             NSSelectorFromString("newWindow:"),
             #selector(iTermController.appHotKeyTest_newWindow(_:))),
            (iTermSecureKeyboardEntryController.self,
             NSSelectorFromString("isEnabled"),
             #selector(iTermSecureKeyboardEntryController.appHotKeyTest_isEnabled)),
        ]
        try withExchanges(exchanges[...], body)
    }

    private func withExchanges(_ exchanges: ArraySlice<(AnyClass, Selector, Selector)>,
                               _ body: () throws -> Void) throws {
        guard let first = exchanges.first else {
            try body()
            return
        }
        let (cls, original, replacement) = first
        var thrown: Error?
        try withExchangedMethod(cls, original, replacement) {
            do {
                try withExchanges(exchanges.dropFirst(), body)
            } catch {
                thrown = error
            }
        }
        if let thrown {
            throw thrown
        }
    }

    // MARK: - A press while the app is active

    // A new hotkey saves the state of the app that was in front when it was
    // made, so a press in a full screen window switches back instead of
    // hiding. Which app that is depends on the machine, so only the absence
    // of hiding is checked.
    func testNewHotKeySwitchesBackInsteadOfHidingInFullScreen() throws {
        let hotKey = makeHotKey()
        try withFakes {
            AppHotKeyTestFakes.isActive = true
            AppHotKeyTestFakes.keyWindow = makeWindow(fullScreen: true)
            _ = try press(hotKey)
            XCTAssertEqual(AppHotKeyTestFakes.hideCount, 0)
            XCTAssertEqual(AppHotKeyTestFakes.newWindowCount, 0)
        }
    }

    // The app the workspace last reported deactivated is the one that a
    // press in a full screen window switches back to, once this app has
    // become active.
    func testPressInFullScreenSwitchesBackToTheAppDeactivatedBeforeThisAppBecameActive() throws {
        let hotKey = makeHotKey()
        let dock = try dock()
        try withFakes {
            postWorkspaceDeactivation(of: dock)
            postAppBecameActive()
            AppHotKeyTestFakes.isActive = true
            AppHotKeyTestFakes.keyWindow = makeWindow(fullScreen: true)
            XCTAssertNil(try press(hotKey))
            XCTAssertEqual(AppHotKeyTestFakes.activatedProcessIDs, [dock.processIdentifier])
            XCTAssertEqual(AppHotKeyTestFakes.hideCount, 0)
        }
    }

    // Becoming active before any app was reported deactivated leaves nothing
    // to switch back to, so even in full screen a press hides the app.
    func testBecomingActiveWithNoDeactivatedAppMakesAFullScreenPressHide() throws {
        let hotKey = makeHotKey()
        try withFakes {
            postAppBecameActive()
            AppHotKeyTestFakes.isActive = true
            AppHotKeyTestFakes.keyWindow = makeWindow(fullScreen: true)
            XCTAssertNil(try press(hotKey))
            XCTAssertEqual(AppHotKeyTestFakes.hideCount, 1)
            XCTAssertEqual(AppHotKeyTestFakes.activatedProcessIDs, [])
        }
    }

    // A deactivated app is remembered only until this app becomes active; a
    // later activation with no deactivation reported in between still uses
    // the same app.
    func testEachActivationSavesTheLastDeactivatedApp() throws {
        let hotKey = makeHotKey()
        let dock = try dock()
        try withFakes {
            postWorkspaceDeactivation(of: dock)
            postAppBecameActive()
            postAppBecameActive()
            AppHotKeyTestFakes.isActive = true
            AppHotKeyTestFakes.keyWindow = makeWindow(fullScreen: true)
            XCTAssertNil(try press(hotKey))
            XCTAssertEqual(AppHotKeyTestFakes.activatedProcessIDs, [dock.processIdentifier])
        }
    }

    // Outside full screen a press hides the app, even with an app to switch
    // back to.
    func testPressInAWindowThatIsNotFullScreenHides() throws {
        let hotKey = makeHotKey()
        let dock = try dock()
        try withFakes {
            postWorkspaceDeactivation(of: dock)
            postAppBecameActive()
            AppHotKeyTestFakes.isActive = true
            AppHotKeyTestFakes.keyWindow = makeWindow(fullScreen: false)
            XCTAssertNil(try press(hotKey))
            XCTAssertEqual(AppHotKeyTestFakes.hideCount, 1)
            XCTAssertEqual(AppHotKeyTestFakes.activatedProcessIDs, [])
            XCTAssertEqual(AppHotKeyTestFakes.newWindowCount, 0)
        }
    }

    // With no key window a press hides the app.
    func testPressWithNoKeyWindowHides() throws {
        let hotKey = makeHotKey()
        try withFakes {
            AppHotKeyTestFakes.isActive = true
            AppHotKeyTestFakes.keyWindow = nil
            XCTAssertNil(try press(hotKey))
            XCTAssertEqual(AppHotKeyTestFakes.hideCount, 1)
            XCTAssertEqual(AppHotKeyTestFakes.activatedProcessIDs, [])
        }
    }

    // MARK: - A press while the app is inactive

    // With no terminal windows, a press opens one.
    func testPressWhileInactiveWithNoWindowsOpensAWindow() throws {
        let hotKey = makeHotKey()
        try withFakes {
            AppHotKeyTestFakes.isActive = false
            AppHotKeyTestFakes.numberOfTerminals = 0
            XCTAssertNil(try press(hotKey))
            XCTAssertEqual(AppHotKeyTestFakes.newWindowCount, 1)
            XCTAssertEqual(AppHotKeyTestFakes.hideCount, 0)
        }
    }

    // With terminal windows open, a press opens none.
    func testPressWhileInactiveWithWindowsOpensNone() throws {
        let hotKey = makeHotKey()
        try withFakes {
            AppHotKeyTestFakes.isActive = false
            AppHotKeyTestFakes.numberOfTerminals = 2
            XCTAssertNil(try press(hotKey))
            XCTAssertEqual(AppHotKeyTestFakes.newWindowCount, 0)
            XCTAssertEqual(AppHotKeyTestFakes.hideCount, 0)
        }
    }

    // The base class's simulated press reaches the same code as a Carbon
    // hotkey press.
    func testSimulatedPressWhileInactiveWithNoWindowsOpensAWindow() throws {
        let hotKey = makeHotKey()
        try withFakes {
            AppHotKeyTestFakes.isActive = false
            AppHotKeyTestFakes.numberOfTerminals = 0
            hotKey.simulatePress()
            XCTAssertEqual(AppHotKeyTestFakes.newWindowCount, 1)
        }
    }

    // MARK: - Lifetime

    // Neither notification center keeps the hotkey alive, and notifications
    // posted after it is gone reach nothing.
    func testReleasedHotKeyIsDeallocatedAndLaterNotificationsReachNothing() throws {
        weak var released: iTermAppHotKey?
        let dock = try dock()
        autoreleasepool {
            let hotKey = makeHotKey()
            released = hotKey
        }
        XCTAssertNil(released)
        try withFakes {
            postWorkspaceDeactivation(of: dock)
            postAppBecameActive()
        }
    }
}
