//
//  WindowSizeLimitTests.swift
//  ModernTests
//
//  Issue 13253. Fitting a window to its tabs clamped it to the union of every screen's
//  visibleFrame, which leaves out the Dock. A floating hotkey window is allowed to cover the Dock,
//  so a full-width Top of Screen hotkey window on a display with the Dock on the side shrank by the
//  Dock's width after closing a tab. These tests cover how the limit is computed from the frames
//  PseudoTerminal supplies; they don't exercise PseudoTerminal itself.
//

import XCTest
@testable import iTerm2SharedARC

final class WindowSizeLimitTests: XCTestCase {
    // The reporter's display: 1736x1133 with a 56pt Dock on the right and a 44pt menu bar.
    private let reporterVisibleFrame = NSRect(x: 0, y: 0, width: 1680, height: 1088)
    private let reporterFrameExceptMenuBar = NSRect(x: 0, y: 0, width: 1736, height: 1089)

    // An auto-hidden Dock on the right still takes a 4pt strip out of visibleFrame.
    private let hiddenDockVisibleFrame = NSRect(x: 0, y: 0, width: 1732, height: 1088)
    private let hiddenDockIgnoringHiddenDock = NSRect(x: 0, y: 0, width: 1736, height: 1088)

    func testFloatingHotkeyWindowMayCoverTheDock() {
        // A floating window gets frameExceptMenuBar from both visibleFrameForScreen: and
        // screenFrameForEdgeSpanningWindows:.
        let size = WindowSizeLimit.maximumSize(windowType: .WINDOW_TYPE_TOP_PERCENTAGE,
                                               allScreensVisibleFrame: reporterVisibleFrame,
                                               ownScreenUsableFrames: [reporterFrameExceptMenuBar,
                                                                       reporterFrameExceptMenuBar])
        XCTAssertEqual(size, NSSize(width: 1736, height: 1089))
    }

    // A non-floating edge window spans the hidden-Dock strip, so its limit must include it too.
    func testEdgeWindowMayCoverHiddenDockStrip() {
        let size = WindowSizeLimit.maximumSize(windowType: .WINDOW_TYPE_TOP_PERCENTAGE,
                                               allScreensVisibleFrame: hiddenDockVisibleFrame,
                                               ownScreenUsableFrames: [hiddenDockVisibleFrame,
                                                                       hiddenDockIgnoringHiddenDock])
        XCTAssertEqual(size, NSSize(width: 1736, height: 1088))
    }

    // The canonicalizer leaves a normal window's frame alone, so its limit stays what it always was.
    func testNormalWindowIsLimitedToVisibleFrames() {
        let size = WindowSizeLimit.maximumSize(windowType: .WINDOW_TYPE_NORMAL,
                                               allScreensVisibleFrame: hiddenDockVisibleFrame,
                                               ownScreenUsableFrames: [hiddenDockVisibleFrame,
                                                                       hiddenDockIgnoringHiddenDock])
        XCTAssertEqual(size, NSSize(width: 1732, height: 1088))
    }

    // Bug 201: a window may be as wide as all displays together, not just its own.
    func testWindowMaySpanSeveralDisplays() {
        let left = NSRect(x: 0, y: 0, width: 1680, height: 1088)
        let right = NSRect(x: 1680, y: 0, width: 1920, height: 1080)
        let size = WindowSizeLimit.maximumSize(windowType: .WINDOW_TYPE_TOP_PERCENTAGE,
                                               allScreensVisibleFrame: left.union(right),
                                               ownScreenUsableFrames: [left, left])
        XCTAssertEqual(size, NSSize(width: 3600, height: 1088))
    }

    // A window with no screen contributes nothing rather than pulling the origin to (0, 0).
    func testEmptyOwnScreenFrameIsIgnored() {
        let offset = NSRect(x: 2000, y: 500, width: 1680, height: 1088)
        let size = WindowSizeLimit.maximumSize(windowType: .WINDOW_TYPE_TOP_PERCENTAGE,
                                               allScreensVisibleFrame: offset,
                                               ownScreenUsableFrames: [.zero])
        XCTAssertEqual(size, NSSize(width: 1680, height: 1088))
    }

    // With no monitors attached everything is empty, and callers rely on a zero size to give up.
    func testNoScreensGivesZeroSize() {
        let size = WindowSizeLimit.maximumSize(windowType: .WINDOW_TYPE_TOP_PERCENTAGE,
                                               allScreensVisibleFrame: .zero,
                                               ownScreenUsableFrames: [.zero, .zero])
        XCTAssertEqual(size, .zero)
    }

    // A floating Left of Screen window that spans the full height it is allowed, Dock included,
    // keeps that height.
    func testConstrainingKeepsFrameThatFitsTheArea() {
        let area = NSRect(x: 0, y: 0, width: 1736, height: 1089)
        let frame = NSRect(x: 0, y: 0, width: 694, height: 1089)
        XCTAssertEqual(WindowSizeLimit.constrainedFrame(frame, toArea: area), frame)
    }

    func testConstrainingMovesTopEdgeDownIntoTheArea() {
        let area = NSRect(x: 0, y: 0, width: 1736, height: 1089)
        let frame = NSRect(x: 100, y: 600, width: 500, height: 600)
        XCTAssertEqual(WindowSizeLimit.constrainedFrame(frame, toArea: area),
                       NSRect(x: 100, y: 489, width: 500, height: 600))
    }

    func testConstrainingShortensFrameTallerThanTheArea() {
        let area = NSRect(x: 0, y: 0, width: 1736, height: 1089)
        let frame = NSRect(x: 100, y: -50, width: 500, height: 1200)
        XCTAssertEqual(WindowSizeLimit.constrainedFrame(frame, toArea: area),
                       NSRect(x: 100, y: 0, width: 500, height: 1089))
    }

    // Only the top edge is kept in the area: a frame may hang off the bottom or sides.
    func testConstrainingLeavesOtherEdgesAlone() {
        let area = NSRect(x: 0, y: 0, width: 1736, height: 1089)
        let frame = NSRect(x: -200, y: -300, width: 500, height: 600)
        XCTAssertEqual(WindowSizeLimit.constrainedFrame(frame, toArea: area), frame)
    }

    // A display whose bottom edge is not at y=0, such as one above the main display.
    func testConstrainingUsesTheAreasOrigin() {
        let area = NSRect(x: 0, y: 1133, width: 1736, height: 1089)
        let frame = NSRect(x: 0, y: 1500, width: 694, height: 1000)
        XCTAssertEqual(WindowSizeLimit.constrainedFrame(frame, toArea: area),
                       NSRect(x: 0, y: 1222, width: 694, height: 1000))
        let tall = NSRect(x: 0, y: 1100, width: 694, height: 1200)
        XCTAssertEqual(WindowSizeLimit.constrainedFrame(tall, toArea: area),
                       NSRect(x: 0, y: 1133, width: 694, height: 1089))
    }

    // A frame entirely above the area, as one laid out for a taller display might be, is brought
    // down into it rather than left to AppKit, which would trim it to the area above the Dock.
    func testConstrainingBringsDownFrameAboveTheArea() {
        let area = NSRect(x: 0, y: 0, width: 1736, height: 1089)
        let frame = NSRect(x: 0, y: 1200, width: 694, height: 1089)
        XCTAssertEqual(WindowSizeLimit.constrainedFrame(frame, toArea: area),
                       NSRect(x: 0, y: 0, width: 694, height: 1089))
    }

    // A frame beside the area, as after its display goes away, is left to AppKit, which can bring
    // it back onto a display.
    func testConstrainingLeavesFrameBesideTheAreaToAppKit() {
        let area = NSRect(x: 0, y: 0, width: 1736, height: 1089)
        let frame = NSRect(x: 1800, y: 100, width: 500, height: 600)
        XCTAssertNil(WindowSizeLimit.constrainedFrame(frame, toArea: area))
    }

    func testConstrainingToEmptyAreaIsLeftToAppKit() {
        let frame = NSRect(x: 100, y: 600, width: 500, height: 600)
        XCTAssertNil(WindowSizeLimit.constrainedFrame(frame, toArea: .zero))
    }
}
