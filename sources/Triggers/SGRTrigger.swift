//
//  SGRTrigger.swift
//  iTerm2
//
//  Created by George Nachman on 3/19/25.
//

import Foundation

@objc(iTermSGRTrigger)
class SGRTrigger: Trigger {
    override var description: String {
        return String(localized: "Trigger.SGR.Description", defaultValue: "Change Style “\(String(describing: self.param ?? ""))”", comment: "Description of a Change Style trigger. The placeholder is the SGR codes.")
    }

    override static var title: String {
        return String(localized: "Trigger.SGR.Title", defaultValue: "Change Style…", comment: "Trigger action name: change the text style of the matching text using SGR codes")
    }

    override func takesParameter() -> Bool {
        return true
    }

    override func triggerOptionalParameterPlaceholder(withInterpolation interpolation: Bool) -> String? {
        return String(localized: "Trigger.SGR.Placeholder", defaultValue: "Enter SGR codes. See help button for details.", comment: "Placeholder for the parameter field of a Change Style trigger. SGR is a technical term for terminal text style codes; do not translate it.")
    }

    override var helpText: String? {
        return SGRTriggerHelp.markdown
    }

    override func performAction(withCapturedStrings strings: [String],
                                capturedRanges: UnsafePointer<NSRange>,
                                in session: iTermTriggerSession,
                                onString s: iTermStringLine,
                                atAbsoluteLineNumber lineNumber: Int64,
                                useInterpolation: Bool,
                                stop: UnsafeMutablePointer<ObjCBool>) -> Bool {
        let range = s.rangeOfScreenCharsForRange(inString: capturedRanges[0])
        let scopeProvider = session.triggerSessionVariableScopeProvider(self)
        let scheduler = scopeProvider.triggerCallbackScheduler()
        paramWithBackreferencesReplaced(withValues: strings,
                                        absLine: lineNumber,
                                        scope: scopeProvider,
                                        useInterpolation: useInterpolation).then { message in
            scheduler.scheduleTriggerCallback {
                let majorParts = (message as String).components(separatedBy: ";")
                let subsList = majorParts.compactMap { subList -> [Int32] in
                    subList.components(separatedBy: ":").compactMap { Int32($0) }
                }
                var csi = CSIParam()
                for subs in subsList {
                    guard iTermParserAddCSIParameter(&csi, subs.first ?? -1) else {
                        // The parameter list is full. Dropping the subparameters too keeps this
                        // in step with the terminal's own parser.
                        continue
                    }
                    for sub in subs.dropFirst() {
                        iTermParserAddCSISubparameter(&csi, csi.count - 1, sub)
                    }
                }
                csi.cmd = Int32("m".firstASCIICharacter)
                session.triggerSession(self, setRange: range, absoluteLine: lineNumber, sgr: csi);
            }
        }
        return false
    }
}

// Builds the help popover for the Change Style trigger: an intro sentence followed by a
// monospaced table of SGR codes. Each description is localized on its own so translations
// can't disturb the column layout, which is computed here.
private enum SGRTriggerHelp {
    private struct Row {
        var code: String  // Localization unneeded: SGR codes are literal syntax.
        var description: String
        var note: String?
    }

    static var markdown: String {
        let intro = String(localized: "Trigger.SGR.Help.Intro",
                           defaultValue: "A sequence of SGR codes specifying the style to apply. Codes are delimited by semicolons. For example, to change text to be bold and red you’d use `1;31`. You may use the following codes:",
                           comment: "Introduction to the help popover of the Change Style trigger. SGR is a technical term for terminal text style codes; do not translate it. Keep `1;31` exactly as written, including the backticks.")
        let codeHeader = String(localized: "Trigger.SGR.Help.CodeHeader",
                                defaultValue: "Numeric Code",
                                comment: "Column heading in the Change Style trigger help table: the column listing SGR code numbers. Keep it short.")
        let descriptionHeader = String(localized: "Trigger.SGR.Help.DescriptionHeader",
                                       defaultValue: "Description",
                                       comment: "Column heading in the Change Style trigger help table: the column describing what each SGR code does")
        let rgbNote = String(localized: "Trigger.SGR.Help.RGBRange",
                             defaultValue: "R, G, and B are values in 0…255.",
                             comment: "Note under a 24-bit color entry in the Change Style trigger help table. R, G, and B are the placeholder letters in the code (for example 38:2:1:R:G:B); keep them as written.")
        let indexNote = String(localized: "Trigger.SGR.Help.IndexRange",
                               defaultValue: "I is a value in 0…255.",
                               comment: "Note under an 8-bit color entry in the Change Style trigger help table. I is the placeholder letter in the code (for example 38;5;I); keep it as written.")

        let groups: [[Row]] = [
            [Row(code: "0", description: String(localized: "Trigger.SGR.Help.Normal", defaultValue: "Normal (default)", comment: "SGR code description in the Change Style trigger help: reset all text attributes"))],
            [Row(code: "1", description: String(localized: "Trigger.SGR.Help.Bold", defaultValue: "Bold", comment: "SGR code description in the Change Style trigger help: bold text")),
             Row(code: "2", description: String(localized: "Trigger.SGR.Help.Faint", defaultValue: "Faint", comment: "SGR code description in the Change Style trigger help: dim/faint text")),
             Row(code: "22", description: String(localized: "Trigger.SGR.Help.ResetBoldFaint", defaultValue: "Reset bold and faint", comment: "SGR code description in the Change Style trigger help: turn off bold and faint"))],
            [Row(code: "3", description: String(localized: "Trigger.SGR.Help.Italic", defaultValue: "Italicized", comment: "SGR code description in the Change Style trigger help: italic text")),
             Row(code: "23", description: String(localized: "Trigger.SGR.Help.NotItalic", defaultValue: "Not italicized", comment: "SGR code description in the Change Style trigger help: turn off italic"))],
            [Row(code: "4", description: String(localized: "Trigger.SGR.Help.Underline", defaultValue: "Single underline", comment: "SGR code description in the Change Style trigger help: single underline")),
             Row(code: "21", description: String(localized: "Trigger.SGR.Help.DoubleUnderline", defaultValue: "Doubly underlined", comment: "SGR code description in the Change Style trigger help: double underline")),
             Row(code: "4:3", description: String(localized: "Trigger.SGR.Help.CurlyUnderline", defaultValue: "Curly underline", comment: "SGR code description in the Change Style trigger help: wavy/curly underline")),
             Row(code: "24", description: String(localized: "Trigger.SGR.Help.NotUnderlined", defaultValue: "Not underlined", comment: "SGR code description in the Change Style trigger help: turn off underline"))],
            [Row(code: "58:2:1:R:G:B", description: String(localized: "Trigger.SGR.Help.Underline24Bit", defaultValue: "24-bit underline color.", comment: "SGR code description in the Change Style trigger help: set the underline color with a 24-bit RGB value"), note: rgbNote),
             Row(code: "58:5:I", description: String(localized: "Trigger.SGR.Help.Underline8Bit", defaultValue: "8-bit underline color.", comment: "SGR code description in the Change Style trigger help: set the underline color from the 256-color palette"), note: indexNote)],
            [Row(code: "5", description: String(localized: "Trigger.SGR.Help.Blink", defaultValue: "Blink", comment: "SGR code description in the Change Style trigger help: blinking text")),
             Row(code: "25", description: String(localized: "Trigger.SGR.Help.ResetBlink", defaultValue: "Reset blink", comment: "SGR code description in the Change Style trigger help: turn off blinking"))],
            [Row(code: "7", description: String(localized: "Trigger.SGR.Help.Inverse", defaultValue: "Inverse", comment: "SGR code description in the Change Style trigger help: swap foreground and background colors")),
             Row(code: "27", description: String(localized: "Trigger.SGR.Help.ResetInverse", defaultValue: "Reset inverse", comment: "SGR code description in the Change Style trigger help: turn off inverse video"))],
            [Row(code: "8", description: String(localized: "Trigger.SGR.Help.Invisible", defaultValue: "Invisible", comment: "SGR code description in the Change Style trigger help: hidden text")),
             Row(code: "28", description: String(localized: "Trigger.SGR.Help.ResetInvisible", defaultValue: "Reset invisible", comment: "SGR code description in the Change Style trigger help: turn off hidden text"))],
            [Row(code: "9", description: String(localized: "Trigger.SGR.Help.CrossedOut", defaultValue: "Crossed-out", comment: "SGR code description in the Change Style trigger help: strikethrough text")),
             Row(code: "29", description: String(localized: "Trigger.SGR.Help.NotCrossedOut", defaultValue: "Not crossed-out", comment: "SGR code description in the Change Style trigger help: turn off strikethrough"))],
            [Row(code: "30", description: String(localized: "Trigger.SGR.Help.TextBlack", defaultValue: "Black text color", comment: "SGR code description in the Change Style trigger help")),
             Row(code: "31", description: String(localized: "Trigger.SGR.Help.TextRed", defaultValue: "Red text color", comment: "SGR code description in the Change Style trigger help")),
             Row(code: "32", description: String(localized: "Trigger.SGR.Help.TextGreen", defaultValue: "Green text color", comment: "SGR code description in the Change Style trigger help")),
             Row(code: "33", description: String(localized: "Trigger.SGR.Help.TextYellow", defaultValue: "Yellow text color", comment: "SGR code description in the Change Style trigger help")),
             Row(code: "34", description: String(localized: "Trigger.SGR.Help.TextBlue", defaultValue: "Blue text color", comment: "SGR code description in the Change Style trigger help")),
             Row(code: "35", description: String(localized: "Trigger.SGR.Help.TextMagenta", defaultValue: "Magenta text color", comment: "SGR code description in the Change Style trigger help")),
             Row(code: "36", description: String(localized: "Trigger.SGR.Help.TextCyan", defaultValue: "Cyan text color", comment: "SGR code description in the Change Style trigger help")),
             Row(code: "37", description: String(localized: "Trigger.SGR.Help.TextWhite", defaultValue: "White text color", comment: "SGR code description in the Change Style trigger help")),
             Row(code: "39", description: String(localized: "Trigger.SGR.Help.TextDefault", defaultValue: "Default text color", comment: "SGR code description in the Change Style trigger help"))],
            [Row(code: "40", description: String(localized: "Trigger.SGR.Help.BackgroundBlack", defaultValue: "Black background color", comment: "SGR code description in the Change Style trigger help")),
             Row(code: "41", description: String(localized: "Trigger.SGR.Help.BackgroundRed", defaultValue: "Red background color", comment: "SGR code description in the Change Style trigger help")),
             Row(code: "42", description: String(localized: "Trigger.SGR.Help.BackgroundGreen", defaultValue: "Green background color", comment: "SGR code description in the Change Style trigger help")),
             Row(code: "43", description: String(localized: "Trigger.SGR.Help.BackgroundYellow", defaultValue: "Yellow background color", comment: "SGR code description in the Change Style trigger help")),
             Row(code: "44", description: String(localized: "Trigger.SGR.Help.BackgroundBlue", defaultValue: "Blue background color", comment: "SGR code description in the Change Style trigger help")),
             Row(code: "45", description: String(localized: "Trigger.SGR.Help.BackgroundMagenta", defaultValue: "Magenta background color", comment: "SGR code description in the Change Style trigger help")),
             Row(code: "46", description: String(localized: "Trigger.SGR.Help.BackgroundCyan", defaultValue: "Cyan background color", comment: "SGR code description in the Change Style trigger help")),
             Row(code: "47", description: String(localized: "Trigger.SGR.Help.BackgroundWhite", defaultValue: "White background color", comment: "SGR code description in the Change Style trigger help")),
             Row(code: "49", description: String(localized: "Trigger.SGR.Help.BackgroundDefault", defaultValue: "Default background color", comment: "SGR code description in the Change Style trigger help"))],
            [Row(code: "90", description: String(localized: "Trigger.SGR.Help.TextBrightBlack", defaultValue: "Bright Black text color", comment: "SGR code description in the Change Style trigger help. “Bright Black” is the name of an ANSI color (usually gray).")),
             Row(code: "91", description: String(localized: "Trigger.SGR.Help.TextBrightRed", defaultValue: "Bright Red text color", comment: "SGR code description in the Change Style trigger help. “Bright Red” is the name of an ANSI color.")),
             Row(code: "92", description: String(localized: "Trigger.SGR.Help.TextBrightGreen", defaultValue: "Bright Green text color", comment: "SGR code description in the Change Style trigger help. “Bright Green” is the name of an ANSI color.")),
             Row(code: "93", description: String(localized: "Trigger.SGR.Help.TextBrightYellow", defaultValue: "Bright Yellow text color", comment: "SGR code description in the Change Style trigger help. “Bright Yellow” is the name of an ANSI color.")),
             Row(code: "94", description: String(localized: "Trigger.SGR.Help.TextBrightBlue", defaultValue: "Bright Blue text color", comment: "SGR code description in the Change Style trigger help. “Bright Blue” is the name of an ANSI color.")),
             Row(code: "95", description: String(localized: "Trigger.SGR.Help.TextBrightMagenta", defaultValue: "Bright Magenta text color", comment: "SGR code description in the Change Style trigger help. “Bright Magenta” is the name of an ANSI color.")),
             Row(code: "96", description: String(localized: "Trigger.SGR.Help.TextBrightCyan", defaultValue: "Bright Cyan text color", comment: "SGR code description in the Change Style trigger help. “Bright Cyan” is the name of an ANSI color.")),
             Row(code: "97", description: String(localized: "Trigger.SGR.Help.TextBrightWhite", defaultValue: "Bright White text color", comment: "SGR code description in the Change Style trigger help. “Bright White” is the name of an ANSI color."))],
            [Row(code: "100", description: String(localized: "Trigger.SGR.Help.BackgroundBrightBlack", defaultValue: "Bright Black background color", comment: "SGR code description in the Change Style trigger help. “Bright Black” is the name of an ANSI color (usually gray).")),
             Row(code: "101", description: String(localized: "Trigger.SGR.Help.BackgroundBrightRed", defaultValue: "Bright Red background color", comment: "SGR code description in the Change Style trigger help. “Bright Red” is the name of an ANSI color.")),
             Row(code: "102", description: String(localized: "Trigger.SGR.Help.BackgroundBrightGreen", defaultValue: "Bright Green background color", comment: "SGR code description in the Change Style trigger help. “Bright Green” is the name of an ANSI color.")),
             Row(code: "103", description: String(localized: "Trigger.SGR.Help.BackgroundBrightYellow", defaultValue: "Bright Yellow background color", comment: "SGR code description in the Change Style trigger help. “Bright Yellow” is the name of an ANSI color.")),
             Row(code: "104", description: String(localized: "Trigger.SGR.Help.BackgroundBrightBlue", defaultValue: "Bright Blue background color", comment: "SGR code description in the Change Style trigger help. “Bright Blue” is the name of an ANSI color.")),
             Row(code: "105", description: String(localized: "Trigger.SGR.Help.BackgroundBrightMagenta", defaultValue: "Bright Magenta background color", comment: "SGR code description in the Change Style trigger help. “Bright Magenta” is the name of an ANSI color.")),
             Row(code: "106", description: String(localized: "Trigger.SGR.Help.BackgroundBrightCyan", defaultValue: "Bright Cyan background color", comment: "SGR code description in the Change Style trigger help. “Bright Cyan” is the name of an ANSI color.")),
             Row(code: "107", description: String(localized: "Trigger.SGR.Help.BackgroundBrightWhite", defaultValue: "Bright White background color", comment: "SGR code description in the Change Style trigger help. “Bright White” is the name of an ANSI color."))],
            [Row(code: "38:2:1:R:G:B", description: String(localized: "Trigger.SGR.Help.Text24Bit", defaultValue: "24-bit text color.", comment: "SGR code description in the Change Style trigger help: set the text color with a 24-bit RGB value"), note: rgbNote),
             Row(code: "48:2:1:R:G:B", description: String(localized: "Trigger.SGR.Help.Background24Bit", defaultValue: "24-bit background color.", comment: "SGR code description in the Change Style trigger help: set the background color with a 24-bit RGB value"), note: rgbNote),
             Row(code: "38;5;I", description: String(localized: "Trigger.SGR.Help.Text8Bit", defaultValue: "8-bit text color.", comment: "SGR code description in the Change Style trigger help: set the text color from the 256-color palette"), note: indexNote),
             Row(code: "48;5;I", description: String(localized: "Trigger.SGR.Help.Background8Bit", defaultValue: "8-bit background color.", comment: "SGR code description in the Change Style trigger help: set the background color from the 256-color palette"), note: indexNote)],
        ]

        // Measure in monospaced cells, not characters, so translations with double-width
        // characters (such as CJK) keep the columns aligned.
        func cells(_ string: String) -> Int {
            return Int((string as NSString).screenWidth(withAmbiguousIsDoubleWidth: false,
                                                        unicodeVersion: 9,
                                                        normalization: .none))
        }
        let rows = groups.flatMap { $0 }
        let codeWidth = max(cells(codeHeader), rows.map { cells($0.code) }.max() ?? 0)
        let descriptionWidth = max(cells(descriptionHeader),
                                   rows.flatMap { [cells($0.description), cells($0.note ?? "")] }.max() ?? 0)
        let gutter = "    "
        let continuation = String(repeating: " ", count: codeWidth) + gutter
        func rightAligned(_ string: String) -> String {
            return String(repeating: " ", count: max(0, codeWidth - cells(string))) + string
        }
        func leftAligned(_ string: String) -> String {
            return string + String(repeating: " ", count: max(0, codeWidth - cells(string)))
        }

        var lines = [leftAligned(codeHeader) + gutter + descriptionHeader,
                     String(repeating: "-", count: codeWidth) + gutter + String(repeating: "-", count: descriptionWidth)]
        for (i, group) in groups.enumerated() {
            if i > 0 {
                lines.append("")
            }
            for row in group {
                lines.append(rightAligned(row.code) + gutter + row.description)
                if let note = row.note {
                    lines.append(continuation + note)
                }
            }
        }
        return intro + "\n\n```\n" + lines.joined(separator: "\n") + "\n```"
    }
}
