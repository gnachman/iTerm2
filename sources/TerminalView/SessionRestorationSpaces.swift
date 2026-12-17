//
//  SessionRestorationSpaces.swift
//  iTerm2
//

import AppKit

/// Puts windows back on their Spaces when iTerm2 restores them without AppKit.
///
/// iTerm2 restores windows from its own saved state. When macOS also has saved
/// state for a window, AppKit asks iTerm2 to restore it and, with “Restore
/// windows to same Spaces” on, puts it back on its Space. macOS can lose its
/// saved state while iTerm2’s survives, for example when the user switches to a
/// copy of iTerm2 signed by someone else. Then iTerm2 restores the window on its
/// own and nothing puts it on its Space, so it opens on the current one. For such
/// a window this moves it to the Space recorded in iTerm2’s saved state.
///
/// A desktop that no longer exists is left alone, without asking the user to add
/// it, since AppKit doesn’t ask either.
@objc(iTermSessionRestorationSpaces)
final class SessionRestorationSpaces: NSObject {
    @objc static let shared = SessionRestorationSpaces()

    /// Whether this launch puts restored windows back on their Spaces: the
    /// “Restore windows to same Spaces” setting is on, or an update restart asked
    /// for it. Set at launch, when NSWindowRestoresWorkspaceAtLaunch is decided,
    /// and only when iTerm2 restores windows from its own saved state.
    @objc var restoresWindowsToTheirSpaces = false

    private let move: (NSWindow, [String: Any]) -> Void
    // The saved Space of each window waiting for its restoration to finish.
    private let pending = NSMapTable<NSWindow, NSDictionary>.weakToStrongObjects()

    init(move: @escaping (NSWindow, [String: Any]) -> Void = { window, value in
        iTermWindowSpace.move(window, toSpaceFromArrangementValue: value)
    }) {
        self.move = move
    }

    /// Call while loading a window’s restored state. `value` is the Space saved
    /// in it, and `macOSRestoresWindow` is whether AppKit is restoring this window
    /// too, in which case AppKit puts it on its Space.
    @objc(window:willBeRestoredToSpace:macOSRestoresWindow:)
    func window(_ window: NSWindow,
                willBeRestoredToSpace value: [String: Any],
                macOSRestoresWindow: Bool) {
        guard restoresWindowsToTheirSpaces else {
            return
        }
        if macOSRestoresWindow {
            DLog("macOS restores \(window), so it also puts it on its Space")
            return
        }
        DLog("macOS does not restore \(window); will move it to its saved Space \(value)")
        pending.setObject(value as NSDictionary, forKey: window)
    }

    /// Call once the window’s restoration has finished. By then it is on screen at
    /// its saved frame, so ordering it in can’t undo the move. This runs before the
    /// one-time notice about restoring windows to their Spaces checks where the
    /// restored windows are, so the notice counts this window like one AppKit put
    /// on its Space.
    @objc(windowDidFinishRestoring:)
    func windowDidFinishRestoring(_ window: NSWindow?) {
        guard let window, let value = pending.object(forKey: window) as? [String: Any] else {
            return
        }
        pending.removeObject(forKey: window)
        guard window.isVisible else {
            DLog("\(window) is not on screen; leaving it where it is")
            return
        }
        move(window, value)
    }
}
