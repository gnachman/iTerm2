//
//  CaptureTrigger.swift
//  iTerm
//
//  Created by George Nachman on 5/22/14.
//

/// A trigger that captures the lines it matches into the Captured Output tool. Its parameter is
/// an optional command, run as a coprocess when a captured line is activated.
@objc(CaptureTrigger)
class CaptureTrigger: Trigger {
    override class var title: String {
        return String(localized: "Trigger.Capture.Title", defaultValue: "Capture Output", comment: "Trigger action name: capture matching output into the Captured Output tool")
    }

    override var description: String {
        if let command = param as? String, !command.isEmpty {
            return "Capture output, running “\(command)” on double-click"
        } else {
            return "Capture Output"
        }
    }

    override func takesParameter() -> Bool {
        return true
    }

    override func triggerOptionalParameterPlaceholder(withInterpolation interpolation: Bool) -> String? {
        return "Coprocess to run on activation"
    }

    @objc(showCaptureOutputToolInSession:)
    private func showCaptureOutputTool(in session: iTermTriggerSession) {
        session.triggerSessionShowCapturedOutputTool(self)
    }

    override func performAction(withCapturedStrings strings: [String],
                                capturedRanges: UnsafePointer<NSRange>,
                                in session: iTermTriggerSession,
                                onString s: iTermStringLine,
                                atAbsoluteLineNumber lineNumber: Int64,
                                useInterpolation: Bool,
                                stop: UnsafeMutablePointer<ObjCBool>) -> Bool {
        if !session.triggerSessionIsShellIntegrationInstalled(self) {
            session.triggerSessionShowShellIntegrationRequiredAnnouncement(self)
        } else {
            session.triggerSessionShowCapturedOutputToolNotVisibleAnnouncementIfNeeded(self)
        }
        let output = CapturedOutput()
        output.absoluteLineNumber = lineNumber
        output.line = s.stringValue
        // The useInterpolation argument is not used. Whether to interpolate the command is
        // decided by the session's setting.
        let interpolate = session.triggerSessionShouldUseInterpolatedStrings(self)
        output.promisedCommand = paramWithBackreferencesReplaced(withValues: strings,
                                                                 absLine: lineNumber,
                                                                 scope: session.triggerSessionVariableScopeProvider(self),
                                                                 useInterpolation: interpolate)
        output.values = strings
        session.triggerSession(self, didCapture: output)
        return false
    }
}
