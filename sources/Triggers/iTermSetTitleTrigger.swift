//
//  iTermSetTitleTrigger.swift
//  iTerm2
//
//  Created by George Nachman on 1/1/17.
//

/// A trigger that sets the session's title to the text in its parameter.
@objc(iTermSetTitleTrigger)
class iTermSetTitleTrigger: Trigger {
    override class var title: String {
        return String(localized: "Trigger.SetTitle.Title", defaultValue: "Set Title…", comment: "Trigger action name: set the session's title")
    }

    override var description: String {
        return String(localized: "Trigger.SetTitle.Description", defaultValue: "Set Title to “\(String(describing: param ?? "(null)"))”", comment: "Description of a Set Title trigger. The placeholder is the new title.")
    }

    override func triggerOptionalParameterPlaceholder(withInterpolation interpolation: Bool) -> String? {
        return String(localized: "Trigger.SetTitle.Placeholder", defaultValue: "Enter new title", comment: "Placeholder for the parameter field of a Set Title trigger")
    }

    override var isIdempotent: Bool {
        return true
    }

    override func takesParameter() -> Bool {
        return true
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
        // execution until the main thread has read the variable scope. Title changes are slow
        // and rare enough that the pause is acceptable.
        let scopeProvider = session.triggerSessionVariableScopeProvider(self)
        let scheduler = scopeProvider.triggerCallbackScheduler()
        paramWithBackreferencesReplaced(withValues: strings,
                                        absLine: lineNumber,
                                        scope: scopeProvider,
                                        useInterpolation: useInterpolation).then { newName in
            scheduler.scheduleTriggerCallback {
                session.triggerSession(self, didChangeNameTo: newName as String)
            }
        }
        return true
    }
}
