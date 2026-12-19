//
//  CommandTranscriptExtractor.swift
//  iTerm2SharedARC
//
//  Extracts a transcript planned by TranscriptPlanner. Each piece goes
//  through the ordinary selection extractor, so wrapped lines, bidi and
//  whitespace trimming behave exactly as they do for Copy. HTML uses the
//  attributed-string extractor to learn the style of each cell.
//

import Foundation

final class CommandTranscriptExtractor {
    private enum PieceExtractor {
        case plain(StringSelectionExtractor)
        case styled(AttributedStringSelectionExtractor)

        var extractor: SelectionExtractor {
            switch self {
            case .plain(let extractor):
                return extractor
            case .styled(let extractor):
                return extractor
            }
        }
    }

    private enum CommandPart {
        /// Every cell of the command was excluded.
        case empty
        case extractor(PieceExtractor)
    }

    private struct Part {
        var command: CommandPart?
        var output: PieceExtractor?
    }

    private let parts: [Part]
    private let options: AdvancedCopyOptions
    private let styler: TranscriptHTMLStyler?
    private let includeLastNewline: Bool
    private let canceled = MutableAtomicObject(false)
    private let current = MutableAtomicObject<SelectionExtractor?>(nil)

    /// Must be called on the main thread. Captures the commands from `source`
    /// before the caller took `snapshot`, so that the two agree.
    ///
    /// - Parameters:
    ///   - selection: Must have a delegate.
    ///   - commands: From CommandTranscriptSource.
    ///   - extractorOptions: Options for each piece's extractor. Whether to
    ///     add a final newline is taken from here.
    ///   - styler: Adds styles to HTML. Ignored for other formats. Without
    ///     it, HTML is unstyled.
    init?(selection: iTermSelection,
          commands: [TranscriptCommand],
          snapshot: TerminalContentSnapshot,
          extractorOptions: iTermSelectionExtractorOptions,
          options: AdvancedCopyOptions,
          styler: TranscriptHTMLStyler? = nil) {
        guard let delegate = selection.delegate else {
            return nil
        }
        self.options = options
        let styler = options.format == .html ? styler : nil
        self.styler = styler
        includeLastNewline = extractorOptions.contains(.copyLastNewline)
        // Each piece is joined to the next by the renderer, which decides
        // about newlines itself.
        let pieceOptions = extractorOptions.subtracting(.copyLastNewline)
        let width = delegate.selectionViewportWidth()

        func makeExtractor(_ selection: iTermSelection) -> PieceExtractor? {
            if styler != nil {
                return AttributedStringSelectionExtractor(selection: selection,
                                                          snapshot: snapshot,
                                                          options: pieceOptions,
                                                          maxBytes: -1,
                                                          minimumLineNumber: 0).map { .styled($0) }
            }
            return StringSelectionExtractor(selection: selection,
                                            snapshot: snapshot,
                                            options: pieceOptions,
                                            maxBytes: -1,
                                            minimumLineNumber: 0).map { .plain($0) }
        }
        func makeExtractor(_ subs: [iTermSubSelection]) -> PieceExtractor? {
            if subs.isEmpty {
                return nil
            }
            let pieceSelection = iTermSelection()
            pieceSelection.delegate = delegate
            pieceSelection.add(subs)
            return makeExtractor(pieceSelection)
        }

        let subs = selection.allSubSelections
        if Self.isColumnar(selection) {
            // A box can't be split at command boundaries. Copy it as output.
            // Only Copy as HTML, which keeps prompts, is offered for one.
            DLog("Box selection: copy as output")
            guard let extractor = makeExtractor(selection) else {
                return nil
            }
            parts = [Part(command: nil, output: extractor)]
            return
        }
        // Without commands, the whole selection is copied as it appears.
        let plan = TranscriptPlanner.plan(commands: options.keepPrompts ? [] : commands,
                                          selected: subs,
                                          width: width)
        DLog("Planned \(plan.count) transcript entries from \(commands.count) commands")
        parts = plan.map { entry in
            var part = Part(command: nil, output: makeExtractor(entry.output))
            if let cells = entry.command {
                part.command = makeExtractor(cells).map { .extractor($0) } ?? .empty
            }
            return part
        }
    }

    /// Whether `selection` is a box or limited to columns. Such a selection
    /// can't be split at command boundaries.
    static func isColumnar(_ selection: iTermSelection) -> Bool {
        let width = selection.delegate?.selectionViewportWidth() ?? 0
        return selection.allSubSelections.contains { sub in
            // Word and line selections often carry a window spanning every
            // column, which doesn't limit them.
            let window = sub.absRange.columnWindow
            let hasWindow = window.length > 0 && (window.location > 0 || window.length < width)
            return sub.selectionMode == .kiTermSelectionModeBox ||
                sub.originatedFromBoxSelection ||
                hasWindow
        }
    }

    /// Whether copying `selection` with `options` would produce anything.
    /// Plans without extracting, so it's cheap enough for menu validation.
    /// Unless prompts are kept, false when `promptsFound` is false (there is
    /// no telling commands from output), for a box or column selection, and
    /// for a selection that touches only prompts.
    static func wouldCopyAnything<Commands: Sequence>(selection: iTermSelection,
                                                      commands: Commands,
                                                      promptsFound: Bool,
                                                      options: AdvancedCopyOptions) -> Bool
    where Commands.Element == TranscriptCommand {
        guard selection.hasSelection, let delegate = selection.delegate else {
            return false
        }
        if options.keepPrompts {
            return true
        }
        if !promptsFound || isColumnar(selection) {
            return false
        }
        // Lazy, so this usually stops at the first command.
        let entries = TranscriptPlanner.entries(commands: commands,
                                                selected: selection.allSubSelections,
                                                width: delegate.selectionViewportWidth())
        return entries.contains { entry in
            if options.includesOutput && !entry.output.isEmpty {
                return true
            }
            guard options.includesCommands, let cells = entry.command else {
                return false
            }
            return !cells.isEmpty || !options.skipEmptyCommands
        }
    }

    /// Returns nil if canceled. May be called on any thread.
    func extract() -> String? {
        var entries = [CommandTranscriptEntry]()
        for part in parts {
            var command: TranscriptText?
            switch part.command {
            case .none:
                break
            case .empty:
                command = TranscriptText("")
            case .extractor(let extractor):
                guard let text = run(extractor) else {
                    return nil
                }
                command = text
            }
            var output: TranscriptText?
            if let extractor = part.output {
                guard let text = run(extractor) else {
                    return nil
                }
                output = text
            }
            entries.append(CommandTranscriptEntry(extractedCommand: command, extractedOutput: output))
        }
        return TranscriptRenderer.render(entries,
                                         options: options,
                                         includeLastNewline: includeLastNewline,
                                         styler: styler)
    }

    func cancel() {
        canceled.set(true)
        current.value?.cancel()
    }

    private func run(_ piece: PieceExtractor) -> TranscriptText? {
        if canceled.value {
            return nil
        }
        let extractor = piece.extractor
        current.set(extractor)
        defer {
            current.set(nil)
        }
        // cancel() may have run before current was set.
        if canceled.value {
            return nil
        }
        let value: TranscriptText
        switch piece {
        case .plain(let extractor):
            value = TranscriptText(extractor.extract() as String)
        case .styled(let extractor):
            value = Self.styledText(extractor)
        }
        return extractor.canceled ? nil : value
    }

    private static let styleKey = NSAttributedString.Key("iTermTranscriptCellStyle")

    private static func styledText(_ extractor: AttributedStringSelectionExtractor) -> TranscriptText {
        // Neighboring cells usually share a style, so reuse the last box
        // rather than allocate one per character.
        var last: CellStyleBox?
        let attributed = extractor.extract { c, _, _ in
            let style = TranscriptCellStyle(cell: c)
            if let last, last.style == style {
                return [styleKey: last]
            }
            let box = CellStyleBox(style)
            last = box
            return [styleKey: box]
        }
        var runs = [TranscriptText.Run]()
        let string = attributed.string as NSString
        attributed.enumerateAttribute(styleKey,
                                      in: NSRange(location: 0, length: attributed.length)) { value, range, _ in
            runs.append(TranscriptText.Run(text: string.substring(with: range),
                                           style: (value as? CellStyleBox)?.style))
        }
        return TranscriptText(runs: runs)
    }

    /// Extracts on the selection queue.
    func promise(allowEmpty: Bool) -> iTermRenegablePromise<NSString> {
        return iTermRenegablePromise<NSString> { seal in
            SelectionPromise.queue.async {
                guard let value = self.extract() else {
                    seal.rejectWithDefaultError()
                    return
                }
                if value.isEmpty && !allowEmpty {
                    seal.rejectWithDefaultError()
                    return
                }
                seal.fulfill(value as NSString)
            }
        } renege: {
            self.cancel()
        }
    }
}

/// Lets NSAttributedString merge neighboring cells that look the same.
private final class CellStyleBox: NSObject {
    let style: TranscriptCellStyle

    init(_ style: TranscriptCellStyle) {
        self.style = style
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? CellStyleBox else {
            return false
        }
        return style == other.style
    }

    override var hash: Int {
        let cell = style.cell
        var hasher = Hasher()
        hasher.combine(cell.foregroundColor)
        hasher.combine(cell.backgroundColor)
        hasher.combine(cell.bold)
        hasher.combine(cell.italic)
        hasher.combine(cell.underline)
        return hasher.finalize()
    }
}
