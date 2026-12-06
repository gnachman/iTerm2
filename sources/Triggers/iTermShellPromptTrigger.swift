//
//  iTermShellPromptTrigger.swift
//  iTerm2
//
//  Created by George Nachman on 1/2/17.
//

/// A trigger that treats the text it matches as a shell prompt, meant for sessions without
/// shell integration.
@objc(iTermShellPromptTrigger)
class iTermShellPromptTrigger: Trigger {
    override class var title: String {
        return String(localized: "Trigger.ShellPrompt.Title", defaultValue: "Prompt Detected", comment: "Trigger action name: treat the matching line as a shell prompt")
    }

    override var description: String {
        return iTermShellPromptTrigger.title
    }

    override func takesParameter() -> Bool {
        return false
    }

    override var isIdempotent: Bool {
        return true
    }

    override var detectsPrompt: Bool {
        return true
    }

    override func performAction(withCapturedStrings strings: [String],
                                capturedRanges: UnsafePointer<NSRange>,
                                in session: iTermTriggerSession,
                                onString s: iTermStringLine,
                                atAbsoluteLineNumber lineNumber: Int64,
                                useInterpolation: Bool,
                                stop: UnsafeMutablePointer<ObjCBool>) -> Bool {
        if !strings.isEmpty {
            // SWIFT-MIGRATION-SHIM: capturedRanges is a C pointer only because Trigger is still
            // Objective-C. It becomes a Swift array when Trigger is ported.
            let rangeOfMatch = capturedRanges[0]
            let screenCharRange = s.rangeOfScreenCharsForRange(inString: rangeOfMatch)
            session.triggerSession(self, didDetectPromptAtAbsLine: lineNumber, range: screenCharRange)
        }
        return false
    }
}
