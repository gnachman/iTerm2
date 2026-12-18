//
//  iTermSwipeTracker.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 4/26/20.
//

import AppKit

@objc(iTermSwipeTrackerDelegate)
protocol iTermSwipeTrackerDelegate: NSObjectProtocol {
    // Returns the state of the swipe that is about to begin, or nil for no swipe.
    @objc(swipeTrackerWillBeginNewSwipe:)
    func swipeTrackerWillBeginNewSwipe(_ tracker: iTermSwipeTracker) -> iTermSwipeState?

    @objc(swipeTrackerShouldBeginNewSwipe:)
    func swipeTrackerShouldBeginNewSwipe(_ tracker: iTermSwipeTracker) -> Bool
}

// Turns horizontal scroll wheel gestures into swipes between tabs. The state of the swipe comes from
// the delegate. The tracker runs a nested event loop that feeds scroll wheel events to the state
// until the swipe is over. While the tabs glide into place after the fingers lift, a timer also
// updates the state.
@objc(iTermSwipeTracker)
class iTermSwipeTracker: NSObject {
    @objc weak var delegate: iTermSwipeTrackerDelegate?

    private let stateMachine = iTermScrollWheelStateMachine()
    private var liveState: iTermSwipeState?
    private var timer: iTermGCDTimer?

    @objc private func shouldTrack() -> Bool {
        return liveState?.shouldTrack ?? false
    }

    // Returns whether the event began a tracking loop, which has ended by the time this returns. When
    // it returns false the caller handles the event as an ordinary scroll.
    @objc(handleEvent:)
    func handle(_ firstEvent: NSEvent?) -> Bool {
        it_betaAssert(Thread.isMainThread, "-[iTermSwipeTracker handleEvent:] takes events from the app's queue, which only the main thread may do")
        guard let firstEvent, firstEvent.window != nil else {
            return false
        }
        DLog("Handle event before tracking loop: \(firstEvent)")
        guard internalHandleEvent(firstEvent) else {
            DLog("Event not used")
            return false
        }

        guard shouldTrack() else {
            DLog("Not starting tracking loop")
            return false
        }

        RLog("Start tracking loop")
        // A bit of hard-won wisdom: if you don't start tracking right away, the behavior of the
        // event reporting changes and you miss a lot of drags. For that reason, internalHandleEvent
        // uses a very rough test (is it more horizontal than vertical?) to avoid tracking on
        // vertical scroll events, but then we use a more precise test in -[iTermSwipeState
        // shouldDrag:state:] that rejects drags that aren't horizontal enough after collecting more
        // data.
        guard let secondEvent = nextScrollWheelEvent(timeout: 0.1) else {
            return false
        }

        var event: NSEvent? = secondEvent
        var log = [secondEvent.description]
        DLog("Got event \(iTermShortEventPhasesString(secondEvent))")
        var lastEvent = NSDate.it_timeSinceBoot()
        var tracking = true
        while tracking {
            // The closure cannot break out of the loop, so it returns whether to keep tracking.
            tracking = autoreleasepool {
                if isSwipeTrackingDisabled() {
                    DLog("Abort because swipe tracking was disabled")
                    abortSwipe()
                    return false
                }
                DLog("Continue tracking.")
                if let event {
                    _ = internalHandleEvent(event)
                }
                updateTimer()
                guard shouldTrack() else {
                    return false
                }
                event = nextScrollWheelEvent(timeout: 1.0 / 60.0)
                let description = event?.description ?? "(null)"
                NSLog("%@", description)
                if event != nil {
                    lastEvent = NSDate.it_timeSinceBoot()
                } else if NSDate.it_timeSinceBoot() - lastEvent > 5 {
                    abortSwipe()
                    SetPinnedDebugLogString("SwipeTracker", log.joined(separator: "\n"))
                    return false
                }
                log.append(String(format: "%f: %@", NSDate.it_timeSinceBoot(), description))
                DLog("Got event \(description)")
                return true
            }
        }
        RLog("Exit tracking loop")
        return true
    }

    private func nextScrollWheelEvent(timeout: TimeInterval) -> NSEvent? {
        return NSApplication.shared.nextEvent(matching: .scrollWheel,
                                              until: Date(timeIntervalSinceNow: timeout),
                                              inMode: .eventTracking,
                                              dequeue: true)
    }

    @objc private func isSwipeTrackingDisabled() -> Bool {
        return iTermSwipeTracker.isSwipeTrackingDisabled()
    }

    @objc class func isSwipeTrackingDisabled() -> Bool {
        // Based on the debug log in 10707 at timestamp 1666046431.466278 the osEnabled flag is changing
        // after the swipe begins. I blame Logitech for getting overly creative.
        let osEnabled = NSEvent.isSwipeTrackingFromScrollEventsEnabled
        let appEnabled = iTermAdvancedSettingsModel.allowInteractiveSwipeBetweenTabs()
        DLog("osEnabled=\(osEnabled) appEnabled=\(appEnabled)")
        return !osEnabled || !appEnabled
    }

    @objc(internalHandleEvent:)
    private func internalHandleEvent(_ event: NSEvent) -> Bool {
        DLog("internalHandleEvent: \(iTermShortEventPhasesString(event))")
        if isSwipeTrackingDisabled() {
            DLog("Swipe tracking not enabled")
            return false
        }

        let before = stateMachine.state
        stateMachine.handle(event)
        let transition = iTermScrollWheelStateMachineStateTransition(before: before,
                                                                     after: stateMachine.state)

        if let liveState, !liveState.isRetired {
            return liveState.handle(event, transition: transition)
        }
        if abs(event.scrollingDeltaX) < abs(event.scrollingDeltaY) {
            DLog("Not creating new state because not horizontal: \(event)")
            return false
        }
        if transition.before != .ground {
            DLog("Not creating a new state because not starting in ground state")
            return false
        }
        guard let delegate, delegate.swipeTrackerShouldBeginNewSwipe(self) else {
            RLog("Delegate declined to begin new swipe")
            return false
        }
        return createStateIfNeeded(for: event, transition: transition)
    }

    @objc(abort)
    private func abortSwipe() {
        guard let liveState, !liveState.isRetired else {
            return
        }
        liveState.retire()
    }

    @objc(createStateForEventIfNeeded:transition:)
    private func createStateIfNeeded(for event: NSEvent,
                                     transition: iTermScrollWheelStateMachineStateTransition) -> Bool {
        if transition.before == .startDrag || transition.after == .drag || transition.after == .ground {
            DLog("Can't create state for transition \(transition.before.rawValue) -> \(transition.after.rawValue)")
            return false
        }
        RLog("Create new live state")
        liveState = delegate?.swipeTrackerWillBeginNewSwipe(self)
        _ = liveState?.handle(event, transition: transition)
        updateTimer()
        if liveState == nil {
            DLog("fail: live state is nil")
            return false
        }
        DLog("Success - created a new live event")
        return true
    }

    // Runs the timer exactly while there is a state that has momentum.
    @objc private func updateTimer() {
        guard let liveState, liveState.momentumStage != iTermSwipeStateMomentumStageNone else {
            DLog("Cancel timer")
            timer?.invalidate()
            timer = nil
            return
        }
        if timer != nil {
            DLog("Already have timer")
            return
        }
        DLog("Schedule timer")
        // The timer holds its target weakly.
        timer = iTermGCDTimer(interval: 1.0 / 60,
                              target: self,
                              selector: #selector(update(_:)))
    }

    @objc(update:)
    private func update(_ timer: iTermGCDTimer) {
        DLog("Timer fired")
        if let liveState, liveState.isRetired {
            DLog("nil out retired live state")
            self.liveState = nil
        }
        DLog("Update live state \(liveState?.description ?? "(null)")")
        liveState?.update(timer.actualInterval)
        updateTimer()
    }
}
