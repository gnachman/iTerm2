//
//  WindowSizeLimit.swift
//  iTerm2SharedARC
//

import AppKit

// The largest size a terminal window may be fitted to.
enum WindowSizeLimit {
    // allScreensVisibleFrame is the union of every screen's visibleFrame, so a window may be as
    // large as all displays together (bug 201). ownScreenUsableFrames are the areas the frame
    // canonicalizer fits this window to on its own screen. A floating hotkey window may cover the
    // Dock, for example, which visibleFrame leaves out. For window types the canonicalizer fits to
    // the screen, the limit loosens to include those areas: if it were tighter than the canonical
    // frame, fitting the window to its tabs would shrink a full-width edge window (issue 13253).
    // Other window types keep the visibleFrame limit. Empty frames, such as for a window with no
    // screen, are ignored.
    static func maximumSize(windowType: iTermWindowType,
                            allScreensVisibleFrame: NSRect,
                            ownScreenUsableFrames: [NSRect]) -> NSSize {
        let candidates = if FrameCanonicalizer.fitsToScreen(windowType) {
            [allScreensVisibleFrame] + ownScreenUsableFrames
        } else {
            [allScreensVisibleFrame]
        }
        // CGRect.union treats a zero rect as a point at the origin, not as nothing.
        let nonEmpty = candidates.filter { !$0.isEmpty }
        guard let first = nonEmpty.first else {
            return .zero
        }
        return nonEmpty.dropFirst().reduce(first) { $0.union($1) }.size
    }
}
