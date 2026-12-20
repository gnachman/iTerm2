//
//  iTermEditSnippetWindowController.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 8/14/20.
//

import AppKit

// The sheet that adds or edits a snippet. It is the File's Owner of
// iTermEditSnippetWindowController.xib, whose fields edit the snippet's
// title, tags, value and escaping. The Snippets settings and the Snippets
// tool make one, with the snippet to edit or with nil to add a new snippet,
// and show its window as a sheet.
//
// OK hands the edited snippet, which keeps the original's GUID, to the
// completion block and then ends the sheet. Cancel hands nil to the
// completion block and ends the sheet. The controller never stores a
// snippet itself; the completion block does.
@objc(iTermEditSnippetWindowController)
class iTermEditSnippetWindowController: NSWindowController, NSTokenFieldDelegate {
    // The xib connects the controls by these key-value coding names.
    @IBOutlet @objc(_titleView) var titleView: NSTextField?
    @IBOutlet @objc(_valueView) var valueView: NSTextView?
    @IBOutlet @objc(_escapingButton) var escapingButton: NSPopUpButton?
    @IBOutlet @objc(_tokenView) var tokenView: NSTokenField?

    // The snippet being edited. These are filled in by the initializer and
    // replaced with the controls' contents when OK is pressed.
    private var snippetTitle = ""
    private var snippetValue = ""
    private var guid = ""
    private var tags: [String] = []
    private var escaping = iTermSendTextEscaping.common
    private var canceled = false
    private var completionBlock: (iTermSnippet?) -> Void = { _ in }

    // Called with the edited snippet when OK is pressed, and with nil when
    // Cancel is pressed.
    @objc var completion: (iTermSnippet?) -> Void {
        return completionBlock
    }

    // The snippet as last saved by OK, or as given to the initializer before
    // then. Nil once Cancel has been pressed, until OK is pressed. Each call
    // makes a new snippet of the current version.
    @objc var snippet: iTermSnippet? {
        if canceled {
            return nil
        }
        return iTermSnippet(title: snippetTitle,
                            value: snippetValue,
                            guid: guid,
                            tags: tags,
                            escaping: escaping,
                            version: iTermSnippet.currentVersion())
    }

    // With a snippet, the sheet edits a copy of it. With nil, it starts a
    // new snippet with a new GUID, no tags and C-style backslash escaping,
    // whose value is the string on the general pasteboard and whose title is
    // that string shortened to 40 characters; with no string on the
    // pasteboard, it is titled “Untitled” and its value is empty.
    @objc(initWithSnippet:completion:)
    convenience init(snippet: iTermSnippet?, completion: @escaping (iTermSnippet?) -> Void) {
        self.init(windowNibName: NSStringFromClass(Self.self))
        if let snippet {
            snippetTitle = snippet.title
            snippetValue = snippet.value
            tags = snippet.tags
            guid = snippet.guid
            escaping = snippet.escaping
        } else {
            if let pasteboardString = NSString.fromPasteboard() {
                snippetTitle = (pasteboardString as NSString).ellipsizedDescriptionNoLongerThan(40)
                snippetValue = pasteboardString
            } else {
                snippetTitle = String(localized: "EditSnippet.Untitled",
                                      defaultValue: "Untitled",
                                      comment: "Default title for a new snippet with no title")
                snippetValue = ""
            }
            guid = UUID().uuidString
            tags = []
            escaping = .common
        }
        completionBlock = completion
    }

    override func windowDidLoad() {
        super.windowDidLoad()
        titleView?.stringValue = snippetTitle
        valueView?.string = snippetValue
        // A snippet's text is sent to the terminal as typed, so nothing may
        // replace quotes, dashes or text, or turn text into links.
        valueView?.isAutomaticQuoteSubstitutionEnabled = false
        valueView?.isAutomaticLinkDetectionEnabled = false
        valueView?.isAutomaticDataDetectionEnabled = false
        valueView?.isAutomaticDashSubstitutionEnabled = false
        valueView?.isAutomaticTextReplacementEnabled = false
        valueView?.isAutomaticSpellingCorrectionEnabled = false

        tokenView?.objectValue = tags
        tokenView?.delegate = self

        // An escaping read from saved settings can be any value. One that is
        // too large for a tag, or has no menu item, selects nothing, which
        // leaves the menu's own selection in place.
        escapingButton?.selectItem(withTag: it_narrow(escaping.rawValue, to: Int.self))
    }

    // Saves the controls' contents, hands the snippet to the completion
    // block, and then ends the sheet.
    @IBAction func ok(_ sender: Any?) {
        canceled = false
        snippetTitle = titleView?.stringValue ?? ""
        snippetValue = valueView?.string ?? ""
        tags = tokenView?.objectValue as? [String] ?? []
        // An imported Objective-C enum accepts every raw value, so the
        // fallback is never used.
        escaping = iTermSendTextEscaping(rawValue: it_narrow(escapingButton?.selectedTag() ?? 0,
                                                             to: UInt.self)) ?? .none

        completion(snippet)
        endSheet()
    }

    // Hands nil to the completion block and ends the sheet.
    @IBAction func cancel(_ sender: Any?) {
        canceled = true
        completion(nil)
        endSheet()
    }

    // Explains the escaping modes in an alert.
    @IBAction func help(_ sender: Any?) {
        let heading = String(localized: "EditSnippet.EscapingTitle",
                             defaultValue: "Escaping",
                             comment: "Title of the snippet escaping help alert")
        let title = String(localized: "EditSnippet.EscapingHelp",
                           defaultValue: "C-Style Backslash Escaping supports: \\a (bell), \\b (backspace), \\e (escape), \\n (newline), \\r (carriage return), \\t (tab), \\\\ (backslash), and \\x followed by two hex digits giving a single byte of UTF-8.\n\nUnescaped Literal Text does not have any special characters.\n\nBackward Compatibility Escaping, which is not recommended for new snippets, supports: \\n (newline), \\e (escape), \\a (bell), and \\t (tab).\n\n",
                           comment: "Explanation of snippet escaping modes shown in a help alert")
        iTermWarning.show(withTitle: title,
                          actions: [iTermLocalizedOK()],
                          accessory: nil,
                          identifier: nil,
                          silenceable: .kiTermWarningTypePersistent,
                          heading: heading,
                          window: nil)
    }

    private func endSheet() {
        guard let window else {
            return
        }
        window.sheetParent?.endSheet(window)
    }

    // MARK: - NSTokenFieldDelegate

    // Every token is accepted as typed.
    func tokenField(_ tokenField: NSTokenField,
                    shouldAdd tokens: [Any],
                    at index: Int) -> [Any] {
        return tokens
    }
}
