//
//  iTermScrollAccumulatorTests.swift
//  ModernTests
//
//  Tests for iTermScrollAccumulator, which turns scroll wheel and trackpad
//  events into a number of lines (or columns) to scroll. The modern algorithm,
//  deltaForEvent:increment:, rounds each mouse wheel event on its own when the
//  sensitivity is 1, accumulates fractions otherwise and for trackpad events,
//  rounds quickly when the direction turns around, and raises the result to the
//  power of the scroll wheel acceleration setting. The legacy algorithm,
//  legacyDeltaForEvent:increment:, has no turnaround or acceleration; it
//  accumulates, except with the sensitive scroll wheel setting, when it rounds
//  each event's delta away from zero.
//
//  Events are real scroll wheel events built from given values. Every delta is
//  a multiple of 1/4, which the event's 16.16 fixed point fields hold exactly,
//  so the arithmetic can be compared exactly. The advanced settings the class
//  reads are pinned for each test, so nothing depends on this Mac's settings.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermScrollAccumulatorTests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        pinAdvancedSetting("ScrollWheelAcceleration", to: 1.0)
        pinAdvancedSetting("FastTrackpad", to: true)
        pinAdvancedSetting("SensitiveScrollWheel", to: false)
    }

    // MARK: - Defaults and non-scroll events

    func testDefaults() {
        let accumulator = iTermScrollAccumulator()
        XCTAssertTrue(accumulator.isVertical)
        XCTAssertEqual(accumulator.sensitivity, 1.0)
    }

    func testNonScrollEventGivesZero() throws {
        let accumulator = iTermScrollAccumulator()
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown,
                                                     location: .zero,
                                                     modifierFlags: [],
                                                     timestamp: 0,
                                                     windowNumber: 0,
                                                     context: nil,
                                                     eventNumber: 0,
                                                     clickCount: 1,
                                                     pressure: 1))
        XCTAssertEqual(accumulator.delta(for: event, increment: 10), 0)
    }

    // MARK: - Mouse wheel (no phase and no momentum phase)

    func testWheelWithSensitivityOneScrollsAtLeastOneLinePerEvent() throws {
        let accumulator = iTermScrollAccumulator()
        XCTAssertEqual(try modern(accumulator, [wheel(0.25), wheel(0.25), wheel(-0.25)]),
                       [1, 1, -1])
    }

    func testWheelWithSensitivityOneRoundsHalfAwayFromZero() throws {
        let accumulator = iTermScrollAccumulator()
        XCTAssertEqual(try modern(accumulator, [wheel(2.5), wheel(-2.5), wheel(2.25), wheel(-1.75)]),
                       [3, -3, 2, -2])
    }

    func testWheelWithZeroDeltaGivesZero() throws {
        let accumulator = iTermScrollAccumulator()
        XCTAssertEqual(try modern(accumulator, [wheel(0)]), [0])
    }

    func testWheelWithOtherSensitivityAccumulatesScaledDelta() throws {
        let accumulator = iTermScrollAccumulator()
        accumulator.sensitivity = 0.5
        XCTAssertEqual(try modern(accumulator, [wheel(1), wheel(1), wheel(1)]), [0, 1, 0])
    }

    func testWheelReturnsWholePartTowardZeroAndKeepsTheFraction() throws {
        let positive = iTermScrollAccumulator()
        positive.sensitivity = 2
        XCTAssertEqual(try modern(positive, [wheel(1.75), wheel(0.25)]), [3, 1])

        let negative = iTermScrollAccumulator()
        negative.sensitivity = 2
        XCTAssertEqual(try modern(negative, [wheel(-1.75), wheel(-0.25)]), [-3, -1])
    }

    // When the direction turns around, the unscaled delta of the new event is
    // rounded half away from zero and the accumulated fraction is dropped.
    func testWheelTurnaroundRoundsUnscaledDeltaAndClearsTheAccumulator() throws {
        let accumulator = iTermScrollAccumulator()
        accumulator.sensitivity = 0.75
        XCTAssertEqual(try modern(accumulator, [wheel(1), wheel(-0.5), wheel(1.25)]), [0, -1, 0])
    }

    // MARK: - Acceleration

    func testAccelerationRaisesTheResultToItsPowerAndKeepsTheSign() throws {
        pinAdvancedSetting("ScrollWheelAcceleration", to: 2.0)
        let accumulator = iTermScrollAccumulator()
        XCTAssertEqual(try modern(accumulator, [wheel(3), wheel(-3)]), [9, -9])
    }

    func testFractionalAccelerationGivesFractionalResult() throws {
        pinAdvancedSetting("ScrollWheelAcceleration", to: 0.5)
        let accumulator = iTermScrollAccumulator()
        let results = try modern(accumulator, [wheel(2)])
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results[0], CGFloat(2.0.squareRoot()), accuracy: 1e-12)
    }

    // A negative acceleration is treated as 0, so every event scrolls by one
    // line, and an event that moves nothing counts as negative.
    func testNegativeAccelerationIsTreatedAsZero() throws {
        pinAdvancedSetting("ScrollWheelAcceleration", to: -1.0)
        let accumulator = iTermScrollAccumulator()
        XCTAssertEqual(try modern(accumulator, [wheel(3), wheel(-3), wheel(0)]), [1, -1, -1])
    }

    // MARK: - Trackpad (a phase or a momentum phase, precise deltas)

    func testFastTrackpadRoundsDeltaAwayFromZero() throws {
        let accumulator = iTermScrollAccumulator()
        XCTAssertEqual(try modern(accumulator, [trackpad(delta: 0.25, scrolling: 5),
                                                trackpad(delta: -0.25, scrolling: 5),
                                                trackpad(delta: 1.25, scrolling: 5)]),
                       [1, -1, 2])
    }

    func testFastTrackpadAccumulatesScaledDelta() throws {
        let accumulator = iTermScrollAccumulator()
        accumulator.sensitivity = 0.5
        XCTAssertEqual(try modern(accumulator, [trackpad(delta: 0.25, scrolling: 5),
                                                trackpad(delta: 0.25, scrolling: 5)]),
                       [0, 1])
    }

    func testSlowTrackpadDividesScrollingDeltaByIncrement() throws {
        pinAdvancedSetting("FastTrackpad", to: false)
        let accumulator = iTermScrollAccumulator()
        XCTAssertEqual(try modern(accumulator, [trackpad(scrolling: 5),
                                                trackpad(scrolling: 5),
                                                trackpad(scrolling: 15),
                                                trackpad(scrolling: 5)]),
                       [0, 1, 1, 1])

        let negative = iTermScrollAccumulator()
        XCTAssertEqual(try modern(negative, [trackpad(scrolling: -5), trackpad(scrolling: -5)]),
                       [0, -1])

        let smallIncrement = iTermScrollAccumulator()
        XCTAssertEqual(try modern(smallIncrement, [trackpad(scrolling: 5)], increment: 2.5), [2])
    }

    func testTrackpadBeganPhaseClearsTheAccumulator() throws {
        pinAdvancedSetting("FastTrackpad", to: false)
        let accumulator = iTermScrollAccumulator()
        XCTAssertEqual(try modern(accumulator, [trackpad(scrolling: 5, phase: .changed),
                                                trackpad(scrolling: 5, phase: .began),
                                                trackpad(scrolling: 5, phase: .changed)]),
                       [0, 0, 1])
    }

    func testTrackpadEndedPhaseKeepsTheAccumulator() throws {
        pinAdvancedSetting("FastTrackpad", to: false)
        let accumulator = iTermScrollAccumulator()
        XCTAssertEqual(try modern(accumulator, [trackpad(scrolling: 5, phase: .changed),
                                                trackpad(scrolling: 0, phase: .ended),
                                                trackpad(scrolling: 5, phase: .changed)]),
                       [0, 0, 1])
    }

    func testMomentumOnlyEventAccumulatesLikeTrackpad() throws {
        pinAdvancedSetting("FastTrackpad", to: false)
        let accumulator = iTermScrollAccumulator()
        XCTAssertEqual(try modern(accumulator, [trackpad(scrolling: 5, phase: [], momentum: .changed),
                                                trackpad(scrolling: 5, phase: [], momentum: .changed)]),
                       [0, 1])
    }

    // On a trackpad the turnaround rounds the scaled delta (here -0.375, which
    // rounds to 0) and still drops the accumulated fraction.
    func testTrackpadTurnaroundRoundsScaledDeltaAndClearsTheAccumulator() throws {
        pinAdvancedSetting("FastTrackpad", to: false)
        let accumulator = iTermScrollAccumulator()
        accumulator.sensitivity = 0.75
        XCTAssertEqual(try modern(accumulator, [trackpad(scrolling: 10),
                                                trackpad(scrolling: -5),
                                                trackpad(scrolling: 13)]),
                       [0, 0, 0])
    }

    func testResetClearsTheAccumulator() throws {
        pinAdvancedSetting("FastTrackpad", to: false)
        let accumulator = iTermScrollAccumulator()
        XCTAssertEqual(try modern(accumulator, [trackpad(scrolling: 5)]), [0])
        accumulator.reset()
        XCTAssertEqual(try modern(accumulator, [trackpad(scrolling: 5)]), [0])
        XCTAssertEqual(try modern(accumulator, [trackpad(scrolling: 5)]), [1])
    }

    // MARK: - Horizontal

    func testHorizontalUsesTheXAxis() throws {
        let wheelAccumulator = iTermScrollAccumulator()
        wheelAccumulator.isVertical = false
        XCTAssertEqual(try modern(wheelAccumulator, [wheel(3, dx: 0.25)]), [1])

        let fastAccumulator = iTermScrollAccumulator()
        fastAccumulator.isVertical = false
        XCTAssertEqual(try modern(fastAccumulator, [trackpad(delta: 3, scrolling: 20, deltaX: -0.25, scrollingX: 5)]),
                       [-1])

        pinAdvancedSetting("FastTrackpad", to: false)
        let slowAccumulator = iTermScrollAccumulator()
        slowAccumulator.isVertical = false
        XCTAssertEqual(try modern(slowAccumulator, [trackpad(scrolling: 20, scrollingX: 5),
                                                    trackpad(scrolling: 20, scrollingX: 5)]),
                       [0, 1])
    }

    // MARK: - Legacy algorithm

    func testLegacyAccumulatesAndReturnsWholePartTowardZero() throws {
        let accumulator = iTermScrollAccumulator()
        XCTAssertEqual(try legacy(accumulator, [wheel(0.75), wheel(0.75), wheel(0.5)]), [0, 1, 1])

        let negative = iTermScrollAccumulator()
        XCTAssertEqual(try legacy(negative, [wheel(-0.75), wheel(-0.75)]), [0, -1])
    }

    func testLegacyHasNoTurnaround() throws {
        let accumulator = iTermScrollAccumulator()
        XCTAssertEqual(try legacy(accumulator, [wheel(0.75), wheel(-0.25), wheel(0.5)]), [0, 0, 1])
    }

    // The legacy algorithm divides the scrolling delta of a precise event by
    // the increment whatever the fast trackpad setting, and a began phase does
    // not clear its accumulator.
    func testLegacyPreciseEventDividesScrollingDeltaByIncrement() throws {
        let accumulator = iTermScrollAccumulator()
        XCTAssertEqual(try legacy(accumulator, [trackpad(delta: 3, scrolling: 5, phase: .began),
                                                trackpad(delta: 3, scrolling: 5, phase: .began)]),
                       [0, 1])
    }

    func testLegacyScalesBySensitivity() throws {
        let accumulator = iTermScrollAccumulator()
        accumulator.sensitivity = 0.5
        XCTAssertEqual(try legacy(accumulator, [wheel(1), wheel(1)]), [0, 1])
    }

    func testLegacySensitiveScrollWheelRoundsAwayFromZeroWithoutAccumulating() throws {
        pinAdvancedSetting("SensitiveScrollWheel", to: true)
        let accumulator = iTermScrollAccumulator()
        XCTAssertEqual(try legacy(accumulator, [wheel(0.25), wheel(-0.25), wheel(0), wheel(2.25)]),
                       [1, -1, 0, 3])

        let scaled = iTermScrollAccumulator()
        scaled.sensitivity = 0.5
        XCTAssertEqual(try legacy(scaled, [trackpad(scrolling: 5)]), [1])
    }

    func testLegacyIgnoresAcceleration() throws {
        pinAdvancedSetting("ScrollWheelAcceleration", to: 2.0)
        let accumulator = iTermScrollAccumulator()
        XCTAssertEqual(try legacy(accumulator, [wheel(3)]), [3])
    }

    // MARK: - Helpers

    private func modern(_ accumulator: iTermScrollAccumulator,
                        _ events: [NSEvent],
                        increment: CGFloat = 10) throws -> [CGFloat] {
        events.map { accumulator.delta(for: $0, increment: increment) }
    }

    private func legacy(_ accumulator: iTermScrollAccumulator,
                        _ events: [NSEvent],
                        increment: CGFloat = 10) throws -> [CGFloat] {
        events.map { accumulator.legacyDelta(for: $0, increment: increment) }
    }

    /// A mouse wheel event: line based, imprecise, with no phase and no
    /// momentum phase. Such an event's scrolling delta equals its delta.
    private func wheel(_ dy: Double, dx: Double = 0) throws -> NSEvent {
        let event = try scrollEvent(precise: false,
                                    deltaY: dy, scrollingY: 0,
                                    deltaX: dx, scrollingX: 0,
                                    phase: [], momentum: [])
        XCTAssertFalse(event.hasPreciseScrollingDeltas)
        XCTAssertEqual(event.deltaY, CGFloat(dy))
        XCTAssertEqual(event.scrollingDeltaY, CGFloat(dy))
        XCTAssertEqual(event.deltaX, CGFloat(dx))
        XCTAssertEqual(event.scrollingDeltaX, CGFloat(dx))
        return event
    }

    /// A trackpad event: pixel based, precise, with a phase or a momentum
    /// phase. Its delta and its scrolling delta are set independently.
    private func trackpad(delta: Double = 0,
                          scrolling: Int64,
                          deltaX: Double = 0,
                          scrollingX: Int64 = 0,
                          phase: NSEvent.Phase = .changed,
                          momentum: NSEvent.Phase = []) throws -> NSEvent {
        let event = try scrollEvent(precise: true,
                                    deltaY: delta, scrollingY: scrolling,
                                    deltaX: deltaX, scrollingX: scrollingX,
                                    phase: phase, momentum: momentum)
        XCTAssertTrue(event.hasPreciseScrollingDeltas)
        XCTAssertEqual(event.deltaY, CGFloat(delta))
        XCTAssertEqual(event.scrollingDeltaY, CGFloat(scrolling))
        XCTAssertEqual(event.deltaX, CGFloat(deltaX))
        XCTAssertEqual(event.scrollingDeltaX, CGFloat(scrollingX))
        return event
    }

    private func scrollEvent(precise: Bool,
                             deltaY: Double,
                             scrollingY: Int64,
                             deltaX: Double,
                             scrollingX: Int64,
                             phase: NSEvent.Phase,
                             momentum: NSEvent.Phase) throws -> NSEvent {
        let cgEvent = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil,
                                            units: precise ? .pixel : .line,
                                            wheelCount: 2,
                                            wheel1: 0,
                                            wheel2: 0,
                                            wheel3: 0))
        cgEvent.setIntegerValueField(.scrollWheelEventIsContinuous, value: precise ? 1 : 0)
        cgEvent.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: deltaY)
        cgEvent.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: scrollingY)
        cgEvent.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: deltaX)
        cgEvent.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: scrollingX)
        cgEvent.setIntegerValueField(.scrollWheelEventScrollPhase, value: try scrollPhase(phase))
        cgEvent.setIntegerValueField(.scrollWheelEventMomentumPhase, value: try momentumPhase(momentum))
        let event = try XCTUnwrap(NSEvent(cgEvent: cgEvent))
        XCTAssertEqual(event.type, .scrollWheel)
        XCTAssertEqual(event.phase, phase)
        XCTAssertEqual(event.momentumPhase, momentum)
        return event
    }

    /// Core Graphics numbers scroll phases differently from NSEvent.Phase.
    private func scrollPhase(_ phase: NSEvent.Phase) throws -> Int64 {
        let values: [NSEvent.Phase.RawValue: Int64] = [0: 0,
                                                       NSEvent.Phase.began.rawValue: 1,
                                                       NSEvent.Phase.changed.rawValue: 2,
                                                       NSEvent.Phase.ended.rawValue: 4,
                                                       NSEvent.Phase.cancelled.rawValue: 8]
        return try XCTUnwrap(values[phase.rawValue])
    }

    /// Core Graphics numbers momentum phases differently from NSEvent.Phase.
    private func momentumPhase(_ phase: NSEvent.Phase) throws -> Int64 {
        let values: [NSEvent.Phase.RawValue: Int64] = [0: 0,
                                                       NSEvent.Phase.began.rawValue: 1,
                                                       NSEvent.Phase.changed.rawValue: 2,
                                                       NSEvent.Phase.ended.rawValue: 3]
        return try XCTUnwrap(values[phase.rawValue])
    }
}
