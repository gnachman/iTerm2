//
//  CoprocessTriggerTests.swift
//  ModernTests
//
//  Characterization tests for CoprocessTrigger, the “Run Coprocess…” trigger, and its subclass
//  MuteCoprocessTrigger, the “Run Silent Coprocess…” trigger. Profiles store a trigger by its
//  class name, so the runtime names "CoprocessTrigger" and "MuteCoprocessTrigger" are stored
//  state. When either trigger fires, it fills in its parameter's backreferences and then, from a
//  callback it schedules on the session's callback scheduler, asks the session to launch the
//  resulting command as a coprocess. The silent variant asks for a coprocess whose output is not
//  shown. The session here is a stand-in that records what it is asked; no coprocess is launched.
//  What happens when a coprocess is already running is decided by the session, not the trigger.
//

import XCTest
@testable import iTerm2SharedARC

final class CoprocessTriggerTests: XCTestCase {
    private let coprocessName = "CoprocessTrigger"
    private let muteName = "MuteCoprocessTrigger"

    /// The user defaults key the session uses to let the user silence its warning that two
    /// coprocesses cannot run at once. The trigger passes it as the launch's identifier.
    private let suppressionKey = "NoSyncSuppressCoprocessTriggerWarning"

    private let performSelector = "performActionWithCapturedStrings:capturedRanges:inSession:onString:atAbsoluteLineNumber:useInterpolation:stop:"

    private func trigger(_ name: String, regex: String = "error: (\\w+)", parameter: Any? = "notify \\1") throws -> Trigger {
        let trigger = try TriggerTestSupport.trigger(action: name, parameter: parameter)
        trigger.regex = regex
        return trigger
    }

    /// Performs the action on "error: disk", whose first capture is "disk", and returns the
    /// outcome and the session.
    private func perform(_ trigger: Trigger,
                         useInterpolation: Bool = false) throws -> (outcome: (result: Bool, stop: Bool), session: TriggerTestSession) {
        let session = TriggerTestSession()
        let outcome = TriggerTestSupport.perform(trigger,
                                                 strings: ["error: disk", "disk"],
                                                 ranges: [NSRange(location: 0, length: 11),
                                                          NSRange(location: 7, length: 4)],
                                                 stringLine: try XCTUnwrap(iTermStringLine(string: "error: disk")),
                                                 session: session,
                                                 useInterpolation: useInterpolation)
        return (outcome, session)
    }

    /// Whether the class has its own method for the instance selector, rather than one it
    /// inherits from the given superclass.
    private func overrides(_ cls: AnyClass, _ selectorName: String, of superclass: AnyClass) -> Bool {
        let selector = NSSelectorFromString(selectorName)
        guard let own = class_getInstanceMethod(cls, selector) else {
            return false
        }
        guard let inherited = class_getInstanceMethod(superclass, selector) else {
            return true
        }
        return own != inherited
    }

    // MARK: - The runtime contract

    // Profiles store a trigger's class by name, so each class must be found under its name. The
    // silent trigger is a subclass of the ordinary one, which is a direct subclass of Trigger.
    // Each must have its own methods for the selectors the settings UI and the trigger engine
    // send, and the silent one inherits the description, the match types and the action.
    func testRuntimeContract() throws {
        let coprocess = try TriggerTestSupport.triggerClass(named: coprocessName)
        let mute = try TriggerTestSupport.triggerClass(named: muteName)
        XCTAssertTrue(class_getSuperclass(coprocess) === Trigger.self)
        XCTAssertTrue(class_getSuperclass(mute) === coprocess)

        XCTAssertTrue(TriggerTestSupport.overridesClassMethod(coprocess, "title"))
        for selector in ["description", "takesParameter", "allowedMatchTypes",
                         "triggerOptionalParameterPlaceholderWithInterpolation:", performSelector] {
            XCTAssertTrue(TriggerTestSupport.overridesInstanceMethod(coprocess, selector), selector)
        }
        XCTAssertNotNil(class_getInstanceMethod(coprocess, NSSelectorFromString("isSilent")))
        for selector in ["isIdempotent", "detectsPrompt", "triggerOptionalDefaultParameterValueWithInterpolation:"] {
            XCTAssertFalse(TriggerTestSupport.overridesInstanceMethod(coprocess, selector), selector)
        }

        let ownTitle = class_getClassMethod(mute, NSSelectorFromString("title"))
        XCTAssertNotNil(ownTitle)
        XCTAssertTrue(ownTitle != class_getClassMethod(coprocess, NSSelectorFromString("title")))
        for selector in ["takesParameter", "triggerOptionalParameterPlaceholderWithInterpolation:", "isSilent"] {
            XCTAssertTrue(overrides(mute, selector, of: coprocess), selector)
        }
        for selector in ["description", "allowedMatchTypes", performSelector] {
            XCTAssertFalse(overrides(mute, selector, of: coprocess), selector)
        }

        XCTAssertTrue(type(of: try trigger(coprocessName)) == coprocess)
        XCTAssertTrue(type(of: try trigger(muteName)) == mute)
    }

    // A trigger dictionary as a profile stores it loads as each class and is written back the same.
    func testStoredDictionaryRoundTrip() throws {
        try TriggerTestSupport.assertStoredDictionaryRoundTrip(action: coprocessName, parameter: "notify \\1")
        try TriggerTestSupport.assertStoredDictionaryRoundTrip(action: muteName, parameter: "notify \\1")
    }

    // The settings UI lists both classes for terminal sessions, and finds a stored trigger's
    // entry by comparing its action with each listed class's name.
    func testListedForTerminalSessionsUnderTheirNames() throws {
        let terminalClasses: [AnyClass]? = TriggerController.triggerClasses(forTerminal: true)
        let names = try XCTUnwrap(terminalClasses).map { NSStringFromClass($0) }
        XCTAssertTrue(names.contains(coprocessName))
        XCTAssertTrue(names.contains(muteName))
        let browserClasses: [AnyClass]? = TriggerController.triggerClasses(forTerminal: false)
        let browserNames = try XCTUnwrap(browserClasses).map { NSStringFromClass($0) }
        XCTAssertFalse(browserNames.contains(coprocessName))
        XCTAssertFalse(browserNames.contains(muteName))
    }

    // MARK: - What the settings UI shows

    func testTitle() throws {
        let title: String = try TriggerTestSupport.triggerClass(named: coprocessName).title
        XCTAssertEqual(title, TriggerTestSupport.localized("Trigger.Coprocess.Title", "Run Coprocess…"))
    }

    func testMuteTitle() throws {
        let title: String = try TriggerTestSupport.triggerClass(named: muteName).title
        XCTAssertEqual(title, TriggerTestSupport.localized("Trigger.MuteCoprocess.Title", "Run Silent Coprocess…"))
    }

    // The description shows the parameter as it is stored: a string, the text of a number, or
    // "(null)" when there is none. The silent trigger has the same description.
    func testDescription() throws {
        for name in [coprocessName, muteName] {
            XCTAssertEqual(try trigger(name, parameter: "tail -f log").description, "Run Coprocess “tail -f log”", name)
            XCTAssertEqual(try trigger(name, parameter: NSNumber(value: 42)).description, "Run Coprocess “42”", name)
            XCTAssertEqual(try trigger(name, parameter: nil).description, "Run Coprocess “(null)”", name)
        }
    }

    func testTakesParameter() throws {
        XCTAssertTrue(try trigger(coprocessName).takesParameter())
    }

    func testMuteTakesParameter() throws {
        XCTAssertTrue(try trigger(muteName).takesParameter())
    }

    // The placeholder of the parameter field is the same with or without interpolation.
    func testPlaceholder() throws {
        let trigger = try trigger(coprocessName)
        XCTAssertEqual(trigger.triggerOptionalParameterPlaceholder(withInterpolation: false), "Enter coprocess command to run")
        XCTAssertEqual(trigger.triggerOptionalParameterPlaceholder(withInterpolation: true), "Enter coprocess command to run")
    }

    func testMutePlaceholder() throws {
        let trigger = try trigger(muteName)
        XCTAssertEqual(trigger.triggerOptionalParameterPlaceholder(withInterpolation: false), "Enter coprocess command to run")
        XCTAssertEqual(trigger.triggerOptionalParameterPlaceholder(withInterpolation: true), "Enter coprocess command to run")
    }

    // A coprocess needs a live session, so either trigger may match a regular expression or any
    // event except the session ending (107).
    func testAllowedMatchTypesAreRegexAndEveryEventButSessionEnded() throws {
        let expected = TriggerTestSupport.regexMatchType.union(TriggerTestSupport.allEventMatchTypes.subtracting([NSNumber(value: 107)]))
        XCTAssertEqual(try trigger(coprocessName).allowedMatchTypes, expected)
        XCTAssertEqual(try trigger(muteName).allowedMatchTypes, expected)
    }

    // MARK: - Performing the action

    // The parameter's backreferences are filled in from the captures, and the coprocess is
    // launched only from the callback the trigger schedules, not at once, with the warning
    // suppression key as its identifier and with its output shown. The action returns YES,
    // leaves the stop flag alone and asks for no variable scope when interpolation is off.
    func testPerformLaunchesShownCoprocessFromScheduledCallback() throws {
        let trigger = try trigger(coprocessName)
        let (outcome, session) = try perform(trigger)
        XCTAssertTrue(outcome.result)
        XCTAssertFalse(outcome.stop)
        XCTAssertEqual(session.calls, ["variableScopeProvider"])
        XCTAssertEqual(session.scopeProvider.pendingCallbacks.count, 1)
        XCTAssertEqual(session.scopeProvider.scopeRequests, 0)

        session.scopeProvider.runPendingCallbacks()
        XCTAssertEqual(session.calls, ["variableScopeProvider", "launchCoprocess:notify disk:\(suppressionKey):shown"])
        XCTAssertTrue(session.triggers.allSatisfy { $0 === trigger })
    }

    // The silent trigger does the same but asks for a coprocess whose output is not shown.
    func testMutePerformLaunchesSilentCoprocess() throws {
        let trigger = try trigger(muteName)
        let (outcome, session) = try perform(trigger)
        XCTAssertTrue(outcome.result)
        XCTAssertFalse(outcome.stop)
        XCTAssertEqual(session.calls, ["variableScopeProvider"])

        session.scopeProvider.runPendingCallbacks()
        XCTAssertEqual(session.calls, ["variableScopeProvider", "launchCoprocess:notify disk:\(suppressionKey):silent"])
        XCTAssertTrue(session.triggers.allSatisfy { $0 === trigger })
    }

    // A number given as the parameter by a hand-written trigger is used as its text, and a trigger
    // with no parameter launches an empty command.
    func testNumericAndMissingParameters() throws {
        let cases: [(parameter: Any?, call: String)] = [(NSNumber(value: 42), "launchCoprocess:42:\(suppressionKey):shown"),
                                                        (nil, "launchCoprocess::\(suppressionKey):shown")]
        for (parameter, call) in cases {
            let (_, session) = try perform(try trigger(coprocessName, parameter: parameter))
            session.scopeProvider.runPendingCallbacks()
            XCTAssertEqual(session.calls, ["variableScopeProvider", call])
        }
    }

    // With interpolation on, a parameter that refers only to the match and the line is evaluated
    // without the session's scope.
    func testInterpolatedParameterUsingOnlyTheMatch() throws {
        let (_, session) = try perform(try trigger(coprocessName, parameter: #"notify \(matches[1]) \(line)"#),
                                       useInterpolation: true)
        XCTAssertEqual(session.scopeProvider.scopeRequests, 0)
        session.scopeProvider.runPendingCallbacks()
        XCTAssertEqual(session.calls, ["variableScopeProvider", "launchCoprocess:notify disk 7:\(suppressionKey):shown"])
    }

    // With interpolation on, a parameter that needs the session's variables asks the scope
    // provider for a scope. When there is none the value cannot be made, so nothing is scheduled
    // and no coprocess is launched, though the action still returns YES.
    func testInterpolatedParameterWithNoScopeLaunchesNothing() throws {
        let (outcome, session) = try perform(try trigger(coprocessName, parameter: #"notify \(path)"#),
                                             useInterpolation: true)
        XCTAssertTrue(outcome.result)
        XCTAssertEqual(session.scopeProvider.scopeRequests, 1)
        XCTAssertEqual(session.scopeProvider.pendingCallbacks.count, 0)
        XCTAssertEqual(session.calls, ["variableScopeProvider"])
    }

    // MARK: - Through the regex path

    // Because the action returns YES, the trigger keeps matching along the line and launches a
    // coprocess for every match; tryString then reports that later triggers may still run.
    func testEveryMatchOnALineLaunches() throws {
        let trigger = try trigger(coprocessName)
        let session = TriggerTestSession()
        let stop = trigger.tryString(try XCTUnwrap(iTermStringLine(string: "error: one, error: two")),
                                     in: session,
                                     partialLine: false,
                                     lineNumber: 2,
                                     useInterpolation: false)
        XCTAssertFalse(stop)
        session.scopeProvider.runPendingCallbacks()
        XCTAssertEqual(session.calls.filter { $0.hasPrefix("launchCoprocess:") },
                       ["launchCoprocess:notify one:\(suppressionKey):shown",
                        "launchCoprocess:notify two:\(suppressionKey):shown"])
    }
}
