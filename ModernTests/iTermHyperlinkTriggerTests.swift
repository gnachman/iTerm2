//
//  iTermHyperlinkTriggerTests.swift
//  ModernTests
//
//  Characterization tests for iTermHyperlinkTrigger, the “Make Hyperlink…” trigger. Profiles
//  store a trigger by its class name, so the runtime name "iTermHyperlinkTrigger" is stored
//  state. When the trigger fires, it fills in its parameter's backreferences to make a URL and
//  then, from a callback it schedules on the session's callback scheduler, asks the session to
//  link the matched cells to that URL. The session here is a stand-in that records what it is
//  asked.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermHyperlinkTriggerTests: XCTestCase {
    private let triggerName = "iTermHyperlinkTrigger"

    private func trigger(regex: String = "see (\\w+)", parameter: Any? = "https://example.com/\\1") throws -> Trigger {
        let trigger = try TriggerTestSupport.trigger(action: triggerName, parameter: parameter)
        trigger.regex = regex
        return trigger
    }

    /// Performs the action on a plain line whose only match is the whole line, and runs the
    /// callbacks it scheduled. Returns the session's calls.
    private func callsAfterPerforming(parameter: Any?, line: String = "go") throws -> [String] {
        let session = TriggerTestSession()
        let outcome = TriggerTestSupport.perform(try trigger(regex: line, parameter: parameter),
                                                 strings: [line],
                                                 ranges: [NSRange(location: 0, length: line.utf16.count)],
                                                 stringLine: try XCTUnwrap(iTermStringLine(string: line)),
                                                 session: session,
                                                 absoluteLine: 4)
        XCTAssertTrue(outcome.result)
        session.scopeProvider.runPendingCallbacks()
        return session.calls
    }

    // MARK: - The runtime contract

    // Profiles store a trigger's class by name, so the class must be found under that name, must
    // be a direct subclass of Trigger, and must have its own methods for the selectors the
    // settings UI and the trigger engine send.
    func testRuntimeContract() throws {
        let cls = try TriggerTestSupport.triggerClass(named: triggerName)
        XCTAssertTrue(class_getSuperclass(cls) === Trigger.self)
        XCTAssertTrue(TriggerTestSupport.overridesClassMethod(cls, "title"))
        for selector in ["description", "takesParameter", "isIdempotent",
                         "triggerOptionalParameterPlaceholderWithInterpolation:",
                         "triggerOptionalDefaultParameterValueWithInterpolation:",
                         "performActionWithCapturedStrings:capturedRanges:inSession:onString:atAbsoluteLineNumber:useInterpolation:stop:"] {
            XCTAssertTrue(TriggerTestSupport.overridesInstanceMethod(cls, selector), selector)
        }
        for selector in ["allowedMatchTypes", "detectsPrompt"] {
            XCTAssertFalse(TriggerTestSupport.overridesInstanceMethod(cls, selector), selector)
        }
        XCTAssertTrue(type(of: try trigger()) == cls)
    }

    // A trigger dictionary as a profile stores it loads as this class and is written back the same.
    func testStoredDictionaryRoundTrip() throws {
        try TriggerTestSupport.assertStoredDictionaryRoundTrip(action: triggerName, parameter: "https://example.com/\\1")
    }

    // MARK: - What the settings UI shows

    func testTitle() throws {
        let cls = try TriggerTestSupport.triggerClass(named: triggerName)
        let title: String = cls.title
        XCTAssertEqual(title, TriggerTestSupport.localized("Trigger.Hyperlink.Title", "Make Hyperlink…"))
    }

    // The description shows the parameter as it is stored: a string, the text of a number, or
    // "(null)" when there is none.
    func testDescription() throws {
        XCTAssertEqual(try trigger(parameter: "https://x.test/\\1").description, "Make Hyperlink with URL “https://x.test/\\1”")
        XCTAssertEqual(try trigger(parameter: NSNumber(value: 42)).description, "Make Hyperlink with URL “42”")
        XCTAssertEqual(try trigger(parameter: nil).description, "Make Hyperlink with URL “(null)”")
    }

    func testTakesParameter() throws {
        XCTAssertTrue(try trigger().takesParameter())
    }

    // Linking the same text again gives the same result, so the trigger may run on partial lines
    // that are later matched again.
    func testIsIdempotent() throws {
        XCTAssertTrue(try trigger().isIdempotent)
    }

    // The default parameter refers to the whole match, written for the interpolated or the
    // backreference form of the parameter.
    func testDefaultParameterValue() throws {
        let trigger = try trigger()
        XCTAssertEqual(trigger.triggerOptionalDefaultParameterValue(withInterpolation: false), "https://\\0")
        XCTAssertEqual(trigger.triggerOptionalDefaultParameterValue(withInterpolation: true), "https://\\(matches[0])")
    }

    // The placeholder of the parameter field is the default parameter value.
    func testPlaceholderIsTheDefaultParameterValue() throws {
        let trigger = try trigger()
        XCTAssertEqual(trigger.triggerOptionalParameterPlaceholder(withInterpolation: false), "https://\\0")
        XCTAssertEqual(trigger.triggerOptionalParameterPlaceholder(withInterpolation: true), "https://\\(matches[0])")
    }

    // MARK: - Performing the action

    // The URL is the parameter with its backreferences filled in from the captures. The link is
    // made only from the callback the trigger schedules, not at once, over the whole match
    // converted to screen cells, at the trigger's absolute line. The action returns YES, leaves
    // the stop flag alone and asks for no variable scope when interpolation is off.
    func testPerformLinksMatchInScreenCellsFromScheduledCallback() throws {
        let trigger = try trigger()
        let session = TriggerTestSession()
        // The match is "bc", string range {1, 2}, which covers cells 2 and 3 after the double
        // width first character.
        let outcome = TriggerTestSupport.perform(trigger,
                                                 strings: ["bc", "b"],
                                                 ranges: [NSRange(location: 1, length: 2), NSRange(location: 1, length: 1)],
                                                 stringLine: try TriggerTestSupport.doubleWidthStringLine(),
                                                 session: session,
                                                 absoluteLine: 5)
        XCTAssertTrue(outcome.result)
        XCTAssertFalse(outcome.stop)
        XCTAssertEqual(session.calls, ["variableScopeProvider"])
        XCTAssertEqual(session.scopeProvider.pendingCallbacks.count, 1)
        XCTAssertEqual(session.scopeProvider.scopeRequests, 0)

        session.scopeProvider.runPendingCallbacks()
        XCTAssertEqual(session.calls, ["variableScopeProvider", "makeHyperlink:https://example.com/b:2,2:5"])
        XCTAssertTrue(session.triggers.allSatisfy { $0 === trigger })
    }

    // An empty URL, from an empty or missing parameter, makes no link.
    func testEmptyURLMakesNoLink() throws {
        XCTAssertEqual(try callsAfterPerforming(parameter: ""), ["variableScopeProvider"])
        XCTAssertEqual(try callsAfterPerforming(parameter: nil), ["variableScopeProvider"])
    }

    // A number given as the parameter by a hand-written trigger is used as its text.
    func testNumericParameter() throws {
        XCTAssertEqual(try callsAfterPerforming(parameter: NSNumber(value: 42)),
                       ["variableScopeProvider", "makeHyperlink:42:0,2:4"])
    }

    // The URL is made the way a URL the user typed is: a host that is not ASCII is converted to
    // its ASCII form, which a strict URL parser would refuse.
    func testURLIsMadeAsAUserSuppliedURL() throws {
        XCTAssertNil(NSURL(string: "http://中国.icom.museum/", encodingInvalidCharacters: false))
        XCTAssertEqual(try callsAfterPerforming(parameter: "http://中国.icom.museum/\\0"),
                       ["variableScopeProvider", "makeHyperlink:http://xn--fiqs8s.icom.museum/go:0,2:4"])
    }

    // Text that cannot be made into a URL, here because its scheme has a space in it, makes no
    // link.
    func testInvalidURLMakesNoLink() throws {
        XCTAssertNil(NSURL(userSuppliedString: "a b://x/go"))
        XCTAssertEqual(try callsAfterPerforming(parameter: "a b://x/\\0"), ["variableScopeProvider"])
    }

    // With interpolation on, a parameter that refers only to the match and the line is evaluated
    // without the session's scope.
    func testInterpolatedParameterUsingOnlyTheMatch() throws {
        let session = TriggerTestSession()
        _ = TriggerTestSupport.perform(try trigger(parameter: #"https://example.com/\(matches[1])?line=\(line)"#),
                                       strings: ["see disk", "disk"],
                                       ranges: [NSRange(location: 0, length: 8), NSRange(location: 4, length: 4)],
                                       stringLine: try XCTUnwrap(iTermStringLine(string: "see disk")),
                                       session: session,
                                       absoluteLine: 7,
                                       useInterpolation: true)
        XCTAssertEqual(session.scopeProvider.scopeRequests, 0)
        session.scopeProvider.runPendingCallbacks()
        XCTAssertEqual(session.calls, ["variableScopeProvider", "makeHyperlink:https://example.com/disk?line=7:0,8:7"])
    }

    // With interpolation on, a parameter that needs the session's variables asks the scope
    // provider for a scope. When there is none the value cannot be made, so nothing is scheduled
    // and no link is made.
    func testInterpolatedParameterWithNoScopeLinksNothing() throws {
        let session = TriggerTestSession()
        let outcome = TriggerTestSupport.perform(try trigger(parameter: #"https://\(path)"#),
                                                 strings: ["see disk", "disk"],
                                                 ranges: [NSRange(location: 0, length: 8), NSRange(location: 4, length: 4)],
                                                 stringLine: try XCTUnwrap(iTermStringLine(string: "see disk")),
                                                 session: session,
                                                 useInterpolation: true)
        XCTAssertTrue(outcome.result)
        XCTAssertEqual(session.scopeProvider.scopeRequests, 1)
        XCTAssertEqual(session.scopeProvider.pendingCallbacks.count, 0)
        XCTAssertEqual(session.calls, ["variableScopeProvider"])
    }

    // MARK: - Through the regex path

    // Because the action returns YES, the trigger keeps matching along the line and links every
    // match; tryString then reports that later triggers may still run.
    func testEveryMatchOnALineIsLinked() throws {
        let trigger = try trigger()
        let session = TriggerTestSession()
        let stop = trigger.tryString(try XCTUnwrap(iTermStringLine(string: "see one, see two")),
                                     in: session,
                                     partialLine: false,
                                     lineNumber: 2,
                                     useInterpolation: false)
        XCTAssertFalse(stop)
        session.scopeProvider.runPendingCallbacks()
        XCTAssertEqual(session.calls.filter { $0.hasPrefix("makeHyperlink:") },
                       ["makeHyperlink:https://example.com/one:0,7:2", "makeHyperlink:https://example.com/two:9,7:2"])
    }
}
