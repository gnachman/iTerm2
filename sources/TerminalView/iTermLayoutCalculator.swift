//
//  iTermLayoutCalculator.swift
//  iTerm2
//
//  Created by George Nachman on 2/25/26.
//
//  IMPORTANT: Tab bar overlap handling has two mutually exclusive mechanisms:
//
//  1. shouldLeaveEmptyAreaAtTop (decoration heights approach):
//     - Used during transitional states when tab bar is on loan but not yet an accessory
//     - Adds tab bar height to decorationHeightTop
//     - Applied in calculateLayout(withHiddenTabBarInputs:)
//
//  2. tabViewFrame(byShrinkingForFullScreenTabBar:with:) (frame shrinking approach):
//     - Used when tab bar IS a titlebar accessory that overlaps content
//     - Shrinks the frame directly by tab bar height
//     - Called after decoration calculation
//
//  These mechanisms are mutually exclusive to avoid double-deduction.
//  When shouldLeaveEmptyAreaAtTop is true, frame shrinking is skipped.
//

import Foundation

/// Pure layout calculator with no AppKit dependencies: it takes layout
/// inputs (dimensions and flags) and returns frame rects. All layout logic
/// is encapsulated here for easy unit testing.
@objc(iTermLayoutCalculator)
class iTermLayoutCalculator: NSObject {

    // MARK: - Main Entry Point

    /// Calculate layout frames given input parameters.
    /// This is a pure function with no side effects.
    @objc(calculateLayoutWithInputs:)
    class func calculateLayout(with inputs: iTermLayoutInputs) -> iTermLayoutOutputs {
        if !inputs.tabBarVisible.boolValue {
            return calculateLayout(withHiddenTabBarInputs: inputs)
        }

        switch inputs.tabPosition {
        case kLayoutTabPositionTop:
            return calculateLayout(withVisibleTopTabBarInputs: inputs)
        case kLayoutTabPositionBottom:
            return calculateLayout(withVisibleBottomTabBarInputs: inputs)
        case kLayoutTabPositionLeft:
            return calculateLayout(withVisibleLeftTabBarInputs: inputs)
        case kLayoutTabPositionRight:
            return calculateLayout(withVisibleRightTabBarInputs: inputs)
        default:
            return calculateLayout(withVisibleTopTabBarInputs: inputs)
        }
    }

    // MARK: - Hidden Tab Bar Layout

    /// Calculate layout for hidden tab bar case.
    @objc(calculateLayoutWithHiddenTabBarInputs:)
    class func calculateLayout(withHiddenTabBarInputs inputs: iTermLayoutInputs) -> iTermLayoutOutputs {
        var outputs = iTermLayoutOutputs()

        // Calculate decoration heights
        outputs.decorationHeightBottom = 0
        outputs.decorationHeightTop = inputs.notchInset

        if inputs.divisionViewVisible.boolValue {
            outputs.decorationHeightTop += inputs.divisionViewHeight
        }

        // Handle transitional state: tab bar on loan but not yet positioned as accessory
        if inputs.shouldLeaveEmptyAreaAtTop.boolValue {
            outputs.decorationHeightTop += inputs.tabBarHeight
        } else if inputs.drawWindowTitleInPlaceOfTabBar.boolValue {
            // Compact window with hidden tab bar: leave space for fake title bar
            outputs.decorationHeightTop += inputs.windowTitleInPlaceOfTabBarHeight
        }

        // Calculate tabview width (excluding toolbelt)
        var tabViewWidth = inputs.contentViewWidth
        if inputs.shouldShowToolbelt.boolValue {
            tabViewWidth -= inputs.toolbeltWidth
        }

        // Initial tab view frame
        var tabViewFrame = CGRect(
            x: 0,
            y: outputs.decorationHeightBottom,
            width: tabViewWidth,
            height: inputs.contentViewHeight - outputs.decorationHeightTop - outputs.decorationHeightBottom
        )

        // Apply fullscreen tab bar shrinking if needed
        tabViewFrame = self.tabViewFrame(byShrinkingForFullScreenTabBar: tabViewFrame, with: inputs)

        // Layout status bar and adjust decoration heights
        layoutStatusBar(inputs: inputs,
                        decorationTop: &outputs.decorationHeightTop,
                        decorationBottom: &outputs.decorationHeightBottom,
                        statusBarFrame: &outputs.statusBarFrame,
                        tabViewFrame: tabViewFrame)

        // Recalculate tab view frame with status bar adjustments
        outputs.tabViewFrame = CGRect(
            x: 0,
            y: outputs.decorationHeightBottom,
            width: tabViewWidth,
            height: inputs.contentViewHeight - outputs.decorationHeightTop - outputs.decorationHeightBottom
        )

        // Apply fullscreen tab bar shrinking again after status bar adjustment
        outputs.tabViewFrame = self.tabViewFrame(byShrinkingForFullScreenTabBar: outputs.tabViewFrame,
                                                 with: inputs)

        // Tab bar frame is zero when hidden
        outputs.tabBarFrame = .zero

        // Calculate toolbelt frame
        outputs.toolbeltFrame = toolbeltFrame(with: inputs)

        return outputs
    }

    // MARK: - Visible Top Tab Bar Layout

    /// Calculate layout for visible top tab bar.
    @objc(calculateLayoutWithVisibleTopTabBarInputs:)
    class func calculateLayout(withVisibleTopTabBarInputs inputs: iTermLayoutInputs) -> iTermLayoutOutputs {
        var outputs = iTermLayoutOutputs()

        outputs.decorationHeightBottom = 0
        outputs.decorationHeightTop = inputs.notchInset

        // Add tab bar height if not on loan and not flashing
        if !inputs.tabBarOnLoan.boolValue && !inputs.tabBarFlashing.boolValue {
            outputs.decorationHeightTop += inputs.tabBarHeight
        }

        if inputs.divisionViewVisible.boolValue {
            outputs.decorationHeightTop += inputs.divisionViewHeight
        }

        // Calculate tabview width
        var tabViewWidth = inputs.contentViewWidth
        if inputs.shouldShowToolbelt.boolValue {
            tabViewWidth -= inputs.toolbeltWidth
        }

        let frame = CGRect(
            x: 0,
            y: outputs.decorationHeightBottom,
            width: tabViewWidth,
            height: inputs.contentViewHeight - outputs.decorationHeightBottom - outputs.decorationHeightTop
        )

        // Layout status bar
        var tempTop = outputs.decorationHeightTop
        var tempBottom = outputs.decorationHeightBottom
        layoutStatusBar(inputs: inputs,
                        decorationTop: &tempTop,
                        decorationBottom: &tempBottom,
                        statusBarFrame: &outputs.statusBarFrame,
                        tabViewFrame: frame)

        // Calculate final tab view frame
        outputs.tabViewFrame = CGRect(
            x: 0,
            y: tempBottom,
            width: tabViewWidth,
            height: inputs.contentViewHeight - tempBottom - tempTop
        )

        outputs.tabViewFrame = tabViewFrame(byShrinkingForFullScreenTabBar: outputs.tabViewFrame,
                                            with: inputs)

        outputs.decorationHeightTop = tempTop
        outputs.decorationHeightBottom = tempBottom

        // Tab bar frame at top
        var tabBarOffset: CGFloat = 0
        if !inputs.tabBarOnLoan.boolValue && inputs.tabBarFlashing.boolValue {
            tabBarOffset = inputs.tabBarHeight
        }
        outputs.tabBarFrame = CGRect(
            x: outputs.tabViewFrame.minX,
            y: frame.maxY - tabBarOffset,
            width: outputs.tabViewFrame.width,
            height: inputs.tabBarHeight
        )

        outputs.toolbeltFrame = toolbeltFrame(with: inputs)

        return outputs
    }

    // MARK: - Visible Bottom Tab Bar Layout

    /// Calculate layout for visible bottom tab bar.
    @objc(calculateLayoutWithVisibleBottomTabBarInputs:)
    class func calculateLayout(withVisibleBottomTabBarInputs inputs: iTermLayoutInputs) -> iTermLayoutOutputs {
        var outputs = iTermLayoutOutputs()

        // Tab bar at bottom
        outputs.tabBarFrame = CGRect(
            x: 0,
            y: 0,
            width: inputs.contentViewWidth - (inputs.shouldShowToolbelt.boolValue ? inputs.toolbeltWidth : 0),
            height: inputs.tabBarHeight
        )

        outputs.decorationHeightTop = inputs.notchInset
        outputs.decorationHeightBottom = 0

        if inputs.divisionViewVisible.boolValue {
            outputs.decorationHeightTop += inputs.divisionViewHeight
        }

        if !inputs.tabBarFlashing.boolValue {
            outputs.decorationHeightBottom += inputs.tabBarHeight
        }

        let frame = CGRect(
            x: outputs.tabBarFrame.minX,
            y: outputs.decorationHeightBottom,
            width: outputs.tabBarFrame.width,
            height: inputs.contentViewHeight - outputs.decorationHeightTop - outputs.decorationHeightBottom
        )

        // Layout status bar
        layoutStatusBar(inputs: inputs,
                        decorationTop: &outputs.decorationHeightTop,
                        decorationBottom: &outputs.decorationHeightBottom,
                        statusBarFrame: &outputs.statusBarFrame,
                        tabViewFrame: frame)

        outputs.tabViewFrame = CGRect(
            x: outputs.tabBarFrame.minX,
            y: outputs.decorationHeightBottom,
            width: outputs.tabBarFrame.width,
            height: inputs.contentViewHeight - outputs.decorationHeightTop - outputs.decorationHeightBottom
        )

        outputs.tabViewFrame = tabViewFrame(byShrinkingForFullScreenTabBar: outputs.tabViewFrame,
                                            with: inputs)

        outputs.toolbeltFrame = toolbeltFrame(with: inputs)

        return outputs
    }

    // MARK: - Visible Left Tab Bar Layout

    /// Calculate layout for visible left tab bar.
    @objc(calculateLayoutWithVisibleLeftTabBarInputs:)
    class func calculateLayout(withVisibleLeftTabBarInputs inputs: iTermLayoutInputs) -> iTermLayoutOutputs {
        var outputs = iTermLayoutOutputs()

        outputs.decorationHeightTop = inputs.notchInset
        outputs.decorationHeightBottom = 0

        if inputs.divisionViewVisible.boolValue {
            outputs.decorationHeightTop += inputs.divisionViewHeight
        }

        // Tab bar on left side
        outputs.tabBarFrame = CGRect(
            x: 0,
            y: outputs.decorationHeightBottom,
            width: inputs.leftTabBarWidth,
            height: inputs.contentViewHeight - outputs.decorationHeightBottom - outputs.decorationHeightTop
        )

        if leftToolbeltIsVisible(with: inputs) {
            // The left toolbelt takes the bottom of the left column; the tab bar keeps the rest.
            let toolbeltHeight = leftToolbeltFrame(with: inputs).height
            outputs.tabBarFrame.origin.y += toolbeltHeight
            outputs.tabBarFrame.size.height -= toolbeltHeight
        }

        var widthAdjustment: CGFloat = 0
        var xOffset: CGFloat = 0
        if inputs.tabBarFlashing.boolValue {
            xOffset = -outputs.tabBarFrame.maxX
            widthAdjustment -= outputs.tabBarFrame.width
        }
        if inputs.shouldShowToolbelt.boolValue {
            widthAdjustment += inputs.toolbeltWidth
        }

        let frame = CGRect(
            x: outputs.tabBarFrame.maxX + xOffset,
            y: outputs.decorationHeightBottom,
            width: inputs.contentViewWidth - outputs.tabBarFrame.width - widthAdjustment,
            height: inputs.contentViewHeight - outputs.decorationHeightBottom - outputs.decorationHeightTop
        )

        // Layout status bar
        layoutStatusBar(inputs: inputs,
                        decorationTop: &outputs.decorationHeightTop,
                        decorationBottom: &outputs.decorationHeightBottom,
                        statusBarFrame: &outputs.statusBarFrame,
                        tabViewFrame: frame)

        outputs.tabViewFrame = CGRect(
            x: outputs.tabBarFrame.maxX + xOffset,
            y: outputs.decorationHeightBottom,
            width: inputs.contentViewWidth - outputs.tabBarFrame.width - widthAdjustment,
            height: inputs.contentViewHeight - outputs.decorationHeightBottom - outputs.decorationHeightTop
        )

        outputs.tabViewFrame = tabViewFrame(byShrinkingForFullScreenTabBar: outputs.tabViewFrame,
                                            with: inputs)

        outputs.toolbeltFrame = toolbeltFrame(with: inputs)

        return outputs
    }

    // MARK: - Visible Right Tab Bar Layout

    /// Calculate layout for visible right tab bar.
    @objc(calculateLayoutWithVisibleRightTabBarInputs:)
    class func calculateLayout(withVisibleRightTabBarInputs inputs: iTermLayoutInputs) -> iTermLayoutOutputs {
        var outputs = iTermLayoutOutputs()

        outputs.decorationHeightTop = inputs.notchInset
        outputs.decorationHeightBottom = 0

        if inputs.divisionViewVisible.boolValue {
            outputs.decorationHeightTop += inputs.divisionViewHeight
        }

        let toolbeltWidth = inputs.shouldShowToolbelt.boolValue ? inputs.toolbeltWidth : 0
        let tabBarMaxX = inputs.contentViewWidth - toolbeltWidth

        outputs.tabBarFrame = CGRect(
            x: tabBarMaxX - inputs.leftTabBarWidth,
            y: outputs.decorationHeightBottom,
            width: inputs.leftTabBarWidth,
            height: inputs.contentViewHeight - outputs.decorationHeightBottom - outputs.decorationHeightTop
        )

        var widthAdjustment: CGFloat = 0
        let tabViewWidthAdjustment = outputs.tabBarFrame.width
        if inputs.tabBarFlashing.boolValue {
            widthAdjustment -= outputs.tabBarFrame.width
        }
        if inputs.shouldShowToolbelt.boolValue {
            widthAdjustment += inputs.toolbeltWidth
        }

        let frame = CGRect(
            x: 0,
            y: outputs.decorationHeightBottom,
            width: inputs.contentViewWidth - tabViewWidthAdjustment - widthAdjustment,
            height: inputs.contentViewHeight - outputs.decorationHeightBottom - outputs.decorationHeightTop
        )

        layoutStatusBar(inputs: inputs,
                        decorationTop: &outputs.decorationHeightTop,
                        decorationBottom: &outputs.decorationHeightBottom,
                        statusBarFrame: &outputs.statusBarFrame,
                        tabViewFrame: frame)

        outputs.tabViewFrame = CGRect(
            x: 0,
            y: outputs.decorationHeightBottom,
            width: inputs.contentViewWidth - tabViewWidthAdjustment - widthAdjustment,
            height: inputs.contentViewHeight - outputs.decorationHeightBottom - outputs.decorationHeightTop
        )

        outputs.tabViewFrame = tabViewFrame(byShrinkingForFullScreenTabBar: outputs.tabViewFrame,
                                            with: inputs)

        outputs.toolbeltFrame = toolbeltFrame(with: inputs)

        return outputs
    }

    // MARK: - Tab View Frame Shrinking

    /// Calculate the tab view frame, optionally shrinking for fullscreen tab bar.
    /// This handles the case when the tab bar is a titlebar accessory that overlaps content.
    @objc(tabViewFrameByShrinkingForFullScreenTabBar:withInputs:)
    class func tabViewFrame(byShrinkingForFullScreenTabBar frame: CGRect,
                            with inputs: iTermLayoutInputs) -> CGRect {
        // Check if tab bar accessory overlaps content
        if !inputs.tabBarAccessoryOverlapsContent.boolValue {
            return frame
        }

        // Tab bar must be visible (even when on loan) for shrinking to apply.
        // This handles the case when tab bar shouldn't be visible (e.g., single tab
        // with hide-single-tab enabled) but is still on loan during a transition.
        if !inputs.tabBarShouldBeAccessory.boolValue {
            return frame
        }

        // Must be in fullscreen or entering fullscreen
        if !inputs.enteringFullscreen.boolValue && !inputs.inFullscreen.boolValue {
            return frame
        }

        // Only applies to top tab bar
        if inputs.tabPosition != kLayoutTabPositionTop {
            return frame
        }

        // Flashing tab bar overlaps content
        if inputs.tabBarFlashing.boolValue {
            return frame
        }

        // If tab bar is not on loan and not flashing, it was already accounted for
        if !inputs.tabBarOnLoan.boolValue && !inputs.tabBarFlashing.boolValue {
            return frame
        }

        // IMPORTANT: If shouldLeaveEmptyAreaAtTop is true, the shrinking was already
        // applied via decorationHeightTop in the layout calculation. Don't double-apply.
        // This ensures the two mechanisms are mutually exclusive.
        if inputs.shouldLeaveEmptyAreaAtTop.boolValue {
            return frame
        }

        var tabViewFrame = frame
        tabViewFrame.size.height -= inputs.tabBarHeight
        return tabViewFrame
    }

    // MARK: - Toolbelt Frame

    /// Calculate the toolbelt frame.
    @objc(toolbeltFrameWithInputs:)
    class func toolbeltFrame(with inputs: iTermLayoutInputs) -> CGRect {
        if !inputs.shouldShowToolbelt.boolValue {
            return .zero
        }

        let top = inputs.notchInset
        let bottom: CGFloat = 0

        var toolbeltFrame = CGRect(
            x: inputs.contentViewWidth - inputs.toolbeltWidth,
            y: bottom,
            width: inputs.toolbeltWidth,
            height: inputs.contentViewHeight - top - bottom
        )

        // Shrink the toolbelt to account for the tab bar.
        // Use shouldLeaveEmptyAreaAtTop OR frame shrinking, but not both.
        // These mechanisms are mutually exclusive.
        if inputs.shouldLeaveEmptyAreaAtTop.boolValue {
            toolbeltFrame.size.height -= inputs.tabBarHeight
        } else {
            toolbeltFrame = tabViewFrame(byShrinkingForFullScreenTabBar: toolbeltFrame, with: inputs)
        }

        return toolbeltFrame
    }

    // MARK: - Left Toolbelt

    /// Whether this window has room for a left toolbelt: a visible left tab bar
    /// that is neither on loan nor flashing. This ignores whether any tools are
    /// assigned to it. Left tools aren’t shown anywhere while this is false.
    @objc(leftToolbeltCanShowWithInputs:)
    class func leftToolbeltCanShow(with inputs: iTermLayoutInputs) -> Bool {
        return (inputs.tabPosition == kLayoutTabPositionLeft &&
                inputs.tabBarVisible.boolValue &&
                !inputs.tabBarOnLoan.boolValue &&
                !inputs.tabBarFlashing.boolValue)
    }

    /// Whether the left toolbelt is visible below the left tab bar.
    @objc(leftToolbeltIsVisibleWithInputs:)
    class func leftToolbeltIsVisible(with inputs: iTermLayoutInputs) -> Bool {
        return inputs.shouldShowLeftToolbelt.boolValue && leftToolbeltCanShow(with: inputs)
    }

    /// Height of the column shared by the left tab bar and the left toolbelt.
    @objc(leftColumnHeightWithInputs:)
    class func leftColumnHeight(with inputs: iTermLayoutInputs) -> CGFloat {
        // Same column as the left tab bar: below the notch and division view.
        var columnTop = inputs.notchInset
        if inputs.divisionViewVisible.boolValue {
            columnTop += inputs.divisionViewHeight
        }
        return max(0, inputs.contentViewHeight - columnTop)
    }

    /// Frame of the left toolbelt, or zero when it is not visible.
    @objc(leftToolbeltFrameWithInputs:)
    class func leftToolbeltFrame(with inputs: iTermLayoutInputs) -> CGRect {
        if !leftToolbeltIsVisible(with: inputs) {
            return .zero
        }
        let fraction = min(0.9, max(0.1, inputs.leftToolbeltFraction))
        return CGRect(x: 0,
                      y: 0,
                      width: inputs.leftTabBarWidth,
                      height: floor(leftColumnHeight(with: inputs) * fraction))
    }

    // MARK: - Status Bar Layout

    private class func layoutStatusBar(inputs: iTermLayoutInputs,
                                       decorationTop: inout CGFloat,
                                       decorationBottom: inout CGFloat,
                                       statusBarFrame: inout CGRect,
                                       tabViewFrame containingFrame: CGRect) {
        if !inputs.hasStatusBar.boolValue {
            statusBarFrame = .zero
            return
        }

        if inputs.statusBarOnTop.boolValue {
            statusBarFrame = CGRect(
                x: containingFrame.minX,
                y: containingFrame.maxY - inputs.statusBarHeight,
                width: containingFrame.width,
                height: inputs.statusBarHeight
            )
            decorationTop += inputs.statusBarHeight
        } else {
            statusBarFrame = CGRect(
                x: containingFrame.minX,
                y: containingFrame.minY,
                width: containingFrame.width,
                height: inputs.statusBarHeight
            )
            decorationBottom += inputs.statusBarHeight
        }
    }
}
