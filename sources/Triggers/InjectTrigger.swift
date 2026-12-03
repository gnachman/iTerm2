//
//  InjectTrigger.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 6/26/21.
//

import Foundation

@objc(iTermInjectTrigger)
class InjectTrigger: Trigger {
    override var description: String {
        return String(localized: "Trigger.Inject.Description", defaultValue: "Inject Data “\(String(describing: self.param ?? ""))”", comment: "Description of an Inject Data trigger. The placeholder is the data to inject.")
    }

    override static var title: String {
        return String(localized: "Trigger.Inject.Title", defaultValue: "Inject Data…", comment: "Trigger action name: inject data into the terminal as if received from the process")
    }

    override func takesParameter() -> Bool {
        return true
    }

    // Requires a live session to inject data
    override var allowedMatchTypes: Set<NSNumber> {
        var set: Set<NSNumber> = [NSNumber(value: iTermTriggerMatchType.regex.rawValue)]
        set.formUnion(EventTriggerMatchTypeHelper.allEventTypesExceptSessionEndedSet)
        return set
    }

    override func triggerOptionalParameterPlaceholder(withInterpolation interpolation: Bool) -> String? {
        return String(localized: "Trigger.Inject.Placeholder", defaultValue: "Use \\e for esc, \\a for ^G.", comment: "Placeholder for the parameter field of an Inject Data trigger. Keep the escape sequences \\e and \\a and ^G exactly as written.")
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
                                        useInterpolation: useInterpolation).then { message in
            if let data = (message as String).data(using: .utf8) {
                scheduler.scheduleTriggerCallback {
                    session.triggerSession(self, inject: data);
                }
            }
        }
        return false
    }
}
