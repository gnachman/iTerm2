//
//  iTermViewBridgeWindowAttacher.swift
//  iTerm2SharedARC
//

import AppKit

// Input method candidate windows (and other remote UI) are shown in local windows of class
// NSPanel.ViewBridge.rendezvous. ViewBridge copies the remote window's collection behavior onto
// them, which is empty, so when the key window is a floating hotkey window over another app's
// full screen Space, the candidate window is put on a different Space and can't be seen.
// Making it a child of the key window moves it onto the key window's Space. This only acts on a
// window that would otherwise be invisible. It was only tested on macOS 27, so it does nothing on
// earlier versions.
@objc(iTermViewBridgeWindowAttacher)
class ViewBridgeWindowAttacher: NSObject {
    private static let attached = NSHashTable<NSWindow>.weakObjects()

    private static func isViewBridgeWindow(_ window: NSWindow) -> Bool {
        return NSStringFromClass(type(of: window)).hasSuffix(".ViewBridge.rendezvous")
    }

    @objc(windowDidOrderOnScreen:)
    static func windowDidOrderOnScreen(_ window: NSWindow) {
        guard #available(macOS 27, *) else {
            return
        }
        guard isViewBridgeWindow(window), window.parent == nil, !window.isOnActiveSpace else {
            return
        }
        guard let keyWindow = NSApp.keyWindow,
              keyWindow !== window,
              keyWindow.isVisible,
              keyWindow.isOnActiveSpace,
              !keyWindow.collectionBehavior.isDisjoint(with: [.canJoinAllSpaces, .fullScreenAuxiliary]) else {
            DLog("ViewBridge window \(window) is not on the active space but there is no key window that can host it. keyWindow=\(String(describing: NSApp.keyWindow))")
            return
        }
        DLog("Attach ViewBridge window \(window) at level \(window.level.rawValue) to \(keyWindow) so it appears on the active space")
        attached.add(window)
        keyWindow.addChildWindow(window, ordered: .above)
    }

    @objc(windowDidOrderOffScreen:)
    static func windowDidOrderOffScreen(_ window: NSWindow) {
        guard attached.contains(window) else {
            return
        }
        attached.remove(window)
        DLog("Detach ViewBridge window \(window) from \(String(describing: window.parent))")
        window.parent?.removeChildWindow(window)
    }
}
