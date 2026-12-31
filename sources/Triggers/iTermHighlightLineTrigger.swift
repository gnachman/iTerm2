//
//  iTermHighlightLineTrigger.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 1/30/21.
//

/// A trigger that highlights the whole line where its regular expression matches, giving the
/// line's text and background the colors its parameter names.
///
/// The parameter is a string of the form "{text,background}". Each part is a color written as a
/// hex string ("#ff0000", or "p3#ffff00000000" for a Display P3 color), a base64-encoded archived
/// color as old versions stored it, or empty for no color.
@objc(iTermHighlightLineTrigger)
class iTermHighlightLineTrigger: Trigger, iTermColorSettable {
    override class var title: String {
        return String(localized: "HighlightLineTrigger.Title", defaultValue: "Highlight Line…", comment: "Menu title for the Highlight Line trigger action")
    }

    override var description: String {
        let noColor = String(localized: "HighlightTrigger.NoColor", defaultValue: "(no color)", comment: "Shown in a highlight trigger description when no color is set")
        return String(format: String(localized: "HighlightLineTrigger.Description", defaultValue: "Highlight Line with %1$@ over %2$@", comment: "Description of a Highlight Line trigger; first %@ is text color, second is background color"),
                      textColor?.humanReadableDescription() ?? noColor,
                      backgroundColor?.humanReadableDescription() ?? noColor)
    }

    override func triggerOptionalParameterPlaceholder(withInterpolation interpolation: Bool) -> String? {
        return ""
    }

    override func takesParameter() -> Bool {
        return true
    }

    override func paramIsPopupButton() -> Bool {
        return false
    }

    override func paramIsTwoColorWells() -> Bool {
        return true
    }

    override var instantTriggerCanFireMultipleTimesPerLine: Bool {
        return false
    }

    // Highlighting the same line again changes nothing, so the trigger may run again on a line it
    // has already matched.
    override var isIdempotent: Bool {
        return true
    }

    // Highlighting a line needs a live session, so the trigger may match a regular expression or
    // any event except the session ending.
    override var allowedMatchTypes: Set<NSNumber> {
        var set: Set<NSNumber> = [NSNumber(value: iTermTriggerMatchType.regex.rawValue)]
        set.formUnion(EventTriggerMatchTypeHelper.allEventTypesExceptSessionEndedSet)
        return set
    }

    // The parameter rebuilt from the colors the getters read: "{text,background}", hex, a missing one empty.
    @objc private func stringValue() -> String {
        return string(forTextColor: textColor, backgroundColor: backgroundColor)
    }

    // Rewrites the parameter with each color as a hex string in its own color space, which
    // replaces the archived colors that old versions stored with a form the Python API can read.
    @objc private func sanitize() {
        let colors = colors(preservingColorSpace: true)
        textColor = colors[kHighlightForegroundColor]
        backgroundColor = colors[kHighlightBackgroundColor]
    }

    @objc(stringForTextColor:backgroundColor:)
    private func string(forTextColor textColor: NSColor?, backgroundColor: NSColor?) -> String {
        return "{\(textColor?.hexStringPreservingColorSpace() ?? ""),\(backgroundColor?.hexStringPreservingColorSpace() ?? "")}"
    }

    override var textColor: NSColor? {
        get {
            return textColor(inParam: param)
        }
        set {
            super.textColor = newValue
            let parts = stringsForColors()
            param = "{\(newValue?.hexStringPreservingColorSpace() ?? ""),\(parts[1])}"
        }
    }

    override func textColor(inParam param: Any?) -> NSColor? {
        return colors(preservingColorSpace: false, param: param)[kHighlightForegroundColor]
    }

    override var backgroundColor: NSColor? {
        get {
            return backgroundColor(inParam: param)
        }
        set {
            super.backgroundColor = newValue
            let parts = stringsForColors()
            param = "{\(parts[0]),\(newValue?.hexStringPreservingColorSpace() ?? "")}"
        }
    }

    override func backgroundColor(inParam param: Any?) -> NSColor? {
        return colors(preservingColorSpace: false, param: param)[kHighlightBackgroundColor]
    }

    // The UTF-16 units of "{" and "}", which enclose the parameter's two parts.
    private static let openingBrace: unichar = 0x7B
    private static let closingBrace: unichar = 0x7D

    // The two parts of the trigger's own parameter, text first.
    @objc private func stringsForColors() -> [String] {
        return stringsForColors(inParam: param)
    }

    // The two parts of "{text,background}", text first. A string not in that form gives two empty
    // parts, and a parameter that is not a string gives white text on red. The braces are found
    // by their UTF-16 units; the text between them is cut by UTF-16 range and split by NSString,
    // which does not split at a comma followed by a combining mark.
    @objc(stringsForColorsInParam:)
    private func stringsForColors(inParam param: Any?) -> [String] {
        guard let string = param as? NSString else {
            return [NSColor.white.hexString(), NSColor.red.hexString()]
        }
        let length = string.length
        guard length >= 2,
              string.character(at: 0) == Self.openingBrace,
              string.character(at: length - 1) == Self.closingBrace else {
            return ["", ""]
        }
        let parts = string.substring(with: NSRange(location: 1, length: length - 2)).components(separatedBy: ",")
        guard parts.count == 2 else {
            return ["", ""]
        }
        return parts
    }

    // The colors named by the trigger's own parameter.
    @objc(colorsPreservingColorSpace:)
    private func colors(preservingColorSpace: Bool) -> [String: NSColor] {
        return colors(preservingColorSpace: preservingColorSpace, param: param)
    }

    // The colors the parameter names, under kHighlightForegroundColor and
    // kHighlightBackgroundColor, leaving out a part that names no color. When preserving the
    // color space, a hex color keeps its own color space; otherwise it is read as
    // +[NSColor colorWithString:] reads it.
    @objc(colorsPreservingColorSpace:param:)
    private func colors(preservingColorSpace: Bool, param: Any?) -> [String: NSColor] {
        let parts = stringsForColors(inParam: param)
        var colors: [String: NSColor] = [:]
        guard parts.count == 2 else {
            return colors
        }
        // +[NSColor colorPreservingColorspaceFromString:] is declared to return a color but
        // returns nil for a string that names none, such as an empty part, so its result is
        // bound as an optional.
        let parse: (String) -> NSColor? = { part in
            if preservingColorSpace {
                let color: NSColor? = NSColor(preservingColorspaceFrom: part)
                return color
            }
            return NSColor(string: part)
        }
        colors[kHighlightForegroundColor] = parse(parts[0])
        colors[kHighlightBackgroundColor] = parse(parts[1])
        return colors
    }

    override func performAction(withCapturedStrings strings: [String],
                                capturedRanges: UnsafePointer<NSRange>,
                                in session: iTermTriggerSession,
                                onString stringLine: iTermStringLine,
                                atAbsoluteLineNumber lineNumber: Int64,
                                useInterpolation: Bool,
                                stop: UnsafeMutablePointer<ObjCBool>) -> Bool {
        // SWIFT-MIGRATION-SHIM: Trigger, still in Objective-C, passes the ranges of the match and its capture groups as a C array, whose first element is the whole match.
        let rangeInString = capturedRanges.pointee
        let rangeInScreenChars = stringLine.rangeOfScreenCharsForRange(inString: rangeInString)
        // A line with no characters gives the location NSNotFound, which the coordinate's 32-bit
        // column holds as -1. Any other location is a column within the line.
        let column: Int32 = rangeInScreenChars.location == NSNotFound ? -1 : it_narrow(rangeInScreenChars.location, to: Int32.self)
        session.triggerSession(self,
                               highlightLineAt: VT100GridAbsCoord(x: column, y: lineNumber),
                               colors: colors(preservingColorSpace: false))
        return true
    }

    override func paramAttributedString() -> NSAttributedString? {
        let result = NSMutableAttributedString()
        result.append(NSAttributedString(string: String(localized: "HighlightTrigger.TextLabel", defaultValue: "Text: ", comment: "Label preceding the text color swatch")))
        result.append(swatch(for: textColor))
        result.append(NSAttributedString(string: String(localized: "HighlightTrigger.BackgroundLabel", defaultValue: " Background: ", comment: "Label preceding the background color swatch")))
        result.append(swatch(for: backgroundColor))
        return result
    }

    // A text attachment showing the color's swatch, lowered by 2 points so that it sits level
    // with the label before it.
    private func swatch(for color: NSColor?) -> NSAttributedString {
        let attachment = NSTextAttachment()
        attachment.image = image(for: color)
        let swatch = NSMutableAttributedString(attributedString: NSAttributedString(attachment: attachment))
        swatch.addAttribute(.baselineOffset, value: -2, range: NSRange(location: 0, length: swatch.length))
        return swatch
    }

    @objc(imageForColor:)
    private func image(for color: NSColor?) -> NSImage {
        return NSImage.it_image(forColorSwatch: color, size: NSSize(width: 22, height: 14))
    }
}
