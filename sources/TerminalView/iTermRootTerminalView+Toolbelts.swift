//
//  iTermRootTerminalView+Toolbelts.swift
//  iTerm2
//
//  The root view's share of the two toolbelts: creating them, deciding which
//  ones show, and laying out the left one.
//

import AppKit

private let leftToolbeltFractionUserDefaultsKey = "NoSyncLeftToolbeltFraction"
private let leftToolbeltFractionRange: ClosedRange<CGFloat> = 0.1...0.9

extension iTermRootTerminalView {
    @objc
    func makeToolbelts() -> iTermToolbelts {
        let savedFraction = iTermUserDefaults.userDefaults().object(forKey: leftToolbeltFractionUserDefaultsKey) as? NSNumber
        leftToolbeltFraction = savedFraction.map { CGFloat($0.doubleValue) } ?? 0.5

        let toolbeltDelegate = delegate as? iTermToolbeltViewDelegate
        let toolbelts = iTermToolbelts(rightFrame: hiddenRightToolbeltFrame(),
                                       leftFrame: hiddenLeftToolbeltFrame(),
                                       toolbeltDelegate: toolbeltDelegate)
        toolbelts.delegate = self

        let right = toolbelts.rightView!
        right.autoresizingMask = [.minXMargin, .height]
        addSubview(right)

        let left = toolbelts.leftView!
        left.autoresizingMask = [.maxXMargin, .maxYMargin]
        left.isHidden = true
        addSubview(left)

        // Wait until whoever is creating the window sets it to its proper size
        // before laying out the toolbelts. The hope is that the window
        // controller calls updateToolbeltProportionsIfNeeded during this spin
        // of the run loop, but if not it happens next time ’round.
        var proportions = (iTermToolbeltView.savedProportions() ?? [:])
        if let left = iTermToolbeltView.savedProportions(for: .left) {
            proportions["left"] = left
        }
        toolbelts.setDesiredProportions(proportions)
        return toolbelts
    }

    // A hidden toolbelt keeps a nonzero size so its tools never lay out at zero width.
    private func hiddenRightToolbeltFrame() -> NSRect {
        let width = CGFloat(iTermPreferences.float(forKey: kPreferenceKeyDefaultToolbeltWidth))
        return NSRect(x: bounds.maxX - width, y: bounds.minY, width: width, height: bounds.height)
    }

    private func hiddenLeftToolbeltFrame() -> NSRect {
        let current = toolbelts?.leftView.frame ?? .zero
        let width = current.width > 0 ? current.width : max(leftTabBarWidth, 150)
        let height = current.height > 0 ? current.height : max(bounds.height / 2, 100)
        return NSRect(x: 0, y: 0, width: width, height: height)
    }

    // MARK: - Visibility

    /// Whether this window could show a left toolbelt if a tool were moved
    /// there: tabs are on the left, and full screen doesn’t hide the tab bar.
    /// A lone tab doesn’t matter because left tools keep the tab bar visible.
    private var canHaveLeftToolbelt: Bool {
        if PSMTabPosition(rawValue: iTermPreferences.int(forKey: kPreferenceKeyTabPosition)) != .leftTab {
            return false
        }
        guard let delegate, delegate.anyFullScreen() || delegate.enteringLionFullscreen() else {
            return true
        }
        return iTermPreferences.bool(forKey: kPreferenceKeyShowFullscreenTabBar)
    }

    /// Shows or hides the controls that move tools. Runs at the start of every layout.
    @objc
    func updateWhetherToolsCanMove() {
        toolbelts?.canMoveTools = canHaveLeftToolbelt
    }

    /// Whether a left tab bar must stay visible even with one tab, because
    /// tools share its column.
    @objc
    func leftToolsKeepTabBarVisible() -> Bool {
        return ((shouldShowToolbelt || toolbeltWillOpen) &&
                toolbelts?.hasLeftTools == true &&
                PSMTabPosition(rawValue: iTermPreferences.int(forKey: kPreferenceKeyTabPosition)) == .leftTab)
    }

    /// Whether the right toolbelt is showing. It depends only on what the user
    /// chose, never on the tab bar or full screen, so layout can’t change it.
    @objc
    func rightToolbeltIsVisible() -> Bool {
        return shouldShowToolbelt && (toolbelts?.rightToolbeltHasContent ?? true)
    }

    /// Width the right toolbelt takes from the right edge of the window (0 when hidden).
    @objc
    func toolbeltWidthAtRightEdge() -> CGFloat {
        guard rightToolbeltIsVisible(), let right = toolbelts?.rightView else {
            return 0
        }
        return right.frame.width
    }

    // MARK: - Left toolbelt layout

    @objc(updateLeftToolbeltForWindow:)
    func updateLeftToolbelt(for window: NSWindow?) {
        guard let left = toolbelts?.leftView else {
            return
        }
        let inputs = layoutInputs(for: window)
        let visible = iTermLayoutCalculator.leftToolbeltIsVisible(with: inputs)
        left.isHidden = !visible
        if !visible {
            leftToolbeltDragHandle?.removeFromSuperview()
            leftToolbeltDragHandle = nil
            return
        }
        let frame = iTermLayoutCalculator.leftToolbeltFrame(with: inputs)
        DLog("Set left toolbelt frame to \(frame)")
        if left.frame != frame {
            left.frame = frame
            left.relayoutAllTools()
        }

        // A thin handle straddling the boundary between the tabs and the left toolbelt.
        let handleHeight: CGFloat = 6
        let handleFrame = NSRect(x: frame.minX,
                                 y: frame.maxY - handleHeight / 2,
                                 width: frame.width - 3,  // Leave room for the tab bar's width handle.
                                 height: handleHeight)
        let handle: iTermDragHandleView
        if let existing = leftToolbeltDragHandle {
            handle = existing
            handle.frame = handleFrame
        } else {
            handle = iTermDragHandleView(frame: handleFrame)
            handle.isVertical = true
            handle.delegate = (self as AnyObject) as? iTermDragHandleViewDelegate
            handle.autoresizingMask = [.maxXMargin, .maxYMargin]
            leftToolbeltDragHandle = handle
        }
        // Keep it above the tab bar and the toolbelt so it gets the mouse.
        addSubview(handle, positioned: .above, relativeTo: nil)
        window?.invalidateCursorRects(for: handle)
    }

    /// Positive delta means the mouse moved up, which makes the left toolbelt
    /// taller. Returns how far the divider actually moved.
    @objc(moveLeftToolbeltDividerBy:)
    func moveLeftToolbeltDivider(by delta: CGFloat) -> CGFloat {
        let columnHeight = iTermLayoutCalculator.leftColumnHeight(with: layoutInputs(for: delegate?.window()))
        if columnHeight <= 0 {
            return 0
        }
        let before = floor(columnHeight * leftToolbeltFraction)
        let proposed = (before + delta) / columnHeight
        leftToolbeltFraction = min(leftToolbeltFractionRange.upperBound,
                                   max(leftToolbeltFractionRange.lowerBound, proposed))
        layoutSubviews()
        let after = floor(columnHeight * leftToolbeltFraction)
        return after - before
    }

    @objc
    func leftToolbeltDividerDidFinishMoving() {
        iTermUserDefaults.userDefaults().set(Double(leftToolbeltFraction),
                                             forKey: leftToolbeltFractionUserDefaultsKey)
    }
}

// MARK: - iTermToolbeltsDelegate

extension iTermRootTerminalView: iTermToolbeltsDelegate {
    func toolbeltsDidChangeTools(_ toolbelts: iTermToolbelts, byUser: Bool, rightToolbeltChanged: Bool) {
        if byUser && shouldShowToolbelt {
            // Resize the window first so the terminal isn’t resized twice.
            delegate?.rootTerminalViewUserDidChangeTools(rightToolbeltChanged)
        }
        updateToolbelt(for: delegate?.window())
    }
}
