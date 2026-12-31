//
//  CoprocessTrigger.swift
//  iTerm
//
//  Created by George Nachman on 9/24/11.
//  Copyright 2011 Georgetech. All rights reserved.
//

/// A trigger that runs its parameter, with backreferences or interpolated values filled in, as a
/// coprocess in the session where it matched. The coprocess's output is shown in the session.
@objc(CoprocessTrigger)
class CoprocessTrigger: Trigger {
    /// The user defaults key under which the session remembers that the user silenced its
    /// warning that two coprocesses cannot run at once.
    private static let suppressWarningKey = "NoSyncSuppressCoprocessTriggerWarning"

    override class var title: String {
        return String(localized: "Trigger.Coprocess.Title", defaultValue: "Run Coprocess…", comment: "Trigger action name: run a coprocess")
    }

    override var description: String {
        // A missing parameter is shown as "(null)", and a parameter that is not a string, such
        // as a number in a hand-written trigger, by its own description.
        let shown = param.map { "\($0)" } ?? "(null)"
        return String(localized: "Trigger.Coprocess.Description", defaultValue: "Run Coprocess “\(shown)”", comment: "Description of a Run Coprocess trigger. The placeholder is the command.")
    }

    override func takesParameter() -> Bool {
        return true
    }

    override func triggerOptionalParameterPlaceholder(withInterpolation interpolation: Bool) -> String? {
        return String(localized: "Trigger.Coprocess.Placeholder", defaultValue: "Enter coprocess command to run", comment: "Placeholder for the parameter field of a Run Coprocess or Run Silent Coprocess trigger")
    }

    // A coprocess needs a live session, so the trigger may fire on a regular expression or on
    // any event except the session ending.
    override var allowedMatchTypes: Set<NSNumber> {
        var set: Set<NSNumber> = [NSNumber(value: iTermTriggerMatchType.regex.rawValue)]
        set.formUnion(EventTriggerMatchTypeHelper.allEventTypesExceptSessionEndedSet)
        return set
    }

    override func performAction(withCapturedStrings strings: [String],
                                capturedRanges: UnsafePointer<NSRange>,
                                in session: iTermTriggerSession,
                                onString stringLine: iTermStringLine,
                                atAbsoluteLineNumber lineNumber: Int64,
                                useInterpolation: Bool,
                                stop: UnsafeMutablePointer<ObjCBool>) -> Bool {
        // When the parameter uses session variables, evaluating it pauses the session's token
        // execution until the main thread has read the variable scope. Coprocess triggers are
        // slow and rare, so that cost is acceptable.
        let scopeProvider = session.triggerSessionVariableScopeProvider(self)
        let scheduler = scopeProvider.triggerCallbackScheduler()
        paramWithBackreferencesReplaced(withValues: strings,
                                        absLine: lineNumber,
                                        scope: scopeProvider,
                                        useInterpolation: useInterpolation).then { command in
            scheduler.scheduleTriggerCallback {
                session.triggerSession(self,
                                       launchCoprocessWithCommand: command as String,
                                       identifier: Self.suppressWarningKey,
                                       silent: self.isSilent())
            }
        }
        return true
    }

    /// Whether the coprocess's output is hidden from the session rather than shown in it.
    @objc
    func isSilent() -> Bool {
        return false
    }
}

/// A trigger that runs its parameter as a coprocess whose output is not shown in the session.
@objc(MuteCoprocessTrigger)
class MuteCoprocessTrigger: CoprocessTrigger {
    override class var title: String {
        return String(localized: "Trigger.MuteCoprocess.Title", defaultValue: "Run Silent Coprocess…", comment: "Trigger action name: run a coprocess whose output is not shown")
    }

    override func takesParameter() -> Bool {
        return true
    }

    override func triggerOptionalParameterPlaceholder(withInterpolation interpolation: Bool) -> String? {
        return String(localized: "Trigger.Coprocess.Placeholder", defaultValue: "Enter coprocess command to run", comment: "Placeholder for the parameter field of a Run Coprocess or Run Silent Coprocess trigger")
    }

    override func isSilent() -> Bool {
        return true
    }
}
