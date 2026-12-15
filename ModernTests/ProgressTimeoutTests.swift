//
//  ProgressTimeoutTests.swift
//  iTerm2
//

import XCTest
@testable import iTerm2SharedARC

final class ProgressTimeoutTests: XCTestCase {
    // A clock and scheduler that the test advances by hand, independent of real time.
    private final class FakeTime {
        var now: TimeInterval = 100
        var pending = [(deadline: TimeInterval, block: () -> Void)]()

        var schedule: ProgressTimeout.Scheduler {
            return { [unowned self] delay, block in
                pending.append((now + delay, block))
            }
        }

        // Moves the clock to the earliest deadline and runs that check.
        func runNext() {
            pending.sort { $0.deadline < $1.deadline }
            let next = pending.removeFirst()
            now = max(now, next.deadline)
            next.block()
        }
    }

    private static let progress = Notification.Name("ProgressTimeoutTests.progress")
    private var time: FakeTime!
    private var center: NotificationCenter!
    private var fireCount = 0

    override func setUp() {
        super.setUp()
        time = FakeTime()
        center = NotificationCenter()
        fireCount = 0
    }

    private func makeTimeout() -> ProgressTimeout {
        return ProgressTimeout(interval: 10,
                               progressNotification: Self.progress,
                               center: center,
                               now: { [unowned self] in time.now },
                               scheduler: time.schedule) { [unowned self] in
            fireCount += 1
        }
    }

    private func postProgress(at when: TimeInterval) {
        time.now = when
        center.post(name: Self.progress, object: nil)
    }

    func testFiresWhenNoProgressIsMade() {
        let timeout = makeTimeout()
        timeout.start()

        XCTAssertEqual(time.pending.map(\.deadline), [110])
        time.runNext()
        XCTAssertEqual(fireCount, 1)
        XCTAssertTrue(time.pending.isEmpty)
    }

    func testProgressPostponesTheDeadline() {
        let timeout = makeTimeout()
        timeout.start()
        postProgress(at: 104)
        postProgress(at: 107)

        // Progress schedules nothing; the one pending check handles it.
        XCTAssertEqual(time.pending.count, 1)

        // At the original deadline the clock has been running only 3 seconds, so it waits out
        // the rest of the interval since the last progress.
        time.runNext()
        XCTAssertEqual(fireCount, 0)
        XCTAssertEqual(time.pending.map(\.deadline), [117])

        time.runNext()
        XCTAssertEqual(fireCount, 1)
    }

    func testOnePostReachesEveryWaitingTimeout() {
        let first = makeTimeout()
        let second = makeTimeout()
        first.start()
        second.start()
        postProgress(at: 105)

        time.runNext()
        time.runNext()
        XCTAssertEqual(fireCount, 0)
        XCTAssertEqual(time.pending.map(\.deadline), [115, 115])

        time.runNext()
        time.runNext()
        XCTAssertEqual(fireCount, 2)
    }

    func testClockStartsAtStart() {
        let timeout = makeTimeout()
        postProgress(at: 105)
        XCTAssertTrue(time.pending.isEmpty)

        // The clock starts at start(), not at the earlier progress.
        time.now = 108
        timeout.start()
        XCTAssertEqual(time.pending.map(\.deadline), [118])
        time.runNext()
        XCTAssertEqual(fireCount, 1)
    }

    func testCancelPreventsFiring() {
        let timeout = makeTimeout()
        timeout.start()
        timeout.cancel()

        time.runNext()
        XCTAssertEqual(fireCount, 0)
        XCTAssertTrue(time.pending.isEmpty)
    }

    func testStartAfterFiringDoesNothing() {
        let timeout = makeTimeout()
        timeout.start()
        time.runNext()
        XCTAssertEqual(fireCount, 1)

        timeout.start()
        XCTAssertTrue(time.pending.isEmpty)
        XCTAssertEqual(fireCount, 1)
    }

    func testListeningDoesNotKeepItAlive() {
        weak var weakTimeout: ProgressTimeout?
        autoreleasepool {
            let timeout = makeTimeout()
            weakTimeout = timeout
            timeout.start()
        }
        XCTAssertNotNil(weakTimeout, "The pending check holds it")

        // With the check gone, only the notification center's observer remains.
        time.pending.removeAll()
        XCTAssertNil(weakTimeout)

        // Progress after it is gone is harmless.
        postProgress(at: 105)
    }
}
