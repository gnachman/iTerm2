//
//  CaptureTriggerTests.swift
//  ModernTests
//
//  Characterization tests for CaptureTrigger, the trigger that captures matching output into
//  the Captured Output tool.
//

import XCTest
@testable import iTerm2SharedARC

final class CaptureTriggerTests: XCTestCase {
    private let triggerName = "CaptureTrigger"

    // Profiles store a trigger's class by name, so the class must be found under that name and
    // must answer the class and instance methods the settings UI and the trigger engine use.
    func testRuntimeContract() throws {
        let cls = try TriggerTestSupport.triggerClass(named: triggerName)
        let title: String = cls.title
        XCTAssertEqual(title, TriggerTestSupport.localized("Trigger.Capture.Title", "Capture Output"))
        XCTAssertTrue(TriggerTestSupport.overridesClassMethod(cls, "title"))
        for selector in ["description", "takesParameter",
                         "triggerOptionalParameterPlaceholderWithInterpolation:",
                         "showCaptureOutputToolInSession:",
                         "performActionWithCapturedStrings:capturedRanges:inSession:onString:atAbsoluteLineNumber:useInterpolation:stop:"] {
            XCTAssertTrue(TriggerTestSupport.overridesInstanceMethod(cls, selector), selector)
        }
        for selector in ["isIdempotent", "detectsPrompt", "allowedMatchTypes"] {
            XCTAssertFalse(TriggerTestSupport.overridesInstanceMethod(cls, selector), selector)
        }

        let trigger = try TriggerTestSupport.trigger(action: triggerName)
        XCTAssertTrue(type(of: trigger) == cls)
        XCTAssertTrue(trigger.takesParameter())
        XCTAssertFalse(trigger.isIdempotent)
        XCTAssertFalse(trigger.detectsPrompt)
        XCTAssertEqual(trigger.allowedMatchTypes, TriggerTestSupport.regexMatchType)
        XCTAssertEqual(trigger.triggerOptionalParameterPlaceholder(withInterpolation: false), "Coprocess to run on activation")
        XCTAssertEqual(trigger.triggerOptionalParameterPlaceholder(withInterpolation: true), "Coprocess to run on activation")
    }

    // The description names the command only when the parameter is a nonempty string.
    func testDescription() throws {
        XCTAssertEqual(try TriggerTestSupport.trigger(action: triggerName, parameter: "open \\1").description,
                       "Capture output, running “open \\1” on double-click")
        XCTAssertEqual(try TriggerTestSupport.trigger(action: triggerName, parameter: "").description,
                       "Capture Output")
        XCTAssertEqual(try TriggerTestSupport.trigger(action: triggerName, parameter: NSNumber(value: 42)).description,
                       "Capture Output")
        XCTAssertEqual(try TriggerTestSupport.trigger(action: triggerName).description,
                       "Capture Output")
    }

    // A trigger dictionary as a profile stores it loads as this class and is written back the same.
    func testStoredDictionaryRoundTrip() throws {
        try TriggerTestSupport.assertStoredDictionaryRoundTrip(action: triggerName, parameter: "open \\1")
    }

    // The selector showCaptureOutputToolInSession: asks the session to show the tool.
    func testShowCaptureOutputToolInSession() throws {
        let trigger = try TriggerTestSupport.trigger(action: triggerName)
        let session = TriggerTestSession()
        _ = trigger.perform(NSSelectorFromString("showCaptureOutputToolInSession:"), with: session)
        XCTAssertEqual(session.calls, ["showCapturedOutputTool"])
        XCTAssertTrue(session.triggers.first === trigger)
    }

    // With shell integration installed, the action asks for the tool's announcement, captures the
    // line, its captures and its absolute line number, and returns NO. The command is the
    // parameter with backreferences filled in, and whether to interpolate it is the session's
    // setting, not the argument.
    func testPerformCapturesOutputWithShellIntegration() throws {
        let trigger = try TriggerTestSupport.trigger(action: triggerName, parameter: "open \\1")
        let session = TriggerTestSession()
        let outcome = TriggerTestSupport.perform(trigger,
                                                 strings: ["file.txt:3", "file.txt"],
                                                 ranges: [NSRange(location: 4, length: 10),
                                                          NSRange(location: 4, length: 8)],
                                                 stringLine: iTermStringLine(string: "see file.txt:3"),
                                                 session: session,
                                                 absoluteLine: 99,
                                                 useInterpolation: true)
        XCTAssertFalse(outcome.result)
        XCTAssertFalse(outcome.stop)
        XCTAssertEqual(session.calls, ["isShellIntegrationInstalled",
                                       "showCapturedOutputToolNotVisibleAnnouncementIfNeeded",
                                       "shouldUseInterpolatedStrings",
                                       "variableScopeProvider",
                                       "didCaptureOutput"])
        XCTAssertTrue(session.triggers.allSatisfy { $0 === trigger })
        XCTAssertEqual(session.scopeProvider.scopeRequests, 0)
        XCTAssertEqual(session.scopeProvider.pendingCallbacks.count, 0)

        let output = try XCTUnwrap(session.capturedOutputs.first)
        XCTAssertEqual(session.capturedOutputs.count, 1)
        XCTAssertEqual(output.absoluteLineNumber, 99)
        XCTAssertEqual(output.line, "see file.txt:3")
        XCTAssertEqual(output.values as? [String], ["file.txt:3", "file.txt"])
        XCTAssertEqual(output.promisedCommand?.maybeValue as String?, "open file.txt")
        XCTAssertFalse(output.state)
        XCTAssertNil(output.mark)
    }

    // Without shell integration, the action asks for the announcement that shell integration is
    // required instead, and still captures the output.
    func testPerformWithoutShellIntegrationAnnouncesRequirement() throws {
        let trigger = try TriggerTestSupport.trigger(action: triggerName, parameter: "")
        let session = TriggerTestSession()
        session.shellIntegrationInstalled = false
        let outcome = TriggerTestSupport.perform(trigger,
                                                 strings: ["x"],
                                                 ranges: [NSRange(location: 0, length: 1)],
                                                 stringLine: iTermStringLine(string: "x"),
                                                 session: session)
        XCTAssertFalse(outcome.result)
        XCTAssertEqual(session.calls, ["isShellIntegrationInstalled",
                                       "showShellIntegrationRequiredAnnouncement",
                                       "shouldUseInterpolatedStrings",
                                       "variableScopeProvider",
                                       "didCaptureOutput"])
        let output = try XCTUnwrap(session.capturedOutputs.first)
        XCTAssertEqual(output.promisedCommand?.maybeValue as String?, "")
    }

    // When the session says to interpolate, a command that needs the session's variables is
    // evaluated in its scope even though the argument said not to. With no scope the promised
    // command fails.
    func testPerformInterpolatesWhenTheSessionSaysTo() throws {
        let trigger = try TriggerTestSupport.trigger(action: triggerName, parameter: "open \\(path)")
        let session = TriggerTestSession()
        session.shouldUseInterpolatedStrings = true
        _ = TriggerTestSupport.perform(trigger,
                                       strings: ["x"],
                                       ranges: [NSRange(location: 0, length: 1)],
                                       stringLine: iTermStringLine(string: "x"),
                                       session: session,
                                       useInterpolation: false)
        XCTAssertEqual(session.scopeProvider.scopeRequests, 1)
        let output = try XCTUnwrap(session.capturedOutputs.first)
        // A rejected promise holds an error and no value.
        XCTAssertNil(output.promisedCommand?.maybeValue)
        XCTAssertNotNil(output.promisedCommand?.maybeError)
    }
}
