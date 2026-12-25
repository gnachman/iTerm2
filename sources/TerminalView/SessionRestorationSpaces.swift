//
//  SessionRestorationSpaces.swift
//  iTerm2
//

import AppKit

/// Puts windows back on their Spaces when iTerm2 restores them without AppKit.
///
/// iTerm2 restores windows from its own saved state. When macOS also has saved
/// state for iTerm2, AppKit asks iTerm2 to restore its windows and, with “Restore
/// windows to same Spaces” on, puts them back on their Spaces. macOS can lose its
/// saved state while iTerm2’s survives, for example when the user switches to a
/// copy of iTerm2 signed by someone else. Then iTerm2 restores the windows on its
/// own and nothing puts them on their Spaces, so they open on the current one.
/// For that case this moves each window to the Space recorded in iTerm2’s saved
/// state.
///
/// It decides once per launch, from LaunchRestorationFacts: if AppKit asked to
/// restore any window, or loginwindow relaunched iTerm2 after a restart or
/// logout, AppKit is placing windows and nothing here moves. Those facts are
/// known at applicationDidFinishLaunching, and iTerm2’s restoration can finish
/// before that, so moves wait for them. AppKit can still ask for a window after
/// that, while the window is being restored. It then places that window itself,
/// possibly after it was moved here, and nothing more is moved.
///
/// A window is moved before it is ordered in, which happens while its first tab is
/// restored: it has a window number but no Space yet, and the window server keeps the
/// one it is given. In an active app, ordering a window on another desktop in front, as
/// makeKeyAndOrderFront does, makes macOS switch to that desktop. So while iTerm2 is
/// active and until the window’s restoration has finished, makeKeyAndOrderFront makes it
/// key without ordering it front, and orders it in behind if it isn’t on screen yet (see
/// shouldOrderInBehind(_:isBeingRestored:)). While iTerm2 isn’t active the window is
/// ordered front as usual. Moved later, once its tabs or all windows had been restored, it
/// was visible on the current Space until the move.
///
/// A window whose restoration starts before the launch’s facts are known can’t be
/// moved before it is ordered in. It opens on the current Space and is moved once
/// they are known, and in an active app that move can switch desktops. Each window is
/// moved again when its restoration has finished, which does nothing if it is already
/// there and handles a window that was minimized, restored while iTerm2 was hidden,
/// or ordered in on a display other than its desktop's.
///
/// It uses private window server functions, so it runs only with the
/// restoreSpacesWithoutSystemState advanced setting on, which also controls
/// whether the Space is saved.
///
/// A desktop that no longer exists is left alone, without asking the user to add
/// it, since AppKit doesn’t ask either.
@objc(iTermSessionRestorationSpaces)
final class SessionRestorationSpaces: NSObject {
    @objc static let shared = SessionRestorationSpaces()

    /// Whether saving and restoring windows’ Spaces this way is turned on.
    @objc static var isEnabled: Bool {
        iTermAdvancedSettingsModel.restoreSpacesWithoutSystemState()
    }

    /// Whether the next launch can put restored windows back on their Spaces: “Restore windows
    /// to same Spaces” is on, or an update restart will ask for it
    /// (+[iTermRestorableStateController setForceSaveState:] sets the flag that launch reads).
    /// Otherwise a saved Space would never be used.
    static var nextLaunchRestoresSpaces: Bool {
        iTermPreferences.bool(forKey: kPreferenceKeyRestoreWindowsToSameSpaces) ||
            iTermUserDefaults.userDefaults().bool(forKey: "NoSyncWindowRestoresWorkspaceAtLaunch")
    }

    /// Whether this launch puts restored windows back on their Spaces: the
    /// “Restore windows to same Spaces” setting is on, or an update restart asked
    /// for it. Set at launch, when NSWindowRestoresWorkspaceAtLaunch is decided,
    /// and only when iTerm2 restores windows from its own saved state.
    @objc var restoresWindowsToTheirSpaces = false

    private let facts: LaunchRestorationFacts
    private let settingIsOn: () -> Bool
    private let nextLaunchRestoresSpaces: () -> Bool
    private let appIsHidden: () -> Bool
    private let appIsActive: () -> Bool
    private let move: (NSWindow, [String: Any]) -> Void
    private let isOnAnotherSpace: (NSWindow) -> Bool

    /// The saved Space of each window that may still be moved.
    private let pending = NSMapTable<NSWindow, NSDictionary>.weakToStrongObjects()
    /// The windows in `pending` whose restoration has finished.
    private let finished = NSHashTable<NSWindow>.weakObjects()
    /// The windows in `pending` that were off screen when they were moved: minimized, or iTerm2
    /// was hidden. Showing such a window may put it on the current Space, so it is moved again
    /// when it is deminiaturized or iTerm2 is unhidden.
    private let movedOffScreen = NSHashTable<NSWindow>.weakObjects()
    /// The windows in `pending` that were moved before they were ordered in, until their
    /// restoration has finished.
    private let movedBeforeOrderIn = NSHashTable<NSWindow>.weakObjects()

    init(facts: LaunchRestorationFacts = .shared,
         settingIsOn: @escaping () -> Bool = { SessionRestorationSpaces.isEnabled },
         nextLaunchRestoresSpaces: @escaping () -> Bool = { SessionRestorationSpaces.nextLaunchRestoresSpaces },
         appIsHidden: @escaping () -> Bool = { NSApp.isHidden },
         appIsActive: @escaping () -> Bool = { NSApp.isActive },
         notificationCenter: NotificationCenter = .default,
         move: @escaping (NSWindow, [String: Any]) -> Void = { window, value in
             iTermWindowSpace.move(window, toSpaceFromArrangementValue: value)
         },
         isOnAnotherSpace: @escaping (NSWindow) -> Bool = { iTermWindowSpace.isOnAnotherSpace($0) }) {
        self.facts = facts
        self.settingIsOn = settingIsOn
        self.nextLaunchRestoresSpaces = nextLaunchRestoresSpaces
        self.appIsHidden = appIsHidden
        self.appIsActive = appIsActive
        self.move = move
        self.isOnAnotherSpace = isOnAnotherSpace
        super.init()
        notificationCenter.addObserver(self,
                                       selector: #selector(windowDidDeminiaturize(_:)),
                                       name: NSWindow.didDeminiaturizeNotification,
                                       object: nil)
        notificationCenter.addObserver(self,
                                       selector: #selector(applicationDidUnhide(_:)),
                                       name: NSApplication.didUnhideNotification,
                                       object: nil)
    }

    /// Call before a window’s tabs are restored. `value` is the Space saved in its restored
    /// state. The window is moved now if the launch’s facts are known, since restoring its first
    /// tab orders it in; otherwise once they are.
    @objc(window:willBeRestoredToSpace:)
    func window(_ window: NSWindow, willBeRestoredToSpace value: [String: Any]) {
        guard restoresWindowsToTheirSpaces, settingIsOn() else {
            return
        }
        if facts.appKitRestoresSpaces {
            DLog("AppKit puts restored windows on their Spaces on this launch; not moving \(window)")
            return
        }
        DLog("Will move \(window) to its saved Space \(value) unless AppKit restores windows on this launch")
        pending.setObject(value as NSDictionary, forKey: window)
        facts.whenKnown { [weak self, weak window] in
            guard let self, let window else {
                return
            }
            if window.isVisible {
                moveOrderedInWindow(window)
            } else {
                moveBeforeOrderIn(window)
            }
        }
    }

    // Moves a window that is about to be restored before it is ordered in. One that is minimized
    // or belongs to a hidden iTerm2 moves when its restoration has finished.
    private func moveBeforeOrderIn(_ window: NSWindow) {
        guard let value = pending.object(forKey: window) as? [String: Any],
              settingIsOn(),
              !facts.appKitRestoresSpaces,
              !window.isVisible,
              !window.isMiniaturized,
              !appIsHidden() else {
            return
        }
        DLog("Moving \(window) to its saved Space before it is ordered in")
        move(window, value)
        movedBeforeOrderIn.add(window)
    }

    /// Whether makeKeyAndOrderFront should order the window in behind, if it isn’t on screen yet,
    /// and make it key, rather than order it front. Session restoration does that for each
    /// restored tab while the window isn’t key. `isBeingRestored` is whether the window’s own
    /// session restoration is still going on. True while iTerm2 is active, until the window’s
    /// restoration has finished, for a window that was moved before it was ordered in, is on a
    /// Space other than the one its display shows, and doesn’t join all Spaces. In an active app,
    /// ordering such a window front makes macOS switch to its desktop, once per window, while
    /// AppKit’s own restoration leaves the user on the current one. orderBack followed by
    /// makeKeyWindow doesn’t switch.
    @objc(shouldOrderInBehind:isBeingRestored:)
    func shouldOrderInBehind(_ window: NSWindow, isBeingRestored: Bool) -> Bool {
        guard isBeingRestored,
              appIsActive(),
              movedBeforeOrderIn.contains(window),
              !window.collectionBehavior.contains(.canJoinAllSpaces),
              settingIsOn(),
              !facts.appKitRestoresSpaces else {
            return false
        }
        return isOnAnotherSpace(window)
    }

    // Moves a window that was ordered in before the launch’s facts were known, once they are. It
    // stays pending: windowDidFinishRestoring moves it again, in case this move was refused or
    // anything later in its restoration put it back.
    private func moveOrderedInWindow(_ window: NSWindow) {
        guard let value = pending.object(forKey: window) as? [String: Any],
              !joinsAllSpaces(window),
              settingIsOn(),
              !facts.appKitRestoresSpaces,
              window.isVisible,
              !window.isMiniaturized,
              !appIsHidden() else {
            // One that is minimized or belongs to a hidden iTerm2 moves when its restoration has
            // finished.
            return
        }
        DLog("Moving \(window) to its saved Space now that the launch’s facts are known")
        move(window, value)
    }

    /// Call once the window’s restoration has finished: it has been ordered in at its saved frame,
    /// unless it was restored minimized or iTerm2 is hidden. The window was normally moved
    /// already (see moveBeforeOrderIn), and moving it again does nothing then. This move waits
    /// until the launch’s facts are known.
    @objc(windowDidFinishRestoring:)
    func windowDidFinishRestoring(_ window: NSWindow?) {
        guard let window, pending.object(forKey: window) != nil, !finished.contains(window) else {
            return
        }
        movedBeforeOrderIn.remove(window)
        finished.add(window)
        facts.whenKnown { [weak self, weak window] in
            guard let self, let window else {
                return
            }
            moveIfPossible(window)
        }
    }

    /// Whether the window has yet to be moved to its saved Space. The one-time Spaces notice waits
    /// until no window it considers is waiting. A window that was moved while off screen isn’t
    /// waiting, although it is moved again when it comes back.
    @objc(isWaitingToMoveWindow:)
    func isWaitingToMove(_ window: NSWindow) -> Bool {
        return pending.object(forKey: window) != nil && !movedOffScreen.contains(window)
    }

    /// The Space to save in the window’s restorable state, or nil to save none. `current` gives
    /// the Space the window is on now and is called only when needed, since it asks the window
    /// server. A window that may still be moved keeps the Space it was restored from: until the
    /// move, the window server reports the Space it happens to be on, and a save then (for
    /// example the one at the end of restoration, or quitting before a minimized window comes
    /// back) would lose its real one.
    func spaceToSave(for window: NSWindow, current: () -> [String: Any]?) -> [String: Any]? {
        guard settingIsOn(), nextLaunchRestoresSpaces() else {
            return nil
        }
        if let value = pending.object(forKey: window) as? [String: Any] {
            return value
        }
        return current()
    }

    /// Moves no window that is still to be moved, including minimized ones when they come back.
    /// Call when the user chooses to keep restored windows on the current Space.
    @objc func cancelMoves() {
        DLog("Cancelling the moves of \(pending.count) restored windows")
        pending.removeAllObjects()
        finished.removeAllObjects()
        movedOffScreen.removeAllObjects()
        movedBeforeOrderIn.removeAllObjects()
    }

    private func moveIfPossible(_ window: NSWindow) {
        guard let value = pending.object(forKey: window) as? [String: Any],
              !joinsAllSpaces(window) else {
            return
        }
        // A minimized window can wait for a long time, and the user may turn this off meanwhile.
        guard settingIsOn() else {
            DLog("restoreSpacesWithoutSystemState is off now; moving none")
            cancelMoves()
            return
        }
        if facts.appKitRestoresSpaces {
            DLog("AppKit puts restored windows on their Spaces on this launch (relaunchedByLoginWindow=\(String(describing: facts.relaunchedByLoginWindow)) appKitRestoredWindows=\(facts.appKitRestoredWindows)); moving none")
            cancelMoves()
            return
        }
        // A window restored minimized, or any window while iTerm2 is hidden (a login item set to
        // Hide, or `open -j`), is not on screen. Move it now, in case the window server keeps it
        // there when it is shown, and again when it comes back, in case showing it puts it on the
        // current Space.
        if window.isMiniaturized || appIsHidden() {
            DLog("\(window) is off screen; moving it now and again when it comes back")
            move(window, value)
            movedOffScreen.add(window)
            return
        }
        guard window.isVisible else {
            DLog("\(window) is not on screen; leaving it where it is")
            forget(window)
            return
        }
        move(window, value)
        forget(window)
    }

    // A window’s first tab’s profile decides whether it joins all Spaces, and that is applied
    // after the window was registered, once its tabs are restored. Such a window stays on all
    // Spaces and is forgotten.
    private func joinsAllSpaces(_ window: NSWindow) -> Bool {
        guard window.collectionBehavior.contains(.canJoinAllSpaces) else {
            return false
        }
        DLog("\(window) joins all Spaces; not moving it")
        forget(window)
        return true
    }

    private func forget(_ window: NSWindow) {
        pending.removeObject(forKey: window)
        finished.remove(window)
        movedOffScreen.remove(window)
        movedBeforeOrderIn.remove(window)
    }

    @objc private func windowDidDeminiaturize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              movedOffScreen.contains(window) else {
            return
        }
        moveIfPossible(window)
    }

    @objc private func applicationDidUnhide(_ notification: Notification) {
        for window in movedOffScreen.allObjects {
            moveIfPossible(window)
        }
    }
}
