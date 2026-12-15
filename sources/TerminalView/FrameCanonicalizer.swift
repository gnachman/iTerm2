//
//  FrameCanonicalizer.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 1/2/26.
//

import Foundation

// How canonicalization treats the size of the frame it is given.
@objc(iTermFrameCanonicalizerSizing)
enum FrameCanonicalizerSizing: Int {
    // Size the window from its profile: percentages, or rows and columns.
    case reset
    // Keep the given size and only re-anchor the window. Live resize relies on this to keep the
    // size the user dragged to, from which it derives a new percentage.
    case preserve
    // Keep the size fitted to the window's tabs, except that an edge-attached window's dimensions
    // given as a percentage of the screen take that size. Before January 2026 the edge the window
    // spans worked this way and the other dimension was always cells. Otherwise a refit that
    // changes the cell size, such as a font size change, leaves a 100% wide window narrower than
    // the screen (issue 13253's regression).
    case fitContent
}

@MainActor
@objc(iTermFrameCanonicalizer)
class FrameCanonicalizer: NSObject {
    private let sizing: FrameCanonicalizerSizing
    private var preserveSize: Bool { sizing != .reset }
    private let windowType: iTermWindowType
    private let screenVisibleFrame: NSRect
    private let screenVisibleFrameIgnoringHiddenDock: NSRect
    private let initialFrame: NSRect
    private let windowSizeHelper: TerminalWindowSizeHelper
    private let cellSize: NSSize
    private let percentage: iTermPercentage
    private let decorationSize: NSSize
    private let screen: NSScreen?
    private let window: NSWindow?

    @objc(initWithSizing:windowType:screenVisibleFrame:screenVisibleFrameIgnoringHiddenDock:initialFrame:cellSize:percentage:decorationSize:windowSizeHelper:screen:window:)
    init(sizing: FrameCanonicalizerSizing,
         windowType: iTermWindowType,
         screenVisibleFrame: NSRect,
         screenVisibleFrameIgnoringHiddenDock: NSRect,
         initialFrame: NSRect,
         cellSize: NSSize,
         percentage: iTermPercentage,
         decorationSize: NSSize,  // width must be iTermScrollbarWidth()
         windowSizeHelper: TerminalWindowSizeHelper,
         screen: NSScreen?,
         window: NSWindow?) {
        self.sizing = sizing
        self.windowType = windowType
        self.screenVisibleFrame = screenVisibleFrame
        self.screenVisibleFrameIgnoringHiddenDock = screenVisibleFrameIgnoringHiddenDock
        self.initialFrame = initialFrame
        self.cellSize = cellSize
        self.percentage = percentage
        self.decorationSize = decorationSize
        self.windowSizeHelper = windowSizeHelper
        self.screen = screen
        self.window = window

        super.init()
    }

    // Whether canonicalized() fits windows of this type to the screen. Must agree with the
    // canonicalizedNoOp() case below.
    nonisolated static func fitsToScreen(_ windowType: iTermWindowType) -> Bool {
        switch windowType {
        case .WINDOW_TYPE_NORMAL, .WINDOW_TYPE_NO_TITLE_BAR, .WINDOW_TYPE_COMPACT,
                .WINDOW_TYPE_LION_FULL_SCREEN, .WINDOW_TYPE_ACCESSORY:
            return false
        case .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN, .WINDOW_TYPE_CENTERED,
                .WINDOW_TYPE_COMPACT_CENTERED, .WINDOW_TYPE_CENTERED_NO_TITLE_BAR,
                .WINDOW_TYPE_TOP_PERCENTAGE, .WINDOW_TYPE_TOP_CELLS,
                .WINDOW_TYPE_BOTTOM_PERCENTAGE, .WINDOW_TYPE_BOTTOM_CELLS,
                .WINDOW_TYPE_LEFT_PERCENTAGE, .WINDOW_TYPE_LEFT_CELLS,
                .WINDOW_TYPE_RIGHT_PERCENTAGE, .WINDOW_TYPE_RIGHT_CELLS,
                .WINDOW_TYPE_MAXIMIZED, .WINDOW_TYPE_COMPACT_MAXIMIZED:
            return true
        @unknown default:
            it_fatalError()
        }
    }

    // Whether canonicalization sizes the window's width (or, if vertical, its height) as a
    // percentage of the screen, so that fitting the window to its tabs keeps that size.
    @objc(sizesFromPercentage:percentage:vertical:)
    nonisolated static func sizesFromPercentage(_ windowType: iTermWindowType,
                                                percentage: iTermPercentage,
                                                vertical: Bool) -> Bool {
        switch windowType {
        case .WINDOW_TYPE_TOP_PERCENTAGE, .WINDOW_TYPE_BOTTOM_PERCENTAGE,
                .WINDOW_TYPE_LEFT_PERCENTAGE, .WINDOW_TYPE_RIGHT_PERCENTAGE:
            return (vertical ? percentage.height : percentage.width) >= 0
        default:
            return false
        }
    }

    // windowWillResize:toSize: snaps the window's size to the cell grid, and AppKit calls it for
    // programmatic frame changes as well as drags. A dimension given as a percentage of the screen
    // must keep the size canonicalization gave it, or snapping leaves a Right of Screen window
    // short of the screen's edge. A drag still snaps: when it ends, the percentage is recomputed
    // from the snapped size.
    @objc(exemptsFromSnapping:percentage:liveResize:vertical:)
    nonisolated static func exemptsFromSnapping(_ windowType: iTermWindowType,
                                                percentage: iTermPercentage,
                                                liveResize: Bool,
                                                vertical: Bool) -> Bool {
        return !liveResize && sizesFromPercentage(windowType, percentage: percentage, vertical: vertical)
    }

    @objc
    func canonicalized() -> NSRect {
        switch windowType {
        case .WINDOW_TYPE_NORMAL, .WINDOW_TYPE_NO_TITLE_BAR, .WINDOW_TYPE_COMPACT,
                .WINDOW_TYPE_LION_FULL_SCREEN, .WINDOW_TYPE_ACCESSORY:
            return canonicalizedNoOp()
        case .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
            return canonicalizedTraditionalFullScreen()
        case .WINDOW_TYPE_CENTERED, .WINDOW_TYPE_COMPACT_CENTERED,
                .WINDOW_TYPE_CENTERED_NO_TITLE_BAR:
            return canonicalizedCentered()
        case .WINDOW_TYPE_TOP_PERCENTAGE:
            return canonicalizedTopPercentage()
        case .WINDOW_TYPE_TOP_CELLS:
            return canonicalizedTopCells()
        case .WINDOW_TYPE_BOTTOM_PERCENTAGE:
            return canonicalizeBottomPercentage()
        case .WINDOW_TYPE_BOTTOM_CELLS:
            return canonicalizedBottomCells()
        case .WINDOW_TYPE_LEFT_PERCENTAGE:
            return canonicalizedLeftPercentage()
        case .WINDOW_TYPE_LEFT_CELLS:
            return canonicalizedLeftCells()
        case .WINDOW_TYPE_RIGHT_PERCENTAGE:
            return canonicalizedRightPercentage()
        case .WINDOW_TYPE_RIGHT_CELLS:
            return canonicalizedRightCells()
        case .WINDOW_TYPE_MAXIMIZED, .WINDOW_TYPE_COMPACT_MAXIMIZED:
            return canonicalizedMaximized()

        @unknown default:
            it_fatalError()
        }
    }

    private var preferredSizeForEdgeAlignedWindow: NSSize {
        return NSSize(width: windowSizeHelper.width(screenVisibleSize: screenVisibleFrame.size,
                                                    charWidth: cellSize.width,
                                                    decorationWidth: decorationSize.width,
                                                    fallback: initialFrame.width),
                      height: windowSizeHelper.height(screenVisibleSize: screenVisibleFrame.size,
                                                      lineHeight: cellSize.height,
                                                      decorationHeight: decorationSize.height,
                                                      fallback: initialFrame.height))
    }

    private var percentageBasedSize: NSSize {
        let percentWidth = round(screenVisibleFrameIgnoringHiddenDock.size.width * percentage.width / 100)
        let percentHeight = round(screenVisibleFrameIgnoringHiddenDock.size.height * percentage.height / 100)
        let cellBasedSize = preferredSizeForEdgeAlignedWindow
        return NSSize(width: percentage.width < 0 ? cellBasedSize.width : percentWidth,
                      height: percentage.height < 0 ? cellBasedSize.height : percentHeight)
    }

    // A dimension given as a percentage of the screen takes that size; one given in cells keeps the
    // size fitted to the tabs.
    private func sizeFittedToContentApplyingPercentages(_ fittedSize: NSSize) -> NSSize {
        let percentageSize = percentageBasedSize
        return NSSize(width: percentage.width < 0 ? fittedSize.width : percentageSize.width,
                      height: percentage.height < 0 ? fittedSize.height : percentageSize.height)
    }

    private func horizontallyCenteredXOrigin(forWidth width: CGFloat) -> CGFloat {
        return screenVisibleFrameIgnoringHiddenDock.origin.x + (screenVisibleFrameIgnoringHiddenDock.size.width - width) / 2
    }

    private func topAlignedYOrigin(forHeight height: CGFloat) -> CGFloat {
        return screenVisibleFrame.origin.y + screenVisibleFrame.size.height - height
    }

    private func verticallyCenteredYOrigin(forHeight height: CGFloat) -> CGFloat {
        return screenVisibleFrameIgnoringHiddenDock.origin.y + (screenVisibleFrameIgnoringHiddenDock.size.height - height) / 2
    }

    private func canonicalizedCentered() -> NSRect {
        var frame = initialFrame
        DLog("Window type = CENTERED. \(windowSizeHelper)")
        if !preserveSize {
            // If the screen grew and the window was smaller than the desired number of rows, grow it.
            frame.size = preferredSizeForEdgeAlignedWindow
        } else if screenVisibleFrameIgnoringHiddenDock.width > 0 && screenVisibleFrameIgnoringHiddenDock.height > 0 {
            // A manually resized window may be larger than this screen (e.g., after moving to a
            // smaller display), so keep it from hanging off the edges.
            frame.size.width = min(frame.width, screenVisibleFrameIgnoringHiddenDock.width)
            frame.size.height = min(frame.height, screenVisibleFrameIgnoringHiddenDock.height)
        }
        frame = iTermRectCenteredHorizontallyWithinRect(frame, screenVisibleFrameIgnoringHiddenDock)
        frame = iTermRectCenteredVerticallyWithinRect(frame, screenVisibleFrameIgnoringHiddenDock)
        DLog("Canonical frame for centered window is \(frame)")
        return frame
    }

    private func canonicalizedTopPercentage() -> NSRect {
        DLog("Window type = TOP_PERCENTAGE. \(windowSizeHelper)")
        var frame = initialFrame
        if !preserveSize {
            // If the screen grew and the window was smaller than the desired number of rows, grow it.
            if percentage.height < 0 {
                frame.size.height = preferredSizeForEdgeAlignedWindow.height
            } else {
                frame.size.height = percentageBasedSize.height
            }
            frame.size.width = percentageBasedSize.width
        } else if sizing == .fitContent {
            frame.size = sizeFittedToContentApplyingPercentages(frame.size)
        }
        frame.origin.x = horizontallyCenteredXOrigin(forWidth: frame.width)
        frame.origin.y = topAlignedYOrigin(forHeight: frame.height)
        DLog("Canonical frame for top of screen window is \(frame)")
        return frame
    }

    private func canonicalizedTopCells() -> NSRect {
        DLog("Window type = TOP. \(windowSizeHelper)")
        var frame = initialFrame
        if !preserveSize {
            // If the screen grew and the window was smaller than the desired number of rows, grow it.
            frame.size.width = min(frame.width, screenVisibleFrameIgnoringHiddenDock.width)
            frame.size.height = preferredSizeForEdgeAlignedWindow.height
        }
        frame = iTermRectCenteredHorizontallyWithinRect(frame, screenVisibleFrameIgnoringHiddenDock)
        frame.origin.y = topAlignedYOrigin(forHeight: frame.height)
        DLog("Canonical frame for top of screen window is \(frame)")
        return frame
    }

    private func canonicalizeBottomPercentage() -> NSRect {
        DLog("Window type = BOTTOM_PERCENTAGE. \(windowSizeHelper)")
        var frame = initialFrame
        if !preserveSize {
            // If the screen grew and the window was smaller than the desired number of rows, grow it.
            if percentage.height < 0 {
                frame.size.height = preferredSizeForEdgeAlignedWindow.height
            } else {
                frame.size.height = percentageBasedSize.height
            }
            frame.size.width = percentageBasedSize.width
        } else if sizing == .fitContent {
            frame.size = sizeFittedToContentApplyingPercentages(frame.size)
        }
        frame.origin.x = horizontallyCenteredXOrigin(forWidth: frame.width)
        frame.origin.y = screenVisibleFrameIgnoringHiddenDock.origin.y

        if frame.size.width > 0 {
            return frame
        }
        return NSRect.zero
    }

    private func canonicalizedBottomCells() -> NSRect {
        DLog("Window type = BOTTOM. \(windowSizeHelper)")
        var frame = initialFrame
        if !preserveSize {
            // If the screen grew and the window was smaller than the desired number of rows, grow it.
            frame.size.height = preferredSizeForEdgeAlignedWindow.height
            frame.size.width = min(frame.width, screenVisibleFrameIgnoringHiddenDock.width)
        }
        frame = iTermRectCenteredHorizontallyWithinRect(frame, screenVisibleFrameIgnoringHiddenDock)
        frame.origin.y = screenVisibleFrameIgnoringHiddenDock.origin.y

        if frame.size.width > 0 {
            return frame
        }
        return NSRect.zero
    }

    private func canonicalizedLeftPercentage() -> NSRect {
        DLog("Window type = LEFT_PERCENTAGE \(windowSizeHelper)")
        var frame = initialFrame
        if !preserveSize {
            // If the screen grew and the window was smaller than the desired number of columns, grow it.
            if percentage.width < 0 {
                frame.size.width = preferredSizeForEdgeAlignedWindow.width
            } else {
                frame.size.width = percentageBasedSize.width
            }
            frame.size.height = percentageBasedSize.height
        } else if sizing == .fitContent {
            frame.size = sizeFittedToContentApplyingPercentages(frame.size)
        }
        frame.origin.y = verticallyCenteredYOrigin(forHeight: frame.height)
        frame.origin.x = screenVisibleFrameIgnoringHiddenDock.origin.x

        return frame
    }

    private func canonicalizedLeftCells() -> NSRect {
        DLog("Window type = LEFT. \(windowSizeHelper)")
        var frame = initialFrame
        if !preserveSize {
            // If the screen grew and the window was smaller than the desired number of columns, grow it.
            frame.size.width = preferredSizeForEdgeAlignedWindow.width
            frame.size.height = min(frame.height, screenVisibleFrameIgnoringHiddenDock.height)
        }
        frame = iTermRectCenteredVerticallyWithinRect(frame, screenVisibleFrameIgnoringHiddenDock)
        frame.origin.x = screenVisibleFrameIgnoringHiddenDock.origin.x

        return frame
    }

    private func canonicalizedRightPercentage() -> NSRect {
        DLog("Window type = RIGHT_PERCENTAGE. \(windowSizeHelper)")
        var frame = initialFrame
        if !preserveSize {
            // If the screen grew and the window was smaller than the desired number of columns, grow it.
            if percentage.width < 0 {
                frame.size.width = preferredSizeForEdgeAlignedWindow.width
            } else {
                frame.size.width = percentageBasedSize.width
            }
            frame.size.height = percentageBasedSize.height
        } else if sizing == .fitContent {
            frame.size = sizeFittedToContentApplyingPercentages(frame.size)
        }
        frame.origin.y = verticallyCenteredYOrigin(forHeight: frame.height)
        frame.origin.x = screenVisibleFrameIgnoringHiddenDock.maxX - frame.width

        return frame
    }

    private func canonicalizedRightCells() -> NSRect {
        DLog("Window type = RIGHT \(windowSizeHelper)")
        var frame = initialFrame

        if !preserveSize {
            // If the screen grew and the window was smaller than the desired number of columns, grow it.
            frame.size.width = preferredSizeForEdgeAlignedWindow.width
            frame.size.height = min(frame.height, screenVisibleFrameIgnoringHiddenDock.height)
        }
        frame = iTermRectCenteredVerticallyWithinRect(frame, screenVisibleFrameIgnoringHiddenDock)
        frame.origin.x = screenVisibleFrameIgnoringHiddenDock.maxX - frame.width

        return frame
    }

    private func canonicalizedMaximized() -> NSRect {
        DLog("Window type = MAXIMIZED or COMPACT_MAXIMIZED")
        return screen?.visibleFrameIgnoringHiddenDock() ?? NSRect.zero
    }

    private func canonicalizedNoOp() -> NSRect {
        DLog("Window type = NORMAL, NO_TITLE_BAR, WINDOW_TYPE_COMPACT, WINDOW_TYPE_ACCESSORY, or LION_FULL_SCREEN")
        return initialFrame
    }

    private func canonicalizedTraditionalFullScreen() -> NSRect {
        DLog("Window type = FULL SCREEN")
        if let screen, screen.frame.size.width > 0 {
            return windowSizeHelper.traditionalFullScreenFrame(forScreen: screen, forWindow: window)
        }
        return NSRect.zero
    }
}
