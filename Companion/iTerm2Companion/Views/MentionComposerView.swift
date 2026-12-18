//
//  MentionComposerView.swift
//  iTerm2 Companion
//
//  The conversation's message input field. It is a UITextView (not a SwiftUI
//  TextField) so an inserted @-mention can be an atomic NSTextAttachment
//  token, drawn as a link-blue terminal glyph plus name that selects and
//  deletes as one entity, exactly like the Mac compose field's
//  ChatSessionMentionAttachment. On send the attributed contents serialize
//  back to plain text with each token as "@<guid>" (the Mac's
//  chatMentionSerialized() contract).
//

import SwiftUI
import UIKit

/// One @-mention token. Carries the session guid it stands for; renders as a
/// baked image so the text system treats it as a single character.
final class MentionTextAttachment: NSTextAttachment {
    let guid: String
    let displayName: String

    init(guid: String, displayName: String, font: UIFont, color: UIColor, maxWidth: CGFloat) {
        self.guid = guid
        self.displayName = displayName
        super.init(data: nil, ofType: nil)
        let rendered = Self.render(name: displayName, font: font, color: color, maxWidth: maxWidth)
        image = rendered
        bounds = CGRect(x: 0,
                        y: font.descender,
                        width: rendered.size.width,
                        height: rendered.size.height)
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) is not supported")
    }

    /// Terminal glyph, thin space, underlined name: the same shape mention
    /// links have in message bubbles. A very long name is tail-truncated with
    /// an ellipsis so the token never grows past maxWidth (the field can't show
    /// more than that anyway, and an over-wide token spills into the margin).
    private static func render(name: String, font: UIFont, color: UIColor, maxWidth: CGFloat) -> UIImage {
        let icon = UIImage(systemName: "terminal",
                           withConfiguration: UIImage.SymbolConfiguration(font: font))?
            .withTintColor(color, renderingMode: .alwaysOriginal)
        let iconSize = icon?.size ?? .zero
        let spacing: CGFloat = icon == nil ? 0 : 3
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .underlineColor: color,
        ]
        let displayed = truncate(name,
                                 attributes: attributes,
                                 maxWidth: maxWidth - iconSize.width - spacing)
        let text = NSAttributedString(string: displayed, attributes: attributes)
        let textSize = text.size()
        let size = CGSize(width: ceil(iconSize.width + spacing + textSize.width),
                          height: ceil(max(textSize.height, iconSize.height)))
        return UIGraphicsImageRenderer(size: size).image { _ in
            icon?.draw(at: CGPoint(x: 0, y: (size.height - iconSize.height) / 2))
            text.draw(at: CGPoint(x: iconSize.width + spacing,
                                  y: (size.height - textSize.height) / 2))
        }
    }

    /// The longest tail-truncated ("Code Review: lo…") prefix of name whose
    /// rendered width fits maxWidth: the whole name when it already fits (or the
    /// constraint is unbounded), an ellipsis when only that fits, or an empty
    /// string when not even the ellipsis fits (the caller then draws the icon
    /// alone). Never returns a string wider than maxWidth.
    private static func truncate(_ name: String,
                                 attributes: [NSAttributedString.Key: Any],
                                 maxWidth: CGFloat) -> String {
        let width = { (string: String) in (string as NSString).size(withAttributes: attributes).width }
        guard maxWidth.isFinite else { return name }   // unconstrained
        guard maxWidth > 0 else { return "" }           // no room for any text
        if width(name) <= maxWidth { return name }
        let ellipsis = "…"
        var truncated = name
        while !truncated.isEmpty {
            truncated.removeLast()
            if width(truncated + ellipsis) <= maxWidth {
                return truncated + ellipsis
            }
        }
        // Even one character plus the ellipsis overflowed; keep the ellipsis
        // only if it fits on its own, otherwise leave just the icon.
        return width(ellipsis) <= maxWidth ? ellipsis : ""
    }
}

/// The composer's imperative surface: the SwiftUI layer holds one of these to
/// insert tokens at the cursor, read the serialized draft, and clear it.
@MainActor
final class MentionComposerController {
    fileprivate weak var textView: UITextView?

    private static var bodyFont: UIFont { .preferredFont(forTextStyle: .body) }
    fileprivate static var typingAttributes: [NSAttributedString.Key: Any] {
        [.font: bodyFont, .foregroundColor: UIColor.label]
    }

    /// The draft as the wire sees it: token attachments become "@<guid>".
    var serializedText: String {
        guard let attributed = textView?.attributedText else { return "" }
        var result = ""
        let ns = attributed.string as NSString
        attributed.enumerateAttribute(.attachment,
                                      in: NSRange(location: 0, length: attributed.length)) { value, range, _ in
            if let mention = value as? MentionTextAttachment {
                result += "@" + mention.guid
            } else if value == nil {
                result += ns.substring(with: range)
            }
        }
        return result
    }

    var isEmpty: Bool {
        serializedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Insert a mention token (plus a trailing space) at the cursor.
    func insertMention(guid: String, displayName: String) {
        guard let textView else { return }
        // Cap the token at 90% of the field width so a long name can't spill
        // into the margin. Before the field is laid out (width 0) leave it
        // unconstrained; a re-insert after layout would re-bake it anyway.
        let fieldWidth = textView.bounds.width
        let maxWidth = fieldWidth > 0 ? fieldWidth * 0.9 : .greatestFiniteMagnitude
        let attachment = MentionTextAttachment(guid: guid,
                                               displayName: displayName,
                                               font: Self.bodyFont,
                                               color: textView.tintColor ?? .systemBlue,
                                               maxWidth: maxWidth)
        let token = NSMutableAttributedString(attachment: attachment)
        token.addAttribute(.font, value: Self.bodyFont,
                           range: NSRange(location: 0, length: token.length))
        token.append(NSAttributedString(string: " ", attributes: Self.typingAttributes))

        let selection = textView.selectedRange
        let updated = NSMutableAttributedString(attributedString: textView.attributedText)
        updated.replaceCharacters(in: selection, with: token)
        textView.attributedText = updated
        textView.selectedRange = NSRange(location: selection.location + token.length, length: 0)
        textView.typingAttributes = Self.typingAttributes
        textView.delegate?.textViewDidChange?(textView)
    }

    /// End iOS keyboard dictation (the system mic key), if it is running, so
    /// it stops listening when the user sends. There is no public API to stop
    /// it directly, but dictation ends when its text view loses first
    /// responder; becoming first responder again in the same pass keeps the
    /// keyboard up. Any marked (uncommitted) text is committed first so the
    /// draft read afterward includes it.
    func endSystemDictation() {
        guard let textView, textView.isFirstResponder else { return }
        textView.unmarkText()
        textView.resignFirstResponder()
        textView.becomeFirstResponder()
    }

    func clear() {
        guard let textView else { return }
        textView.attributedText = NSAttributedString(string: "", attributes: Self.typingAttributes)
        textView.typingAttributes = Self.typingAttributes
        textView.delegate?.textViewDidChange?(textView)
        liveRange = nil
        liveNeedsLeadingSpace = false
    }

    /// Replace the field with plain text (no mention tokens), e.g. to restore a
    /// draft whose send failed. Placed at the end so the caret follows.
    func setPlainText(_ text: String) {
        guard let textView else { return }
        textView.attributedText = NSAttributedString(string: text, attributes: Self.typingAttributes)
        textView.selectedRange = NSRange(location: (text as NSString).length, length: 0)
        textView.typingAttributes = Self.typingAttributes
        textView.delegate?.textViewDidChange?(textView)
        liveRange = nil
        liveNeedsLeadingSpace = false
    }

    // MARK: - Live dictation

    /// The span of text currently owned by live dictation, so successive partial
    /// transcripts overwrite it instead of appending. nil when not dictating.
    private var liveRange: NSRange?
    /// Whether to prefix the transcript with a space, so dictation that starts
    /// right after existing non-whitespace text reads as a new word rather than
    /// being glued on ("note:" + "fix this" -> "note: fix this").
    private var liveNeedsLeadingSpace = false

    /// Mark the cursor position as the start of a live dictation segment.
    func beginLiveTranscript() {
        guard let textView else { return }
        let location = textView.selectedRange.location
        liveRange = NSRange(location: location, length: 0)
        let contents = textView.attributedText.string as NSString
        if location > 0, location <= contents.length {
            let preceding = contents.substring(with: NSRange(location: location - 1, length: 1))
            liveNeedsLeadingSpace = preceding.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        } else {
            liveNeedsLeadingSpace = false
        }
    }

    /// Replace the live segment with the latest partial transcript, leaving any
    /// text the user typed before it untouched.
    func updateLiveTranscript(_ text: String) {
        guard let textView, let range = liveRange else { return }
        let prefix = (liveNeedsLeadingSpace && !text.isEmpty) ? " " : ""
        let replacement = NSAttributedString(string: prefix + text, attributes: Self.typingAttributes)
        let updated = NSMutableAttributedString(attributedString: textView.attributedText)
        // Guard against the range falling outside the current contents (e.g. the
        // field was cleared underneath us).
        guard range.location + range.length <= updated.length else {
            liveRange = nil
            return
        }
        updated.replaceCharacters(in: range, with: replacement)
        textView.attributedText = updated
        let newRange = NSRange(location: range.location, length: replacement.length)
        liveRange = newRange
        textView.selectedRange = NSRange(location: newRange.location + newRange.length, length: 0)
        textView.typingAttributes = Self.typingAttributes
        textView.delegate?.textViewDidChange?(textView)
        // Keep the newest transcribed text in view. Deferred so it runs after the
        // self-sizing layout caps the height and enables scrolling; scrolling
        // synchronously here would be a no-op (the view is still full height).
        let caret = textView.selectedRange
        DispatchQueue.main.async { [weak textView] in
            textView?.scrollRangeToVisible(caret)
        }
    }

    /// Finish dictation: leave the inserted text in place as ordinary, editable
    /// composer content.
    func endLiveTranscript() {
        liveRange = nil
        liveNeedsLeadingSpace = false
    }

    /// Apply the definitive final transcript and finish. Called directly with the
    /// value returned by VoiceCaptureController.stop(), rather than relying on the
    /// asynchronous liveText observer - which fires in a later update pass, after
    /// the caller has already cleared liveRange or read the draft, dropping the
    /// final words.
    func commitLiveTranscript(_ text: String) {
        updateLiveTranscript(text)
        liveRange = nil
        liveNeedsLeadingSpace = false
    }
}

struct MentionComposerView: UIViewRepresentable {
    let controller: MentionComposerController
    @Binding var isFocused: Bool
    let placeholder: String
    /// Bumped by the caller on every edit. Carried here so SwiftUI sees a
    /// changed view value and re-runs sizeThatFits as the draft grows.
    let revision: Int
    /// While dictating, manual editing is disabled. The live-transcript segment
    /// is tracked by a fixed range; letting the user edit text before it would
    /// shift that range and corrupt the field, so editing is locked until
    /// dictation ends.
    let isDictating: Bool
    /// Fired on every edit so the caller can refresh its send-button state.
    let onChange: () -> Void
    /// Text to (re)seed the field with, e.g. to restore a draft whose send
    /// failed. Applied whenever `seedGeneration` changes, in makeUIView OR
    /// updateUIView, so a restore doesn't depend on the UIView being recreated
    /// (churning view identity via `.id()` is timing-dependent and destroys
    /// first-responder/scroll state).
    var initialText: String = ""
    /// Bumped by the caller to request a (re)seed of `initialText`. Edge-
    /// triggered (not value-triggered) so re-seeding the SAME text still applies,
    /// and so ordinary typing (which doesn't change this) never re-seeds.
    var seedGeneration: Int = 0

    func makeUIView(context: Context) -> SelfSizingTextView {
        let textView = SelfSizingTextView()
        textView.font = .preferredFont(forTextStyle: .body)
        textView.adjustsFontForContentSizeCategory = true
        textView.backgroundColor = .clear
        textView.isScrollEnabled = false
        textView.textContainerInset = .zero
        textView.textContainer.lineFragmentPadding = 0
        textView.typingAttributes = MentionComposerController.typingAttributes
        textView.delegate = context.coordinator
        textView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let placeholderLabel = UILabel()
        placeholderLabel.text = placeholder
        placeholderLabel.font = .preferredFont(forTextStyle: .body)
        placeholderLabel.adjustsFontForContentSizeCategory = true
        placeholderLabel.textColor = .placeholderText
        textView.addSubview(placeholderLabel)
        textView.placeholderLabel = placeholderLabel

        controller.textView = textView
        seedIfRequested(context.coordinator)
        return textView
    }

    /// Apply `initialText` if a new `seedGeneration` was requested. Runs from both
    /// makeUIView and updateUIView so a restore lands whether SwiftUI recreated
    /// the view or reused it.
    private func seedIfRequested(_ coordinator: Coordinator) {
        guard seedGeneration != coordinator.lastSeededGeneration else { return }
        coordinator.lastSeededGeneration = seedGeneration
        guard !initialText.isEmpty else { return }
        // Defer the ENTIRE seed off the current pass, not just the onChange:
        // seedIfRequested runs during SwiftUI's update (make/updateUIView), and
        // setPlainText itself fires the text view's delegate -> Coordinator ->
        // parent.onChange, which writes the parent's @State. Doing that synchronously
        // is the "Modifying state during view update" hazard (and the write can be
        // dropped, leaving composeIsEmpty / the send button stale). Running the whole
        // seed a tick later moves both the delegate fire and the explicit onChange
        // safely off the update pass.
        let text = initialText
        let composer = controller
        let notify = onChange
        DispatchQueue.main.async {
            // Restore only into an EMPTY field: if the user reopened the composer
            // and typed a new draft before this restore landed, don't clobber it.
            guard composer.isEmpty else { return }
            composer.setPlainText(text)
            notify()
        }
    }

    func updateUIView(_ textView: SelfSizingTextView, context: Context) {
        context.coordinator.parent = self
        seedIfRequested(context.coordinator)
        // Honor SwiftUI's .disabled, which doesn't reach UIKit views on its
        // own through a representable.
        let enabled = context.environment.isEnabled
        textView.isEditable = enabled && !isDictating
        textView.isUserInteractionEnabled = enabled
        if isFocused, !textView.isFirstResponder, enabled {
            textView.becomeFirstResponder()
        } else if (!isFocused || !enabled), textView.isFirstResponder {
            textView.resignFirstResponder()
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    /// Without this, SwiftUI gives the text view (a UIScrollView subclass)
    /// every point of height the layout proposes. Answer with the content
    /// height instead, capped at the line limit.
    func sizeThatFits(_ proposal: ProposedViewSize,
                      uiView: SelfSizingTextView,
                      context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite else {
            return nil
        }
        return CGSize(width: width, height: uiView.preferredHeight(forWidth: width))
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: MentionComposerView
        /// The last seedGeneration applied, so a seed request fires exactly once.
        /// Starts below any real generation so an initial non-empty seed applies.
        var lastSeededGeneration = Int.min

        init(parent: MentionComposerView) {
            self.parent = parent
        }

        func textViewDidChange(_ textView: UITextView) {
            (textView as? SelfSizingTextView)?.refreshPlaceholder()
            parent.onChange()
        }

        // Focus changes land outside SwiftUI's update; defer the state write
        // a tick so it never mutates state mid render pass.
        // Read the live first-responder state when the deferred write runs
        // rather than assuming begin=true/end=false: endSystemDictation()
        // resigns and immediately re-becomes first responder, and writing a
        // stale false would make updateUIView dismiss the keyboard.
        func textViewDidBeginEditing(_ textView: UITextView) {
            Task { @MainActor [parent] in
                parent.isFocused = textView.isFirstResponder
            }
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            Task { @MainActor [parent] in
                parent.isFocused = textView.isFirstResponder
            }
        }
    }
}

/// Grows with its contents up to a line cap (then scrolls), like the
/// vertical-axis TextField it replaces.
final class SelfSizingTextView: UITextView {
    fileprivate var placeholderLabel: UILabel?
    private let maxLines = 5

    /// Content height for the given width, capped at the line limit (with
    /// scrolling enabled only past the cap).
    func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        let lineHeight = (font ?? .preferredFont(forTextStyle: .body)).lineHeight
        let fitting = sizeThatFits(CGSize(width: width,
                                          height: .greatestFiniteMagnitude))
        let cap = ceil(lineHeight * CGFloat(maxLines))
            + textContainerInset.top + textContainerInset.bottom
        isScrollEnabled = fitting.height > cap
        return max(min(fitting.height, cap), ceil(lineHeight))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        placeholderLabel?.frame = CGRect(origin: .zero, size: bounds.size)
        refreshPlaceholder()
    }

    fileprivate func refreshPlaceholder() {
        placeholderLabel?.isHidden = attributedText.length > 0
    }
}
