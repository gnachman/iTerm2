//
//  CommandTranscript.swift
//  iTerm2SharedARC
//
//  Advanced Copy: copy a selection that spans several commands as a
//  transcript, with each shell prompt replaced by a short template (“$ ” by
//  default) and right prompts removed. See docs/advanced-copy-design.md.
//
//  Copying happens in three steps:
//  1. On the main thread, capture the geometry of the prompt marks the
//     selection touches (CommandTranscriptSource, TranscriptCommand).
//  2. Split the selection into command and output pieces (TranscriptPlanner).
//  3. Extract each piece from a snapshot with the ordinary selection
//     extractor and render the result (CommandTranscriptExtractor,
//     TranscriptRenderer).
//

import AppKit

/// What an Advanced Copy produces. Codable so that presets can be saved and
/// passed to key bindings later.
struct AdvancedCopyOptions: Codable, Equatable {
    enum Content: String, Codable {
        case commandsAndOutput
        case commandsOnly
        case outputOnly
    }

    enum Format: String, Codable {
        case plainText
        case markdown
        /// A <pre> block with bold, italic, underline, strikethrough and
        /// colors as tags. GitHub, GitLab and Stack Overflow show the bold,
        /// italic and strikethrough; they remove the colors.
        case html
    }

    var content = Content.commandsAndOutput
    var format = Format.plainText
    /// Replaces each prompt. Empty to omit prompts entirely.
    var promptReplacement = "$ "
    /// Omit the prompt line of an empty command (for example, Return or
    /// Control-C at a prompt). Output that follows it is still copied.
    var skipEmptyCommands = true
    /// Copy the selection as it appears, prompts and all, ignoring prompt
    /// marks. Only the format applies.
    var keepPrompts = false

    var includesCommands: Bool {
        return content != .outputOnly
    }

    var includesOutput: Bool {
        return content != .commandsOnly
    }

    static let commandsAndOutput = AdvancedCopyOptions()

    static let markdown = AdvancedCopyOptions(format: .markdown)

    static let html = AdvancedCopyOptions(format: .html)

    static let htmlWithPrompts = AdvancedCopyOptions(format: .html, keepPrompts: true)

    // Without a prompt so the copied commands can be pasted into a shell.
    static let commandsOnly = AdvancedCopyOptions(content: .commandsOnly,
                                                  promptReplacement: "")

    static let outputOnly = AdvancedCopyOptions(content: .outputOnly)
}

/// The geometry of one prompt mark, captured on the main thread. All
/// coordinates are absolute. Ranges are half-open.
struct TranscriptCommand {
    /// Where the prompt begins.
    var promptStart: VT100GridAbsCoord
    /// Where the user's input begins (FTCS B). nil if B never arrived.
    var commandStart: VT100GridAbsCoord?
    /// Where the user's input ends. nil until the command is run (FTCS C).
    var commandEnd: VT100GridAbsCoord?
    /// Where output begins. nil until the command is run.
    var outputStart: VT100GridAbsCoord?
    /// Where the next prompt begins, or the end of the content if there is no
    /// later prompt.
    var end: VT100GridAbsCoord
    /// Cells inside the command that are not the user's input: PS2 prefixes
    /// and right prompts.
    var excludedRanges: [VT100GridAbsCoordRange]
}

/// Produces the commands that intersect a range of lines.
protocol CommandTranscriptSource: AnyObject {
    /// Whether prompts have been found, from Shell Integration or from
    /// triggers that detect them. Without them, commands can't be told apart
    /// from output. Must be called on the main thread.
    var hasTranscriptPrompts: Bool { get }

    /// Must be called on the main thread. With `tidy`, first waits for the
    /// mutation thread and tidies the last prompt mark, as Select Current
    /// Command does, so a right prompt the shell hid isn't excluded from the
    /// command. Returns commands in order of position, including the one
    /// whose prompt began before `absLineRange` if the range starts inside
    /// it. Nothing when command boundaries are unknown, for example in the
    /// alternate screen.
    ///
    /// The result is lazy so that a caller that stops early reads only the
    /// marks it needs. Consume it on the main thread before returning.
    func transcriptCommands(absLineRange: ClosedRange<Int64>, tidy: Bool) -> AnyIterator<TranscriptCommand>
}

/// One command in a transcript, described as the cells to extract.
struct TranscriptPlanEntry {
    /// The command's cells, with excluded subranges already removed. The
    /// cells are copied rather than the command the shell recorded, so the
    /// copy matches the screen even if something drew over the command.
    /// nil when the selection doesn't include this command, as when it
    /// begins partway through the output.
    var command: [iTermSubSelection]?
    /// The selected parts of the output. Empty if none.
    var output: [iTermSubSelection]
}

/// Splits a selection into command and output pieces.
enum TranscriptPlanner {
    /// - Parameters:
    ///   - commands: In order of position, from CommandTranscriptSource.
    ///   - selected: The selection's subselections. Box selections are not
    ///     supported; callers fall back to a plain copy for them.
    ///   - width: The width of the session in cells.
    /// - Returns: Entries in order. Output before the first command, if any
    ///   is selected, comes first, without a command.
    static func plan<Commands: Sequence>(commands: Commands,
                                         selected: [iTermSubSelection],
                                         width: Int32) -> [TranscriptPlanEntry]
    where Commands.Element == TranscriptCommand {
        return Array(entries(commands: commands, selected: selected, width: width))
    }

    /// Like `plan` but lazy: commands are read only as entries are taken.
    static func entries<Commands: Sequence>(commands: Commands,
                                            selected: [iTermSubSelection],
                                            width: Int32) -> AnyIterator<TranscriptPlanEntry>
    where Commands.Element == TranscriptCommand {
        let subs = selected
            .filter { $0.absRange.coordRange.start < $0.absRange.coordRange.end }
            .sorted { $0.absRange.coordRange.start < $1.absRange.coordRange.start }
        guard !subs.isEmpty else {
            return AnyIterator { nil }
        }
        var commandIterator = commands.makeIterator()
        var nextCommand = commandIterator.next()

        // Output before the first prompt.
        let leading = intersect(subs,
                                with: VT100GridAbsCoordRangeMake(0, 0, 0, Int64.max),
                                before: nextCommand?.promptStart,
                                width: width)
        var pendingLeading = leading.isEmpty ? nil : TranscriptPlanEntry(command: nil, output: leading)

        return AnyIterator {
            if let entry = pendingLeading {
                pendingLeading = nil
                return entry
            }
            while let command = nextCommand {
                nextCommand = commandIterator.next()
                if let entry = TranscriptPlanner.entry(for: command,
                                                       subs: subs,
                                                       width: width) {
                    return entry
                }
            }
            return nil
        }
    }

    /// nil if the selection includes nothing of `command`.
    private static func entry(for command: TranscriptCommand,
                              subs: [iTermSubSelection],
                              width: Int32) -> TranscriptPlanEntry? {
        var entry = TranscriptPlanEntry(command: nil, output: [])
        if let commandStart = command.commandStart.map({ max($0, command.promptStart) }) {
            // A command whose output hasn't begun runs to the end of its segment.
            let commandEnd = max(commandStart, command.commandEnd ?? command.end)
            // A selection that touches the prompt or the command includes the
            // whole command, unless it ends inside the prompt.
            let promptAndCommand = VT100GridAbsCoordRange(start: command.promptStart,
                                                          end: commandEnd)
            if subs.contains(where: { sub in
                let range = sub.absRange.coordRange
                return range.end > commandStart && overlaps(range, promptAndCommand)
            }) {
                entry.command = commandPart(command,
                                            start: commandStart,
                                            end: commandEnd,
                                            width: width)
            }
            if command.commandEnd != nil, let outputStart = command.outputStart {
                entry.output = intersect(subs,
                                         with: VT100GridAbsCoordRange(start: outputStart,
                                                                      end: command.end),
                                         before: nil,
                                         width: width)
            }
        } else {
            // Without B, where the prompt ends is unknown. Copy what was
            // selected as it appears rather than lose it.
            entry.output = intersect(subs,
                                     with: VT100GridAbsCoordRange(start: command.promptStart,
                                                                  end: command.end),
                                     before: nil,
                                     width: width)
        }
        if entry.command == nil && entry.output.isEmpty {
            return nil
        }
        return entry
    }

    private static func commandPart(_ command: TranscriptCommand,
                                    start: VT100GridAbsCoord,
                                    end: VT100GridAbsCoord,
                                    width: Int32) -> [iTermSubSelection] {
        let range = VT100GridAbsCoordRange(start: start, end: end)
        return iTermSubSelection.subSelections(in: range,
                                               excludingAbsRanges: command.excludedRanges,
                                               width: width)
    }

    private static func overlaps(_ lhs: VT100GridAbsCoordRange,
                                 _ rhs: VT100GridAbsCoordRange) -> Bool {
        return lhs.start < rhs.end && rhs.start < lhs.end
    }

    /// The parts of `subs` inside `region`, clipped further to end at
    /// `limit` if it is given. Each piece is a character-mode subselection.
    /// A piece that keeps its subselection's end keeps its `connected` flag.
    private static func intersect(_ subs: [iTermSubSelection],
                                  with region: VT100GridAbsCoordRange,
                                  before limit: VT100GridAbsCoord?,
                                  width: Int32) -> [iTermSubSelection] {
        var region = region
        if let limit {
            region.end = min(region.end, limit)
        }
        return subs.compactMap { sub in
            let range = sub.absRange.coordRange
            let start = max(range.start, region.start)
            let end = min(range.end, region.end)
            guard start < end else {
                return nil
            }
            let piece = iTermSubSelection(absRange: VT100GridAbsWindowedRangeMake(
                                            VT100GridAbsCoordRange(start: start, end: end), 0, 0),
                                          mode: .kiTermSelectionModeCharacter,
                                          width: width)
            if end == range.end {
                piece.connected = sub.connected
                piece.precedesSameLineBidiPiece = sub.precedesSameLineBidiPiece
            }
            return piece
        }
    }
}

/// The look of a cell that matters when copying with styles.
struct TranscriptCellStyle: Equatable {
    var cell: screen_char_t

    static func == (lhs: TranscriptCellStyle, rhs: TranscriptCellStyle) -> Bool {
        return ScreenCharacterAttributesEqual(lhs.cell, rhs.cell)
    }
}

/// Extracted text, as runs of characters that share a style. Runs from plain
/// extraction have no style.
struct TranscriptText: Equatable {
    struct Run: Equatable {
        var text: String
        var style: TranscriptCellStyle?
    }

    /// No run is empty and no two neighbors have the same style.
    private(set) var runs: [Run]

    init(_ string: String) {
        self.init(runs: [Run(text: string, style: nil)])
    }

    init(runs: [Run]) {
        var merged = [Run]()
        for run in runs where !run.text.isEmpty {
            if let last = merged.last, last.style == run.style {
                merged[merged.count - 1].text += run.text
            } else {
                merged.append(run)
            }
        }
        self.runs = merged
    }

    var string: String {
        return runs.map(\.text).joined()
    }

    var isEmpty: Bool {
        return runs.isEmpty
    }

    func trimmingTrailingWhitespaceAndNewlines() -> TranscriptText {
        var result = runs
        while let last = result.last {
            let trimmed = last.text.it_trimmingTrailingWhitespaceAndNewlines()
            if trimmed.isEmpty {
                result.removeLast()
                continue
            }
            result[result.count - 1].text = trimmed
            break
        }
        return TranscriptText(runs: result)
    }

    func trimmingWhitespaceAndNewlines() -> TranscriptText {
        var result = trimmingTrailingWhitespaceAndNewlines().runs
        while let first = result.first {
            let trimmed = String(first.text.drop { $0.isWhitespace || $0.isNewline })
            if trimmed.isEmpty {
                result.removeFirst()
                continue
            }
            result[0].text = trimmed
            break
        }
        return TranscriptText(runs: result)
    }
}

/// One command in a transcript after extraction.
struct CommandTranscriptEntry: Equatable {
    /// nil when the transcript doesn't include this command.
    var command: TranscriptText?
    /// nil when no output was selected or it was blank.
    var output: TranscriptText?

    init(command: String?, output: String?) {
        self.command = command.map { TranscriptText($0) }
        self.output = output.map { TranscriptText($0) }
    }

    init(extractedCommand: String?, extractedOutput: String?) {
        self.init(extractedCommand: extractedCommand.map { TranscriptText($0) },
                  extractedOutput: extractedOutput.map { TranscriptText($0) })
    }

    /// Normalizes extracted text: the command loses surrounding whitespace
    /// and the output loses trailing blank lines and whitespace.
    init(extractedCommand: TranscriptText?, extractedOutput: TranscriptText?) {
        command = extractedCommand?.trimmingWhitespaceAndNewlines()
        if let output = extractedOutput?.trimmingTrailingWhitespaceAndNewlines(),
           !output.isEmpty {
            self.output = output
        } else {
            output = nil
        }
    }
}

/// Turns styled runs into HTML with the encoder that HTML session logs use.
struct TranscriptHTMLStyler {
    var encoder: HTMLEncoder
    var configuration: HTMLEncoder.Configuration

    /// Styles for the <pre> element: the session's default colors, so text
    /// in an explicit color stays readable on any page.
    var preStyle: String? {
        let colors = [("background-color", Int32(kColorMapBackground)),
                      ("color", Int32(kColorMapForeground))]
        let properties = colors.compactMap { (property, key) -> String? in
            guard let color = encoder.colorMap.color(forKey: key),
                  let formatted = HTMLEncoder.formattedColor(color) else {
                return nil
            }
            return property + ":" + formatted
        }
        return properties.isEmpty ? nil : properties.joined(separator: ";")
    }

    /// Escapes the text of `text`, adding tags for runs that have a style.
    func html(_ text: TranscriptText) -> String {
        return text.runs.map { run in
            let escaped = run.text.escapedForHTML
            guard let style = run.style,
                  let data = escaped.data(using: .utf8) else {
                return escaped
            }
            let encoded = encoder.encode(data,
                                         foreground: style.cell,
                                         background: style.cell,
                                         configuration: configuration)
            return String(data: encoded, encoding: .utf8) ?? escaped
        }.joined()
    }
}

enum TranscriptRenderer {
    /// - Parameter styler: Adds styles to HTML. Without it, HTML has none.
    static func render(_ entries: [CommandTranscriptEntry],
                       options: AdvancedCopyOptions,
                       includeLastNewline: Bool,
                       styler: TranscriptHTMLStyler? = nil) -> String {
        let format: (TranscriptText) -> String
        switch options.format {
        case .plainText, .markdown:
            format = { $0.string }
        case .html:
            format = { text in styler?.html(text) ?? text.string.escapedForHTML }
        }
        var parts = [String]()
        for entry in entries {
            let output = options.includesOutput ? entry.output : nil
            if options.includesCommands, let command = entry.command {
                if !command.isEmpty || !options.skipEmptyCommands {
                    parts.append(format(TranscriptText(options.promptReplacement)) + format(command))
                }
            }
            if let output {
                parts.append(format(output))
            }
        }
        let body = parts.joined(separator: "\n")
        if body.isEmpty {
            return ""
        }
        let newline = includeLastNewline ? "\n" : ""
        switch options.format {
        case .plainText:
            return body + newline
        case .markdown:
            let fence = markdownFence(for: body)
            return fence + infoString(options) + "\n" + body + "\n" + fence + newline
        case .html:
            // Browsers ignore a newline right after <pre>. Markdown renderers
            // pass everything up to </pre> through untouched, even blank lines.
            let style = styler?.preStyle.map { " style='\($0)'" } ?? ""
            return "<pre\(style)>\n" + body + "\n</pre>" + newline
        }
    }

    /// The pasteboard types to copy `text`, which `render` made, as.
    static func pasteboardTypes(for format: AdvancedCopyOptions.Format) -> [NSPasteboard.PasteboardType] {
        switch format {
        case .plainText, .markdown:
            return [.string]
        case .html:
            // The markup as text is for sites that take Markdown, like
            // GitHub. The HTML flavor is for apps that render it, like Mail.
            return [.string, .html]
        }
    }

    /// What to put on the pasteboard as `type`, one of `pasteboardTypes(for:)`,
    /// for `text`, which `render` made.
    static func pasteboardValue(_ text: String, type: NSPasteboard.PasteboardType) -> String {
        if type == .html {
            // Without a charset, some apps read the HTML as Latin-1.
            return "<meta charset='utf-8'>" + text
        }
        return text
    }

    private static func infoString(_ options: AdvancedCopyOptions) -> String {
        switch options.content {
        case .commandsAndOutput:
            return "console"
        case .commandsOnly:
            return "sh"
        case .outputOnly:
            return ""
        }
    }

    /// A run of backticks longer than any in `body`, and at least three, so
    /// the body can't close the fence early.
    private static func markdownFence(for body: String) -> String {
        var longest = 0
        var current = 0
        let backtick = UInt8(ascii: "`")
        for c in body.utf8 {
            if c == backtick {
                current += 1
                longest = max(longest, current)
            } else {
                current = 0
            }
        }
        return String(repeating: "`", count: max(3, longest + 1))
    }
}

private extension String {
    func it_trimmingTrailingWhitespaceAndNewlines() -> String {
        var result = Substring(self)
        while let last = result.last, last.isWhitespace || last.isNewline {
            result.removeLast()
        }
        return String(result)
    }
}
