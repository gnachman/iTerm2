//
//  CompanionLaunchPromptSource.swift
//  iTerm2
//
//  Describes the panel a workgroup member shows before its program starts (the
//  Diff member's “waiting for changes” panel, the Code Review member's prompt)
//  for the companion app, and presses its buttons for it. The panels are views
//  over the session, so the phone's video of the session does not show them.
//

import AppKit

@MainActor
enum CompanionLaunchPromptSource {
    static let startButtonID = "start"
    static let runAnywayButtonID = "runAnyway"
    static let cancelButtonID = "cancel"

    /// The panel the session is showing, or nil if none.
    static func prompt(for session: PTYSession) -> CompanionLaunchPrompt? {
        return prompt(codeReview: codeReviewOverlay(of: session),
                      diff: diffOverlay(of: session),
                      savedPrompts: CodeReviewPromptStore.shared.prompts)
    }

    /// Press a button on the panel the session is showing. Returns false,
    /// pressing nothing, if that panel is no longer showing or has no such
    /// button.
    static func answer(session: PTYSession, promptID: String, buttonID: String, text: String?) -> Bool {
        return answer(codeReview: codeReviewOverlay(of: session),
                      diff: diffOverlay(of: session),
                      promptID: promptID,
                      buttonID: buttonID,
                      text: text)
    }

    /// Describes whichever of the overlays is given. A member has one mode, so
    /// at most one of them is ever showing.
    static func prompt(codeReview: CodeReviewPromptView?,
                       diff: DiffWaitingPromptView?,
                       savedPrompts: [CodeReviewSavedPrompt]) -> CompanionLaunchPrompt? {
        if let review = codeReview {
            return CompanionLaunchPrompt(
                id: review.showingID.uuidString,
                title: "",
                body: "",
                textLabel: review.textLabel,
                text: review.text,
                savedTexts: savedPrompts.map {
                    CompanionLaunchPrompt.SavedText(name: $0.name, text: $0.text)
                },
                buttons: [CompanionLaunchPrompt.Button(id: startButtonID,
                                                       title: review.startTitle,
                                                       isDefault: true,
                                                       isCancel: false)])
        }
        if let diff {
            var buttons = [CompanionLaunchPrompt.Button(id: runAnywayButtonID,
                                                        title: diff.runAnywayTitle,
                                                        isDefault: true,
                                                        isCancel: false)]
            if let cancelTitle = diff.cancelTitle {
                buttons.append(CompanionLaunchPrompt.Button(id: cancelButtonID,
                                                            title: cancelTitle,
                                                            isDefault: false,
                                                            isCancel: true))
            }
            return CompanionLaunchPrompt(id: diff.showingID.uuidString,
                                         title: diff.title,
                                         body: diff.body,
                                         textLabel: nil,
                                         text: "",
                                         savedTexts: [],
                                         buttons: buttons)
        }
        return nil
    }

    static func answer(codeReview: CodeReviewPromptView?,
                       diff: DiffWaitingPromptView?,
                       promptID: String,
                       buttonID: String,
                       text: String?) -> Bool {
        if let review = codeReview, review.showingID.uuidString == promptID {
            guard buttonID == startButtonID else {
                return false
            }
            review.start(text: text ?? review.text)
            return true
        }
        if let diff, diff.showingID.uuidString == promptID {
            switch buttonID {
            case runAnywayButtonID:
                diff.runAnyway()
                return true
            case cancelButtonID where diff.cancelTitle != nil:
                diff.cancel()
                return true
            default:
                return false
            }
        }
        return false
    }

    private static func codeReviewOverlay(of session: PTYSession) -> CodeReviewPromptView? {
        guard let overlay = session.view?.codeReviewPromptOverlay, overlay.superview != nil else {
            return nil
        }
        return overlay
    }

    private static func diffOverlay(of session: PTYSession) -> DiffWaitingPromptView? {
        guard let overlay = session.view?.diffWaitingPromptOverlay, overlay.superview != nil else {
            return nil
        }
        return overlay
    }
}
