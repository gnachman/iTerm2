//
//  iTermWindowVisibility.swift
//  iTerm2SharedARC
//

import AppKit

/// Decides whether a window's content can be seen, so sessions in hidden windows can do less
/// display work.
@objc(iTermWindowVisibility)
final class WindowVisibility: NSObject {
    /// NO for a window that is ordered out (e.g. a hidden hotkey window), miniaturized, fully
    /// covered by other windows, or on another Space. `isVisible` stays YES in the last two
    /// cases, so busy sessions there used to draw at full rate. The occlusion state covers
    /// them; partial occlusion still counts as visible. Whoever uses this must redraw on
    /// NSWindowDidChangeOcclusionStateNotification, because a window can become visible again
    /// without any other event.
    @objc(windowShowsContent:)
    static func windowShowsContent(_ window: NSWindow?) -> Bool {
        guard let window else {
            return false
        }
        return window.isVisible &&
            !window.isMiniaturized &&
            window.occlusionState.contains(.visible)
    }
}
