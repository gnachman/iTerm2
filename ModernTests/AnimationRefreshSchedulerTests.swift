//
//  AnimationRefreshSchedulerTests.swift
//  iTerm2
//

import XCTest
@testable import iTerm2SharedARC

final class AnimationRefreshSchedulerTests: XCTestCase {
    private var now: TimeInterval = 0
    // The time the one wake-up is due, or nil when none is set.
    private var wakeDue: TimeInterval?
    private var wakesSet = 0
    private var refreshes = 0
    private var scheduler: AnimationRefreshScheduler!

    override func setUp() {
        super.setUp()
        scheduler = AnimationRefreshScheduler(clock: { [unowned self] in now },
                                              setWake: { [unowned self] delay in
            wakeDue = now + delay
            wakesSet += 1
        })
        scheduler.refresh = { [unowned self] in refreshes += 1 }
    }

    // Moves the clock to `time`, firing the wake-up if it is due by then.
    private func runUntil(_ time: TimeInterval) {
        now = time
        if let due = wakeDue, due <= time {
            wakeDue = nil
            scheduler.wakeDidFire()
        }
    }

    private func ask(_ delay: TimeInterval, canSchedule: Bool = true) -> Bool {
        return scheduler.shouldStayActive(secondsUntilNextFrame: delay, activeWindow: 0.1, canSchedule: canSchedule)
    }

    func testNoFrameDueDoesNothing() {
        XCTAssertFalse(ask(.infinity))
        XCTAssertNil(wakeDue)
    }

    func testFrameDueSoonStaysActiveWithoutScheduling() {
        XCTAssertTrue(ask(0.04))
        XCTAssertNil(wakeDue)
    }

    func testFrameDueLaterSchedulesOneRefreshWhenItIsDue() {
        XCTAssertFalse(ask(2))
        // Refreshes in between ask again; they must not set the wake-up again.
        runUntil(0.5)
        XCTAssertFalse(ask(1.5))
        XCTAssertEqual(wakesSet, 1)
        runUntil(1.99)
        XCTAssertEqual(refreshes, 0)
        runUntil(2)
        XCTAssertEqual(refreshes, 1)
    }

    func testSoonerFrameReplacesTheScheduledRefresh() {
        _ = ask(2)
        _ = ask(0.5)
        XCTAssertEqual(wakeDue, 0.5, "the one wake-up moves sooner")
        runUntil(2)
        XCTAssertEqual(refreshes, 1)
    }

    func testRefreshCanBeScheduledAgainAfterOneFires() {
        _ = ask(1)
        runUntil(1)
        _ = ask(1)
        runUntil(2)
        XCTAssertEqual(refreshes, 2)
    }

    func testNothingIsScheduledWhenSchedulingIsNotAllowed() {
        XCTAssertFalse(ask(2, canSchedule: false))
        XCTAssertNil(wakeDue)
    }

    // The real timer fires and brings a refresh.
    func testTheRealTimerBringsARefresh() {
        let scheduler = AnimationRefreshScheduler()
        let refreshed = expectation(description: "refresh")
        scheduler.refresh = { refreshed.fulfill() }
        XCTAssertFalse(scheduler.shouldStayActive(secondsUntilNextFrame: 0.05, activeWindow: 0.01, canSchedule: true))
        wait(for: [refreshed], timeout: 10)
    }

    // The active window comes from the cadence actually in use, which the adaptive frame rate and
    // low power mode can make slower than the configured active rate.
    func testForegroundIntervalFollowsTheAdaptiveAndLowPowerRates() throws {
        let controller = try XCTUnwrap(iTermUpdateCadenceController())
        var state = iTermUpdateCadenceState()
        state.active = true
        state.visible = true
        state.useAdaptiveFrameRate = true
        state.adaptiveFrameRateThroughputThreshold = 10000
        state.slowFrameRate = 15
        state.estimatedThroughput = 0
        XCTAssertEqual(controller.foregroundInterval(for: state), 1.0 / 15, accuracy: 0.0001,
                       "with no throughput the slow rate is used")
        state.useAdaptiveFrameRate = false
        state.lowPowerMode = true
        let lowPowerInterval = 1.0 / Double(max(1, iTermAdvancedSettingsModel.lowPowerModeFrameRate()))
        XCTAssertGreaterThanOrEqual(controller.foregroundInterval(for: state), lowPowerInterval - 0.0001)
    }

    // A session the phone streams updates at least 15 times a second, whether or not the Mac
    // shows it, but a faster cadence is left alone.
    func testStreamingCapsTheInterval() {
        var state = iTermUpdateCadenceState()
        XCTAssertEqual(iTermUpdateCadenceController.intervalCapped(forStreaming: 1, state: state), 1,
                       "a session that is not streamed keeps its interval")
        state.streaming = true
        XCTAssertEqual(iTermUpdateCadenceController.intervalCapped(forStreaming: 1, state: state),
                       1.0 / 15, accuracy: 0.0001,
                       "the background interval is shortened while streaming")
        XCTAssertEqual(iTermUpdateCadenceController.intervalCapped(forStreaming: 1.0 / 60, state: state),
                       1.0 / 60, accuracy: 0.0001,
                       "a faster interval is not slowed down")
    }
}
