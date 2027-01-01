//
//  TmuxStateParserTests.swift
//  ModernTests
//
//  Tests of TmuxStateParser, which builds the list-panes format that asks
//  tmux for a pane's terminal state and parses tmux's answer into a
//  dictionary keyed by the kStateDict constants.
//

import XCTest
@testable import iTerm2SharedARC

final class TmuxStateParserTests: XCTestCase {
    private func parse(_ state: String?, pane: Int32, workAroundTabBug: Bool = false) -> NSMutableDictionary {
        return TmuxStateParser.sharedInstance().parsedState(from: state,
                                                            forPaneId: pane,
                                                            workAroundTabBug: workAroundTabBug)
    }

    private func numbers(_ values: [Int32]) -> [NSNumber] {
        return values.map { NSNumber(value: $0) }
    }

    // The format names every field once, as name=#{name}, separated by tabs, in
    // the order tmux is asked for them. pane_id comes first so that each answer
    // line can be matched to its pane.
    func testFormatListsEveryFieldInOrder() {
        let names = ["pane_id", "pane_width", "pane_height", "alternate_on", "alternate_saved_x",
                     "alternate_saved_y", "cursor_x", "cursor_y", "scroll_region_upper",
                     "scroll_region_lower", "pane_tabs", "cursor_flag", "insert_flag",
                     "keypad_cursor_flag", "keypad_flag", "wrap_flag", "mouse_standard_flag",
                     "mouse_button_flag", "mouse_any_flag", "mouse_utf8_flag", "mouse_sgr_flag",
                     "bracket_paste_flag", "pane_key_mode", "scroll-on-clear", "history_scrolled",
                     "alternate_saved_width", "alternate_saved_height"]
        let expected = names.map { "\($0)=#{\($0)}" }.joined(separator: "\t")
        XCTAssertEqual(TmuxStateParser.format(), expected)
    }

    // Every caller gets the same parser object, whose class is registered with
    // the Objective-C runtime under the name TmuxStateParser.
    func testSharedInstanceIsOneObjectOfTheNamedClass() {
        let first: TmuxStateParser = TmuxStateParser.sharedInstance()
        let second = TmuxStateParser.sharedInstance()
        XCTAssertTrue(first === second)
        XCTAssertEqual(NSStringFromClass(type(of: first)), "TmuxStateParser")
        XCTAssertTrue(NSClassFromString("TmuxStateParser") === TmuxStateParser.self)
    }

    // Each integer and flag field becomes an NSNumber holding the C int that
    // -[NSString intValue] gives, including its handling of leading spaces,
    // trailing junk, signs and values too large for an int.
    func testIntegerFieldsBecomeNumbers() {
        let fields = ["pane_id=%3", "alternate_on=1", "cursor_x=  15", "cursor_y=7abc",
                      "pane_width=-4", "pane_height=99999999999", "alternate_saved_x=x",
                      "alternate_saved_y=2", "alternate_saved_width=80", "alternate_saved_height=24",
                      "cursor_flag=1", "insert_flag=0", "keypad_cursor_flag=1", "keypad_flag=1",
                      "mouse_standard_flag=1", "mouse_button_flag=0", "mouse_any_flag=1",
                      "mouse_utf8_flag=0", "mouse_sgr_flag=1", "bracket_paste_flag=1",
                      "wrap_flag=1", "scroll_region_upper=0", "scroll_region_lower=23"]
        let dict = parse(fields.joined(separator: "\t"), pane: 3)
        let expected: [String: Int32] = [
            "alternate_on": 1, "cursor_x": 15, "cursor_y": 7, "pane_width": -4,
            "pane_height": Int32.max, "alternate_saved_x": 0, "alternate_saved_y": 2,
            "alternate_saved_width": 80, "alternate_saved_height": 24, "cursor_flag": 1,
            "insert_flag": 0, "keypad_cursor_flag": 1, "keypad_flag": 1, "mouse_standard_flag": 1,
            "mouse_button_flag": 0, "mouse_any_flag": 1, "mouse_utf8_flag": 0, "mouse_sgr_flag": 1,
            "bracket_paste_flag": 1, "wrap_flag": 1, "scroll_region_upper": 0, "scroll_region_lower": 23]
        for (key, value) in expected {
            XCTAssertEqual(dict[key] as? NSNumber, NSNumber(value: value), key)
        }
        XCTAssertEqual(dict["pane_id"] as? NSNumber, NSNumber(value: 3))
        XCTAssertEqual(dict.count, expected.count + 1)
    }

    // it_numberValue is reached here through key-value coding, by its
    // Objective-C name, so that a change to that name fails this test. The
    // receivers are made by Foundation, as the parser's substrings of tmux's
    // output are.
    func testNumberValueByName() {
        func number(_ string: String) -> NSNumber? {
            return NSMutableString(string: string).value(forKey: "it_numberValue") as? NSNumber
        }
        XCTAssertEqual(number("42"), NSNumber(value: Int32(42)))
        XCTAssertEqual(number("-7"), NSNumber(value: Int32(-7)))
        XCTAssertEqual(number("  15"), NSNumber(value: Int32(15)))
        XCTAssertEqual(number("3abc"), NSNumber(value: Int32(3)))
        XCTAssertEqual(number("abc"), NSNumber(value: Int32(0)))
        XCTAssertEqual(number(""), NSNumber(value: Int32(0)))
        XCTAssertEqual(number("99999999999"), NSNumber(value: Int32.max))
    }

    // A pane id is "%" followed by a number. Anything else is logged as bogus
    // and gives -1. Reached through key-value coding by its Objective-C name,
    // so that a change to that name fails this test.
    func testPaneIdNumberValueByName() {
        func paneId(_ string: String) -> NSNumber? {
            return NSMutableString(string: string).value(forKey: "it_paneIdNumberValue") as? NSNumber
        }
        XCTAssertEqual(paneId("%12"), NSNumber(value: Int32(12)))
        XCTAssertEqual(paneId("%0"), NSNumber(value: Int32(0)))
        XCTAssertEqual(paneId("%x"), NSNumber(value: Int32(0)))
        XCTAssertEqual(paneId("%"), NSNumber(value: Int32(-1)))
        XCTAssertEqual(paneId("12"), NSNumber(value: Int32(-1)))
        XCTAssertEqual(paneId(""), NSNumber(value: Int32(-1)))
        XCTAssertEqual(paneId("%\u{301}5"), NSNumber(value: Int32(0)))
    }

    // A list of integers separated by commas becomes an array of NSNumbers, one
    // per comma-separated piece, each converted as -[NSString intValue] does.
    // Reached through key-value coding by its Objective-C name, so that a
    // change to that name fails this test.
    func testIntListValueByName() {
        func list(_ string: String) -> [NSNumber]? {
            return NSMutableString(string: string).value(forKey: "it_intlistValue") as? [NSNumber]
        }
        XCTAssertEqual(list("0,8,16,24"), numbers([0, 8, 16, 24]))
        XCTAssertEqual(list(""), [NSNumber(value: Int32(0))])
        XCTAssertEqual(list("1,,x,-2"), numbers([1, 0, 0, -2]))
    }

    // pane_tabs is converted to an array of tab stop columns.
    func testTabStopsBecomeAnArrayOfNumbers() {
        let dict = parse("pane_id=%1\tpane_tabs=8,16,24", pane: 1)
        XCTAssertEqual(dict[kStateDictTabstops] as? [NSNumber],
                       numbers([8, 16, 24]))
    }

    // Fields that have no converter keep tmux's text: unknown names, the
    // fields that other code parses itself, and values that contain "=".
    func testFieldsWithoutAConverterStayText() {
        let state = ["pane_id=%5", "pane_key_mode=Ext 2", "scroll-on-clear=1", "history_scrolled=",
                     "future_field=a=b", "=orphan", "no_equals_sign"].joined(separator: "\t")
        let dict = parse(state, pane: 5)
        XCTAssertEqual(dict["pane_key_mode"] as? String, "Ext 2")
        XCTAssertEqual(dict["scroll-on-clear"] as? String, "1")
        XCTAssertEqual(dict["history_scrolled"] as? String, "")
        XCTAssertEqual(dict["future_field"] as? String, "a=b")
        XCTAssertNil(dict[""])
        XCTAssertNil(dict["no_equals_sign"])
        XCTAssertEqual(dict.count, 5)
    }

    // A field whose "=" carries a combining mark is not split there, because
    // the search for "=" compares composed character sequences.
    func testEqualsSignWithCombiningMarkIsNotASeparator() {
        let dict = parse("pane_id=%6\tkey=\u{338}value\tother=1", pane: 6)
        XCTAssertEqual(dict["other"] as? String, "1")
        XCTAssertNil(dict["key"])
    }

    // Older tmux versions send the tab separators as the two characters "\t".
    // Those are split only when the caller asks for the workaround, and only
    // when the line has no real tab.
    func testTabBugWorkaround() {
        let state = "pane_id=%1\\tcursor_x=5\\twrap_flag=1"
        let fixed = parse(state, pane: 1, workAroundTabBug: true)
        XCTAssertEqual(fixed[kStateDictCursorX] as? NSNumber, NSNumber(value: Int32(5)))
        XCTAssertEqual(fixed[kStateDictWrapMode] as? NSNumber, NSNumber(value: Int32(1)))

        let unfixed = parse(state, pane: 1, workAroundTabBug: false)
        XCTAssertNil(unfixed[kStateDictCursorX])
        XCTAssertEqual(unfixed.count, 1)

        let mixed = parse("pane_id=%1\tcursor_x=5\\twrap_flag=1", pane: 1, workAroundTabBug: true)
        XCTAssertEqual(mixed[kStateDictCursorX] as? NSNumber, NSNumber(value: Int32(5)))
        XCTAssertNil(mixed[kStateDictWrapMode])
    }

    // With one line per pane, the line whose pane_id matches is returned.
    func testTheRequestedPaneIsSelected() {
        let state = "pane_id=%1\tcursor_x=10\npane_id=%2\tcursor_x=20\npane_id=%2\tcursor_x=30"
        XCTAssertEqual(parse(state, pane: 1)[kStateDictCursorX] as? NSNumber,
                       NSNumber(value: Int32(10)))
        XCTAssertEqual(parse(state, pane: 2)[kStateDictCursorX] as? NSNumber,
                       NSNumber(value: Int32(20)))
    }

    // When no line matches, or there is no text at all, the result is a new,
    // empty, mutable dictionary.
    func testNoMatchingPaneGivesAnEmptyMutableDictionary() {
        let state = "pane_id=%1\tcursor_x=10\ncursor_x=20\npane_id=bogus\tcursor_x=30"
        let missing = parse(state, pane: 9)
        XCTAssertEqual(missing.count, 0)
        missing["added"] = 1
        XCTAssertEqual(missing.count, 1)

        let none = parse(nil, pane: 1)
        XCTAssertEqual(none.count, 0)
        XCTAssertFalse(none === parse(nil, pane: 1))
        XCTAssertEqual(parse("", pane: 1).count, 0)
    }
}
