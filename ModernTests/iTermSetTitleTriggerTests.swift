//
//  iTermSetTitleTriggerTests.swift
//  ModernTests
//
//  Characterization tests for iTermSetTitleTrigger, the trigger that sets the session's
//  title.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermSetTitleTriggerTests: XCTestCase {
    private let triggerName = "iTermSetTitleTrigger"

    // Profiles store a trigger's class by name, so the class must be found under that name and
    // must answer the class and instance methods the settings UI and the trigger engine use.
    func testRuntimeContract() throws {
        let cls = try TriggerTestSupport.triggerClass(named: triggerName)
        let title: String = cls.title
        XCTAssertEqual(title, TriggerTestSupport.localized("Trigger.SetTitle.Title", "Set Title…"))
        XCTAssertTrue(TriggerTestSupport.overridesClassMethod(cls, "title"))
        for selector in ["description", "takesParameter", "allowedMatchTypes", "isIdempotent",
                         "triggerOptionalParameterPlaceholderWithInterpolation:",
                         "performActionWithCapturedStrings:capturedRanges:inSession:onString:atAbsoluteLineNumber:useInterpolation:stop:"] {
            XCTAssertTrue(TriggerTestSupport.overridesInstanceMethod(cls, selector), selector)
        }
        for selector in ["detectsPrompt"] {
            XCTAssertFalse(TriggerTestSupport.overridesInstanceMethod(cls, selector), selector)
        }

        let trigger = try TriggerTestSupport.trigger(action: triggerName)
        XCTAssertTrue(type(of: trigger) == cls)
        XCTAssertTrue(trigger.takesParameter())
        XCTAssertTrue(trigger.isIdempotent)
        XCTAssertFalse(trigger.detectsPrompt)
        XCTAssertEqual(trigger.triggerOptionalParameterPlaceholder(withInterpolation: false), "Enter new title")
        XCTAssertEqual(trigger.triggerOptionalParameterPlaceholder(withInterpolation: true), "Enter new title")
    }

    // The title may be set on a regular expression match or on any event, the session ending
    // included.
    func testAllowedMatchTypesAreRegexAndEveryEvent() throws {
        let trigger = try TriggerTestSupport.trigger(action: triggerName)
        XCTAssertEqual(trigger.allowedMatchTypes,
                       TriggerTestSupport.regexMatchType.union(TriggerTestSupport.allEventMatchTypes))
        XCTAssertTrue(trigger.allowedMatchTypes.contains(NSNumber(value: 107)))
        XCTAssertEqual(trigger.allowedMatchTypes.count, 17)
    }

    // The description shows the parameter as it is stored: a string, the text of a number, or
    // "(null)" when there is none.
    func testDescription() throws {
        XCTAssertEqual(try TriggerTestSupport.trigger(action: triggerName, parameter: "Build \\1").description,
                       "Set Title to “Build \\1”")
        XCTAssertEqual(try TriggerTestSupport.trigger(action: triggerName, parameter: NSNumber(value: 42)).description,
                       "Set Title to “42”")
        XCTAssertEqual(try TriggerTestSupport.trigger(action: triggerName).description,
                       "Set Title to “(null)”")
    }

    // A trigger dictionary as a profile stores it loads as this class and is written back the same.
    func testStoredDictionaryRoundTrip() throws {
        try TriggerTestSupport.assertStoredDictionaryRoundTrip(action: triggerName, parameter: "\\1 on \\2")
    }

    // The parameter's backreferences are filled in from the captures, and the title is set
    // only from the callback the trigger schedules, not at once. The action returns YES and leaves
    // the stop flag alone.
    func testPerformSetsTitleFromScheduledCallback() throws {
        let trigger = try TriggerTestSupport.trigger(action: triggerName, parameter: "\\1 on \\2")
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
        XCTAssertEqual(session.calls, ["variableScopeProvider", "didChangeNameTo:george on mac"])
        XCTAssertTrue(session.triggers.allSatisfy { $0 === trigger })
    }

    // An empty result still sets the title, from a scheduled callback.
    func testPerformWithEmptyResultSetsEmptyTitle() throws {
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
        XCTAssertEqual(session.calls, ["variableScopeProvider", "didChangeNameTo:"])
    }

    // With interpolation on, a parameter that needs the session's variables is evaluated in the
    // session's scope. When there is no scope the evaluation fails, and the title is not set.
    func testPerformWithFailedInterpolationSetsNothing() throws {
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

    // With interpolation on, a leading \! is a marker that disables function calls and is not part of
    // the value, whether or not an expression follows it. Without interpolation it has no meaning.
    func testNoFunctionCallsMarkerIsNotPartOfTitle() throws {
        let cases: [(parameter: String, useInterpolation: Bool, title: String)] = [
            (#"\!Build done"#, true, "Build done"),
            (#"\!Build \(matches[0])"#, true, "Build george@mac"),
            (#"\!Build \0"#, true, "Build george@mac"),
            (#"\!Build done"#, false, #"\!Build done"#),
        ]
        for testCase in cases {
            let trigger = try TriggerTestSupport.trigger(action: triggerName, parameter: testCase.parameter)
            let session = TriggerTestSession()
            _ = TriggerTestSupport.perform(trigger,
                                           strings: ["george@mac"],
                                           ranges: [NSRange(location: 0, length: 10)],
                                           stringLine: iTermStringLine(string: "george@mac"),
                                           session: session,
                                           useInterpolation: testCase.useInterpolation)
            session.scopeProvider.runPendingCallbacks()
            XCTAssertEqual(session.calls, ["variableScopeProvider", "didChangeNameTo:\(testCase.title)"],
                           testCase.parameter)
        }
    }
}
