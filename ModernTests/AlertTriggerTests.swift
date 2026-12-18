//
//  AlertTriggerTests.swift
//  ModernTests
//

import XCTest
@testable import iTerm2SharedARC

final class AlertTriggerTests: XCTestCase {
    // After the user answers a Show Alert trigger's alert with Disable This Alert, later matches
    // of the same trigger show nothing: the action still returns YES but schedules no callback.
    func testDisableThisAlertStopsLaterAlerts() throws {
        let trigger = try TriggerTestSupport.trigger(action: "AlertTrigger", parameter: "Found it")
        let session = TriggerTestSession()
        func perform() -> Bool {
            return TriggerTestSupport.perform(trigger,
                                              strings: ["match"],
                                              ranges: [NSRange(location: 0, length: 5)],
                                              stringLine: iTermStringLine(string: "match"),
                                              session: session).result
        }

        XCTAssertTrue(perform())
        session.scopeProvider.runPendingCallbacks()
        XCTAssertEqual(session.calls, ["variableScopeProvider", "showAlert:Found it"])
        XCTAssertEqual(session.alertDisableBlocks.count, 1)

        session.alertDisableBlocks[0]()

        XCTAssertTrue(perform())
        XCTAssertEqual(session.scopeProvider.pendingCallbacks.count, 0)
        XCTAssertEqual(session.calls, ["variableScopeProvider", "showAlert:Found it"])
    }
}
