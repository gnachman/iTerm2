//
//  iTermWindowOcclusionChangeMonitor.swift
//  iTerm2
//
//  Created by George Nachman on 7/6/16.
//
//

import AppKit

/// Records when the occlusion of the app's windows may last have changed, so
/// that a window can keep a cached occlusion value until then, and posts
/// iTermWindowOcclusionDidChange, at most about once a second, when it does.
///
/// Window order changes cannot be observed, so window classes call
/// `invalidateCachedOcclusion()` when they change their order. Moves,
/// resizes, miniaturizing, closing and changes of the key or main window are
/// observed here.
@objc(iTermWindowOcclusionChangeMonitor)
class iTermWindowOcclusionChangeMonitor: NSObject {
    private static let shared = iTermWindowOcclusionChangeMonitor()

    private var lastChangeTime: TimeInterval = 0
    private let rateLimit = iTermRateLimitedUpdate(name: "Window occlusion change monitor",
                                                   minimumInterval: 1)

    /// The time, as seconds since the reference date, when windows'
    /// occlusion may have last changed, or 0 if no change has been recorded.
    @objc var timeOfLastOcclusionChange: TimeInterval {
        lastChangeTime
    }

    @objc static func sharedInstance() -> iTermWindowOcclusionChangeMonitor {
        shared
    }

    override init() {
        super.init()
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            NSWindow.didMoveNotification,
            NSWindow.didResizeNotification,
            NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification,
            NSWindow.willCloseNotification,
            NSWindow.didBecomeKeyNotification,
            NSWindow.didBecomeMainNotification,
        ]
        for name in names {
            center.addObserver(self,
                               selector: #selector(invalidateCachedOcclusion(_:)),
                               name: name,
                               object: nil)
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(invalidateCachedOcclusion(_:)),
            name: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    @objc(invalidateCachedOcclusion:)
    private func invalidateCachedOcclusion(_ notification: Notification?) {
        DLog("Invalidate occlusion cache because of notification \(notification?.name.rawValue ?? "(null)")")
        invalidateCachedOcclusion()
    }

    /// Sets timeOfLastOcclusionChange to now and posts
    /// iTermWindowOcclusionDidChange, unless a post was made less than a
    /// second ago, in which case one post is made when the second has passed.
    @objc func invalidateCachedOcclusion() {
        lastChangeTime = Date.timeIntervalSinceReferenceDate
        rateLimit.performRateLimitedBlock {
            DLog("Called")
            NotificationCenter.default.post(name: NSNotification.Name(iTermWindowOcclusionDidChange),
                                            object: nil)
        }
    }
}
