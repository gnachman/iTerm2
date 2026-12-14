//
//  FrameCanonicalizerTests.swift
//  ModernTests
//
//  With preserveSize, edge-attached percentage windows keep the size they are given along the edge
//  they span and are only re-anchored. Live resize relies on this: windowDidEndLiveResize:
//  canonicalizes with preserveSize and then derives the new percentage from the dragged size, so
//  reapplying the old percentage would make a drag unable to change it. Fitting a window to its
//  tabs also canonicalizes with preserveSize, which is why its size limit must not be tighter than
//  the area the canonicalizer spans (issue 13253; see WindowSizeLimitTests).
//

import XCTest
@testable import iTerm2SharedARC

@MainActor
final class FrameCanonicalizerTests: XCTestCase {
    // A floating hotkey window on the reporter's display in issue 13253 spans everything except the
    // menu bar, including the Dock.
    private let span = NSRect(x: 0, y: 0, width: 1736, height: 1089)

    private func canonicalize(_ windowType: iTermWindowType,
                              frame: NSRect,
                              percentage: iTermPercentage,
                              preserveSize: Bool) -> NSRect {
        let canonicalizer = FrameCanonicalizer(preserveSize: preserveSize,
                                               windowType: windowType,
                                               screenVisibleFrame: span,
                                               screenVisibleFrameIgnoringHiddenDock: span,
                                               initialFrame: frame,
                                               cellSize: NSSize(width: 8, height: 18),
                                               percentage: percentage,
                                               decorationSize: NSSize(width: 0, height: 0),
                                               windowSizeHelper: TerminalWindowSizeHelper(),
                                               screen: nil,
                                               window: nil)
        return canonicalizer.canonicalized()
    }

    // MARK: - Top

    func testTopPercentagePreservingKeepsDraggedWidthAndCenters() {
        let result = canonicalize(.WINDOW_TYPE_TOP_PERCENTAGE,
                                  frame: NSRect(x: 100, y: 300, width: 1200, height: 544),
                                  percentage: iTermPercentage(width: 100, height: -1),
                                  preserveSize: true)
        XCTAssertEqual(result, NSRect(x: 268, y: 545, width: 1200, height: 544))
    }

    func testTopPercentagePreservingKeepsFullWidth() {
        let result = canonicalize(.WINDOW_TYPE_TOP_PERCENTAGE,
                                  frame: NSRect(x: 0, y: 545, width: 1736, height: 544),
                                  percentage: iTermPercentage(width: 100, height: -1),
                                  preserveSize: true)
        XCTAssertEqual(result, NSRect(x: 0, y: 545, width: 1736, height: 544))
    }

    func testTopPercentageWithoutPreservingAppliesPercentageWidth() {
        let result = canonicalize(.WINDOW_TYPE_TOP_PERCENTAGE,
                                  frame: NSRect(x: 28, y: 545, width: 1680, height: 544),
                                  percentage: iTermPercentage(width: 50, height: 50),
                                  preserveSize: false)
        XCTAssertEqual(result, NSRect(x: 434, y: 544, width: 868, height: 545))
    }

    // MARK: - Bottom

    func testBottomPercentagePreservingKeepsDraggedWidthAndCenters() {
        let result = canonicalize(.WINDOW_TYPE_BOTTOM_PERCENTAGE,
                                  frame: NSRect(x: 100, y: 300, width: 1200, height: 544),
                                  percentage: iTermPercentage(width: 100, height: -1),
                                  preserveSize: true)
        XCTAssertEqual(result, NSRect(x: 268, y: 0, width: 1200, height: 544))
    }

    // MARK: - Left and right

    func testLeftPercentagePreservingKeepsDraggedHeightAndCenters() {
        let result = canonicalize(.WINDOW_TYPE_LEFT_PERCENTAGE,
                                  frame: NSRect(x: 300, y: 300, width: 600, height: 889),
                                  percentage: iTermPercentage(width: -1, height: 100),
                                  preserveSize: true)
        XCTAssertEqual(result, NSRect(x: 0, y: 100, width: 600, height: 889))
    }

    func testRightPercentagePreservingKeepsDraggedHeightAndCenters() {
        let result = canonicalize(.WINDOW_TYPE_RIGHT_PERCENTAGE,
                                  frame: NSRect(x: 300, y: 300, width: 600, height: 889),
                                  percentage: iTermPercentage(width: -1, height: 100),
                                  preserveSize: true)
        XCTAssertEqual(result, NSRect(x: 1136, y: 100, width: 600, height: 889))
    }
}
