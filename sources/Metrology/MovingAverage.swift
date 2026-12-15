//
//  MovingAverage.swift
//  iTerm
//
//  Created by George Nachman on 7/28/13.
//
//

import Foundation

/// An exponential moving average, with a timer that can be paused and
/// resumed. The Metal driver keeps one of the frame period and one of the
/// time taken to get a drawable; a session keeps one of the interval
/// between bells.
///
/// An instance is not thread-safe. Each owner uses its instance from one
/// thread or serial queue only.
@objc(MovingAverage)
final class MovingAverage: NSObject {
    /// Initialized to 0.5. The weight of the current average when a value
    /// is added, so small values make updates affect the moving average
    /// more.
    @objc var alpha: Double = 0.5

    /// The current average. Setting it directly does not count as a
    /// measurement: if no value has been added since creation or the last
    /// reset, the next value added replaces it.
    @objc var value: Double = 0

    /// The number of values added since creation or the last reset.
    @objc private(set) var numberOfMeasurements = 0

    /// Whether the timer has been started since creation or the last reset.
    @objc var timerStarted: Bool {
        return time > 0
    }

    /// The time the timer has run: up to the pause while it is paused, and
    /// up to now otherwise. Before the timer is started its start time is
    /// 0, so this is then the time since the reference date.
    @objc var timeSinceTimerStarted: TimeInterval {
        if timePaused != 0 {
            return timePaused - time
        } else {
            return Date.timeIntervalSinceReferenceDate - time
        }
    }

    /// The time when the timer was started, shifted later by the length of
    /// each pause, or 0 when it is stopped.
    private var time: TimeInterval = 0

    /// The time at which the timer was paused, or 0 when it is not paused.
    private var timePaused: TimeInterval = 0

    /// Whether a value has been added since creation or the last reset.
    private var initialized = false

    @objc func startTimer() {
        time = Date.timeIntervalSinceReferenceDate
        timePaused = 0
    }

    @objc func addValue(_ newValue: Double) {
        if initialized {
            // The new average is alpha * value + (1 - alpha) * newValue. Each
            // slice keeps the rounding the app has always had: on arm64 the
            // product alpha * value is not rounded before the sum (one fused
            // multiply-add), and on x86_64 each product is rounded
            // separately. The two differ in the last bit for some inputs, and
            // MovingAverageTests pins each slice's result.
#if arch(arm64)
            value = ((1.0 - alpha) * newValue).addingProduct(alpha, value)
#else
            value = alpha * value + (1.0 - alpha) * newValue
#endif
        } else {
            initialized = true
            value = newValue
        }
        numberOfMeasurements += 1
    }

    @objc func haveStartedTimer() -> Bool {
        return time > 0
    }

    @objc func pauseTimer() {
        it_assert(haveStartedTimer())
        it_assert(timePaused == 0)
        timePaused = Date.timeIntervalSinceReferenceDate
    }

    @objc func resumeTimer() {
        it_assert(timePaused > 0)
        it_assert(time > 0)
        let lengthOfPreviousRun = timePaused - time
        time = Date.timeIntervalSinceReferenceDate - lengthOfPreviousRun
        timePaused = 0
    }

    @objc func reset() {
        time = 0
        timePaused = 0
        initialized = false
        value = 0
        numberOfMeasurements = 0
    }
}
