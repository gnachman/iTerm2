//
//  WindowCascade.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 12/11/26.
//

import AppKit

/// Computes frames for Window > Arrange Windows > Cascade Windows.
enum WindowCascade {
    /// How far down and right each window is from the one behind it when there's room. About the
    /// height of a title bar, so every window’s title is readable.
    static let preferredStep: CGFloat = 28

    /// Returns equally sized frames, ordered from back to front, that go down and right from the top
    /// left of `area` and stay inside it.
    ///
    /// Windows shrink from `desiredSize` to make room for the steps, but not to less than half of
    /// `area` or `minimumSize`. After that the steps get smaller instead, so that a corner of every
    /// window stays exposed. The exception is a minimum width or height that fills `area`, which
    /// leaves no room for steps in that direction.
    static func frames(count: Int,
                       desiredSize: NSSize,
                       minimumSize: NSSize,
                       area: NSRect) -> [NSRect] {
        let horizontal = layOut(count: count,
                                desired: desiredSize.width,
                                minimum: minimumSize.width,
                                available: area.width)
        let vertical = layOut(count: count,
                              desired: desiredSize.height,
                              minimum: minimumSize.height,
                              available: area.height)
        return (0..<count).map { i in
            NSRect(x: area.minX + floor(CGFloat(i) * horizontal.step),
                   y: area.maxY - floor(CGFloat(i) * vertical.step) - vertical.length,
                   width: horizontal.length,
                   height: vertical.length)
        }
    }

    private static func layOut(count: Int,
                               desired: CGFloat,
                               minimum: CGFloat,
                               available: CGFloat) -> (length: CGFloat, step: CGFloat) {
        // Lengths are rounded down below, which must not take them under the minimum.
        let minimum = ceil(minimum)
        let goal = min(available, max(desired, minimum))
        guard count > 1 else {
            return (floor(goal), 0)
        }
        let numberOfSteps = CGFloat(count - 1)
        let shortest = min(goal, max(minimum, floor(available / 2)))
        let step = min(preferredStep, (available - shortest) / numberOfSteps)
        // Rounding error in the step must not take the length below the shortest allowed.
        return (floor(max(shortest, min(goal, available - step * numberOfSteps))), step)
    }
}

extension iTermController {
    /// Whether there is more than one window that cascadeWindows() would arrange.
    @objc var canCascadeWindows: Bool {
        return windowsToCascade.count > 1
    }

    /// Cascades the windows on the current window’s screen. Windows on other screens are not
    /// touched. The stacking order is kept, so the frontmost window that can be cascaded (usually
    /// the current one) ends up at the bottom right. The others take its size, if there's room.
    @objc func cascadeWindows() {
        let terminals = windowsToCascade
        guard terminals.count > 1,
              let area = currentTerminal?.window?.screen?.visibleFrame,
              let frontWindow = terminals.last?.window else {
            DLog("Nothing to cascade")
            return
        }
        let minimumSizes = terminals.map { $0.minimumSizeForCascade }
        let frames = WindowCascade.frames(count: terminals.count,
                                          desiredSize: frontWindow.frame.size,
                                          minimumSize: NSSize(width: minimumSizes.map(\.width).max() ?? 0,
                                                              height: minimumSizes.map(\.height).max() ?? 0),
                                          area: area)
        for (terminal, frame) in zip(terminals, frames) {
            DLog("Cascade \(terminal) to \(frame)")
            terminal.window?.setFrame(frame, display: true)
        }
        moveBehindCascade(terminals.compactMap(\.window))
    }

    /// Windows that weren’t cascaded, such as maximized ones, would hide the cascade if they were in
    /// front of it. Each one that overlaps a cascaded window goes just behind the rearmost cascaded
    /// window it overlaps. Their order relative to each other is kept.
    private func moveBehindCascade(_ cascaded: [NSWindow]) {
        let others = Self.backToFront(terminals().filter { terminal in
            guard let window = terminal.window else {
                return false
            }
            return !cascaded.contains(window) &&
                window.isVisible &&
                window.isOnActiveSpace &&
                !terminal.isHotKeyWindow()
        })
        for terminal in others {
            guard let window = terminal.window,
                  let rearmost = cascaded.first(where: { $0.frame.intersects(window.frame) }) else {
                continue
            }
            DLog("Order \(terminal) behind \(rearmost)")
            window.order(.below, relativeTo: rearmost.windowNumber)
        }
    }

    /// Sorts terminals by their windows’ stacking order, rearmost first.
    private static func backToFront(_ terminals: [PseudoTerminal]) -> [PseudoTerminal] {
        // NSApp.orderedWindows leaves out panels, which accessory windows are. These go from front to
        // back. A window that isn't listed, such as a panel that is hidden because the app is
        // inactive, goes at the back.
        let windowNumbers = (NSWindow.windowNumbers(options: []) ?? []).map(\.intValue)
        return terminals.map { terminal in
            let depth = terminal.window.flatMap { windowNumbers.firstIndex(of: $0.windowNumber) }
            return (terminal: terminal, depth: depth ?? Int.max)
        }.sorted {
            $0.depth > $1.depth
        }.map(\.terminal)
    }

    /// Ordered from back to front.
    private var windowsToCascade: [PseudoTerminal] {
        guard let screen = currentTerminal?.window?.screen else {
            return []
        }
        return Self.backToFront(terminals().filter { $0.canCascade(on: screen) })
    }
}

private extension PseudoTerminal {
    /// The smallest window frame in which every tab’s panes fit.
    var minimumSizeForCascade: NSSize {
        var decoration = windowDecorationSize()
        if contentView.rightToolbeltIsVisible() {
            decoration.width += floor(contentView.toolbeltWidth)
        }
        let tabSizes = (tabs() ?? []).map { $0.minSize() }
        return NSSize(width: max(CGFloat(minWidth()), (tabSizes.map(\.width).max() ?? 0) + decoration.width),
                      height: (tabSizes.map(\.height).max() ?? 0) + decoration.height)
    }

    func canCascade(on screen: NSScreen) -> Bool {
        guard let window,
              window.isVisible,
              !window.isMiniaturized,
              window.isOnActiveSpace,
              window.screen == screen else {
            return false
        }
        if isHotKeyWindow() || anyFullScreen() || sizeLocked || locationLocked {
            return false
        }
        switch windowType() {
        case .WINDOW_TYPE_NORMAL,
             .WINDOW_TYPE_NO_TITLE_BAR,
             .WINDOW_TYPE_COMPACT,
             .WINDOW_TYPE_ACCESSORY:
            return true

        case .WINDOW_TYPE_CENTERED,
             .WINDOW_TYPE_COMPACT_CENTERED,
             .WINDOW_TYPE_CENTERED_NO_TITLE_BAR,
             .WINDOW_TYPE_MAXIMIZED,
             .WINDOW_TYPE_COMPACT_MAXIMIZED,
             .WINDOW_TYPE_TOP_PERCENTAGE,
             .WINDOW_TYPE_BOTTOM_PERCENTAGE,
             .WINDOW_TYPE_LEFT_PERCENTAGE,
             .WINDOW_TYPE_RIGHT_PERCENTAGE,
             .WINDOW_TYPE_BOTTOM_CELLS,
             .WINDOW_TYPE_TOP_CELLS,
             .WINDOW_TYPE_LEFT_CELLS,
             .WINDOW_TYPE_RIGHT_CELLS,
             .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN,
             .WINDOW_TYPE_LION_FULL_SCREEN:
            // -canonicalizeWindowFrame positions these based on the screen they're on, so they
            // wouldn't stay where the cascade put them.
            return false

        @unknown default:
            return false
        }
    }
}
