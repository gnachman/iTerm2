//
//  AnnotateTrigger.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 2/13/19.
//

/// A trigger that attaches an annotation, whose text is its parameter, to the text it matches.
@objc(AnnotateTrigger)
class AnnotateTrigger: Trigger {
    override class var title: String {
        return String(localized: "Trigger.Annotate.Title", defaultValue: "Annotate…", comment: "Trigger action name: attach an annotation to the matching text")
    }

    override var description: String {
        return String(localized: "Trigger.Annotate.Description", defaultValue: "Annotate as “\(String(describing: param ?? "(null)"))”", comment: "Description of an Annotate trigger. The placeholder is the annotation text.")
    }

    override func takesParameter() -> Bool {
        return true
    }

    override func triggerOptionalParameterPlaceholder(withInterpolation interpolation: Bool) -> String? {
        return String(localized: "Trigger.Annotate.Placeholder", defaultValue: "Enter annotation", comment: "Placeholder for the parameter field of an Annotate trigger")
    }

    // An annotation needs the range of the matched text, which event triggers do not have.
    override var allowedMatchTypes: Set<NSNumber> {
        return [NSNumber(value: iTermTriggerMatchType.regex.rawValue)]
    }

    override func performAction(withCapturedStrings strings: [String],
                                capturedRanges: UnsafePointer<NSRange>,
                                in session: iTermTriggerSession,
                                onString s: iTermStringLine,
                                atAbsoluteLineNumber lineNumber: Int64,
                                useInterpolation: Bool,
                                stop: UnsafeMutablePointer<ObjCBool>) -> Bool {
        // SWIFT-MIGRATION-SHIM: capturedRanges is a C pointer only because Trigger is still
        // Objective-C. It becomes a Swift array when Trigger is ported.
        let rangeInString = capturedRanges[0]
        let rangeInScreenChars = s.rangeOfScreenCharsForRange(inString: rangeInString)
        if rangeInScreenChars.length == 0 {
            return true
        }
        if session.triggerSessionIsInAlternateScreen() {
            // Annotations are not made in the alternate screen because they would not behave
            // well there.
            return true
        }
        guard let annotation = session.triggerSession(self,
                                                      makeAnnotationIn: rangeInScreenChars,
                                                      line: lineNumber) else {
            return true
        }
        // When the parameter uses session variables, evaluating it pauses the session's token
        // execution until the main thread has read the variable scope. This could be a
        // performance problem for a small number of users.
        let scopeProvider = session.triggerSessionVariableScopeProvider(self)
        let scheduler = scopeProvider.triggerCallbackScheduler()
        paramWithBackreferencesReplaced(withValues: strings,
                                        absLine: lineNumber,
                                        scope: scopeProvider,
                                        useInterpolation: useInterpolation).then { text in
            scheduler.scheduleTriggerCallback {
                session.triggerSession(self, setAnnotation: annotation, stringTo: text as String)
            }
        }
        return true
    }
}
