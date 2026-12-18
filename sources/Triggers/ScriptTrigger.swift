//
//  ScriptTrigger.swift
//  iTerm
//
//  Created by George Nachman on 9/23/11.
//

/// A trigger that runs the shell command in its parameter, with the parameter's backreferences
/// filled in from the match, in the background.
@objc(ScriptTrigger)
class ScriptTrigger: Trigger {
    // Every ScriptTrigger runs its commands in this one pool, which limits how many trigger
    // commands run at once. It is made on first use, sized by the advanced setting read then.
    private static let sharedCommandRunnerPool =
        iTermBackgroundCommandRunnerPool(capacity: iTermAdvancedSettingsModel.maximumNumberOfTriggerCommands())

    @objc private class func commandRunnerPool() -> iTermBackgroundCommandRunnerPool {
        return sharedCommandRunnerPool
    }

    override class var title: String {
        return String(localized: "Trigger.Script.Title", defaultValue: "Run Command…", comment: "Trigger action name: run a shell command")
    }

    override var description: String {
        // A missing parameter is shown as "(null)", and a parameter that is not a string, such
        // as a number in a hand-written trigger, by its own description.
        let shown = param.map { "\($0)" } ?? "(null)"
        return String(localized: "Trigger.Script.Description", defaultValue: "Run Command “\(shown)”", comment: "Description of a Run Command trigger. The placeholder is the command.")
    }

    override func takesParameter() -> Bool {
        return true
    }

    override func triggerOptionalParameterPlaceholder(withInterpolation interpolation: Bool) -> String? {
        return String(localized: "Trigger.Script.Placeholder", defaultValue: "Enter command to run", comment: "Placeholder for the parameter field of a Run Command trigger")
    }

    override var allowedMatchTypes: Set<NSNumber> {
        var set: Set<NSNumber> = [NSNumber(value: iTermTriggerMatchType.regex.rawValue)]
        set.formUnion(EventTriggerMatchTypeHelper.allEventTypesSet)
        return set
    }

    override func performAction(withCapturedStrings strings: [String],
                                capturedRanges: UnsafePointer<NSRange>,
                                in session: iTermTriggerSession,
                                onString s: iTermStringLine,
                                atAbsoluteLineNumber lineNumber: Int64,
                                useInterpolation: Bool,
                                stop: UnsafeMutablePointer<ObjCBool>) -> Bool {
        // When the parameter uses session variables, evaluating it pauses the session's token
        // execution until the main thread has read the variable scope. Running a command is slow
        // and rare enough that the pause does not matter.
        let scopeProvider = session.triggerSessionVariableScopeProvider(self)
        let scheduler = scopeProvider.triggerCallbackScheduler()
        paramWithBackreferencesReplaced(withValues: strings,
                                        absLine: lineNumber,
                                        scope: scopeProvider,
                                        useInterpolation: useInterpolation).then { command in
            scheduler.scheduleTriggerCallback {
                self.runCommand(command as String, session: session)
            }
        }
        return true
    }

    @objc(runCommand:session:)
    private func runCommand(_ command: String, session: iTermTriggerSession) {
        // The command has text captured from the terminal's output in it, so the always-on
        // retrospective log gets only its length in UTF-16 code units.
        RLog("Invoking command \(redacted: command, or: command.utf16.count)")
        session.triggerSession(self, runCommand: command, with: ScriptTrigger.commandRunnerPool())
    }
}
