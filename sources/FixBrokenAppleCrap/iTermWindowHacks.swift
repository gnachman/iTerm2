//
//  iTermWindowHacks.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 5/21/18.
//

import AppKit

@objc(iTermWindowHacks)
class iTermWindowHacks: NSObject {
    /// Calls `completion` once a second, starting in one second, with whether the Character Viewer (the
    /// “Emoji & Symbols” panel) is open. Polling stops when `completion` returns false.
    @objc(pollForCharacterPanelToOpenOrCloseWithCompletion:)
    class func pollForCharacterPanelToOpenOrClose(completion: ((Bool) -> Bool)?) {
        it_betaAssert(Thread.isMainThread, "The timer needs a thread whose run loop keeps running")
        guard let completion else {
            it_fatalError("pollForCharacterPanelToOpenOrClose needs a completion block")
        }
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { timer in
            if !completion(isCharacterPanelOpen()) {
                timer.invalidate()
            }
        }
    }

    // This is dynamic so that tests can replace it and choose the answer.
    @objc dynamic class func isCharacterPanelOpen() -> Bool {
        // The system returns no list when the process has no connection to the window server.
        guard let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[CFString: Any]] else {
            return false
        }
        return isCharacterPanelOpen(in: windows)
    }

    /// `windows` has the form that `CGWindowListCopyWindowInfo` returns, and `viewerProcessIdentifiers` holds
    /// the process identifiers of the running Character Viewer. If the Character Viewer owns more than one
    /// window, the last one decides.
    class func isCharacterPanelOpen(
        in windows: [[CFString: Any]],
        viewerProcessIdentifiers: Set<pid_t> = iTermWindowHacks.characterViewerProcessIdentifiers()
    ) -> Bool {
        let window = windows.last { window in
            if let owner = window[kCGWindowOwnerPID] as? pid_t, viewerProcessIdentifiers.contains(owner) {
                return true
            }
            // The owner's name is translated, so it finds the viewer only when macOS is in English. It is
            // checked as well in case the viewer has another bundle identifier in some version of macOS.
            return window[kCGWindowOwnerName] as? String == "Emoji & Symbols"
        }
        // The panel is on window layer 20 while it is open.
        return (window?[kCGWindowLayer] as? NSNumber)?.intValue == 20
    }

    class func characterViewerProcessIdentifiers() -> Set<pid_t> {
        let viewers = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.CharacterPaletteIM")
        return Set(viewers.map(\.processIdentifier))
    }
}
