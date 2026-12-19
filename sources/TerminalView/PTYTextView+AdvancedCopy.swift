//
//  PTYTextView+AdvancedCopy.swift
//  iTerm2SharedARC
//
//  Edit > Copy Special. See CommandTranscript.swift.
//

import AppKit

@objc
extension PTYTextView {
    @IBAction
    @objc(copyCommandsAndOutput:)
    func copyCommandsAndOutput(_ sender: Any?) {
        advancedCopy(options: .commandsAndOutput)
    }

    @IBAction
    @objc(copyCommandsAndOutputAsMarkdown:)
    func copyCommandsAndOutputAsMarkdown(_ sender: Any?) {
        advancedCopy(options: .markdown)
    }

    @IBAction
    @objc(copyCommandsAndOutputAsHTML:)
    func copyCommandsAndOutputAsHTML(_ sender: Any?) {
        advancedCopy(options: .html)
    }

    @IBAction
    @objc(copyAsHTML:)
    func copyAsHTML(_ sender: Any?) {
        advancedCopy(options: .htmlWithPrompts)
    }

    @IBAction
    @objc(copyCommandsOnly:)
    func copyCommandsOnly(_ sender: Any?) {
        advancedCopy(options: .commandsOnly)
    }

    @IBAction
    @objc(copyOutputOnly:)
    func copyOutputOnly(_ sender: Any?) {
        advancedCopy(options: .outputOnly)
    }
}

extension PTYTextView {
    private static let advancedCopyOptions: [Selector: AdvancedCopyOptions] = [
        #selector(copyCommandsAndOutput(_:)): .commandsAndOutput,
        #selector(copyCommandsAndOutputAsMarkdown(_:)): .markdown,
        #selector(copyCommandsAndOutputAsHTML(_:)): .html,
        #selector(copyAsHTML(_:)): .htmlWithPrompts,
        #selector(copyCommandsOnly(_:)): .commandsOnly,
        #selector(copyOutputOnly(_:)): .outputOnly
    ]

    /// ComposerTextView forwards these to the terminal too.
    static let advancedCopyActions = Set(advancedCopyOptions.keys)

    /// Returns nil if `item` is not an Advanced Copy item.
    func validateAdvancedCopy(menuItem item: NSMenuItem) -> Bool? {
        guard let action = item.action, let options = Self.advancedCopyOptions[action] else {
            return nil
        }
        return canAdvancedCopy(options: options)
    }

    private func canAdvancedCopy(options: AdvancedCopyOptions) -> Bool {
        if anyPortholeHasSelection {
            return true
        }
        if selection.hasSelection {
            // Validation runs often, so read the marks without waiting for
            // the mutation thread.
            return CommandTranscriptExtractor.wouldCopyAnything(
                selection: selection,
                commands: transcriptCommands(for: selection, options: options, tidy: false),
                promptsFound: transcriptPromptsFound,
                options: options)
        }
        return delegate?.textViewSelectedCommandMark() != nil
    }

    private var transcriptPromptsFound: Bool {
        return (dataSource as? CommandTranscriptSource)?.hasTranscriptPrompts ?? false
    }

    /// The text selection, or else the command selected with Cmd-click.
    private func advancedCopySelection() -> iTermSelection? {
        if selection.hasSelection {
            return selection
        }
        if let mark = delegate?.textViewSelectedCommandMark() {
            return selectionForCommandAndOutput(ofMark: mark)
        }
        return nil
    }

    /// Must be called before taking the snapshot. Both read main-thread
    /// state, so they agree.
    private func transcriptCommands(for selection: iTermSelection,
                                    options: AdvancedCopyOptions,
                                    tidy: Bool) -> AnyIterator<TranscriptCommand> {
        guard !options.keepPrompts,
              let source = dataSource as? CommandTranscriptSource,
              let lineRange = Self.absLineRange(of: selection) else {
            return AnyIterator { nil }
        }
        return source.transcriptCommands(absLineRange: lineRange, tidy: tidy)
    }

    func advancedCopy(options: AdvancedCopyOptions) {
        DLog("Advanced copy with \(options)")
        if anyPortholeHasSelection {
            // A porthole holds a file or command output, not prompts, so copy
            // it as Copy would.
            copyFromPortholeAsPlainText()
            return
        }
        guard let selection = advancedCopySelection(), let dataSource else {
            DLog("Nothing to copy")
            return
        }
        let commands = Array(transcriptCommands(for: selection, options: options, tidy: true))
        // The Composer forwards these actions without validating them.
        guard CommandTranscriptExtractor.wouldCopyAnything(selection: selection,
                                                           commands: commands,
                                                           promptsFound: transcriptPromptsFound,
                                                           options: options) else {
            DLog("Not available for this selection")
            NSSound.beep()
            return
        }
        guard let snapshot = dataSource.snapshotDataSource() as? TerminalContentSnapshot,
              let extractor = CommandTranscriptExtractor(selection: selection,
                                                         commands: commands,
                                                         snapshot: snapshot,
                                                         extractorOptions: commonSelectionOptions(),
                                                         options: options,
                                                         styler: htmlStyler()) else {
            DLog("Failed to create extractor")
            return
        }
        // Removing prompts can leave nothing. Copying that would empty the
        // pasteboard, so beep instead.
        let promise = extractor.promise(allowEmpty: false)
        let types = TranscriptRenderer.pasteboardTypes(for: options.format)
        if selectionIsBig(selection) {
            // Objective-C generics are erased at runtime, so this only changes the static type.
            AsyncSelectionProvider.copy(unsafeBitCast(promise, to: iTermRenegablePromise<AnyObject>.self),
                                        types: types) { value, type in
                // Both types are read as UTF-8 data.
                (value as? String).map { Data(TranscriptRenderer.pasteboardValue($0, type: type).utf8) }
            }
            return
        }
        AsyncSelectionProvider.currentProvider?.cancel()
        guard let string = promise.wait().maybeFirst as String? else {
            DLog("Extraction produced nothing")
            NSSound.beep()
            return
        }
        // copyString declares the string type and saves it to the history.
        guard copyString(string) else {
            return
        }
        let others = types.filter { $0 != .string }
        if others.isEmpty {
            return
        }
        let pasteboard = NSPasteboard.general
        pasteboard.addTypes(others, owner: nil)
        for type in others {
            pasteboard.setString(TranscriptRenderer.pasteboardValue(string, type: type), forType: type)
        }
    }

    private func htmlStyler() -> TranscriptHTMLStyler {
        let configuration = HTMLEncoder.Configuration(useCustomBoldColor: useCustomBoldColor,
                                                      brightenBold: brightenBold,
                                                      includeTimestamp: false)
        return TranscriptHTMLStyler(encoder: HTMLEncoder(colorMap: colorMap),
                                    configuration: configuration)
    }

    private static func absLineRange(of selection: iTermSelection) -> ClosedRange<Int64>? {
        let ranges = selection.allSubSelections.map { $0.absRange.coordRange }
        guard let first = ranges.map({ $0.start.y }).min(),
              let last = ranges.map({ $0.end.y }).max(),
              first <= last else {
            return nil
        }
        return first...last
    }
}
