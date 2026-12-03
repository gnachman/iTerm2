//
//  SendTextTrigger.swift
//  iTerm
//
//  Created by George Nachman on 9/24/11.
//

/// A trigger that sends the text in its parameter to the session as if it were typed.
@objc(SendTextTrigger)
class SendTextTrigger: Trigger {
    override class var title: String {
        return String(localized: "Trigger.SendText.Title", defaultValue: "Send Text…", comment: "Trigger action name: send text to the session as if typed")
    }

    override var description: String {
        return String(localized: "Trigger.SendText.Description", defaultValue: "Send text “\(String(describing: param ?? "(null)"))”", comment: "Description of a Send Text trigger. The placeholder is the text.")
    }

    override func takesParameter() -> Bool {
        return true
    }

    override func triggerOptionalParameterPlaceholder(withInterpolation interpolation: Bool) -> String? {
        return String(localized: "Trigger.SendText.Placeholder", defaultValue: "Enter text to send", comment: "Placeholder for the parameter field of a Send Text trigger")
    }

    // Sending text needs a live session, so this trigger cannot fire when the session ends.
    override var allowedMatchTypes: Set<NSNumber> {
        var set: Set<NSNumber> = [NSNumber(value: iTermTriggerMatchType.regex.rawValue)]
        set.formUnion(EventTriggerMatchTypeHelper.allEventTypesExceptSessionEndedSet)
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
        // execution until the main thread has read the variable scope. This costs a little
        // performance at most.
        let scopeProvider = session.triggerSessionVariableScopeProvider(self)
        let scheduler = scopeProvider.triggerCallbackScheduler()
        paramWithBackreferencesReplaced(withValues: strings,
                                        absLine: lineNumber,
                                        scope: scopeProvider,
                                        useInterpolation: useInterpolation).then { message in
            scheduler.scheduleTriggerCallback {
                session.triggerSession(self, writeText: message as String)
            }
        }
        return true
    }
}
