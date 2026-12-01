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
        return "Set Title to “\(param ?? "(null)")”"
    }

    override func triggerOptionalParameterPlaceholder(withInterpolation interpolation: Bool) -> String? {
        return "Enter new title"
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
