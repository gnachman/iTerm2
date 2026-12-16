//
//  WindowSizeLimit.swift
//  iTerm2SharedARC
//

import AppKit

// The largest size a terminal window may be fitted to, and the area it is kept in.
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

    // Like -[NSWindow constrainFrameRect:toScreen:], but within an area of our choosing: the top edge
    // is moved down into the area and a frame taller than the area is shortened from the bottom. The
    // other edges are left alone. AppKit uses the screen's visibleFrame, which leaves out the Dock, so
    // a floating hotkey window, which may cover the Dock, needs its own area. Returns nil, leaving the
    // frame to AppKit, when the area is empty or the frame is beside it, as after its display goes
    // away: AppKit can bring such a frame back onto a display.
    static func constrainedFrame(_ frame: NSRect, toArea area: NSRect) -> NSRect? {
        guard !area.isEmpty, frame.maxX > area.minX, frame.minX < area.maxX else {
            return nil
        }
        let top = min(frame.maxY, area.maxY)
        let height = min(frame.height, area.height)
        return NSRect(x: frame.minX, y: top - height, width: frame.width, height: height)
    }
}
