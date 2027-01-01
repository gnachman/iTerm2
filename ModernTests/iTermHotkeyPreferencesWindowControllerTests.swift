//
//  iTermHotkeyPreferencesWindowControllerTests.swift
//  ModernTests
//
//  Characterization tests for iTermHotkeyPreferencesWindowController, the
//  sheet that configures a profile's dedicated hotkey window. It is the File's
//  Owner of iTermHotkeyPreferencesWindowController.xib, which holds two
//  panels: the main sheet (the hotkey, a double-tapped modifier, pinning,
//  animation, floating, what a click on the Dock icon does) and the
//  Additional Hotkeys sheet, whose table lists further hotkeys. Assigning a
//  model fills the controls from it, each control writes its value back into
//  the model at once, and OK and Cancel end the sheet with their return
//  codes; the callers copy the model into the profile only on OK.
//
//  The outlets are read by their key-value coding names, as the xib connects
//  them, and the actions are sent by clicking the xib's own controls. No
//  sheet is shown and nothing is put on screen: the windows are loaded but never
//  ordered in, and windows that only record a sheet stand in for real ones.
//

import AppKit
import Carbon.HIToolbox
import ObjectiveC
import XCTest
@testable import iTerm2SharedARC

// A window that reports a given window as its sheet parent, so that ending
// the sheet can be observed without showing one.
private final class HotkeyPrefsSheetWindow: NSWindow {
    var sheetParentForTesting: NSWindow?

    override var sheetParent: NSWindow? {
        return sheetParentForTesting
    }
}

// A window that records each sheet it is asked to end, with its return code,
// instead of ending it.
private final class HotkeyPrefsSheetEndRecorder: NSWindow {
    var endedSheets: [(NSWindow, NSApplication.ModalResponse)] = []

    override func endSheet(_ sheetWindow: NSWindow, returnCode: NSApplication.ModalResponse) {
        endedSheets.append((sheetWindow, returnCode))
    }
}

// A window that keeps what it is asked to show as a sheet instead of showing
// it, so that a test can end the sheet without an animation.
private final class HotkeyPrefsSheetCapture: NSWindow {
    private(set) var capturedSheet: NSWindow?
    private var capturedCompletion: ((NSApplication.ModalResponse) -> Void)?

    override func beginSheet(_ sheetWindow: NSWindow,
                             completionHandler handler: ((NSApplication.ModalResponse) -> Void)? = nil) {
        capturedSheet = sheetWindow
        capturedCompletion = handler
    }

    func closeSheet(_ response: NSApplication.ModalResponse = .OK) throws {
        let completion = try XCTUnwrap(capturedCompletion)
        capturedCompletion = nil
        completion(response)
    }
}

// Answers every confirmation with Cancel, so that no alert is shown.
private final class HotkeyPrefsCancelingAnswerer: NSObject, iTermWarningHandler {
    func warningWouldShow(_ alert: NSAlert, identifier: String?) -> NSApplication.ModalResponse {
        return .alertSecondButtonReturn
    }
}

@MainActor
final class iTermHotkeyPreferencesWindowControllerTests: XCTestCase {
    private let answerer = HotkeyPrefsCancelingAnswerer()
    // Windows made by a test, kept so that tearDown can close them.
    private var windows: [NSWindow] = []

    override func setUp() {
        super.setUp()
        iTermWarning.setWarningHandler(answerer)
    }

    override func tearDown() {
        iTermWarning.setWarningHandler(nil)
        for window in windows {
            window.close()
        }
        windows = []
        super.tearDown()
    }

    // MARK: - Helpers

    // The check boxes and radio buttons that are enabled only while the
    // model has a hotkey.
    private let hotkeyDependentButtons = ["_pinned", "_showAutoHiddenWindowOnAppActivation", "_animate", "_floats",
                                          "_doNotShowOnDockClick", "_alwaysShowOnDockClick",
                                          "_showIfNoWindowsOpenOnDockClick"]

    private func makeWindow<T: NSWindow>(_ type: T.Type) -> T {
        let window = T(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                       styleMask: [.borderless],
                       backing: .buffered,
                       defer: true)
        window.isReleasedWhenClosed = false
        windows.append(window)
        return window
    }

    // A controller whose nib has been loaded, so that its outlets are set.
    private func loadedController() throws -> iTermHotkeyPreferencesWindowController {
        let controller = iTermHotkeyPreferencesWindowController()
        _ = try XCTUnwrap(controller.window)
        return controller
    }

    private func outlet<T>(_ name: String, of controller: NSObject, as type: T.Type = T.self) throws -> T {
        return try XCTUnwrap(controller.value(forKey: name) as? T, name)
    }

    private func button(_ name: String, of controller: NSObject) throws -> NSButton {
        return try outlet(name, of: controller, as: NSButton.self)
    }

    private func allSubviews(of view: NSView) -> [NSView] {
        return view.subviews + view.subviews.flatMap { allSubviews(of: $0) }
    }

    // The controls of a window that send an action.
    private func controls(in window: NSWindow) throws -> [NSControl] {
        let contentView = try XCTUnwrap(window.contentView)
        return allSubviews(of: contentView).compactMap { $0 as? NSControl }.filter { $0.action != nil }
    }

    private func control(sending action: String, in window: NSWindow) throws -> NSControl {
        return try XCTUnwrap(try controls(in: window).first { $0.action == NSSelectorFromString(action) }, action)
    }

    private func keyDown(keyCode: Int, character: String) throws -> NSEvent {
        // Control and Option make a key that needs no confirmation.
        return try XCTUnwrap(NSEvent.keyEvent(with: .keyDown,
                                              location: .zero,
                                              modifierFlags: [.control, .option],
                                              timestamp: 0,
                                              windowNumber: 0,
                                              context: nil,
                                              characters: character,
                                              charactersIgnoringModifiers: character,
                                              isARepeat: false,
                                              keyCode: numericCast(keyCode)))
    }

    private func shortcut(keyCode: Int, character: String) throws -> iTermShortcut {
        return iTermShortcut(event: try keyDown(keyCode: keyCode, character: character))
    }

    private func descriptor(of shortcut: iTermShortcut) throws -> NSDictionary {
        return try XCTUnwrap(shortcut.descriptor) as NSDictionary
    }

    private func modifierActivationDescriptor(_ activation: iTermHotKeyModifierActivation) throws -> NSDictionary {
        let descriptor: [AnyHashable: Any]? = NSDictionary.descriptor(with: activation)
        return try XCTUnwrap(descriptor) as NSDictionary
    }

    private func isOn(_ button: NSButton) -> Bool {
        return button.state == .on
    }

    // The model's stored form, to check that something left the model alone.
    private func snapshot(_ model: iTermHotkeyPreferencesModel) -> NSDictionary {
        return model.dictionaryValue as NSDictionary
    }

    // Opens the Additional Hotkeys sheet on a window that keeps it instead of
    // showing it.
    private func openAdditionalHotkeys(_ controller: iTermHotkeyPreferencesWindowController,
                                       completion: (() -> Void)? = nil) -> HotkeyPrefsSheetCapture {
        let parent = makeWindow(HotkeyPrefsSheetCapture.self)
        controller.editAdditionalHotKeys(in: parent) {
            completion?()
        }
        return parent
    }

    private func tableView(of controller: NSObject) throws -> NSTableView {
        return try outlet("_tableView", of: controller, as: NSTableView.self)
    }

    private func rowObjectValue(_ row: Int, in tableView: NSTableView) throws -> iTermAdditionalHotKeyObjectValue {
        let cell = try XCTUnwrap(tableView.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView)
        return try XCTUnwrap(cell.objectValue as? iTermAdditionalHotKeyObjectValue)
    }

    // MARK: - Nib loading

    // The xib's File's Owner is the class: loading it connects every outlet
    // the xib lists, makes the controller the target of every control that
    // sends an action, and the data source and delegate of the table, and the
    // delegate of the hotkey field.
    func testNibLoadsWithEveryOutletAndAction() throws {
        let controller = iTermHotkeyPreferencesWindowController()
        let window = try XCTUnwrap(controller.window)
        let controllerClass: AnyClass = try XCTUnwrap(object_getClass(controller))
        XCTAssertEqual(NSStringFromClass(controllerClass), "iTermHotkeyPreferencesWindowController")
        XCTAssertTrue(window is NSPanel)
        XCTAssertEqual(window.title, "HotKey Window Preferences")

        let buttons = ["_ok", "_activateWithModifier", "_editAdditionalButton", "_removeAdditional"] + hotkeyDependentButtons
        for name in buttons {
            XCTAssertNotNil(try button(name, of: controller), name)
        }
        for name in ["_explanation", "_duplicateWarning", "_duplicateWarningForModifierActivation"] {
            XCTAssertNotNil(try outlet(name, of: controller, as: NSTextField.self), name)
        }
        let popup = try outlet("_modifierActivation", of: controller, as: NSPopUpButton.self)
        XCTAssertEqual(popup.itemArray.map { $0.tag }, [0, 1, 2, 3])
        let additional = try outlet("_editAdditionalWindow", of: controller, as: NSPanel.self)
        XCTAssertEqual(additional.title, "Additional Hotkeys")
        let table = try tableView(of: controller)
        XCTAssertTrue(table.dataSource === controller)
        XCTAssertTrue(table.delegate === controller)
        let hotKey = try outlet("_hotKey", of: controller, as: iTermShortcutInputView.self)
        XCTAssertTrue(hotKey.shortcutDelegate === controller)

        // awakeFromNib sets up the hotkey field for a hotkey, which has no
        // leader.
        XCTAssertFalse(hotKey.leaderAllowed)
        XCTAssertEqual(hotKey.purpose, .hotkey)

        let expectedActions: Set<String> = ["settingChanged:", "ok:", "cancel:", "editAdditionalHotKeys:",
                                            "addAdditionalShortcut:", "removeAdditionalShortcut:"]
        var actions = Set<String>()
        for control in try controls(in: window) + controls(in: additional) {
            let action = try XCTUnwrap(control.action)
            if control.target === hotKey || control.superview === hotKey {
                // The hotkey field's own clear button targets the field.
                continue
            }
            if control is NSScroller {
                // The table's scroll view sends its scrollers' actions.
                continue
            }
            XCTAssertTrue(control.target === controller, NSStringFromSelector(action))
            XCTAssertTrue(controller.responds(to: action), NSStringFromSelector(action))
            actions.insert(NSStringFromSelector(action))
        }
        XCTAssertEqual(actions, expectedActions)
        XCTAssertEqual(try controls(in: window).filter { $0.action == NSSelectorFromString("settingChanged:") }.count, 9)
    }

    // -init names the nib after the class's runtime name, so the class must
    // keep that name.
    func testInitByRuntimeNameNamesTheNib() throws {
        let theClass = try XCTUnwrap(NSClassFromString("iTermHotkeyPreferencesWindowController") as? NSObject.Type)
        // Calling init() on a metatype sends +alloc and -init through the
        // Objective-C runtime.
        let controller = try XCTUnwrap(theClass.init() as? NSWindowController)
        XCTAssertEqual(controller.windowNibName, "iTermHotkeyPreferencesWindowController")
        XCTAssertNotNil(controller.window)
    }

    // MARK: - Explanation

    // The Settings window sets the explanation before the window loads. It is
    // kept until the nib is loaded and then shown.
    func testExplanationSetBeforeTheWindowLoadsIsShownWhenItLoads() throws {
        let controller = iTermHotkeyPreferencesWindowController()
        controller.setExplanation("Pending explanation")
        XCTAssertNil(controller.value(forKey: "_explanation"))
        _ = try XCTUnwrap(controller.window)
        XCTAssertEqual(try outlet("_explanation", of: controller, as: NSTextField.self).stringValue,
                       "Pending explanation")
    }

    func testExplanationSetAfterTheWindowLoadsIsShownAtOnce() throws {
        let controller = try loadedController()
        controller.setExplanation("Later explanation")
        XCTAssertEqual(try outlet("_explanation", of: controller, as: NSTextField.self).stringValue,
                       "Later explanation")
    }

    // MARK: - Assigning a model

    func testAssigningAModelFillsTheControls() throws {
        let model = iTermHotkeyPreferencesModel()
        model.primaryShortcut = try shortcut(keyCode: kVK_ANSI_J, character: "j")
        model.hasModifierActivation = true
        model.modifierActivation = .option
        model.autoHide = true
        model.showAutoHiddenWindowOnAppActivation = true
        model.animate = false
        model.floats = true
        model.dockPreference = .alwaysShow
        let before = snapshot(model)

        // Assigning the model loads the window.
        let controller = iTermHotkeyPreferencesWindowController()
        controller.model = model
        XCTAssertTrue(controller.isWindowLoaded)
        XCTAssertTrue(controller.model === model)

        XCTAssertTrue(isOn(try button("_activateWithModifier", of: controller)))
        XCTAssertEqual(try outlet("_modifierActivation", of: controller, as: NSPopUpButton.self).selectedTag(), 2)
        let hotKey = try outlet("_hotKey", of: controller, as: iTermShortcutInputView.self)
        XCTAssertTrue(hotKey.shortcut === model.primaryShortcut)
        XCTAssertFalse(isOn(try button("_pinned", of: controller)))
        XCTAssertTrue(isOn(try button("_showAutoHiddenWindowOnAppActivation", of: controller)))
        XCTAssertFalse(isOn(try button("_animate", of: controller)))
        XCTAssertTrue(isOn(try button("_floats", of: controller)))
        XCTAssertTrue(isOn(try button("_alwaysShowOnDockClick", of: controller)))
        XCTAssertEqual(snapshot(model), before)

        // Another model fills the controls again.
        let other = iTermHotkeyPreferencesModel()
        other.autoHide = false
        other.animate = true
        other.floats = false
        other.dockPreference = .showIfNoOtherWindowsOpen
        controller.model = other
        XCTAssertFalse(isOn(try button("_activateWithModifier", of: controller)))
        XCTAssertEqual(try outlet("_modifierActivation", of: controller, as: NSPopUpButton.self).selectedTag(), 0)
        XCTAssertNil(hotKey.shortcut)
        XCTAssertTrue(isOn(try button("_pinned", of: controller)))
        XCTAssertFalse(isOn(try button("_showAutoHiddenWindowOnAppActivation", of: controller)))
        XCTAssertTrue(isOn(try button("_animate", of: controller)))
        XCTAssertFalse(isOn(try button("_floats", of: controller)))
        XCTAssertTrue(isOn(try button("_showIfNoWindowsOpenOnDockClick", of: controller)))

        let doNotShow = iTermHotkeyPreferencesModel()
        doNotShow.dockPreference = .doNotShow
        controller.model = doNotShow
        XCTAssertTrue(isOn(try button("_doNotShowOnDockClick", of: controller)))
    }

    func testAssigningAModelEnablesControlsByWhetherAHotkeyIsAssigned() throws {
        let controller = try loadedController()

        // No hotkey: the settings of the hotkey window are disabled.
        controller.model = iTermHotkeyPreferencesModel()
        for name in hotkeyDependentButtons {
            XCTAssertFalse(try button(name, of: controller).isEnabled, name)
        }
        XCTAssertFalse(try button("_editAdditionalButton", of: controller).isEnabled)
        XCTAssertFalse(try outlet("_modifierActivation", of: controller, as: NSPopUpButton.self).isEnabled)

        // A double-tapped modifier is a hotkey, but additional hotkeys need a
        // main one.
        let modifierOnly = iTermHotkeyPreferencesModel()
        modifierOnly.hasModifierActivation = true
        controller.model = modifierOnly
        for name in hotkeyDependentButtons {
            XCTAssertTrue(try button(name, of: controller).isEnabled, name)
        }
        XCTAssertFalse(try button("_editAdditionalButton", of: controller).isEnabled)
        XCTAssertTrue(try outlet("_modifierActivation", of: controller, as: NSPopUpButton.self).isEnabled)

        // A pinned window is never hidden, so reopening it does not apply.
        let pinned = iTermHotkeyPreferencesModel()
        pinned.primaryShortcut = try shortcut(keyCode: kVK_ANSI_J, character: "j")
        pinned.autoHide = false
        controller.model = pinned
        XCTAssertFalse(try button("_showAutoHiddenWindowOnAppActivation", of: controller).isEnabled)
        XCTAssertTrue(try button("_animate", of: controller).isEnabled)
        XCTAssertTrue(try button("_editAdditionalButton", of: controller).isEnabled)
        XCTAssertFalse(try outlet("_modifierActivation", of: controller, as: NSPopUpButton.self).isEnabled)

        pinned.autoHide = true
        controller.model = pinned
        XCTAssertTrue(try button("_showAutoHiddenWindowOnAppActivation", of: controller).isEnabled)
    }

    // A warning shows when another profile uses the main hotkey or the
    // double-tapped modifier.
    func testDuplicateWarnings() throws {
        let controller = try loadedController()
        let j = try shortcut(keyCode: kVK_ANSI_J, character: "j")
        let k = try shortcut(keyCode: kVK_ANSI_K, character: "k")
        controller.setValue([try descriptor(of: j), try modifierActivationDescriptor(.option)] as NSArray,
                            forKey: "descriptorsInUseByOtherProfiles")
        let warning = try outlet("_duplicateWarning", of: controller, as: NSTextField.self)
        let modifierWarning = try outlet("_duplicateWarningForModifierActivation", of: controller, as: NSTextField.self)

        let model = iTermHotkeyPreferencesModel()
        model.primaryShortcut = try shortcut(keyCode: kVK_ANSI_J, character: "j")
        model.hasModifierActivation = true
        model.modifierActivation = .option
        controller.model = model
        XCTAssertFalse(warning.isHidden)
        XCTAssertFalse(modifierWarning.isHidden)

        model.primaryShortcut = k
        model.modifierActivation = .command
        controller.model = model
        XCTAssertTrue(warning.isHidden)
        XCTAssertTrue(modifierWarning.isHidden)

        // A modifier that is not turned on is not a duplicate.
        model.modifierActivation = .option
        model.hasModifierActivation = false
        controller.model = model
        XCTAssertTrue(modifierWarning.isHidden)

        // With no descriptors set, nothing is a duplicate.
        let fresh = try loadedController()
        XCTAssertNil(fresh.value(forKey: "descriptorsInUseByOtherProfiles"))
        model.primaryShortcut = j
        model.hasModifierActivation = true
        fresh.model = model
        XCTAssertTrue(try outlet("_duplicateWarning", of: fresh, as: NSTextField.self).isHidden)
        XCTAssertTrue(try outlet("_duplicateWarningForModifierActivation", of: fresh, as: NSTextField.self).isHidden)
    }

    // MARK: - Controls

    // Each control writes its value into the model as soon as it is clicked.
    func testEachControlChangesTheModelAtOnce() throws {
        let controller = try loadedController()
        let model = iTermHotkeyPreferencesModel()
        model.primaryShortcut = try shortcut(keyCode: kVK_ANSI_J, character: "j")
        model.autoHide = true
        model.showAutoHiddenWindowOnAppActivation = false
        model.animate = true
        model.floats = false
        model.dockPreference = .doNotShow
        controller.model = model

        try button("_pinned", of: controller).performClick(nil)
        XCTAssertFalse(model.autoHide)
        XCTAssertFalse(try button("_showAutoHiddenWindowOnAppActivation", of: controller).isEnabled)
        try button("_pinned", of: controller).performClick(nil)
        XCTAssertTrue(model.autoHide)
        XCTAssertTrue(try button("_showAutoHiddenWindowOnAppActivation", of: controller).isEnabled)

        try button("_showAutoHiddenWindowOnAppActivation", of: controller).performClick(nil)
        XCTAssertTrue(model.showAutoHiddenWindowOnAppActivation)
        try button("_animate", of: controller).performClick(nil)
        XCTAssertFalse(model.animate)
        try button("_floats", of: controller).performClick(nil)
        XCTAssertTrue(model.floats)

        try button("_alwaysShowOnDockClick", of: controller).performClick(nil)
        XCTAssertEqual(model.dockPreference, .alwaysShow)
        try button("_showIfNoWindowsOpenOnDockClick", of: controller).performClick(nil)
        XCTAssertEqual(model.dockPreference, .showIfNoOtherWindowsOpen)
        try button("_doNotShowOnDockClick", of: controller).performClick(nil)
        XCTAssertEqual(model.dockPreference, .doNotShow)

        XCTAssertFalse(model.hasModifierActivation)
        try button("_activateWithModifier", of: controller).performClick(nil)
        XCTAssertTrue(model.hasModifierActivation)
        let popup = try outlet("_modifierActivation", of: controller, as: NSPopUpButton.self)
        XCTAssertTrue(popup.isEnabled)
        XCTAssertTrue(popup.selectItem(withTag: 3))
        XCTAssertTrue(NSApplication.shared.sendAction(try XCTUnwrap(popup.action), to: popup.target, from: popup))
        XCTAssertEqual(model.modifierActivation, .command)

        // The other settings were left as they were.
        XCTAssertTrue(model.autoHide)
        XCTAssertTrue(model.showAutoHiddenWindowOnAppActivation)
        XCTAssertFalse(model.animate)
        XCTAssertTrue(model.floats)
        XCTAssertEqual(model.primaryShortcut?.keyCode, UInt(truncatingIfNeeded: kVK_ANSI_J))
    }

    // MARK: - OK and Cancel

    // OK ends the sheet that holds the button with the OK return code and
    // leaves the model alone; the caller copies it into the profile.
    func testOKEndsTheSheetWithOKAndLeavesTheModelAlone() throws {
        let controller = try loadedController()
        let model = iTermHotkeyPreferencesModel()
        model.primaryShortcut = try shortcut(keyCode: kVK_ANSI_J, character: "j")
        controller.model = model
        let before = snapshot(model)

        let recorder = makeWindow(HotkeyPrefsSheetEndRecorder.self)
        let sheet = makeWindow(HotkeyPrefsSheetWindow.self)
        sheet.sheetParentForTesting = recorder
        let ok = try button("_ok", of: controller)
        XCTAssertEqual(ok.title, "OK")
        sheet.contentView?.addSubview(ok)
        ok.performClick(nil)

        XCTAssertEqual(recorder.endedSheets.count, 1)
        XCTAssertTrue(recorder.endedSheets.first?.0 === sheet)
        XCTAssertEqual(recorder.endedSheets.first?.1, .OK)
        XCTAssertEqual(snapshot(model), before)
    }

    // Cancel ends the controller's window with the Cancel return code and
    // leaves the model alone.
    func testCancelEndsTheSheetWithCancelAndLeavesTheModelAlone() throws {
        let controller = try loadedController()
        let nibWindow = try XCTUnwrap(controller.window)
        let model = iTermHotkeyPreferencesModel()
        model.primaryShortcut = try shortcut(keyCode: kVK_ANSI_J, character: "j")
        controller.model = model
        let before = snapshot(model)
        let cancel = try control(sending: "cancel:", in: nibWindow)

        let recorder = makeWindow(HotkeyPrefsSheetEndRecorder.self)
        let sheet = makeWindow(HotkeyPrefsSheetWindow.self)
        sheet.sheetParentForTesting = recorder
        controller.window = sheet
        cancel.performClick(nil)

        XCTAssertEqual(recorder.endedSheets.count, 1)
        XCTAssertTrue(recorder.endedSheets.first?.0 === sheet)
        XCTAssertEqual(recorder.endedSheets.first?.1, .cancel)
        XCTAssertEqual(snapshot(model), before)
        withExtendedLifetime(nibWindow) {}
    }

    // MARK: - Additional hotkeys

    // The Additional Hotkeys button shows that panel as a sheet on the
    // controller's window.
    func testAdditionalHotkeysButtonOpensTheSheetOnTheWindow() throws {
        let controller = try loadedController()
        let nibWindow = try XCTUnwrap(controller.window)
        let model = iTermHotkeyPreferencesModel()
        model.primaryShortcut = try shortcut(keyCode: kVK_ANSI_J, character: "j")
        model.alternateShortcuts = [try shortcut(keyCode: kVK_ANSI_K, character: "k")]
        controller.model = model
        let editButton = try button("_editAdditionalButton", of: controller)
        XCTAssertTrue(editButton.isEnabled)

        let parent = makeWindow(HotkeyPrefsSheetCapture.self)
        controller.window = parent
        editButton.performClick(nil)

        XCTAssertTrue(parent.capturedSheet === (try outlet("_editAdditionalWindow", of: controller, as: NSPanel.self)))
        XCTAssertEqual(try tableView(of: controller).numberOfRows, 1)
        try parent.closeSheet()
        XCTAssertEqual(model.alternateShortcuts?.map { $0.keyCode }, [UInt(truncatingIfNeeded: kVK_ANSI_K)])
        withExtendedLifetime(nibWindow) {}
    }

    // Closing the sheet stores the rows that have a hotkey, the same shortcut
    // objects, drops rows never recorded, and runs the completion block.
    func testClosingTheAdditionalHotkeysSheetStoresTheRecordedHotkeys() throws {
        let controller = try loadedController()
        let model = iTermHotkeyPreferencesModel()
        let k = try shortcut(keyCode: kVK_ANSI_K, character: "k")
        let l = try shortcut(keyCode: kVK_ANSI_L, character: "l")
        model.alternateShortcuts = [k, l]
        controller.model = model
        var completions = 0
        let parent = openAdditionalHotkeys(controller) {
            completions += 1
        }
        let additional = try outlet("_editAdditionalWindow", of: controller, as: NSPanel.self)
        XCTAssertTrue(parent.capturedSheet === additional)
        try control(sending: "addAdditionalShortcut:", in: additional).performClick(nil)
        let table = try tableView(of: controller)
        XCTAssertEqual(table.numberOfRows, 3)
        XCTAssertEqual(model.alternateShortcuts?.count, 2)
        XCTAssertEqual(completions, 0)

        try parent.closeSheet()
        XCTAssertEqual(completions, 1)
        let stored = try XCTUnwrap(model.alternateShortcuts)
        XCTAssertEqual(stored.count, 2)
        XCTAssertTrue(stored[0] === k)
        XCTAssertTrue(stored[1] === l)
        // The table has no rows once the sheet has closed.
        table.reloadData()
        XCTAssertEqual(table.numberOfRows, 0)

        // A model with no additional hotkeys gets an empty list.
        let empty = iTermHotkeyPreferencesModel()
        controller.model = empty
        let second = openAdditionalHotkeys(controller)
        try second.closeSheet(.cancel)
        XCTAssertEqual(empty.alternateShortcuts?.count, 0)
    }

    // The completion block holds the controller weakly: a controller released
    // while its sheet is open neither stores the rows nor runs the completion.
    func testClosingTheSheetAfterTheControllerIsGoneDoesNothing() throws {
        let model = iTermHotkeyPreferencesModel()
        model.alternateShortcuts = [try shortcut(keyCode: kVK_ANSI_K, character: "k")]
        weak var weakController: iTermHotkeyPreferencesWindowController?
        var completed = false
        var parent: HotkeyPrefsSheetCapture?
        try autoreleasepool {
            let controller = try loadedController()
            controller.model = model
            parent = openAdditionalHotkeys(controller) {
                completed = true
            }
            controller.perform(NSSelectorFromString("addAdditionalShortcut:"), with: nil)
            weakController = controller
        }
        XCTAssertNil(weakController)
        try XCTUnwrap(parent).closeSheet()
        XCTAssertFalse(completed)
        XCTAssertEqual(model.alternateShortcuts?.map { $0.keyCode }, [UInt(truncatingIfNeeded: kVK_ANSI_K)])
    }

    // The add button adds an empty row, which the table gets from its data
    // source.
    func testAddButtonAddsAnEmptyRow() throws {
        let controller = try loadedController()
        controller.model = iTermHotkeyPreferencesModel()
        let parent = openAdditionalHotkeys(controller)
        let additional = try outlet("_editAdditionalWindow", of: controller, as: NSPanel.self)
        let table = try tableView(of: controller)
        XCTAssertEqual(table.numberOfRows, 0)
        let add = try control(sending: "addAdditionalShortcut:", in: additional)
        add.performClick(nil)
        add.performClick(nil)
        XCTAssertEqual(table.numberOfRows, 2)
        for row in 0..<2 {
            let shortcut = try XCTUnwrap(try rowObjectValue(row, in: table).shortcut)
            XCTAssertFalse(shortcut.isAssigned)
        }
        try parent.closeSheet()
    }

    // The remove button is enabled while rows are selected, and removes them.
    func testRemoveButtonRemovesTheSelectedRows() throws {
        let controller = try loadedController()
        let model = iTermHotkeyPreferencesModel()
        let j = try shortcut(keyCode: kVK_ANSI_J, character: "j")
        let k = try shortcut(keyCode: kVK_ANSI_K, character: "k")
        let l = try shortcut(keyCode: kVK_ANSI_L, character: "l")
        model.alternateShortcuts = [j, k, l]
        controller.model = model
        let parent = openAdditionalHotkeys(controller)
        let table = try tableView(of: controller)
        let remove = try button("_removeAdditional", of: controller)
        XCTAssertEqual(table.numberOfRows, 3)
        XCTAssertFalse(remove.isEnabled)

        table.selectRowIndexes(IndexSet([0, 2]), byExtendingSelection: false)
        XCTAssertTrue(remove.isEnabled)
        table.deselectAll(nil)
        XCTAssertFalse(remove.isEnabled)
        table.selectRowIndexes(IndexSet([0, 2]), byExtendingSelection: false)
        XCTAssertTrue(remove.isEnabled)

        remove.performClick(nil)
        XCTAssertEqual(table.numberOfRows, 1)
        XCTAssertTrue(try rowObjectValue(0, in: table).shortcut === k)
        XCTAssertEqual(remove.isEnabled, table.numberOfSelectedRows > 0)
        try parent.closeSheet()
        XCTAssertEqual(model.alternateShortcuts?.count, 1)
        XCTAssertTrue(model.alternateShortcuts?.first === k)
    }

    // Each row shows its own shortcut object with the hotkeys other profiles
    // use, so that a duplicate is marked.
    func testTableShowsEachShortcutWithTheDescriptorsInUse() throws {
        let j = try shortcut(keyCode: kVK_ANSI_J, character: "j")
        let k = try shortcut(keyCode: kVK_ANSI_K, character: "k")
        let model = iTermHotkeyPreferencesModel()
        model.alternateShortcuts = [j, k]

        // With no descriptors set, a row gets none.
        let unset = try loadedController()
        unset.model = model
        let unsetParent = openAdditionalHotkeys(unset)
        let unsetValue = try rowObjectValue(0, in: try tableView(of: unset))
        XCTAssertNil(unsetValue.descriptorsInUseByOtherProfiles)
        XCTAssertFalse(unsetValue.isDuplicate)
        try unsetParent.closeSheet()

        let controller = try loadedController()
        controller.setValue([try descriptor(of: j)] as NSArray, forKey: "descriptorsInUseByOtherProfiles")
        controller.model = model
        let parent = openAdditionalHotkeys(controller)
        let table = try tableView(of: controller)
        XCTAssertEqual(table.numberOfRows, 2)
        let first = try rowObjectValue(0, in: table)
        let second = try rowObjectValue(1, in: table)
        XCTAssertTrue(first.shortcut === j)
        XCTAssertTrue(second.shortcut === k)
        XCTAssertEqual(first.descriptorsInUseByOtherProfiles, [try descriptor(of: j)] as NSArray)
        XCTAssertTrue(first.isDuplicate)
        XCTAssertFalse(second.isDuplicate)
        try parent.closeSheet()
    }

    // MARK: - The hotkey field

    // A key recorded in the hotkey field becomes the model's main hotkey, and
    // the settings that need a hotkey are enabled.
    func testRecordingAKeyInTheHotkeyFieldSetsTheMainHotkey() throws {
        let controller = try loadedController()
        let model = iTermHotkeyPreferencesModel()
        controller.model = model
        XCTAssertFalse(try button("_animate", of: controller).isEnabled)

        let hotKey = try outlet("_hotKey", of: controller, as: iTermShortcutInputView.self)
        hotKey.handleShortcutEvent(try keyDown(keyCode: kVK_ANSI_J, character: "j"))
        XCTAssertEqual(model.primaryShortcut?.keyCode, UInt(truncatingIfNeeded: kVK_ANSI_J))
        XCTAssertTrue(model.primaryShortcut?.isAssigned ?? false)
        XCTAssertTrue(try button("_animate", of: controller).isEnabled)
        XCTAssertTrue(try button("_editAdditionalButton", of: controller).isEnabled)
    }

    // Clearing the hotkey field makes the first additional hotkey the main
    // one.
    func testClearingTheHotkeyFieldPromotesTheFirstAdditionalHotkey() throws {
        let controller = try loadedController()
        let model = iTermHotkeyPreferencesModel()
        let k = try shortcut(keyCode: kVK_ANSI_K, character: "k")
        let l = try shortcut(keyCode: kVK_ANSI_L, character: "l")
        model.primaryShortcut = try shortcut(keyCode: kVK_ANSI_J, character: "j")
        model.alternateShortcuts = [k, l]
        controller.model = model

        let hotKey = try outlet("_hotKey", of: controller, as: iTermShortcutInputView.self)
        hotKey.perform(NSSelectorFromString("clear:"), with: nil)
        XCTAssertTrue(model.primaryShortcut === k)
        XCTAssertEqual(model.alternateShortcuts?.count, 1)
        XCTAssertTrue(model.alternateShortcuts?.first === l)
        XCTAssertTrue(hotKey.shortcut === k)
        XCTAssertEqual(hotKey.stringValue, k.stringValue)
    }

    // Clearing the hotkey field with no additional hotkeys leaves no hotkey,
    // and the settings that need one are disabled.
    func testClearingTheHotkeyFieldWithNoAdditionalHotkeysLeavesNone() throws {
        let controller = try loadedController()
        let model = iTermHotkeyPreferencesModel()
        model.primaryShortcut = try shortcut(keyCode: kVK_ANSI_J, character: "j")
        controller.model = model
        XCTAssertTrue(try button("_animate", of: controller).isEnabled)

        let hotKey = try outlet("_hotKey", of: controller, as: iTermShortcutInputView.self)
        hotKey.perform(NSSelectorFromString("clear:"), with: nil)
        XCTAssertNil(model.primaryShortcut)
        XCTAssertFalse(model.hotKeyAssigned)
        XCTAssertFalse(try button("_animate", of: controller).isEnabled)
        XCTAssertFalse(try button("_editAdditionalButton", of: controller).isEnabled)
    }
}
