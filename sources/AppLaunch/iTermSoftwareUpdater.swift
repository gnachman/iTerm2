//
//  iTermSoftwareUpdater.swift
//  iTerm2
//
//  Created by George Nachman on 11/4/26.
//

import Foundation
import Sparkle

@objc(iTermSoftwareUpdaterDelegate)
protocol SoftwareUpdaterDelegate: AnyObject {
    // Sparkle is about to ask the app to quit so it can install an update and relaunch.
    // Called on the main thread before the quit request is sent. Save anything that must
    // survive the relaunch. May be called more than once per update.
    func softwareUpdaterWillInstallUpdateAndRelaunch()
}

// Owns Sparkle's updater and acts as its delegate.
//
// Sparkle 2 has no shared updater. This object creates one SPUStandardUpdaterController for the
// main bundle, starts it when the app has finished launching, and routes the handful of decisions
// iTerm2 makes (which appcast to read, what to do before the app is quit for an update) through
// here. Everything else is Sparkle's standard behavior and UI.
//
// Test hosts never start the updater, so they never check for updates and never show the
// permission prompt that used to stall UI tests behind a modal window.
@objc(iTermSoftwareUpdater)
class SoftwareUpdater: NSObject {
    @objc static let shared = SoftwareUpdater()

    @objc weak var delegate: SoftwareUpdaterDelegate?

    // True when Sparkle has an update staged that it will install after the app next quits, and
    // it will not tell us again at quit time. Once an update has been extracted, Sparkle's
    // installer is running and installs after the app quits for any reason, whether the user
    // chose “Install on Quit”, left the Ready to Install window up and quit, or opted in to
    // automatic installation. applicationShouldTerminate: checks this so the quit saves
    // restorable state as if Sparkle were relaunching us. Cleared when the user skips the
    // update or Sparkle abandons it.
    @objc private(set) var installPendingOnQuit = false

    // The controller holds its delegates weakly; this singleton outlives it.
    private var controller: SPUStandardUpdaterController!
    private var started = false
    // A user asked to check for updates before start() ran (the old-nightly
    // warning is shown earlier in launch than the updater starts).
    private var checkRequestedBeforeStart = false

    // An update cycle the user started to switch to nightly builds.
    private struct NightlyCheck {
        // Sparkle's skipped-version state when the check began, so that skipping the nightly
        // build can be undone. Values are nil for keys that were not set.
        var skippedVersionsBefore: [String: Any?]
        // The cycle loaded the nightly appcast. It doesn't when Sparkle resumes an update it had
        // already downloaded, and then whatever the user skips is not a nightly build.
        var appcastLoaded = false
        // The user chose “Skip This Version” for the nightly build.
        var nightlySkipped = false
    }

    // Non-nil while a nightly check's update cycle runs. Every feed lookup in that cycle reads the
    // nightly appcast, and the cycle's end clears it, so later checks go back to this build's own
    // appcast. If the user installs the nightly build, its Info.plist keeps it on the nightly
    // appcast from then on.
    private var nightlyCheck: NightlyCheck?
    private static let nightlyFeedURLString = "https://iterm2.com/appcasts/nightly_modern.xml"

    // Keys Sparkle (SPUSkippedUpdate) writes when the user skips a version. In iTerm2's fork of
    // Sparkle they live in the same defaults as iTermUserDefaults, including under -suite.
    private static let sparkleSkippedVersionKeys = ["SUSkippedVersion",
                                                    "SUSkippedMajorVersion",
                                                    "SUSkippedMajorSubreleaseVersion"]

    private override init() {
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: false,
                                                  updaterDelegate: self,
                                                  userDriverDelegate: nil)
    }

    @objc var updater: SPUUpdater {
        return controller.updater
    }

    // Reflects the “Check for updates automatically” setting, which Sparkle stores under
    // SUEnableAutomaticChecks. Safe to read before the updater starts.
    @objc var automaticallyChecksForUpdates: Bool {
        return updater.automaticallyChecksForUpdates
    }

    // For validating the “Check for Updates…” menu item.
    @objc var canCheckForUpdates: Bool {
        return started && updater.canCheckForUpdates
    }

    // Starts scheduled checks. Call once, from applicationDidFinishLaunching:. Sparkle shows
    // its permission prompt on the second launch if the user has never answered it.
    @objc func start() {
        guard !started else {
            return
        }
        if TestHostIsolation.isTestHost(environment: ProcessInfo.processInfo.environment) {
            DLog("Not starting the updater in a test host")
            return
        }
        started = true
        controller.startUpdater()

        // iTerm2 used to pick the appcast by writing SUFeedURL into user defaults at every
        // launch. Sparkle 2 deprecates that and warns about it on each launch. The feed is now
        // chosen in feedURLString(for:), so remove the stored value and the companion key the
        // old Sparkle fork read to accept a zip whose app folder is named iTerm.app.
        if let stale = updater.clearFeedURLFromUserDefaults() {
            RLog("Removed stale feed URL from user defaults: \(stale)")
        }
        iTermUserDefaults.userDefaults().removeObject(forKey: "SUFeedAlternateAppNameKey")

        // The checkbox in Settings > General writes SUEnableAutomaticChecks directly. Tell
        // Sparkle so it reschedules now rather than at the next launch.
        iTermPreferences.addObserver(forKey: kPreferenceKeyCheckForUpdatesAutomatically) { [weak self] _, after in
            guard let self, let value = after as? Bool, value != self.updater.automaticallyChecksForUpdates else {
                return
            }
            DLog("Automatic update checks changed to \(value)")
            self.updater.automaticallyChecksForUpdates = value
        }

        if checkRequestedBeforeStart {
            checkRequestedBeforeStart = false
            DLog("Running the check for updates that was requested before start")
            controller.checkForUpdates(nil)
        }
    }

    // User-initiated check with Sparkle's progress UI. If called before start(),
    // the check runs as soon as the updater starts.
    @objc func checkForUpdates(_ sender: Any?) {
        guard started else {
            DLog("Deferring check for updates until the updater has started")
            checkRequestedBeforeStart = true
            return
        }
        controller.checkForUpdates(sender)
    }

    // User-initiated check of the nightly appcast instead of this build's own, for one update
    // cycle. See UpdateTrack.
    func checkForNightlyBuild() {
        guard canCheckForNightlyBuild else {
            DLog("Can't check for a nightly build now")
            return
        }
        RLog("Checking the nightly appcast at the user's request")
        let defaults = iTermUserDefaults.userDefaults()
        nightlyCheck = NightlyCheck(skippedVersionsBefore: Dictionary(uniqueKeysWithValues: Self.sparkleSkippedVersionKeys.map {
            ($0, defaults.object(forKey: $0))
        }))
        // With no session in progress, this starts one synchronously, and its end clears
        // nightlyCheck.
        controller.checkForUpdates(nil)
    }

    // False while Sparkle is busy: checking, showing an update, or asking permission to check.
    // The feed must not change under a session that is already running.
    var canCheckForNightlyBuild: Bool {
        return started && !updater.sessionInProgress
    }

    // A nightly build the user declined with “Skip This Version” has a higher version than any
    // 3.7 release or beta, so leaving it skipped would hide every one of them from scheduled
    // checks. Put Sparkle's skip state back the way it was.
    private func restoreSkippedVersions(_ skippedVersions: [String: Any?]) {
        let defaults = iTermUserDefaults.userDefaults()
        for (key, value) in skippedVersions {
            if let value {
                defaults.set(value, forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
        }
    }

    private func willInstallAndRelaunch(reason: String) {
        SLog("Sparkle will install an update and relaunch (\(reason))")
        delegate?.softwareUpdaterWillInstallUpdateAndRelaunch()
    }
}

extension SoftwareUpdater: SPUUpdaterDelegate {
    // Stable releases read the final appcast. Users who opted in to test releases read the
    // testing appcast, and nightly builds point both keys at the nightly appcast. The shard
    // lets the server stage a rollout. Returning nil would fall back to SUFeedURL in Info.plist.
    // A check started by checkForNightlyBuild reads the nightly appcast instead.
    func feedURLString(for updater: SPUUpdater) -> String? {
        let key = iTermPreferences.bool(forKey: kPreferenceKeyCheckForTestReleases) ? "SUFeedURLForTesting" : "SUFeedURLForFinal"
        let base = nightlyCheck != nil ? Self.nightlyFeedURLString : Bundle.main.object(forInfoDictionaryKey: key) as? String
        guard let base, let url = NSURL(string: base) else {
            DLog("No usable appcast URL for \(key)")
            return nil
        }
        var feedURL = url.appendingQueryParameter("shard=\(iTermController.shard())")
        if let token = Self.testFeedToken {
            // The server answers with a test appcast for this token. The appcast can only come
            // from iterm2.com, and Sparkle still checks every update's EdDSA signature, team ID,
            // and version, so this can't install anything that isn't a genuine release.
            RLog("Using the test appcast for token \(token)")
            feedURL = (feedURL as NSURL).appendingQueryParameter("test=\(token)")
        }
        DLog("Appcast URL is \(feedURL.absoluteString)")
        return feedURL.absoluteString
    }

    // Set with `defaults write com.googlecode.iterm2 NoSyncSoftwareUpdateTestFeed TOKEN` to ask
    // iterm2.com for a test appcast. NoSync keeps it out of settings loaded from a custom folder
    // or URL. Tokens are limited to letters, digits, “-”, and “_” so they need no escaping.
    private static let testFeedTokenKey = "NoSyncSoftwareUpdateTestFeed"

    private static var testFeedToken: String? {
        guard let token = iTermUserDefaults.userDefaults().string(forKey: testFeedTokenKey),
              !token.isEmpty,
              token.count <= 64,
              token.unicodeScalars.allSatisfy({ ($0.isASCII && CharacterSet.alphanumerics.contains($0)) || $0 == "-" || $0 == "_" }) else {
            return nil
        }
        return token
    }

    // The two methods below fire, in this order, before Sparkle asks the app to quit for an
    // interactive install. Sparkle also posts SUUpdaterWillRestartNotification between them.
    // The app delegate observes all three so that saving state does not hinge on any one.
    func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
        willInstallAndRelaunch(reason: "willInstallUpdate \(item.displayVersionString)")
    }

    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        willInstallAndRelaunch(reason: "updaterWillRelaunchApplication")
    }

    // From here on Sparkle's installer is staged and will install after the next quit even
    // if the user never presses Install and Relaunch. If launching the installer fails (for
    // example, authorization is declined) didAbortWithError clears this again.
    func updater(_ updater: SPUUpdater, didExtractUpdate item: SUAppcastItem) {
        SLog("Update \(item.displayVersionString) extracted; it will install after the next quit")
        installPendingOnQuit = true
    }

    func updater(_ updater: SPUUpdater,
                 userDidMake choice: SPUUserUpdateChoice,
                 forUpdate updateItem: SUAppcastItem,
                 state: SPUUserUpdateState) {
        SLog("User chose \(choice.rawValue) for update \(updateItem.displayVersionString) at stage \(state.stage.rawValue)")
        switch choice {
        case .dismiss:
            if state.stage == .installing {
                // The alert’s button read “Install on Quit”. Sparkle installs after the next
                // quit without any further callback to us.
                installPendingOnQuit = true
            }
        case .skip:
            installPendingOnQuit = false
            // Sparkle records the skip after this returns, so the restore waits for the cycle's end.
            if nightlyCheck?.appcastLoaded == true {
                nightlyCheck?.nightlySkipped = true
            }
        case .install:
            break
        @unknown default:
            break
        }
    }

    // Only reached when the user has opted in to automatic downloads. Returning false leaves
    // Sparkle in charge: it installs after the next quit with no further callback, so remember
    // that, and it shows the ready-to-install alert at its next scheduled check.
    func updater(_ updater: SPUUpdater,
                 willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        SLog("Update \(item.displayVersionString) was downloaded automatically and will install on quit")
        installPendingOnQuit = true
        return false
    }

    func updater(_ updater: SPUUpdater, didFinishLoading appcast: SUAppcast) {
        nightlyCheck?.appcastLoaded = true
    }

    func updater(_ updater: SPUUpdater,
                 didFinishUpdateCycleFor updateCheck: SPUUpdateCheck,
                 error: Error?) {
        guard let nightlyCheck else {
            return
        }
        DLog("Nightly check's update cycle finished; back to this build's own appcast")
        self.nightlyCheck = nil
        if nightlyCheck.nightlySkipped {
            SLog("User skipped the nightly build; restoring the previously skipped versions")
            restoreSkippedVersions(nightlyCheck.skippedVersionsBefore)
        }
    }

    func updater(_ updater: SPUUpdater, failedToDownloadUpdate item: SUAppcastItem, error: Error) {
        let nsError = error as NSError
        SLog("Failed to download update \(item.displayVersionString): \(nsError.domain) \(nsError.code)")
        RLog("Failed to download update \(item.displayVersionString): \(error)")
        installPendingOnQuit = false
    }

    // Choosing “Install on Quit” ends the update cycle with no error, so this is not called for
    // it and the pending flag survives. Any error means the staged update is gone: Sparkle
    // filters out SUInstallationAuthorizeLaterError (the one case where it keeps the update)
    // before calling this, and SUInstallationCanceledError comes from the user declining to
    // authorize the install, which also abandons it.
    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        // SUNoUpdateError and SUInstallationCanceledError are routine; log them all anyway so a
        // field report shows the whole update cycle.
        // The full error can name files under the home directory, so only its domain and code
        // go to the system log.
        let nsError = error as NSError
        SLog("Update cycle ended: \(nsError.domain) \(nsError.code)")
        RLog("Update cycle ended: \(error)")
        if installPendingOnQuit {
            SLog("Clearing pending install because the update cycle aborted")
            installPendingOnQuit = false
        }
    }
}
