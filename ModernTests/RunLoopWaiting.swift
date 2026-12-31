//
//  RunLoopWaiting.swift
//  ModernTests
//

import Foundation
import XCTest

/// Runs the main run loop until `condition` is true, failing the test if it
/// isn't within `timeout` seconds. Returns whether the condition became true.
///
/// Use this instead of an XCTNSPredicateExpectation (`expectation(for:
/// NSPredicate…)`), which checks its predicate only about once a second, so
/// that every wait for something that happens soon takes a second. Use it
/// also instead of waiting on an expectation to find out that the main queue
/// has drained: `XCTestCase.wait(for:timeout:)` costs tens of milliseconds
/// even when the expectation is already met.
@discardableResult
func runMainRunLoop(until description: @autoclosure () -> String,
                    timeout: TimeInterval = 5,
                    file: StaticString = #filePath,
                    line: UInt = #line,
                    _ condition: () throws -> Bool) rethrows -> Bool {
    let deadline = Date(timeIntervalSinceNow: timeout)
    while try !condition() {
        if Date() > deadline {
            XCTFail("Timed out waiting for \(description())", file: file, line: line)
            return false
        }
        RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
    }
    return true
}

/// Runs the main run loop until every block already queued on the main queue
/// has run.
func drainMainQueue(timeout: TimeInterval = 10,
                    file: StaticString = #filePath,
                    line: UInt = #line) {
    var drained = false
    DispatchQueue.main.async {
        drained = true
    }
    runMainRunLoop(until: "the main queue to drain", timeout: timeout, file: file, line: line) {
        drained
    }
}
