//
//  iTermAnimationRefreshScheduler.swift
//  iTerm2
//

import Foundation

// Decides how a session refreshes in time for the next frame of an animation. When the frame is
// due soon, the session stays at its active cadence. When it is due later, one refresh is
// scheduled for when it is due, so that the session can drop to its idle cadence in between
// instead of refreshing at the full rate while nothing changes.
@objc(iTermAnimationRefreshScheduler)
final class AnimationRefreshScheduler: NSObject {
    // Called on the main queue when a scheduled refresh is due.
    @objc var refresh: (() -> Void)?

    // The time on `clock` of the scheduled refresh, or nil when none is pending.
    private var wakeTime: TimeInterval?
    private let clock: () -> TimeInterval
    // Sets the one wake-up to come after the given delay, replacing any earlier one. When it
    // comes, wakeDidFire() must be called.
    private let setWake: (TimeInterval) -> Void
    private var timer: DispatchSourceTimer?

    @objc override convenience init() {
        let timer = DispatchSource.makeTimerSource(queue: .main)
        self.init(clock: { ProcessInfo.processInfo.systemUptime },
                  setWake: { delay in
                      // As the cadence timer does for slow cadences, allow 10% of the period
                      // so the system can combine timer wake-ups. The frame is never early.
                      let leeway = DispatchTimeInterval.microseconds(Int(min(delay * 0.1, 1) * 1_000_000))
                      timer.schedule(deadline: .now() + delay, leeway: leeway)
                  })
        self.timer = timer
        timer.setEventHandler { [weak self] in
            self?.wakeDidFire()
        }
        timer.activate()
    }

    // Tests pass their own clock and a `setWake` that calls wakeDidFire() after the delay.
    init(clock: @escaping () -> TimeInterval,
         setWake: @escaping (TimeInterval) -> Void) {
        self.clock = clock
        self.setWake = setWake
    }

    deinit {
        timer?.cancel()
    }

    // Given how long until the next frame is due (infinity when none is), returns whether the
    // session should stay at its active cadence: when the frame is due within `activeWindow`.
    // Otherwise, when `canSchedule`, makes sure a refresh is scheduled for no later than when the
    // frame is due.
    @objc(shouldStayActiveWithSecondsUntilNextFrame:activeWindow:canSchedule:)
    func shouldStayActive(secondsUntilNextFrame delay: TimeInterval,
                          activeWindow: TimeInterval,
                          canSchedule: Bool) -> Bool {
        guard delay.isFinite else {
            return false
        }
        if delay <= activeWindow {
            return true
        }
        guard canSchedule else {
            return false
        }
        let due = clock() + delay
        if let wakeTime, wakeTime <= due {
            // The pending refresh comes first, and then the time is worked out again.
            return false
        }
        wakeTime = due
        setWake(delay)
        return false
    }

    func wakeDidFire() {
        wakeTime = nil
        refresh?()
    }
}
