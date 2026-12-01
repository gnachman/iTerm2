//
//  SetHostnameTriggerTests.swift
//  ModernTests
//
//  Characterization tests for SetHostnameTrigger, the trigger that reports the user and host
//  name, given as user@host, for sessions without shell integration.
//

import XCTest
@testable import iTerm2SharedARC

final class SetHostnameTriggerTests: XCTestCase {
    private let triggerName = "SetHostnameTrigger"

    // Profiles store a trigger's class by name, so the class must be found under that name and
    // must answer the class and instance methods the settings UI and the trigger engine use.
    func testRuntimeContract() throws {
        let cls = try TriggerTestSupport.triggerClass(named: triggerName)
        let title: String = cls.title
        XCTAssertEqual(title, TriggerTestSupport.localized("Trigger.SetHostname.Title", "Report User & Host"))
        XCTAssertTrue(TriggerTestSupport.overridesClassMethod(cls, "title"))
        for selector in ["description", "takesParameter", "isIdempotent",
                         "triggerOptionalParameterPlaceholderWithInterpolation:",
                         "performActionWithCapturedStrings:capturedRanges:inSession:onString:atAbsoluteLineNumber:useInterpolation:stop:"] {
            XCTAssertTrue(TriggerTestSupport.overridesInstanceMethod(cls, selector), selector)
        }
        for selector in ["detectsPrompt", "allowedMatchTypes"] {
            XCTAssertFalse(TriggerTestSupport.overridesInstanceMethod(cls, selector), selector)
        }

        let trigger = try TriggerTestSupport.trigger(action: triggerName)
        XCTAssertTrue(type(of: trigger) == cls)
        XCTAssertTrue(trigger.takesParameter())
        XCTAssertTrue(trigger.isIdempotent)
        XCTAssertFalse(trigger.detectsPrompt)
        XCTAssertEqual(trigger.allowedMatchTypes, TriggerTestSupport.regexMatchType)
        XCTAssertEqual(trigger.triggerOptionalParameterPlaceholder(withInterpolation: false), "username@hostname")
        XCTAssertEqual(trigger.triggerOptionalParameterPlaceholder(withInterpolation: true), "username@hostname")
    }

    // The description shows the parameter as it is stored: a string, the text of a number, or
    // "(null)" when there is none.
    func testDescription() throws {
        XCTAssertEqual(try TriggerTestSupport.trigger(action: triggerName, parameter: "\\1@example.com").description,
                       "Report User & Host as “\\1@example.com”")
        XCTAssertEqual(try TriggerTestSupport.trigger(action: triggerName, parameter: NSNumber(value: 42)).description,
                       "Report User & Host as “42”")
        XCTAssertEqual(try TriggerTestSupport.trigger(action: triggerName).description,
                       "Report User & Host as “(null)”")
    }

    // A trigger dictionary as a profile stores it loads as this class and is written back the same.
    func testStoredDictionaryRoundTrip() throws {
        try TriggerTestSupport.assertStoredDictionaryRoundTrip(action: triggerName, parameter: "\\1@\\2")
    }

    // The parameter's backreferences are filled in from the captures, and the host is reported
    // only from the callback the trigger schedules, not at once. The action returns YES and leaves
    // the stop flag alone.
    func testPerformReportsHostFromScheduledCallback() throws {
        let trigger = try TriggerTestSupport.trigger(action: triggerName, parameter: "\\1@\\2")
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
        XCTAssertEqual(session.calls, ["variableScopeProvider", "setRemoteHostName:george@mac"])
        XCTAssertTrue(session.triggers.allSatisfy { $0 === trigger })
    }

    // An empty result reports nothing: no callback is scheduled.
    func testPerformWithEmptyResultReportsNothing() throws {
        let trigger = try TriggerTestSupport.trigger(action: triggerName, parameter: "\\3")
        let session = TriggerTestSession()
        let outcome = TriggerTestSupport.perform(trigger,
                                                 strings: ["george@mac"],
                                                 ranges: [NSRange(location: 0, length: 10)],
                                                 stringLine: iTermStringLine(string: "george@mac"),
                                                 session: session)
        XCTAssertTrue(outcome.result)
        XCTAssertEqual(session.scopeProvider.pendingCallbacks.count, 0)
        XCTAssertEqual(session.calls, ["variableScopeProvider"])
    }

    // With interpolation on, a parameter that needs the session's variables is evaluated in the
    // session's scope. When there is no scope the evaluation fails, and nothing is reported.
    func testPerformWithFailedInterpolationReportsNothing() throws {
        let trigger = try TriggerTestSupport.trigger(action: triggerName, parameter: "\\(user.name)@host")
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
