//
//  AppModelLaunchPromptTests.swift
//  iTerm2CompanionTests
//
//  The Mac's launchPromptChanged events drive the card the session view shows
//  over a workgroup member that is waiting to start (its Diff or Code Review
//  panel), which the video does not show.
//

import XCTest
import CompanionProtocol
@testable import iTerm2Companion

@MainActor
final class AppModelLaunchPromptTests: XCTestCase {
    private func model(streamID: UInt32 = 3) -> AppModel {
        let model = AppModel()
        model.testSetMacRevision(CompanionProtocolVersion.launchPromptRevision)
        model.testSetActiveStreamID(streamID)
        return model
    }

    private func prompt(id: String) -> CompanionLaunchPrompt {
        CompanionLaunchPrompt(id: id, title: "Waiting", body: "Body", textLabel: nil, text: "",
                              savedTexts: [],
                              buttons: [CompanionLaunchPrompt.Button(id: "runAnyway", title: "Run Anyway",
                                                                     isDefault: true, isCancel: false)])
    }

    func test_promptFollowsEventsForTheActiveStreamOnly() {
        let model = model()
        model.testHandleHostEvent(.launchPromptChanged(streamID: 3, prompt: prompt(id: "a")))
        XCTAssertEqual(model.activeStreamLaunchPrompt?.id, "a")
        // An event for a stream that is no longer being watched is ignored.
        model.testHandleHostEvent(.launchPromptChanged(streamID: 99, prompt: nil))
        XCTAssertEqual(model.activeStreamLaunchPrompt?.id, "a")
        model.testHandleHostEvent(.launchPromptChanged(streamID: 3, prompt: nil))
        XCTAssertNil(model.activeStreamLaunchPrompt)
    }

    func test_streamEndClearsPrompt() {
        let model = model()
        model.testHandleHostEvent(.launchPromptChanged(streamID: 3, prompt: prompt(id: "a")))
        model.testHandleHostEvent(.streamEnded(streamID: 3, reason: .sessionClosed))
        XCTAssertNil(model.activeStreamLaunchPrompt)
    }

    /// Nothing is sent, and the card does not wait for a reply, when there is
    /// no connection or the card is out of date.
    func test_answerWithoutConnectionDoesNotStartSending() {
        let model = model()
        model.testHandleHostEvent(.launchPromptChanged(streamID: 3, prompt: prompt(id: "a")))
        model.answerLaunchPrompt(shownPromptID: "a", buttonID: "runAnyway", text: nil)
        XCTAssertNil(model.answeringLaunchPromptID)
    }
}
