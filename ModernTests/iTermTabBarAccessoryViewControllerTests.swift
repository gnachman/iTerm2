//
//  iTermTabBarAccessoryViewControllerTests.swift
//  ModernTests
//
//  Characterization tests for iTermTabBarAccessoryViewController, the
//  titlebar accessory that holds a window's tab bar when the tab bar is
//  shown in the title bar in full screen. It is made with the view it is
//  to show, which becomes its view when the view is first asked for, and
//  which realView returns. It tells the titlebar accessory nanny that it
//  needs the full-screen minimum height, and describes itself with its
//  view's geometry for debug logs.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

final class iTermTabBarAccessoryViewControllerTests: XCTestCase {
    private let unitClassName = "iTermTabBarAccessoryViewController"

    private func instanceMethodEncoding(_ cls: AnyClass, _ name: String) -> String? {
        guard let method = class_getInstanceMethod(cls, NSSelectorFromString(name)),
              let encoding = method_getTypeEncoding(method) else {
            return nil
        }
        return String(cString: encoding)
    }

    private func propertyAttributes(_ cls: AnyClass, _ name: String) -> [String] {
        guard let property = class_getProperty(cls, name),
              let attributes = property_getAttributes(property) else {
            return []
        }
        return String(cString: attributes).split(separator: ",").map(String.init)
    }

    // The object's address as %p prints it.
    private func address(_ object: AnyObject) -> String {
        return "0x" + String(UInt(bitPattern: ObjectIdentifier(object)), radix: 16)
    }

    private func makeView() -> NSView {
        return NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
    }

    // MARK: - The runtime interface

    func testClassIsFoundByItsRuntimeNameWithItsSuperclass() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        XCTAssertTrue(cls === iTermTabBarAccessoryViewController.self)
        XCTAssertTrue(class_getSuperclass(cls) === NSTitlebarAccessoryViewController.self)
    }

    func testSelectorsAndEncodings() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        XCTAssertEqual(instanceMethodEncoding(cls, "initWithView:"), "@24@0:8@16")
        XCTAssertEqual(instanceMethodEncoding(cls, "realView"), "@16@0:8")
        XCTAssertEqual(instanceMethodEncoding(cls, "needsFullScreenMinHeight"), "B16@0:8")
        XCTAssertEqual(instanceMethodEncoding(cls, "loadView"), "v16@0:8")
        XCTAssertEqual(instanceMethodEncoding(cls, "description"), "@16@0:8")
    }

    func testRealViewIsAReadonlyViewProperty() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        let attributes = propertyAttributes(cls, "realView")
        XCTAssertEqual(attributes.first, "T@\"NSView\"", "\(attributes)")
        XCTAssertTrue(attributes.contains("R"), "\(attributes)")
        XCTAssertTrue(attributes.contains("N"), "\(attributes)")
    }

    // The titlebar accessory nanny asks this question of every accessory
    // that conforms to its protocol.
    func testConformsToTheNannysProtocolAndNeedsTheMinimumHeight() throws {
        let controller = iTermTabBarAccessoryViewController(view: makeView())
        let asked = try XCTUnwrap(controller as AnyObject as? iTermTitleBarAccessoryViewController)
        XCTAssertTrue(asked.needsFullScreenMinHeight)
    }

    // MARK: - The view

    func testRealViewIsTheViewItWasMadeWith() {
        let view = makeView()
        let controller = iTermTabBarAccessoryViewController(view: view)
        XCTAssertTrue(controller.realView === view)
    }

    // The view is not loaded until it is asked for, and then it is the view
    // the controller was made with.
    func testLoadingTheViewUsesTheViewItWasMadeWith() {
        let view = makeView()
        let controller = iTermTabBarAccessoryViewController(view: view)
        XCTAssertFalse(controller.isViewLoaded)
        XCTAssertTrue(controller.view === view)
        XCTAssertTrue(controller.isViewLoaded)
        XCTAssertTrue(controller.realView === view)
    }

    // realView stays the original view even after the controller's view is
    // replaced.
    func testRealViewIgnoresAReplacedView() {
        let view = makeView()
        let controller = iTermTabBarAccessoryViewController(view: view)
        let other = makeView()
        controller.view = other
        XCTAssertTrue(controller.view === other)
        XCTAssertTrue(controller.realView === view)
    }

    func testTheControllerKeepsItsViewAlive() {
        weak var weakView: NSView?
        var controller: iTermTabBarAccessoryViewController?
        autoreleasepool {
            let view = makeView()
            weakView = view
            controller = iTermTabBarAccessoryViewController(view: view)
        }
        XCTAssertNotNil(weakView)
        autoreleasepool {
            controller = nil
        }
        XCTAssertNil(controller)
        XCTAssertNil(weakView)
    }

    // -init is not forbidden by the header: it makes a controller with no
    // view of its own.
    func testInitMakesAControllerWithoutARealView() throws {
        let cls = try XCTUnwrap(NSClassFromString(unitClassName) as? NSObject.Type)
        let controller = cls.init()
        XCTAssertEqual(NSStringFromClass(type(of: controller)), unitClassName)
        XCTAssertNil(controller.perform(NSSelectorFromString("realView")))
    }

    // MARK: - description

    // The description asks for the view, which loads it; once it is the
    // controller's view, the titlebar accessory machinery sets its height,
    // so the expected frame is read after the description is made.

    func testDescriptionOfAControllerWithoutAWindow() {
        let view = makeView()
        let controller = iTermTabBarAccessoryViewController(view: view)
        let description = controller.description
        XCTAssertEqual(description,
                       "<iTermTabBarAccessoryViewController: \(address(controller)) fullScreenMinHeight=0 " +
                       "frame=\(NSStringFromRect(view.frame)) window=0x0 alpha=1 hidden=0>")
        XCTAssertTrue(description.contains("frame={{0, 0}, {100, "), description)
    }

    func testDescriptionShowsTheMinimumHeightAlphaAndHiddenState() {
        let view = NSView(frame: NSRect(x: 1.5, y: 2, width: 30, height: 40.25))
        view.alphaValue = 0.5
        view.isHidden = true
        let controller = iTermTabBarAccessoryViewController(view: view)
        controller.fullScreenMinHeight = 22.5
        let description = controller.description
        XCTAssertEqual(description,
                       "<iTermTabBarAccessoryViewController: \(address(controller)) fullScreenMinHeight=22.5 " +
                       "frame=\(NSStringFromRect(view.frame)) window=0x0 alpha=0.5 hidden=1>")
        XCTAssertTrue(description.contains("frame={{1.5, 2}, {30, "), description)
    }

    func testDescriptionShowsTheWindow() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                              styleMask: [.titled],
                              backing: .buffered,
                              defer: true)
        window.isReleasedWhenClosed = false
        let view = makeView()
        window.contentView?.addSubview(view)
        let controller = iTermTabBarAccessoryViewController(view: view)
        XCTAssertTrue(controller.description.contains(" window=\(address(window)) "), controller.description)
        XCTAssertFalse(window.isVisible)
    }

    // The class name in the description is the receiver's.
    func testDescriptionUsesTheReceiversClassName() {
        let controller = TabBarAccessorySubclass(view: makeView())
        XCTAssertTrue(controller.description.hasPrefix("<\(NSStringFromClass(TabBarAccessorySubclass.self)): "),
                      controller.description)
    }
}

private class TabBarAccessorySubclass: iTermTabBarAccessoryViewController {}
