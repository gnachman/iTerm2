//
//  CompanionPairingDurationTests.swift
//  ModernTests
//
//  The relay timer in the Companion Device Settings window dropped units that were
//  zero, so it counted seconds for the first minute of every hour (“1h 5s”).
//

import XCTest
@testable import iTerm2SharedARC

@MainActor
final class CompanionPairingDurationTests: XCTestCase {
    func testFormattedDuration() {
        let expected = [(0, "0s"), (5, "5s"), (59, "59s"), (60, "1m 0s"), (180, "3m 0s"), (192, "3m 12s"),
                        (3599, "59m 59s"), (3600, "1h 0m"), (3605, "1h 0m"), (3659, "1h 0m"), (3661, "1h 1m")]
        for (seconds, string) in expected {
            XCTAssertEqual(CompanionPairingWindowController.formattedDuration(seconds: seconds), string, "\(seconds)")
        }
    }
}
