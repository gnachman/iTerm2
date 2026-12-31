//
//  PSMTitleMarkup.swift
//  iTerm2SharedARC
//
//  Decides how a title's text is read under the HTML title setting
//  (PSMHTMLTitleMode), so every place that draws a title agrees.
//
//  In auto-detect mode, text between <html> and </html> is lightweight HTML
//  and everything else is shown as written. A program that sends markup wraps
//  it, and one that sends plain text needs no change. Spans can appear
//  anywhere, so a title assembled from several values (a profile name, a
//  program's title, a status) keeps each part's meaning: each span is parsed
//  on its own, so a tag one leaves open doesn't style the rest. An <html> with
//  no </html> after it, as when a long title is cut short, is shown as
//  written.
//

import AppKit

@objc(PSMTitleMarkup)
final class PSMTitleMarkup: NSObject {
    private static let openTag = "<html>"
    private static let closeTag = "</html>"

    // A run of a title: lightweight HTML, or text shown as written.
    struct Segment: Equatable {
        var text: String
        var isHTML: Bool

        static func text(_ text: String) -> Segment {
            return Segment(text: text, isHTML: false)
        }

        static func html(_ text: String) -> Segment {
            return Segment(text: text, isHTML: true)
        }
    }

    // A stored mode, with values this version doesn't know read as plain text.
    @objc(modeForRawValue:)
    static func mode(rawValue: Int) -> PSMHTMLTitleMode {
        switch PSMHTMLTitleMode(rawValue: rawValue) {
        case .plainText?: return .plainText
        case .HTML?: return .HTML
        case .autoDetect?: return .autoDetect
        default: return .plainText
        }
    }

    static func segments(for string: String, mode: PSMHTMLTitleMode) -> [Segment] {
        switch mode {
        case .HTML:
            // Everything is HTML already. Drop the wrappers so a program that
            // wraps its markup looks the same in either mode.
            return [.html(removingWrappers(string))]
        case .autoDetect:
            return autoDetectedSegments(string)
        default:
            return [.text(string)]
        }
    }

    // string drawn with attributes, with its HTML parts parsed.
    @objc(attributedStringFor:mode:attributes:)
    static func attributedString(for string: String,
                                 mode: PSMHTMLTitleMode,
                                 attributes: [NSAttributedString.Key: Any]) -> NSAttributedString {
        let parts = segments(for: string, mode: mode)
        if parts.count == 1, !parts[0].isHTML {
            return NSAttributedString(string: string, attributes: attributes)
        }
        let result = NSMutableAttributedString()
        for part in parts {
            if part.isHTML {
                result.append(NSAttributedString.fromLightweightHTML(part.text, attributes: attributes))
            } else {
                result.append(NSAttributedString(string: part.text, attributes: attributes))
            }
        }
        return result
    }

    // The text a reader sees, without markup.
    @objc(visibleTextFor:mode:)
    static func visibleText(for string: String, mode: PSMHTMLTitleMode) -> String {
        let parts = segments(for: string, mode: mode)
        if parts.count == 1, !parts[0].isHTML {
            return string
        }
        return parts.map { part in
            part.isHTML ? NSAttributedString.fromLightweightHTML(part.text, attributes: [:]).string : part.text
        }.joined()
    }

    // The first character a reader sees, as a compact pinned tab shows it.
    @objc(firstCharacterFor:mode:)
    static func firstCharacter(for string: String, mode: PSMHTMLTitleMode) -> String {
        return visibleText(for: string, mode: mode).first.map { String($0) } ?? ""
    }

    // A tab's title and subtitle as drawn on separate lines. A tab label is
    // split at its first line break as written; in auto-detect mode a span
    // that crosses the break is closed before it and reopened after it, so
    // each line is still complete. Other modes are unchanged: Never shows
    // what was written, and in HTML mode each line is parsed on its own
    // anyway.
    @objc(linesForTitle:subtitle:mode:)
    static func lines(title: String, subtitle: String, mode: PSMHTMLTitleMode) -> [String] {
        guard mode == .autoDetect,
              endsInsideSpan(title),
              subtitle.range(of: closeTag, options: .caseInsensitive) != nil else {
            return [title, subtitle]
        }
        return [title + closeTag, openTag + subtitle]
    }

    // Replaces the characters that have a meaning in HTML with the entities
    // the lightweight HTML parser decodes.
    @objc(escape:)
    static func escape(_ string: String) -> String {
        var result = ""
        result.reserveCapacity(string.utf16.count)
        for character in string {
            switch character {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            case "'": result += "&#39;"
            default: result.append(character)
            }
        }
        return result
    }

    // Each complete span, and the text before it. What follows the last
    // complete span is the remainder.
    private static func spans(_ string: String) -> (spans: [(before: Substring, contents: Substring)],
                                                    remainder: Substring) {
        var result = [(before: Substring, contents: Substring)]()
        var rest = string[...]
        while let open = rest.range(of: openTag, options: .caseInsensitive),
              let close = rest.range(of: closeTag,
                                     options: .caseInsensitive,
                                     range: open.upperBound..<rest.endIndex) {
            result.append((before: rest[..<open.lowerBound],
                           contents: rest[open.upperBound..<close.lowerBound]))
            rest = rest[close.upperBound...]
        }
        return (result, rest)
    }

    private static func autoDetectedSegments(_ string: String) -> [Segment] {
        guard string.range(of: openTag, options: .caseInsensitive) != nil else {
            return [.text(string)]
        }
        let (found, remainder) = spans(string)
        var result = [Segment]()
        for span in found {
            if !span.before.isEmpty {
                result.append(.text(String(span.before)))
            }
            // A stray <html> inside a span is dropped, as in HTML mode.
            result.append(.html(removingWrappers(String(span.contents))))
        }
        if !remainder.isEmpty || result.isEmpty {
            result.append(.text(String(remainder)))
        }
        return result
    }

    // Whether string has an <html> that no </html> after it closes.
    private static func endsInsideSpan(_ string: String) -> Bool {
        return spans(string).remainder.range(of: openTag, options: .caseInsensitive) != nil
    }

    private static func removingWrappers(_ string: String) -> String {
        guard string.range(of: openTag, options: .caseInsensitive) != nil ||
                string.range(of: closeTag, options: .caseInsensitive) != nil else {
            return string
        }
        return string
            .replacingOccurrences(of: openTag, with: "", options: .caseInsensitive)
            .replacingOccurrences(of: closeTag, with: "", options: .caseInsensitive)
    }
}
