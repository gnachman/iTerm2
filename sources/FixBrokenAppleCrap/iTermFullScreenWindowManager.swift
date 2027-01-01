//
//  iTermFullScreenWindowManager.swift
//  iTerm2
//
//  Created by George Nachman on 2/6/16.
//
//

import AppKit

// Only one window can enter or exit full screen mode at a time. This ensures
// it is done safely when opening multiple windows.
//
// The manager counts the transitions in progress in every window of the app,
// from the will and did full screen notifications AppKit posts. A request made
// while any transition runs is queued, and the queued requests are started one
// at a time, in the order they were made, each when the count returns to zero.
@objc(iTermFullScreenWindowManager)
class iTermFullScreenWindowManager: NSObject {
    // A queued request to move a window in or out of full screen. The window
    // is held weakly, so a window freed while its request waits is skipped.
    private struct Transition {
        weak var window: NSWindow?
        var enterFullScreen: Bool
    }

    private var queue: [Transition] = []
    private var numberOfTransitions = 0

    private static let instance = iTermFullScreenWindowManager()

    // The app delegate calls this at launch only to make the shared instance,
    // so that it starts counting transitions, and ignores the result.
    @discardableResult
    @objc(sharedInstance)
    static func sharedInstance() -> iTermFullScreenWindowManager {
        return instance
    }

    @objc
    var numberOfQueuedTransitions: UInt {
        return UInt(bitPattern: queue.count)
    }

    override init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self,
                           selector: #selector(windowWillTransition(_:)),
                           name: NSWindow.willEnterFullScreenNotification,
                           object: nil)
        center.addObserver(self,
                           selector: #selector(windowWillTransition(_:)),
                           name: NSWindow.willExitFullScreenNotification,
                           object: nil)
        center.addObserver(self,
                           selector: #selector(windowDidTransition(_:)),
                           name: NSWindow.didEnterFullScreenNotification,
                           object: nil)
        center.addObserver(self,
                           selector: #selector(windowDidTransition(_:)),
                           name: NSWindow.didExitFullScreenNotification,
                           object: nil)
    }

    @objc(windowWillTransition:)
    private func windowWillTransition(_ notification: Notification) {
        DLog("\(notification)")
        numberOfTransitions += 1
        RLog("Window will enter/exit full screen. Count is now \(numberOfTransitions)")
    }

    @objc(windowDidTransition:)
    private func windowDidTransition(_ notification: Notification) {
        DLog("\(notification)")
        numberOfTransitions -= 1
        RLog("Window did enter/exit full screen. Count is now \(numberOfTransitions)")
        if numberOfTransitions == 0 {
            transitionNextWindowInQueue()
        }
    }

    // A window is in full screen when its style mask has the full screen flag.
    private static func isFullScreen(_ window: NSWindow?) -> Bool {
        return window?.styleMask.contains(.fullScreen) ?? false
    }

    // Starts the first queued request whose window still exists and is not
    // already in the requested state. Requests passed over are discarded.
    // Nothing starts while a transition is in progress.
    private func transitionNextWindowInQueue() {
        DLog("Trying to dequeue next window")
        if numberOfTransitions > 0 {
            DLog("  Can't, something is transitioning now (count is nonzero)")
            return
        }
        while !queue.isEmpty {
            let transition = queue.removeFirst()
            let window = transition.window

            DLog("  Reference is \(window?.description ?? "(null)")")
            if let window, Self.isFullScreen(window) != transition.enterFullScreen {
                DLog("    Do it now.")
                window.toggleFullScreen(nil)
                return
            }
        }
    }

    // Returns true if a request for the window is already queued. That request
    // is removed when its direction is `ifEntering`, and kept otherwise. A nil
    // window matches a request whose window has been freed.
    private func haveTransition(with window: NSWindow?, removeIfEntering ifEntering: Bool) -> Bool {
        guard let index = queue.firstIndex(where: { $0.window === window }) else {
            return false
        }
        if queue[index].enterFullScreen == ifEntering {
            DLog("Removing window from queue")
            queue.remove(at: index)
        } else {
            DLog("Already queued. Do nothing")
        }
        return true
    }

    private func enqueue(_ window: NSWindow?, enter: Bool) {
        queue.append(Transition(window: window, enterFullScreen: enter))
        transitionNextWindowInQueue()
    }

    @objc(makeWindowEnterFullScreen:)
    func makeWindowEnterFullScreen(_ window: NSWindow?) {
        // The queue is not synchronized, and starting a transition is an
        // AppKit call that only the main thread may make.
        it_betaAssert(Thread.isMainThread, "-[iTermFullScreenWindowManager makeWindowEnterFullScreen:] runs on the main thread only")
        RLog("Make window enter full screen: \(window?.description ?? "(null)")")

        if haveTransition(with: window, removeIfEntering: true) {
            return
        }

        if Self.isFullScreen(window) {
            DLog("Window is already full screen")
            return
        }

        enqueue(window, enter: true)
    }

    @objc(makeWindowExitFullScreen:)
    func makeWindowExitFullScreen(_ window: NSWindow?) {
        // The queue is not synchronized, and starting a transition is an
        // AppKit call that only the main thread may make.
        it_betaAssert(Thread.isMainThread, "-[iTermFullScreenWindowManager makeWindowExitFullScreen:] runs on the main thread only")
        RLog("Make window exit full screen: \(window?.description ?? "(null)")")

        if haveTransition(with: window, removeIfEntering: false) {
            return
        }

        if !Self.isFullScreen(window) {
            DLog("Window is not fullscreen")
            return
        }

        enqueue(window, enter: false)
    }
}
