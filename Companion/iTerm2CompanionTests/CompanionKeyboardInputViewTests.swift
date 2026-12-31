//
//  CompanionKeyboardInputViewTests.swift
//  iTerm2CompanionTests
//
//  The session's hidden pass-through text view. The system keyboard only auto-repeats
//  a held Delete key while the focused document has text before the caret, so pass-
//  through mode keeps an invisible sentinel there. These tests pin that the sentinel
//  is always present while passing through and never leaks into what the session or
//  the composer sees.
//

import XCTest
@testable import iTerm2Companion

@MainActor
final class CompanionKeyboardInputViewTests: XCTestCase {
    private var view: CompanionKeyboardInputView!
    private var controller: SessionKeyboardController!
    private var sent: [CompanionKeyEvent] = []
    private var composerSends: [String] = []

    override func setUp() async throws {
        try await super.setUp()
        sent = []
        composerSends = []
        controller = SessionKeyboardController()
        controller.send = { [unowned self] in self.sent.append($0) }
        view = CompanionKeyboardInputView()
        view.controller = controller
        view.onSendComposerText = { [unowned self] in self.composerSends.append($0) }
    }

    private var backspaceCount: Int {
        sent.filter { $0.key == .special(.backspace) }.count
    }

    // MARK: Delete auto-repeat context

    func test_passthrough_hasTextBeforeCaret() {
        XCTAssertGreaterThan(view.selectedRange.location, 0,
                             "the keyboard only repeats Delete when there is text before the caret")
    }

    func test_passthrough_backspaceForwardsAndKeepsTextBeforeCaret() {
        view.deleteBackward()
        view.deleteBackward()
        view.deleteBackward()
        XCTAssertEqual(backspaceCount, 3)
        XCTAssertGreaterThan(view.selectedRange.location, 0)
    }

    func test_passthrough_typingForwardsAndLeavesDocumentAlone() {
        let before = view.text
        view.insertText("a")
        XCTAssertEqual(sent.map(\.key), [.text("a")])
        XCTAssertEqual(view.text, before)
        XCTAssertGreaterThan(view.selectedRange.location, 0)
    }

    func test_exitComposerClearingDraft_restoresTextBeforeCaret() {
        view.enterComposer()
        view.insertText("ab")
        view.exitComposer(clearDraft: true)
        XCTAssertGreaterThan(view.selectedRange.location, 0)
        view.deleteBackward()
        XCTAssertEqual(backspaceCount, 1)
    }

    // MARK: The sentinel never leaks

    func test_composer_startsWithEmptyDraft() {
        view.enterComposer()
        XCTAssertEqual(view.draftText, "")
    }

    func test_composer_emptyDraftSendsNothing() {
        view.enterComposer()
        XCTAssertFalse(view.sendComposerDraft())
        XCTAssertEqual(composerSends, [])
    }

    func test_composer_sendOmitsSentinel() {
        view.enterComposer()
        view.insertText("ls")
        XCTAssertTrue(view.sendComposerDraft())
        XCTAssertEqual(composerSends, ["ls"])
    }

    func test_composer_draftKeptAcrossCloseOmitsSentinel() {
        view.enterComposer()
        view.insertText("echo")
        view.exitComposer(clearDraft: false)
        view.enterComposer()
        XCTAssertEqual(view.draftText, "echo")
    }

    // MARK: Non-ASCII / IME input

    func test_keyboardTraits_allowNonASCIIInputMethodsWithoutPredictions() {
        XCTAssertEqual(view.keyboardType, .default)
        XCTAssertEqual(view.autocorrectionType, .no)
        XCTAssertEqual(view.inlinePredictionType, .no)
    }

    func test_passthrough_markedTextOpensComposerWithDraftIntact() async {
        let opened = expectation(description: "composer opens on IME marked text")
        view.onModeChanged = { [unowned self] in
            if self.view.mode == .composer {
                opened.fulfill()
            }
        }
        view.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0))
        await fulfillment(of: [opened], timeout: 1.0)
        XCTAssertEqual(view.mode, .composer)
        XCTAssertEqual(view.draftText, "ni")
        XCTAssertTrue(sent.isEmpty)
    }

    func test_passthrough_backspaceDuringMarkedTextEditsCompositionInsteadOfForwarding() {
        view.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0))
        XCTAssertNotNil(view.markedTextRange)
        view.deleteBackward()
        XCTAssertEqual(backspaceCount, 0)
        XCTAssertEqual(view.draftText, "n")
        XCTAssertNotNil(view.markedTextRange)
        view.insertText("你")
        XCTAssertEqual(view.draftText, "你")
        XCTAssertTrue(sent.isEmpty)
    }

    func test_passthrough_deletingLastMarkedCharacterCancelsDeferredOpen() async {
        view.setMarkedText("n", selectedRange: NSRange(location: 1, length: 0))
        view.deleteBackward()
        // Drain the deferred composer open scheduled by setMarkedText.
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        XCTAssertEqual(view.mode, .passthrough)
        XCTAssertNil(view.markedTextRange)
        XCTAssertEqual(view.draftText, "")
        XCTAssertGreaterThan(view.selectedRange.location, 0)
        XCTAssertTrue(sent.isEmpty)
        view.deleteBackward()
        XCTAssertEqual(backspaceCount, 1)
    }

    func test_composer_backspaceDeletesOneMarkedGraphemeBeforeCaret() throws {
        view.enterComposer()
        view.insertText("echo ")
        let prefix = "n👩🏽‍💻"
        view.setMarkedText(prefix + "i", selectedRange: NSRange(location: prefix.utf16.count, length: 0))
        view.deleteBackward()
        let marked = try XCTUnwrap(view.markedTextRange)
        XCTAssertEqual(view.text(in: marked), "ni")
        XCTAssertEqual(view.offset(from: marked.start, to: try XCTUnwrap(view.selectedTextRange).start), 1)
        view.insertText("你")
        XCTAssertEqual(view.draftText, "echo 你")
        XCTAssertTrue(sent.isEmpty)
    }

    func test_composer_backspaceRemovesOnlySelectedMarkedText() throws {
        view.enterComposer()
        view.setMarkedText("nihao", selectedRange: NSRange(location: 1, length: 2))
        view.deleteBackward()
        let marked = try XCTUnwrap(view.markedTextRange)
        XCTAssertEqual(view.text(in: marked), "nao")
        XCTAssertEqual(view.selectedRange.length, 0)
        XCTAssertTrue(sent.isEmpty)
    }

    func test_composer_backspaceAtStartOfMarkedTextPreservesDraft() {
        view.enterComposer()
        view.insertText("echo ")
        view.setMarkedText("ni", selectedRange: NSRange(location: 0, length: 0))
        view.deleteBackward()
        XCTAssertEqual(view.draftText, "echo ni")
        XCTAssertNotNil(view.markedTextRange)
        XCTAssertTrue(sent.isEmpty)
    }

    func test_passthrough_singleCharCommitDuringMarkedTextStaysInDraft() {
        view.setMarkedText("n", selectedRange: NSRange(location: 1, length: 0))
        view.insertText("你")
        XCTAssertTrue(sent.isEmpty)
        XCTAssertEqual(view.draftText, "你")
        XCTAssertNil(view.markedTextRange)
    }

    func test_composer_sendsChineseTextVerbatim() {
        view.enterComposer()
        view.setMarkedText("nihao", selectedRange: NSRange(location: 5, length: 0))
        view.insertText("你好")
        XCTAssertTrue(view.sendComposerDraft())
        XCTAssertEqual(composerSends, ["你好"])
    }

    func test_exitComposer_clearsMarkedTextBeforeReturningToPassthrough() {
        view.enterComposer()
        view.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0))
        XCTAssertNotNil(view.markedTextRange)
        view.exitComposer(clearDraft: false)
        XCTAssertNil(view.markedTextRange)
        view.deleteBackward()
        XCTAssertEqual(backspaceCount, 1)
    }
}
