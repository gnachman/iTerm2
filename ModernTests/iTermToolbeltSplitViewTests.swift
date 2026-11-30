//
//  iTermToolbeltSplitViewTests.swift
//  ModernTests
//
//  Characterization tests for iTermToolbeltSplitView, the split view that
//  stacks the toolbelt's tools. It is a PTYSplitView (for its delegate
//  callbacks) whose divider color is whatever its owner set, instead of
//  the color PTYSplitView computes from the window and the advanced
//  settings; setting the color marks the view as needing display. The
//  class is found by its runtime name because no header declares it to
//  Swift. Nothing is put on screen.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

// The setter, sent by name through AnyObject because NSSplitView declares
// the property read-only. It has a Swift name of its own so that no other
// declaration of the selector makes the lookup ambiguous.
@objc private protocol ToolbeltSplitViewSelectors {
    @objc(setDividerColor:) func setToolbeltDividerColor(_ color: NSColor)
}

final class iTermToolbeltSplitViewTests: XCTestCase {
    private let unitClassName = "iTermToolbeltSplitView"

    private func splitViewClass() throws -> PTYSplitView.Type {
        return try XCTUnwrap(NSClassFromString(unitClassName) as? PTYSplitView.Type)
    }

    private func makeSplitView() throws -> PTYSplitView {
        return try splitViewClass().init(frame: NSRect(x: 0, y: 0, width: 200, height: 300))
    }

    private func setDividerColor(_ color: NSColor, of splitView: PTYSplitView) {
        (splitView as AnyObject).setToolbeltDividerColor?(color)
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

    // The attributes of the property as the class itself declares it, not
    // as a superclass does.
    private func ownPropertyAttributes(_ cls: AnyClass, _ name: String) -> [String] {
        var count: UInt32 = 0
        guard let properties = class_copyPropertyList(cls, &count) else {
            return []
        }
        defer { free(properties) }
        for i in 0..<Int(count) where String(cString: property_getName(properties[i])) == name {
            guard let attributes = property_getAttributes(properties[i]) else {
                return []
            }
            return String(cString: attributes).split(separator: ",").map(String.init)
        }
        return []
    }

    // MARK: - The runtime interface

    func testClassIsFoundByItsRuntimeNameWithItsSuperclass() throws {
        let cls: AnyClass = try splitViewClass()
        XCTAssertTrue(class_getSuperclass(cls) === PTYSplitView.self)
    }

    func testSelectorsAndEncodings() throws {
        let cls: AnyClass = try splitViewClass()
        let own = ownMethodNames(cls)
        XCTAssertTrue(own.contains("dividerColor"))
        XCTAssertTrue(own.contains("setDividerColor:"))
        XCTAssertEqual(instanceMethodEncoding(cls, "dividerColor"), "@16@0:8")
        XCTAssertEqual(instanceMethodEncoding(cls, "setDividerColor:"), "v24@0:8@16")
    }

    // NSSplitView declares dividerColor read-only; this class makes it
    // writable.
    func testDividerColorIsAReadWriteColorProperty() throws {
        let cls: AnyClass = try splitViewClass()
        let attributes = ownPropertyAttributes(cls, "dividerColor")
        XCTAssertEqual(attributes.first, "T@\"NSColor\"", "\(attributes)")
        XCTAssertFalse(attributes.contains("R"), "\(attributes)")
    }

    // MARK: - The divider color

    func testDividerColorIsWhatWasSet() throws {
        let splitView = try makeSplitView()
        let color = NSColor(calibratedWhite: 122 / 255.0, alpha: 0.25)
        setDividerColor(color, of: splitView)
        XCTAssertEqual(splitView.dividerColor, color)
        let red = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        setDividerColor(red, of: splitView)
        XCTAssertEqual(splitView.dividerColor, red)
    }

    // The view asks to be redrawn. Whether a view reports needing display
    // depends on its window, so the request itself is recorded: while the
    // color is set, -[NSView setNeedsDisplay:] is replaced by a stand-in
    // that notes each request made of this view.
    func testSettingTheColorMarksTheViewAsNeedingDisplay() throws {
        let splitView = try makeSplitView()
        let method = try XCTUnwrap(class_getInstanceMethod(NSView.self, NSSelectorFromString("setNeedsDisplay:")))
        var requests = [Bool]()
        let standIn: @convention(block) (NSView, Bool) -> Void = { view, flag in
            if view === splitView {
                requests.append(flag)
            }
        }
        let original = method_setImplementation(method, imp_implementationWithBlock(standIn))
        setDividerColor(NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1), of: splitView)
        method_setImplementation(method, original)
        XCTAssertEqual(requests, [true])
    }

    // The view keeps the color it was given alive.
    func testDividerColorIsRetained() throws {
        let splitView = try makeSplitView()
        weak var weakColor: NSColor?
        autoreleasepool {
            let color = NSColor(srgbRed: 0.25, green: 0.5, blue: 0.75, alpha: 0.5)
            weakColor = color
            setDividerColor(color, of: splitView)
        }
        XCTAssertNotNil(weakColor)
        XCTAssertEqual(splitView.dividerColor, NSColor(srgbRed: 0.25, green: 0.5, blue: 0.75, alpha: 0.5))
    }

    // A split view that goes away releases its color.
    func testDeallocatedViewReleasesItsColor() throws {
        let cls = try splitViewClass()
        weak var weakColor: NSColor?
        weak var weakView: PTYSplitView?
        autoreleasepool {
            let splitView = cls.init(frame: .zero)
            let color = NSColor(srgbRed: 0.1, green: 0.2, blue: 0.3, alpha: 0.4)
            weakColor = color
            weakView = splitView
            setDividerColor(color, of: splitView)
        }
        XCTAssertNil(weakView)
        XCTAssertNil(weakColor)
    }
}
