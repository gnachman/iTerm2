//
//  SetHostnameTrigger.swift
//  iTerm2
//
//  Created by George Nachman on 11/9/15.
//

/// A trigger that reports the current user and host name, written as user@host in its
/// parameter, as shell integration would.
@objc(SetHostnameTrigger)
class SetHostnameTrigger: Trigger {
    override class var title: String {
        return String(localized: "Trigger.SetHostname.Title", defaultValue: "Report User & Host", comment: "Trigger action name: report the current user and host name to iTerm2")
    }

    override var description: String {
        return String(localized: "Trigger.SetHostname.Description", defaultValue: "Report User & Host as “\(String(describing: param ?? "(null)"))”", comment: "Description of a Report User & Host trigger. The placeholder is user@host.")
    }

    override func takesParameter() -> Bool {
        return true
    }

    override func triggerOptionalParameterPlaceholder(withInterpolation interpolation: Bool) -> String? {
        return String(localized: "Trigger.SetHostname.Placeholder", defaultValue: "username@hostname", comment: "Placeholder for the parameter field of a Report Host trigger, showing the expected format. Translate “username” and “hostname” but keep the @ separator.")
    }

    override var isIdempotent: Bool {
        return true
    }

    override func performAction(withCapturedStrings strings: [String],
                                capturedRanges: UnsafePointer<NSRange>,
                                in session: iTermTriggerSession,
                                onString s: iTermStringLine,
                                atAbsoluteLineNumber lineNumber: Int64,
                                useInterpolation: Bool,
                                stop: UnsafeMutablePointer<ObjCBool>) -> Bool {
        // When the parameter uses session variables, evaluating it pauses the session's token
        // execution until the main thread has read the variable scope. Host name changes
        // are rare enough that the pause is acceptable.
        let scopeProvider = session.triggerSessionVariableScopeProvider(self)
        let scheduler = scopeProvider.triggerCallbackScheduler()
        paramWithBackreferencesReplaced(withValues: strings,
                                        absLine: lineNumber,
                                        scope: scopeProvider,
                                        useInterpolation: useInterpolation).then { remoteHost in
            let remoteHost = remoteHost as String
            if !remoteHost.isEmpty {
                scheduler.scheduleTriggerCallback {
                    session.triggerSession(self, setRemoteHostName: remoteHost)
                }
            }
        }
        return true
    }
}
