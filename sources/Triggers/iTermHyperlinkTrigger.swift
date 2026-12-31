//
//  iTermHyperlinkTrigger.swift
//  iTerm2
//
//  Created by leppich on 09.05.18.
//

/// A trigger that turns the text it matches into a hyperlink. Its parameter, with backreferences
/// filled in from the match, is the URL.
@objc(iTermHyperlinkTrigger)
class iTermHyperlinkTrigger: Trigger {
    override class var title: String {
        return String(localized: "Trigger.Hyperlink.Title", defaultValue: "Make Hyperlink…", comment: "Trigger action name: turn the matching text into a clickable hyperlink")
    }

    override var description: String {
        // A missing parameter is shown as "(null)", and a parameter that is not a string, such
        // as a number in a hand-written trigger, by its own description.
        let shown = param.map { "\($0)" } ?? "(null)"
        return String(localized: "Trigger.Hyperlink.Description", defaultValue: "Make Hyperlink with URL “\(shown)”", comment: "Description of a Make Hyperlink trigger. The placeholder is the URL template.")
    }

    override func takesParameter() -> Bool {
        return true
    }

    // Linking the same text to the same URL again changes nothing, so the trigger may run again
    // on a line it has already matched.
    override var isIdempotent: Bool {
        return true
    }

    override func triggerOptionalParameterPlaceholder(withInterpolation interpolation: Bool) -> String? {
        return triggerOptionalDefaultParameterValue(withInterpolation: interpolation)
    }

    // The default URL is the whole match after "https://", written for the interpolated or the
    // backreference form of the parameter.
    override func triggerOptionalDefaultParameterValue(withInterpolation interpolation: Bool) -> String? {
        if interpolation {
            return "https://\\(matches[0])"
        }
        return "https://\\0"
    }

    override func performAction(withCapturedStrings strings: [String],
                                capturedRanges: UnsafePointer<NSRange>,
                                in session: iTermTriggerSession,
                                onString stringLine: iTermStringLine,
                                atAbsoluteLineNumber lineNumber: Int64,
                                useInterpolation: Bool,
                                stop: UnsafeMutablePointer<ObjCBool>) -> Bool {
        // SWIFT-MIGRATION-SHIM: Trigger, still in Objective-C, passes the captured ranges as a C array whose first element is the range of the whole match.
        let rangeInString = capturedRanges[0]
        let rangeOnScreen = stringLine.rangeOfScreenCharsForRange(inString: rangeInString)

        // When the parameter uses session variables, evaluating it pauses the session's token
        // execution until the main thread has read the variable scope. This could be a
        // performance problem for a small number of users.
        let scopeProvider = session.triggerSessionVariableScopeProvider(self)
        let scheduler = scopeProvider.triggerCallbackScheduler()
        paramWithBackreferencesReplaced(withValues: strings,
                                        absLine: lineNumber,
                                        scope: scopeProvider,
                                        useInterpolation: useInterpolation).then { urlString in
            scheduler.scheduleTriggerCallback {
                self.performAction(withURLString: urlString as String,
                                   range: rangeOnScreen,
                                   session: session,
                                   absoluteLineNumber: lineNumber)
            }
        }
        return true
    }

    // Links the cells in rangeOnScreen on the given absolute line to the URL made from
    // urlString, the way a URL the user typed is made. An empty string, or one that cannot be
    // made into a URL, links nothing.
    @objc(performActionWithURLString:range:session:absoluteLineNumber:)
    private func performAction(withURLString urlString: String,
                               range rangeOnScreen: NSRange,
                               session: iTermTriggerSession,
                               absoluteLineNumber lineNumber: Int64) {
        guard !urlString.isEmpty, let url = NSURL(userSuppliedString: urlString) else {
            return
        }
        session.triggerSession(self, makeHyperlinkTo: url as URL, in: rangeOnScreen, line: lineNumber)
    }
}
