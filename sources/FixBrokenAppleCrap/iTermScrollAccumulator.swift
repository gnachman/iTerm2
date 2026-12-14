//
//  iTermScrollAccumulator.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 3/24/18.
//
// Scroll wheels on macOS are a total shitshow. If you want to understand them read anything but
// the documentation, which is worthless. Here are some useful things which kind of hint at what
// might be going on:
//
// https://chromium.googlesource.com/chromium/blink/+/d40e271ac1613cea1a24eac3cca6efe173cd0696/Source/WebKit/chromium/src/mac/WebInputEventFactory.mm
// https://developer.apple.com/library/content/releasenotes/AppKit/RN-AppKitOlderNotes/

import AppKit

/// Turns scroll wheel and trackpad events into a number of lines (or, when not vertical, columns)
/// to scroll, keeping the fractions that are too small to scroll by until later events add up.
@objc(iTermScrollAccumulator)
class iTermScrollAccumulator: NSObject {
    /// Whether the vertical axis of events is read. Defaults to true.
    @objc var isVertical = true

    /// Defaults to 1. Use a smaller number to reduce sensitivity. Scrolling delta is multiplied by
    /// this value.
    @objc var sensitivity: Double = 1.0

    /// Scrolling not yet returned to the caller, in lines.
    private var accumulatedDelta: CGFloat = 0

    /// The increment passed to the most recent call of `delta(for:increment:)`.
    private var lineHeight: CGFloat = 0

    /// Adds the event's scrolling delta to the accumulator if needed and returns the number of
    /// cells to scroll by. Anything but a scroll wheel event gives 0.
    @objc(deltaForEvent:increment:)
    func delta(for event: NSEvent, increment: CGFloat) -> CGFloat {
        it_betaAssert(Thread.isMainThread, "iTermScrollAccumulator is used only on the main thread")
        lineHeight = increment
        guard event.type == .scrollWheel else {
            return 0
        }
        let accumulated = accumulatedDelta(forScrollEvent: event)
        let sign: CGFloat = accumulated > 0 ? 1 : -1
        let factor = max(0, iTermAdvancedSettingsModel.scrollWheelAcceleration())
        let result = pow(abs(accumulated), factor) * sign
        DLog("deltaForEvent:\(event) lineHeight:\(increment) ^ accel:\(iTermAdvancedSettingsModel.scrollWheelAcceleration()) -> \(result). delta=\(delta(of: event)) scrollingDelta=\(scrollingDelta(of: event)) Accumulator <- \(accumulatedDelta)")
        return result
    }

    /// The legacy algorithm, to be kept around until the new algorithm has been validated. It has
    /// no turnaround, no acceleration, and no reset at the start of a gesture. It accumulates the
    /// scaled delta and returns its whole part, or, when the sensitive scroll wheel setting is on,
    /// rounds each event's delta away from zero without accumulating.
    @objc(legacyDeltaForEvent:increment:)
    func legacyDelta(for event: NSEvent, increment: CGFloat) -> CGFloat {
        it_betaAssert(Thread.isMainThread, "iTermScrollAccumulator is used only on the main thread")
        var delta = scrollingDelta(of: event) * sensitivity
        if event.hasPreciseScrollingDeltas {
            delta /= increment
        }
        if iTermAdvancedSettingsModel.sensitiveScrollWheel() {
            // A NaN delta is neither positive nor negative, so it gives 0.
            if delta > 0 {
                return delta.rounded(.up)
            } else if delta < 0 {
                return delta.rounded(.down)
            } else {
                return 0
            }
        }
        accumulatedDelta += delta
        var amount: CGFloat = 0
        if abs(accumulatedDelta) >= 1 {
            amount = accumulatedDelta.rounded(.towardZero)
            accumulatedDelta -= amount
        }
        return amount
    }

    /// Resets the internal accumulator to 0.
    @objc
    func reset() {
        it_betaAssert(Thread.isMainThread, "iTermScrollAccumulator is used only on the main thread")
        accumulatedDelta = 0
    }

    // MARK: - Private

    /// Gets a delta out of the event with the most precision available and a consistent
    /// interpretation, in lines.
    private func adjustedDelta(for event: NSEvent) -> CGFloat {
        DLog("scrollingDelta=\(scrollingDelta(of: event)) delta=\(delta(of: event)) lineHeight=\(lineHeight) hasPreciseScrollingDeltas=\(event.hasPreciseScrollingDeltas) fastTrackpad=\(iTermAdvancedSettingsModel.fastTrackpad()) _lineHeight=\(lineHeight)")
        if event.hasPreciseScrollingDeltas {
            if iTermAdvancedSettingsModel.fastTrackpad() {
                // This is based on what Terminal.app does. See issue 9427.
                return delta(of: event).rounded(.awayFromZero)
            }
            return scrollingDelta(of: event) / lineHeight
        } else {
            return scrollingDelta(of: event)
        }
    }

    /// The non-trackpad code path. With a sensitivity of 1 each event scrolls on its own by its
    /// delta rounded half away from zero, and by at least one line when its delta is not zero.
    /// Otherwise the scaled delta is accumulated.
    private func accumulatedDelta(forMouseWheelEvent event: NSEvent) -> CGFloat {
        let delta = adjustedDelta(for: event)
        if sensitivity == 1.0 {
            let roundDelta = it_floatToInteger(delta.rounded(), to: Int32.self)
            if roundDelta == 0 && delta != 0 {
                return delta > 0 ? 1 : -1
            } else {
                return CGFloat(roundDelta)
            }
        }
        accumulatedDelta += delta * sensitivity
        return takeWholePortion(withDelta: delta)
    }

    private func shouldBeginAccumulating(for event: NSEvent) -> Bool {
        return event.phase == .began
    }

    private func shouldEndAccumulating(for event: NSEvent) -> Bool {
        let phase = event.phase
        return phase == .ended || phase == .cancelled
    }

    /// The trackpad code path: the accumulator starts again at the beginning of a gesture.
    private func accumulatedDelta(forTrackpadEvent event: NSEvent) -> CGFloat {
        if shouldBeginAccumulating(for: event) {
            accumulatedDelta = 0
        }
        let delta = adjustedDelta(for: event) * sensitivity
        accumulatedDelta += delta
        return takeWholePortion(withDelta: delta)
    }

    /// Deltas are accumulated into `accumulatedDelta`. When it is large (at least 1), its integer
    /// part is returned, which enables quick scrolling that feels like a natural trackpad. When
    /// `delta` and the accumulator have opposite signs the direction has turned around: `delta` is
    /// rounded so that scrolling turns around quickly (a magnitude of 0.5 is enough to move), and
    /// the accumulator is cleared. Otherwise 0 is returned and accumulation continues.
    private func takeWholePortion(withDelta delta: CGFloat) -> CGFloat {
        let roundDelta: Int32
        if abs(accumulatedDelta) >= 1 {
            roundDelta = it_floatToInteger(accumulatedDelta.rounded(.towardZero), to: Int32.self)
            accumulatedDelta -= CGFloat(roundDelta)
        } else if delta * accumulatedDelta < 0 {
            roundDelta = it_floatToInteger(delta.rounded(), to: Int32.self)
            accumulatedDelta = 0
        } else {
            roundDelta = 0
        }
        return CGFloat(roundDelta)
    }

    private func accumulatedDelta(forScrollEvent event: NSEvent) -> CGFloat {
        if event.phase == [] && event.momentumPhase == [] {
            // Mouse wheel
            return accumulatedDelta(forMouseWheelEvent: event)
        } else {
            // Something modern like a trackpad
            return accumulatedDelta(forTrackpadEvent: event)
        }
    }

    private func delta(of event: NSEvent) -> CGFloat {
        return isVertical ? event.deltaY : event.deltaX
    }

    private func scrollingDelta(of event: NSEvent) -> CGFloat {
        return isVertical ? event.scrollingDeltaY : event.scrollingDeltaX
    }
}
