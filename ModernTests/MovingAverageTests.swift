//
//  MovingAverageTests.swift
//  ModernTests
//
//  Tests for MovingAverage, an exponential moving average with a timer
//  that can be paused and resumed. The Metal driver keeps one for the
//  frame rate and one for the time taken to get a drawable, and a session
//  keeps one for the interval between bells.
//
//  The timer reads the real clock and cannot be given another one. The
//  tests about time therefore never assume how long anything takes: they
//  read the clock themselves before and after each step, so that every
//  bound they check holds however slow the machine is, and where they
//  need time to pass they wait until the clock has moved on.
//

import XCTest
@testable import iTerm2SharedARC

final class MovingAverageTests: XCTestCase {
    // Elapsed times are differences of two clock readings of about 8e8
    // seconds since 2001, where one unit in the last place of a Double is
    // about 1.2e-7 seconds. Each bound below allows this much for the
    // rounding of those few subtractions.
    private let clockRounding: TimeInterval = 1e-6

    // How long the tests let the clock run when they need elapsed time to
    // be clearly greater than the rounding above.
    private let interval: TimeInterval = 0.01

    private func now() -> TimeInterval {
        return Date.timeIntervalSinceReferenceDate
    }

    // Spins until the clock reads at least `time`. This waits for the
    // clock to move rather than for a fixed duration, so a slow machine
    // only makes it return later.
    private func waitForClock(toReach time: TimeInterval) {
        while now() < time {
        }
    }

    // MARK: - The average

    func testANewAverageIsEmptyWithAlphaOneHalf() {
        let average = MovingAverage()
        XCTAssertEqual(average.alpha, 0.5, "alpha starts at 0.5")
        XCTAssertEqual(average.value, 0, "value starts at 0")
        XCTAssertEqual(average.numberOfMeasurements, 0, "numberOfMeasurements starts at 0")
        XCTAssertFalse(average.timerStarted, "timerStarted is false before startTimer")
        XCTAssertFalse(average.haveStartedTimer(), "haveStartedTimer is false before startTimer")
    }

    func testTheFirstValueIsTakenAsIs() {
        let average = MovingAverage()
        average.alpha = 0.75
        average.addValue(0.3)
        XCTAssertEqual(average.value, 0.3, "the first value is the average")
        XCTAssertEqual(average.numberOfMeasurements, 1, "the first value is counted")
    }

    func testLaterValuesAreBlendedWithTheDefaultAlpha() {
        let average = MovingAverage()
        average.addValue(1)
        average.addValue(3)
        XCTAssertEqual(average.value, 2, "0.5 * 1 + 0.5 * 3")
        average.addValue(6)
        XCTAssertEqual(average.value, 4, "0.5 * 2 + 0.5 * 6")
    }

    func testAlphaWeightsTheOldAverageAndOneMinusAlphaTheNewValue() {
        let average = MovingAverage()
        average.alpha = 0.75
        average.addValue(4)
        average.addValue(8)
        XCTAssertEqual(average.value, 5, "0.75 * 4 + 0.25 * 8")
    }

    func testAlphaOfOneKeepsTheFirstValueAndAlphaOfZeroKeepsTheLast() {
        let keeping = MovingAverage()
        keeping.alpha = 1
        keeping.addValue(7)
        keeping.addValue(100)
        XCTAssertEqual(keeping.value, 7, "alpha 1 ignores new values")

        let replacing = MovingAverage()
        replacing.alpha = 0
        replacing.addValue(7)
        replacing.addValue(100)
        XCTAssertEqual(replacing.value, 100, "alpha 0 takes each new value")
    }

    // On arm64 the blend is computed as alpha * old + ((1 - alpha) * new)
    // with one rounding for the multiply and the add together, which is
    // what the fused multiply-add instruction gives. For these inputs that
    // gives exactly 0.15. On x86_64 there is no fused multiply-add, each
    // product is rounded separately, and the same inputs give
    // 0.15000000000000002.
    func testTheBlendRoundsOnceForTheOldValuesProductAndTheSum() {
        let average = MovingAverage()
        average.alpha = 0.75
        average.addValue(0.1)
        average.addValue(0.3)
#if arch(arm64)
        let expected = 0.15
#else
        let expected = 0.15000000000000002
#endif
        XCTAssertEqual(average.value.bitPattern, expected.bitPattern,
                       "blend of 0.1 and 0.3 with alpha 0.75 is \(average.value)")
    }

    // Each average keeps its own state: values, alpha and timer changes made
    // to one never show up in another, whatever order they come in.
    func testInstancesShareNoState() {
        let first = MovingAverage()
        let second = MovingAverage()
        first.alpha = 0.75
        first.addValue(4)
        second.addValue(10)
        first.addValue(8)
        second.addValue(20)
        XCTAssertEqual(first.value, 5, "0.75 * 4 + 0.25 * 8")
        XCTAssertEqual(second.value, 15, "0.5 * 10 + 0.5 * 20")
        XCTAssertEqual(first.numberOfMeasurements, 2)
        XCTAssertEqual(second.numberOfMeasurements, 2)
        XCTAssertEqual(second.alpha, 0.5, "setting one average's alpha leaves another's alone")

        first.startTimer()
        XCTAssertTrue(first.timerStarted)
        XCTAssertFalse(second.timerStarted, "starting one timer leaves another stopped")

        second.reset()
        XCTAssertEqual(first.value, 5, "resetting one average leaves another's value")
        XCTAssertEqual(first.numberOfMeasurements, 2, "resetting one average leaves another's count")
        XCTAssertTrue(first.timerStarted, "resetting one average leaves another's timer")
        second.addValue(3)
        first.addValue(9)
        XCTAssertEqual(second.value, 3, "after its reset an average takes the next value as is")
        XCTAssertEqual(first.value, 6, "0.75 * 5 + 0.25 * 9")
    }

    func testNumberOfMeasurementsCountsEveryValue() {
        let average = MovingAverage()
        for i in 1...5 {
            average.addValue(Double(i))
            XCTAssertEqual(average.numberOfMeasurements, i, "numberOfMeasurements after \(i) values")
        }
    }

    // Setting the value directly does not count as a measurement, so the
    // next value added replaces it instead of being blended with it. Once
    // a value has been added, a value set directly is blended with the next.
    func testSettingTheValueIsNotAMeasurement() {
        let average = MovingAverage()
        average.value = 5
        XCTAssertEqual(average.value, 5)
        XCTAssertEqual(average.numberOfMeasurements, 0, "setting the value is not counted")
        average.addValue(1)
        XCTAssertEqual(average.value, 1, "the first value added replaces a value set directly")
        XCTAssertEqual(average.numberOfMeasurements, 1)
        average.value = 10
        average.addValue(2)
        XCTAssertEqual(average.value, 6, "after a measurement, a value set directly is blended: 0.5 * 10 + 0.5 * 2")
        XCTAssertEqual(average.numberOfMeasurements, 2)
    }

    func testResetClearsTheAverageAndTheTimerButKeepsAlpha() {
        let average = MovingAverage()
        average.alpha = 0.75
        average.addValue(4)
        average.addValue(8)
        average.startTimer()
        average.pauseTimer()
        average.reset()
        XCTAssertEqual(average.alpha, 0.75, "reset keeps alpha")
        XCTAssertEqual(average.value, 0, "reset clears value")
        XCTAssertEqual(average.numberOfMeasurements, 0, "reset clears numberOfMeasurements")
        XCTAssertFalse(average.timerStarted, "reset stops the timer")
        XCTAssertFalse(average.haveStartedTimer(), "reset stops the timer (haveStartedTimer)")
        average.addValue(20)
        XCTAssertEqual(average.value, 20, "after reset the next value is taken as is")
    }

    // A reset clears the pause too, so after a reset of a paused timer the
    // elapsed time is again the time since the reference date.
    func testResetClearsThePause() {
        let average = MovingAverage()
        average.startTimer()
        average.pauseTimer()
        let afterPause = now()
        waitForClock(toReach: afterPause + interval)
        average.reset()
        let before = now()
        let elapsed = average.timeSinceTimerStarted
        let after = now()
        XCTAssertGreaterThanOrEqual(elapsed, before, "a reset timer is not paused")
        XCTAssertLessThanOrEqual(elapsed, after, "a reset timer is not paused")
    }

    // MARK: - The timer

    // Before the timer is started its start time is 0, so the elapsed time
    // is the time since the reference date.
    func testTimeSinceTimerStartedBeforeStartIsTheTimeSinceTheReferenceDate() {
        let average = MovingAverage()
        let before = now()
        let elapsed = average.timeSinceTimerStarted
        let after = now()
        XCTAssertGreaterThanOrEqual(elapsed, before)
        XCTAssertLessThanOrEqual(elapsed, after)
    }

    func testStartTimerMeasuresFromTheMomentItIsCalled() {
        let average = MovingAverage()
        let beforeStart = now()
        average.startTimer()
        let afterStart = now()
        XCTAssertTrue(average.timerStarted, "timerStarted after startTimer")
        XCTAssertTrue(average.haveStartedTimer(), "haveStartedTimer after startTimer")
        waitForClock(toReach: afterStart + interval)
        let beforeRead = now()
        let elapsed = average.timeSinceTimerStarted
        let afterRead = now()
        XCTAssertGreaterThanOrEqual(elapsed, beforeRead - afterStart - clockRounding)
        XCTAssertLessThanOrEqual(elapsed, afterRead - beforeStart + clockRounding)
    }

    func testPauseFreezesTheElapsedTimeAtThePause() {
        let average = MovingAverage()
        let beforeStart = now()
        average.startTimer()
        let afterStart = now()
        waitForClock(toReach: afterStart + interval)
        let beforePause = now()
        average.pauseTimer()
        let afterPause = now()
        let paused = average.timeSinceTimerStarted
        XCTAssertGreaterThanOrEqual(paused, beforePause - afterStart - clockRounding,
                                    "the elapsed time stops at the pause")
        XCTAssertLessThanOrEqual(paused, afterPause - beforeStart + clockRounding,
                                 "the elapsed time stops at the pause")
        XCTAssertTrue(average.timerStarted, "a paused timer is still started")
        waitForClock(toReach: afterPause + interval)
        XCTAssertEqual(average.timeSinceTimerStarted, paused, "a paused timer does not advance")
    }

    func testResumeContinuesFromTheTimeElapsedBeforeThePause() {
        let average = MovingAverage()
        average.startTimer()
        let afterStart = now()
        waitForClock(toReach: afterStart + interval)
        average.pauseTimer()
        let paused = average.timeSinceTimerStarted
        let afterPause = now()
        waitForClock(toReach: afterPause + interval)
        let beforeResume = now()
        average.resumeTimer()
        let afterResume = now()
        let resumed = average.timeSinceTimerStarted
        let afterRead = now()
        XCTAssertGreaterThanOrEqual(resumed, paused - clockRounding,
                                    "the time during the pause is not counted, the time before it is")
        XCTAssertLessThanOrEqual(resumed, paused + (afterRead - beforeResume) + clockRounding,
                                 "the time during the pause is not counted")
        waitForClock(toReach: afterResume + interval)
        XCTAssertGreaterThanOrEqual(average.timeSinceTimerStarted, paused + interval - clockRounding,
                                    "a resumed timer advances")
        // A resumed timer can be paused again.
        average.pauseTimer()
        let pausedAgain = average.timeSinceTimerStarted
        let afterSecondPause = now()
        waitForClock(toReach: afterSecondPause + interval)
        XCTAssertEqual(average.timeSinceTimerStarted, pausedAgain, "a timer paused again does not advance")
    }

    // Starting the timer again while it is paused restarts it and clears the
    // pause, so it runs from the new start.
    func testStartingAPausedTimerRestartsIt() {
        let average = MovingAverage()
        average.startTimer()
        average.pauseTimer()
        let afterPause = now()
        waitForClock(toReach: afterPause + interval)
        let beforeRestart = now()
        average.startTimer()
        let afterRestart = now()
        waitForClock(toReach: afterRestart + interval)
        let beforeRead = now()
        let elapsed = average.timeSinceTimerStarted
        let afterRead = now()
        XCTAssertGreaterThanOrEqual(elapsed, beforeRead - afterRestart - clockRounding,
                                    "a restarted timer runs from the restart")
        XCTAssertLessThanOrEqual(elapsed, afterRead - beforeRestart + clockRounding,
                                 "a restarted timer runs from the restart")
    }
}
