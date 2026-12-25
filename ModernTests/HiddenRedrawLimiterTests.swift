//
//  HiddenRedrawLimiterTests.swift
//  ModernTests
//

import AppKit
import XCTest
@testable import iTerm2SharedARC

final class HiddenRedrawLimiterTests: XCTestCase {
    private var now: TimeInterval = 100
    // The time the one wake-up is due, or nil when none is set.
    private var wakeDue: TimeInterval?
    private var draws: [NSRect] = []
    private var limiter: HiddenRedrawLimiter!

    private let lineA = NSRect(x: 0, y: 10, width: 100, height: 10)
    private let lineB = NSRect(x: 0, y: 30, width: 100, height: 10)

    override func setUp() {
        super.setUp()
        limiter = HiddenRedrawLimiter(minimumInterval: 1,
                                      clock: { [unowned self] in now },
                                      setWake: { [unowned self] delay in wakeDue = now + delay })
        limiter.draw = { [unowned self] rect in draws.append(rect) }
    }

    // Moves the clock to `time`, firing the wake-up if it is due by then.
    private func runUntil(_ time: TimeInterval) {
        now = time
        if let due = wakeDue, due <= time {
            wakeDue = nil
            limiter.wakeDidFire()
        }
    }

    func testFirstRequestDrawsAtOnce() {
        limiter.requestRedraw(in: lineA)
        XCTAssertEqual(draws, [lineA])
        XCTAssertNil(wakeDue)
    }

    // The cursor moves many times a second in a busy session; while hidden, those become one
    // draw a second after the last one, covering every line that changed.
    func testRequestsWithinTheIntervalAreMergedIntoOneLaterDraw() {
        limiter.requestRedraw(in: lineA)
        runUntil(100.25)
        limiter.requestRedraw(in: lineB)
        runUntil(100.5)
        limiter.requestRedraw(in: lineA)
        XCTAssertEqual(draws, [lineA], "nothing more is drawn before the interval has passed")
        XCTAssertEqual(wakeDue, 101, "the merged draw comes one interval after the last draw")
        runUntil(101)
        XCTAssertEqual(draws, [lineA, lineA.union(lineB)])
    }

    func testEmptyRectMeansWholeViewAndWins() {
        limiter.requestRedraw(in: lineA)
        limiter.requestRedraw(in: lineB)
        limiter.requestRedraw(in: .zero)
        limiter.requestRedraw(in: lineA)
        runUntil(101)
        XCTAssertEqual(draws.count, 2)
        XCTAssertTrue(NSIsEmptyRect(draws[1]), "a whole-view request is never narrowed by a merge")
    }

    // Requests keep coming at a high rate: draws happen once a second, never more often, and
    // the last request is drawn too. (Times are multiples of 1/4 so the sums are exact.)
    func testSteadyRequestsDrawOnceAnIntervalAndNothingIsDropped() {
        for i in 0..<16 {
            runUntil(100 + Double(i) * 0.25)
            limiter.requestRedraw(in: lineA)
        }
        runUntil(104)
        XCTAssertEqual(draws.count, 5, "at 100, 101, 102, 103 and 104")
        XCTAssertNil(wakeDue)
        XCTAssertNil(limiter.pendingRect)
    }

    func testRequestAfterAQuietIntervalDrawsAtOnce() {
        limiter.requestRedraw(in: lineA)
        runUntil(101.5)
        limiter.requestRedraw(in: lineB)
        XCTAssertEqual(draws, [lineA, lineB])
        XCTAssertNil(wakeDue)
    }

    // When the window shows its content again, what was waiting is drawn at once with the new
    // request, and the scheduled draw then does nothing.
    func testDrawNowTakesThePendingRectAndCancelsTheLaterDraw() {
        limiter.requestRedraw(in: lineA)
        limiter.requestRedraw(in: lineB)
        limiter.drawNow(in: lineA)
        XCTAssertEqual(draws, [lineA, lineA.union(lineB)])
        XCTAssertNil(limiter.pendingRect)
        runUntil(101)
        XCTAssertEqual(draws.count, 2, "the cancelled draw does not happen")
    }

    // The reason drawNow merges instead of dropping what is pending: the reveal handler's
    // whole-view request can land in the limiter while the window still counts as hidden (the
    // occlusion notification comes while isMiniaturized is YES), and the next request, once the
    // window counts as visible, may be a single line. The whole view must still be drawn.
    func testDrawNowKeepsAPendingWholeViewRequest() {
        limiter.requestRedraw(in: lineA)
        limiter.requestRedraw(in: .zero)
        limiter.drawNow(in: lineB)
        XCTAssertEqual(draws.count, 2)
        XCTAssertTrue(NSIsEmptyRect(draws[1]), "the whole view, not just lineB")
    }

    // A wake that comes late counts from when the draw happened, not from when it was due, so two
    // draws are never less than the interval apart.
    func testLateWakeMovesTheNextDraw() {
        limiter.requestRedraw(in: lineA)
        runUntil(100.5)
        limiter.requestRedraw(in: lineB)
        // The wake was due at 101 but fires at 101.5.
        now = 101.5
        wakeDue = nil
        limiter.wakeDidFire()
        XCTAssertEqual(draws.count, 2)
        runUntil(101.75)
        limiter.requestRedraw(in: lineA)
        XCTAssertEqual(draws.count, 2)
        XCTAssertEqual(wakeDue, 102.5)
    }

    func testDrawNowWithNothingPendingDrawsJustTheRect() {
        limiter.drawNow(in: lineB)
        limiter.drawNow(in: .zero)
        XCTAssertEqual(draws, [lineB, .zero])
        XCTAssertNil(wakeDue)
    }

    // Draws for a visible window aren't limited, so they don't delay the first draw once the
    // window is hidden again.
    func testDrawNowDoesNotDelayTheNextHiddenRequest() {
        limiter.requestRedraw(in: lineA)
        runUntil(101.5)
        limiter.drawNow(in: lineA)
        runUntil(101.75)
        limiter.requestRedraw(in: lineB)
        XCTAssertEqual(draws, [lineA, lineA, lineB])
    }

    // The real timer brings the merged draw.
    func testTheRealTimerBringsTheMergedDraw() {
        let limiter = HiddenRedrawLimiter(minimumInterval: 0.05)
        var rects: [NSRect] = []
        let drew = expectation(description: "merged draw")
        limiter.draw = { rect in
            rects.append(rect)
            if rects.count == 2 {
                drew.fulfill()
            }
        }
        limiter.requestRedraw(in: lineA)
        limiter.requestRedraw(in: lineB)
        wait(for: [drew], timeout: 10)
        XCTAssertEqual(rects, [lineA, lineB])
    }
}
