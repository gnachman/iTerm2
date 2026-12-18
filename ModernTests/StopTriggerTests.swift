//
//  StopTriggerTests.swift
//  ModernTests
//
//  Characterization tests for StopTrigger, the trigger that stops later triggers from running
//  on the line it matches.
//

import XCTest
@testable import iTerm2SharedARC

final class StopTriggerTests: XCTestCase {
    private let triggerName = "StopTrigger"

    // Profiles store a trigger's class by name, so the class must be found under that name and
    // must answer the class and instance methods the settings UI and the trigger engine use.
    func testRuntimeContract() throws {
        let cls = try TriggerTestSupport.triggerClass(named: triggerName)
        let title: String = cls.title
        XCTAssertEqual(title, TriggerTestSupport.localized("Trigger.Stop.Title", "Stop Processing Triggers"))
        XCTAssertTrue(TriggerTestSupport.overridesClassMethod(cls, "title"))
        for selector in ["description", "takesParameter", "isIdempotent",
                         "performActionWithCapturedStrings:capturedRanges:inSession:onString:atAbsoluteLineNumber:useInterpolation:stop:"] {
            XCTAssertTrue(TriggerTestSupport.overridesInstanceMethod(cls, selector), selector)
        }
        for selector in ["detectsPrompt", "allowedMatchTypes", "triggerOptionalParameterPlaceholderWithInterpolation:"] {
            XCTAssertFalse(TriggerTestSupport.overridesInstanceMethod(cls, selector), selector)
        }

        let trigger = try TriggerTestSupport.trigger(action: triggerName)
        XCTAssertTrue(type(of: trigger) == cls)
        XCTAssertFalse(trigger.takesParameter())
        XCTAssertTrue(trigger.isIdempotent)
        XCTAssertFalse(trigger.detectsPrompt)
        XCTAssertEqual(trigger.allowedMatchTypes, TriggerTestSupport.regexMatchType)
        XCTAssertEqual(trigger.description, title)
    }

    // A trigger dictionary as a profile stores it loads as this class and is written back the same.
    func testStoredDictionaryRoundTrip() throws {
        try TriggerTestSupport.assertStoredDictionaryRoundTrip(action: triggerName, parameter: "")
    }

    // The action sets the stop flag, returns NO so the regex stops matching this line, and sends
    // nothing to the session.
    func testPerformSetsStopAndReturnsNo() throws {
        let trigger = try TriggerTestSupport.trigger(action: triggerName)
        let session = TriggerTestSession()
        let outcome = TriggerTestSupport.perform(trigger,
                                                 strings: ["error"],
                                                 ranges: [NSRange(location: 0, length: 5)],
                                                 stringLine: iTermStringLine(string: "error"),
                                                 session: session)
        XCTAssertFalse(outcome.result)
        XCTAssertTrue(outcome.stop)
        XCTAssertEqual(session.calls, [])
        XCTAssertEqual(session.scopeProvider.pendingCallbacks.count, 0)
    }
}
