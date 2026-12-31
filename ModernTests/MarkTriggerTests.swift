//
//  MarkTriggerTests.swift
//  ModernTests
//
//  Characterization tests for MarkTrigger, the “Set Mark” trigger. Profiles store a trigger by
//  its class name, so the runtime name "MarkTrigger" is stored state. The trigger's parameter is
//  chosen from a popup whose tags are 0 (keep scrolling) and 1 (stop scrolling); when the
//  trigger fires it asks the session to mark the cursor's line and says whether to stop
//  scrolling. The session here is a stand-in that records what it is asked.
//

import XCTest
@testable import iTerm2SharedARC

final class MarkTriggerTests: XCTestCase {
    private let triggerName = "MarkTrigger"

    private func trigger(parameter: Any? = NSNumber(value: 0)) throws -> Trigger {
        return try TriggerTestSupport.trigger(action: triggerName, parameter: parameter)
    }

    private let keepScrolling = "Set Mark and continue scrolling"
    private let stopScrolling = "Set Mark and stop scrolling"

    // MARK: - The runtime contract

    // Profiles store a trigger's class by name, so the class must be found under that name, must
    // be a direct subclass of Trigger, and must have its own methods for the selectors the
    // settings UI and the trigger engine send.
    func testRuntimeContract() throws {
        let cls = try TriggerTestSupport.triggerClass(named: triggerName)
        XCTAssertTrue(class_getSuperclass(cls) === Trigger.self)
        XCTAssertTrue(TriggerTestSupport.overridesClassMethod(cls, "title"))
        for selector in ["description", "takesParameter", "paramIsPopupButton", "isIdempotent",
                         "allowedMatchTypes", "indexForObject:", "objectAtIndex:",
                         "menuItemsForPoupupButton", "defaultIndex", "paramAttributedString",
                         "triggerOptionalParameterPlaceholderWithInterpolation:",
                         "performActionWithCapturedStrings:capturedRanges:inSession:onString:atAbsoluteLineNumber:useInterpolation:stop:"] {
            XCTAssertTrue(TriggerTestSupport.overridesInstanceMethod(cls, selector), selector)
        }
        for selector in ["detectsPrompt", "triggerOptionalDefaultParameterValueWithInterpolation:",
                         "groupedMenuItemsForPopupButton", "defaultPopupParameterObject"] {
            XCTAssertFalse(TriggerTestSupport.overridesInstanceMethod(cls, selector), selector)
        }
        XCTAssertTrue(type(of: try trigger()) == cls)
    }

    // A trigger dictionary in the form a profile stores loads as this class and is written back
    // unchanged. The settings UI stores the popup's tag as a number; a hand-written trigger may give
    // it as a string.
    func testStoredDictionaryRoundTrip() throws {
        try TriggerTestSupport.assertStoredDictionaryRoundTrip(action: triggerName, parameter: "1")

        let stored: [String: Any] = ["action": triggerName,
                                     "regex": "^done",
                                     "parameter": NSNumber(value: 1)]
        let trigger = try XCTUnwrap(Trigger(fromUntrustedDict: stored))
        XCTAssertEqual(NSStringFromClass(type(of: trigger)), triggerName)
        XCTAssertEqual(trigger.dictionaryValue()["action"] as? String, triggerName)
        XCTAssertEqual(trigger.dictionaryValue()["parameter"] as? NSNumber, NSNumber(value: 1))
    }

    // MARK: - What the settings UI shows

    func testTitle() throws {
        let cls = try TriggerTestSupport.triggerClass(named: triggerName)
        let title: String = cls.title
        XCTAssertEqual(title, TriggerTestSupport.localized("Trigger.Mark.Title", "Set Mark"))
    }

    // The description says whether the trigger stops scrolling, which it does only when the
    // parameter's -intValue is 1.
    func testDescription() throws {
        XCTAssertEqual(try trigger(parameter: NSNumber(value: 1)).description, stopScrolling)
        XCTAssertEqual(try trigger(parameter: NSNumber(value: 0)).description, keepScrolling)
        XCTAssertEqual(try trigger(parameter: nil).description, keepScrolling)
        XCTAssertEqual(try trigger(parameter: NSNumber(value: 2)).description, keepScrolling)
        XCTAssertEqual(try trigger(parameter: "1").description, stopScrolling)
        XCTAssertEqual(try trigger(parameter: "0").description, keepScrolling)
    }

    // -intValue of a number keeps its low 32 bits and drops a fraction; -intValue of a string
    // reads a leading integer after any spaces, gives 0 for anything else, and saturates a
    // value too large for an int.
    func testStopScrollingFollowsIntValueOfTheParameter() throws {
        let stops: [Any] = [NSNumber(value: (Int64(1) << 32) + 1),
                            NSNumber(value: 1.9),
                            NSNumber(value: true),
                            " 1", "+1", "1 and more", "01"]
        for parameter in stops {
            XCTAssertEqual(try trigger(parameter: parameter).description, stopScrolling, "\(parameter)")
        }
        let keeps: [Any] = [NSNumber(value: Int64(1) << 32),
                            NSNumber(value: -1),
                            NSNumber(value: 0.9),
                            "4294967297", "x1", "", "one"]
        for parameter in keeps {
            XCTAssertEqual(try trigger(parameter: parameter).description, keepScrolling, "\(parameter)")
        }
    }

    func testTakesParameter() throws {
        XCTAssertTrue(try trigger().takesParameter())
    }

    func testParamIsPopupButton() throws {
        XCTAssertTrue(try trigger().paramIsPopupButton())
    }

    // Marking the same line again changes nothing, so the trigger may run again on a line it has
    // already matched.
    func testIsIdempotent() throws {
        XCTAssertTrue(try trigger().isIdempotent)
    }

    // The popup needs no placeholder text, with or without interpolation.
    func testPlaceholderIsEmpty() throws {
        let trigger = try trigger()
        XCTAssertEqual(trigger.triggerOptionalParameterPlaceholder(withInterpolation: false), "")
        XCTAssertEqual(trigger.triggerOptionalParameterPlaceholder(withInterpolation: true), "")
    }

    // The trigger may match a regular expression or any event.
    func testAllowedMatchTypes() throws {
        XCTAssertEqual(try trigger().allowedMatchTypes,
                       TriggerTestSupport.regexMatchType.union(TriggerTestSupport.allEventMatchTypes))
    }

    // The popup offers two items, tagged 0 and 1.
    func testMenuItems() throws {
        let items = try XCTUnwrap(try trigger().menuItemsForPoupupButton())
        XCTAssertEqual(items as NSDictionary,
                       [NSNumber(value: 0): TriggerTestSupport.localized("Trigger.Mark.Param.KeepScrolling", "Keep Scrolling"),
                        NSNumber(value: 1): TriggerTestSupport.localized("Trigger.Mark.Param.StopScrolling", "Stop Scrolling")] as NSDictionary)
    }

    // The popup lists its items sorted by title, so “Keep Scrolling” (tag 0) comes before “Stop
    // Scrolling” (tag 1). An object that is equal to no tag, including the tag's text as a string,
    // has no index.
    func testIndexForObject() throws {
        let trigger = try trigger()
        XCTAssertEqual(trigger.index(for: NSNumber(value: 0)), 0)
        XCTAssertEqual(trigger.index(for: NSNumber(value: 1)), 1)
        XCTAssertEqual(trigger.index(for: NSNumber(value: 1.0)), 1)
        XCTAssertEqual(trigger.index(for: NSNumber(value: 2)), -1)
        XCTAssertEqual(trigger.index(for: "1"), -1)
    }

    // The object at each popup index is its tag; an index outside the popup has none.
    func testObjectAtIndex() throws {
        let trigger = try trigger()
        XCTAssertEqual(trigger.object(at: 0) as? NSNumber, NSNumber(value: 0))
        XCTAssertEqual(trigger.object(at: 1) as? NSNumber, NSNumber(value: 1))
        XCTAssertNil(trigger.object(at: 2))
        XCTAssertNil(trigger.object(at: -1))
    }

    // With no parameter the popup selects the item that keeps scrolling.
    func testDefaultIndex() throws {
        XCTAssertEqual(try trigger(parameter: nil).defaultIndex(), 0)
    }

    // The trigger list shows “and stop scrolling” after the action name when the trigger stops
    // scrolling, and an empty string otherwise, in the list's regular attributes.
    func testParamAttributedString() throws {
        let stopping = try trigger(parameter: NSNumber(value: 1))
        let expected = NSAttributedString(string: TriggerTestSupport.localized("Trigger.Mark.ParamStopScrolling", "and stop scrolling"),
                                          attributes: stopping.regularAttributes())
        XCTAssertEqual(try XCTUnwrap(stopping.paramAttributedString()), expected)

        for parameter in [NSNumber(value: 0), nil] as [Any?] {
            let shown = try XCTUnwrap(try trigger(parameter: parameter).paramAttributedString())
            XCTAssertEqual(shown.string, "")
        }
    }

    // MARK: - Performing the action

    // The action asks the session to mark the cursor's line, stopping scrolling only when the
    // parameter says so. It returns YES and leaves the stop flag alone.
    func testPerformSavesCursorLine() throws {
        for (parameter, expected) in [(NSNumber(value: 1), true), (NSNumber(value: 0), false), (nil, false)] as [(Any?, Bool)] {
            let trigger = try trigger(parameter: parameter)
            let session = TriggerTestSession()
            let outcome = TriggerTestSupport.perform(trigger,
                                                     strings: ["done"],
                                                     ranges: [NSRange(location: 0, length: 4)],
                                                     stringLine: try XCTUnwrap(iTermStringLine(string: "done")),
                                                     session: session)
            XCTAssertTrue(outcome.result)
            XCTAssertFalse(outcome.stop)
            XCTAssertEqual(session.calls, ["saveCursorLine"])
            XCTAssertEqual(session.saveCursorLineStopScrollingFlags, [expected])
            XCTAssertTrue(session.triggers.allSatisfy { $0 === trigger })
        }
    }

    // MARK: - Through the regex path

    // Because the action returns YES, the trigger keeps matching along the line and marks once
    // for every match; tryString then reports that later triggers may still run.
    func testEveryMatchOnALineSavesTheCursorLine() throws {
        let trigger = try trigger(parameter: NSNumber(value: 1))
        trigger.regex = "done"
        let session = TriggerTestSession()
        let stop = trigger.tryString(try XCTUnwrap(iTermStringLine(string: "done, done")),
                                     in: session,
                                     partialLine: false,
                                     lineNumber: 2,
                                     useInterpolation: false)
        XCTAssertFalse(stop)
        XCTAssertEqual(session.calls, ["saveCursorLine", "saveCursorLine"])
        XCTAssertEqual(session.saveCursorLineStopScrollingFlags, [true, true])
    }
}
