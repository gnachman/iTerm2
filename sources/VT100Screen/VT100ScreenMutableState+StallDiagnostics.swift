//
//  VT100ScreenMutableState+StallDiagnostics.swift
//  iTerm2SharedARC
//

import Foundation

extension VT100ScreenMutableState {
    // Mutation queue. See TokenExecutorDelegate.tokenExecutorStallDiagnostics(). Covers every
    // condition tokenExecutorShouldQueueTokens checks, plus which session this is.
    @objc(tokenExecutorStallDiagnostics)
    func tokenExecutorStallDiagnostics() -> String {
        return "session=\(config?.sessionGuid ?? "nil") terminalEnabled=\(terminalEnabled) taskPaused=\(taskPaused) copyMode=\(copyMode) shortcutNavigationMode=\(shortcutNavigationMode) exited=\(exited)"
    }
}
