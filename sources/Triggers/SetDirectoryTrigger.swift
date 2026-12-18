//
//  SetDirectoryTrigger.swift
//  iTerm2
//
//  Created by George Nachman on 11/9/15.
//

/// A trigger that reports the current directory, given in its parameter, as shell integration
/// would.
@objc(SetDirectoryTrigger)
class SetDirectoryTrigger: Trigger {
    override class var title: String {
        return String(localized: "Trigger.SetDirectory.Title", defaultValue: "Report Directory", comment: "Trigger action name: report the current directory to iTerm2")
    }

    override var description: String {
        return String(localized: "Trigger.SetDirectory.Description", defaultValue: "Report Directory as “\(String(describing: param ?? "(null)"))”", comment: "Description of a Report Directory trigger. The placeholder is the directory.")
    }

    override func takesParameter() -> Bool {
        return true
    }

    override func triggerOptionalParameterPlaceholder(withInterpolation interpolation: Bool) -> String? {
        return String(localized: "Trigger.SetDirectory.Placeholder", defaultValue: "Directory", comment: "Placeholder for the parameter field of a Report Directory trigger: the directory to report")
    }

    override var isIdempotent: Bool {
        return true
    }

    override func performAction(withCapturedStrings strings: [String],
                                capturedRanges: UnsafePointer<NSRange>,
                                in session: iTermTriggerSession,
                                onString s: iTermStringLine,
                                atAbsoluteLineNumber lineNumber: Int64,
                                useInterpolation: Bool,
                                stop: UnsafeMutablePointer<ObjCBool>) -> Bool {
        // When the parameter uses session variables, evaluating it pauses the session's token
        // execution until the main thread has read the variable scope. Directory changes
        // are rare enough that the pause is acceptable.
        let scopeProvider = session.triggerSessionVariableScopeProvider(self)
        let scheduler = scopeProvider.triggerCallbackScheduler()
        paramWithBackreferencesReplaced(withValues: strings,
                                        absLine: lineNumber,
                                        scope: scopeProvider,
                                        useInterpolation: useInterpolation).then { currentDirectory in
            let currentDirectory = currentDirectory as String
            RLog("SetDirectoryTrigger completed substitution with \(redacted: currentDirectory)")
            if !currentDirectory.isEmpty {
                scheduler.scheduleTriggerCallback {
                    session.triggerSession(self, setCurrentDirectory: currentDirectory)
                }
            }
        }
        return true
    }
}
