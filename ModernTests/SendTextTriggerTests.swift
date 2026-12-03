//
//  SendTextTriggerTests.swift
//  ModernTests
//
//  Characterization tests for SendTextTrigger, the trigger that sends text to the
//  session as if it were typed.
//

import XCTest
@testable import iTerm2SharedARC

final class SendTextTriggerTests: XCTestCase {
    private let triggerName = "SendTextTrigger"

    // Profiles store a trigger's class by name, so the class must be found under that name and
    // must answer the class and instance methods the settings UI and the trigger engine use.
    func testRuntimeContract() throws {
        let cls = try TriggerTestSupport.triggerClass(named: triggerName)
        let title: String = cls.title
        XCTAssertEqual(title, TriggerTestSupport.localized("Trigger.SendText.Title", "Send Text…"))
        XCTAssertTrue(TriggerTestSupport.overridesClassMethod(cls, "title"))
        for selector in ["description", "takesParameter", "allowedMatchTypes",
                         "triggerOptionalParameterPlaceholderWithInterpolation:",
                         "performActionWithCapturedStrings:capturedRanges:inSession:onString:atAbsoluteLineNumber:useInterpolation:stop:"] {
            XCTAssertTrue(TriggerTestSupport.overridesInstanceMethod(cls, selector), selector)
        }
        for selector in ["detectsPrompt", "isIdempotent"] {
            XCTAssertFalse(TriggerTestSupport.overridesInstanceMethod(cls, selector), selector)
        }

        let trigger = try TriggerTestSupport.trigger(action: triggerName)
        XCTAssertTrue(type(of: trigger) == cls)
        XCTAssertTrue(trigger.takesParameter())
        XCTAssertFalse(trigger.isIdempotent)
        XCTAssertFalse(trigger.detectsPrompt)
        XCTAssertEqual(trigger.triggerOptionalParameterPlaceholder(withInterpolation: false), "Enter text to send")
        XCTAssertEqual(trigger.triggerOptionalParameterPlaceholder(withInterpolation: true), "Enter text to send")
    }

    // Text can be sent on a regular expression match or on any event but the session ending,
    // since there must be a live session to send it to.
    func testAllowedMatchTypesAreRegexAndEveryEventButSessionEnded() throws {
        let trigger = try TriggerTestSupport.trigger(action: triggerName)
        var expected = TriggerTestSupport.regexMatchType.union(TriggerTestSupport.allEventMatchTypes)
        expected.remove(NSNumber(value: 107))
        XCTAssertEqual(trigger.allowedMatchTypes, expected)
        XCTAssertFalse(trigger.allowedMatchTypes.contains(NSNumber(value: 107)))
        XCTAssertEqual(trigger.allowedMatchTypes.count, 16)
    }

    // The description shows the parameter as it is stored: a string, the text of a number, or
    // "(null)" when there is none.
    func testDescription() throws {
        XCTAssertEqual(try TriggerTestSupport.trigger(action: triggerName, parameter: "yes\\n").description,
                       "Send text “yes\\n”")
        XCTAssertEqual(try TriggerTestSupport.trigger(action: triggerName, parameter: NSNumber(value: 42)).description,
                       "Send text “42”")
        XCTAssertEqual(try TriggerTestSupport.trigger(action: triggerName).description,
                       "Send text “(null)”")
    }

    // A trigger dictionary as a profile stores it loads as this class and is written back the same.
    func testStoredDictionaryRoundTrip() throws {
        try TriggerTestSupport.assertStoredDictionaryRoundTrip(action: triggerName, parameter: "echo \\1\\n")
    }

    // The parameter's backreferences are filled in from the captures, and the text is sent
    // only from the callback the trigger schedules, not at once. The action returns YES and leaves
    // the stop flag alone.
    func testPerformSendsTextFromScheduledCallback() throws {
        let trigger = try TriggerTestSupport.trigger(action: triggerName, parameter: "ssh \\2 -l \\1")
        let session = TriggerTestSession()
        let outcome = TriggerTestSupport.perform(trigger,
                                                 strings: ["george@mac", "george", "mac"],
                                                 ranges: [NSRange(location: 0, length: 10),
                                                          NSRange(location: 0, length: 6),
                                                          NSRange(location: 7, length: 3)],
                                                 stringLine: iTermStringLine(string: "george@mac"),
                                                 session: session)
        XCTAssertTrue(outcome.result)
        XCTAssertFalse(outcome.stop)
        XCTAssertEqual(session.calls, ["variableScopeProvider"])
        XCTAssertEqual(session.scopeProvider.pendingCallbacks.count, 1)
        XCTAssertEqual(session.scopeProvider.scopeRequests, 0)

        session.scopeProvider.runPendingCallbacks()
        XCTAssertEqual(session.calls, ["variableScopeProvider", "writeText:ssh mac -l george"])
        XCTAssertTrue(session.triggers.allSatisfy { $0 === trigger })
    }

    // An empty result is still sent, from a scheduled callback.
    func testPerformWithEmptyResultSendsEmptyText() throws {
        let trigger = try TriggerTestSupport.trigger(action: triggerName, parameter: "\\3")
        let session = TriggerTestSession()
        let outcome = TriggerTestSupport.perform(trigger,
                                                 strings: ["george@mac"],
                                                 ranges: [NSRange(location: 0, length: 10)],
                                                 stringLine: iTermStringLine(string: "george@mac"),
                                                 session: session)
        XCTAssertTrue(outcome.result)
        XCTAssertEqual(session.scopeProvider.pendingCallbacks.count, 1)
        session.scopeProvider.runPendingCallbacks()
        XCTAssertEqual(session.calls, ["variableScopeProvider", "writeText:"])
    }

    // With interpolation on, a parameter that needs the session's variables is evaluated in the
    // session's scope. When there is no scope the evaluation fails, and nothing is sent.
    func testPerformWithFailedInterpolationSendsNothing() throws {
        let trigger = try TriggerTestSupport.trigger(action: triggerName, parameter: "\\(user.name)")
        let session = TriggerTestSession()
        let outcome = TriggerTestSupport.perform(trigger,
                                                 strings: ["george@mac"],
                                                 ranges: [NSRange(location: 0, length: 10)],
                                                 stringLine: iTermStringLine(string: "george@mac"),
                                                 session: session,
                                                 useInterpolation: true)
        XCTAssertTrue(outcome.result)
        XCTAssertEqual(session.scopeProvider.scopeRequests, 1)
        XCTAssertEqual(session.scopeProvider.pendingCallbacks.count, 0)
        XCTAssertEqual(session.calls, ["variableScopeProvider"])
    }
}
