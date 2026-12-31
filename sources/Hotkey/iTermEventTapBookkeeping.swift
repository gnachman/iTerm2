//
//  iTermEventTapBookkeeping.swift
//  iTerm2SharedARC
//
//  State the keyboard event taps keep now that they aren't always filtering on the main thread.
//  See issue 12645.
//

import CoreGraphics
import Foundation
import os

// Converts CGEvent timestamps to nanoseconds of uptime. Which unit an event's timestamp is in
// depends on where it was read: on Apple silicon a hardware event seen by a kCGHIDEventTap tap
// carries mach ticks (24 MHz), while the app's copy of the same event carries nanoseconds. See
// issue 13330. The units aren't documented, so pick whichever reading of the timestamp is nearer
// the present. That's unambiguous for recent events because the two readings differ by the tick
// period, a factor of about 42.
struct iTermEventTimestampNormalizer {
    var numer: UInt64
    var denom: UInt64
    // Current mach absolute time, in ticks.
    var now: () -> UInt64

    static let system: iTermEventTimestampNormalizer = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return iTermEventTimestampNormalizer(numer: UInt64(info.numer),
                                             denom: UInt64(info.denom),
                                             now: { mach_absolute_time() })
    }()

    func nanoseconds(_ timestamp: CGEventTimestamp) -> UInt64 {
        guard numer != denom else {
            return timestamp
        }
        let nowNanoseconds = ticksToNanoseconds(now())
        let fromTicks = ticksToNanoseconds(timestamp)
        return distance(timestamp, nowNanoseconds) <= distance(fromTicks, nowNanoseconds) ? timestamp : fromTicks
    }

    private func ticksToNanoseconds(_ ticks: UInt64) -> UInt64 {
        let (product, overflow) = ticks.multipliedReportingOverflow(by: numer)
        if overflow {
            return UInt64.max
        }
        return product / denom
    }
}

private func distance(_ a: UInt64, _ b: UInt64) -> UInt64 {
    return a > b ? a - b : b - a
}

// Remembers the most recent events a tap handled so the app can tell them apart from events that
// reached it some other way. It identifies events by timestamp and type rather than marking them,
// because other tools tag their synthetic events in kCGEventSourceUserData and rely on the tag
// surviving. The keycode and flags aren't part of the identity because the app's copy may have been
// remapped (swapped modifiers, Fn translation, the leader flag) when the tap's wasn't, or the
// reverse. The app's copy isn't stamped quite when the tap's was (a few milliseconds later on Apple
// silicon), so timestamps match within a tolerance, and a lookup takes the closest match.
// Main thread only.
@objc(iTermRecentEventLog)
class iTermRecentEventLog: NSObject {
    private struct Key {
        var nanoseconds: UInt64
        var type: CGEventType
    }

    private let capacity: Int
    private let tolerance: UInt64
    private let normalizer: iTermEventTimestampNormalizer
    private var keys = [Key?]()
    private var next = 0

    @objc(initWithCapacity:tolerance:)
    convenience init(capacity: Int, tolerance: TimeInterval) {
        self.init(capacity: capacity, tolerance: tolerance, normalizer: .system)
    }

    init(capacity: Int, tolerance: TimeInterval, normalizer: iTermEventTimestampNormalizer) {
        it_assert(capacity > 0)
        it_assert(tolerance >= 0)
        self.capacity = capacity
        self.tolerance = UInt64(tolerance * 1_000_000_000)
        self.normalizer = normalizer
        super.init()
    }

    private func key(_ event: CGEvent) -> Key {
        return Key(nanoseconds: normalizer.nanoseconds(event.timestamp), type: event.type)
    }

    // The index of the recorded event closest in time to `event`, if any is close enough.
    private func indexOfClosestMatch(_ event: CGEvent) -> Int? {
        let wanted = key(event)
        var bestIndex: Int?
        var bestDistance = UInt64.max
        for (i, candidate) in keys.enumerated() {
            guard let candidate, candidate.type == wanted.type else {
                continue
            }
            let d = distance(candidate.nanoseconds, wanted.nanoseconds)
            if d <= tolerance && d < bestDistance {
                bestIndex = i
                bestDistance = d
            }
        }
        return bestIndex
    }

    @objc(recordEvent:)
    func record(_ event: CGEvent) {
        let key = key(event)
        if keys.count < capacity {
            keys.append(key)
        } else {
            keys[next] = key
        }
        next = (next + 1) % capacity
    }

    // Returns whether a recorded event matches. Asking again about the same event gives the same
    // answer.
    @objc(containsEvent:)
    func contains(_ event: CGEvent) -> Bool {
        return indexOfClosestMatch(event) != nil
    }

    // Returns whether a recorded event matches, and forgets the match. Use this when each recorded
    // event stands for one copy that pairs with exactly one other copy.
    @objc(consumeEvent:)
    func consume(_ event: CGEvent) -> Bool {
        guard let i = indexOfClosestMatch(event) else {
            return false
        }
        keys[i] = nil
        return true
    }
}

// While a listen-only flags-changed tap is installed, both it and the app may see a flags-changed
// event, in either order, and either may miss it: the app gets only events sent to a window of its
// own, and the tap may have silently stopped, as it may once the app is replaced on disk. This
// decides which copy reaches observers so they hear each event once. The first copy to arrive is
// reported and recorded, and the second uses up the record and is dropped. If two events close
// together pair up with each other's copies, each copy still cancels exactly one other, so
// observers still hear each event once. Main thread only.
@objc(iTermListenOnlyFlagsChangedPairing)
class iTermListenOnlyFlagsChangedPairing: NSObject {
    // Copies the tap reported that the app hasn't received.
    private let reported: iTermRecentEventLog
    // Copies the app reported that the tap hasn't seen.
    private let injected: iTermRecentEventLog

    @objc override convenience init() {
        self.init(normalizer: .system)
    }

    init(normalizer: iTermEventTimestampNormalizer) {
        // Covers the gap between when the tap's copy and the app's copy of an event were stamped,
        // measured at 0.3 to 4.3 ms.
        let tolerance = 0.025
        reported = iTermRecentEventLog(capacity: 16, tolerance: tolerance, normalizer: normalizer)
        injected = iTermRecentEventLog(capacity: 16, tolerance: tolerance, normalizer: normalizer)
        super.init()
    }

    // The tap saw an event. Returns whether to report it to observers.
    @objc(tapShouldReportEvent:)
    func tapShouldReport(_ event: CGEvent) -> Bool {
        if injected.consume(event) {
            return false
        }
        reported.record(event)
        return true
    }

    // The app received an event. Returns whether to report it to observers.
    @objc(appShouldReportEvent:)
    func appShouldReport(_ event: CGEvent) -> Bool {
        if reported.consume(event) {
            return false
        }
        injected.record(event)
        return true
    }

    // The app received an event after the listen-only tap was replaced by a filtering one. Returns
    // whether the listen-only tap already reported it.
    @objc(listenOnlyTapReportedEvent:)
    func listenOnlyTapReported(_ event: CGEvent) -> Bool {
        return reported.consume(event)
    }
}

// Decides whether a flags-changed event the app received must be injected into the flags tap's
// observers because the tap didn't already report it.
//
// While iTerm2 is active the tap reports each event synchronously, before the app receives it.
// Around activation, the filtering tap may still think iTerm2 is inactive and defer the report to
// the main thread, so the app can receive the event before or after the deferred report runs.
// Either way observers must hear about it exactly once.
@objc(iTermFlagsChangedLedger)
class iTermFlagsChangedLedger: NSObject {
    // Reports made since the app last received an event. Main thread only.
    private var deliveries = 0
    // Deferred reports a received event was already attributed to. Main thread only.
    private var claimedPending = 0
    // Deferred reports not yet run. Incremented on the filter thread.
    private let pending = OSAllocatedUnfairLock(initialState: 0)

    // Reports made since the app last received an event or since -reset.
    @objc var deliveryCount: Int {
        return deliveries
    }

    // The tap reported an event synchronously.
    @objc func eventTapDidDeliverEvent() {
        deliveries += 1
    }

    // The tap will report an event later on the main thread. Safe to call from any thread.
    @objc func eventTapWillDeliverEventLater() {
        pending.withLock { $0 += 1 }
    }

    // A deferred report ran.
    @objc func eventTapDidDeliverDeferredEvent() {
        if claimedPending > 0 {
            // The app already received this event and didn't inject it.
            claimedPending -= 1
        } else {
            deliveries += 1
        }
        pending.withLock { $0 -= 1 }
    }

    // The app received a flags-changed event. Returns whether to inject it, and starts counting
    // afresh for the next one.
    @objc func appReceivedEventShouldInject() -> Bool {
        let unclaimed = pending.withLock { $0 } - claimedPending
        let inject = deliveries == 0 && unclaimed == 0
        if unclaimed > 0 {
            claimedPending += 1
        }
        deliveries = 0
        return inject
    }

    @objc func reset() {
        deliveries = 0
    }
}
