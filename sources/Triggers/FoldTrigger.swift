//
//  FoldTrigger.swift
//  iTerm2
//
//  Created by George Nachman on 12/31/24.
//

@objc(iTermFoldTrigger)
class FoldTrigger: Trigger {
    override var description: String {
        return String(localized: "Trigger.Fold.Description", defaultValue: "Fold to “\(String(describing: self.param ?? ""))”", comment: "Description of a Fold to Named Mark trigger. The placeholder is the mark name.")
    }

    override static var title: String {
        return String(localized: "Trigger.Fold.Title", defaultValue: "Fold to Named Mark", comment: "Trigger action name: fold the region up to a named mark")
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
        return String(localized: "Trigger.Fold.Placeholder", defaultValue: "Name of Mark", comment: "Placeholder for the parameter field of a Fold to Named Mark trigger: the name of the mark to fold to")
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
                    session.triggerSession(self,
                                           foldFromNamedMark: message as String,
                                           toAbsoluteLine: lineNumber)
                }
            }
        }
        return true
    }
}
