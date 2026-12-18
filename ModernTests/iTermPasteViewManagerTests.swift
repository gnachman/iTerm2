//
//  iTermPasteViewManagerTests.swift
//  ModernTests
//
//  Characterization tests for iTermPasteViewManager, which shows the progress
//  of a paste either as a status bar component (when the session has a status
//  bar) or as a view that drops down in the session's view, forwards the
//  remaining length and the keystroke-passthrough controls to whichever is
//  shown, and passes the user's cancel and passthrough choices on to its
//  delegate.
//
//  The class is found by its runtime name and its methods are sent by
//  selector. The delegate and the status bar view controller are stand-ins
//  that implement only the selectors the manager sends: the delegate is
//  installed by key-value coding, and the status bar stand-in is passed by a
//  dynamic send, as a status bar view controller cannot be made here. The
//  drop-down view's closing animation and the delegate call that follows it
//  depend on the animation finishing and are not checked, nor is the queued
//  typing hint, which needs a window.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

// The manager's methods, sent by selector.
@objc private protocol PasteViewManagerSelectors {
    @objc(startWithViewForDropdown:statusBarViewController:)
    func startBySelector(_ dropdownSuperview: NSView, statusBarViewController: AnyObject?)

    @objc(setWaitingForPrompt:)
    func setWaitingForPromptBySelector(_ waiting: Bool)

    @objc(showKeystrokeQueuedHint)
    func showKeystrokeQueuedHintBySelector()

    @objc(didStop)
    func didStopBySelector()

    @objc(temporaryRightStatusBarComponentDidBecomeAvailable)
    func temporaryRightComponentDidBecomeAvailableBySelector()

    @objc(remainingLength)
    func remainingLengthBySelector() -> Int32

    @objc(setRemainingLength:)
    func setRemainingLengthBySelector(_ length: Int32)

    @objc(bufferLength)
    func bufferLengthBySelector() -> UInt

    @objc(setBufferLength:)
    func setBufferLengthBySelector(_ length: UInt)

    @objc(dropDownPasteViewIsVisible)
    func dropDownPasteViewIsVisibleBySelector() -> Bool

    @objc(pasteViewControllerDidCancel)
    func pasteViewControllerDidCancelBySelector()

    @objc(pasteViewControllerDidSetKeystrokePassthrough:)
    func pasteViewControllerDidSetKeystrokePassthroughBySelector(_ on: Bool)

    @objc(statusBarProgressComponentDidCancel)
    func statusBarProgressComponentDidCancelBySelector()

    @objc(statusBarProgressComponentDidSetKeystrokePassthrough:)
    func statusBarProgressComponentDidSetKeystrokePassthroughBySelector(_ on: Bool)
}

// The progress component's accessors, read by selector.
@objc private protocol PasteViewManagerComponentSelectors {
    @objc(bufferLength)
    func componentBufferLength() -> Int32

    @objc(remainingLength)
    func componentRemainingLength() -> Int32

    @objc(progressDelegate)
    func componentProgressDelegate() -> AnyObject?

    @objc(pasteContext)
    func componentPasteContext() -> AnyObject?
}

// Stands in for the paste helper, the manager's delegate.
private final class PasteViewManagerFakeDelegate: NSObject {
    let scope = iTermVariableScope()
    var visibilityChanges = 0
    var cancels = 0
    var passthroughs = [Bool]()

    @objc func pasteViewManagerDropDownPasteViewVisibilityDidChange() {
        visibilityChanges += 1
    }

    @objc func pasteViewManagerUserDidCancel() {
        cancels += 1
    }

    @objc func pasteViewManagerScope() -> iTermVariableScope {
        return scope
    }

    @objc func pasteViewManagerDidSetKeystrokePassthrough(_ on: Bool) {
        passthroughs.append(on)
    }
}

// Stands in for a session's status bar view controller.
private final class PasteViewManagerFakeStatusBar: NSObject {
    var assignments = [AnyObject?]()

    @objc var temporaryRightComponent: AnyObject? {
        didSet {
            assignments.append(temporaryRightComponent)
        }
    }
}

final class iTermPasteViewManagerTests: XCTestCase {
    private let superviewFrame = NSRect(x: 0, y: 0, width: 600, height: 400)

    private func makeManager() throws -> (NSObject, PasteViewManagerFakeDelegate) {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString("iTermPasteViewManager"))
        let manager = try XCTUnwrap(cls as? NSObject.Type).init()
        let delegate = PasteViewManagerFakeDelegate()
        manager.setValue(delegate, forKey: "delegate")
        return (manager, delegate)
    }

    private func pasteContext() throws -> NSObject {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString("PasteContext"))
        return try XCTUnwrap(cls as? NSObject.Type).init()
    }

    func testClassProtocolsAndSelectors() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString("iTermPasteViewManager"))
        XCTAssertTrue(class_getSuperclass(cls) === NSObject.self)
        for name in ["iTermStatusBarProgressComponentDelegate", "PasteViewControllerDelegate"] {
            let proto = try XCTUnwrap(NSProtocolFromString(name), name)
            XCTAssertTrue(class_conformsToProtocol(cls, proto), name)
        }
        let delegateProtocol = try XCTUnwrap(NSProtocolFromString("iTermPasteViewManagerDelegate"))
        XCTAssertTrue(protocol_conformsToProtocol(delegateProtocol, NSObjectProtocol.self))
        let methods = [
            "pasteContext": "@16@0:8",
            "setPasteContext:": "v24@0:8@16",
            "bufferLength": "Q16@0:8",
            "setBufferLength:": "v24@0:8Q16",
            "dropDownPasteViewIsVisible": "B16@0:8",
            "delegate": "@16@0:8",
            "setDelegate:": "v24@0:8@16",
            "remainingLength": "i16@0:8",
            "setRemainingLength:": "v20@0:8i16",
            "startWithViewForDropdown:statusBarViewController:": "v32@0:8@16@24",
            "setWaitingForPrompt:": "v20@0:8B16",
            "showKeystrokeQueuedHint": "v16@0:8",
            "didStop": "v16@0:8",
            "temporaryRightStatusBarComponentDidBecomeAvailable": "v16@0:8",
            "pasteViewControllerDidCancel": "v16@0:8",
            "pasteViewControllerDidSetKeystrokePassthrough:": "v20@0:8B16",
            "statusBarProgressComponentDidCancel": "v16@0:8",
            "statusBarProgressComponentDidSetKeystrokePassthrough:": "v20@0:8B16",
        ]
        for (name, encoding) in methods {
            let method = try XCTUnwrap(class_getInstanceMethod(cls, NSSelectorFromString(name)), name)
            XCTAssertEqual(String(cString: try XCTUnwrap(method_getTypeEncoding(method), name)), encoding, name)
        }
        XCTAssertNil(class_getInstanceMethod(cls, NSSelectorFromString("setDropDownPasteViewIsVisible:")))
    }

    func testANewManagerShowsNothing() throws {
        let (manager, delegate) = try makeManager()
        let unit = manager as AnyObject
        XCTAssertEqual(unit.remainingLengthBySelector?(), 0)
        XCTAssertEqual(unit.dropDownPasteViewIsVisibleBySelector?(), false)
        unit.setRemainingLengthBySelector?(9)
        XCTAssertEqual(unit.remainingLengthBySelector?(), 0)
        unit.setWaitingForPromptBySelector?(true)
        unit.showKeystrokeQueuedHintBySelector?()
        unit.temporaryRightComponentDidBecomeAvailableBySelector?()
        unit.didStopBySelector?()
        XCTAssertEqual(delegate.visibilityChanges, 0)
        XCTAssertEqual(unit.dropDownPasteViewIsVisibleBySelector?(), false)
    }

    func testWithoutAStatusBarTheViewDropsDownInTheSuperview() throws {
        let (manager, delegate) = try makeManager()
        let unit = manager as AnyObject
        unit.setBufferLengthBySelector?(1000)
        let superview = NSView(frame: superviewFrame)
        unit.startBySelector?(superview, statusBarViewController: nil)
        XCTAssertEqual(unit.dropDownPasteViewIsVisibleBySelector?(), true)
        XCTAssertEqual(delegate.visibilityChanges, 1)
        XCTAssertEqual(superview.subviews.count, 1)
        let pasteView = try XCTUnwrap(superview.subviews.first)
        XCTAssertEqual(pasteView.frame.origin.x, 20)
        XCTAssertEqual(pasteView.frame.origin.y, superviewFrame.height - pasteView.frame.height)
        XCTAssertGreaterThan(pasteView.frame.width, 0)
        XCTAssertGreaterThan(pasteView.frame.height, 0)
    }

    func testTheDropDownViewTracksTheRemainingLength() throws {
        let (manager, _) = try makeManager()
        let unit = manager as AnyObject
        unit.setBufferLengthBySelector?(1000)
        unit.startBySelector?(NSView(frame: superviewFrame), statusBarViewController: nil)
        XCTAssertEqual(unit.remainingLengthBySelector?(), 1000)
        unit.setRemainingLengthBySelector?(250)
        XCTAssertEqual(unit.remainingLengthBySelector?(), 250)
    }

    func testStoppingTheDropDownHidesItAtOnce() throws {
        let (manager, _) = try makeManager()
        let unit = manager as AnyObject
        unit.setBufferLengthBySelector?(1000)
        unit.startBySelector?(NSView(frame: superviewFrame), statusBarViewController: nil)
        unit.didStopBySelector?()
        XCTAssertEqual(unit.dropDownPasteViewIsVisibleBySelector?(), false)
        XCTAssertEqual(unit.remainingLengthBySelector?(), 0)
        unit.setRemainingLengthBySelector?(3)
        XCTAssertEqual(unit.remainingLengthBySelector?(), 0)
    }

    func testTheDropDownViewsChoicesReachTheDelegate() throws {
        let (manager, delegate) = try makeManager()
        let unit = manager as AnyObject
        unit.pasteViewControllerDidCancelBySelector?()
        XCTAssertEqual(delegate.cancels, 1)
        unit.pasteViewControllerDidSetKeystrokePassthroughBySelector?(true)
        unit.pasteViewControllerDidSetKeystrokePassthroughBySelector?(false)
        XCTAssertEqual(delegate.passthroughs, [true, false])
    }

    func testTheStatusBarComponentsChoicesReachTheDelegate() throws {
        let (manager, delegate) = try makeManager()
        let unit = manager as AnyObject
        unit.statusBarProgressComponentDidCancelBySelector?()
        XCTAssertEqual(delegate.cancels, 1)
        unit.statusBarProgressComponentDidSetKeystrokePassthroughBySelector?(false)
        unit.statusBarProgressComponentDidSetKeystrokePassthroughBySelector?(true)
        XCTAssertEqual(delegate.passthroughs, [false, true])
    }

    func testWithAStatusBarAProgressComponentIsShownThere() throws {
        let (manager, delegate) = try makeManager()
        let unit = manager as AnyObject
        let context = try pasteContext()
        manager.setValue(context, forKey: "pasteContext")
        unit.setBufferLengthBySelector?(1234)
        let superview = NSView(frame: superviewFrame)
        let statusBar = PasteViewManagerFakeStatusBar()
        unit.startBySelector?(superview, statusBarViewController: statusBar)

        XCTAssertEqual(statusBar.assignments.count, 1)
        let component = try XCTUnwrap(statusBar.temporaryRightComponent)
        XCTAssertEqual(NSStringFromClass(type(of: component)), "iTermStatusBarProgressComponent")
        XCTAssertTrue(component.componentProgressDelegate?() === manager)
        XCTAssertTrue(component.componentPasteContext?() === context)
        XCTAssertEqual(component.componentBufferLength?(), 1234)
        XCTAssertTrue(component.value(forKey: "scope") as AnyObject === delegate.scope)
        XCTAssertEqual(superview.subviews.count, 0)
        XCTAssertEqual(unit.dropDownPasteViewIsVisibleBySelector?(), false)
        XCTAssertEqual(delegate.visibilityChanges, 0)
    }

    func testTheStatusBarComponentTracksTheRemainingLength() throws {
        let (manager, _) = try makeManager()
        let unit = manager as AnyObject
        unit.setBufferLengthBySelector?(1000)
        let statusBar = PasteViewManagerFakeStatusBar()
        unit.startBySelector?(NSView(frame: superviewFrame), statusBarViewController: statusBar)
        let component = try XCTUnwrap(statusBar.temporaryRightComponent)
        // The component keeps its remaining length in its view, which it makes
        // when the status bar first asks for it.
        XCTAssertNotNil(component.value(forKey: "statusBarComponentView"))
        unit.setRemainingLengthBySelector?(77)
        XCTAssertEqual(component.componentRemainingLength?(), 77)
        XCTAssertEqual(unit.remainingLengthBySelector?(), 77)
        component.setValue(Int32(55), forKey: "remainingLength")
        XCTAssertEqual(unit.remainingLengthBySelector?(), 55)
    }

    func testTheComponentIsShownAgainWhenTheRightSlotBecomesAvailable() throws {
        let (manager, _) = try makeManager()
        let unit = manager as AnyObject
        let statusBar = PasteViewManagerFakeStatusBar()
        unit.startBySelector?(NSView(frame: superviewFrame), statusBarViewController: statusBar)
        let component = try XCTUnwrap(statusBar.temporaryRightComponent)
        statusBar.temporaryRightComponent = nil
        unit.temporaryRightComponentDidBecomeAvailableBySelector?()
        XCTAssertTrue(statusBar.temporaryRightComponent === component)
        XCTAssertEqual(statusBar.assignments.count, 3)
    }

    func testStoppingRemovesTheComponentFromTheStatusBar() throws {
        let (manager, _) = try makeManager()
        let unit = manager as AnyObject
        let statusBar = PasteViewManagerFakeStatusBar()
        unit.startBySelector?(NSView(frame: superviewFrame), statusBarViewController: statusBar)
        unit.didStopBySelector?()
        XCTAssertEqual(statusBar.assignments.count, 2)
        XCTAssertNil(statusBar.temporaryRightComponent)
        XCTAssertEqual(unit.remainingLengthBySelector?(), 0)
        unit.temporaryRightComponentDidBecomeAvailableBySelector?()
        XCTAssertEqual(statusBar.assignments.count, 2)
        unit.setRemainingLengthBySelector?(5)
        XCTAssertEqual(unit.remainingLengthBySelector?(), 0)
    }

    // The drop-down view's keystroke passthrough button, found by its action.
    private func passthroughButton(in view: NSView) throws -> NSButton {
        let buttons = view.subviews.compactMap { $0 as? NSButton }.filter {
            $0.action == NSSelectorFromString("toggleKeystrokePassthrough:")
        }
        XCTAssertEqual(buttons.count, 1)
        return try XCTUnwrap(buttons.first)
    }

    func testWaitingForPromptShowsTheDropDownViewsPassthroughButton() throws {
        let (manager, _) = try makeManager()
        let unit = manager as AnyObject
        unit.setBufferLengthBySelector?(1000)
        let superview = NSView(frame: superviewFrame)
        unit.startBySelector?(superview, statusBarViewController: nil)
        let button = try passthroughButton(in: try XCTUnwrap(superview.subviews.first))
        XCTAssertTrue(button.isHidden)
        unit.setWaitingForPromptBySelector?(true)
        XCTAssertFalse(button.isHidden)
        unit.setWaitingForPromptBySelector?(false)
        XCTAssertTrue(button.isHidden)
    }

    func testTheStatusBarComponentHasTheHighestPriority() throws {
        let (manager, _) = try makeManager()
        let unit = manager as AnyObject
        let statusBar = PasteViewManagerFakeStatusBar()
        unit.startBySelector?(NSView(frame: superviewFrame), statusBarViewController: statusBar)
        let component = try XCTUnwrap(statusBar.temporaryRightComponent)
        let configuration = try XCTUnwrap(component.value(forKey: "configuration") as? NSDictionary)
        let knobs = try XCTUnwrap(configuration[iTermStatusBarComponentConfigurationKey.knobValues.rawValue] as? NSDictionary)
        XCTAssertEqual(knobs.count, 1)
        // The status bar reads the priority with doubleValue. Its encoding is
        // not checked: Foundation makes every infinite number at run time a
        // double, and only a compile-time Objective-C literal is a float.
        let priority = try XCTUnwrap(knobs[iTermStatusBarPriorityKey] as? NSNumber)
        XCTAssertEqual(priority.doubleValue, Double.infinity)
    }
}
