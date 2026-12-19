//
//  iTermAdvancedGPUSettingsViewControllerTests.swift
//  ModernTests
//
//  Characterization tests for the classic settings' Advanced GPU Settings
//  sheet: iTermAdvancedGPUSettingsWindowController, the File's Owner of
//  iTermAdvancedGPUSettingsWindowController.xib, and
//  iTermAdvancedGPUSettingsViewController, an object in the same xib that
//  holds the sheet's three checkboxes as outlets. Settings > General reads
//  the checkboxes through those outlets and binds each to a preference.
//
//  The nib-loading test checks that each object has the runtime name the xib
//  uses, and the sheet's actions are sent by selector, as its buttons send
//  them, so the same tests run against an implementation in either language.
//  No sheet is shown and nothing is put on screen.
//

import AppKit
import Metal
import ObjectiveC
import XCTest
@testable import iTerm2SharedARC

// A window that reports a given window as its sheet parent, so that the
// sheet's OK and Cancel actions can be observed without showing a sheet.
private final class WindowWithSheetParent: NSWindow {
    var sheetParentForTesting: NSWindow?

    override var sheetParent: NSWindow? {
        return sheetParentForTesting
    }
}

// A window that records each sheet it is asked to end, with the return code,
// instead of ending it.
private final class SheetEndRecorder: NSWindow {
    var endedSheets: [(sheet: NSWindow, returnCode: NSApplication.ModalResponse)] = []

    override func endSheet(_ sheetWindow: NSWindow, returnCode: NSApplication.ModalResponse) {
        endedSheets.append((sheetWindow, returnCode))
    }
}

final class iTermAdvancedGPUSettingsViewControllerTests: XCTestCase {
    private let nibName = "iTermAdvancedGPUSettingsWindowController"

    // The vertical positions of the three checkboxes in the xib, which lays
    // them out with fixed frames. They identify each checkbox without relying
    // on its title, which is localized.
    private let disableWhenDisconnectedY: CGFloat = 103
    private let disableInLowPowerModeY: CGFloat = 81
    private let preferIntegratedGPUY: CGFloat = 59

    // MARK: - Helpers

    private func allSubviews(of view: NSView) -> [NSView] {
        return view.subviews + view.subviews.flatMap { allSubviews(of: $0) }
    }

    private func buttons(in window: NSWindow) -> [NSButton] {
        guard let contentView = window.contentView else {
            return []
        }
        return allSubviews(of: contentView).compactMap { $0 as? NSButton }
    }

    // The checkbox of the window whose frame starts at the given height.
    private func findCheckbox(at y: CGFloat, in window: NSWindow) -> NSButton? {
        return buttons(in: window).first { $0.frame.origin.y == y && $0.frame.size.height == 18 }
    }

    private func findButton(withAction name: String, in window: NSWindow) -> NSButton? {
        return buttons(in: window).first { $0.action == NSSelectorFromString(name) }
    }

    // The GPU's low-power flags, as the system reports them for this Mac.
    private func systemLowPowerFlags() -> [NSNumber] {
        return MTLCopyAllDevices().map { NSNumber(value: $0.isLowPower) }
    }

    // MARK: - Nib loading

    // Loads the xib the way Settings > General does and checks that each
    // object is of its class, that every outlet the xib lists is set (each of
    // the view controller's to the checkbox the xib connects it to), and that
    // the OK and Cancel buttons target the window controller, which responds
    // to their actions.
    func testNibLoadsBothClassesWithEveryOutletAndAction() throws {
        let controller = iTermAdvancedGPUSettingsWindowController(windowNibName: nibName)
        let window = try XCTUnwrap(controller.window)
        let controllerClass: AnyClass = try XCTUnwrap(object_getClass(controller))
        XCTAssertEqual(NSStringFromClass(controllerClass), "iTermAdvancedGPUSettingsWindowController")

        let viewController = try XCTUnwrap(controller.viewController)
        let viewControllerClass: AnyClass = try XCTUnwrap(object_getClass(viewController))
        XCTAssertEqual(NSStringFromClass(viewControllerClass), "iTermAdvancedGPUSettingsViewController")

        let disableWhenDisconnected = try XCTUnwrap(viewController.disableWhenDisconnected)
        let disableInLowPowerMode = try XCTUnwrap(viewController.disableInLowPowerMode)
        let preferIntegratedGPU = try XCTUnwrap(viewController.preferIntegratedGPU)
        XCTAssertTrue(disableWhenDisconnected === findCheckbox(at: disableWhenDisconnectedY, in: window))
        XCTAssertTrue(disableInLowPowerMode === findCheckbox(at: disableInLowPowerModeY, in: window))
        XCTAssertTrue(preferIntegratedGPU === findCheckbox(at: preferIntegratedGPUY, in: window))

        for action in ["ok:", "cancel:"] {
            let button = try XCTUnwrap(findButton(withAction: action, in: window), action)
            XCTAssertTrue(button.target === controller, action)
            XCTAssertTrue(controller.responds(to: NSSelectorFromString(action)), action)
        }
    }

    // MARK: - Which Macs can prefer the integrated GPU

    func testCanPreferIntegratedGPUAnswersForThisMacsGPUs() {
        let expected = iTermAdvancedGPUSettingsViewController.canPreferIntegratedGPU(withLowPowerFlags: systemLowPowerFlags())
        XCTAssertEqual(iTermAdvancedGPUSettingsViewController.canPreferIntegratedGPU(), expected)
    }

    func testTwoGPUsOfEachKindCanPreferIntegrated() {
        let flags: [NSNumber] = [true, false, true, false].map { NSNumber(value: $0) }
        XCTAssertTrue(iTermAdvancedGPUSettingsViewController.canPreferIntegratedGPU(withLowPowerFlags: flags))
    }

    func testTwoDiscreteGPUsCannotPreferIntegrated() {
        let flags: [NSNumber] = [false, false].map { NSNumber(value: $0) }
        XCTAssertFalse(iTermAdvancedGPUSettingsViewController.canPreferIntegratedGPU(withLowPowerFlags: flags))
    }

    // No list of GPUs at all is the same as an empty list.
    func testNilFlagsCannotPreferIntegrated() {
        XCTAssertFalse(iTermAdvancedGPUSettingsViewController.canPreferIntegratedGPU(withLowPowerFlags: nil))
    }

    // MARK: - viewDidLoad

    // viewDidLoad enables the “Prefer integrated GPU” checkbox only on a Mac
    // that has both kinds of GPU, always enables “Disable in low power mode”,
    // and leaves “Disable when disconnected” as it was.
    func testViewDidLoadSetsWhichCheckboxesAreEnabled() {
        let viewController = iTermAdvancedGPUSettingsViewController(nibName: nil, bundle: nil)
        let disableWhenDisconnected = NSButton(checkboxWithTitle: "disconnected", target: nil, action: nil)
        let disableInLowPowerMode = NSButton(checkboxWithTitle: "low power", target: nil, action: nil)
        let preferIntegratedGPU = NSButton(checkboxWithTitle: "integrated", target: nil, action: nil)
        let canPrefer = iTermAdvancedGPUSettingsViewController.canPreferIntegratedGPU()
        disableWhenDisconnected.isEnabled = false
        disableInLowPowerMode.isEnabled = false
        preferIntegratedGPU.isEnabled = !canPrefer
        viewController.disableWhenDisconnected = disableWhenDisconnected
        viewController.disableInLowPowerMode = disableInLowPowerMode
        viewController.preferIntegratedGPU = preferIntegratedGPU

        viewController.viewDidLoad()

        XCTAssertEqual(preferIntegratedGPU.isEnabled, canPrefer)
        XCTAssertTrue(disableInLowPowerMode.isEnabled)
        XCTAssertFalse(disableWhenDisconnected.isEnabled)
    }

    // MARK: - OK and Cancel

    private func controllerOfSheet(endedBy recorder: SheetEndRecorder) -> (iTermAdvancedGPUSettingsWindowController, NSWindow) {
        let sheet = WindowWithSheetParent(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                                          styleMask: [.titled],
                                          backing: .buffered,
                                          defer: true)
        sheet.isReleasedWhenClosed = false
        sheet.sheetParentForTesting = recorder
        return (iTermAdvancedGPUSettingsWindowController(window: sheet), sheet)
    }

    private func newRecorder() -> SheetEndRecorder {
        let recorder = SheetEndRecorder(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                                        styleMask: [.titled],
                                        backing: .buffered,
                                        defer: true)
        recorder.isReleasedWhenClosed = false
        return recorder
    }

    func testOKEndsTheSheetWithOK() {
        let recorder = newRecorder()
        let (controller, sheet) = controllerOfSheet(endedBy: recorder)
        _ = controller.perform(NSSelectorFromString("ok:"), with: nil)
        XCTAssertEqual(recorder.endedSheets.count, 1)
        XCTAssertTrue(recorder.endedSheets.first?.sheet === sheet)
        XCTAssertEqual(recorder.endedSheets.first?.returnCode, .OK)
    }

    func testCancelEndsTheSheetWithCancel() {
        let recorder = newRecorder()
        let (controller, sheet) = controllerOfSheet(endedBy: recorder)
        _ = controller.perform(NSSelectorFromString("cancel:"), with: nil)
        XCTAssertEqual(recorder.endedSheets.count, 1)
        XCTAssertTrue(recorder.endedSheets.first?.sheet === sheet)
        XCTAssertEqual(recorder.endedSheets.first?.returnCode, .cancel)
    }
}
