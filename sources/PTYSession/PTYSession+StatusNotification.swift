//
//  PTYSession+StatusNotification.swift
//  iTerm2SharedARC
//
//  Posts Notification Center alerts for session status changes. Both the
//  tab status path and the OSC 7501 record path end here, so the profile's
//  “Notification Center alerts” and “Suppress alerts from active session”
//  settings govern both. The per-status Notify flags in the Session Status
//  tool only choose which statuses notify when the profile allows it.
//

import Foundation

extension PTYSession {
    /// Whether this session's profile allows Notification Center alerts.
    private var profileAllowsUserNotifications: Bool {
        return iTermProfilePreferences.bool(forKey: KEY_BOOKMARK_USER_NOTIFICATIONS,
                                            inProfile: profile)
    }

    /// Posts a status notification titled with the session's name, unless the
    /// profile has Notification Center alerts turned off or suppresses alerts
    /// in the session the user is looking at.
    @objc(postStatusNotificationWithDescription:)
    func postStatusNotification(description: String) {
        guard profileAllowsUserNotifications else {
            DLog("Not posting status notification for \(self): profile turned off Notification Center alerts")
            return
        }
        guard !notificationsSuppressed() else {
            DLog("Not posting status notification for \(self): alerts are suppressed in the active session")
            return
        }
        deliverStatusNotification(title: statusNotificationTitle, description: description)
    }

    private var statusNotificationTitle: String {
        let name = self.name.removingHTMLFromTabTitleIfNeeded()
        return String(localized: "PTYSession.SessionNameNotificationTitle",
                      defaultValue: "Session “\(name)”",
                      comment: "Notification title naming a session; placeholder is the session name")
    }

    /// Hands the notification to Notification Center. Tests override this to
    /// see what would be posted.
    @objc(deliverStatusNotificationWithTitle:description:)
    func deliverStatusNotification(title: String, description: String) {
        iTermNotificationController.sharedInstance().notify(title,
                                                            withDescription: description,
                                                            windowIndex: screenWindowIndex(),
                                                            tabIndex: screenTabIndex(),
                                                            viewIndex: screenViewIndex())
    }
}
