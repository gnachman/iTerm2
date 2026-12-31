//
//  PseudoTerminal+Toolbelts.swift
//  iTerm2
//
//  Sizes the window when the user makes the right toolbelt appear or disappear.
//  Nothing here runs because of layout, so the tab bar showing or hiding, full
//  screen and window restoration never resize the window for the toolbelt.
//

import Foundation

@objc
extension PseudoTerminal {
    /// The user moved, closed or added a tool while the toolbelt is shown.
    @objc(userDidChangeToolsWithRightToolbeltChanged:)
    func userDidChangeTools(rightToolbeltChanged: Bool) {
        var didResizeWindow = false
        if rightToolbeltChanged {
            if anyFullScreen() {
                // The toolbelt takes its width from the tabs or gives it back
                // to them. The frame to return to doesn’t change, so hiding
                // the toolbelt later has no width to give back.
                hidingToolbeltShouldResizeWindow = false
            } else if contentView.rightToolbeltIsVisible() {
                didResizeWindow = showToolbeltNotFullScreen()
            } else {
                didResizeWindow = shrinkWindowForHiddenRightToolbelt()
            }
            DLog("Right toolbelt changed. visible=\(contentView.rightToolbeltIsVisible()) didResizeWindow=\(didResizeWindow)")
        }
        if !didResizeWindow {
            repositionWidgets()
            notifyTmuxOfWindowResize()
        }
        updateForTabBarVisibilityAfterToolbeltChange()
    }

    /// Gives back the width that showing the right toolbelt added to the
    /// window, if it added any. Returns whether the window was resized.
    func shrinkWindowForHiddenRightToolbelt() -> Bool {
        // The flag may predate a change to a percentage width, as when the
        // window style changed or an arrangement saved by an older version was
        // restored.
        guard let window, !anyFullScreen(), hidingToolbeltShouldResizeWindow, toolbeltMayResizeWindow() else {
            return false
        }
        hidingToolbeltShouldResizeWindow = false
        var frame = window.frame
        frame.size.width -= contentView.toolbeltWidth
        window.setFrame(frame, display: true)
        return true
    }

    /// Left tools keep a left tab bar visible when there’s only one tab, so
    /// changing the toolbelt can show or hide the tab bar. The tabs absorb the
    /// difference and the window keeps its size.
    func updateForTabBarVisibilityAfterToolbeltChange() {
        guard PSMTabPosition(rawValue: iTermPreferences.int(forKey: kPreferenceKeyTabPosition)) == .leftTab else {
            return
        }
        // This also records the tab bar’s visibility. Otherwise the next
        // settings change would resize the window for it.
        updateTabBarControlIsTitlebarAccessory()
        fitTabsToWindow()
    }
}
