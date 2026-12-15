//
//  ScriptTriggerTests.swift
//  ModernTests
//
//  Characterization tests for ScriptTrigger, the “Run Command…” trigger. Profiles store a trigger
//  by its class name, so the runtime name "ScriptTrigger" is stored state. When the trigger
//  fires, it fills in its parameter's backreferences and then, from a callback it schedules on
//  the session's callback scheduler, asks the session to run the resulting command with a runner
//  pool that every ScriptTrigger shares. The session here is a stand-in that records what it is
//  asked; nothing is run.
//

import XCTest
@testable import iTerm2SharedARC

final class ScriptTriggerTests: XCTestCase {
    private let triggerName = "ScriptTrigger"

    private func trigger(regex: String = "error: (\\w+)", parameter: Any? = "say \\1") throws -> Trigger {
        let trigger = try TriggerTestSupport.trigger(action: triggerName, parameter: parameter)
        trigger.regex = regex
        return trigger
    }

    // MARK: - The runtime contract

    // Profiles store a trigger's class by name, so the class must be found under that name and
    // must answer the class and instance methods the settings UI and the trigger engine use.
    func testRuntimeContract() throws {
        let cls = try TriggerTestSupport.triggerClass(named: triggerName)
        XCTAssertTrue(class_getSuperclass(cls) === Trigger.self)
        let title: String = cls.title
        XCTAssertEqual(title, TriggerTestSupport.localized("Trigger.Script.Title", "Run Command…"))
        XCTAssertTrue(TriggerTestSupport.overridesClassMethod(cls, "title"))
        for selector in ["description", "takesParameter", "allowedMatchTypes",
                         "triggerOptionalParameterPlaceholderWithInterpolation:",
                         "performActionWithCapturedStrings:capturedRanges:inSession:onString:atAbsoluteLineNumber:useInterpolation:stop:"] {
            XCTAssertTrue(TriggerTestSupport.overridesInstanceMethod(cls, selector), selector)
        }
        for selector in ["isIdempotent", "detectsPrompt", "triggerOptionalDefaultParameterValueWithInterpolation:"] {
            XCTAssertFalse(TriggerTestSupport.overridesInstanceMethod(cls, selector), selector)
        }

        let trigger = try trigger()
        XCTAssertTrue(type(of: trigger) == cls)
        XCTAssertTrue(trigger.takesParameter())
        XCTAssertFalse(trigger.isIdempotent)
        XCTAssertEqual(trigger.triggerOptionalParameterPlaceholder(withInterpolation: false), "Enter command to run")
        XCTAssertEqual(trigger.triggerOptionalParameterPlaceholder(withInterpolation: true), "Enter command to run")
    }

    // A trigger dictionary as a profile stores it loads as this class and is written back the same.
    func testStoredDictionaryRoundTrip() throws {
        try TriggerTestSupport.assertStoredDictionaryRoundTrip(action: triggerName, parameter: "say \\1")
    }

    // The description shows the parameter as it is stored: a string, the text of a number, or
    // "(null)" when there is none.
    func testDescription() throws {
        XCTAssertEqual(try trigger(parameter: "ls -l").description, "Run Command “ls -l”")
        XCTAssertEqual(try trigger(parameter: NSNumber(value: 42)).description, "Run Command “42”")
        XCTAssertEqual(try trigger(parameter: nil).description, "Run Command “(null)”")
    }

    // The trigger may match a regular expression or any event.
    func testAllowedMatchTypesAreRegexAndEveryEvent() throws {
        let trigger = try trigger()
        let expected = TriggerTestSupport.regexMatchType.union(TriggerTestSupport.allEventMatchTypes)
        XCTAssertEqual(trigger.allowedMatchTypes, expected)
        XCTAssertEqual(trigger.allowedMatchTypes,
                       TriggerTestSupport.regexMatchType.union(EventTriggerMatchTypeHelper.allEventTypesSet))
    }

    // MARK: - Performing the action

    // The parameter's backreferences are filled in from the captures, and the command is run only
    // from the callback the trigger schedules, not at once. The action returns YES, leaves the
    // stop flag alone and asks for no variable scope when interpolation is off.
    func testPerformRunsCommandFromScheduledCallback() throws {
        let trigger = try trigger()
        let session = TriggerTestSession()
        let outcome = TriggerTestSupport.perform(trigger,
                                                 strings: ["error: disk", "disk"],
                                                 ranges: [NSRange(location: 0, length: 11),
                                                          NSRange(location: 7, length: 4)],
                                                 stringLine: try XCTUnwrap(iTermStringLine(string: "error: disk")),
                                                 session: session)
        XCTAssertTrue(outcome.result)
        XCTAssertFalse(outcome.stop)
        XCTAssertEqual(session.calls, ["variableScopeProvider"])
        XCTAssertEqual(session.scopeProvider.pendingCallbacks.count, 1)
        XCTAssertEqual(session.scopeProvider.scopeRequests, 0)

        session.scopeProvider.runPendingCallbacks()
        XCTAssertEqual(session.calls, ["variableScopeProvider", "runCommand:say disk"])
        XCTAssertTrue(session.triggers.allSatisfy { $0 === trigger })
    }

    // Every ScriptTrigger runs its commands in one runner pool, made once and sized by the
    // advanced setting for the maximum number of commands that triggers may run at once.
    func testAllScriptTriggersShareOneRunnerPool() throws {
        let session = TriggerTestSession()
        for trigger in [try trigger(), try trigger()] {
            _ = TriggerTestSupport.perform(trigger,
                                           strings: ["error: x", "x"],
                                           ranges: [NSRange(location: 0, length: 8), NSRange(location: 7, length: 1)],
                                           stringLine: try XCTUnwrap(iTermStringLine(string: "error: x")),
                                           session: session)
        }
        session.scopeProvider.runPendingCallbacks()
        XCTAssertEqual(session.runnerPools.count, 2)
        let pool = try XCTUnwrap(session.runnerPools.first)
        XCTAssertTrue(session.runnerPools.last === pool)
        XCTAssertEqual(pool.capacity, iTermAdvancedSettingsModel.maximumNumberOfTriggerCommands())
    }

    // A number given as the parameter by a hand-written trigger is used as its text, and a trigger
    // with no parameter runs an empty command.
    func testNumericAndMissingParameters() throws {
        let cases: [(parameter: Any?, call: String)] = [(NSNumber(value: 42), "runCommand:42"), (nil, "runCommand:")]
        for (parameter, call) in cases {
            let session = TriggerTestSession()
            _ = TriggerTestSupport.perform(try trigger(regex: "go", parameter: parameter),
                                           strings: ["go"],
                                           ranges: [NSRange(location: 0, length: 2)],
                                           stringLine: try XCTUnwrap(iTermStringLine(string: "go")),
                                           session: session)
            session.scopeProvider.runPendingCallbacks()
            XCTAssertEqual(session.calls, ["variableScopeProvider", call])
        }
    }

    // With interpolation on, a parameter that refers only to the match and the line is evaluated
    // without the session's scope.
    func testInterpolatedParameterUsingOnlyTheMatch() throws {
        let session = TriggerTestSession()
        _ = TriggerTestSupport.perform(try trigger(parameter: #"say \(matches[1]) at \(line)"#),
                                       strings: ["error: disk", "disk"],
                                       ranges: [NSRange(location: 0, length: 11), NSRange(location: 7, length: 4)],
                                       stringLine: try XCTUnwrap(iTermStringLine(string: "error: disk")),
                                       session: session,
                                       absoluteLine: 7,
                                       useInterpolation: true)
        XCTAssertEqual(session.scopeProvider.scopeRequests, 0)
        session.scopeProvider.runPendingCallbacks()
        XCTAssertEqual(session.calls, ["variableScopeProvider", "runCommand:say disk at 7"])
    }

    // With interpolation on, a parameter that needs the session's variables asks the scope
    // provider for a scope. When there is none the value cannot be made, so nothing is scheduled
    // and no command runs.
    func testInterpolatedParameterWithNoScopeRunsNothing() throws {
        let session = TriggerTestSession()
        let outcome = TriggerTestSupport.perform(try trigger(parameter: #"say \(path)"#),
                                                 strings: ["error: disk", "disk"],
                                                 ranges: [NSRange(location: 0, length: 11), NSRange(location: 7, length: 4)],
                                                 stringLine: try XCTUnwrap(iTermStringLine(string: "error: disk")),
                                                 session: session,
                                                 useInterpolation: true)
        XCTAssertTrue(outcome.result)
        XCTAssertEqual(session.scopeProvider.scopeRequests, 1)
        XCTAssertEqual(session.scopeProvider.pendingCallbacks.count, 0)
        XCTAssertEqual(session.calls, ["variableScopeProvider"])
    }

    // The command holds terminal output, so the always-on retrospective log gets only its length
    // in UTF-16 code units, not the command. The capture ends with a character outside the Basic
    // Multilingual Plane, which takes two UTF-16 code units, so a length counted in characters
    // differs from the expected one.
    func testRetrospectiveLogGetsTheCommandsLengthNotTheCommand() throws {
        // The redacting form of RLog logs the full value when debug logging is on, so this test is
        // only meaningful with it off.
        XCTAssertFalse(gDebugLogging.boolValue)
        let capture = "private-\(UUID().uuidString)😀"
        let command = "say \(capture)"
        let session = TriggerTestSession()
        _ = TriggerTestSupport.perform(try trigger(),
                                       strings: ["error: \(capture)", capture],
                                       ranges: [NSRange(location: 0, length: 7 + capture.utf16.count),
                                                NSRange(location: 7, length: capture.utf16.count)],
                                       stringLine: try XCTUnwrap(iTermStringLine(string: "error: \(capture)")),
                                       session: session)
        session.scopeProvider.runPendingCallbacks()
        XCTAssertEqual(session.calls, ["variableScopeProvider", "runCommand:\(command)"])

        let log = iTermRetrospectiveLogString() ?? ""
        XCTAssertFalse(log.contains(capture))
        XCTAssertNotEqual(command.utf16.count, command.count)
        XCTAssertTrue(log.contains("Invoking command \(command.utf16.count)\n"))
    }

    // MARK: - Through the regex path

    // The captured text goes into the command as it is, with no quoting or escaping.
    func testCaptureIsInsertedVerbatim() throws {
        let session = TriggerTestSession()
        _ = try trigger(regex: "error: (.+)").tryString(try XCTUnwrap(iTermStringLine(string: "error: it's \"$HOME\"")),
                                                        in: session,
                                                        partialLine: false,
                                                        lineNumber: 3,
                                                        useInterpolation: false)
        session.scopeProvider.runPendingCallbacks()
        XCTAssertEqual(session.calls, ["variableScopeProvider", "runCommand:say it's \"$HOME\""])
    }

    // Because the action returns YES, the trigger keeps matching along the line and asks to run
    // the command once for each match; tryString then reports that later triggers may still run.
    func testEveryMatchOnALineRunsTheCommand() throws {
        let trigger = try trigger()
        let session = TriggerTestSession()
        let stop = trigger.tryString(try XCTUnwrap(iTermStringLine(string: "error: one error: two")),
                                     in: session,
                                     partialLine: false,
                                     lineNumber: 2,
                                     useInterpolation: false)
        XCTAssertFalse(stop)
        session.scopeProvider.runPendingCallbacks()
        XCTAssertEqual(session.calls.filter { $0.hasPrefix("runCommand:") }, ["runCommand:say one", "runCommand:say two"])
    }

    func testNoMatchRunsNothing() throws {
        let session = TriggerTestSession()
        _ = try trigger().tryString(try XCTUnwrap(iTermStringLine(string: "all good")),
                                    in: session,
                                    partialLine: false,
                                    lineNumber: 1,
                                    useInterpolation: false)
        XCTAssertEqual(session.calls, [])
        XCTAssertEqual(session.scopeProvider.pendingCallbacks.count, 0)
    }
}
