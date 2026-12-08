//
//  iTermThemeFrameTests.swift
//  ModernTests
//
//  Tests for iTermThemeFrame, the frame view of compact terminal windows,
//  whose titlebar height follows the window delegate's titlebar flavor, and
//  for -[NSWindow ptyWindow], which returns the window only when it is a
//  terminal window.
//

import AppKit
import XCTest
@testable import iTerm2SharedARC

// A window delegate that answers only the one question iTermThemeFrame asks
// of a terminal window's delegate. iTermWindowImpl's -ptyDelegate returns the
// window's delegate without checking its class, so this stands in for a
// PseudoTerminal.
private final class TitleBarFlavorDelegate: NSObject, NSWindowDelegate {
    var flavor: PTYWindowTitleBarFlavor

    init(flavor: PTYWindowTitleBarFlavor) {
        self.flavor = flavor
        super.init()
    }

    @objc func ptyWindowTitleBarFlavor() -> PTYWindowTitleBarFlavor {
        return flavor
    }
}

final class iTermThemeFrameTests: XCTestCase {
    private let styleMask: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
    private let contentRect = NSRect(x: 0, y: 0, width: 400, height: 300)
    private var windows = [NSWindow]()
    private var delegates = [TitleBarFlavorDelegate]()

    override func tearDown() {
        for window in windows {
            window.delegate = nil
            window.close()
        }
        windows.removeAll()
        delegates.removeAll()
        super.tearDown()
    }

    // A compact window asks for iTermThemeFrame as its frame view through
    // +frameViewClassForStyleMask:, so its content view's superview is one.
    private func makeCompactWindow(flavor: PTYWindowTitleBarFlavor?) -> iTermCompactWindow {
        let window = iTermCompactWindow(contentRect: contentRect,
                                        styleMask: styleMask,
                                        backing: .buffered,
                                        defer: true)
        window.isReleasedWhenClosed = false
        if let flavor {
            let delegate = TitleBarFlavorDelegate(flavor: flavor)
            delegates.append(delegate)
            window.delegate = delegate
        }
        windows.append(window)
        return window
    }

    private func frameView(of window: NSWindow) -> NSView? {
        return window.contentView?.superview
    }

    // The height AppKit's own NSThemeFrame gives a plain window of the same
    // size and style, which is what the default flavor defers to.
    private func systemTitlebarHeight() -> CGFloat? {
        let window = NSWindow(contentRect: contentRect,
                              styleMask: styleMask,
                              backing: .buffered,
                              defer: true)
        window.isReleasedWhenClosed = false
        windows.append(window)
        guard let frame = frameView(of: window) as? NSThemeFrame else {
            return nil
        }
        return frame._titlebarHeight()
    }

    // MARK: - The runtime name

    // iTermWindowImpl.m returns [iTermThemeFrame class] from
    // +frameViewClassForStyleMask:, so AppKit makes a frame view of the class
    // registered under that name and sends it -_titlebarHeight.
    func testCompactWindowFrameViewIsThemeFrameRegisteredByName() throws {
        let themeFrameClass = try XCTUnwrap(NSClassFromString("iTermThemeFrame") as? NSObject.Type)
        XCTAssertTrue(themeFrameClass.superclass() === NSClassFromString("NSThemeFrame"))
        let window = makeCompactWindow(flavor: .zeroPoints)
        let frame = try XCTUnwrap(frameView(of: window))
        XCTAssertTrue(type(of: frame) === themeFrameClass)
        let height = try XCTUnwrap(frame as? NSThemeFrame)._titlebarHeight()
        XCTAssertEqual(height, 0)
    }

    // MARK: - -_titlebarHeight

    func testOnePointFlavorGivesOnePoint() throws {
        let window = makeCompactWindow(flavor: .onePoint)
        let frame = try XCTUnwrap(frameView(of: window) as? iTermThemeFrame)
        XCTAssertEqual(frame._titlebarHeight(), 1)
    }

    func testZeroPointsFlavorGivesZero() throws {
        let window = makeCompactWindow(flavor: .zeroPoints)
        let frame = try XCTUnwrap(frameView(of: window) as? iTermThemeFrame)
        XCTAssertEqual(frame._titlebarHeight(), 0)
    }

    // NSThemeFrame implements -_titlebarHeight, so the default flavor gives
    // the superclass's answer.
    func testDefaultFlavorGivesSuperclassHeight() throws {
        let expected = try XCTUnwrap(systemTitlebarHeight())
        XCTAssertGreaterThan(expected, 1)
        // The selector is spelled with its type because NSTitledFrame also has a
        // class method, +_titlebarHeight:, that a bare #selector could name.
        let selector = #selector(NSThemeFrame._titlebarHeight as (NSThemeFrame) -> () -> CGFloat)
        XCTAssertEqual(NSStringFromSelector(selector), "_titlebarHeight")
        XCTAssertTrue(NSThemeFrame.instancesRespond(to: selector))
        let window = makeCompactWindow(flavor: .default)
        let frame = try XCTUnwrap(frameView(of: window) as? iTermThemeFrame)
        XCTAssertEqual(frame._titlebarHeight(), expected)
    }

    // A window with no delegate has no titlebar flavor. Messaging the nil
    // delegate gives zero, which is the default flavor.
    func testNoDelegateGivesSuperclassHeight() throws {
        let expected = try XCTUnwrap(systemTitlebarHeight())
        let window = makeCompactWindow(flavor: nil)
        let frame = try XCTUnwrap(frameView(of: window) as? iTermThemeFrame)
        XCTAssertEqual(frame._titlebarHeight(), expected)
    }

    // MARK: - -[NSWindow ptyWindow]

    func testPtyWindowOfTerminalWindowIsTheWindow() {
        let window = iTermWindow(contentRect: contentRect,
                                 styleMask: styleMask,
                                 backing: .buffered,
                                 defer: true)
        window.isReleasedWhenClosed = false
        windows.append(window)
        XCTAssertTrue(window.ptyWindow() === window)
    }

    func testPtyWindowOfTerminalPanelIsThePanel() {
        let panel = iTermPanel(contentRect: contentRect,
                               styleMask: styleMask,
                               backing: .buffered,
                               defer: true)
        panel.isReleasedWhenClosed = false
        windows.append(panel)
        XCTAssertTrue(panel.ptyWindow() === panel)
    }

    func testPtyWindowOfPlainWindowIsNil() {
        let window = NSWindow(contentRect: contentRect,
                              styleMask: styleMask,
                              backing: .buffered,
                              defer: true)
        window.isReleasedWhenClosed = false
        windows.append(window)
        XCTAssertNil(window.ptyWindow())
    }
}
