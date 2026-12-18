//
//  iTermClearViewTests.swift
//  ModernTests
//
//  Characterization tests for iTermClearView, the content view of the
//  popup windows (autocomplete, command history, recent directories and
//  paste history), named as a custom class in their xibs. It is a
//  SolidColorView whose color starts as clear, it draws nothing at all, and
//  when it moves into a window it makes the window's background clear. The
//  class is found by its runtime name, as nib loading finds it. Nothing is
//  put on screen: the windows are never ordered in.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

final class iTermClearViewTests: XCTestCase {
    private let unitClassName = "iTermClearView"

    private func viewClass() throws -> SolidColorView.Type {
        return try XCTUnwrap(NSClassFromString(unitClassName) as? SolidColorView.Type)
    }

    private func instanceMethodEncoding(_ cls: AnyClass, _ name: String) -> String? {
        guard let method = class_getInstanceMethod(cls, NSSelectorFromString(name)),
              let encoding = method_getTypeEncoding(method) else {
            return nil
        }
        return String(cString: encoding)
    }

    private func ownMethodNames(_ cls: AnyClass) -> Set<String> {
        var count: UInt32 = 0
        guard let methods = class_copyMethodList(cls, &count) else {
            return []
        }
        defer { free(methods) }
        return Set((0..<Int(count)).map { NSStringFromSelector(method_getName(methods[$0])) })
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                              styleMask: [.titled],
                              backing: .buffered,
                              defer: true)
        window.isReleasedWhenClosed = false
        return window
    }

    // The alpha of every pixel the view leaves in a bitmap that starts out
    // fully transparent.
    private func alphasAfterDrawing(_ view: NSView) throws -> [CGFloat] {
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        var alphas = [CGFloat]()
        for x in 0..<rep.pixelsWide {
            for y in 0..<rep.pixelsHigh {
                alphas.append(rep.colorAt(x: x, y: y)?.alphaComponent ?? -1)
            }
        }
        return alphas
    }

    // MARK: - The runtime interface

    func testClassIsFoundByItsRuntimeNameWithItsSuperclass() throws {
        let cls: AnyClass = try viewClass()
        XCTAssertTrue(class_getSuperclass(cls) === SolidColorView.self)
    }

    func testSelectorsAndEncodings() throws {
        let cls: AnyClass = try viewClass()
        let own = ownMethodNames(cls)
        for name in ["initWithFrame:", "initWithCoder:", "viewDidMoveToWindow", "drawRect:"] {
            XCTAssertTrue(own.contains(name), name)
            XCTAssertEqual(instanceMethodEncoding(cls, name), instanceMethodEncoding(NSView.self, name), name)
        }
    }

    // MARK: - The color

    func testViewMadeInCodeStartsClear() throws {
        let view = try viewClass().init(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        XCTAssertEqual(view.color, NSColor.clear)
    }

    func testDecodedViewStartsClear() throws {
        let original = try viewClass().init(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        original.color = NSColor.red
        let data = try NSKeyedArchiver.archivedData(withRootObject: original, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        defer { unarchiver.finishDecoding() }
        let decoded = try XCTUnwrap(unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? SolidColorView)
        XCTAssertEqual(NSStringFromClass(type(of: decoded)), unitClassName)
        XCTAssertEqual(decoded.color, NSColor.clear)
    }

    // SolidColorView's -initWithFrame:color: goes straight to NSView's
    // -initWithFrame:, so a view made with it keeps the given color.
    func testViewMadeWithAColorKeepsIt() throws {
        let red = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        let view = try XCTUnwrap(try viewClass().init(frame: NSRect(x: 0, y: 0, width: 10, height: 10), color: red))
        XCTAssertEqual(NSStringFromClass(type(of: view)), unitClassName)
        XCTAssertEqual(view.color, red)
    }

    // The color can still be changed afterwards, as on any SolidColorView.
    func testColorCanBeChanged() throws {
        let view = try viewClass().init(frame: .zero)
        view.color = NSColor.blue
        XCTAssertEqual(view.color, NSColor.blue)
    }

    // MARK: - Drawing

    // A SolidColorView fills itself with its color; this view draws nothing,
    // whatever its color.
    func testDrawsNothingEvenWithAnOpaqueColor() throws {
        let view = try viewClass().init(frame: NSRect(x: 0, y: 0, width: 8, height: 8))
        view.color = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        let alphas = try alphasAfterDrawing(view)
        XCTAssertFalse(alphas.isEmpty)
        XCTAssertTrue(alphas.allSatisfy { $0 == 0 }, "\(Set(alphas))")

        let solid = SolidColorView(frame: NSRect(x: 0, y: 0, width: 8, height: 8))
        solid.color = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        XCTAssertTrue(try alphasAfterDrawing(solid).allSatisfy { $0 == 1 })
    }

    // MARK: - Moving into a window

    func testMovingIntoAWindowMakesItsBackgroundClear() throws {
        let window = makeWindow()
        window.backgroundColor = NSColor.red
        let view = try viewClass().init(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        window.contentView?.addSubview(view)
        XCTAssertEqual(window.backgroundColor, NSColor.clear)
        XCTAssertFalse(window.isVisible)
    }

    // Leaving a window does nothing to it.
    func testLeavingAWindowLeavesItsBackground() throws {
        let window = makeWindow()
        let view = try viewClass().init(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        window.contentView?.addSubview(view)
        window.backgroundColor = NSColor.green
        view.removeFromSuperview()
        XCTAssertEqual(window.backgroundColor, NSColor.green)
    }

    // MARK: - The nibs

    func testEachPopupNibMakesAClearContentViewAndAClearWindow() throws {
        for nibName in ["Autocomplete", "CommandHistoryPopup", "DirectoriesPopup", "PasteboardHistory"] {
            let nib = try XCTUnwrap(NSNib(nibNamed: nibName, bundle: nil), nibName)
            var objects: NSArray?
            XCTAssertTrue(nib.instantiate(withOwner: nil, topLevelObjects: &objects), nibName)
            let windows = (objects as? [Any] ?? []).compactMap { $0 as? NSWindow }
            XCTAssertEqual(windows.count, 1, nibName)
            let window = try XCTUnwrap(windows.first, nibName)
            XCTAssertFalse(window.isVisible, nibName)
            let contentView = try XCTUnwrap(window.contentView as? SolidColorView, nibName)
            XCTAssertEqual(NSStringFromClass(type(of: contentView)), unitClassName, nibName)
            XCTAssertEqual(contentView.color, NSColor.clear, nibName)
            XCTAssertEqual(window.backgroundColor, NSColor.clear, nibName)
        }
    }
}
