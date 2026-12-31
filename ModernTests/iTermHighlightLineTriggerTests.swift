//
//  iTermHighlightLineTriggerTests.swift
//  ModernTests
//
//  Characterization tests for iTermHighlightLineTrigger, the “Highlight Line…” trigger. Profiles
//  store a trigger by its class name, so the runtime name "iTermHighlightLineTrigger" is stored
//  state. The trigger's parameter is a string of the form "{text,background}" whose two parts
//  are colors written as hex strings (or, in triggers saved by old versions, as base64-encoded
//  archived colors), either part empty for no color. When the trigger fires it asks the session
//  to highlight the matched line in those colors. The session here is a stand-in that records
//  what it is asked.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermHighlightLineTriggerTests: XCTestCase {
    private let triggerName = "iTermHighlightLineTrigger"

    private let p3Blue = "p3#00000000ffff"

    /// The color the trigger's getters make of a six-digit hex string such as "#ff0000": the
    /// sRGB color converted to the app's default color space, as +[NSColor colorWithString:]
    /// makes it.
    private func read(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> NSColor {
        return NSColor(srgbRed: red, green: green, blue: blue, alpha: 1).it_colorInDefaultColorSpace()
    }

    /// What the getters' colors for "#ff0000", "#00ff00" and "#ffffff" give when written back in
    /// their own color space.
    private var readRed: String { read(1, 0, 0).hexStringPreservingColorSpace() }
    private var readGreen: String { read(0, 1, 0).hexStringPreservingColorSpace() }
    private var readWhite: String { read(1, 1, 1).hexStringPreservingColorSpace() }

    private func trigger(parameter: Any? = "{#ff0000,#00ff00}") throws -> Trigger {
        return try TriggerTestSupport.trigger(action: triggerName, parameter: parameter)
    }

    /// The color as a hex string in its own color space, which is how the trigger writes colors
    /// into its parameter.
    private func hex(_ color: NSColor?) -> String? {
        return color?.hexStringPreservingColorSpace()
    }

    /// A color archived and base64-encoded the way old versions stored a trigger's colors.
    private func archived(_ color: NSColor) -> String {
        return color.stringValue
    }

    // MARK: - The runtime contract

    // Profiles store a trigger's class by name, so the class must be found under that name, must
    // be a direct subclass of Trigger, must adopt iTermColorSettable (the settings UI's color
    // wells check for it), and must have its own methods for the selectors the settings UI and
    // the trigger engine send.
    func testRuntimeContract() throws {
        let cls = try TriggerTestSupport.triggerClass(named: triggerName)
        XCTAssertTrue(class_getSuperclass(cls) === Trigger.self)
        XCTAssertTrue(class_conformsToProtocol(cls, iTermColorSettable.self))
        XCTAssertTrue(TriggerTestSupport.overridesClassMethod(cls, "title"))
        for selector in ["description", "takesParameter", "paramIsPopupButton", "paramIsTwoColorWells",
                         "instantTriggerCanFireMultipleTimesPerLine", "isIdempotent", "allowedMatchTypes",
                         "textColor", "setTextColor:", "backgroundColor", "setBackgroundColor:",
                         "textColorInParam:", "backgroundColorInParam:", "paramAttributedString",
                         "triggerOptionalParameterPlaceholderWithInterpolation:", "sanitize",
                         "performActionWithCapturedStrings:capturedRanges:inSession:onString:atAbsoluteLineNumber:useInterpolation:stop:"] {
            XCTAssertTrue(TriggerTestSupport.overridesInstanceMethod(cls, selector), selector)
        }
        for selector in ["detectsPrompt", "triggerOptionalDefaultParameterValueWithInterpolation:",
                         "menuItemsForPoupupButton", "paramIsTwoStrings", "paramIsComboBoxAndTwoColorWells"] {
            XCTAssertFalse(TriggerTestSupport.overridesInstanceMethod(cls, selector), selector)
        }
        XCTAssertTrue(type(of: try trigger()) == cls)
    }

    // A trigger dictionary as a profile stores it loads as this class and is written back the same.
    func testStoredDictionaryRoundTrip() throws {
        try TriggerTestSupport.assertStoredDictionaryRoundTrip(action: triggerName, parameter: "{#ff0000,p3#00000000ffff}")
    }

    // The settings window lists the trigger among the terminal's actions, found by its class,
    // and not among the browser's. The list is sorted by title, so only membership is checked.
    func testSettingsListNamesTheClass() throws {
        let terminal = try XCTUnwrap(TriggerController.triggerClasses(forTerminal: true)).map { NSStringFromClass($0) }
        XCTAssertEqual(terminal.filter { $0 == triggerName }.count, 1)
        let browser = try XCTUnwrap(TriggerController.triggerClasses(forTerminal: false)).map { NSStringFromClass($0) }
        XCTAssertFalse(browser.contains(triggerName))
    }

    // The Add Trigger sheet gives its Highlight Line prototype the sheet's default text and
    // background colors, so choosing “Highlight Line…” there starts with those colors. The
    // sheet made without arguments uses Display P3 white with no alpha on Display P3 red.
    func testAddTriggerSheetGivesHighlightLineTheDefaultColors() throws {
        // The sheet's -init, inherited from NSViewController, calls its -initWithNibName:bundle:,
        // which supplies the default colors.
        let cls = try XCTUnwrap(NSClassFromString("iTermAddTriggerViewController") as? NSObject.Type)
        let controller = try XCTUnwrap(cls.init() as? NSViewController)
        _ = controller.view
        let popup = try XCTUnwrap(controller.value(forKey: "actionButton") as? NSPopUpButton)
        let title = TriggerTestSupport.localized("HighlightLineTrigger.Title", "Highlight Line…")
        let index = try XCTUnwrap(popup.itemArray.firstIndex { $0.title == title })
        popup.selectItem(at: index)
        controller.perform(NSSelectorFromString("selectionDidChange:"), with: popup)

        XCTAssertEqual(controller.value(forKey: "action") as? String, triggerName)
        let expectedText = try XCTUnwrap(hex(NSColor(displayP3Red: 1, green: 1, blue: 1, alpha: 0)))
        let expectedBackground = try XCTUnwrap(hex(NSColor(displayP3Red: 1, green: 0, blue: 0, alpha: 1)))
        XCTAssertEqual(expectedText, "p3#ffffffffffff")
        XCTAssertEqual(controller.value(forKey: "parameter") as? String, "{\(expectedText),\(expectedBackground)}")
    }

    // MARK: - What the settings UI shows

    func testTitle() throws {
        let cls = try TriggerTestSupport.triggerClass(named: triggerName)
        let title: String = cls.title
        XCTAssertEqual(title, TriggerTestSupport.localized("HighlightLineTrigger.Title", "Highlight Line…"))
    }

    // The description names the text color and then the background color, each as the color's
    // human-readable description, or “(no color)” for a missing one.
    func testDescription() throws {
        let format = TriggerTestSupport.localized("HighlightLineTrigger.Description", "Highlight Line with %1$@ over %2$@")
        let noColor = TriggerTestSupport.localized("HighlightTrigger.NoColor", "(no color)")
        let redText = read(1, 0, 0).humanReadableDescription()
        let greenText = read(0, 1, 0).humanReadableDescription()
        XCTAssertNotEqual(redText, greenText)
        XCTAssertEqual(try trigger(parameter: "{#ff0000,#00ff00}").description,
                       String(format: format, redText, greenText))
        XCTAssertEqual(try trigger(parameter: "{,#00ff00}").description,
                       String(format: format, noColor, greenText))
        XCTAssertEqual(try trigger(parameter: "{#ff0000,}").description,
                       String(format: format, redText, noColor))
        XCTAssertEqual(try trigger(parameter: "nonsense").description,
                       String(format: format, noColor, noColor))
    }

    // The color wells need no placeholder text, with or without interpolation.
    func testPlaceholderIsEmpty() throws {
        let trigger = try trigger()
        XCTAssertEqual(trigger.triggerOptionalParameterPlaceholder(withInterpolation: false), "")
        XCTAssertEqual(trigger.triggerOptionalParameterPlaceholder(withInterpolation: true), "")
    }

    func testTakesParameter() throws {
        XCTAssertTrue(try trigger().takesParameter())
    }

    func testParamIsPopupButton() throws {
        XCTAssertFalse(try trigger().paramIsPopupButton())
    }

    // The settings UI edits the parameter with two color wells.
    func testParamIsTwoColorWells() throws {
        XCTAssertTrue(try trigger().paramIsTwoColorWells())
    }

    // On a partial line the trigger fires at most once per line.
    func testInstantTriggerFiresOncePerLine() throws {
        XCTAssertFalse(try trigger().instantTriggerCanFireMultipleTimesPerLine)
    }

    // Highlighting the same line again changes nothing, so the trigger may run again on a line
    // it has already matched.
    func testIsIdempotent() throws {
        XCTAssertTrue(try trigger().isIdempotent)
    }

    // The trigger needs a live session, so it may match a regular expression or any event but
    // the session ending (107).
    func testAllowedMatchTypes() throws {
        var expected = TriggerTestSupport.regexMatchType.union(TriggerTestSupport.allEventMatchTypes)
        expected.remove(NSNumber(value: 107))
        XCTAssertEqual(try trigger().allowedMatchTypes, expected)
    }

    // The trigger list shows “Text: ”, a swatch of the text color, “ Background: ” and a swatch of
    // the background color. Each swatch is a 22 by 14 image in a text attachment lowered by 2
    // points; a missing color gets the swatch for no color.
    func testParamAttributedString() throws {
        for (parameter, textColor, backgroundColor) in [("{#ff0000,#00ff00}", read(1, 0, 0), read(0, 1, 0)),
                                                        ("{,#00ff00}", nil, read(0, 1, 0))] as [(String, NSColor?, NSColor?)] {
            let shown = try XCTUnwrap(try trigger(parameter: parameter).paramAttributedString())
            let textLabel = TriggerTestSupport.localized("HighlightTrigger.TextLabel", "Text: ")
            let backgroundLabel = TriggerTestSupport.localized("HighlightTrigger.BackgroundLabel", " Background: ")
            let attachmentCharacter = "\u{FFFC}"
            XCTAssertEqual(shown.string, textLabel + attachmentCharacter + backgroundLabel + attachmentCharacter, parameter)

            let textLabelLength = (textLabel as NSString).length
            let backgroundLabelLength = (backgroundLabel as NSString).length
            let swatchIndexes = [textLabelLength, textLabelLength + 1 + backgroundLabelLength]
            for (swatchIndex, color) in zip(swatchIndexes, [textColor, backgroundColor]) {
                var range = NSRange()
                // SWIFT-MIGRATION-UNSAFE(system): NSAttributedString's attributes(at:effectiveRange:), an AppKit method, reports the effective range through a pointer.
                let attributes = shown.attributes(at: swatchIndex, effectiveRange: &range)
                XCTAssertEqual(range, NSRange(location: swatchIndex, length: 1), parameter)
                XCTAssertEqual(attributes[.baselineOffset] as? NSNumber, NSNumber(value: -2), parameter)
                let attachment = try XCTUnwrap(attributes[.attachment] as? NSTextAttachment, parameter)
                let image = try XCTUnwrap(attachment.image, parameter)
                XCTAssertEqual(image.size, NSSize(width: 22, height: 14), parameter)
                let expected = NSImage.it_image(forColorSwatch: color, size: NSSize(width: 22, height: 14))
                XCTAssertEqual(image.tiffRepresentation, expected.tiffRepresentation, parameter)
            }
            for labelIndex in [0, textLabelLength + 1] {
                let attributes = shown.attributes(at: labelIndex, effectiveRange: nil)
                XCTAssertNil(attributes[.baselineOffset], parameter)
                XCTAssertNil(attributes[.attachment], parameter)
            }
        }
    }

    // MARK: - Reading the parameter

    // Each getter reads its part of "{text,background}": a six-digit hex color in the app's
    // default color space, any other color in its own. A part that is not a color gives no
    // color. A string that is not wrapped in braces, or that holds other than two parts, gives
    // no colors at all; a parameter that is not a string gives white text on red.
    func testTextColorInParam() throws {
        let trigger = try trigger()
        XCTAssertEqual(hex(trigger.textColor(inParam: "{#ff0000,#00ff00}")), readRed)
        XCTAssertEqual(hex(trigger.textColor(inParam: "{p3#00000000ffff,#00ff00}")), p3Blue)
        XCTAssertEqual(hex(trigger.textColor(inParam: "{\(archived(NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))),}")), "#0000ff")
        XCTAssertNil(trigger.textColor(inParam: "{,#00ff00}"))
        XCTAssertNil(trigger.textColor(inParam: "{#ff00,#00ff00}"))
        XCTAssertNil(trigger.textColor(inParam: "{#ff0000,#00ff00,#0000ff}"))
        XCTAssertNil(trigger.textColor(inParam: "#ff0000,#00ff00"))
        XCTAssertNil(trigger.textColor(inParam: "{#ff0000,#00ff00"))
        XCTAssertNil(trigger.textColor(inParam: "#ff0000,#00ff00}"))
        XCTAssertNil(trigger.textColor(inParam: "{}"))
        XCTAssertEqual(hex(trigger.textColor(inParam: nil)), readWhite)
        XCTAssertEqual(hex(trigger.textColor(inParam: NSNumber(value: 3))), readWhite)
        // The braces are compared as UTF-16 units: a combining mark after the opening brace
        // stays part of the text color's string rather than joining the brace. The string is
        // made by Foundation, as one read from a profile is.
        let combining = NSString(string: "{\u{301}#ff0000,#00ff00}")
        XCTAssertNil(trigger.textColor(inParam: combining))
        XCTAssertEqual(hex(trigger.backgroundColor(inParam: combining)), readGreen)
    }

    func testBackgroundColorInParam() throws {
        let trigger = try trigger()
        XCTAssertEqual(hex(trigger.backgroundColor(inParam: "{#ff0000,#00ff00}")), readGreen)
        XCTAssertEqual(hex(trigger.backgroundColor(inParam: "{#ff0000,p3#00000000ffff}")), p3Blue)
        XCTAssertNil(trigger.backgroundColor(inParam: "{#ff0000,}"))
        XCTAssertNil(trigger.backgroundColor(inParam: "{#ff0000,#00ff00,#0000ff}"))
        XCTAssertNil(trigger.backgroundColor(inParam: "#ff0000,#00ff00"))
        XCTAssertNil(trigger.backgroundColor(inParam: "{,}"))
        XCTAssertEqual(hex(trigger.backgroundColor(inParam: nil)), readRed)
        XCTAssertEqual(hex(trigger.backgroundColor(inParam: NSNumber(value: 3))), readRed)
    }

    // The color properties read the trigger's own parameter.
    func testTextColorReadsTheParameter() throws {
        XCTAssertEqual(hex(try trigger(parameter: "{p3#00000000ffff,#00ff00}").textColor), p3Blue)
        XCTAssertNil(try trigger(parameter: "{,#00ff00}").textColor)
        XCTAssertEqual(hex(try trigger(parameter: nil).textColor), readWhite)
    }

    func testBackgroundColorReadsTheParameter() throws {
        XCTAssertEqual(hex(try trigger(parameter: "{#ff0000,p3#00000000ffff}").backgroundColor), p3Blue)
        XCTAssertNil(try trigger(parameter: "{#ff0000,}").backgroundColor)
        XCTAssertEqual(hex(try trigger(parameter: nil).backgroundColor), readRed)
    }

    // -stringValue writes both colors, as the getters read them, back as "{text,background}" in
    // hex, each in its own color space, with an empty part for a missing color. Archived colors
    // come back as hex.
    func testStringValue() throws {
        XCTAssertEqual(try trigger(parameter: "{#ff0000,p3#00000000ffff}").value(forKey: "stringValue") as? String,
                       "{\(readRed),p3#00000000ffff}")
        XCTAssertEqual(try trigger(parameter: "{,#00ff00}").value(forKey: "stringValue") as? String, "{,\(readGreen)}")
        XCTAssertEqual(try trigger(parameter: "{#ff0000,}").value(forKey: "stringValue") as? String, "{\(readRed),}")
        XCTAssertEqual(try trigger(parameter: nil).value(forKey: "stringValue") as? String, "{\(readWhite),\(readRed)}")
        let archivedBlue = archived(NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        XCTAssertEqual(try trigger(parameter: "{\(archivedBlue),\(archivedBlue)}").value(forKey: "stringValue") as? String,
                       "{#0000ff,#0000ff}")
    }

    // MARK: - Writing the parameter

    // Setting the text color replaces the first part of the parameter with the color's hex
    // string in its own color space, or with nothing for no color, and keeps the second part as
    // it was written, even when it is not a color. A parameter that is not in the form gets
    // empty parts; a parameter that is not a string gets the default parts, white and red as
    // -[NSColor hexString] writes them.
    func testSetTextColor() throws {
        let trigger = try trigger(parameter: "{#ff0000,not a color}")
        trigger.textColor = NSColor(displayP3Red: 0, green: 0, blue: 1, alpha: 1)
        XCTAssertEqual(trigger.param as? String, "{p3#00000000ffff,not a color}")
        trigger.textColor = nil
        XCTAssertEqual(trigger.param as? String, "{,not a color}")

        let malformed = try self.trigger(parameter: "{a,b,c}")
        malformed.textColor = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
        XCTAssertEqual(malformed.param as? String, "{#00ff00,}")

        let empty = try self.trigger(parameter: nil)
        empty.textColor = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
        XCTAssertEqual(empty.param as? String, "{#00ff00,\(NSColor.red.hexString())}")
    }

    func testSetBackgroundColor() throws {
        let trigger = try trigger(parameter: "{not a color,#00ff00}")
        trigger.backgroundColor = NSColor(displayP3Red: 0, green: 0, blue: 1, alpha: 1)
        XCTAssertEqual(trigger.param as? String, "{not a color,p3#00000000ffff}")
        trigger.backgroundColor = nil
        XCTAssertEqual(trigger.param as? String, "{not a color,}")

        let malformed = try self.trigger(parameter: "{a,b,c}")
        malformed.backgroundColor = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
        XCTAssertEqual(malformed.param as? String, "{,#00ff00}")

        let empty = try self.trigger(parameter: nil)
        empty.backgroundColor = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
        XCTAssertEqual(empty.param as? String, "{\(NSColor.white.hexString()),#00ff00}")
    }

    // Before the Python API reads a profile's triggers, each is sanitized, which rewrites colors
    // archived by old versions as hex strings that the API can read. Both colors keep their
    // color spaces.
    func testSanitizeRewritesArchivedColorsAsHex() throws {
        let archivedRed = archived(NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        let archivedBlue = archived(NSColor(displayP3Red: 0, green: 0, blue: 1, alpha: 1))
        let stored: [String: Any] = ["action": triggerName,
                                     "regex": "x",
                                     "parameter": "{\(archivedRed),\(archivedBlue)}"]
        let sanitized = Trigger.sanitizedTriggerDictionary(stored)
        XCTAssertEqual(sanitized["parameter"] as? String, "{#ff0000,p3#00000000ffff}")

        let hexStored: [String: Any] = ["action": triggerName,
                                        "regex": "x",
                                        "parameter": "{p3#00000000ffff,#00ff00}"]
        XCTAssertEqual(Trigger.sanitizedTriggerDictionary(hexStored)["parameter"] as? String,
                       "{p3#00000000ffff,#00ff00}")
    }

    // MARK: - Performing the action

    // The action asks the session to highlight the line that holds the start of the match,
    // giving the screen column of the match's first character and the trigger's colors, and
    // returns YES without setting the stop flag.
    func testPerformHighlightsTheLine() throws {
        let trigger = try trigger(parameter: "{#ff0000,p3#00000000ffff}")
        let session = TriggerTestSession()
        let stringLine = try TriggerTestSupport.doubleWidthStringLine()
        let outcome = TriggerTestSupport.perform(trigger,
                                                 strings: ["bc"],
                                                 ranges: [NSRange(location: 1, length: 2)],
                                                 stringLine: stringLine,
                                                 session: session,
                                                 absoluteLine: 12)
        XCTAssertTrue(outcome.result)
        XCTAssertFalse(outcome.stop)
        XCTAssertEqual(session.calls, ["highlightLine"])
        XCTAssertTrue(session.triggers.allSatisfy { $0 === trigger })
        let request = try XCTUnwrap(session.highlightLineRequests.first)
        XCTAssertEqual(request.coord.x, 2)
        XCTAssertEqual(request.coord.y, 12)
        XCTAssertEqual(Set(request.colors.keys), [AnyHashable(kHighlightForegroundColor), AnyHashable(kHighlightBackgroundColor)])
        XCTAssertEqual(hex(request.colors[kHighlightForegroundColor] as? NSColor), readRed)
        XCTAssertEqual(hex(request.colors[kHighlightBackgroundColor] as? NSColor), p3Blue)
    }

    // A missing color is left out of the colors the session gets.
    func testPerformLeavesOutAMissingColor() throws {
        let session = TriggerTestSession()
        _ = TriggerTestSupport.perform(try trigger(parameter: "{,#00ff00}"),
                                       strings: ["go"],
                                       ranges: [NSRange(location: 0, length: 2)],
                                       stringLine: try XCTUnwrap(iTermStringLine(string: "go")),
                                       session: session)
        let request = try XCTUnwrap(session.highlightLineRequests.first)
        XCTAssertEqual(Array(request.colors.keys), [AnyHashable(kHighlightBackgroundColor)])
        XCTAssertEqual(hex(request.colors[kHighlightBackgroundColor] as? NSColor), readGreen)
    }

    // A line with no characters has no screen column for the match, and the column the session
    // gets is -1.
    func testPerformOnAnEmptyLine() throws {
        let session = TriggerTestSession()
        let outcome = TriggerTestSupport.perform(try trigger(),
                                                 strings: [""],
                                                 ranges: [NSRange(location: 0, length: 0)],
                                                 stringLine: try XCTUnwrap(iTermStringLine(string: "")),
                                                 session: session,
                                                 absoluteLine: 3)
        XCTAssertTrue(outcome.result)
        let request = try XCTUnwrap(session.highlightLineRequests.first)
        XCTAssertEqual(request.coord.x, -1)
        XCTAssertEqual(request.coord.y, 3)
    }

    // MARK: - Through the regex path

    // Because the action returns YES, the trigger keeps matching along the line and asks for a
    // highlight once for every match; tryString then reports that later triggers may still run.
    func testEveryMatchOnALineHighlights() throws {
        let trigger = try trigger()
        trigger.regex = "done"
        let session = TriggerTestSession()
        let stop = trigger.tryString(try XCTUnwrap(iTermStringLine(string: "a done, done")),
                                     in: session,
                                     partialLine: false,
                                     lineNumber: 5,
                                     useInterpolation: false)
        XCTAssertFalse(stop)
        XCTAssertEqual(session.calls, ["highlightLine", "highlightLine"])
        XCTAssertEqual(session.highlightLineRequests.map { $0.coord.x }, [2, 8])
        XCTAssertEqual(session.highlightLineRequests.map { $0.coord.y }, [5, 5])
    }
}
