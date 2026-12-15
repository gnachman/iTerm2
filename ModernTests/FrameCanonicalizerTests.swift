//
//  FrameCanonicalizerTests.swift
//  ModernTests
//
//  With .preserve, edge-attached percentage windows keep the size they are given along the edge
//  they span and are only re-anchored. Live resize relies on this: windowDidEndLiveResize:
//  canonicalizes with .preserve and then derives the new percentage from the dragged size, so
//  reapplying the old percentage would make a drag unable to change it.
//
//  Fitting a window to its tabs uses .fitContent: a dimension given as a percentage of the screen
//  takes that size, and one given in cells keeps the size fitted to the tabs. Otherwise a font size
//  change left a 100% wide window narrower than the screen, or a 40% wide Left of Screen window
//  narrower than 40%. The fit path's size limit must not be tighter than the area canonicalization
//  may cover, or a dimension given in cells still shrinks (issue 13253; see WindowSizeLimitTests).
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
                              sizing: FrameCanonicalizerSizing) -> NSRect {
        let canonicalizer = FrameCanonicalizer(sizing: sizing,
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
                                  sizing: .preserve)
        XCTAssertEqual(result, NSRect(x: 268, y: 545, width: 1200, height: 544))
    }

    func testTopPercentagePreservingKeepsFullWidth() {
        let result = canonicalize(.WINDOW_TYPE_TOP_PERCENTAGE,
                                  frame: NSRect(x: 0, y: 545, width: 1736, height: 544),
                                  percentage: iTermPercentage(width: 100, height: -1),
                                  sizing: .preserve)
        XCTAssertEqual(result, NSRect(x: 0, y: 545, width: 1736, height: 544))
    }

    func testTopPercentageWithoutPreservingAppliesPercentageWidth() {
        let result = canonicalize(.WINDOW_TYPE_TOP_PERCENTAGE,
                                  frame: NSRect(x: 28, y: 545, width: 1680, height: 544),
                                  percentage: iTermPercentage(width: 50, height: 50),
                                  sizing: .reset)
        XCTAssertEqual(result, NSRect(x: 434, y: 544, width: 868, height: 545))
    }

    // MARK: - Bottom

    func testBottomPercentagePreservingKeepsDraggedWidthAndCenters() {
        let result = canonicalize(.WINDOW_TYPE_BOTTOM_PERCENTAGE,
                                  frame: NSRect(x: 100, y: 300, width: 1200, height: 544),
                                  percentage: iTermPercentage(width: 100, height: -1),
                                  sizing: .preserve)
        XCTAssertEqual(result, NSRect(x: 268, y: 0, width: 1200, height: 544))
    }

    // MARK: - Left and right

    func testLeftPercentagePreservingKeepsDraggedHeightAndCenters() {
        let result = canonicalize(.WINDOW_TYPE_LEFT_PERCENTAGE,
                                  frame: NSRect(x: 300, y: 300, width: 600, height: 889),
                                  percentage: iTermPercentage(width: -1, height: 100),
                                  sizing: .preserve)
        XCTAssertEqual(result, NSRect(x: 0, y: 100, width: 600, height: 889))
    }

    func testRightPercentagePreservingKeepsDraggedHeightAndCenters() {
        let result = canonicalize(.WINDOW_TYPE_RIGHT_PERCENTAGE,
                                  frame: NSRect(x: 300, y: 300, width: 600, height: 889),
                                  percentage: iTermPercentage(width: -1, height: 100),
                                  sizing: .preserve)
        XCTAssertEqual(result, NSRect(x: 1136, y: 100, width: 600, height: 889))
    }

    // MARK: - Fitting to content

    // After a font size change the tabs ask for a narrower window; a 100% window still spans.
    func testTopPercentageFittingContentAppliesPercentageWidth() {
        let result = canonicalize(.WINDOW_TYPE_TOP_PERCENTAGE,
                                  frame: NSRect(x: 222, y: 545, width: 1292, height: 600),
                                  percentage: iTermPercentage(width: 100, height: -1),
                                  sizing: .fitContent)
        XCTAssertEqual(result, NSRect(x: 0, y: 489, width: 1736, height: 600))
    }

    func testTopPercentageFittingContentAppliesPartialPercentageWidth() {
        let result = canonicalize(.WINDOW_TYPE_TOP_PERCENTAGE,
                                  frame: NSRect(x: 222, y: 545, width: 1292, height: 544),
                                  percentage: iTermPercentage(width: 50, height: -1),
                                  sizing: .fitContent)
        XCTAssertEqual(result, NSRect(x: 434, y: 545, width: 868, height: 544))
    }

    // A height given as a percentage keeps that percentage when the tabs ask for more or less.
    func testTopPercentageFittingContentAppliesPercentageHeight() {
        let result = canonicalize(.WINDOW_TYPE_TOP_PERCENTAGE,
                                  frame: NSRect(x: 0, y: 509, width: 1736, height: 580),
                                  percentage: iTermPercentage(width: 100, height: 50),
                                  sizing: .fitContent)
        XCTAssertEqual(result, NSRect(x: 0, y: 544, width: 1736, height: 545))
    }

    // A height given in cells still comes from the tabs, so a tab bar can add to it.
    func testTopPercentageFittingContentKeepsFittedCellsHeight() {
        let result = canonicalize(.WINDOW_TYPE_TOP_PERCENTAGE,
                                  frame: NSRect(x: 0, y: 509, width: 1736, height: 580),
                                  percentage: iTermPercentage(width: 100, height: -1),
                                  sizing: .fitContent)
        XCTAssertEqual(result, NSRect(x: 0, y: 509, width: 1736, height: 580))
    }

    // A drag sets the percentage when it ends, so keeping the dragged height must still work.
    func testTopPercentagePreservingKeepsDraggedPercentageHeight() {
        let result = canonicalize(.WINDOW_TYPE_TOP_PERCENTAGE,
                                  frame: NSRect(x: 0, y: 389, width: 1736, height: 700),
                                  percentage: iTermPercentage(width: 100, height: 50),
                                  sizing: .preserve)
        XCTAssertEqual(result, NSRect(x: 0, y: 389, width: 1736, height: 700))
    }

    func testBottomPercentageFittingContentAppliesPercentageWidth() {
        let result = canonicalize(.WINDOW_TYPE_BOTTOM_PERCENTAGE,
                                  frame: NSRect(x: 222, y: 300, width: 1292, height: 544),
                                  percentage: iTermPercentage(width: 100, height: -1),
                                  sizing: .fitContent)
        XCTAssertEqual(result, NSRect(x: 0, y: 0, width: 1736, height: 544))
    }

    func testBottomPercentageFittingContentAppliesPercentageHeight() {
        let result = canonicalize(.WINDOW_TYPE_BOTTOM_PERCENTAGE,
                                  frame: NSRect(x: 222, y: 300, width: 1292, height: 600),
                                  percentage: iTermPercentage(width: 100, height: 50),
                                  sizing: .fitContent)
        XCTAssertEqual(result, NSRect(x: 0, y: 0, width: 1736, height: 545))
    }

    func testLeftPercentageFittingContentAppliesPercentageWidth() {
        let result = canonicalize(.WINDOW_TYPE_LEFT_PERCENTAGE,
                                  frame: NSRect(x: 300, y: 300, width: 600, height: 700),
                                  percentage: iTermPercentage(width: 40, height: 100),
                                  sizing: .fitContent)
        XCTAssertEqual(result, NSRect(x: 0, y: 0, width: 694, height: 1089))
    }

    func testRightPercentageFittingContentAppliesPercentageWidth() {
        let result = canonicalize(.WINDOW_TYPE_RIGHT_PERCENTAGE,
                                  frame: NSRect(x: 300, y: 300, width: 600, height: 700),
                                  percentage: iTermPercentage(width: 40, height: 100),
                                  sizing: .fitContent)
        XCTAssertEqual(result, NSRect(x: 1042, y: 0, width: 694, height: 1089))
    }

    func testLeftPercentageFittingContentAppliesPercentageHeight() {
        let result = canonicalize(.WINDOW_TYPE_LEFT_PERCENTAGE,
                                  frame: NSRect(x: 300, y: 300, width: 600, height: 700),
                                  percentage: iTermPercentage(width: -1, height: 100),
                                  sizing: .fitContent)
        XCTAssertEqual(result, NSRect(x: 0, y: 0, width: 600, height: 1089))
    }

    func testRightPercentageFittingContentAppliesPercentageHeight() {
        let result = canonicalize(.WINDOW_TYPE_RIGHT_PERCENTAGE,
                                  frame: NSRect(x: 300, y: 300, width: 600, height: 700),
                                  percentage: iTermPercentage(width: -1, height: 100),
                                  sizing: .fitContent)
        XCTAssertEqual(result, NSRect(x: 1136, y: 0, width: 600, height: 1089))
    }

    // A window sized in cells has no percentage to apply, so it keeps the fitted width.
    func testTopCellsFittingContentKeepsFittedWidth() {
        let result = canonicalize(.WINDOW_TYPE_TOP_CELLS,
                                  frame: NSRect(x: 100, y: 300, width: 1292, height: 544),
                                  percentage: iTermPercentage(width: -1, height: -1),
                                  sizing: .fitContent)
        XCTAssertEqual(result, NSRect(x: 222, y: 545, width: 1292, height: 544))
    }

    // MARK: - Dimensions sized from a percentage

    func testEdgeWindowDimensionsSizeFromTheirPercentage() {
        let percentage = iTermPercentage(width: 40, height: -1)
        XCTAssertTrue(FrameCanonicalizer.sizesFromPercentage(.WINDOW_TYPE_BOTTOM_PERCENTAGE,
                                                             percentage: percentage,
                                                             vertical: false))
        XCTAssertFalse(FrameCanonicalizer.sizesFromPercentage(.WINDOW_TYPE_BOTTOM_PERCENTAGE,
                                                              percentage: percentage,
                                                              vertical: true))
        XCTAssertFalse(FrameCanonicalizer.sizesFromPercentage(.WINDOW_TYPE_BOTTOM_CELLS,
                                                              percentage: percentage,
                                                              vertical: false))
    }

    // MARK: - Snapping to the cell grid

    // Programmatic frame changes are snapped too. A percentage dimension must keep the size it was
    // given, or a 40% Right of Screen window ends up short of the screen's edge.
    func testPercentageDimensionsAreNotSnappedOutsideLiveResize() {
        let percentage = iTermPercentage(width: 40, height: 100)
        XCTAssertTrue(FrameCanonicalizer.exemptsFromSnapping(.WINDOW_TYPE_RIGHT_PERCENTAGE,
                                                             percentage: percentage,
                                                             liveResize: false,
                                                             vertical: false))
        XCTAssertTrue(FrameCanonicalizer.exemptsFromSnapping(.WINDOW_TYPE_RIGHT_PERCENTAGE,
                                                             percentage: percentage,
                                                             liveResize: false,
                                                             vertical: true))
    }

    // A drag still snaps; the percentage is recomputed from the snapped size when it ends.
    func testPercentageDimensionsAreSnappedDuringLiveResize() {
        let percentage = iTermPercentage(width: 40, height: 100)
        XCTAssertFalse(FrameCanonicalizer.exemptsFromSnapping(.WINDOW_TYPE_LEFT_PERCENTAGE,
                                                              percentage: percentage,
                                                              liveResize: true,
                                                              vertical: false))
    }

    func testCellsDimensionsAreSnapped() {
        XCTAssertFalse(FrameCanonicalizer.exemptsFromSnapping(.WINDOW_TYPE_LEFT_PERCENTAGE,
                                                              percentage: iTermPercentage(width: -1, height: 100),
                                                              liveResize: false,
                                                              vertical: false))
        XCTAssertFalse(FrameCanonicalizer.exemptsFromSnapping(.WINDOW_TYPE_TOP_CELLS,
                                                              percentage: iTermPercentage(width: 100, height: 100),
                                                              liveResize: false,
                                                              vertical: false))
        XCTAssertFalse(FrameCanonicalizer.exemptsFromSnapping(.WINDOW_TYPE_NORMAL,
                                                              percentage: iTermPercentage(width: 100, height: 100),
                                                              liveResize: false,
                                                              vertical: true))
    }
}
