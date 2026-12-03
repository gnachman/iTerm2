//
//  CompanionLaunchPromptSourceTests.swift
//  ModernTests
//
//  The companion app's view of a workgroup member's pre-launch panel: what it
//  describes, and that an answer reaches the panel only when it names the
//  panel and a button it has.
//

import XCTest
@testable import iTerm2SharedARC

@MainActor
final class CompanionLaunchPromptSourceTests: XCTestCase {
    private typealias Source = CompanionLaunchPromptSource

    private func makeDiff(showCancel: Bool) -> DiffWaitingPromptView {
        return DiffWaitingPromptView(frame: NSRect(x: 0, y: 0, width: 400, height: 300),
                                     title: "Waiting title",
                                     body: "Waiting body",
                                     showCancel: showCancel)
    }

    func testDiffPromptWithoutCancel() throws {
        let diff = makeDiff(showCancel: false)
        let prompt = try XCTUnwrap(Source.prompt(codeReview: nil, diff: diff, savedPrompts: []))
        XCTAssertEqual(prompt.id, diff.showingID.uuidString)
        XCTAssertEqual(prompt.title, "Waiting title")
        XCTAssertEqual(prompt.body, "Waiting body")
        XCTAssertNil(prompt.textLabel)
        XCTAssertEqual(prompt.buttons.map(\.id), [Source.runAnywayButtonID])
        XCTAssertEqual(prompt.buttons.first?.title, diff.runAnywayTitle)
        XCTAssertEqual(prompt.buttons.first?.isDefault, true)
    }

    func testDiffPromptWithCancel() throws {
        let diff = makeDiff(showCancel: true)
        let prompt = try XCTUnwrap(Source.prompt(codeReview: nil, diff: diff, savedPrompts: []))
        XCTAssertEqual(prompt.buttons.map(\.id), [Source.runAnywayButtonID, Source.cancelButtonID])
        XCTAssertEqual(prompt.buttons.last?.isCancel, true)
    }

    func testNoOverlayNoPrompt() {
        XCTAssertNil(Source.prompt(codeReview: nil, diff: nil, savedPrompts: []))
    }

    func testDiffRunAnywayAnswer() {
        let diff = makeDiff(showCancel: true)
        var ran = 0
        var canceled = 0
        diff.onRunAnyway = { ran += 1 }
        diff.onCancel = { canceled += 1 }
        XCTAssertTrue(Source.answer(codeReview: nil, diff: diff, promptID: diff.showingID.uuidString,
                                    buttonID: Source.runAnywayButtonID, text: nil))
        XCTAssertEqual(ran, 1)
        XCTAssertEqual(canceled, 0)
    }

    func testDiffCancelAnswer() {
        let diff = makeDiff(showCancel: true)
        var ran = 0
        var canceled = 0
        diff.onRunAnyway = { ran += 1 }
        diff.onCancel = { canceled += 1 }
        XCTAssertTrue(Source.answer(codeReview: nil, diff: diff, promptID: diff.showingID.uuidString,
                                    buttonID: Source.cancelButtonID, text: nil))
        XCTAssertEqual(ran, 0)
        XCTAssertEqual(canceled, 1)
    }

    /// Cancel is not offered on the initial-spawn panel, so it must not be
    /// pressable remotely either.
    func testDiffCancelRefusedWhenNotOffered() {
        let diff = makeDiff(showCancel: false)
        var canceled = 0
        diff.onCancel = { canceled += 1 }
        XCTAssertFalse(Source.answer(codeReview: nil, diff: diff, promptID: diff.showingID.uuidString,
                                     buttonID: Source.cancelButtonID, text: nil))
        XCTAssertEqual(canceled, 0)
    }

    /// An answer for a panel that has since been replaced does nothing.
    func testStaleAnswerRefused() {
        let diff = makeDiff(showCancel: false)
        var ran = 0
        diff.onRunAnyway = { ran += 1 }
        XCTAssertFalse(Source.answer(codeReview: nil, diff: diff, promptID: UUID().uuidString,
                                     buttonID: Source.runAnywayButtonID, text: nil))
        XCTAssertEqual(ran, 0)
    }

    func testCodeReviewPrompt() throws {
        let review = CodeReviewPromptView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        review.text = "Look for races"
        let saved = [CodeReviewSavedPrompt(uuid: "u", name: "Saved", text: "Saved text")]
        let prompt = try XCTUnwrap(Source.prompt(codeReview: review, diff: nil, savedPrompts: saved))
        XCTAssertEqual(prompt.id, review.showingID.uuidString)
        XCTAssertEqual(prompt.textLabel, review.textLabel)
        XCTAssertEqual(prompt.text, "Look for races")
        XCTAssertEqual(prompt.savedTexts, [CompanionLaunchPrompt.SavedText(name: "Saved", text: "Saved text")])
        XCTAssertEqual(prompt.buttons.map(\.id), [Source.startButtonID])
        XCTAssertEqual(prompt.buttons.first?.title, review.startTitle)
    }

    /// Start runs the review with the text the phone sent, not what the Mac's
    /// field held.
    func testCodeReviewStartUsesPhoneText() {
        let review = CodeReviewPromptView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        review.text = "Mac text"
        var started: [String] = []
        review.onStart = { started.append($0) }
        XCTAssertTrue(Source.answer(codeReview: review, diff: nil, promptID: review.showingID.uuidString,
                                    buttonID: Source.startButtonID, text: "Phone text"))
        XCTAssertEqual(started, ["Phone text"])
    }

    func testCodeReviewUnknownButtonRefused() {
        let review = CodeReviewPromptView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        var started: [String] = []
        review.onStart = { started.append($0) }
        XCTAssertFalse(Source.answer(codeReview: review, diff: nil, promptID: review.showingID.uuidString,
                                     buttonID: Source.runAnywayButtonID, text: "x"))
        XCTAssertEqual(started, [])
    }
}
