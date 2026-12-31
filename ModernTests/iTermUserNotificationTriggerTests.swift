//
//  iTermUserNotificationTriggerTests.swift
//  ModernTests
//
//  Characterization tests for iTermUserNotificationTrigger, the “Post Notification…” trigger,
//  and GrowlTrigger, the older name of the same trigger that profiles saved by earlier versions
//  still use. Profiles store a trigger by its class name, so both runtime names are stored
//  state. When the trigger fires, it fills in its parameter's backreferences to make the
//  message and then, from a callback it schedules on the session's callback scheduler, asks the
//  session to post a notification with that message under the trigger's own rate limit. The
//  session here is a stand-in that records what it is asked, so no notification is posted.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermUserNotificationTriggerTests: XCTestCase {
    private let triggerName = "iTermUserNotificationTrigger"
    private let legacyTriggerName = "GrowlTrigger"
    private let rateLimitSettingKey = "UserNotificationTriggerRateLimit"

    private func trigger(name: String = "iTermUserNotificationTrigger",
                         regex: String = "see (\\w+)",
                         parameter: Any? = "Saw \\1") throws -> Trigger {
        let trigger = try TriggerTestSupport.trigger(action: name, parameter: parameter)
        trigger.regex = regex
        return trigger
    }

    /// Performs the action on a plain line whose only match is the whole line. When
    /// `runCallbacks` is true it also runs the callbacks the action scheduled.
    private func perform(_ trigger: Trigger,
                         session: TriggerTestSession,
                         line: String = "go",
                         runCallbacks: Bool = true) throws -> (result: Bool, stop: Bool) {
        let outcome = TriggerTestSupport.perform(trigger,
                                                 strings: [line],
                                                 ranges: [NSRange(location: 0, length: line.utf16.count)],
                                                 stringLine: try XCTUnwrap(iTermStringLine(string: line)),
                                                 session: session,
                                                 absoluteLine: 4)
        if runCallbacks {
            session.scopeProvider.runPendingCallbacks()
        }
        return outcome
    }

    /// The session's calls after performing a trigger with the parameter on the line "go" and
    /// running the callbacks it scheduled.
    private func callsAfterPerforming(parameter: Any?) throws -> [String] {
        let session = TriggerTestSession()
        _ = try perform(try trigger(regex: "go", parameter: parameter), session: session)
        return session.calls
    }

    // MARK: - The runtime contract

    // Profiles store a trigger's class by name, so the class must be found under that name, must
    // be a direct subclass of Trigger, and must have its own methods for the selectors the
    // settings UI and the trigger engine send.
    func testRuntimeContract() throws {
        let cls = try TriggerTestSupport.triggerClass(named: triggerName)
        XCTAssertTrue(class_getSuperclass(cls) === Trigger.self)
        for selector in ["title", "synonyms"] {
            XCTAssertTrue(TriggerTestSupport.overridesClassMethod(cls, selector), selector)
        }
        for selector in ["description", "takesParameter", "allowedMatchTypes",
                         "triggerOptionalParameterPlaceholderWithInterpolation:",
                         "performActionWithCapturedStrings:capturedRanges:inSession:onString:atAbsoluteLineNumber:useInterpolation:stop:",
                         "rateLimit", "postNotificationWithText:inSession:"] {
            XCTAssertTrue(TriggerTestSupport.overridesInstanceMethod(cls, selector), selector)
        }
        for selector in ["isIdempotent", "detectsPrompt", "paramIsPopupButton",
                         "triggerOptionalDefaultParameterValueWithInterpolation:"] {
            XCTAssertFalse(TriggerTestSupport.overridesInstanceMethod(cls, selector), selector)
        }
        XCTAssertTrue(type(of: try trigger()) == cls)
    }

    // A trigger saved under the old name GrowlTrigger is found by that name and is a direct
    // subclass of iTermUserNotificationTrigger that overrides none of its methods, so it
    // behaves exactly like the newer class. The runtime returns the superclass's method for a
    // selector a class does not implement itself.
    func testLegacyClassRuntimeContract() throws {
        let legacy = try TriggerTestSupport.triggerClass(named: legacyTriggerName)
        let current = try TriggerTestSupport.triggerClass(named: triggerName)
        XCTAssertTrue(class_getSuperclass(legacy) === current)
        for selector in ["title", "synonyms"] {
            XCTAssertTrue(class_getClassMethod(legacy, NSSelectorFromString(selector)) == class_getClassMethod(current, NSSelectorFromString(selector)), selector)
        }
        for selector in ["description", "takesParameter", "allowedMatchTypes",
                         "triggerOptionalParameterPlaceholderWithInterpolation:",
                         "performActionWithCapturedStrings:capturedRanges:inSession:onString:atAbsoluteLineNumber:useInterpolation:stop:",
                         "rateLimit", "postNotificationWithText:inSession:"] {
            XCTAssertTrue(class_getInstanceMethod(legacy, NSSelectorFromString(selector)) == class_getInstanceMethod(current, NSSelectorFromString(selector)), selector)
        }
        XCTAssertTrue(type(of: try trigger(name: legacyTriggerName)) == legacy)
    }

    // A trigger dictionary as a profile stores it loads as this class and is written back the same.
    func testStoredDictionaryRoundTrip() throws {
        try TriggerTestSupport.assertStoredDictionaryRoundTrip(action: triggerName, parameter: "Saw \\1")
    }

    // A trigger dictionary saved under the old name loads as GrowlTrigger and is written back
    // under that name, so saving a profile does not rename its triggers.
    func testLegacyStoredDictionaryRoundTrip() throws {
        try TriggerTestSupport.assertStoredDictionaryRoundTrip(action: legacyTriggerName, parameter: "Saw \\1")
    }

    // The settings UI lists only iTermUserNotificationTrigger, and finds a trigger saved under
    // the old name through this synonym.
    func testSynonyms() throws {
        let cls = try TriggerTestSupport.triggerClass(named: triggerName)
        XCTAssertEqual(cls.synonyms(), ["GrowlTrigger"])
        let legacy = try TriggerTestSupport.triggerClass(named: legacyTriggerName)
        XCTAssertEqual(legacy.synonyms(), ["GrowlTrigger"])
    }

    // The settings UI offers iTermUserNotificationTrigger, never GrowlTrigger, and finds the row
    // for a stored action the way -[TriggerController indexOfAction:] does: the first class
    // whose name is the action or whose synonyms contain it. Both names find the same row.
    func testSettingsListFindsBothNames() throws {
        let classes: [AnyClass] = try XCTUnwrap(TriggerController.triggerClasses(forTerminal: true))
        let names = classes.map { NSStringFromClass($0) }
        XCTAssertEqual(names.filter { $0 == triggerName }.count, 1)
        XCTAssertFalse(names.contains(legacyTriggerName))
        func row(for action: String) -> Int? {
            return classes.firstIndex { cls in
                NSStringFromClass(cls) == action || ((cls as? Trigger.Type)?.synonyms()?.contains(action) ?? false)
            }
        }
        let expected = try XCTUnwrap(names.firstIndex(of: triggerName))
        XCTAssertEqual(row(for: triggerName), expected)
        XCTAssertEqual(row(for: legacyTriggerName), expected)
    }

    // MARK: - What the settings UI shows

    func testTitle() throws {
        let expected = TriggerTestSupport.localized("Trigger.UserNotification.Title", "Post Notification…")
        let cls = try TriggerTestSupport.triggerClass(named: triggerName)
        let title: String = cls.title
        XCTAssertEqual(title, expected)
        let legacy = try TriggerTestSupport.triggerClass(named: legacyTriggerName)
        let legacyTitle: String = legacy.title
        XCTAssertEqual(legacyTitle, expected)
    }

    // The description shows the parameter as it is stored: a string, the text of a number, or
    // "(null)" when there is none.
    func testDescription() throws {
        XCTAssertEqual(try trigger(parameter: "Saw \\1").description, "Post Notification “Saw \\1”")
        XCTAssertEqual(try trigger(parameter: NSNumber(value: 42)).description, "Post Notification “42”")
        XCTAssertEqual(try trigger(parameter: nil).description, "Post Notification “(null)”")
        XCTAssertEqual(try trigger(name: legacyTriggerName, parameter: "Old").description, "Post Notification “Old”")
    }

    func testTakesParameter() throws {
        XCTAssertTrue(try trigger().takesParameter())
    }

    // The placeholder of the parameter field is the same with or without interpolation.
    func testPlaceholder() throws {
        let expected = TriggerTestSupport.localized("Trigger.UserNotification.Placeholder", "Enter Message")
        let trigger = try trigger()
        XCTAssertEqual(trigger.triggerOptionalParameterPlaceholder(withInterpolation: false), expected)
        XCTAssertEqual(trigger.triggerOptionalParameterPlaceholder(withInterpolation: true), expected)
    }

    // Posting the same message twice posts two notifications, so the trigger is not idempotent.
    func testIsNotIdempotent() throws {
        XCTAssertFalse(try trigger().isIdempotent)
    }

    // The trigger can fire on a regular expression match and on every kind of event.
    func testAllowedMatchTypes() throws {
        XCTAssertEqual(try trigger().allowedMatchTypes,
                       TriggerTestSupport.regexMatchType.union(TriggerTestSupport.allEventMatchTypes))
    }

    // MARK: - Performing the action

    // The message is the parameter with its backreferences filled in from the captures. It is
    // posted only from the callback the trigger schedules, not at once. The action returns YES,
    // leaves the stop flag alone and asks for no variable scope when interpolation is off.
    func testPerformPostsFromScheduledCallback() throws {
        let trigger = try trigger()
        let session = TriggerTestSession()
        let outcome = TriggerTestSupport.perform(trigger,
                                                 strings: ["see disk", "disk"],
                                                 ranges: [NSRange(location: 0, length: 8), NSRange(location: 4, length: 4)],
                                                 stringLine: try XCTUnwrap(iTermStringLine(string: "see disk")),
                                                 session: session,
                                                 absoluteLine: 5)
        XCTAssertTrue(outcome.result)
        XCTAssertFalse(outcome.stop)
        XCTAssertEqual(session.calls, ["variableScopeProvider"])
        XCTAssertEqual(session.scopeProvider.pendingCallbacks.count, 1)
        XCTAssertEqual(session.scopeProvider.scopeRequests, 0)

        session.scopeProvider.runPendingCallbacks()
        XCTAssertEqual(session.calls, ["variableScopeProvider", "postUserNotification:Saw disk"])
        XCTAssertTrue(session.triggers.allSatisfy { $0 === trigger })
    }

    // An empty or missing parameter still posts a notification, with an empty message.
    func testEmptyMessageIsPosted() throws {
        XCTAssertEqual(try callsAfterPerforming(parameter: ""), ["variableScopeProvider", "postUserNotification:"])
        XCTAssertEqual(try callsAfterPerforming(parameter: nil), ["variableScopeProvider", "postUserNotification:"])
    }

    // A number given as the parameter by a hand-written trigger is used as its text.
    func testNumericParameter() throws {
        XCTAssertEqual(try callsAfterPerforming(parameter: NSNumber(value: 42)),
                       ["variableScopeProvider", "postUserNotification:42"])
    }

    // A trigger saved under the old name posts the same way.
    func testLegacyClassPosts() throws {
        let session = TriggerTestSession()
        _ = try perform(try trigger(name: legacyTriggerName, regex: "go", parameter: "Old \\0"), session: session)
        XCTAssertEqual(session.calls, ["variableScopeProvider", "postUserNotification:Old go"])
    }

    // With interpolation on, a parameter that refers only to the match and the line is evaluated
    // without the session's scope.
    func testInterpolatedParameterUsingOnlyTheMatch() throws {
        let session = TriggerTestSession()
        _ = TriggerTestSupport.perform(try trigger(parameter: #"Saw \(matches[1]) on \(line)"#),
                                       strings: ["see disk", "disk"],
                                       ranges: [NSRange(location: 0, length: 8), NSRange(location: 4, length: 4)],
                                       stringLine: try XCTUnwrap(iTermStringLine(string: "see disk")),
                                       session: session,
                                       absoluteLine: 7,
                                       useInterpolation: true)
        XCTAssertEqual(session.scopeProvider.scopeRequests, 0)
        session.scopeProvider.runPendingCallbacks()
        XCTAssertEqual(session.calls, ["variableScopeProvider", "postUserNotification:Saw disk on 7"])
    }

    // With interpolation on, a parameter that needs the session's variables asks the scope
    // provider for a scope. When there is none the message cannot be made, so nothing is
    // scheduled and nothing is posted.
    func testInterpolatedParameterWithNoScopePostsNothing() throws {
        let session = TriggerTestSession()
        let outcome = TriggerTestSupport.perform(try trigger(parameter: #"In \(path)"#),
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

    // MARK: - The rate limit

    // Each notification is posted under a rate limit that belongs to the trigger. It is made when
    // the trigger first posts, named "UserNotificationTrigger", with the interval of the
    // advanced setting at that moment, and in suppression mode, so a notification that comes
    // too soon after the last one is dropped rather than delayed. Later posts reuse it, even
    // after the setting changes.
    func testRateLimitIsMadeOnFirstPostAndReused() throws {
        let trigger = try trigger(regex: "go", parameter: "message")
        let session = TriggerTestSession()
        try withAdvancedSetting(rateLimitSettingKey, 2.5) {
            _ = try perform(trigger, session: session, runCallbacks: false)
            XCTAssertTrue(session.userNotificationRateLimits.isEmpty)
            session.scopeProvider.runPendingCallbacks()
        }
        let rateLimit = try XCTUnwrap(session.userNotificationRateLimits.first)
        XCTAssertEqual(session.userNotificationRateLimits.count, 1)
        XCTAssertEqual(rateLimit.name, "UserNotificationTrigger")
        XCTAssertEqual(rateLimit.minimumInterval, 2.5)
        XCTAssertTrue(rateLimit.suppressionMode)

        try withAdvancedSetting(rateLimitSettingKey, 7.0) {
            _ = try perform(trigger, session: session)
        }
        XCTAssertEqual(session.userNotificationRateLimits.count, 2)
        XCTAssertTrue(session.userNotificationRateLimits[1] === rateLimit)
        XCTAssertEqual(rateLimit.minimumInterval, 2.5)
    }

    // Each trigger has its own rate limit, so one trigger's notification does not suppress
    // another's.
    func testEachTriggerHasItsOwnRateLimit() throws {
        let session = TriggerTestSession()
        _ = try perform(try trigger(regex: "go", parameter: "first"), session: session)
        _ = try perform(try trigger(regex: "go", parameter: "second"), session: session)
        XCTAssertEqual(session.calls, ["variableScopeProvider", "postUserNotification:first",
                                       "variableScopeProvider", "postUserNotification:second"])
        XCTAssertEqual(session.userNotificationRateLimits.count, 2)
        XCTAssertFalse(session.userNotificationRateLimits[0] === session.userNotificationRateLimits[1])
    }

    // MARK: - Through the regex path

    // Because the action returns YES, the trigger keeps matching along the line and posts for
    // every match; tryString then reports that later triggers may still run.
    func testEveryMatchOnALinePosts() throws {
        let trigger = try trigger()
        let session = TriggerTestSession()
        let stop = trigger.tryString(try XCTUnwrap(iTermStringLine(string: "see one, see two")),
                                     in: session,
                                     partialLine: false,
                                     lineNumber: 2,
                                     useInterpolation: false)
        XCTAssertFalse(stop)
        session.scopeProvider.runPendingCallbacks()
        XCTAssertEqual(session.calls.filter { $0.hasPrefix("postUserNotification:") },
                       ["postUserNotification:Saw one", "postUserNotification:Saw two"])
    }
}
