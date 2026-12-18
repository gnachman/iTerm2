//
//  PromptStateMachineComposerTests.swift
//  iTerm2
//
//  Created by George Nachman on 12/1/26.
//

import XCTest
@testable import iTerm2SharedARC

/// Records what the prompt state machine asks of the auto composer.
private final class ComposerEventRecorder: NSObject, PromptStateMachineDelegate {
    var events = [String]()

    func promptStateMachineRevealComposer(prompt: [ScreenCharArray]) {
        events.append("reveal")
    }

    // The session keeps the text the user typed for this kind of reveal and
    // clears the composer for the plain reveal above.
    @objc(promptStateMachineRevealComposerForRedrawnPrompt:)
    func promptStateMachineRevealComposer(redrawnPrompt: [ScreenCharArray]) {
        events.append("reveal redrawn")
    }

    func promptStateMachineDismissComposer() {
        events.append("dismiss")
    }

    func promptStateMachineLastPrompt() -> [ScreenCharArray] {
        return []
    }

    func promptStateMachineAppendCommandToComposer(command: String) {
        events.append("append \(command)")
    }

    var promptStateMachineCursorAbsCoord: VT100GridAbsCoord {
        return VT100GridAbsCoord(x: 0, y: 0)
    }

    func promptStateMachineCheckForPrompt() {
    }
}

/// How the prompt state machine drives the auto composer when the shell
/// draws a prompt, both for a new prompt and for a redraw of the prompt the
/// user is still editing.
final class PromptStateMachineComposerTests: XCTestCase {
    private var machine: PromptStateMachine!
    private var recorder: ComposerEventRecorder!

    override func setUp() {
        super.setUp()
        recorder = ComposerEventRecorder()
        machine = PromptStateMachine()
        machine.delegate = recorder
    }

    /// Sends OSC 133 with the given parameters, as shell integration does.
    private func finalTerm(_ value: String) {
        let token = VT100Token()
        token.type = XTERMCC_FINAL_TERM
        token.string = value
        machine.handle(token: token, encoding: String.Encoding.utf8.rawValue)
    }

    /// The shell draws a whole prompt: the prompt-start mark, the prompt-end
    /// mark, and then the screen reports the prompt it captured. Shell
    /// integration gives each prompt an identifier (aid) in both marks; pass
    /// nil for an integration that sends none.
    private func drawPrompt(aid: String? = "1") {
        let suffix = aid.map { ";aid=\($0)" } ?? ""
        finalTerm("A" + suffix)
        finalTerm("B" + suffix)
        machine.didCapturePrompt(promptText: [])
    }

    /// zsh reprints its prompt, both marks included, when the window is
    /// resized. The user has typed into the composer but sent nothing, so
    /// the composer must come back with that text instead of empty.
    func testRedrawnPromptKeepsUnsentComposerText() {
        drawPrompt()
        XCTAssertEqual(recorder.events, ["reveal"])
        recorder.events.removeAll()

        drawPrompt()

        XCTAssertEqual(recorder.events, ["dismiss", "reveal redrawn"],
                       "A prompt redrawn while the user was entering a command must keep the composer's text")
    }

    /// xonsh sends no command-end mark after Control-C at its prompt, only a
    /// new prompt with a new identifier. That is a new prompt, and the
    /// composer starts empty there.
    func testNewPromptWithNewIdentifierClearsComposer() {
        drawPrompt(aid: "1")
        recorder.events.removeAll()

        drawPrompt(aid: "2")

        XCTAssertEqual(recorder.events, ["dismiss", "reveal"],
                       "A prompt with a new identifier is a new prompt, not a redraw")
    }

    /// Without identifiers a redraw cannot be told from a new prompt, so the
    /// composer is cleared as it always was.
    func testPromptWithoutIdentifierClearsComposer() {
        drawPrompt(aid: nil)
        recorder.events.removeAll()

        drawPrompt(aid: nil)

        XCTAssertEqual(recorder.events, ["dismiss", "reveal"])
    }

    /// A prompt that follows a command the user sent is a new prompt, and
    /// the composer starts empty there.
    func testPromptAfterSentCommandClearsComposer() {
        drawPrompt()
        machine.willSendCommand()
        finalTerm("C;aid=1")
        finalTerm("D;0;aid=1")
        recorder.events.removeAll()

        drawPrompt()

        XCTAssertEqual(recorder.events, ["reveal"])
    }

    /// When the user presses Control-C in the composer, zsh sends the
    /// command-start and command-end marks before the new prompt. That is a
    /// new prompt, and the composer starts empty there.
    func testPromptAfterInterruptClearsComposer() {
        drawPrompt()
        finalTerm("C;aid=1")
        finalTerm("D;130;aid=1")
        recorder.events.removeAll()

        drawPrompt()

        XCTAssertEqual(recorder.events, ["reveal"])
    }

    /// fish sends the command-end mark each time it draws its prompt, so a
    /// prompt preceded by that mark is treated as a new prompt.
    func testPromptAfterCommandEndMarkClearsComposer() {
        drawPrompt()
        finalTerm("D;0;aid=1")
        recorder.events.removeAll()

        drawPrompt()

        XCTAssertEqual(recorder.events, ["reveal"])
    }

    /// A redraw does not change how the next new prompt is treated: once a
    /// command has been sent and run, the prompt after it clears the
    /// composer.
    func testPromptAfterRedrawAndSentCommandClearsComposer() {
        drawPrompt()
        drawPrompt()
        machine.willSendCommand()
        finalTerm("C;aid=1")
        finalTerm("D;0;aid=1")
        recorder.events.removeAll()

        drawPrompt()

        XCTAssertEqual(recorder.events, ["reveal"])
    }
}
