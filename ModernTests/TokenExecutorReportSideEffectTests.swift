//
//  TokenExecutorReportSideEffectTests.swift
//  ModernTests
//
//  Report side effects are scheduled urgently so a background session answers queries
//  promptly (issue 13271), but they must still leave reportsMaySkipSync armed so a burst
//  of coalescible queries pays for only one sync (issue 13035). The urgency itself is the
//  PeriodicScheduler.markNeedsUpdate(within:) behavior covered by
//  PeriodicSchedulerUrgentTests.
//

import XCTest
@testable import iTerm2SharedARC

final class TokenExecutorReportSideEffectTests: XCTestCase {
    private func makeExecutor() -> TokenExecutor {
        return TokenExecutor(VT100Terminal(),
                             slownessDetector: SlownessDetector(),
                             queue: iTermGCD.newMutationQueue(),
                             ownsQueue: true,
                             permits: nil)
    }

    func testReportSideEffectDoesNotDisarmSkipSync() {
        let executor = makeExecutor()
        executor.armReportsMaySkipSync()
        XCTAssertTrue(executor.reportsMaySkipSync)

        executor.addReportSideEffect {}

        XCTAssertTrue(executor.reportsMaySkipSync)
    }

    func testUrgentSideEffectDisarmsSkipSync() {
        let executor = makeExecutor()
        executor.armReportsMaySkipSync()

        executor.addUrgentSideEffect {}

        XCTAssertFalse(executor.reportsMaySkipSync)
    }
}
