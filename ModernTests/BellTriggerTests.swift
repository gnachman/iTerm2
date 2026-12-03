//
//  BellTriggerTests.swift
//  ModernTests
//
//  Characterization tests for BellTrigger, the trigger that rings the bell.
//

import XCTest
@testable import iTerm2SharedARC

final class BellTriggerTests: XCTestCase {
    private let triggerName = "BellTrigger"

    // Profiles store a trigger's class by name, so the class must be found under that name and
    // must answer the class and instance methods the settings UI and the trigger engine use.
    func testRuntimeContract() throws {
        let cls = try TriggerTestSupport.triggerClass(named: triggerName)
        let title: String = cls.title
        XCTAssertEqual(title, TriggerTestSupport.localized("Trigger.Bell.Title", "Ring Bell"))
        XCTAssertTrue(TriggerTestSupport.overridesClassMethod(cls, "title"))
        for selector in ["description", "takesParameter", "allowedMatchTypes",
                         "performActionWithCapturedStrings:capturedRanges:inSession:onString:atAbsoluteLineNumber:useInterpolation:stop:"] {
            XCTAssertTrue(TriggerTestSupport.overridesInstanceMethod(cls, selector), selector)
        }
        for selector in ["isIdempotent", "detectsPrompt", "triggerOptionalParameterPlaceholderWithInterpolation:"] {
            XCTAssertFalse(TriggerTestSupport.overridesInstanceMethod(cls, selector), selector)
        }

        let trigger = try TriggerTestSupport.trigger(action: triggerName)
        XCTAssertTrue(type(of: trigger) == cls)
        XCTAssertFalse(trigger.takesParameter())
        XCTAssertFalse(trigger.isIdempotent)
        XCTAssertFalse(trigger.detectsPrompt)
        XCTAssertEqual(trigger.description, "Ring Bell")
    }

    // The bell may be rung by a regular expression match or by any event, the session ending
    // included.
    func testAllowedMatchTypesAreRegexAndEveryEvent() throws {
        let trigger = try TriggerTestSupport.trigger(action: triggerName)
        XCTAssertEqual(trigger.allowedMatchTypes,
                       TriggerTestSupport.regexMatchType.union(TriggerTestSupport.allEventMatchTypes))
        XCTAssertTrue(trigger.allowedMatchTypes.contains(NSNumber(value: 107)))
        XCTAssertEqual(trigger.allowedMatchTypes.count, 17)
    }

    // A trigger dictionary as a profile stores it loads as this class and is written back the same.
    func testStoredDictionaryRoundTrip() throws {
        try TriggerTestSupport.assertStoredDictionaryRoundTrip(action: triggerName, parameter: "")
    }

    // The action rings the session's bell at once, passing itself, and returns YES so the regex
    // goes on to later matches on the line. It leaves the stop flag alone.
    func testPerformRingsBellAndReturnsYes() throws {
        let trigger = try TriggerTestSupport.trigger(action: triggerName)
        let session = TriggerTestSession()
        let outcome = TriggerTestSupport.perform(trigger,
                                                 strings: ["ding"],
                                                 ranges: [NSRange(location: 0, length: 4)],
                                                 stringLine: iTermStringLine(string: "ding"),
                                                 session: session)
        XCTAssertTrue(outcome.result)
        XCTAssertFalse(outcome.stop)
        XCTAssertEqual(session.calls, ["ringBell"])
        XCTAssertTrue(session.triggers.first === trigger)
        XCTAssertEqual(session.scopeProvider.pendingCallbacks.count, 0)
    }
}
