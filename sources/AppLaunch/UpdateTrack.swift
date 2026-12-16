//
//  UpdateTrack.swift
//  iTerm2
//
//  Created by George Nachman on 12/14/26.
//

import AppKit

// Lets a release or beta build move to the nightly build track. The button that does this is only
// in the new Settings window.
//
// Which appcast a build reads is fixed in its Info.plist: release builds read the final or testing
// appcast, and nightly builds read the nightly appcast. A release or beta build moves to the
// nightly track by checking the nightly appcast once (see SoftwareUpdater.checkForNightlyBuild).
// Sparkle can install what it finds because nightly versions (3.7.YYYYMMDD) sort above every 3.7
// release and beta, and the installed nightly build reads the nightly appcast from then on.
//
// There is no button for the other direction. Sparkle's installer refuses any update whose version
// is lower than the running one, so a nightly build can never install a release or beta. Switching
// back means downloading one and installing it by hand.
enum UpdateTrack {
    // For release and beta builds: confirms, then looks for the latest nightly build.
    static func switchToNightly(window: NSWindow?) {
        guard SoftwareUpdater.shared.canCheckForNightlyBuild else {
            _ = iTermWarning.show(
                withTitle: String(localized: "UpdateTrack.Busy.Body",
                                  defaultValue: "iTerm2 is already checking for updates or showing one. Try again when it’s done.",
                                  comment: "Shown when the user asks to switch to nightly builds while another update check is running"),
                actions: [iTermLocalizedOK()],
                accessory: nil,
                identifier: nil,
                silenceable: .kiTermWarningTypePersistent,
                heading: String(localized: "UpdateTrack.Busy.Heading",
                                defaultValue: "Update Check in Progress",
                                comment: "Heading of the notice shown when the user asks to switch to nightly builds while another update check is running"),
                window: window)
            return
        }
        let selection = iTermWarning.show(
            withTitle: String(localized: "UpdateTrack.ToNightly.Body",
                              defaultValue: "Nightly builds are made every day from the newest code. They get fixes and features first, along with new bugs. iTerm2 will look for the latest nightly build now.\n\nA nightly build can’t update itself back to a release or beta build. To return, you’ll download one from iterm2.com and install it yourself.",
                              comment: "Body of the dialog that confirms switching to nightly builds"),
            // Local only: it opens Sparkle's update window on the Mac.
            actions: [iTermWarningAction.localOnlyAction(withLabel: String(localized: "UpdateTrack.ToNightly.OK",
                                                                          defaultValue: "Switch to Nightly Builds",
                                                                          comment: "Button that confirms switching to nightly builds")),
                      iTermLocalizedCancel()],
            accessory: nil,
            identifier: nil,
            silenceable: .kiTermWarningTypePersistent,
            heading: String(localized: "UpdateTrack.ToNightly.Heading",
                            defaultValue: "Switch to Nightly Builds?",
                            comment: "Heading of the dialog that confirms switching to nightly builds"),
            window: window)
        guard selection == .kiTermWarningSelection0 else {
            return
        }
        SoftwareUpdater.shared.checkForNightlyBuild()
    }
}
