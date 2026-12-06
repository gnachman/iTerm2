//
//  iTermEventTriggerEvaluator.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 3/1/26.
//

import Foundation

// MARK: - Event Info Types

/// Information about a command that finished
@objc(iTermEventCommandFinishedInfo)
class EventCommandFinishedInfo: NSObject {
    @objc let exitCode: Int32
    @objc let command: String?
    @objc let duration: TimeInterval

    @objc init(exitCode: Int32, command: String?, duration: TimeInterval) {
        self.exitCode = exitCode
        self.command = command
        self.duration = duration
    }
}

/// Information about a custom escape sequence
@objc(iTermEventCustomEscapeSequenceInfo)
class EventCustomEscapeSequenceInfo: NSObject {
    @objc let identifier: String
    @objc let payload: String

    @objc init(identifier: String, payload: String) {
        self.identifier = identifier
        self.payload = payload
    }
}

// MARK: - Event Trigger Evaluator

/// Evaluates event-based triggers (match type >= 100)
@objc(iTermEventTriggerEvaluator)
class EventTriggerEvaluator: NSObject {

    // MARK: - Properties

    @objc var triggerParametersUseInterpolatedStrings = false
    @objc var disabled = false
    private var _foregroundJobAncestors: [String]?

    // While true, live foregroundJobAncestors updates are stored WITHOUT firing. Set for a restored
    // session before its process is (re)attached, so a process-cache update delivered during the
    // async restore gap (e.g. behind the autolog-filename fetch) cannot fire a spurious job-started
    // for a survived job before reconcileRestoredBaseline runs. Cleared by the reconcile (or by
    // endDeferringLiveUpdatesForRestore if the session turns out not to need one).
    private var deferringLiveUpdatesForRestore = false

    @objc var foregroundJobAncestors: [String]? {
        get { _foregroundJobAncestors }
        set {
            let old = _foregroundJobAncestors
            _foregroundJobAncestors = newValue
            if deferringLiveUpdatesForRestore {
                return
            }
            // Detect deltas in the foreground-job ancestry chain so job-started / job-ended event
            // triggers can fire.
            handleAncestorDelta(previous: old, current: newValue)
        }
    }

    /// Begin buffering live updates silently until the restore reconcile runs (see the flag above).
    @objc func beginDeferringLiveUpdatesForRestore() {
        deferringLiveUpdatesForRestore = true
    }

    /// Stop buffering without a reconcile (for a restored session that has no saved baseline job
    /// ancestry trigger to reconcile). Resumes normal live diffing from the current stored value.
    @objc func endDeferringLiveUpdatesForRestore() {
        deferringLiveUpdatesForRestore = false
    }

    /// Reconcile a restored session against the ancestry saved in its arrangement, to re-derive the
    /// job-ended edges lost across the save/restore boundary (a job running at save that has since
    /// died would otherwise never produce a job-ended edge).
    ///
    /// The session computes `currentAncestry` SYNCHRONOUSLY at restore, which sidesteps all the
    /// ambiguity of watching the async post-restore reading stream: for a fresh relaunch or an
    /// exited session every saved job is gone by definition, so the session passes []; for a
    /// reattached (survived) session it passes one synchronous walk of the still-live process
    /// (whose names read reliably, unlike a just-exec'd process). Fires job-ended for baseline jobs
    /// no longer present, then seeds the current ancestry WITHOUT firing, so the first live reading
    /// diffs against the correct state and does not re-fire job-started for a survived job.
    @objc func reconcileRestoredBaseline(_ baseline: [String], currentAncestry: [String]) {
        deferringLiveUpdatesForRestore = false
        let currentLower = Set(currentAncestry.map { $0.lowercased() })
        // Deduplicate case-insensitively (preserving original case for the captured string) so a
        // chain with a repeated name -- e.g. ["make", "make", "bash"] -- fires job-ended once per
        // distinct departed name, matching the live handleAncestorDelta path.
        var seen = Set<String>()
        for job in baseline {
            let lower = job.lowercased()
            guard !currentLower.contains(lower), seen.insert(lower).inserted else {
                continue
            }
            fireJobAncestryTriggers(matchType: .eventJobEnded, job: job)
        }
        _foregroundJobAncestors = currentAncestry
    }

    /// Description of the owning session for logging purposes
    private let sessionDescription: String

    /// Closure to fire a trigger. Set by PTYSession to forward to VT100Screen.
    @objc var fireTriggerHandler: ((Trigger, [String], Bool) -> Void)?

    /// The owning session's variable scope. Set by PTYSession. Used to observe
    /// arbitrary variables for the variable-changed match type.
    @objc weak var variableScope: iTermVariableScope?

    /// Variable references kept alive for variable-changed triggers. One per
    /// enabled variable-changed trigger that names a variable.
    private var variableReferences: [iTermVariableReference<AnyObject>] = []

    /// All event triggers grouped by match type
    private var eventTriggers: [iTermTriggerMatchType: [Trigger]] = [:]

    /// Idle timers keyed by trigger (using ObjectIdentifier)
    private var idleTimers: [ObjectIdentifier: Timer] = [:]

    /// Long-running command timers keyed by trigger
    private var longRunningTimers: [ObjectIdentifier: Timer] = [:]

    /// When the current command started (for long-running detection)
    private var commandStartTime: Date?

    /// The current command being executed (for providing context)
    private var currentCommand: String?

    /// Whether we're currently idle (per trigger)
    private var isIdleForTrigger: [ObjectIdentifier: Bool] = [:]

    /// A trigger that fired while firing was held, to be passed to fireTriggerHandler later.
    private struct HeldFire {
        let trigger: Trigger
        let capturedStrings: [String]
        let useInterpolation: Bool
    }

    private enum FiringState {
        /// Fires go straight to fireTriggerHandler.
        case live
        /// Fires are queued until resumeFiring(). The session can't perform actions yet.
        case held([HeldFire])
        /// Fires are dropped and nothing is observed. The session has terminated.
        case stopped
    }

    private var firingState = FiringState.live

    /// Upper bound on queued fires, so a flood of events can't grow the queue without limit.
    private static let maxHeldFires = 100

    // MARK: - Initialization

    @objc init(sessionDescription: String) {
        self.sessionDescription = sessionDescription
        super.init()
        RLog("[\(sessionDescription)] EventTriggerEvaluator initialized")
    }

    deinit {
        RLog("[\(sessionDescription)] EventTriggerEvaluator deallocated")
        invalidateAllTimers()
        teardownVariableObservers()
    }

    // MARK: - Loading Triggers

    /// Load event triggers from profile array
    @objc func loadFromProfileArray(_ profileArray: [[String: Any]]?) {
        // nil when the profile has no triggers. Before this parameter was
        // optional the bridge turned that nil into an empty array.
        let array = profileArray ?? []
        RLog("[\(sessionDescription)] Loading triggers from \(array.count) trigger definitions")
        invalidateAllTimers()
        eventTriggers.removeAll()
        isIdleForTrigger.removeAll()

        for dict in array {
            guard let trigger = Trigger(fromUntrustedDict: dict) else {
                RLog("[\(sessionDescription)] Failed to create trigger from dict: \(redacted: dict, or: "\(dict.count) keys")")
                continue
            }

            let matchType = trigger.matchType
            guard iTermTriggerMatchTypeIsEvent(matchType) else {
                continue
            }

            DLog("[\(sessionDescription)] Loaded event trigger: \(trigger.action) matchType=\(matchType.rawValue) params=\(trigger.eventParams ?? [:])")
            if eventTriggers[matchType] == nil {
                eventTriggers[matchType] = []
            }
            eventTriggers[matchType]?.append(trigger)
        }

        RLog("[\(sessionDescription)] Loaded \(enabledEventTriggerCount) enabled event triggers across \(eventTriggers.count) event types")

        if case .stopped = firingState {
            DLog("[\(sessionDescription)] Firing is stopped; not starting timers or observers")
            return
        }

        // Start idle timers for idle/activity-after-idle triggers
        startIdleTimers()

        // Register observers for variable-changed triggers
        setupVariableObservers()
    }

    // MARK: - Firing State

    /// Queue fires instead of passing them to fireTriggerHandler until resumeFiring() is called.
    /// PTYSession calls this when it is created, because its screen can't perform trigger
    /// actions until the session is set up. A split pane's new session joins its tab first, and
    /// that can change a variable a Variable Changed trigger observes.
    @objc func holdFiring() {
        switch firingState {
        case .live:
            RLog("[\(sessionDescription)] Holding trigger fires")
            firingState = .held([])
        case .held, .stopped:
            break
        }
    }

    /// Pass fires to fireTriggerHandler again. Fires that were held are delivered now, in order.
    /// If firing was stopped, timers and variable observers are set up again.
    @objc func resumeFiring() {
        switch firingState {
        case .live:
            break
        case .held(let fires):
            RLog("[\(sessionDescription)] Resuming trigger fires; delivering \(fires.count) held")
            firingState = .live
            for fire in fires {
                deliver(fire)
            }
        case .stopped:
            RLog("[\(sessionDescription)] Restarting trigger fires")
            firingState = .live
            startIdleTimers()
            setupVariableObservers()
        }
    }

    /// Drop held fires, stop timers, and stop observing variables. Called when the session
    /// terminates, since its variable scope may outlive it (e.g., tab variables change while the
    /// rest of a closing window's sessions are removed).
    @objc func stopFiring() {
        if case .stopped = firingState {
            return
        }
        RLog("[\(sessionDescription)] Stopping trigger fires")
        firingState = .stopped
        invalidateAllTimers()
        teardownVariableObservers()
    }

    /// Check if there are any event triggers loaded
    @objc var hasEventTriggers: Bool {
        return !eventTriggers.isEmpty
    }

    /// Get the number of enabled event triggers
    @objc var enabledEventTriggerCount: Int {
        return eventTriggers.values.reduce(0) { count, triggers in
            count + triggers.filter { !$0.disabled }.count
        }
    }

    // MARK: - Trigger Type Checks

    @objc var hasPromptDetectedTrigger: Bool {
        return hasEnabledTrigger(for: .eventPromptDetected)
    }

    @objc var hasCommandFinishedTrigger: Bool {
        return hasEnabledTrigger(for: .eventCommandFinished)
    }

    @objc var hasDirectoryChangedTrigger: Bool {
        return hasEnabledTrigger(for: .eventDirectoryChanged)
    }

    @objc var hasHostChangedTrigger: Bool {
        return hasEnabledTrigger(for: .eventHostChanged)
    }

    @objc var hasUserChangedTrigger: Bool {
        return hasEnabledTrigger(for: .eventUserChanged)
    }

    @objc var hasIdleTrigger: Bool {
        return hasEnabledTrigger(for: .eventIdle)
    }

    @objc var hasActivityAfterIdleTrigger: Bool {
        return hasEnabledTrigger(for: .eventActivityAfterIdle)
    }

    @objc var hasSessionEndedTrigger: Bool {
        return hasEnabledTrigger(for: .eventSessionEnded)
    }

    @objc var hasBellReceivedTrigger: Bool {
        return hasEnabledTrigger(for: .eventBellReceived)
    }

    @objc var hasLongRunningCommandTrigger: Bool {
        return hasEnabledTrigger(for: .eventLongRunningCommand)
    }

    @objc var hasCustomEscapeSequenceTrigger: Bool {
        return hasEnabledTrigger(for: .eventCustomEscapeSequence)
    }

    @objc var hasNotificationPostedTrigger: Bool {
        return hasEnabledTrigger(for: .eventNotificationPosted)
    }

    @objc var hasProgressBarChangedTrigger: Bool {
        return hasEnabledTrigger(for: .eventProgressBarChanged)
    }

    @objc var hasJobStartedTrigger: Bool {
        return hasEnabledTrigger(for: .eventJobStarted)
    }

    @objc var hasJobEndedTrigger: Bool {
        return hasEnabledTrigger(for: .eventJobEnded)
    }

    // Diff successive `foregroundJobAncestors` updates and fire
    // jobStarted / jobEnded triggers for the difference. Membership
    // comparison is case-insensitive (lowercased keys), but the
    // capture passed to the trigger preserves the original case so
    // a substitution like "Process \1 started" reads "Claude" not
    // "claude".
    private func handleAncestorDelta(previous: [String]?, current: [String]?) {
        let previousLower = (previous ?? []).reduce(into: [String: String]()) {
            $0[$1.lowercased()] = $1
        }
        let currentLower = (current ?? []).reduce(into: [String: String]()) {
            $0[$1.lowercased()] = $1
        }
        let previousKeys = Set(previousLower.keys)
        let currentKeys = Set(currentLower.keys)
        guard previousKeys != currentKeys else { return }
        for key in currentKeys.subtracting(previousKeys) {
            let original = currentLower[key] ?? key
            fireJobAncestryTriggers(matchType: .eventJobStarted,
                                    job: original)
        }
        for key in previousKeys.subtracting(currentKeys) {
            let original = previousLower[key] ?? key
            fireJobAncestryTriggers(matchType: .eventJobEnded,
                                    job: original)
        }
    }

    // Fires the relevant triggers for a single newly-added or newly-
    // removed job. Bypasses the ancestor-membership check inside
    // fireTriggersForMatchType (the job has just left the chain in
    // the .ended case, so that check would never match) and uses
    // the trigger's own jobName param (the global trigger.job field
    // is suppressed for these event types since it'd be redundant).
    private func fireJobAncestryTriggers(matchType: iTermTriggerMatchType,
                                         job: String) {
        guard !disabled,
              let triggers = eventTriggers[matchType] else { return }
        let jobLower = job.lowercased()
        for trigger in triggers where !trigger.disabled {
            // A jobName filter is required: firing on every job
            // ancestry change would mean an Exit Workgroup trigger
            // tears the workgroup down whenever any short-lived
            // child (e.g. cc-status) ends, even though the host
            // process is still running.
            guard let target = trigger.eventParams?["jobName"] as? String,
                  !target.isEmpty else {
                RLog("[\(sessionDescription)] Skip trigger \(trigger.action) for job \(redacted: job, or: "len=\(job.count)") because no jobName filter is set")
                continue
            }
            if target.lowercased() != jobLower {
                continue
            }
            fireTrigger(trigger, capturedStrings: [job])
        }
    }

    private func hasEnabledTrigger(for matchType: iTermTriggerMatchType) -> Bool {
        guard let triggers = eventTriggers[matchType] else { return false }
        return triggers.contains { !$0.disabled }
    }

    // MARK: - Event Methods

    /// Called when a prompt is detected
    @objc func promptDetected() {
        RLog("[\(sessionDescription)] Prompt detected")
        fireTriggersForMatchType(.eventPromptDetected)
    }

    /// Called when a command finishes
    @objc func commandFinished(info: EventCommandFinishedInfo) {
        RLog("[\(sessionDescription)] Command finished: exitCode=\(info.exitCode) command=\(redacted: info.command ?? "(nil)", or: "len=\((info.command ?? "").count)") duration=\(info.duration)")
        // Stop all long-running timers since command finished
        for (_, timer) in longRunningTimers {
            timer.invalidate()
        }
        longRunningTimers.removeAll()
        commandStartTime = nil
        currentCommand = nil

        guard !disabled else {
            DLog("[\(sessionDescription)] Disabled, skipping command finished triggers")
            return
        }
        guard let triggers = eventTriggers[.eventCommandFinished] else {
            DLog("[\(sessionDescription)] No command finished triggers configured")
            return
        }

        for trigger in triggers where !trigger.disabled {
            if matchesExitCodeFilter(trigger: trigger, exitCode: info.exitCode) {
                fireTrigger(trigger, capturedStrings: ["\(info.exitCode)"])
            } else {
                DLog("[\(sessionDescription)] Exit code \(info.exitCode) did not match filter for trigger \(trigger.action)")
            }
        }
    }

    /// Called when the working directory changes
    @objc func directoryChanged(to path: String) {
        RLog("[\(sessionDescription)] Directory changed to: \(redacted: path)")
        guard !disabled else {
            DLog("[\(sessionDescription)] Disabled, skipping directory changed triggers")
            return
        }
        guard let triggers = eventTriggers[.eventDirectoryChanged] else {
            DLog("[\(sessionDescription)] No directory changed triggers configured")
            return
        }

        for trigger in triggers where !trigger.disabled {
            if matchesDirectoryFilter(trigger: trigger, path: path) {
                fireTrigger(trigger, capturedStrings: [path])
            } else {
                DLog("[\(sessionDescription)] Path '\(path)' did not match filter for trigger \(trigger.action)")
            }
        }
    }

    /// Called when the remote host changes
    @objc func hostChanged(to host: String) {
        RLog("[\(sessionDescription)] Host changed to: \(redacted: host)")
        guard !disabled else {
            DLog("[\(sessionDescription)] Disabled, skipping host changed triggers")
            return
        }
        guard let triggers = eventTriggers[.eventHostChanged] else {
            DLog("[\(sessionDescription)] No host changed triggers configured")
            return
        }

        for trigger in triggers where !trigger.disabled {
            if matchesHostFilter(trigger: trigger, host: host) {
                fireTrigger(trigger, capturedStrings: [host])
            } else {
                DLog("[\(sessionDescription)] Host '\(host)' did not match filter for trigger \(trigger.action)")
            }
        }
    }

    /// Called when the user changes
    @objc func userChanged(to user: String) {
        RLog("[\(sessionDescription)] User changed to: \(redacted: user)")
        guard !disabled else {
            DLog("[\(sessionDescription)] Disabled, skipping user changed triggers")
            return
        }
        guard let triggers = eventTriggers[.eventUserChanged] else {
            DLog("[\(sessionDescription)] No user changed triggers configured")
            return
        }

        for trigger in triggers where !trigger.disabled {
            if matchesUserFilter(trigger: trigger, user: user) {
                fireTrigger(trigger, capturedStrings: [user])
            } else {
                DLog("[\(sessionDescription)] User '\(user)' did not match filter for trigger \(trigger.action)")
            }
        }
    }

    /// Called when output is received (resets idle timers, checks activity-after-idle)
    @objc func outputReceived() {
        guard !disabled else { return }

        // Check for activity-after-idle triggers
        if let triggers = eventTriggers[.eventActivityAfterIdle] {
            for trigger in triggers where !trigger.disabled {
                let triggerId = ObjectIdentifier(trigger)
                if isIdleForTrigger[triggerId] == true {
                    RLog("[\(sessionDescription)] Activity after idle detected, firing trigger \(trigger.action)")
                    isIdleForTrigger[triggerId] = false
                    fireTrigger(trigger, capturedStrings: [])
                }
            }
        }

        // Also reset idle state for idle triggers
        if let triggers = eventTriggers[.eventIdle] {
            for trigger in triggers {
                let triggerId = ObjectIdentifier(trigger)
                isIdleForTrigger[triggerId] = false
            }
        }

        // Reset all idle timers
        resetIdleTimers()
    }

    /// Called when session ends
    @objc func sessionEnded() {
        RLog("[\(sessionDescription)] Session ended")
        invalidateAllTimers()
        fireTriggersForMatchType(.eventSessionEnded)
    }

    /// Called when bell is received
    @objc func bellReceived() {
        DLog("[\(sessionDescription)] Bell received")
        fireTriggersForMatchType(.eventBellReceived)
    }

    /// Called when a command starts
    @objc func commandStarted(command: String?) {
        RLog("[\(sessionDescription)] Command started: \(redacted: command ?? "(nil)", or: "len=\((command ?? "").count)")")
        commandStartTime = Date()
        currentCommand = command

        guard !disabled else {
            DLog("[\(sessionDescription)] Disabled, skipping long-running command timers")
            return
        }

        // Start long-running timers for each long-running command trigger
        guard let triggers = eventTriggers[.eventLongRunningCommand] else {
            return
        }

        for trigger in triggers where !trigger.disabled {
            // Only start timer if command matches the filter (or no filter specified)
            if !matchesCommandFilter(trigger: trigger, command: command ?? "") {
                DLog("[\(sessionDescription)] Command '\(command ?? "")' did not match filter for long-running trigger \(trigger.action)")
                continue
            }

            let threshold = (trigger.eventParams?["threshold"] as? NSNumber)?.doubleValue ?? 60.0
            let triggerId = ObjectIdentifier(trigger)

            RLog("[\(sessionDescription)] Starting long-running timer for \(threshold)s for trigger \(trigger.action)")
            longRunningTimers[triggerId]?.invalidate()
            longRunningTimers[triggerId] = Timer.scheduledTimer(
                withTimeInterval: threshold,
                repeats: false
            ) { [weak self, weak trigger] _ in
                guard let self = self, let trigger = trigger else { return }
                self.longRunningTimerFired(for: trigger)
            }
        }
    }

    /// Called when a custom escape sequence is received
    @objc func customEscapeSequence(info: EventCustomEscapeSequenceInfo) {
        DLog("[\(sessionDescription)] Custom escape sequence received: id=\(info.identifier) payload=\(info.payload)")
        guard !disabled else {
            DLog("[\(sessionDescription)] Disabled, skipping custom escape sequence triggers")
            return
        }
        guard let triggers = eventTriggers[.eventCustomEscapeSequence] else {
            DLog("[\(sessionDescription)] No custom escape sequence triggers configured")
            return
        }

        for trigger in triggers where !trigger.disabled {
            if matchesSequenceIdFilter(trigger: trigger, identifier: info.identifier) {
                fireTrigger(trigger, capturedStrings: [info.identifier, info.payload])
            } else {
                DLog("[\(sessionDescription)] Sequence ID '\(info.identifier)' did not match filter for trigger \(trigger.action)")
            }
        }
    }

    /// Called when a notification is posted by a control sequence.
    /// `messages` contains the decoded text values from the notification (e.g., title, message, subtitle).
    /// The trigger fires if any of them matches the filter regex.
    @objc func notificationPosted(messages: [String]) {
        RLog("[\(sessionDescription)] Notification posted: \(redacted: messages, or: "count=\(messages.count)")")
        guard !disabled else {
            DLog("[\(sessionDescription)] Disabled, skipping notification posted triggers")
            return
        }
        guard let triggers = eventTriggers[.eventNotificationPosted] else {
            DLog("[\(sessionDescription)] No notification posted triggers configured")
            return
        }

        for trigger in triggers where !trigger.disabled {
            if matchesNotificationMessageFilter(trigger: trigger, messages: messages) {
                fireTrigger(trigger, capturedStrings: messages)
            } else {
                DLog("[\(sessionDescription)] Messages \(messages) did not match filter for trigger \(trigger.action)")
            }
        }
    }

    /// Called when the progress bar appears or disappears
    /// - Parameter appeared: true if progress bar appeared, false if it disappeared
    @objc func progressBarChanged(appeared: Bool) {
        RLog("[\(sessionDescription)] Progress bar \(appeared ? "appeared" : "disappeared")")
        guard !disabled else {
            DLog("[\(sessionDescription)] Disabled, skipping progress bar changed triggers")
            return
        }
        guard let triggers = eventTriggers[.eventProgressBarChanged] else {
            DLog("[\(sessionDescription)] No progress bar changed triggers configured")
            return
        }

        for trigger in triggers where !trigger.disabled {
            if matchesProgressBarFilter(trigger: trigger, appeared: appeared) {
                fireTrigger(trigger, capturedStrings: [appeared ? "appeared" : "disappeared"])
            } else {
                DLog("[\(sessionDescription)] Progress bar filter did not match for trigger \(trigger.action)")
            }
        }
    }

    // MARK: - Variable Observation

    /// Tear down all variable-changed observers. Safe to call repeatedly.
    private func teardownVariableObservers() {
        for ref in variableReferences {
            ref.onChangeBlock = nil
            ref.removeAllLinks()
        }
        variableReferences.removeAll()
    }

    /// Register an observer for each enabled variable-changed trigger that
    /// names a variable. The reference fires its change block whenever the
    /// named variable's value changes in the session scope (including when a
    /// previously-unset variable becomes set), at which point we apply the
    /// trigger's optional value regex and fire if it matches.
    private func setupVariableObservers() {
        teardownVariableObservers()

        guard let scope = variableScope else {
            RLog("[\(sessionDescription)] No variable scope set; cannot observe variable-changed triggers")
            return
        }
        guard let triggers = eventTriggers[.eventVariableChanged] else {
            return
        }

        for trigger in triggers where !trigger.disabled {
            guard let name = trigger.eventParams?[kTriggerVariableNameKey] as? String, !name.isEmpty else {
                RLog("[\(sessionDescription)] Skip variable-changed trigger \(trigger.action) because no variable name is set")
                continue
            }
            let ref = iTermVariableReference<AnyObject>(path: name, vendor: scope)
            // Set the change block after creating the reference so we don't
            // fire for the variable's current value at load time.
            ref.onChangeBlock = { [weak self, weak trigger] in
                guard let self = self, let trigger = trigger else { return }
                self.variableChanged(trigger: trigger, name: name)
            }
            RLog("[\(sessionDescription)] Observing variable '\(name)' for trigger \(trigger.action)")
            variableReferences.append(ref)
        }
    }

    private func variableChanged(trigger: Trigger, name: String) {
        guard !disabled else {
            DLog("[\(sessionDescription)] Disabled, skipping variable changed trigger")
            return
        }
        guard !trigger.disabled else {
            return
        }
        let value = variableScope?.stringValue(forVariableName: name) ?? ""
        DLog("[\(sessionDescription)] Variable '\(name)' changed to '\(value)'")
        if matchesVariableValueFilter(trigger: trigger, value: value) {
            fireTrigger(trigger, capturedStrings: [value, name])
        } else {
            DLog("[\(sessionDescription)] Value '\(value)' did not match filter for trigger \(trigger.action)")
        }
    }

    private func matchesVariableValueFilter(trigger: Trigger, value: String) -> Bool {
        return matchesRegexParam(trigger: trigger, paramKey: kTriggerVariableValueRegexKey, value: value)
    }

    // MARK: - Timer Management

    private func invalidateAllTimers() {
        if !idleTimers.isEmpty || !longRunningTimers.isEmpty {
            RLog("[\(sessionDescription)] Invalidating all timers: \(idleTimers.count) idle, \(longRunningTimers.count) long-running")
        }
        for (_, timer) in idleTimers {
            timer.invalidate()
        }
        idleTimers.removeAll()

        for (_, timer) in longRunningTimers {
            timer.invalidate()
        }
        longRunningTimers.removeAll()
    }

    private func startIdleTimers() {
        // Start timers for idle triggers
        if let triggers = eventTriggers[.eventIdle] {
            for trigger in triggers where !trigger.disabled {
                startIdleTimer(for: trigger)
            }
        }

        // Also start timers for activity-after-idle triggers (they need to track idle state)
        if let triggers = eventTriggers[.eventActivityAfterIdle] {
            for trigger in triggers where !trigger.disabled {
                startIdleTimer(for: trigger)
            }
        }
    }

    private func startIdleTimer(for trigger: Trigger) {
        if case .stopped = firingState {
            return
        }
        let timeout = (trigger.eventParams?["timeout"] as? NSNumber)?.doubleValue ?? 30.0
        let triggerId = ObjectIdentifier(trigger)

        DLog("[\(sessionDescription)] Starting idle timer for \(timeout)s for trigger \(trigger.action)")
        idleTimers[triggerId]?.invalidate()
        idleTimers[triggerId] = Timer.scheduledTimer(
            withTimeInterval: timeout,
            repeats: false
        ) { [weak self, weak trigger] _ in
            guard let self = self, let trigger = trigger else { return }
            self.idleTimerFired(for: trigger)
        }
    }

    private func resetIdleTimers() {
        // Reset timers for idle triggers
        if let triggers = eventTriggers[.eventIdle] {
            for trigger in triggers where !trigger.disabled {
                startIdleTimer(for: trigger)
            }
        }

        // Reset timers for activity-after-idle triggers
        if let triggers = eventTriggers[.eventActivityAfterIdle] {
            for trigger in triggers where !trigger.disabled {
                startIdleTimer(for: trigger)
            }
        }
    }

    private func idleTimerFired(for trigger: Trigger) {
        RLog("[\(sessionDescription)] Idle timer fired for trigger \(trigger.action)")
        let triggerId = ObjectIdentifier(trigger)
        isIdleForTrigger[triggerId] = true

        // Only fire if this is an idle trigger (not activity-after-idle)
        if trigger.matchType == .eventIdle && !trigger.disabled {
            let timeout = (trigger.eventParams?["timeout"] as? NSNumber)?.doubleValue ?? 30.0
            fireTrigger(trigger, capturedStrings: ["\(Int(timeout))"])
        } else {
            DLog("[\(sessionDescription)] Not firing idle trigger (matchType=\(trigger.matchType.rawValue) disabled=\(trigger.disabled))")
        }
    }

    private func longRunningTimerFired(for trigger: Trigger) {
        RLog("[\(sessionDescription)] Long-running timer fired for trigger \(trigger.action)")
        guard !trigger.disabled else {
            DLog("[\(sessionDescription)] Trigger is disabled, not firing")
            return
        }

        let triggerId = ObjectIdentifier(trigger)
        longRunningTimers.removeValue(forKey: triggerId)

        let elapsed = commandStartTime.map { -$0.timeIntervalSinceNow } ?? 0
        let command = currentCommand ?? ""
        RLog("[\(sessionDescription)] Command '\(redacted: command, or: "len=\(command.count)")' has been running for \(Int(elapsed))s")
        fireTrigger(trigger, capturedStrings: [command, "\(Int(elapsed))"])
    }

    // MARK: - Trigger Evaluation

    private func fireTriggersForMatchType(_ matchType: iTermTriggerMatchType, capturedStrings: [String] = []) {
        guard !disabled else {
            DLog("[\(sessionDescription)] Disabled, skipping triggers for matchType \(matchType.rawValue)")
            return
        }
        guard let triggers = eventTriggers[matchType] else {
            DLog("[\(sessionDescription)] No triggers configured for matchType \(matchType.rawValue)")
            return
        }

        DLog("[\(sessionDescription)] Firing \(triggers.filter { !$0.disabled }.count) triggers for matchType \(matchType.rawValue)")
        let currentJobAncestors = foregroundJobAncestors
        for trigger in triggers where !trigger.disabled {
            if let triggerJob = trigger.job, !triggerJob.isEmpty,
               !(currentJobAncestors?.contains(triggerJob.lowercased()) ?? false) {
                DLog("[\(sessionDescription)] Skip trigger \(trigger.action) because job \(triggerJob) doesn't match foreground job ancestors \(String(describing: currentJobAncestors))")
                continue
            }
            fireTrigger(trigger, capturedStrings: capturedStrings)
        }
    }

    private func fireTrigger(_ trigger: Trigger, capturedStrings: [String]) {
        let fire = HeldFire(trigger: trigger,
                            capturedStrings: capturedStrings,
                            useInterpolation: triggerParametersUseInterpolatedStrings)
        switch firingState {
        case .live:
            deliver(fire)
        case .held(var fires):
            guard fires.count < Self.maxHeldFires else {
                RLog("[\(sessionDescription)] Too many held fires; dropping trigger \(trigger.action)")
                return
            }
            DLog("[\(sessionDescription)] Holding fire of trigger \(trigger.action) with captures: \(capturedStrings)")
            fires.append(fire)
            firingState = .held(fires)
        case .stopped:
            DLog("[\(sessionDescription)] Firing is stopped; dropping trigger \(trigger.action)")
        }
    }

    private func deliver(_ fire: HeldFire) {
        guard let handler = fireTriggerHandler else {
            RLog("[\(sessionDescription)] No fireTriggerHandler set, cannot fire trigger \(fire.trigger.action)")
            return
        }
        DLog("[\(sessionDescription)] Firing trigger \(fire.trigger.action) with captures: \(fire.capturedStrings)")
        handler(fire.trigger, fire.capturedStrings, fire.useInterpolation)
    }

    // MARK: - Filter Matching

    /// Checks if a string matches a regex pattern from trigger event params.
    /// Returns true if no pattern is specified (matches all).
    /// Falls back to substring matching if the regex is invalid.
    private func matchesRegexParam(trigger: Trigger,
                                   paramKey: String,
                                   value: String,
                                   fallbackToExactMatch: Bool = false) -> Bool {
        guard let pattern = trigger.eventParams?[paramKey] as? String, !pattern.isEmpty else {
            DLog("[\(sessionDescription)] No pattern for \(paramKey), matches by default")
            return true
        }

        do {
            let regex = try NSRegularExpression(pattern: pattern, options: [])
            let range = NSRange(value.startIndex..., in: value)
            let matches = regex.firstMatch(in: value, options: [], range: range) != nil
            DLog("[\(sessionDescription)] Regex /\(pattern)/ \(matches ? "matches" : "does not match") '\(value)'")
            return matches
        } catch {
            let matches = fallbackToExactMatch ? (value == pattern) : value.contains(pattern)
            RLog("[\(sessionDescription)] Invalid regex /\(redacted: pattern, or: "len=\(pattern.count)")/, falling back to \(fallbackToExactMatch ? "exact" : "substring") match: \(matches)")
            return matches
        }
    }

    private func matchesExitCodeFilter(trigger: Trigger, exitCode: Int32) -> Bool {
        guard let filter = trigger.eventParams?["exitCodeFilter"] as? String else {
            DLog("[\(sessionDescription)] No exit code filter, matches by default")
            return true
        }

        let matches: Bool
        switch filter {
        case "*", "":
            matches = true
        case "0":
            matches = exitCode == 0
        case "!0":
            matches = exitCode != 0
        default:
            if let specificCode = Int32(filter) {
                matches = exitCode == specificCode
            } else {
                matches = true
            }
        }
        DLog("[\(sessionDescription)] Exit code filter '\(filter)' \(matches ? "matches" : "does not match") exit code \(exitCode)")
        return matches
    }

    private func matchesSequenceIdFilter(trigger: Trigger, identifier: String) -> Bool {
        return matchesRegexParam(trigger: trigger,
                                 paramKey: "sequenceId",
                                 value: identifier,
                                 fallbackToExactMatch: true)
    }

    private func matchesDirectoryFilter(trigger: Trigger, path: String) -> Bool {
        return matchesRegexParam(trigger: trigger, paramKey: "directoryRegex", value: path)
    }

    private func matchesHostFilter(trigger: Trigger, host: String) -> Bool {
        return matchesRegexParam(trigger: trigger, paramKey: "hostRegex", value: host)
    }

    private func matchesUserFilter(trigger: Trigger, user: String) -> Bool {
        return matchesRegexParam(trigger: trigger, paramKey: "userRegex", value: user)
    }

    private func matchesCommandFilter(trigger: Trigger, command: String) -> Bool {
        return matchesRegexParam(trigger: trigger, paramKey: "commandRegex", value: command)
    }

    private func matchesNotificationMessageFilter(trigger: Trigger, messages: [String]) -> Bool {
        guard let pattern = trigger.eventParams?["messageRegex"] as? String, !pattern.isEmpty else {
            return true
        }
        return messages.contains { matchesRegexParam(trigger: trigger, paramKey: "messageRegex", value: $0) }
    }

    private func matchesProgressBarFilter(trigger: Trigger, appeared: Bool) -> Bool {
        guard let filter = trigger.eventParams?["progressBarFilter"] as? String else {
            DLog("[\(sessionDescription)] No progress bar filter, matches by default")
            return true
        }

        let matches: Bool
        switch filter {
        case "appeared":
            matches = appeared
        case "disappeared":
            matches = !appeared
        case "*", "":
            matches = true
        default:
            matches = true
        }
        DLog("[\(sessionDescription)] Progress bar filter '\(filter)' \(matches ? "matches" : "does not match") appeared=\(appeared)")
        return matches
    }
}

