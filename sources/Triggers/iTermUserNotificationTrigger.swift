//
//  iTermUserNotificationTrigger.swift
//  iTerm
//
//  Created by George Nachman on 9/23/11.
//

/// A trigger that posts a user notification when it fires. Its parameter, with backreferences
/// filled in from the match, is the notification's message. Each trigger posts under a rate
/// limit of its own, made when it first posts with the interval the advanced setting has then,
/// so a notification that comes sooner than that interval after the last one is dropped.
@objc(iTermUserNotificationTrigger)
class iTermUserNotificationTrigger: Trigger {
    /// The rate limit made the first time this trigger posts, which every later post reuses.
    private var existingRateLimit: iTermRateLimitedUpdate?

    // Older versions saved this trigger under the class name GrowlTrigger, so the settings UI
    // treats that name as this trigger.
    override class func synonyms() -> Set<String>? {
        return ["GrowlTrigger"]
    }

    override class var title: String {
        return String(localized: "Trigger.UserNotification.Title", defaultValue: "Post Notification…", comment: "Trigger action name: post a system notification")
    }

    override var description: String {
        // A missing parameter is shown as "(null)", and a parameter that is not a string, such
        // as a number in a hand-written trigger, by its own description.
        let shown = param.map { "\($0)" } ?? "(null)"
        return String(localized: "Trigger.UserNotification.Description", defaultValue: "Post Notification “\(shown)”", comment: "Description of a Post Notification trigger. The placeholder is the message.")
    }

    override func takesParameter() -> Bool {
        return true
    }

    override func triggerOptionalParameterPlaceholder(withInterpolation interpolation: Bool) -> String? {
        return String(localized: "Trigger.UserNotification.Placeholder", defaultValue: "Enter Message", comment: "Placeholder for the parameter field of a Post Notification trigger")
    }

    override var allowedMatchTypes: Set<NSNumber> {
        var set: Set<NSNumber> = [NSNumber(value: iTermTriggerMatchType.regex.rawValue)]
        set.formUnion(EventTriggerMatchTypeHelper.allEventTypesSet)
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
        // execution until the main thread has read the variable scope. Notifications are slow
        // and rare, so the pause is acceptable.
        let scopeProvider = session.triggerSessionVariableScopeProvider(self)
        let scheduler = scopeProvider.triggerCallbackScheduler()
        paramWithBackreferencesReplaced(withValues: strings,
                                        absLine: lineNumber,
                                        scope: scopeProvider,
                                        useInterpolation: useInterpolation).then { notificationText in
            scheduler.scheduleTriggerCallback {
                self.postNotification(withText: notificationText as String, in: session)
            }
        }
        return true
    }

    // The rate limit is made on first use with the interval the advanced setting has then. In
    // suppression mode a post that comes too soon is dropped rather than delayed.
    @objc private func rateLimit() -> iTermRateLimitedUpdate {
        if let existingRateLimit {
            return existingRateLimit
        }
        let rateLimit = iTermRateLimitedUpdate(name: "UserNotificationTrigger",
                                               minimumInterval: iTermAdvancedSettingsModel.userNotificationTriggerRateLimit())
        rateLimit.suppressionMode = true
        existingRateLimit = rateLimit
        return rateLimit
    }

    // Asks the session to post a notification with the message, under this trigger's rate
    // limit. An empty message is posted too.
    @objc(postNotificationWithText:inSession:)
    private func postNotification(withText notificationText: String, in session: iTermTriggerSession) {
        session.triggerSession(self, postUserNotificationWithMessage: notificationText, rateLimit: rateLimit())
    }
}

/// The class name under which earlier versions saved this trigger. Current versions save it as
/// iTermUserNotificationTrigger, so profiles hold triggers under both names, and both names
/// must stay loadable. This class adds nothing to iTermUserNotificationTrigger; a trigger saved
/// under this name loads as this class and is written back under the same name.
@objc(GrowlTrigger)
class GrowlTrigger: iTermUserNotificationTrigger {
}
