//
//  PointerPreferencesViewControllerTests.swift
//  ModernTests
//
//  The Pointer pane of the classic Settings window, PointerPreferencesViewController, as
//  PreferencePanel.xib creates it: its outlets and actions, how its General tab's controls show
//  and change their settings, its Configure… button, and the tab view and minimum width it
//  reports to its base class.
//

import XCTest
@testable import iTerm2SharedARC

final class PointerPreferencesViewControllerTests: XCTestCase {
    /// Each checkbox outlet of the General tab and the setting it edits. “…even to views like
    /// Search or Composer” comes before “Focus follows mouse” because it is disabled while focus
    /// follows mouse is off, and a click on a disabled checkbox does nothing.
    private static let checkboxes: [(outlet: String, key: String)] = [
        ("_cmdSelection", "CommandSelection"),
        ("_controlLeftClickActsLikeRightClick", "PassOnControlClick"),
        ("_rightClickActsLikeRightClick", "ReportRightClick"),
        ("_optionClickMovesCursor", "OptionClickMovesCursor"),
        ("_threeFingerEmulatesMiddle", "ThreeFingerEmulates"),
        ("_focusFollowsMouseIncludingSubviews", "FFM Including Subviews"),
        ("_focusFollowsMouse", "FocusFollowsMouse"),
        ("_focusOnRightOrMiddleClick", "FocusOnRightOrMiddleClick"),
        ("_reportHorizontalScrollEvents", "ReportHorizontalScrollEvents"),
    ]
    private static let hoverModeOutlet = "_quickLookHoverMode"
    private static let hoverModeKey = "QuickLookHoverMode"
    private static let keys = checkboxes.map(\.key) + [hoverModeKey]

    /// The stored values, not iTermPreferences's, which fill in defaults, so that tearDown can
    /// remove a key that was unset.
    private var saved = [String: Any]()

    override func setUp() {
        super.setUp()
        for key in Self.keys {
            saved[key] = iTermUserDefaults.userDefaults().object(forKey: key)
        }
    }

    override func tearDown() {
        for key in Self.keys {
            iTermPreferences.setObject(saved[key], forKey: key)
        }
        super.tearDown()
    }

    // MARK: - Loading from the nib

    /// The Settings window's nib makes the pane, connects every outlet it lists, makes the pane
    /// its tab view's delegate, and connects its controls to actions the pane responds to.
    func testNibConnectsEveryOutletAndAction() throws {
        try withPointerPane { panel, pane in
            XCTAssertEqual(NSStringFromClass(type(of: pane)), "PointerPreferencesViewController")
            // SWIFT-MIGRATION-UNSAFE(system): class_getInstanceVariable, a C function of the Objective-C runtime, takes the name as a C string; nothing else reads an instance variable by name.
            let panelOutlet = try XCTUnwrap(class_getInstanceVariable(type(of: panel), "_pointerViewController"))
            XCTAssertTrue(object_getIvar(panel, panelOutlet) as AnyObject? === pane,
                          "The panel's outlet is the pane")

            let outlets = Self.checkboxes.map(\.outlet) + [Self.hoverModeOutlet, "_tabView"]
            for name in outlets {
                XCTAssertNotNil(Self.outlet(name, of: pane), "\(name) is connected")
            }
            XCTAssertTrue(pane.isViewLoaded, "The view outlet is connected")
            let tabView = try XCTUnwrap(Self.outlet("_tabView", of: pane) as? NSTabView)
            XCTAssertTrue(tabView.delegate === pane, "The pane is its tab view's delegate")

            var actions = [String: Int]()
            for control in Self.controls(in: pane.view) where control.target === pane {
                let action = try XCTUnwrap(control.action)
                XCTAssertTrue(pane.responds(to: action), "The pane responds to \(NSStringFromSelector(action))")
                actions[NSStringFromSelector(action), default: 0] += 1
            }
            XCTAssertEqual(actions, ["settingChanged:": 10, "configureQuickLook:": 1])
        }
    }

    // MARK: - The General tab's controls

    /// Each control shows its stored setting when the window loads, whichever way it is set.
    func testControlsShowTheStoredSettingsWhenLoaded() throws {
        for value in [true, false] {
            for (_, key) in Self.checkboxes {
                iTermPreferences.setBool(value, forKey: key)
            }
            let hoverMode = value ? 1 : 2
            iTermPreferences.setInteger(hoverMode, forKey: Self.hoverModeKey)
            try withPointerPane { _, pane in
                for (outlet, key) in Self.checkboxes {
                    let button = try XCTUnwrap(Self.outlet(outlet, of: pane) as? NSButton, outlet)
                    XCTAssertEqual(button.state, value ? .on : .off, "\(outlet) shows \(key) = \(value)")
                }
                let popup = try XCTUnwrap(Self.outlet(Self.hoverModeOutlet, of: pane) as? NSPopUpButton)
                XCTAssertEqual(popup.selectedTag(), hoverMode)
            }
        }
    }

    /// Clicking each checkbox flips its setting, and choosing a hover mode stores its tag.
    func testEachControlWritesItsSetting() throws {
        // “…even to views like Search or Composer” can be clicked only while focus follows mouse.
        iTermPreferences.setBool(true, forKey: "FocusFollowsMouse")
        iTermPreferences.setInteger(0, forKey: Self.hoverModeKey)
        try withPointerPane { _, pane in
            for (outlet, key) in Self.checkboxes {
                let button = try XCTUnwrap(Self.outlet(outlet, of: pane) as? NSButton, outlet)
                // A click on a control the pane never defined is not handled, so stop first.
                _ = try XCTUnwrap(pane.safeInfo(forControl: button), "\(outlet) is bound to its setting")
                let before = iTermPreferences.bool(forKey: key)
                button.performClick(nil)
                XCTAssertEqual(iTermPreferences.bool(forKey: key), !before, "\(outlet) changes \(key)")
            }
            let popup = try XCTUnwrap(Self.outlet(Self.hoverModeOutlet, of: pane) as? NSPopUpButton)
            _ = try XCTUnwrap(pane.safeInfo(forControl: popup), "The hover mode menu is bound to its setting")
            let action = try XCTUnwrap(popup.action)
            for tag in [2, 1, 0] {
                XCTAssertTrue(popup.selectItem(withTag: tag))
                XCTAssertTrue(NSApplication.shared.sendAction(action, to: popup.target, from: popup))
                XCTAssertEqual(iTermPreferences.integer(forKey: Self.hoverModeKey), tag)
            }
        }
    }

    /// “…even to views like Search or Composer” is enabled only while focus follows mouse, at
    /// load and after “Focus follows mouse” is clicked. The enabled state follows the stored
    /// setting through a user defaults observer, which may report the change on a later turn of
    /// the run loop.
    func testIncludingSubviewsIsEnabledOnlyWhileFocusFollowsMouse() throws {
        iTermPreferences.setBool(false, forKey: "FocusFollowsMouse")
        try withPointerPane { _, pane in
            let focusFollowsMouse = try XCTUnwrap(Self.outlet("_focusFollowsMouse", of: pane) as? NSButton)
            let includingSubviews = try XCTUnwrap(Self.outlet("_focusFollowsMouseIncludingSubviews", of: pane) as? NSButton)
            XCTAssertFalse(includingSubviews.isEnabled)
            _ = try XCTUnwrap(pane.safeInfo(forControl: focusFollowsMouse), "Focus follows mouse is bound to its setting")
            focusFollowsMouse.performClick(nil)
            XCTAssertTrue(iTermPreferences.bool(forKey: "FocusFollowsMouse"))
            XCTAssertTrue(SettingsPanes.turnRunLoop(until: { includingSubviews.isEnabled }))
            focusFollowsMouse.performClick(nil)
            XCTAssertTrue(SettingsPanes.turnRunLoop(until: { !includingSubviews.isEnabled }))
        }
    }

    /// -configureQuickLook:, the action of the Configure… button (testNibConnectsEveryOutletAndAction
    /// checks that connection), opens the Quick Look settings as a sheet on the pane's window.
    /// AppKit attaches a sheet only to a window on screen, so the pane is put in a window of its
    /// own, placed off screen. A pane in a real Settings window is not used here: a Settings window
    /// that has been on screen with a sheet outlives the test, and once closed, its pane asserts
    /// when another window changes one of the pane's settings.
    func testConfigureQuickLookOpensTheQuickLookSettingsSheet() throws {
        let pane = Self.makePaneWithStandInControls()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = pane.view
        pane.awakeFromNib()
        window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        window.orderBack(nil)
        defer {
            window.orderOut(nil)
        }
        XCTAssertNil(window.attachedSheet)
        XCTAssertTrue(NSApplication.shared.sendAction(NSSelectorFromString("configureQuickLook:"), to: pane, from: nil))
        SettingsPanes.turnRunLoop(until: { window.attachedSheet != nil })
        let sheet = try XCTUnwrap(window.attachedSheet, "configureQuickLook: opens a sheet")
        XCTAssertTrue(sheet.windowController is iTermQuickLookSettingsWindowController)
        window.endSheet(sheet)
    }

    // MARK: - What the base class asks of the pane

    /// The base class finds the pane's tab view by sending -tabView, which returns the outlet.
    func testTabViewIsTheOutlet() {
        let pane = PointerPreferencesViewController(nibName: nil, bundle: nil)
        let base: iTermPreferencesBaseViewController = pane
        XCTAssertNil(base.tabView(), "No tab view before one is connected")
        let tabView = NSTabView()
        pane.setValue(tabView, forKey: "_tabView")
        XCTAssertTrue(base.tabView() === tabView)
        XCTAssertTrue(pane.perform(NSSelectorFromString("tabView"))?.takeUnretainedValue() === tabView)
    }

    func testMinimumWidth() {
        let base: iTermPreferencesBaseViewController = PointerPreferencesViewController(nibName: nil, bundle: nil)
        XCTAssertEqual(base.minimumWidth(), 186)
    }

    // MARK: - Helpers

    /// Loads a Settings window and runs `body` with it and its Pointer pane.
    private func withPointerPane(_ body: (PreferencePanel, PointerPreferencesViewController) throws -> Void) throws {
        let result = SettingsTestPanel.withPanel(profileModel: SettingsTestPanel.makeProfileModel()) { panel in
            Result<Void, Error> {
                let contentView = try XCTUnwrap(panel.window?.contentView)
                let pane = try XCTUnwrap(SettingsPanes.viewControllers(under: contentView)
                    .compactMap { $0 as? PointerPreferencesViewController }.first,
                                         "The Settings window has a Pointer pane")
                try body(panel, pane)
            }
        }
        try result.get()
    }

    /// A pane made without the nib, with a stand-in for each control outlet of its General tab,
    /// as PointerPreferencesEnabledStateTests.m makes one.
    private static func makePaneWithStandInControls() -> PointerPreferencesViewController {
        let pane = PointerPreferencesViewController(nibName: nil, bundle: nil)
        pane.view = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        for (outlet, _) in checkboxes {
            pane.setValue(NSButton(checkboxWithTitle: outlet, target: nil, action: nil), forKey: outlet)
        }
        let hoverMode = NSPopUpButton(frame: .zero, pullsDown: false)
        for tag in 0...2 {
            hoverMode.addItem(withTitle: String(tag))
            hoverMode.lastItem?.tag = tag
        }
        pane.setValue(hoverMode, forKey: hoverModeOutlet)
        return pane
    }

    /// The object an instance variable of `object` holds, read directly as nib loading wrote it.
    private static func outlet(_ name: String, of object: NSObject) -> AnyObject? {
        // SWIFT-MIGRATION-UNSAFE(system): class_getInstanceVariable, a C function of the Objective-C runtime, takes the name as a C string; nothing else reads an instance variable by name.
        guard let ivar = class_getInstanceVariable(type(of: object), name) else {
            XCTFail("\(type(of: object)) has no instance variable \(name)")
            return nil
        }
        return object_getIvar(object, ivar) as AnyObject?
    }

    /// Every control under `view`, including those in tab view items that aren't selected.
    private static func controls(in view: NSView) -> [NSControl] {
        let here = (view as? NSControl).map { [$0] } ?? []
        return here + SettingsPanes.children(of: view).flatMap { controls(in: $0) }
    }
}
