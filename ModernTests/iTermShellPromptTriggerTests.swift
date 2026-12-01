//
//  iTermShellPromptTriggerTests.swift
//  ModernTests
//
//  Characterization tests for iTermShellPromptTrigger, the trigger that marks the text it
//  matches as a shell prompt.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermShellPromptTriggerTests: XCTestCase {
    private let triggerName = "iTermShellPromptTrigger"

    // Profiles store a trigger's class by name, so the class must be found under that name and
    // must answer the class and instance methods the settings UI and the trigger engine use.
    func testRuntimeContract() throws {
        let cls = try TriggerTestSupport.triggerClass(named: triggerName)
        let title: String = cls.title
        XCTAssertEqual(title, TriggerTestSupport.localized("Trigger.ShellPrompt.Title", "Prompt Detected"))
        XCTAssertTrue(TriggerTestSupport.overridesClassMethod(cls, "title"))
        for selector in ["description", "takesParameter", "isIdempotent", "detectsPrompt",
                         "performActionWithCapturedStrings:capturedRanges:inSession:onString:atAbsoluteLineNumber:useInterpolation:stop:"] {
            XCTAssertTrue(TriggerTestSupport.overridesInstanceMethod(cls, selector), selector)
        }
        for selector in ["allowedMatchTypes", "triggerOptionalParameterPlaceholderWithInterpolation:"] {
            XCTAssertFalse(TriggerTestSupport.overridesInstanceMethod(cls, selector), selector)
        }

        let trigger = try TriggerTestSupport.trigger(action: triggerName)
        XCTAssertTrue(type(of: trigger) == cls)
        XCTAssertFalse(trigger.takesParameter())
        XCTAssertTrue(trigger.isIdempotent)
        XCTAssertTrue(trigger.detectsPrompt)
        XCTAssertEqual(trigger.allowedMatchTypes, TriggerTestSupport.regexMatchType)
        XCTAssertEqual(trigger.description, title)
    }

    // A trigger dictionary as a profile stores it loads as this class and is written back the same.
    func testStoredDictionaryRoundTrip() throws {
        try TriggerTestSupport.assertStoredDictionaryRoundTrip(action: triggerName, parameter: "")
    }

    // The prompt is reported at the trigger's absolute line, with the whole match's range
    // converted from string indices to screen cells, and the action returns NO.
    func testPerformReportsPromptInScreenCells() throws {
        let trigger = try TriggerTestSupport.trigger(action: triggerName)
        let session = TriggerTestSession()
        let stringLine = try TriggerTestSupport.doubleWidthStringLine()
        // The match is "bc", string range {1, 2}, which covers cells 2 and 3 after the double
        // width first character. The second capture's range must not be used.
        let outcome = TriggerTestSupport.perform(trigger,
                                                 strings: ["bc", "c"],
                                                 ranges: [NSRange(location: 1, length: 2), NSRange(location: 2, length: 1)],
                                                 stringLine: stringLine,
                                                 session: session,
                                                 absoluteLine: 42)
        XCTAssertFalse(outcome.result)
        XCTAssertFalse(outcome.stop)
        XCTAssertEqual(session.calls, ["didDetectPrompt:42:2,2"])
        XCTAssertTrue(session.triggers.first === trigger)
    }

    // With no captured strings there is no match to report, so nothing is sent.
    func testPerformWithNoCapturesReportsNothing() throws {
        let trigger = try TriggerTestSupport.trigger(action: triggerName)
        let session = TriggerTestSession()
        let outcome = TriggerTestSupport.perform(trigger,
                                                 strings: [],
                                                 ranges: [NSRange(location: 0, length: 3)],
                                                 stringLine: iTermStringLine(string: "$  "),
                                                 session: session)
        XCTAssertFalse(outcome.result)
        XCTAssertFalse(outcome.stop)
        XCTAssertEqual(session.calls, [])
    }
}
