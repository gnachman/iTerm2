//
//  AnnotateTriggerTests.swift
//  ModernTests
//
//  Characterization tests for AnnotateTrigger, the trigger that attaches an annotation to the
//  text it matches.
//

import XCTest
@testable import iTerm2SharedARC

final class AnnotateTriggerTests: XCTestCase {
    private let triggerName = "AnnotateTrigger"

    // Profiles store a trigger's class by name, so the class must be found under that name and
    // must answer the class and instance methods the settings UI and the trigger engine use.
    func testRuntimeContract() throws {
        let cls = try TriggerTestSupport.triggerClass(named: triggerName)
        let title: String = cls.title
        XCTAssertEqual(title, TriggerTestSupport.localized("Trigger.Annotate.Title", "Annotate…"))
        XCTAssertTrue(TriggerTestSupport.overridesClassMethod(cls, "title"))
        for selector in ["description", "takesParameter", "allowedMatchTypes",
                         "triggerOptionalParameterPlaceholderWithInterpolation:",
                         "performActionWithCapturedStrings:capturedRanges:inSession:onString:atAbsoluteLineNumber:useInterpolation:stop:"] {
            XCTAssertTrue(TriggerTestSupport.overridesInstanceMethod(cls, selector), selector)
        }
        for selector in ["isIdempotent", "detectsPrompt"] {
            XCTAssertFalse(TriggerTestSupport.overridesInstanceMethod(cls, selector), selector)
        }

        let trigger = try TriggerTestSupport.trigger(action: triggerName)
        XCTAssertTrue(type(of: trigger) == cls)
        XCTAssertTrue(trigger.takesParameter())
        XCTAssertFalse(trigger.isIdempotent)
        XCTAssertFalse(trigger.detectsPrompt)
        XCTAssertEqual(trigger.triggerOptionalParameterPlaceholder(withInterpolation: false), "Enter annotation")
        XCTAssertEqual(trigger.triggerOptionalParameterPlaceholder(withInterpolation: true), "Enter annotation")
    }

    // An annotation needs the range of matched text, so only regular expression matches are
    // allowed, never events.
    func testAllowedMatchTypesAreRegexOnly() throws {
        let trigger = try TriggerTestSupport.trigger(action: triggerName)
        XCTAssertEqual(trigger.allowedMatchTypes, [NSNumber(value: 0)])
    }

    // The description shows the parameter as it is stored: a string, the text of a number, or
    // "(null)" when there is none. It repeats the word "as".
    func testDescription() throws {
        XCTAssertEqual(try TriggerTestSupport.trigger(action: triggerName, parameter: "Saw \\1").description,
                       "Annotate as as “Saw \\1”")
        XCTAssertEqual(try TriggerTestSupport.trigger(action: triggerName, parameter: NSNumber(value: 42)).description,
                       "Annotate as as “42”")
        XCTAssertEqual(try TriggerTestSupport.trigger(action: triggerName).description,
                       "Annotate as as “(null)”")
    }

    // A trigger dictionary as a profile stores it loads as this class and is written back the same.
    func testStoredDictionaryRoundTrip() throws {
        try TriggerTestSupport.assertStoredDictionaryRoundTrip(action: triggerName, parameter: "Saw \\1")
    }

    // The annotation is made over the whole match converted to screen cells, at the trigger's
    // absolute line, and its text is set from the callback the trigger schedules. The action
    // returns YES and leaves the stop flag alone.
    func testPerformAnnotatesMatchInScreenCells() throws {
        let trigger = try TriggerTestSupport.trigger(action: triggerName, parameter: "Saw \\1")
        let session = TriggerTestSession()
        let annotation = PTYAnnotation()
        session.annotationToMake = annotation
        let stringLine = try TriggerTestSupport.doubleWidthStringLine()
        // The match is "bc", string range {1, 2}, which covers cells 2 and 3 after the double
        // width first character.
        let outcome = TriggerTestSupport.perform(trigger,
                                                 strings: ["bc", "b"],
                                                 ranges: [NSRange(location: 1, length: 2), NSRange(location: 1, length: 1)],
                                                 stringLine: stringLine,
                                                 session: session,
                                                 absoluteLine: 5)
        XCTAssertTrue(outcome.result)
        XCTAssertFalse(outcome.stop)
        XCTAssertEqual(session.calls, ["isInAlternateScreen", "makeAnnotation:2,2:5", "variableScopeProvider"])
        XCTAssertEqual(session.scopeProvider.pendingCallbacks.count, 1)

        session.scopeProvider.runPendingCallbacks()
        XCTAssertEqual(session.calls, ["isInAlternateScreen", "makeAnnotation:2,2:5", "variableScopeProvider",
                                       "setAnnotation:Saw b"])
        XCTAssertTrue(session.annotationsSet.first === annotation)
        XCTAssertTrue(session.triggers.allSatisfy { $0 === trigger })
    }

    // A match that covers no screen cells is not annotated, and the session is not consulted.
    func testPerformWithEmptyMatchDoesNothing() throws {
        let trigger = try TriggerTestSupport.trigger(action: triggerName, parameter: "note")
        let session = TriggerTestSession()
        session.annotationToMake = PTYAnnotation()
        let outcome = TriggerTestSupport.perform(trigger,
                                                 strings: [""],
                                                 ranges: [NSRange(location: 1, length: 0)],
                                                 stringLine: iTermStringLine(string: "abc"),
                                                 session: session)
        XCTAssertTrue(outcome.result)
        XCTAssertFalse(outcome.stop)
        XCTAssertEqual(session.calls, [])
    }

    // Nothing is annotated in the alternate screen.
    func testPerformInAlternateScreenDoesNothing() throws {
        let trigger = try TriggerTestSupport.trigger(action: triggerName, parameter: "note")
        let session = TriggerTestSession()
        session.inAlternateScreen = true
        session.annotationToMake = PTYAnnotation()
        let outcome = TriggerTestSupport.perform(trigger,
                                                 strings: ["abc"],
                                                 ranges: [NSRange(location: 0, length: 3)],
                                                 stringLine: iTermStringLine(string: "abc"),
                                                 session: session)
        XCTAssertTrue(outcome.result)
        XCTAssertEqual(session.calls, ["isInAlternateScreen"])
        XCTAssertEqual(session.scopeProvider.pendingCallbacks.count, 0)
    }

    // When the session makes no annotation, the parameter is not evaluated and nothing is set.
    func testPerformWhenNoAnnotationIsMadeStops() throws {
        let trigger = try TriggerTestSupport.trigger(action: triggerName, parameter: "note")
        let session = TriggerTestSession()
        let outcome = TriggerTestSupport.perform(trigger,
                                                 strings: ["abc"],
                                                 ranges: [NSRange(location: 0, length: 3)],
                                                 stringLine: iTermStringLine(string: "abc"),
                                                 session: session,
                                                 absoluteLine: 3)
        XCTAssertTrue(outcome.result)
        XCTAssertEqual(session.calls, ["isInAlternateScreen", "makeAnnotation:0,3:3"])
        XCTAssertEqual(session.scopeProvider.pendingCallbacks.count, 0)
    }
}
