//
//  EscapeSequenceColorBenchmarkTests.swift
//  ModernTests
//
//  How long a session takes to handle output like tmux's when you switch panes: it sets the
//  cursor color (OSC 12) for the pane, draws, and resets the cursor color (OSC 112). Issue 13305.
//  The times are reported, not checked. To compare with other code, such as a commit from before
//  color escape sequences stopped pausing token execution, run this in a checkout of each.
//
//  TEST_RUNNER_ITERM2_OSC_COLOR_BENCHMARK=1 tools/run_tests.expect ModernTests/EscapeSequenceColorBenchmarkTests
//

import XCTest
@testable import iTerm2SharedARC

final class EscapeSequenceColorBenchmarkTests: XCTestCase {
    private let paneSwitches = 5000
    private let runs = 3
    private var fixture: TerminalWindowTestFixture!
    private var session: PTYSession!

    // Runs only when ITERM2_OSC_COLOR_BENCHMARK is set, because it takes seconds and checks
    // nothing.
    override func setUpWithError() throws {
        try super.setUpWithError()
        guard ProcessInfo.processInfo.environment["ITERM2_OSC_COLOR_BENCHMARK"] != nil else {
            throw XCTSkip("Set ITERM2_OSC_COLOR_BENCHMARK to measure color escape sequences")
        }
        fixture = TerminalWindowTestFixture(profile: nil)
        session = try XCTUnwrap(fixture.terminal.currentSession())
        // The first color escape sequence divorces the session and takes the paused path, which
        // gives the mutation thread its first snapshot.
        feed(Data("\u{1b}]12;#123456\u{07}\u{1b}]112\u{07}".utf8))
    }

    override func tearDown() {
        fixture?.close()
        fixture = nil
        session = nil
        super.tearDown()
    }

    func testPaneSwitches() {
        var output = ""
        for i in 0..<paneSwitches {
            let color = String(format: "#%06x", (i * 2654435761) & 0xffffff)
            output += "\u{1b}]12;\(color)\u{07}pane \(i): some output\r\n\u{1b}]112\u{07}\u{1b}[K\r\n"
        }
        let data = Data(output.utf8)

        var times = [TimeInterval]()
        for _ in 0..<runs {
            times.append(time(data))
        }
        let report = String(format: "OSC color benchmark, %d pane switches (%d bytes), median of %d: %.3fs. All: %@.",
                            paneSwitches, data.count, runs, median(times), describe(times))
        print(report)
        XCTContext.runActivity(named: report) { _ in }
    }

    // Feeds the data and waits until the session has handled all of it, including the side
    // effects it queued.
    private func time(_ data: Data) -> TimeInterval {
        let start = Date()
        feed(data)
        return Date().timeIntervalSince(start)
    }

    // Feeds from another thread, as the PTY reader does, in reads of the size it uses, and spins
    // the main run loop, which the paused path needs.
    private func feed(_ data: Data) {
        let screen: VT100Screen = session.screen
        var finished = false
        let lock = NSLock()
        DispatchQueue.global(qos: .userInitiated).async {
            var bytes = Array(data).map { CChar(bitPattern: $0) }
            bytes.withUnsafeMutableBufferPointer { buffer in
                let chunk = 1024
                var offset = 0
                while offset < buffer.count {
                    let length = min(chunk, buffer.count - offset)
                    screen.threadedReadTask(buffer.baseAddress! + offset, length: Int32(length))
                    offset += length
                }
            }
            lock.lock()
            finished = true
            lock.unlock()
        }
        let deadline = Date(timeIntervalSinceNow: 600)
        let isFinished = {
            lock.lock()
            defer { lock.unlock() }
            return finished
        }
        while !isFinished() && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.001))
        }
        XCTAssertTrue(isFinished(), "Feeding didn't finish")
        settle(until: deadline)
    }

    private func settle(until deadline: Date) {
        let screen: VT100Screen = session.screen
        let executor = screen.mutableState.tokenExecutor
        repeat {
            screen.waitForQueuedTokensForTesting(file: #filePath, line: #line)
            if !executor.isPausedForTesting && !screen.hasPendingEscapeSequenceColorOperations {
                return
            }
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.001))
        } while Date() < deadline
        XCTFail("The session didn't finish handling its output")
    }

    private func median(_ values: [TimeInterval]) -> TimeInterval {
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }

    private func describe(_ values: [TimeInterval]) -> String {
        values.map { String(format: "%.3fs", $0) }.joined(separator: ", ")
    }
}
