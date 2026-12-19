//
//  ComposerTextView.swift
//  iTerm2
//
//  Created by George Nachman on 4/1/22.
//

import Foundation
import AppKit

@objc(iTermComposerTextViewDelegate)
protocol ComposerTextViewDelegate: AnyObject {
    @objc(composerTextViewDidFinishWithCancel:) func composerTextViewDidFinish(cancel: Bool)
    @objc(composerTextViewSend:) func composerTextViewSend(string: String)
    @objc(composerTextViewEnqueue:) func composerTextViewEnqueue(string: String)
    @objc(composerTextViewSendToAdvancedPaste:) func composerTextViewSendToAdvancedPaste(content: String)
    @objc(composerTextViewSendControl:) func composerTextViewSendControl(_ control: String)
    @objc(composerTextViewOpenHistoryWithPrefix:forSearch:) func composerTextViewOpenHistory(prefix: String,
                                                                                             forSearch: Bool)
    @objc(composerTextViewSendSubstring:) func composerTextViewSendSubstring(_ string: String)
    @objc(composerTextViewShowCompletions) func composerTextViewShowCompletions()
    @objc(composerTextViewWantsKeyEquivalent:) func composerTextViewWantsKeyEquivalent(_ event: NSEvent) -> Bool
    @objc(composerTextViewPerformFindPanelAction:) func composerTextViewPerformFindPanelAction(_ sender: Any?)
    @objc(composerTextViewClear) func composerTextViewClear()

    // Nil when there is nothing to highlight with, such as a composer with no delegate of its own.
    @objc(composerSyntaxHighlighterForAttributedString:)
    func composerSyntaxHighlighter(textStorage: NSMutableAttributedString) -> SyntaxHighlighting?
    @objc func composerHandleKeyDown(event: NSEvent) -> Bool
    @objc func composerTextViewShouldForwardCopy() -> Bool
    @objc func composerForwardMenuItem(_ menuItem: NSMenuItem)

    // Optional
    @objc(composerTextViewDidResignFirstResponder) optional func composerTextViewDidResignFirstResponder()
    @objc(composerTextViewDidBecomeFirstResponder) optional func composerTextViewDidBecomeFirstResponder()
}

@objc(iTermComposerTextView)
class ComposerTextView: MultiCursorTextView {
    @IBOutlet weak var composerDelegate: ComposerTextViewDelegate?
    // Opt-in (cockpit only). When the composer is switched to rich text
    // so @-mention attachment chips survive editing, this coerces paste
    // to plain text so pasted fonts/colors can't leak in. Default off,
    // so ordinary plain-text composer usage is unaffected.
    @objc var forcePlainTextPaste = false
    // Opt-in (cockpit only). Send each (Opt-Shift-Return) and enqueue each
    // (Opt-Return) extract commands as plain strings and delete them from
    // the text view, which discards @-mention attachment chips. When this
    // is set they behave like Send (Shift-Return) instead, leaving the
    // contents in place for the delegate to read. With a selection, Send
    // delivers all selected text as one substring. Default off.
    @objc var sendEachActsAsSend = false
    @objc private(set) var isSettingSuggestion = false
    @objc private(set) var isDoingSyntaxHighlighting = false
    private let syntaxHighlightingRateLimit = iTermRateLimitedUpdate(name: "Syntax Highlighting Rate Limit",
                                                                     minimumInterval: 0.05)

    // autoMode will be true for auto-composer, in which case it tries to blend in to the terminal
    // by not requiring shift+enter to send, handling certain control characters like a terminal,
    // etc.
    @objc var autoMode = false

    // Bind the undo stack to this text view's lifetime. NSUndoManager holds
    // undo targets unowned(unsafe), so registering text-edit undo on a shared
    // (window) undo manager leaves dangling pointers when the composer, and
    // this text view with it, is deallocated (e.g. when its split pane is
    // closed). The next Undo would then message freed memory and crash.
    private lazy var privateUndoManager = UndoManager()
    override var undoManager: UndoManager? { privateUndoManager }

    private var _suggestion: String?
    private var linkRange: NSRange? = nil
    @objc var suggestion: String? {
        get {
            return _suggestion
        }

        set {
            precondition(!isSettingSuggestion)

            let atEnd = cursorAtEndExcludingSuggestionNonReentrant

            isSettingSuggestion = true
            reallySetSuggestion(newValue, truncate: !atEnd)
            isSettingSuggestion = false
        }
    }
    private enum CompletionState {
        case none
        case thinking(CompletionsWindow)
        case visible(CompletionsWindow)
    }
    private var completionState = CompletionState.none
    private var _completions: [CompletionItem] = []
    private var completions: [CompletionItem] { _completions }
    private var completionsWindowIfVisible: CompletionsWindow? {
        switch completionState {
        case .none, .thinking:
            return nil
        case .visible(let completionsWindow):
            return completionsWindow
        }
    }

    @objc(setCompletions:prefix:)
    func setCompletions(completions: [CompletionItem], prefix: String) {
        DLog("setCompletions(\(completions.count), prefix=\(prefix)) in state \(completionState)")
        var existingWindow: CompletionsWindow?
        switch completionState {
        case .none:
            break
        case .thinking(let thinkingWindow):
            if completions.isEmpty {
                DLog("Hide existing thinking window")
                thinkingWindow.parent?.removeChildWindow(thinkingWindow)
                thinkingWindow.orderOut(nil)
                completionState = .none
            } else {
                DLog("Keep existing thinking window")
                existingWindow = thinkingWindow
            }

        case .visible(let completionsWindow):
            DLog("Hide existing regular window")
            // Even 25-year-old stuff in AppKit is broken. If you call close(), it overreleases it.
            // orderOut appears to dealloc the window without crashing. <3 u macOS
            completionsWindow.parent?.removeChildWindow(completionsWindow)
            completionsWindow.orderOut(nil)
            completionState = .none
        }

        let deduped = completions.withoutDuplicates(by: { item in
            item.value.trimmingCharacters(in: .whitespacesAndNewlines)
        })
        _completions = deduped
        if !deduped.isEmpty {
            showCompletionsWindow(completions: deduped, prefix: prefix, existingWindow: existingWindow)
        }
    }

    @objc
    func startActivityIndicator() {
        switch completionState {
        case .none:
            showCompletionsWindow(completions: nil, prefix: nil, existingWindow: nil)
        case .thinking:
            return
        case .visible(let completionsWindow):
            DLog("Already have a regular mode window")
            showCompletionsWindow(completions: nil, prefix: nil, existingWindow: completionsWindow)
        }
    }

    private func showCompletionsWindow(completions: [CompletionItem]?,
                                       prefix: String?,
                                       existingWindow: CompletionsWindow?) {
        guard let window,
              window.firstResponder == self,
              let selectedRange = multiCursorSelectedRanges.first,
              let layoutManager,
              let textContainer else {
            return
        }

        let glyphRange = layoutManager.glyphRange(
            forCharacterRange: NSRange(location: selectedRange.location, length: 1),
            actualCharacterRange: nil)
        let rectInTextView = layoutManager.boundingRect(forGlyphRange: glyphRange,
                                                in: textContainer)
        let rectInWindow = convert(rectInTextView, to: nil)
        let rectInScreen = window.convertToScreen(rectInWindow)

        if let completions, let prefix {
            let items = completions.map { item in
                let string = item.value
                // A completion's value is the remainder after what the user typed, so the
                // row shows the typed prefix (bold) followed by the remainder. A replacement's
                // value is already the full command that takes the place of the whole line, so
                // it must be shown on its own without the typed prefix in front of it.
                let rowPrefix = item.kind == .aiReplacement ? "" : prefix
                let attributedString = CompletionsWindow.attributedString(font: font!,
                                                                          prefix: rowPrefix,
                                                                          suffix: string)
                let detail = CompletionsWindow.attributedDetail(string: item.detail ?? item.value,
                                                                font: font!)
                return CompletionsWindow.Item(suggestion: string,
                                              attributedString: attributedString,
                                              detail: detail,
                                              kind: item.kind)
            }
            let completionsWindow = {
                if let existingWindow {
                    DLog("Switch existing completions window to regular mode")
                    existingWindow.switchMode(to: .completions(items: items))
                    return existingWindow
                } else {
                    DLog("Create a new completions window in regular mode")
                    return CompletionsWindow(parent: window,
                                             location: rectInScreen,
                                             mode: .completions(items: items))
                }
            }()
            completionsWindow.selectionDidChange = { [weak self] window, suggestion in
                if case .visible(let current) = self?.completionState, current == window {
                    // A replacement is a full command that takes the place of the whole
                    // line; it must not be shown as appended ghost text. It's accepted
                    // via Tab/Return/click, which replaces the editable text instead.
                    if current.selectedItem?.kind == .aiReplacement {
                        self?.suggestion = nil
                    } else {
                        self?.suggestion = suggestion
                    }
                }
            }
            completionsWindow.returnPressed = { [weak self] _ in
                guard let self else {
                    return
                }
                _ = handleReturnInCompletionsWindow()
            }
            completionState = .visible(completionsWindow)
            // The window selects row 0 during construction, before selectionDidChange
            // is wired above, so that initial selection never runs the replacement
            // guard. If the first row is a replacement, clear the inline ghost text the
            // caller set from the non-replacement items so the preview doesn't disagree
            // with the highlighted row. (Leave a non-replacement ghost as-is; the caller
            // chose it deliberately, e.g. the longest common prefix of the file matches.)
            if completionsWindow.selectedItem?.kind == .aiReplacement {
                suggestion = nil
            }
        } else {
            if let existingWindow {
                DLog("Switch existing window to thinking mode")
                existingWindow.switchMode(to: .indicator)
                completionState = .thinking(existingWindow)
            } else {
                DLog("Create a new completions window in thinking mode")
                let thinkingWindow = CompletionsWindow(parent: window,
                                                       location: rectInScreen,
                                                       mode: .indicator)
                completionState = .thinking(thinkingWindow)
            }
        }
        switch completionState {
        case .none:
            break
        case .thinking(let window):
            window.orderFront(nil)
        case .visible(let window):
            window.orderFront(nil)
        }
    }

    private var suggestionRange = NSRange(location: 0, length: 0)

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        isContinuousSpellCheckingEnabled = false
        isGrammarCheckingEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticDataDetectionEnabled = false
        isAutomaticTextReplacementEnabled = false
        smartInsertDeleteEnabled = false
        usesFindBar = true
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(it_selectionDidChange),
                                               name: NSTextView.didChangeSelectionNotification,
                                               object: self)
    }

    @objc
    private func it_selectionDidChange(_ notification: Notification) {
        if !completions.isEmpty && !isSettingSuggestion {
            setCompletions(completions: [], prefix: "")
        }
    }

    open override func paste(_ sender: Any?) {
        if forcePlainTextPaste {
            // Strip pasted fonts/colors/attachments; insert plain text
            // only. Keeps a rich-text-enabled cockpit composer safe.
            if !pasteStrippingAttachmentCharacters(from: NSPasteboard.general) {
                pasteAsPlainText(sender)
            }
            return
        }
        super.paste(sender)
    }

    // Plain text with any attachment characters (U+FFFC, what an
    // @-mention chip becomes as text) removed: pasted without its chip it
    // would be an invisible character in the command.
    static func removingAttachmentCharacters(_ string: String) -> String {
        let attachment: Unicode.Scalar = "\u{FFFC}"  // NSTextAttachment.character
        guard string.unicodeScalars.contains(attachment) else {
            return string
        }
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: string.unicodeScalars.filter { $0 != attachment })
        return String(scalars)
    }

    // If the pasteboard's text holds attachment characters, insert it
    // without them and return true. Otherwise leave the paste to the
    // caller. Internal for testing.
    func pasteStrippingAttachmentCharacters(from pasteboard: NSPasteboard) -> Bool {
        guard let string = pasteboard.string(forType: .string) else {
            return false
        }
        let cleaned = Self.removingAttachmentCharacters(string)
        guard cleaned != string else {
            return false
        }
        guard !cleaned.isEmpty else {
            // Only chips were copied; there's no text to paste, so leave
            // the selection alone rather than deleting it.
            return true
        }
        // Its own undo step, like any paste, not merged into typing.
        breakUndoCoalescing()
        insertText(cleaned, replacementRange: NSRange(location: NSNotFound, length: 0))
        breakUndoCoalescing()
        return true
    }

    // With plain-text paste forced (the cockpit), copy the chips' text
    // form without their attachment characters, so pasting it anywhere
    // doesn't carry an invisible character along.
    open override func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        let wrote = super.writeSelection(to: pboard, types: types)
        if wrote {
            removeAttachmentCharactersIfPlainTextOnly(in: pboard)
        }
        return wrote
    }

    private func removeAttachmentCharactersIfPlainTextOnly(in pboard: NSPasteboard) {
        guard forcePlainTextPaste, let string = pboard.string(forType: .string) else {
            return
        }
        let cleaned = Self.removingAttachmentCharacters(string)
        if cleaned != string {
            pboard.setString(cleaned, forType: .string)
        }
    }

    // Opt-in (cockpit only). Placeholder text drawn when there is no
    // typed command (empty, or only @-mention chips). Default nil, so
    // ordinary composer usage draws nothing extra. Not named
    // placeholderString: that would override NSTextView's own placeholder
    // property, and AppKit would draw a second, wrapped copy whenever the
    // view is empty.
    @objc var composerPlaceholderString: String? {
        didSet { needsDisplay = true }
    }

    // True when the composer holds no typed text (attachment chips and
    // whitespace don't count), so the placeholder should show.
    private var shouldShowPlaceholder: Bool {
        guard let textStorage else { return true }
        let ns = textStorage.string as NSString
        var hasTyped = false
        textStorage.enumerateAttribute(.attachment,
                                       in: NSRange(location: 0, length: textStorage.length),
                                       options: []) { value, range, stop in
            if value == nil,
               !ns.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                hasTyped = true
                stop.pointee = true
            }
        }
        return !hasTyped
    }

    open override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let placeholder = composerPlaceholderString,
              !placeholder.isEmpty,
              shouldShowPlaceholder,
              let layoutManager,
              let textContainer else {
            return
        }
        let placeholderFont = font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize)
        // One line, ending in an ellipsis when it doesn't fit (a long
        // translation in a narrow composer) rather than cut off mid-word.
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [
            .font: placeholderFont,
            .foregroundColor: NSColor.placeholderTextColor,
            .paragraphStyle: paragraphStyle
        ]
        let origin = textContainerOrigin
        // Draw after the last mention chip (so the placeholder follows
        // selected-session tokens), but NOT after typed whitespace —
        // otherwise a stray space would shove the placeholder sideways.
        var lastChipEnd = 0
        if let textStorage {
            textStorage.enumerateAttribute(.attachment,
                                           in: NSRange(location: 0, length: textStorage.length),
                                           options: []) { value, range, _ in
                if value != nil {
                    lastChipEnd = max(lastChipEnd, NSMaxRange(range))
                }
            }
        }
        let point: NSPoint
        if lastChipEnd == 0 {
            point = NSPoint(x: origin.x + textContainer.lineFragmentPadding, y: origin.y)
        } else {
            layoutManager.ensureLayout(for: textContainer)
            let glyphRange = layoutManager.glyphRange(forCharacterRange: NSRange(location: lastChipEnd - 1, length: 1),
                                                      actualCharacterRange: nil)
            let rect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
            point = NSPoint(x: origin.x + rect.maxX + textContainer.lineFragmentPadding,
                            y: origin.y + rect.minY)
        }
        let rightEdge = min(bounds.maxX,
                            origin.x + textContainer.size.width - textContainer.lineFragmentPadding)
        let rect = NSRect(x: point.x,
                          y: point.y,
                          width: max(0, rightEdge - point.x),
                          height: layoutManager.defaultLineHeight(for: placeholderFont))
        (placeholder as NSString).draw(in: rect, withAttributes: attributes)
    }

    @objc
    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let superOk = super.validateMenuItem(menuItem)
        if superOk {
            return true
        }
        if menuItem.action == #selector(copy(_:)) ||
            menuItem.action == #selector(copyWithStyles(_:)) ||
            menuItem.action == #selector(copyWithControlSequences(_:)) ||
            menuItem.action.map({ PTYTextView.advancedCopyActions.contains($0) }) == true {
            return composerDelegate?.composerTextViewShouldForwardCopy() ?? false
        }
        return false
    }

    @objc
    var prefix: NSMutableAttributedString? {
        willSet {
            suggestion = nil
        }
        didSet {
            if let prefix {
                prefix.addAttribute(.promptKey, value: true, range: prefix.wholeRange)
            }
            updatePrefix()
        }
    }

    @objc override func copy(_ sender: Any?) {
        if let menuItem = sender as? NSMenuItem {
            if super.validateMenuItem(menuItem) {
                copyRemovingAttachmentCharacters(sender)
            } else {
                composerDelegate?.composerForwardMenuItem(menuItem)
            }
        } else if sender as? ComposerTextView === self || sender == nil {
            copyRemovingAttachmentCharacters(sender)
        }
    }

    // A copy with several cursors writes the pasteboard directly, not
    // through writeSelection(to:types:), so clean up after it too. Only
    // when this copy wrote the pasteboard, never another app's contents.
    private func copyRemovingAttachmentCharacters(_ sender: Any?) {
        let pasteboard = NSPasteboard.general
        let changeCount = pasteboard.changeCount
        super.copy(sender)
        if pasteboard.changeCount != changeCount {
            removeAttachmentCharactersIfPlainTextOnly(in: pasteboard)
        }
    }


    @objc func copyWithStyles(_ sender: Any) {
        if let menuItem = sender as? NSMenuItem {
            composerDelegate?.composerForwardMenuItem(menuItem)
        }
    }

    @objc func copyWithControlSequences(_ sender: Any) {
        if let menuItem = sender as? NSMenuItem {
            composerDelegate?.composerForwardMenuItem(menuItem)
        }
    }

    // Edit > Copy Special. These copy the terminal's selection, so forward
    // them like the copy methods above. Keep in sync with
    // PTYTextView.advancedCopyActions.
    @objc(copyCommandsAndOutput:)
    func copyCommandsAndOutput(_ sender: Any) {
        forwardMenuItem(sender)
    }

    @objc(copyCommandsAndOutputAsMarkdown:)
    func copyCommandsAndOutputAsMarkdown(_ sender: Any) {
        forwardMenuItem(sender)
    }

    @objc(copyCommandsAndOutputAsHTML:)
    func copyCommandsAndOutputAsHTML(_ sender: Any) {
        forwardMenuItem(sender)
    }

    @objc(copyAsHTML:)
    func copyAsHTML(_ sender: Any) {
        forwardMenuItem(sender)
    }

    @objc(copyCommandsOnly:)
    func copyCommandsOnly(_ sender: Any) {
        forwardMenuItem(sender)
    }

    @objc(copyOutputOnly:)
    func copyOutputOnly(_ sender: Any) {
        forwardMenuItem(sender)
    }

    private func forwardMenuItem(_ sender: Any) {
        if let menuItem = sender as? NSMenuItem {
            composerDelegate?.composerForwardMenuItem(menuItem)
        }
    }

    @objc(stringExcludingPrefixAndSuggestion)
    var stringExcludingPrefixAndSuggestion: String {
        return String(string.substring(utf16Range: rangeExcludingPrefixAndSuggestion))
    }

    var stringExcludingSuggestion: String {
        return String(string.substring(utf16Range: rangeExcludingSuggestion))
    }

    @objc
    var stringExcludingPrefix: String {
        get {
            return String(string.dropFirst(prefix?.string.count ?? 0))
        }
    }

    @objc
    func setStringIncludingPrefix(_ newValue: String) {
        string = newValue
        updatePrefix()
    }

    @objc
    func setStringExcludingPrefix(_ newValue: String) {
        if let existingPrefix = prefix {
            string = existingPrefix.string + newValue
        } else {
            setStringIncludingPrefix(newValue)
        }
    }

    @objc
    var selectedStrings: [String] {
        return multiCursorSelectedRanges.compactMap { range in
            guard let r = Range(range), range.length > 0 else {
                return nil
            }
            return String(string.substring(utf16Range: r))
        }
    }

    @objc
    var hasSelection: Bool {
        return multiCursorSelectedRanges.anySatisfies { $0.length > 0 }
    }

    @objc
    var selectedRangeExcludingPrefix: NSRange {
        let range = selectedRange()
        if range.location == NSNotFound {
            return range
        }
        guard let prefixLength = prefix?.string.count else {
            return range
        }
        return range.shiftedDown(by: prefixLength)
    }

    var rangeExcludingSuggestion: Range<Int> {
        if suggestionRange.length > 0 {
            return 0..<suggestionRange.lowerBound
        } else {
            return 0..<string.count
        }
    }

    var rangeExcludingPrefixAndSuggestion: Range<Int> {
        let lowerBound = prefix?.string.count ?? 0
        if suggestionRange.length > 0 {
            return lowerBound..<suggestionRange.lowerBound
        } else {
            return lowerBound..<string.count
        }
    }

    private func updatePrefix() {
        guard let textStorage else {
            return
        }
        var done = false
        var actions = [() -> ()]()
        textStorage.enumerateAttribute(.promptKey,
                                       in: textStorage.wholeRange,
                                       options: [.reverse],
                                       using: { value, range, _ in
            if value != nil {
                done = true
                if let prefix {
                    actions.append({
                        textStorage.replaceCharacters(in: range, with: prefix)
                    })
                } else {
                    actions.append({
                        textStorage.deleteCharacters(in: range)
                    })
                }
            }
        })
        if !done, let prefix {
            actions.append({
                textStorage.insert(prefix, at: 0)
            })
        }
        for action in actions {
            action()
        }
    }

    @objc
    var prefixColor: NSColor? {
        didSet {
            updatePrefix()
        }
    }

    @objc
    override var textColor: NSColor? {
        didSet {
            guard let mutableAttributedString = self.textStorage else {
                return
            }
            let suggestionKey = NSAttributedString.Key.suggestionKey

            mutableAttributedString.enumerateAttribute(suggestionKey,
                                                       in: NSRange(location: 0,
                                                                   length: mutableAttributedString.length),
                                                       options: []) { value, range, _ in
                let newColor = value != nil ? suggestionTextColor : justTextColor
                mutableAttributedString.addAttribute(.foregroundColor, value: newColor, range: range)
            }
        }
    }

    private var justTextColor: NSColor {
        return textColor ?? .textColor
    }

    private var suggestionTextColor: NSColor {
        return justTextColor.withAlphaComponent(0.5)
    }

    @objc var hasSuggestion: Bool {
        return suggestion != nil
    }

    @objc func acceptSuggestion() {
        textStorage?.setAttributes(typingAttributes, range: suggestionRange)
        setSelectedRange(NSRange(location: suggestionRange.upperBound, length: 0))
        _suggestion = nil
        suggestionRange = NSRange(location: NSNotFound, length: 0)
        doSyntaxHighlighting()
    }

    // The command of the currently selected completion if it is a full-command
    // replacement (i.e. the AI turned a natural-language request into a command),
    // or nil otherwise.
    private var selectedReplacementCommand: String? {
        guard let item = completionsWindowIfVisible?.selectedItem,
              item.kind == .aiReplacement else {
            return nil
        }
        return item.suggestion
    }

    // Replace everything the user typed (the editable region after the prompt) with
    // a full command. Used to accept a replacement suggestion.
    @objc func acceptReplacement(_ command: String) {
        guard let textStorage else {
            return
        }
        if hasSuggestion {
            suggestion = nil
        }
        setCompletions(completions: [], prefix: "")
        let range = NSRange(from: prefixRange.upperBound, to: textStorage.length)
        _ = multiCursorReplaceCharacters(in: range, with: command)
        setSelectedRange(NSRange(location: (self.string as NSString).length, length: 0))
        doSyntaxHighlighting()
    }

    @objc var firstSelectionIsNontrivial: Bool {
        return (multiCursorSelectedRanges.first?.length ?? 0) > 0
    }

    @objc func replaceSelectionOrWholeString(string: String) {
        if multiCursorSelectedRanges.count > 1 || firstSelectionIsNontrivial {
            for range in multiCursorSelectedRanges.reversed() {
                multiCursorReplaceCharacters(in: range, with: string)
            }
        } else {
            let range = NSRange(from: prefixRange.upperBound,
                                to: textStorage?.length ?? prefixRange.upperBound)
            multiCursorReplaceCharacters(in: range,
                                         with: string)
        }
    }

    override func cancelOperation(_ sender: Any?) {
    }

    // Note: deliberately does NOT clear the undo manager when leaving the window.
    // This view owns a private undo manager (see `undoManager` above) whose actions
    // die with the view, so there's no dangling-target risk to guard against, and
    // this view's instance persists across tab switches (which set window == nil),
    // so wiping undo here would throw away history the user still wants.

    override func it_preferredFirstResponder() -> Bool {
        return true
    }

    override func performFindPanelAction(_ sender: Any?) {
        if autoMode {
            if let menuItem = sender as? NSMenuItem {
                switch NSFindPanelAction(rawValue: UInt(menuItem.tag)) {
                case .setFindString:
                    guard let textStorage else {
                        return
                    }
                    let selection = multiCursorSelectedRanges.compactMap { nsrange -> Substring? in
                        guard let range = Range(nsrange) else {
                            return nil
                        }
                        return textStorage.string.substringWithUTF16Range(range)
                    }.joined(separator: "\n")
                    iTermFindPasteboard.sharedInstance().setStringValueUnconditionally(selection)
                    iTermFindPasteboard.sharedInstance().updateObservers(self, internallyGenerated: true)
                    return
                default:
                    break
                }
            }
            composerDelegate?.composerTextViewPerformFindPanelAction(sender)
            return
        }
        if let tag = (sender as? NSMenuItem)?.tag, tag == NSFindPanelAction.selectAll.rawValue {
            window?.makeFirstResponder(self)
        }
        super.performFindPanelAction(sender)
    }

    private func handleReturnInCompletionsWindow() -> Bool {
        if completionsWindowIfVisible != nil {
            if let command = selectedReplacementCommand {
                acceptReplacement(command)
                return true
            }
            if hasSuggestion && suggestionRange.length > 0 {
                setCompletions(completions: [], prefix: "")
                acceptSuggestion()
                return true
            }
        }
        return false
    }

    private struct Action {
        var modifiers: NSEvent.ModifierFlags
        var characters: String
        var selector: Selector?

        // Return true if you handled it and don't want super.keyDown(with:) called.
        var closure: (ComposerTextView, NSEvent) -> (Bool)
    }

    private var completionsActions: [Action] {
        switch completionState {
        case .none, .thinking:
            return []
        case .visible:
            break
        }
        return [
            Action(modifiers: [],
                   characters: String(Unicode.Scalar(NSUpArrowFunctionKey)!),
                   closure: { [weak self] _, _ in
                       self?.completionsWindowIfVisible?.up()
                       return true
                   }),
            Action(modifiers: [],
                   characters: String(Unicode.Scalar(NSDownArrowFunctionKey)!),
                   closure: { [weak self] _, _ in
                       self?.completionsWindowIfVisible?.down()
                       return true
                   }),
            Action(modifiers: [],
                   characters: "\r",
                   closure: { [weak self] _, _ in
                       return self?.handleReturnInCompletionsWindow() ?? false
                   })
        ]
    }

    private let standardActions = [
        Action(modifiers: [.shift], characters: "\r", closure: { textView, _ in
            textView.sendAction()
            return true
        }),
        Action(modifiers: [.shift, .option], characters: "\r", closure: { textView, _ in
            textView.sendEachAction()
            return true
        }),
        Action(modifiers: [.option], characters: "\r", closure: { textView, _ in
            textView.enqueueEachAction()
            return true
        }),
        // Tab
        Action(modifiers: [], characters: "\t", closure: { textView, _ in
            if let command = textView.selectedReplacementCommand {
                textView.acceptReplacement(command)
            } else if textView.hasSuggestion && textView.suggestionRange.length > 0 {
                textView.setCompletions(completions: [], prefix: "")
                textView.acceptSuggestion()
            } else {
                textView.composerDelegate?.composerTextViewShowCompletions()
            }
            return true
        }),
    ]

    private var isEmpty: Bool {
        let proposed = [NSRange(location: 0, length: textStorage?.length ?? 0)]
        let valid = self.valid(ranges: proposed)
        return valid.anySatisfies { range in
            range.length > 0
        }
    }

    private let autoModeActions = [
        Action(modifiers: [], characters: "\r", selector: #selector(insertNewline(_:)), closure: { textView, _ in
            textView.sendAction()
            return true
        }),
        Action(modifiers: [.shift, .option], characters: "\r", closure: { textView, _ in
            textView.sendEachAction()
            return true
        }),
        Action(modifiers: [.option], characters: "\r", closure: { textView, _ in
            textView.enqueueEachAction()
            return true
        }),
        // C-c
        Action(modifiers: [.control], characters: "\u{3}", closure: { textView, event in
            textView.sendKeystroke(event)
            return true
        }),
        // C-d
        Action(modifiers: [.control], characters: "\u{4}", closure: { textView, event in
            guard !textView.isEmpty else {
                // If you press C-d with text present it should do whatever C-D is bound to (normally
                // delete forward).
                return false
            }

            // If the textview is empty then send C-d to the shell, probably killing the session.
            textView.sendKeystroke(event)
            return true
        }),
        // C-l
        Action(modifiers: [.control], characters: "\u{c}", closure: { textView, event in
            textView.composerDelegate?.composerTextViewClear()
            return true
        }),
        // C-r
        Action(modifiers: [.control], characters: "\u{12}", closure: { textView, event in
            textView.selectAll(nil)
            textView.composerDelegate?.composerTextViewOpenHistory(prefix: "", forSearch: true)
            return true
        }),
        // C-u
        Action(modifiers: [.control], characters: "\u{15}", closure: { textView, event in
            textView.selectAll(nil)
            textView.delete(nil)
            return true
        }),
        // Tab
        Action(modifiers: [], characters: "\t", closure: { textView, _ in
            if let command = textView.selectedReplacementCommand {
                textView.acceptReplacement(command)
            } else if textView.hasSuggestion && textView.suggestionRange.length > 0 {
                textView.acceptSuggestion()
            } else {
                textView.composerDelegate?.composerTextViewShowCompletions()
            }
            return true
        }),
    ]

    private var actionsForCurrentMode: [Action] {
        return (autoMode ? autoModeActions : standardActions) + completionsActions
    }

    private func sendAction() {
        suggestion = nil
        if hasSelection {
            let content = string as NSString
            let ranges = multiCursorSelectedRanges.filter { $0.length > 0 }
            if sendEachActsAsSend {
                // The cockpit sends one command per keypress (it re-reads
                // the composer for its target chips), so deliver every
                // selection as a single command, one per line, in
                // document order.
                let joined = ranges.sorted { $0.location < $1.location }
                    .map { content.substring(with: $0) }
                    .joined(separator: "\n")
                composerDelegate?.composerTextViewSendSubstring(joined)
                return
            }
            let strings = ranges.map { content.substring(with: $0) }
            for s in strings.dropLast() {
                composerDelegate?.composerTextViewSendSubstring(s + "\n")
            }
            if let s = strings.last {
                composerDelegate?.composerTextViewSendSubstring(s)
            }
        } else {
            composerDelegate?.composerTextViewDidFinish(cancel: false)
        }
    }

    private func sendEachAction() {
        if sendEachActsAsSend {
            sendAction()
            return
        }
        suggestion = nil
        for command in take() {
            composerDelegate?.composerTextViewSend(string: command)
        }
    }

    private func enqueueEachAction() {
        if sendEachActsAsSend {
            sendAction()
            return
        }
        suggestion = nil
        for command in take() {
            composerDelegate?.composerTextViewEnqueue(string: command)
        }
    }

    private func sendKeystroke(_ event: NSEvent) {
        if let characters = event.characters {
            composerDelegate?.composerTextViewSendControl(characters)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let composerDelegate,
           composerDelegate.composerTextViewWantsKeyEquivalent(event) {
            return true
        }
        // Allow NSTextView to handle it.
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        let pressedEsc = event.characters == "\u{1b}"
        if pressedEsc {
            if suggestion != nil {
                suggestion = nil
                if completions.isEmpty {
                    return
                }
            }
            if completions.isEmpty {
                composerDelegate?.composerTextViewDidFinish(cancel: true)
            } else {
                setCompletions(completions: [], prefix: "")
            }
            return
        }

        let mask: NSEvent.ModifierFlags = [.command, .option, .shift, .control]
        let maskedModifiers = event.it_modifierFlags.intersection(mask)

        let action = actionsForCurrentMode.first { action in
            action.characters == event.characters && action.modifiers == maskedModifiers && action.selector == nil
        }
        if let action, action.closure(self, event) {
            return
        }
        if composerDelegate?.composerHandleKeyDown(event: event) ?? false {
            return
        }
        super.keyDown(with: event)
    }

    override func insertNewline(_ sender: Any?) {
        let mask: NSEvent.ModifierFlags = [.command, .option, .shift, .control]
        let maskedModifiers = iTermApplication.shared().it_modifierFlags.intersection(mask)
        let action = actionsForCurrentMode.first { action in
            return (action.characters == "\r" &&
                    action.modifiers == maskedModifiers &&
                    action.selector == #selector(insertNewline(_:)))
        }
        if let action,
           let event = NSApp.currentEvent,
           action.closure(self, event),
           composerDelegate?.composerHandleKeyDown(event: event) ?? false {
            return
        }
        super.insertNewline(sender)
    }

    private var canMoveUp: Bool {
        return glyphRangeAbove(glyphRange: selectedRange()) != nil
    }

    private var canMoveDown: Bool {
        return glyphRangeBelow(glyphRange: selectedRange()) != nil
    }

    override func moveUp(_ sender: Any?) {
        if cursorAtEndExcludingSuggestion && !canMoveUp && multiCursorSelectedRanges.count <= 1 {
            suggestion = nil
            composerDelegate?.composerTextViewOpenHistory(prefix: stringExcludingPrefix, forSearch: false)
        } else {
            super.moveUp(sender)
        }
    }

    override func moveDown(_ sender: Any?) {
        if cursorAtEndExcludingSuggestion && !canMoveDown && multiCursorSelectedRanges.count <= 1 {
            suggestion = nil
            composerDelegate?.composerTextViewOpenHistory(prefix: stringExcludingPrefix, forSearch: false)
        } else {
            super.moveDown(sender)
        }
    }

    private func withoutPrefix<T>(_ closure: () throws -> (T)) rethrows -> T {
        let saved = prefix
        prefix = nil
        defer {
            prefix = saved
        }
        return try closure()
    }

    private func take() -> [String] {
        withoutPrefix {
            return Array(multiCursorSelectedRanges.reversed().compactMap {
                take(range: $0)
            }.reversed())
        }
    }

    // Extracts the command intersecting `range`, removes it from the textview, and returns it.
    // Returns nil if the range is invalid.
    // range: A glyph range.
    private func take(range: NSRange) -> String? {
        guard let layoutManager, let textStorage else {
            return nil
        }
        let string = textStorage.string as NSString
        let stringToTake: String
        var rangeToTake: NSRange
        if range.length > 0 {
            stringToTake = string.substring(with: range)
            rangeToTake = range
        } else {
            let characterIndex = layoutManager.characterRange(forGlyphRange: range,
                                                               actualGlyphRange: nil)
            guard let tuple = characterRangeOfCommand(
                atCharacterIndex: characterIndex.location) else {
                return nil
            }
            (rangeToTake, _) = tuple
            stringToTake = string.substring(with: rangeToTake)
        }
        safelyReplaceCharacters(in: rangeToTake, with: "")
        return stringToTake
    }

    override func becomeFirstResponder() -> Bool {
        composerDelegate?.composerTextViewDidBecomeFirstResponder?()
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        composerDelegate?.composerTextViewDidResignFirstResponder?()
        setCompletions(completions: [], prefix: "")
        return super.resignFirstResponder()
    }

    override func mouseExited(with event: NSEvent) {
        updateLink(with: event)
        super.mouseExited(with: event)
    }

    override func mouseEntered(with event: NSEvent) {
        updateLink(with: event)
        super.mouseEntered(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        updateLink(with: event)
        super.mouseMoved(with: event)
    }

    private func url(for command: String) -> URL {
        return CommandExplainer.instance.newURL(for: command, window: self.window)
    }

    private func updateLink(with event: NSEvent) {
        if event.modifierFlags.intersection([.command, .shift, .control, .option]) != [.command] {
            removeLink()
            return
        }

        // Set link if over a command.
        let point = convert(event.locationInWindow, from: nil)
        if let (range, command) = characterRangeOfCommand(at: point) {
            if range != linkRange {
                removeLink()
                makeLink(range, url: url(for: command))
            }
        } else {
            removeLink()
        }
    }

    override func flagsChanged(with event: NSEvent) {
        updateLink(with: event)
        super.flagsChanged(with: event)
    }

    private func makeLink(_ range: NSRange, url: URL) {
        textStorage?.addAttribute(.link, value: url, range: range)
        linkRange = range
        NSCursor.pointingHand.push()
    }

    private func removeLink() {
        guard let textStorage else {
            return
        }
        if let range = linkRange {
            NSCursor.pop()
            let safeRange = range.intersection(NSRange(location: 0,
                                                       length: (textStorage.string as NSString).length))
            if let safeRange = safeRange, safeRange.length > 0 {
                textStorage.removeAttribute(.link, range: safeRange)
            }
            linkRange = nil
        }
    }

    private func characterRangeOfCommand(at point: NSPoint) -> (NSRange, String)? {
        guard let layoutManager, let textContainer else {
            return nil
        }
        let characterIndex = layoutManager.characterIndex(
            for: point,
            in: textContainer,
            fractionOfDistanceBetweenInsertionPoints: nil)
        let glyphIndex = layoutManager.glyphIndexForCharacter(at: characterIndex)
        let boundingRect = layoutManager.lineFragmentUsedRect(forGlyphAt: glyphIndex, effectiveRange: nil)
        if !boundingRect.contains(point) {
            return nil
        }
        return characterRangeOfCommand(atCharacterIndex: characterIndex)
    }

    // Internal for testing.
    func characterRangeOfCommand(atCharacterIndex unsafeIndex: Int) -> (NSRange, String)? {
        guard let textStorage else {
            return nil
        }
        // The index can be past the end: it was computed with the prefix and the suggestion in
        // the text, and removing the prefix (in the recursive call below) also removes the
        // suggestion. Neither is a command.
        if unsafeIndex < 0 || unsafeIndex > textStorage.length {
            return nil
        }
        if let prefixLength = prefix?.string.utf16.count, prefixLength > 0 {
            if unsafeIndex < prefixLength {
                return nil
            }
            if let (_range, string) = withoutPrefix({
                return characterRangeOfCommand(atCharacterIndex: unsafeIndex - prefixLength)
            }) {
                var range = _range
                range.location += prefixLength
                return (range, string)
            } else {
                return nil
            }
        }
        var characterIndex = unsafeIndex

        // This dense chunk of code finds the range of the command under the cursor, chasing down
        // backslash-newline continuations and noting the index of characters (like backslashes)
        // that shouldn't be included in a query to explainshell.
        var spanningRange: NSRange? = nil
        var characterIndexesToDrop = Set<Int>()
        // Search forwards
        while true {
            let string = (textStorage.string as NSString)
            let paragraphRange = string.paragraphRange(for: NSRange(location: characterIndex, length: 0))
            if paragraphRange.location == NSNotFound || paragraphRange.length == 0 {
                return nil
            }
            if spanningRange == nil {
                spanningRange = paragraphRange
            } else {
                spanningRange = NSRange(from: spanningRange!.location,
                                        to: paragraphRange.upperBound)
            }
            if spanningRange?.upperBound == string.length {
                break
            }
            let paragraph = string.substring(with: paragraphRange)
            let command = paragraph.trimmingTrailingNewline
            if !command.hasSuffix("\\") {
                break
            }
            characterIndexesToDrop.insert(paragraphRange.location + (command as NSString).length - 1)
            let newlineRange = (paragraph as NSString).rangeOfCharacter(from: .newlines)
            if newlineRange.location != NSNotFound {
                characterIndexesToDrop.insert(paragraphRange.location + newlineRange.location)
            }
            // Found a trailing backslash so add the next paragraph.
            characterIndex = paragraphRange.upperBound
        }
        // Search backwards
        if let suffixRange = spanningRange, suffixRange.location > 0 {
            characterIndex = max(0, suffixRange.location - 1)
            while spanningRange!.location > 0 {
                let string = (textStorage.string as NSString)
                let paragraphRange = string.paragraphRange(for: NSRange(location: characterIndex, length: 0))
                if paragraphRange.location == NSNotFound || paragraphRange.length == 0 {
                    return nil
                }
                let paragraph = string.substring(with: paragraphRange)
                let command = paragraph.trimmingTrailingNewline
                if !command.hasSuffix("\\") {
                    // This paragraph above the cursor does not end in a continuation so don't
                    // include it.
                    break
                }
                characterIndexesToDrop.insert(paragraphRange.location + (command as NSString).length - 1)
                let newlineRange = (paragraph as NSString).rangeOfCharacter(from: .newlines)
                if newlineRange.location != NSNotFound {
                    characterIndexesToDrop.insert(paragraphRange.location + newlineRange.location)
                }
                spanningRange = NSRange(from: paragraphRange.location,
                                        to: spanningRange!.upperBound)
                characterIndex = max(0, paragraphRange.location - 1)
            }
        }
        guard let spanningRange = spanningRange else {
             return nil
        }

        var rangeExcludingSuggestion = NSRange(location: spanningRange.location, length: 0)
        textStorage.enumerateAttributes(in: spanningRange) { attributes, range, stop in
            if attributes[NSAttributedString.Key.suggestionKey] != nil {
                // Reached the start of the suggestion.
                stop.pointee = ObjCBool(true)
                return
            }
            rangeExcludingSuggestion = NSRange(from: spanningRange.location,
                                               to: range.upperBound)
        }
        // Remove line continuation backslashes.
        let temp = ((textStorage.string as NSString).substring(with: rangeExcludingSuggestion) as NSString).mutableCopy() as! NSMutableString
        for index in characterIndexesToDrop.sorted().reversed() {
            let relativeIndex = index - rangeExcludingSuggestion.location
            guard relativeIndex < temp.length else {
                continue
            }
            temp.replaceCharacters(in: NSRange(location: relativeIndex, length: 1), with: " ")
        }
        return (rangeExcludingSuggestion, temp as String)
    }

    private func attributedString(for suggestion: String) -> NSAttributedString {
        var attributes = self.typingAttributes
        attributes[.foregroundColor] = suggestionTextColor
        attributes[NSAttributedString.Key.suggestionKey] = true
        return NSAttributedString(string: suggestion, attributes: attributes)
    }

    private func attributedString(from suggestion: String) -> NSAttributedString {
        return NSAttributedString(string: suggestion, attributes: typingAttributes)
    }

    private var cursorAtEnd: Bool {
        guard let textStorage else {
            return false
        }
        let endLocation = textStorage.string.count
        return multiCursorSelectedRanges.anySatisfies { range in
            range.location == endLocation
        }
    }

    private var cursorAtEndExcludingSuggestionNonReentrant: Bool {
        guard let textStorage else {
            return false
        }
        guard let _suggestion else {
            return cursorAtEnd
        }
        let endLocation = textStorage.string.count - (_suggestion as NSString).length
        return multiCursorSelectedRanges.anySatisfies { range in
            range.location >= endLocation
        }
    }

    private var cursorAtEndExcludingSuggestion: Bool {
        guard let saved = suggestion else {
            return cursorAtEnd
        }
        suggestion = nil
        defer {
            suggestion = saved
        }
        return cursorAtEnd
    }

    private func reallySetSuggestion(_ suggestion: String?, truncate: Bool) {
        guard let textStorage else {
            return
        }
        if truncate, let suggestion, suggestion.contains(" ") {
            let truncated = suggestion.substringUpToFirstSpace
            if truncated.isEmpty {
                reallySetSuggestion(nil, truncate: true)
            } else {
                reallySetSuggestion(String(truncated), truncate: true)
            }
            return
        }
        if let suggestion = suggestion {
            if hasSuggestion {
                // Replace existing suggestion with a different one.
                textStorage.replaceCharacters(in: suggestionRange,
                                              with: attributedString(for: suggestion))
                _suggestion = suggestion
                suggestionRange = NSRange(location: suggestionRange.location,
                                          length: (suggestion as NSString).length);
                setSelectedRange(NSRange(location: suggestionRange.location, length: 0))
                return;
            }

            // Didn't have suggestion before but will have one now
            let location = selectedRange().upperBound
            textStorage.replaceCharacters(in: NSRange(location: location, length: 0),
                                          with: attributedString(for: suggestion))
            _suggestion = suggestion
            suggestionRange = NSRange(location: location, length: (suggestion as NSString).length)
            setSelectedRange(NSRange(location: suggestionRange.location, length: 0))
            return
        }

        if !hasSuggestion {
            return;
        }

        // Remove existing suggestion:
        // 1. Find the ranges of suggestion-looking text by examining the color.
        let temp = self.attributedString()
        var rangesToRemove = [NSRange]()
        temp.enumerateAttribute(NSAttributedString.Key.suggestionKey,
                                in: NSRange(location: 0, length: temp.length),
                                options: [.reverse]) { value, range, _ in
            if value != nil {
                rangesToRemove.append(range)
            }
        }

        // 2. Delete those ranges, adjusting the cursor location as needed to keep it in the same place.
        var selectedRange = self.selectedRange()
        for range in rangesToRemove {
            selectedRange = selectedRange.minus(range)
            textStorage.deleteCharacters(in: range)
        }

        // 3. Position the cursor and clean up internal state.
        self.selectedRange = selectedRange
        _suggestion = nil
        suggestionRange = NSRange(location: NSNotFound, length: 0)
    }

    @objc
    func doSyntaxHighlighting() {
        syntaxHighlightingRateLimit.performRateLimitedBlock { [weak self] in
            self?.reallyDoSyntaxHighlighting()
        }
    }

    private func reallyDoSyntaxHighlighting() {
        guard let textStorage else {
            return
        }
        isDoingSyntaxHighlighting = true
        composerDelegate?.composerSyntaxHighlighter(
            textStorage: textStorage)?.highlight(
                range: NSRange(rangeExcludingPrefixAndSuggestion))
        isDoingSyntaxHighlighting = false
    }

    private var prefixLength: Int {
        return prefix?.string.utf16.count ?? 0
    }

    private var prefixRange: NSRange {
        NSRange(location: 0, length: prefixLength)
    }

    override func valid(ranges: [NSRange]) -> [NSRange] {
        // Ensure no part of the prefix is selected
        var modifiedRanges = ranges.compactMap { charRange -> NSRange? in
            if charRange.location > prefixLength {
                return charRange
            }
            let end = charRange.location + charRange.length
            if end < prefixLength {
                return nil
            }
            return NSRange(prefixLength..<end)
        }
        if modifiedRanges.isEmpty && !ranges.isEmpty {
            // If there are none then it must have removed all of them for being in the prefix.
            modifiedRanges = [NSRange(from: prefixLength, to: prefixLength)]
        }
        return modifiedRanges
    }

    override func setSelectedRanges(_ ranges: [NSValue],
                                    affinity: NSSelectionAffinity,
                                    stillSelecting stillSelectingFlag: Bool) {

        // Ensure no part of the prefix is selected
        let modifiedRanges = valid(ranges: ranges.map { $0.rangeValue }).map { NSValue(range: $0) }
        super.setSelectedRanges(modifiedRanges,
                                affinity: affinity,
                                stillSelecting: stillSelectingFlag)
    }

    override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool {
        if let affected = Range(affectedCharRange), let prefixRange = Range(self.prefixRange), affected.overlaps(prefixRange) {
            return false
        }
        return super.shouldChangeText(in: affectedCharRange, replacementString: replacementString)
    }
}

extension NSRange {
    // Return lhs - rhs. We are deleting text in rhs and need to return a new value that refers to the
    // same characters as lhs does before the deletion.
    func minus(_ rhs: NSRange) -> NSRange {
        if rhs.length == 0 {
            return self
        }
        if rhs.location >= upperBound {
            // All of lhs is before rhs, so do nothing.
            return self
        }
        if location >= rhs.upperBound {
            // All of lhs is after rhs, so shift it back by rhs.
            return NSRange(location: location - rhs.length, length: length)
        }
        if length == 0 {
            // We know that lhs.location > rhs.location, lhs.location < max(rhs).
            // xxxxxxxxxxx
            //  |--rhs--|
            //   ???????   lhs is somewhere in here and of length 0.
            return NSRange(location: rhs.location, length: 0)
        }
        let inter = intersection(rhs)!
        precondition(inter.length > 0)
        if self == inter {
            // Remove all of lhs.
            return NSRange(location: rhs.location, length: 0)
        }
        if location == inter.location {
            // Remove prefix of lhs but not the whole thing.
            return NSRange(location: location, length: length - inter.length);
        }
        // Remove starting in middle of lhs.
        return NSRange(location: location, length: length - inter.length);
    }
}


extension NSEvent.ModifierFlags: @retroactive Hashable {

}

extension String {
    var substringUpToFirstSpace: Substring {
        guard let index = self.firstIndex(of: " ") else {
            return Substring(self)
        }
        return self[..<index]
    }
}

extension NSAttributedString.Key {
    static let suggestionKey = NSAttributedString.Key(rawValue: "com.googlecode.iterm2.ComposerTextView.suggestionKey")
    static let promptKey = NSAttributedString.Key(rawValue: "com.googlecode.iterm2.ComposerTextView.promptKey")
}

extension NSAttributedString {
    var wholeRange: NSRange { NSRange(location: 0, length: length) }
}

extension String {
    func index(fromUtf16 i: Int) -> Index? {
        let utf16ViewIndex = self.utf16.index(self.utf16.startIndex, offsetBy: i)
        return String.Index(utf16ViewIndex, within: self)
    }

    func substring(utf16Range: Range<Int>) -> Substring {
        guard let start = index(fromUtf16: utf16Range.lowerBound),
              let end = index(fromUtf16: utf16Range.upperBound) else {
            return Substring()
        }
        return self[start..<end]
    }
}
