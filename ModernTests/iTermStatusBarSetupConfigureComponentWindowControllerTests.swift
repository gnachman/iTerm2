//
//  iTermStatusBarSetupConfigureComponentWindowControllerTests.swift
//  ModernTests
//
//  Characterization tests for the sheet that configures one status bar
//  component: iTermStatusBarSetupConfigureComponentWindowController, the
//  File's Owner of iTermStatusBarSetupConfigureComponentWindowController.xib,
//  and iTermStatusBarSetupConfigureComponentContainerView, the view in the
//  same xib that holds the component's knobs.
//
//  The status bar setup screen loads the xib, gives the controller a view
//  controller with the component's knobs, and shows the window as a sheet.
//  The nib-loading test checks that each object has the runtime name the xib
//  uses, the container view is found by that name too, and the sheet's
//  actions are sent by selector, as its buttons send them, so the same tests
//  run against an implementation in either language. No sheet is shown and
//  nothing is put on screen.
//

import AppKit
import ObjectiveC
import XCTest
@testable import iTerm2SharedARC

// A window that reports a given window as its sheet parent, so that the
// sheet's OK and Cancel actions can be observed without showing a sheet.
private final class ConfigureComponentSheetWindow: NSWindow {
    var sheetParentForTesting: NSWindow?

    override var sheetParent: NSWindow? {
        return sheetParentForTesting
    }
}

// A window that records each sheet it is asked to end, with the return code,
// instead of ending it.
private final class ConfigureComponentSheetEndRecorder: NSWindow {
    var endedSheets: [(sheet: NSWindow, returnCode: NSApplication.ModalResponse)] = []

    override func endSheet(_ sheetWindow: NSWindow, returnCode: NSApplication.ModalResponse) {
        endedSheets.append((sheetWindow, returnCode))
    }
}

// A view that counts how often its intrinsic content size is invalidated.
private final class InvalidationCountingView: NSView {
    var invalidations = 0

    override func invalidateIntrinsicContentSize() {
        invalidations += 1
        super.invalidateIntrinsicContentSize()
    }
}

final class iTermStatusBarSetupConfigureComponentWindowControllerTests: XCTestCase {
    private let nibName = "iTermStatusBarSetupConfigureComponentWindowController"
    private let containerClassName = "iTermStatusBarSetupConfigureComponentContainerView"

    // The outlet's key in the xib. The xib connects the container view to the
    // controller through key-value coding under this key.
    private let knobsViewKey = "_knobsView"

    // MARK: - Helpers

    private func allSubviews(of view: NSView) -> [NSView] {
        return view.subviews + view.subviews.flatMap { allSubviews(of: $0) }
    }

    private func findButton(withAction name: String, in window: NSWindow) -> NSButton? {
        guard let contentView = window.contentView else {
            return nil
        }
        return allSubviews(of: contentView)
            .compactMap { $0 as? NSButton }
            .first { $0.action == NSSelectorFromString(name) }
    }

    private func knobsView(of controller: NSWindowController) -> NSView? {
        return controller.value(forKey: knobsViewKey) as? NSView
    }

    // The container view's class, found by its runtime name as nib loading
    // finds it.
    private func containerClass() throws -> NSView.Type {
        let anyClass: AnyClass = try XCTUnwrap(NSClassFromString(containerClassName))
        return try XCTUnwrap(anyClass as? NSView.Type)
    }

    private func viewController(width: CGFloat, height: CGFloat) -> NSViewController {
        let viewController = NSViewController(nibName: nil, bundle: nil)
        viewController.view = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        return viewController
    }

    // A controller whose window is a borderless window with the given frame,
    // and whose knobs view is a counting view with the given frame inside the
    // window's content view. A borderless window's frame is its content
    // rectangle, so every expected frame below is exact.
    private func makeController(windowFrame: NSRect,
                                knobsFrame: NSRect) -> (iTermStatusBarSetupConfigureComponentWindowController,
                                                        NSWindow,
                                                        InvalidationCountingView) {
        let window = NSWindow(contentRect: windowFrame,
                              styleMask: [.borderless],
                              backing: .buffered,
                              defer: true)
        window.isReleasedWhenClosed = false
        window.setFrame(windowFrame, display: false)
        let knobs = InvalidationCountingView(frame: knobsFrame)
        window.contentView?.addSubview(knobs)
        let controller = iTermStatusBarSetupConfigureComponentWindowController(window: window)
        controller.setValue(knobs, forKey: knobsViewKey)
        return (controller, window, knobs)
    }

    // MARK: - Nib loading

    // Loads the xib the way the status bar setup screen does and checks that
    // the File's Owner and the container view are of their classes, that
    // every outlet the xib lists is set, that the window's delegate is the
    // controller, and that the OK and Cancel buttons target the controller,
    // which responds to their actions.
    func testNibLoadsBothClassesWithEveryOutletAndAction() throws {
        let controller = iTermStatusBarSetupConfigureComponentWindowController(windowNibName: nibName)
        let window = try XCTUnwrap(controller.window)
        let controllerClass: AnyClass = try XCTUnwrap(object_getClass(controller))
        XCTAssertEqual(NSStringFromClass(controllerClass), "iTermStatusBarSetupConfigureComponentWindowController")
        XCTAssertTrue(window.delegate === controller)

        let knobs = try XCTUnwrap(knobsView(of: controller))
        let knobsClass: AnyClass = try XCTUnwrap(object_getClass(knobs))
        XCTAssertEqual(NSStringFromClass(knobsClass), containerClassName)
        XCTAssertTrue(knobs.window === window)

        for action in ["ok:", "cancel:"] {
            let button = try XCTUnwrap(findButton(withAction: action, in: window), action)
            XCTAssertTrue(button.target === controller, action)
            XCTAssertTrue(controller.responds(to: NSSelectorFromString(action)), action)
        }
    }

    // Does what the status bar setup screen does before it shows the sheet:
    // loads the window, then hands over the knobs. The knobs' view goes into
    // the xib's container view, which then takes the knobs' size, and the
    // window grows by the knobs' height and widens to fit them with the
    // container's left margin on both sides.
    func testSettingKnobsInTheLoadedNib() throws {
        let controller = iTermStatusBarSetupConfigureComponentWindowController(windowNibName: nibName)
        let window = try XCTUnwrap(controller.window)
        let knobs = try XCTUnwrap(knobsView(of: controller))
        let before = window.frame
        let margin = knobs.frame.minX
        let knobsViewController = viewController(width: 600, height: 120)

        controller.setKnobsView(knobsViewController)

        XCTAssertTrue(knobsViewController.view.superview === knobs)
        XCTAssertEqual(knobs.frame.size, NSSize(width: 600, height: 120))
        XCTAssertEqual(knobs.intrinsicContentSize, NSSize(width: 600, height: 120))
        XCTAssertEqual(window.frame, NSRect(x: before.minX,
                                           y: before.minY,
                                           width: max(600 + margin * 2, before.width),
                                           height: 120 + before.height))
    }

    // MARK: - The container view

    // With no subview the container has no intrinsic size.
    func testContainerWithNoSubviewHasZeroIntrinsicSize() throws {
        let container = try containerClass().init(frame: NSRect(x: 0, y: 0, width: 50, height: 60))
        XCTAssertEqual(container.intrinsicContentSize, NSSize.zero)
    }

    // The container's intrinsic size is the size of its first subview,
    // whatever the others are.
    func testContainerIntrinsicSizeIsItsFirstSubviewsSize() throws {
        let container = try containerClass().init(frame: NSRect(x: 0, y: 0, width: 50, height: 60))
        container.addSubview(NSView(frame: NSRect(x: 3, y: 4, width: 70, height: 80)))
        container.addSubview(NSView(frame: NSRect(x: 0, y: 0, width: 90, height: 100)))
        XCTAssertEqual(container.intrinsicContentSize, NSSize(width: 70, height: 80))
    }

    // MARK: - Setting the knobs

    // The first knobs view controller: its view becomes a subview of the
    // knobs container, which takes its size and invalidates its intrinsic
    // size. The window keeps its origin, becomes as wide as the knobs plus
    // the container's left margin on both sides, and grows by the knobs'
    // height, since there was no earlier knobs view to subtract.
    func testFirstKnobsWidenTheWindowAndGrowItByTheirHeight() {
        let (controller, window, knobs) = makeController(windowFrame: NSRect(x: 100, y: 200, width: 300, height: 150),
                                                         knobsFrame: NSRect(x: 20, y: 40, width: 100, height: 50))
        let knobsViewController = viewController(width: 400, height: 80)
        let invalidationsBefore = knobs.invalidations

        controller.setKnobsView(knobsViewController)

        XCTAssertTrue(knobsViewController.view.superview === knobs)
        XCTAssertEqual(knobs.frame, NSRect(x: 20, y: 40, width: 400, height: 80))
        XCTAssertEqual(knobs.invalidations - invalidationsBefore, 1)
        XCTAssertEqual(window.frame, NSRect(x: 100, y: 200, width: 440, height: 230))
    }

    // A window already wider than the knobs and their margins keeps its width.
    func testKnobsNarrowerThanTheWindowKeepItsWidth() {
        let (controller, window, _) = makeController(windowFrame: NSRect(x: 100, y: 200, width: 600, height: 150),
                                                     knobsFrame: NSRect(x: 20, y: 40, width: 100, height: 50))

        controller.setKnobsView(viewController(width: 400, height: 80))

        XCTAssertEqual(window.frame, NSRect(x: 100, y: 200, width: 600, height: 230))
    }

    // Setting knobs again replaces the knobs whose height is subtracted: the
    // window's height becomes the new knobs' height plus the window's height
    // less the previous knobs' height. The previous knobs' view stays in the
    // container, under the new one.
    func testSecondKnobsReplaceTheFirstInTheHeightCalculation() {
        let (controller, window, knobs) = makeController(windowFrame: NSRect(x: 100, y: 200, width: 300, height: 150),
                                                         knobsFrame: NSRect(x: 20, y: 40, width: 100, height: 50))
        let first = viewController(width: 400, height: 80)
        let second = viewController(width: 100, height: 30)

        controller.setKnobsView(first)
        controller.setKnobsView(second)

        XCTAssertEqual(window.frame, NSRect(x: 100, y: 200, width: 440, height: 180))
        XCTAssertEqual(knobs.frame.size, NSSize(width: 100, height: 30))
        XCTAssertEqual(knobs.subviews.count, 2)
        XCTAssertTrue(knobs.subviews.first === first.view)
        XCTAssertTrue(knobs.subviews.last === second.view)
    }

    // When the window has a content view controller, the knobs view controller
    // becomes its child.
    func testKnobsBecomeAChildOfTheWindowsContentViewController() {
        let windowFrame = NSRect(x: 100, y: 200, width: 300, height: 150)
        let host = NSViewController(nibName: nil, bundle: nil)
        host.view = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 150))
        let window = NSWindow(contentRect: windowFrame,
                              styleMask: [.borderless],
                              backing: .buffered,
                              defer: true)
        window.isReleasedWhenClosed = false
        window.contentViewController = host
        let knobs = NSView(frame: NSRect(x: 20, y: 40, width: 100, height: 50))
        host.view.addSubview(knobs)
        let controller = iTermStatusBarSetupConfigureComponentWindowController(window: window)
        controller.setValue(knobs, forKey: knobsViewKey)
        let knobsViewController = viewController(width: 400, height: 80)

        controller.setKnobsView(knobsViewController)

        XCTAssertTrue(host.children.contains { $0 === knobsViewController })
        XCTAssertTrue(knobsViewController.parent === host)
    }

    // MARK: - OK and Cancel

    private func controllerOfSheet(endedBy recorder: ConfigureComponentSheetEndRecorder)
        -> (iTermStatusBarSetupConfigureComponentWindowController, NSWindow) {
        let sheet = ConfigureComponentSheetWindow(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                                                  styleMask: [.titled],
                                                  backing: .buffered,
                                                  defer: true)
        sheet.isReleasedWhenClosed = false
        sheet.sheetParentForTesting = recorder
        return (iTermStatusBarSetupConfigureComponentWindowController(window: sheet), sheet)
    }

    private func newRecorder() -> ConfigureComponentSheetEndRecorder {
        let recorder = ConfigureComponentSheetEndRecorder(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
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

    // MARK: - Responder

    // The controller accepts first responder status, which NSResponder
    // refuses by default.
    func testAcceptsFirstResponder() {
        let controller = iTermStatusBarSetupConfigureComponentWindowController(window: nil)
        XCTAssertTrue(controller.acceptsFirstResponder)
    }

    func testBecomeFirstResponderAgrees() {
        let controller = iTermStatusBarSetupConfigureComponentWindowController(window: nil)
        XCTAssertTrue(controller.becomeFirstResponder())
    }
}
