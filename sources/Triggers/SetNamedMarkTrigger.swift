//
//  SetNamedMarkTrigger.swift
//  iTerm2
//
//  Created by George Nachman on 12/31/24.
//

@objc(iTermSetNamedMarkTrigger)
class SetNamedMarkTrigger: Trigger {
    override var description: String {
        return String(localized: "Trigger.SetNamedMark.Description", defaultValue: "Set Named Mark to “\(String(describing: self.param ?? ""))”", comment: "Description of a Set Named Mark trigger. The placeholder is the mark name.")
    }

    override static var title: String {
        return String(localized: "Trigger.SetNamedMark.Title", defaultValue: "Set Named Mark", comment: "Trigger action name: set a named mark at the matching line")
    }

    override func takesParameter() -> Bool {
        return true
    }

    override var allowedMatchTypes: Set<NSNumber> {
        var set: Set<NSNumber> = [NSNumber(value: iTermTriggerMatchType.regex.rawValue)]
        set.formUnion(EventTriggerMatchTypeHelper.allEventTypesSet)
        return set
    }

    override func triggerOptionalParameterPlaceholder(withInterpolation interpolation: Bool) -> String? {
        return String(localized: "Trigger.SetNamedMark.Placeholder", defaultValue: "Name for this mark", comment: "Placeholder for the parameter field of a Set Named Mark trigger")
    }

    override func performAction(withCapturedStrings strings: [String],
                                capturedRanges: UnsafePointer<NSRange>,
                                in session: iTermTriggerSession,
                                onString s: iTermStringLine,
                                atAbsoluteLineNumber lineNumber: Int64,
                                useInterpolation: Bool,
                                stop: UnsafeMutablePointer<ObjCBool>) -> Bool {
        let scopeProvider = session.triggerSessionVariableScopeProvider(self)
        let scheduler = scopeProvider.triggerCallbackScheduler()
        paramWithBackreferencesReplaced(withValues: strings,
                                        absLine: lineNumber,
                                        scope: scopeProvider,
                                        useInterpolation: useInterpolation).then { [weak self] message in
            scheduler.scheduleTriggerCallback {
                if let self {
                    session.triggerSession(self, addNamedMarkWithName: message as String, atAbsoluteLine: lineNumber)
                }
            }
        }
        return true
    }
}

