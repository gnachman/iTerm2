//
//  PTYTab+TitleNotification.swift
//  iTerm2
//

import Foundation

extension PTYTab {
    /// Posted, with the tab as its object, after the tab's title changes. Views of
    /// the window's contents that show tab titles (the Cockpit, the phone's session
    /// tree) refresh on it. A title override changes the title without the active
    /// session's name changing, so the session's rename notification doesn't cover it.
    @objc nonisolated static let titleDidChangeNotification = Notification.Name("iTermTabTitleDidChange")
}
