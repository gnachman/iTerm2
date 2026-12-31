//
//  iTermRPCTriggerTests.swift
//  ModernTests
//
//  Characterization tests for iTermRPCTrigger, the “Invoke Script Function” trigger. Profiles
//  store a trigger by its class name, so the runtime name "iTermRPCTrigger" is stored state. When
//  the trigger fires it asks the session to invoke its parameter, unchanged, as a function call,
//  with the match's captured strings and their ranges, the line's text and the line number as
//  temporary variables. The session here is a stand-in that records what it is asked, so no
//  script runs; what the session does with an error or a timeout of the call is outside the
//  trigger.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermRPCTriggerTests: XCTestCase {
    private let triggerName = "iTermRPCTrigger"

    /// The names of the temporary variables the trigger defines for the function call, in the
    /// order the trigger lists them.
    private let triggerPaths = ["trigger.captured_strings",
                                "trigger.captured_ranges",
                                "trigger.input",
                                "trigger.line_number"]

    private func trigger(parameter: Any? = "f(x: 1)") throws -> Trigger {
        return try TriggerTestSupport.trigger(action: triggerName, parameter: parameter)
    }

    // MARK: - The runtime contract

    // Profiles store a trigger's class by name, so the class must be found under that name, must
    // be a direct subclass of Trigger, and must have its own methods for the selectors the
    // settings UI and the trigger engine send.
    func testRuntimeContract() throws {
        let cls = try TriggerTestSupport.triggerClass(named: triggerName)
        XCTAssertTrue(class_getSuperclass(cls) === Trigger.self)
        XCTAssertTrue(TriggerTestSupport.overridesClassMethod(cls, "title"))
        for selector in ["description", "takesParameter", "allowedMatchTypes", "allPaths",
                         "triggerOptionalParameterPlaceholderWithInterpolation:",
                         "newParameterDelegateWithPassthrough:",
                         "performActionWithCapturedStrings:capturedRanges:inSession:onString:atAbsoluteLineNumber:useInterpolation:stop:"] {
            XCTAssertTrue(TriggerTestSupport.overridesInstanceMethod(cls, selector), selector)
        }
        for selector in ["isIdempotent", "detectsPrompt", "paramIsPopupButton",
                         "triggerOptionalDefaultParameterValueWithInterpolation:"] {
            XCTAssertFalse(TriggerTestSupport.overridesInstanceMethod(cls, selector), selector)
        }
        XCTAssertTrue(type(of: try trigger()) == cls)
    }

    // A trigger dictionary as a profile stores it loads as this class and is written back the same.
    func testStoredDictionaryRoundTrip() throws {
        try TriggerTestSupport.assertStoredDictionaryRoundTrip(action: triggerName, parameter: "notify(text: \\1)")
    }

    // MARK: - What the settings UI shows

    func testTitle() throws {
        let cls = try TriggerTestSupport.triggerClass(named: triggerName)
        let title: String = cls.title
        XCTAssertEqual(title, TriggerTestSupport.localized("Trigger.RPC.Title", "Invoke Script Function"))
    }

    // The description shows the parameter as it is stored: a string, the text of a number, or
    // "(null)" when there is none.
    func testDescription() throws {
        XCTAssertEqual(try trigger(parameter: "f(x: 1)").description, "Invoke Script Function “f(x: 1)”")
        XCTAssertEqual(try trigger(parameter: NSNumber(value: 42)).description, "Invoke Script Function “42”")
        XCTAssertEqual(try trigger(parameter: nil).description, "Invoke Script Function “(null)”")
    }

    // The parameter field's placeholder asks for a function call, whether or not the profile
    // uses interpolated strings.
    func testPlaceholder() throws {
        let trigger = try trigger()
        let expected = TriggerTestSupport.localized("Trigger.RPC.Placeholder", "Function call")
        XCTAssertEqual(trigger.triggerOptionalParameterPlaceholder(withInterpolation: false), expected)
        XCTAssertEqual(trigger.triggerOptionalParameterPlaceholder(withInterpolation: true), expected)
    }

    func testTakesParameter() throws {
        XCTAssertTrue(try trigger().takesParameter())
    }

    // The trigger can match a regular expression or any event.
    func testAllowedMatchTypes() throws {
        XCTAssertEqual(try trigger().allowedMatchTypes,
                       TriggerTestSupport.regexMatchType.union(TriggerTestSupport.allEventMatchTypes))
    }

    // The trigger lists the names of the temporary variables it defines, which the parameter
    // editor offers as completions.
    func testAllPaths() throws {
        let trigger = try trigger()
        let value = trigger.perform(NSSelectorFromString("allPaths"))?.takeUnretainedValue()
        XCTAssertEqual(try XCTUnwrap(value as? [String]), triggerPaths)
    }

    // The parameter editor's delegate suggests only function calls at the top level, forwards
    // editing messages to the passthrough, and offers the trigger's temporary variables among the
    // session's variables. An empty field's completions list every path and function.
    func testParameterDelegate() throws {
        let passthrough = PassthroughTextFieldDelegate()
        let result = try trigger().newParameterDelegate(withPassthrough: passthrough)
        let delegate = try XCTUnwrap(result as? iTermFunctionCallTextFieldDelegate)
        XCTAssertTrue(type(of: delegate) == iTermFunctionCallTextFieldDelegate.self)
        XCTAssertTrue(delegate.functionsOnly)
        XCTAssertTrue((delegate.passthrough as AnyObject?) === passthrough)

        // lastEntry is the text the field held when completion began; the delegate sets it from
        // the field editor, which this test does not have.
        delegate.setValue("", forKey: "lastEntry")
        var selectedIndex = 0
        let completions = (delegate as NSControlTextEditingDelegate).control?(NSTextField(),
                                                                             textView: NSTextView(),
                                                                             completions: [],
                                                                             forPartialWordRange: NSRange(location: 0, length: 0),
                                                                             // SWIFT-MIGRATION-UNSAFE(system): NSControlTextEditingDelegate's completions method, an AppKit API, reports the item to select through a pointer to an integer.
                                                                             indexOfSelectedItem: &selectedIndex) ?? []
        for path in triggerPaths {
            XCTAssertTrue(completions.contains(path), path)
        }
    }

    // MARK: - Performing the action

    // The session is asked to invoke the parameter as it is, without filling in backreferences,
    // with the captured strings, their ranges, the line's text and its absolute line number as
    // temporary variables, and with the captured strings as the call's backreferences. The action
    // returns YES, leaves the stop flag alone and asks for no variable scope.
    func testPerformInvokesTheParameterWithTheMatch() throws {
        let trigger = try trigger(parameter: "f(x: \\1)")
        let session = TriggerTestSession()
        // The line's string value borrows the line's storage, so the line is kept alive until the
        // variables have been checked.
        let stringLine = try XCTUnwrap(iTermStringLine(string: "see disk"))
        defer { withExtendedLifetime(stringLine) {} }
        let outcome = TriggerTestSupport.perform(trigger,
                                                 strings: ["see disk", "disk"],
                                                 ranges: [NSRange(location: 0, length: 8), NSRange(location: 4, length: 4)],
                                                 stringLine: stringLine,
                                                 session: session,
                                                 absoluteLine: 12)
        XCTAssertTrue(outcome.result)
        XCTAssertFalse(outcome.stop)
        XCTAssertEqual(session.calls, ["invoke:f(x: \\1)"])
        XCTAssertTrue(session.triggers.allSatisfy { $0 === trigger })
        XCTAssertEqual(session.scopeProvider.scopeRequests, 0)
        XCTAssertEqual(session.scopeProvider.pendingCallbacks.count, 0)

        let invocation = try XCTUnwrap(session.invocations.first)
        XCTAssertEqual(invocation.captures, ["see disk", "disk"])
        let expected: NSDictionary = [
            "trigger.captured_strings": ["see disk", "disk"],
            "trigger.captured_ranges": [[0, 8], [4, 4]],
            "trigger.input": "see disk",
            "trigger.line_number": NSNumber(value: Int64(12))
        ]
        XCTAssertEqual(invocation.variables as NSDictionary, expected)
    }

    // With interpolation on, the parameter is still passed as it is: the trigger evaluates
    // nothing itself.
    func testPerformWithInterpolationPassesTheParameterUnchanged() throws {
        let session = TriggerTestSession()
        let outcome = TriggerTestSupport.perform(try trigger(parameter: #"f(x: "\(matches[1])")"#),
                                                 strings: ["see disk", "disk"],
                                                 ranges: [NSRange(location: 0, length: 8), NSRange(location: 4, length: 4)],
                                                 stringLine: try XCTUnwrap(iTermStringLine(string: "see disk")),
                                                 session: session,
                                                 useInterpolation: true)
        XCTAssertTrue(outcome.result)
        XCTAssertEqual(session.calls, [#"invoke:f(x: "\(matches[1])")"#])
        XCTAssertEqual(session.scopeProvider.scopeRequests, 0)
    }

    // An event trigger fires with one empty captured string at an empty range, on the cursor's
    // line.
    func testPerformForAnEvent() throws {
        let session = TriggerTestSession()
        // The line's string value borrows the line's storage, so the line is kept alive until the
        // variables have been checked.
        let stringLine = try XCTUnwrap(iTermStringLine(string: ""))
        defer { withExtendedLifetime(stringLine) {} }
        _ = TriggerTestSupport.perform(try trigger(),
                                       strings: [""],
                                       ranges: [NSRange(location: 0, length: 0)],
                                       stringLine: stringLine,
                                       session: session,
                                       absoluteLine: 0)
        let invocation = try XCTUnwrap(session.invocations.first)
        XCTAssertEqual(invocation.captures, [""])
        let expected: NSDictionary = [
            "trigger.captured_strings": [""],
            "trigger.captured_ranges": [[0, 0]],
            "trigger.input": "",
            "trigger.line_number": NSNumber(value: Int64(0))
        ]
        XCTAssertEqual(invocation.variables as NSDictionary, expected)
    }

    // A parameter that is not a string, such as a number in a hand-written trigger, or a missing
    // one, invokes nothing; the action still returns YES so later matches on the line are tried.
    func testPerformWithoutAStringParameterInvokesNothing() throws {
        for parameter in [NSNumber(value: 42), nil] as [Any?] {
            let session = TriggerTestSession()
            let outcome = TriggerTestSupport.perform(try trigger(parameter: parameter),
                                                     strings: ["go"],
                                                     ranges: [NSRange(location: 0, length: 2)],
                                                     stringLine: try XCTUnwrap(iTermStringLine(string: "go")),
                                                     session: session)
            XCTAssertTrue(outcome.result, "\(String(describing: parameter))")
            XCTAssertFalse(outcome.stop, "\(String(describing: parameter))")
            XCTAssertEqual(session.calls, [], "\(String(describing: parameter))")
        }
    }

    // MARK: - Through the regex path

    // Because the action returns YES, the trigger keeps matching along the line and invokes the
    // function once for each match; tryString then reports that later triggers may still run.
    func testEveryMatchOnALineInvokesTheFunction() throws {
        let trigger = try trigger(parameter: "f()")
        trigger.regex = "see (\\w+)"
        let session = TriggerTestSession()
        let stop = trigger.tryString(try XCTUnwrap(iTermStringLine(string: "see one, see two")),
                                     in: session,
                                     partialLine: false,
                                     lineNumber: 2,
                                     useInterpolation: false)
        XCTAssertFalse(stop)
        XCTAssertEqual(session.calls, ["invoke:f()", "invoke:f()"])
        XCTAssertEqual(session.invocations.map(\.captures), [["see one", "one"], ["see two", "two"]])
        let ranges = session.invocations.map { $0.variables["trigger.captured_ranges"] ?? NSNull() }
        XCTAssertEqual(ranges as NSArray, [[[0, 7], [4, 3]], [[9, 7], [13, 3]]] as NSArray)
    }
}

/// A text field delegate that does nothing, given to the parameter editor's delegate as its
/// passthrough.
private final class PassthroughTextFieldDelegate: NSObject, NSTextFieldDelegate {
}
